package com.auradsp.watch;

import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.util.Base64;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.nio.charset.Charset;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.TimeUnit;

/**
 * AuraDSP Root 守望守护进程（B5d 后台修正，2026-12-06）。
 *
 * 为什么需要独立进程：真机实证（ACE6T / ColorOS）App 退后台约 5s 后整个
 * UID 的 cgroup 被冻结（/sys/fs/cgroup/apps/uid_<n>/cgroup.freeze=1，
 * 内核栈 do_freezer_trap），FGS、Doze 白名单、悬浮窗权限都不豁免——
 * 任何跑在 App 进程里的轮询（Dart 或 Java）都会停。root 进程不在
 * apps/uid_* 组，不受该冻结影响，且 AudioEffect 附着能力已在 spike
 * （root app_process session 129 探针）验证。
 *
 * 形态：`app_process /system/bin com.auradsp.watch.WatchDaemon <ownerUid>`，
 * 本地抽象 socket（"auradsp-watch"）收行分隔 JSON 命令；每 2s 枚举
 * 会话并按名单 attach/detach；参数经 socket 下发并缓存最近值回放。
 * 对端鉴权（AND-01）：抽象命名空间没有文件权限这道门，任何本地进程都
 * 能连上；只认拉起本进程的 App 进程（启动参数带入的 ownerUid），对端
 * uid 取自内核凭据，不符即关闭、不读不写。
 * 退出：收到 stop 命令（先 detach 全部）、包被卸载、包 UID 因重装改变，
 * 或包巡检连续失败达到上限（60s 巡检）。
 */
public final class WatchDaemon {
    private static final String TAG = "AuraDSP";
    private static final String SOCKET_NAME = "auradsp-watch";
    private static final long WATCH_INTERVAL_MS = 2000L;

    /* AND-21：客户端面有界。合法客户端是 App 的单 rootExecutor
     * （一条命令一条连接），8 并发绰绰有余；行长上限覆盖 4 MiB
     * 参数值的 base64（约 5.6M 字符）加 JSON 开销。 */
    private static final int MAX_CLIENTS = 8;
    private static final int MAX_LINE_CHARS = 8 * 1024 * 1024;
    private static final int CLIENT_SO_TIMEOUT_MS = 15_000;
    /* 协议版本（AND-22）：App 侧 ping 校验，不符则 stop 后重拉新 dex。
     * 改命令/回包语义时递增，并同步 WatchDaemonClient.DAEMON_PROTO。
     * 1 = 无对端鉴权；2 = 对端 uid 鉴权 + 启动参数带所有者 uid（AND-01）；
     * 3 = 包巡检比较完整 UID，卸载重装后旧实例自行退出（finding-20）。
     * 4 = 会话段头兼容 AudioTrack clients（A-05），强制旧守护进程升级 dex。
     * 递增协议使新 App 能识别并替换没有该保护的旧 dex 实例。 */
    static final int PROTO_VERSION = 4;
    private final java.util.concurrent.Semaphore clientSlots =
        new java.util.concurrent.Semaphore(MAX_CLIENTS);

    private final EffectCore core = new EffectCore();

    /* AND-01：唯一被允许的客户端 uid（拉起本进程的 App）。 */
    private final int ownerUid;

    private WatchDaemon(int ownerUid) {
        this.ownerUid = ownerUid;
    }

    private volatile Thread watcherThread = null;
    private volatile int watcherGen = 0;
    private volatile Set<Integer> allowedUids = new LinkedHashSet<>();
    private volatile List<SessionParser.Entry> watcherSessions = new ArrayList<>();
    private volatile String watcherError = null;
    private volatile boolean stopping = false;

    public static void main(String[] args) {
        // AND-01：启动参数 = 所有者 uid（App 拉起时带入）。没有所有者就
        // 不提供服务——缺参直接退出，失败关闭；也不占用 socket 名，免得
        // 无主实例占着名字让正确的实例绑不上。
        final int ownerUid = PeerAuth.parseOwnerUid(args);
        Log.i(TAG, "watch daemon start uid=" + android.os.Process.myUid()
            + " pid=" + android.os.Process.myPid() + " owner=" + ownerUid);
        if (!PeerAuth.ownerUidValid(ownerUid)) {
            Log.e(TAG, "watch daemon: owner uid missing or invalid, refusing to run");
            System.exit(2);
        }
        try {
            new WatchDaemon(ownerUid).run();
        } catch (Throwable t) {
            Log.w(TAG, "watch daemon fatal: " + t);
            System.exit(1);
        }
    }

    private void run() throws Exception {
        LocalServerSocket server = new LocalServerSocket(SOCKET_NAME);
        Log.i(TAG, "watch daemon socket ready: " + SOCKET_NAME);
        Thread pkgWatch = new Thread(new Runnable() {
            @Override
            public void run() {
                packageWatchdog();
            }
        }, "auradsp-pkg-watch");
        pkgWatch.setDaemon(true);
        pkgWatch.start();
        while (!stopping) {
            LocalSocket client = server.accept();
            if (!clientSlots.tryAcquire()) {
                Log.w(TAG, "watch daemon: client limit reached, rejecting");
                try {
                    client.close();
                } catch (Throwable ignored) {
                }
                continue;
            }
            final LocalSocket c = client;
            Thread handler = new Thread(new Runnable() {
                @Override
                public void run() {
                    try {
                        serve(c);
                    } finally {
                        clientSlots.release();
                    }
                }
            }, "auradsp-watch-client");
            handler.setDaemon(true);
            handler.start();
        }
        server.close();
    }

    /**
     * 包身份巡检（每 60s）：不只看包名，还比较完整 UID。
     *
     * <p>卸载重装后 appId 可能变化；若只看 pm path，旧 root 实例会继续
     * 占用 socket，而新 App 因 ownerUid 不同也无法使用它。明确的包消失或
     * UID 变化立即退出；pm 异常、超时、非零退出和无法解析的输出连续失败
     * 达到上限后才退出，避免一次抖动误杀。查询限定到 owner 所在用户。</p>
     */
    private void packageWatchdog() {
        final PackageWatch watch = new PackageWatch();
        final int userId = PackageWatch.userIdForUid(ownerUid);
        while (!stopping) {
            try {
                Thread.sleep(60_000L);
            } catch (InterruptedException e) {
                return;
            }
            if (stopping) return;
            Process p = null;
            try {
                String cmd = "/system/bin/pm list packages --user " + userId
                    + " -U " + PackageWatch.PKG;
                p = new ProcessBuilder("sh", "-c", cmd)
                    .redirectErrorStream(true).start();
                // 先读完输出再等待，避免 pm 输出填满管道导致 waitFor 卡死。
                final Process process = p;
                StringBuilder output = new StringBuilder();
                Thread reader = new Thread(new Runnable() {
                    @Override
                    public void run() {
                        try {
                            BufferedReader br = new BufferedReader(
                                new InputStreamReader(process.getInputStream()));
                            char[] buf = new char[1024];
                            int n;
                            // 包查询输出很小；保留上限防止异常 ROM 刷屏，
                            // 但 RV18-APP-10：超限后必须继续排空管道——
                            // 停读会让 pm 写满管道阻塞、必然超时计失败，
                            // 三轮后误杀守护进程。
                            int total = 0;
                            while ((n = br.read(buf)) >= 0) {
                                if (total < 65536) {
                                    int take = Math.min(n, 65536 - total);
                                    output.append(buf, 0, take);
                                    total += take;
                                }
                            }
                        } catch (Throwable ignored) {
                            // 由 wait/exitCode 与解析失败计数兜底。
                        }
                    }
                }, "auradsp-pm-read");
                reader.setDaemon(true);
                reader.start();
                boolean finished = p.waitFor(15, TimeUnit.SECONDS);
                if (!finished) {
                    p.destroyForcibly();
                    reader.join(500);
                    int action = watch.noteFailure();
                    Log.w(TAG, "package watchdog timeout, failures="
                        + watch.failureCount());
                    if (action == PackageWatch.UNAVAILABLE) {
                        Log.i(TAG, "watch daemon: package watchdog unavailable, exiting");
                        stopAllAndExit(200);
                        return;
                    }
                    continue;
                }
                reader.join(1000);
                int action;
                if (reader.isAlive()) {
                    // 读线程仍写 StringBuilder 时不能并发解析；计一次失败，
                    // 下一轮 destroy 后重试，连续失败仍有上限。
                    action = watch.noteFailure();
                } else {
                    action = watch.observe(p.exitValue(), output.toString(), ownerUid);
                }
                if (action == PackageWatch.PACKAGE_GONE) {
                    Log.i(TAG, "watch daemon: package gone, exiting");
                    stopAllAndExit(200);
                    return;
                }
                if (action == PackageWatch.OWNER_UID_CHANGED) {
                    Log.i(TAG, "watch daemon: owner uid changed, exiting");
                    stopAllAndExit(200);
                    return;
                }
                if (action == PackageWatch.UNAVAILABLE) {
                    Log.i(TAG, "watch daemon: package watchdog unavailable, exiting");
                    stopAllAndExit(200);
                    return;
                }
                if (action == PackageWatch.RETRY) {
                    Log.w(TAG, "package watchdog check failed, failures="
                        + watch.failureCount());
                }
            } catch (Throwable t) {
                int action = watch.noteFailure();
                Log.w(TAG, "package watchdog check failed: " + t
                    + ", failures=" + watch.failureCount());
                if (action == PackageWatch.UNAVAILABLE) {
                    Log.i(TAG, "watch daemon: package watchdog unavailable, exiting");
                    stopAllAndExit(200);
                    return;
                }
            } finally {
                if (p != null) p.destroy();
            }
        }
    }

    /* ------------------------------------------------------------ 客户端 */

    /** 有界读行：超限返回 null 并断开（AND-21 长行撑内存防护）。 */
    private String readLineLimited(BufferedReader in) throws Exception {
        StringBuilder sb = new StringBuilder();
        int ch;
        while ((ch = in.read()) != -1) {
            if (ch == '\n') return sb.toString();
            sb.append((char) ch);
            if (sb.length() > MAX_LINE_CHARS) {
                Log.w(TAG, "watch daemon: command line too long, dropping client");
                return null;
            }
        }
        return sb.length() == 0 ? null : sb.toString();
    }

    private void serve(LocalSocket client) {
        try {
            // AND-01：对端鉴权先于一切读写。凭据取自内核（对端伪造不了），
            // 读不到凭据同样拒绝（落入下面的 catch）。被拒的连接不回包，
            // 直接关闭，只留一行日志。
            final int peerUid = client.getPeerCredentials().getUid();
            if (!PeerAuth.isAllowed(peerUid, ownerUid)) {
                Log.w(TAG, "watch daemon: rejected peer uid=" + peerUid);
                return;
            }
            client.setSoTimeout(CLIENT_SO_TIMEOUT_MS);
            BufferedReader in = new BufferedReader(new InputStreamReader(
                client.getInputStream(), Charset.forName("UTF-8")));
            OutputStream out = client.getOutputStream();
            String line;
            while ((line = readLineLimited(in)) != null) {
                String reply;
                try {
                    reply = dispatch(new JSONObject(line)).toString();
                } catch (Throwable t) {
                    Log.w(TAG, "watch daemon bad command: " + t);
                    JSONObject err = new JSONObject();
                    err.put("ok", false);
                    err.put("error", "bad_command");
                    reply = err.toString();
                }
                out.write((reply + "\n").getBytes(Charset.forName("UTF-8")));
                out.flush();
            }
        } catch (Throwable t) {
            Log.w(TAG, "watch daemon client ended: " + t.getMessage());
        } finally {
            try {
                client.close();
            } catch (Throwable ignored) {
            }
        }
    }

    private JSONObject dispatch(JSONObject cmd) throws Exception {
        String op = cmd.optString("cmd", "");
        JSONObject reply = new JSONObject();
        switch (op) {
            case "ping":
                reply.put("ok", true);
                reply.put("pid", android.os.Process.myPid());
                reply.put("proto", PROTO_VERSION);
                break;
            case "start": {
                if (!core.effectLibPresent()) {
                    reply.put("ok", false);
                    reply.put("error", "no_module");
                    break;
                }
                updateUids(cmd);
                startWatcher();
                reply.put("ok", true);
                break;
            }
            case "uids":
                updateUids(cmd);
                reply.put("ok", true);
                break;
            case "stop":
                stopWatcherAndDetach();
                reply.put("ok", true);
                stopAllAndExit(300);
                break;
            case "status":
                reply.put("ok", true);
                reply.put("watching", watcherThread != null);
                if (watcherError != null) reply.put("error", watcherError);
                JSONArray attached = new JSONArray();
                for (Integer sid : core.attachedSessions()) attached.put(sid.intValue());
                reply.put("attached", attached);
                JSONArray sessions = new JSONArray();
                for (SessionParser.Entry e : watcherSessions) {
                    JSONObject row = new JSONObject();
                    row.put("sessionId", e.sessionId);
                    row.put("uid", e.uid);
                    row.put("packageName", e.packageName);
                    row.put("usage", e.usage);
                    row.put("captureAllowed", e.captureAllowed);
                    sessions.put(row);
                }
                reply.put("sessions", sessions);
                break;
            case "param": {
                String name = cmd.optString("name", "");
                String b64 = cmd.optString("value", "");
                byte[] value = b64.isEmpty()
                    ? new byte[0] : Base64.decode(b64, Base64.NO_WRAP);
                reply.put("ok", core.setParam(name, value));
                break;
            }
            case "getparam": {
                String name = cmd.optString("name", "");
                int capacity = cmd.optInt("capacity", 4);
                byte[] value = core.getParam(name, capacity);
                reply.put("ok", value != null);
                if (value != null) {
                    reply.put("value", Base64.encodeToString(value, Base64.NO_WRAP));
                }
                break;
            }
            default:
                reply.put("ok", false);
                reply.put("error", "unknown_cmd");
        }
        return reply;
    }

    private void updateUids(JSONObject cmd) {
        Set<Integer> uids = new LinkedHashSet<>();
        JSONArray arr = cmd.optJSONArray("uids");
        if (arr != null) {
            for (int i = 0; i < arr.length() && uids.size() < 1024; i++) {
                int uid = arr.optInt(i, -1);
                if (uid >= 0) uids.add(uid);
            }
        }
        allowedUids = uids;
        Log.i(TAG, "watch daemon uids=" + uids);
    }

    /* ------------------------------------------------------------ 守望 */

    private synchronized void startWatcher() {
        if (watcherThread != null) return;
        watcherGen += 1;
        final int gen = watcherGen;
        watcherError = null;
        Thread t = new Thread(new Runnable() {
            @Override
            public void run() {
                Log.i(TAG, "watch daemon watcher started");
                while (watcherGen == gen) {
                    long started = android.os.SystemClock.elapsedRealtime();
                    try {
                        tick(gen);
                    } catch (Throwable th) {
                        Log.w(TAG, "watch daemon tick failed: " + th);
                    }
                    long remaining = WATCH_INTERVAL_MS
                        - (android.os.SystemClock.elapsedRealtime() - started);
                    while (remaining > 0 && watcherGen == gen) {
                        try {
                            Thread.sleep(Math.min(remaining, 250L));
                        } catch (InterruptedException e) {
                            return;
                        }
                        remaining -= 250;
                    }
                }
                Log.i(TAG, "watch daemon watcher stopped");
            }
        }, "auradsp-watch-core");
        watcherThread = t;
        t.start();
    }

    private synchronized void stopWatcherAndDetach() {
        watcherGen += 1;
        watcherThread = null;
        watcherSessions = new ArrayList<>();
        watcherError = null;
        core.detachAll();
    }

    private void tick(int gen) {
        List<SessionParser.Entry> parsed = core.sessionList(ownerUid);
        if (parsed == null) {
            watcherError = "poll_failed";
            Log.w(TAG, "watch daemon: sessions unavailable");
            return;
        }
        watcherError = null;
        watcherSessions = parsed;
        Set<Integer> allowed = allowedUids;
        LinkedHashSet<Integer> eligible = new LinkedHashSet<>();
        for (SessionParser.Entry e : parsed) {
            if (e.sessionId <= 0) continue;
            if (!allowed.isEmpty() && !allowed.contains(e.uid)) continue;
            eligible.add(e.sessionId);
        }
        if (watcherGen != gen) return;
        for (Integer sid : core.attachedSessions()) {
            if (watcherGen != gen) return;
            if (!eligible.contains(sid)) {
                core.detachSession(sid);
            }
        }
        for (Integer sid : eligible) {
            if (watcherGen != gen) return;
            if (!core.attachedSessions().contains(sid)) {
                core.attach(sid, 0);
            }
        }
    }

    private void stopAllAndExit(long delayMs) {
        stopping = true;
        final long delay = delayMs;
        Thread exit = new Thread(new Runnable() {
            @Override
            public void run() {
                try {
                    Thread.sleep(delay);
                } catch (InterruptedException ignored) {
                }
                Log.i(TAG, "watch daemon exiting");
                System.exit(0);
            }
        }, "auradsp-watch-exit");
        exit.setDaemon(false);
        exit.start();
    }
}
