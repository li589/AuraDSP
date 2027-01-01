package com.auradsp.app

import android.content.Context
import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.util.Base64
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStream
import java.nio.charset.Charset
import java.util.concurrent.TimeUnit

/**
 * Root 守望守护进程客户端（B5d 后台修正，2026-12-06）。
 *
 * 守护进程（android/daemon 源码 → assets/watch_daemon.dex）以 root
 * app_process 常驻，独立于 App 进程：App 退后台被 OEM 冻结（UID 级
 * cgroup.freeze）时，会话对账与效果句柄不受影响。
 *
 * 启动：首次 ping 失败时，把 asset 经 su 复制到 /data/local/tmp/auradsp/
 * 并用 setsid 拉起；之后每次命令都是 连接-发一行 JSON-读一行 JSON。
 * 抽象 socket 名 "auradsp-watch"（Linux abstract namespace，无需文件权限）。
 */
object WatchDaemonClient {
    private const val TAG = "AuraDSP"
    private const val SOCKET_NAME = "auradsp-watch"
    private const val DEX_ASSET = "watch_daemon.dex"
    private const val DEX_DIR = "/data/local/tmp/auradsp"
    private const val DEX_PATH = "$DEX_DIR/watch.dex"
    private const val DAEMON_CLASS = "com.auradsp.watch.WatchDaemon"

    private const val PING_TIMEOUT_MS = 1200
    private const val CMD_TIMEOUT_MS = 5000

    /** 与守护进程 WatchDaemon.PROTO_VERSION 同步递增（AND-22）。
     *  2 = 对端 uid 鉴权（AND-01）：守护进程启动参数带本进程 uid，且只认这个 uid 的连接。
     *  3 = 包巡检比较完整 UID，卸载重装后的旧守护进程自行退出（finding-20）。
     *  4 = 会话段头兼容 AudioTrack clients（A-05）。 */
    private const val DAEMON_PROTO = 4

    data class Reply(val ok: Boolean, val json: JSONObject?)

    /** 守护进程可达（socket 能应答 ping）。 */
    fun ping(): Boolean = request(JSONObject().put("cmd", "ping"), PING_TIMEOUT_MS)?.ok == true

    /** 确保守护进程在位后下发 start（幂等）；返回 false = 起不来。 */
    @Synchronized
    fun ensureAndStart(context: Context, uids: IntArray): Boolean {
        val pingReply = request(JSONObject().put("cmd", "ping"), PING_TIMEOUT_MS)
        if (pingReply?.ok == true) {
            // AND-22：旧版守护进程在位时新 dex 永不部署。版本不符
            // （含无 proto 字段的老版本）先 stop 旧进程再拉新 dex；
            // stop 后等 socket 释放，避免新实例绑定失败自退。
            val proto = pingReply.json?.optInt("proto", 0) ?: 0
            if (proto != DAEMON_PROTO) {
                Log.i(TAG, "watch daemon proto $proto != $DAEMON_PROTO, upgrading")
                stop()
                repeat(20) {
                    if (!ping()) return@repeat
                    Thread.sleep(100)
                }
                if (ping() || !spawnDaemon(context)) return false
            }
        } else if (pingReply != null) {
            // RV18-APP-10：有应答但 ok=false = 旧守护进程在位且 owner
            // uid 不是本进程（卸载重装后新 uid）。它靠 60s 包巡检
            // 自行退出；此时 spawn 新实例必因 socket 被占自退。
            // 短暂轮询等它退出再 spawn，而不是一次失败就放弃。
            var spawned = false
            for (attempt in 0 until 6) {
                Thread.sleep(2000)
                val retry = request(JSONObject().put("cmd", "ping"), PING_TIMEOUT_MS)
                if (retry?.ok == true) {
                    spawned = true
                    break
                }
                if (retry == null && spawnDaemon(context)) {
                    spawned = true
                    break
                }
            }
            if (!spawned) return false
        } else if (!spawnDaemon(context)) {
            return false
        }
        val r = request(
            JSONObject().put("cmd", "start").put("uids", toJsonArray(uids)),
            CMD_TIMEOUT_MS,
        ) ?: return false
        if (!r.ok) Log.w(TAG, "watch daemon start failed: ${r.json?.optString("error")}")
        return r.ok
    }

    fun updateUids(uids: IntArray): Boolean =
        request(JSONObject().put("cmd", "uids").put("uids", toJsonArray(uids)), CMD_TIMEOUT_MS)?.ok == true

    fun stop(): Boolean = request(JSONObject().put("cmd", "stop"), CMD_TIMEOUT_MS)?.ok == true

    fun status(): JSONObject? =
        request(JSONObject().put("cmd", "status"), CMD_TIMEOUT_MS)?.takeIf { it.ok }?.json

    fun setParam(name: String, value: ByteArray?): Boolean {
        if (!ParamGuard.nameOk(name) || !ParamGuard.valueOk(value)) return false
        val b64 = Base64.encodeToString(value ?: ByteArray(0), Base64.NO_WRAP)
        val r = request(
            JSONObject().put("cmd", "param").put("name", name).put("value", b64), 3000)
        return r?.ok == true
    }

    fun getParam(name: String, capacity: Int): ByteArray? {
        if (!ParamGuard.nameOk(name) || !ParamGuard.capacityOk(capacity)) return null
        val r = request(
            JSONObject().put("cmd", "getparam").put("name", name)
                .put("capacity", capacity), 3000) ?: return null
        if (!r.ok) return null
        val b64 = r.json?.optString("value", "").orEmpty()
        if (b64.isEmpty()) return null
        return Base64.decode(b64, Base64.NO_WRAP)
    }

    private fun toJsonArray(uids: IntArray): JSONArray {
        val arr = JSONArray()
        for (uid in uids) arr.put(uid)
        return arr
    }

    /* ------------------------------------------------------------ 进程拉起 */

    private fun spawnDaemon(context: Context): Boolean {
        return try {
            val dexFile = java.io.File(context.filesDir, DEX_ASSET)
            context.assets.open(DEX_ASSET).use { input ->
                dexFile.outputStream().use { input.copyTo(it) }
            }
            val script = buildString {
                append("mkdir -p ").append(DEX_DIR).append("; ")
                append("cp '").append(dexFile.absolutePath).append("' ").append(DEX_PATH).append("; ")
                append("chmod 600 ").append(DEX_PATH).append("; ")
                // 不做旧实例清理：抽象 socket 随进程死亡自动释放，能走到这里
                // 说明上次 ping 已失败；若确有卡死残留，新实例绑定会失败自退，
                // 不在脚本里用 pkill——它会把包含同字串的 su shell 自己杀掉。
                // AND-01：把本进程 uid 作为守护进程的唯一所有者带进去
                // （纯数字，无需转义）。守护进程只认这个 uid 的连接。
                append("setsid sh -c 'CLASSPATH=").append(DEX_PATH)
                    .append(" exec app_process /system/bin ").append(DAEMON_CLASS)
                    .append(" ").append(android.os.Process.myUid())
                    .append("' </dev/null >/dev/null 2>&1 & ")
                append("echo SPAWNED")
            }
            val process = ProcessBuilder("su", "-c", script)
                .redirectErrorStream(true).start()
            // AND-22：读输出走读线程，waitFor 超时才真正可达——
            // 此前 readText() 等 EOF，su 挂死时 6s 超时形同虚设，
            // 还堵住单 rootExecutor。输出有界（只认 SPAWNED 标记）。
            val out = StringBuilder()
            val reader = Thread {
                runCatching {
                    process.inputStream.bufferedReader().forEachLine { line ->
                        synchronized(out) {
                            if (out.length < 8192) out.appendLine(line)
                        }
                    }
                }
            }.apply {
                isDaemon = true
                start()
            }
            if (!process.waitFor(6, TimeUnit.SECONDS)) {
                process.destroyForcibly()
                reader.join(200)
                Log.w(TAG, "watch daemon spawn timeout")
                return false
            }
            reader.join(300)
            val outText = synchronized(out) { out.toString() }
            if (process.exitValue() != 0 || !outText.contains("SPAWNED")) {
                Log.w(TAG, "watch daemon spawn rejected: ${outText.trim().take(200)}")
                return false
            }
            // 等抽象 socket 就绪（dex 加载 + ART 初始化，通常 <1s）。
            repeat(30) {
                if (ping()) {
                    Log.i(TAG, "watch daemon ready")
                    return true
                }
                Thread.sleep(100)
            }
            Log.w(TAG, "watch daemon not reachable after spawn")
            false
        } catch (t: Throwable) {
            Log.w(TAG, "watch daemon spawn failed: ${t.message}")
            false
        }
    }

    /* -------------------------------------------------------------- IPC */

    private fun request(cmd: JSONObject, timeoutMs: Int): Reply? {
        var socket: LocalSocket? = null
        return try {
            val s = LocalSocket()
            socket = s
            s.connect(
                LocalSocketAddress(SOCKET_NAME, LocalSocketAddress.Namespace.ABSTRACT))
            s.soTimeout = timeoutMs
            val out: OutputStream = s.outputStream
            out.write((cmd.toString() + "\n").toByteArray(Charset.forName("UTF-8")))
            out.flush()
            val reader = BufferedReader(
                InputStreamReader(s.inputStream, Charset.forName("UTF-8")))
            val line = reader.readLine() ?: return null
            val json = JSONObject(line)
            Reply(json.optBoolean("ok", false), json)
        } catch (t: Throwable) {
            // 未就绪/守护进程退出：静默（调用方按失败处理，下次会重新拉起）。
            null
        } finally {
            try {
                socket?.close()
            } catch (_: Throwable) {
            }
        }
    }
}
