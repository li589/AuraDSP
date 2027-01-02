package com.auradsp.watch;

import android.media.audiofx.AudioEffect;
import android.os.SystemClock;
import android.util.Log;

import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/**
 * Root 效果核心（守护进程版，Java 而非 Kotlin：app_process 启动的
 * CLASSPATH 没有 kotlin-stdlib，整套守护进程中转自 RootEffectBridge.kt）。
 *
 * 与 App 内桥的差异：
 *  - 进程本身是 root（Process.myUid()==0），枚举会话直接 exec dumpsys，
 *    不再经过 `su -c`；
 *  - 效果句柄的生命周期跟随守护进程，而非 App 进程——App 被冻结/被杀
 *    不影响效果继续运行；
 *  - 参数走 socket 传入，最近一次 SET 值缓存到 lastSetParams，新会话
 *    attach 后全量回放。
 *
 * AudioEffect 句柄语义与 App 侧一致：type UUID 标准 EQ + impl UUID，
 * flags.type=INSERT，可挂非 0 会话（AOSP 对非 0 session 不校验归属）。
 */
public final class EffectCore {
    private static final String TAG = "AuraDSP";

    private static final UUID TYPE_UUID =
        UUID.fromString("0bed4300-ddd6-11db-8f34-0002a5d5c51b");
    private static final UUID IMPL_UUID =
        UUID.fromString("a1c9d2e4-7f3b-4b8e-9d21-6e5a4c3b2f10");
    private static final int NAMED_PARAM_ID = 0x100;

    private static final String LIB_PATH = "/vendor/lib64/soundfx/libauradsp_effect.so";

    private final LinkedHashMap<Integer, AudioEffect> effects = new LinkedHashMap<>();
    private int primarySession = -1;
    private final LinkedHashMap<String, byte[]> lastSetParams = new LinkedHashMap<>();
    private long lastSetParamsBytes = 0;

    /* AND-18：与 App 侧 ParamGuard 同口径的入口限额（守护进程无
     * kotlin-stdlib，常量在此复刻；改一处必须改另一处）。
     * 4 MiB 对齐 HAL legacy 包 vsize 上限。 */
    static final int MAX_NAME_BYTES = 255;
    static final int MAX_VALUE_BYTES = 4 * 1024 * 1024;
    private static final int MAX_CACHE_ENTRIES = 512;
    private static final long MAX_CACHE_BYTES = 8L * 1024 * 1024;

    static boolean nameOk(String name) {
        if (name == null || name.isEmpty()) return false;
        byte[] bytes = name.getBytes(java.nio.charset.Charset.forName("UTF-8"));
        if (bytes.length > MAX_NAME_BYTES) return false;
        for (byte b : bytes) {
            if (b == 0) return false;
        }
        return true;
    }

    private final ExecutorService releaseExecutor =
        Executors.newSingleThreadExecutor(new java.util.concurrent.ThreadFactory() {
            @Override
            public Thread newThread(Runnable r) {
                Thread t = new Thread(r, "auradsp-effect-reaper");
                t.setDaemon(true);
                return t;
            }
        });

    private boolean hiddenApiExempted = false;

    private volatile HashMap<Integer, String> pkgMapCache = null;
    private volatile long pkgMapAtMs = 0L;

    private Method setParamBytesMethod;
    private Method getParamBytesMethod;

    public boolean effectLibPresent() {
        try {
            return new java.io.File(LIB_PATH).exists();
        } catch (Throwable t) {
            return false;
        }
    }

    /* ------------------------------------------------------------ 句柄管理 */

    public synchronized Map<String, Object> attach(int sessionId, int priority) {
        if (!effectLibPresent()) {
            return reply(false, "no_module");
        }
        AudioEffect existing = effects.get(sessionId);
        if (existing != null) {
            try {
                existing.setEnabled(true);
                return reply(true, null);
            } catch (Throwable t) {
                // 句柄已随会话失效：清掉后重建。
                releaseHandleLocked(sessionId, existing);
            }
        }
        return createAndEnableLocked(sessionId, priority);
    }

    private Map<String, Object> createAndEnableLocked(int sessionId, int priority) {
        try {
            exemptHiddenApi();
            java.lang.reflect.Constructor<AudioEffect> ctor =
                AudioEffect.class.getDeclaredConstructor(
                    UUID.class, UUID.class, int.class, int.class);
            ctor.setAccessible(true);
            AudioEffect e = ctor.newInstance(TYPE_UUID, IMPL_UUID, priority, sessionId);
            e.setEnabled(true);
            effects.put(sessionId, e);
            pickPrimaryLocked();
            replayParamsLocked(e, sessionId);
            Log.i(TAG, "daemon effect attached: session=" + sessionId
                + " enabled=" + e.getEnabled() + " active=" + effects.size());
            return reply(true, null);
        } catch (Throwable t) {
            Log.w(TAG, "daemon effect attach failed (session=" + sessionId + "): " + t);
            return reply(false, classify(t));
        }
    }

    public synchronized boolean detachSession(int sessionId) {
        AudioEffect e = effects.get(sessionId);
        if (e == null) return false;
        long t0 = SystemClock.elapsedRealtime();
        releaseHandleLocked(sessionId, e);
        Log.i(TAG, "daemon effect detached: session=" + sessionId
            + " active=" + effects.size()
            + " ms=" + (SystemClock.elapsedRealtime() - t0));
        return true;
    }

    public synchronized void detachAll() {
        List<Integer> keys = new ArrayList<>(effects.keySet());
        for (Integer sid : keys) {
            AudioEffect e = effects.get(sid);
            if (e != null) releaseHandleLocked(sid, e);
        }
        primarySession = -1;
        Log.i(TAG, "daemon effect detached (all)");
    }

    private void releaseHandleLocked(int sessionId, AudioEffect e) {
        effects.remove(sessionId);
        pickPrimaryLocked();
        try {
            e.setEnabled(false);
        } catch (Throwable ignored) {
        }
        // HAL 销毁可能被卡住数十秒（真机实证）：交给回收线程，
        // 不能堵住会话对账线程。
        final AudioEffect handle = e;
        releaseExecutor.execute(new Runnable() {
            @Override
            public void run() {
                try {
                    handle.release();
                } catch (Throwable t) {
                    Log.w(TAG, "daemon effect release failed (session=" + sessionId + "): " + t);
                }
            }
        });
    }

    private void pickPrimaryLocked() {
        if (primarySession == -1 || !effects.containsKey(primarySession)) {
            primarySession = effects.isEmpty() ? -1 : effects.keySet().iterator().next();
        }
    }

    public synchronized List<Integer> attachedSessions() {
        return new ArrayList<>(effects.keySet());
    }

    /* -------------------------------------------------------------- 参数 */

    public synchronized boolean setParam(String name, byte[] value) {
        if (!nameOk(name)) return false;
        if (value != null && value.length > MAX_VALUE_BYTES) return false;
        byte[] copy = value == null ? new byte[0] : value.clone();
        // 有界缓存：超限淘汰最旧，单条超总上限不入缓存（仍下发）。
        if (copy.length <= MAX_CACHE_BYTES) {
            byte[] old = lastSetParams.remove(name);
            if (old != null) lastSetParamsBytes -= old.length;
            while (lastSetParams.size() >= MAX_CACHE_ENTRIES
                    || lastSetParamsBytes + copy.length > MAX_CACHE_BYTES) {
                java.util.Iterator<Map.Entry<String, byte[]>> it =
                    lastSetParams.entrySet().iterator();
                if (!it.hasNext()) break;
                Map.Entry<String, byte[]> eldest = it.next();
                lastSetParamsBytes -= eldest.getValue().length;
                it.remove();
            }
            lastSetParams.put(name, copy);
            lastSetParamsBytes += copy.length;
        }
        // 无活句柄时已进 lastSetParams 回放缓存，按已接收返回（与 App 侧桥一致）。
        if (effects.isEmpty()) return true;
        byte[] area = buildParamArea(name);
        boolean ok = false;
        for (Map.Entry<Integer, AudioEffect> en : effects.entrySet()) {
            try {
                int rc = (Integer) setParamMethod().invoke(en.getValue(), area, copy);
                if (rc == AudioEffect.SUCCESS) ok = true;
            } catch (Throwable t) {
                Log.w(TAG, "daemon setParam(" + name + ") failed (session="
                    + en.getKey() + "): " + t);
            }
        }
        return ok;
    }

    public synchronized byte[] getParam(String name, int capacity) {
        // capacity 来自 socket JSON，无上限直达分配是 root 进程 OOM 面。
        if (!nameOk(name) || capacity <= 0 || capacity > MAX_VALUE_BYTES
                || effects.isEmpty()) return null;
        AudioEffect e = effects.get(primarySession);
        if (e == null) e = effects.values().iterator().next();
        try {
            byte[] value = new byte[capacity];
            int rc = (Integer) getParamMethod().invoke(e, buildParamArea(name), value);
            if (rc <= 0) return null;
            if (rc < capacity) {
                byte[] out = new byte[rc];
                System.arraycopy(value, 0, out, 0, rc);
                return out;
            }
            return value;
        } catch (Throwable t) {
            Log.w(TAG, "daemon getParam(" + name + ") failed: " + t);
            return null;
        }
    }

    private void replayParamsLocked(AudioEffect e, int sessionId) {
        if (lastSetParams.isEmpty()) return;
        int applied = 0;
        for (Map.Entry<String, byte[]> en : lastSetParams.entrySet()) {
            try {
                int rc = (Integer) setParamMethod().invoke(
                    e, buildParamArea(en.getKey()), en.getValue());
                if (rc == AudioEffect.SUCCESS) applied++;
            } catch (Throwable t) {
                Log.w(TAG, "daemon replay(" + en.getKey() + ") failed (session="
                    + sessionId + "): " + t);
            }
        }
        Log.i(TAG, "daemon replay: session=" + sessionId
            + " params=" + applied + "/" + lastSetParams.size());
    }

    private Method setParamMethod() throws NoSuchMethodException {
        if (setParamBytesMethod == null) {
            Method m = AudioEffect.class.getMethod(
                "setParameter", byte[].class, byte[].class);
            m.setAccessible(true);
            setParamBytesMethod = m;
        }
        return setParamBytesMethod;
    }

    private Method getParamMethod() throws NoSuchMethodException {
        if (getParamBytesMethod == null) {
            Method m = AudioEffect.class.getMethod(
                "getParameter", byte[].class, byte[].class);
            m.setAccessible(true);
            getParamBytesMethod = m;
        }
        return getParamBytesMethod;
    }

    private byte[] buildParamArea(String name) {
        byte[] nameBytes = name.getBytes(java.nio.charset.Charset.forName("UTF-8"));
        if (nameBytes.length < 1 || nameBytes.length > 255) {
            throw new IllegalArgumentException("param name length out of range");
        }
        int raw = 4 + 1 + nameBytes.length;
        int psize = (raw + 3) & -4;
        byte[] out = new byte[psize];
        // [int32 0x100 小端][u8 nameLen][name][补零到 4 对齐]
        out[0] = (byte) (NAMED_PARAM_ID & 0xFF);
        out[1] = (byte) ((NAMED_PARAM_ID >> 8) & 0xFF);
        out[2] = (byte) ((NAMED_PARAM_ID >> 16) & 0xFF);
        out[3] = (byte) ((NAMED_PARAM_ID >> 24) & 0xFF);
        out[4] = (byte) nameBytes.length;
        System.arraycopy(nameBytes, 0, out, 5, nameBytes.length);
        return out;
    }

    /* -------------------------------------------------------- 会话枚举 */

    /**
     * 当前活跃会话（播放器段全量：含 Inactive 播放器，与 App 侧口径一致；
     * 名单过滤与 session 0 跳过在守望侧做）。
     *
     * AND-20：selfUid 传 App 的 ownerUid（不是守护进程的 root uid 0），
     * 由 SessionParser 连同 audioserver 一并排除。
     */
    public List<SessionParser.Entry> sessionList(int selfUid) {
        String policy = exec("/system/bin/dumpsys media.audio_policy");
        if (policy == null) return null;
        boolean policyOk = SessionParser.hasPlayerSection(policy);
        String audio = null;
        if (!policyOk) {
            audio = exec("/system/bin/dumpsys audio");
            if (audio == null || !SessionParser.hasAudioServiceSection(audio)) {
                // AND-06：特征段校验——失败输出不得被解析成「无会话」全量 detach。
                Log.w(TAG, "daemon sessions: dumpsys output lacks player section");
                return null;
            }
        }
        HashMap<Integer, String> pkgMap = packageMap();
        return SessionParser.parseMerged(policy, audio, selfUid, pkgMap);
    }

    private synchronized HashMap<Integer, String> packageMap() {
        long now = System.currentTimeMillis();
        HashMap<Integer, String> cached = pkgMapCache;
        if (cached != null && now - pkgMapAtMs < 60_000L) return cached;
        HashMap<Integer, String> map = new HashMap<>();
        String out = exec("/system/bin/pm list packages -U");
        if (out != null) {
            java.util.regex.Pattern pkg =
                java.util.regex.Pattern.compile("package:(\\S+)");
            java.util.regex.Pattern uidPat =
                java.util.regex.Pattern.compile("uid:(\\d+)");
            for (String line : out.split("\n")) {
                java.util.regex.Matcher pm = pkg.matcher(line);
                java.util.regex.Matcher um = uidPat.matcher(line);
                if (pm.find() && um.find()) {
                    try {
                        map.put(Integer.parseInt(um.group(1)), pm.group(1));
                    } catch (NumberFormatException ignored) {
                    }
                }
            }
        }
        if (!map.isEmpty()) {
            pkgMapCache = map;
            pkgMapAtMs = now;
        }
        return map;
    }

    /** root 直接执行（守护进程 uid=0，无需再 su）。4s 墙钟超时。 */
    private String exec(String cmd) {
        Process process = null;
        long t0 = SystemClock.elapsedRealtime();
        try {
            process = new ProcessBuilder("sh", "-c", cmd)
                .redirectErrorStream(true).start();
            final Process p = process;
            final StringBuilder out = new StringBuilder();
            Thread reader = new Thread(new Runnable() {
                @Override
                public void run() {
                    try {
                        java.io.BufferedReader br = new java.io.BufferedReader(
                            new java.io.InputStreamReader(p.getInputStream()));
                        String line;
                        while ((line = br.readLine()) != null) {
                            out.append(line).append('\n');
                        }
                    } catch (Throwable ignored) {
                    }
                }
            });
            reader.setDaemon(true);
            reader.start();
            if (!process.waitFor(4, TimeUnit.SECONDS)) {
                process.destroyForcibly();
                reader.join(200);
                Log.w(TAG, "daemon exec timeout ("
                    + (SystemClock.elapsedRealtime() - t0) + "ms): " + cmd);
                return null;
            }
            reader.join(300);
            // AND-06：非零退出 = 查询失败（null），调用方保持 attach 不动。
            int exit = process.exitValue();
            if (exit != 0) {
                Log.w(TAG, "daemon exec exit=" + exit + ": " + cmd);
                return null;
            }
            return out.toString();
        } catch (Throwable t) {
            Log.w(TAG, "daemon exec failed: " + cmd + ": " + t);
            return null;
        } finally {
            if (process != null) {
                try {
                    process.destroy();
                } catch (Throwable ignored) {
                }
            }
        }
    }

    /* ------------------------------------------------------------ 其它 */

    private void exemptHiddenApi() {
        if (hiddenApiExempted) return;
        try {
            // 与 App 侧同一套 double-reflection 豁免（boot classloader 路径）。
            Method forName = Class.class.getDeclaredMethod("forName", String.class);
            Method getDeclaredMethod = Class.class.getDeclaredMethod(
                "getDeclaredMethod", String.class, Class[].class);
            Class<?> vmRuntime = (Class<?>) forName.invoke(null, "dalvik.system.VMRuntime");
            Method getRuntime = (Method) getDeclaredMethod.invoke(
                (Object) vmRuntime, "getRuntime", new Class<?>[0]);
            Method setHiddenApiExemptions = (Method) getDeclaredMethod.invoke(
                (Object) vmRuntime, "setHiddenApiExemptions",
                new Class<?>[]{String[].class});
            Object runtime = getRuntime.invoke(null);
            setHiddenApiExemptions.invoke(
                runtime, new Object[]{new String[]{"Landroid/media/audiofx/AudioEffect;"}});
            hiddenApiExempted = true;
        } catch (Throwable t) {
            Log.w(TAG, "daemon hidden api exemption failed: " + t.getMessage());
        }
    }

    private String classify(Throwable t) {
        if (t instanceof SecurityException) return "denied";
        if (t instanceof IllegalArgumentException) return "unsupported";
        return "create_failed";
    }

    private Map<String, Object> reply(boolean ok, String error) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("ok", ok);
        if (error != null) m.put("error", error);
        return m;
    }
}
