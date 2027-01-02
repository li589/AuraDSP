package com.auradsp.app

import android.media.audiofx.AudioEffect
import android.util.Log
import java.lang.reflect.Method
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Root 模式的效果 attach 桥（B5c 经典 / B5d 增强）。
 *
 * 进程模型：AudioEffect 句柄由 App 进程创建，经 binder 让 AudioFlinger
 * 把效果实例挂到目标会话上；DSP 实际运行在 audioserver/效果 HAL 进程
 * （libauradsp_effect.so）。App 进程死亡 => 效果自动释放、恢复原声，
 * 不需要守护进程。
 *
 * 句柄模型（B5d）：
 *  - 经典模式 attach 到 session 0（全局后混音）；
 *  - 增强模式按会话表逐个 attach 到名单内 app 的活跃 session（>0），
 *    名单外会话不 attach = 直通。
 *  - 多个句柄并存；参数下发广播到全部句柄（新实例需要全量回放），
 *    getParam 从主句柄（首个 attach 且仍在）读 viz/LiveProg 遥测。
 *  - AOSP AudioFlinger::createEffect 对非 0 session 不校验归属，但禁止
 *    AUXILIARY 类型；我们的描述符是 INSERT（Exports.cpp），满足条件。
 *
 * 所有调用都可能阻塞（binder + 效果 HAL open），调用方放 IO 线程。
 */
object RootEffectBridge {
    private const val TAG = "AuraDSP"

    /** 标准 EQ 类型 UUID（与 ksu_module/post-fs-data.sh 的 xml 注入一致）。 */
    private val TYPE_UUID: UUID = UUID.fromString("0bed4300-ddd6-11db-8f34-0002a5d5c51b")

    /** AuraDSP 实现 UUID（hal/effect/Exports.cpp 的 impl UUID）。 */
    private val IMPL_UUID: UUID = UUID.fromString("a1c9d2e4-7f3b-4b8e-9d21-6e5a4c3b2f10")

    /** Named-parameter funnel id（hal Engine.h VendorParamId::kNamedParam）。 */
    private const val NAMED_PARAM_ID = 0x100
    private const val STAGE_DIR = "/data/misc/audioserver/auradsp"

    /** session → 效果句柄（插入序保留；首个即 viz/LiveProg 遥测主句柄）。 */
    private val effects = LinkedHashMap<Int, AudioEffect>()
    private var primarySession = -1

    /**
     * HAL 侧的 release（销毁效果实例）必须离开控制线程执行：
     * 真机实测（2026-12-05，force-stop 出声应用后）release 曾在
     * AudioFlinger/HAL 侧卡住数十秒，而 root_effect 通道是单线程
     * 执行器——同步 release 会把后续会话轮询和参数回读全部堵死。
     * 句柄表与 enabled=false 仍同步完成（立即停止出声），release 交给这里。
     */
    private val releaseExecutor: ExecutorService =
        Executors.newSingleThreadExecutor { r ->
            Thread(r, "auradsp-effect-reaper").apply { isDaemon = true }
        }

    /** 最近一次 SET 的参数值（name → 值区字节）：新句柄创建后按序回放。
     *  有界缓存（AND-18）：条数/总字节超限淘汰最旧，不无限膨胀。 */
    private val lastSetParams = BoundedParamCache()

    @Volatile
    private var hiddenApiExempted = false

    /**
     * 模块部署探测：效果库是否已进 /vendor/lib64/soundfx。
     * 该目录全局可读（vendor_file），不需要 root 即可 stat——比
     * /data/adb/modules（应用无权访问）可靠。
     */
    fun effectLibPresent(): Boolean = try {
        java.io.File("/vendor/lib64/soundfx/libauradsp_effect.so").exists()
    } catch (_: Throwable) {
        false
    }

    private fun releaseHandleLocked(sessionId: Int, e: AudioEffect) {
        effects.remove(sessionId)
        if (primarySession == sessionId) primarySession = -1
        pickPrimaryLocked()
        try {
            e.enabled = false
        } catch (_: Throwable) {
        }
        releaseExecutor.execute {
            try {
                e.release()
            } catch (t: Throwable) {
                Log.w(TAG, "root effect release failed (session=$sessionId): ${t.message}")
            }
        }
    }

    private fun pickPrimaryLocked() {
        if (primarySession == -1 || !effects.containsKey(primarySession)) {
            primarySession = effects.keys.firstOrNull() ?: -1
        }
    }

    private fun classify(t: Throwable): String = when (t) {
        is SecurityException -> "denied"
        is IllegalArgumentException -> "unsupported"
        is UnsupportedOperationException -> "unsupported"
        else -> "create_failed"
    }

    /**
     * `AudioEffect(UUID, UUID, int, int)` 是 @hide（SDK stub 只剩无参构造）。
     * 先经 VMRuntime 解除该类的 hidden API 限制，再反射构造——
     * 与 MiniAttach 在 app_process 里验证过的路径同源，只是对象落在
     * App 进程（效果句柄生命周期跟随本进程）。
     */
    private fun exemptHiddenApi() {
        if (hiddenApiExempted) return
        HiddenApiExempt.ensure("Landroid/media/audiofx/AudioEffect;")
        hiddenApiExempted = true
    }

    private fun createEffect(sessionId: Int, priority: Int): AudioEffect {
        exemptHiddenApi()
        val ctor = AudioEffect::class.java.getDeclaredConstructor(
            UUID::class.java,
            UUID::class.java,
            Int::class.javaPrimitiveType,
            Int::class.javaPrimitiveType,
        )
        ctor.isAccessible = true
        return ctor.newInstance(TYPE_UUID, IMPL_UUID, priority, sessionId) as AudioEffect
    }

    /**
     * 挂载效果并启用。同会话重复调用幂等（重新 enable）。
     * 增强模式会对多个 session 各调一次；经典模式仍是 session 0 单句柄。
     */
    @Synchronized
    fun attach(sessionId: Int, priority: Int): Map<String, Any?> {
        if (!effectLibPresent()) {
            return mapOf("attached" to false, "error" to "no_module")
        }
        effects[sessionId]?.let { e ->
            return try {
                e.enabled = true
                mapOf("attached" to true, "enabled" to true, "session" to sessionId)
            } catch (_: Throwable) {
                // 句柄已随会话释放/失效：清掉后按新挂载处理。
                releaseHandleLocked(sessionId, e)
                createAndEnableLocked(sessionId, priority)
            }
        }
        return createAndEnableLocked(sessionId, priority)
    }

    private fun createAndEnableLocked(sessionId: Int, priority: Int): Map<String, Any?> {
        return try {
            val e = createEffect(sessionId, priority)
            e.enabled = true
            effects[sessionId] = e
            pickPrimaryLocked()
            // 新实例从引擎缺省链起步：立刻回放最近一次的全量参数。
            replayParamsLocked(e, sessionId)
            Log.i(
                TAG,
                "root effect attached: session=$sessionId enabled=${e.enabled} " +
                    "active=${effects.size}",
            )
            mapOf("attached" to true, "enabled" to e.enabled, "session" to sessionId)
        } catch (t: Throwable) {
            Log.w(TAG, "root effect attach failed (session=$sessionId): $t")
            mapOf("attached" to false, "error" to classify(t))
        }
    }

    /** 把 [lastSetParams] 全部应用到单个句柄（新 attach 用；幂等）。 */
    private fun replayParamsLocked(e: AudioEffect, sessionId: Int) {
        if (lastSetParams.size == 0) return
        val area = HashMap<String, ByteArray>(lastSetParams.size)
        var applied = 0
        for ((name, value) in lastSetParams.snapshot()) {
            try {
                val bytesArea = area.getOrPut(name) { buildParamArea(name) }
                if (setParamBytesMethod.invoke(e, bytesArea, value) as Int ==
                    AudioEffect.SUCCESS
                ) applied++
            } catch (t: Throwable) {
                Log.w(TAG, "root effect replay($name) failed (session=$sessionId): ${t.message}")
            }
        }
        Log.i(TAG, "root effect replay: session=$sessionId params=$applied/${lastSetParams.size}")
    }

    /** 释放指定会话的句柄（增强模式会话结束/移出名单）。 */
    @Synchronized
    fun detachSession(sessionId: Int): Boolean {
        val e = effects[sessionId] ?: return false
        val t0 = android.os.SystemClock.elapsedRealtime()
        releaseHandleLocked(sessionId, e)
        pickPrimaryLocked()
        Log.i(
            TAG,
            "root effect detached: session=$sessionId active=${effects.size} " +
                "ms=${android.os.SystemClock.elapsedRealtime() - t0}",
        )
        return true
    }

    @Synchronized
    fun detach() {
        val snapshot = effects.entries.toList()
        for ((sid, e) in snapshot) releaseHandleLocked(sid, e)
        primarySession = -1
        Log.i(TAG, "root effect detached (all)")
    }

    @Synchronized
    fun setEnabled(enabled: Boolean): Boolean {
        if (effects.isEmpty()) return false
        var ok = true
        for ((sid, e) in effects) {
            try {
                e.enabled = enabled
            } catch (t: Throwable) {
                ok = false
                Log.w(TAG, "root effect setEnabled failed (session=$sid): ${t.message}")
            }
        }
        return ok
    }

    /**
     * 参数下发（Root 参数通道 v1）：广播到全部句柄。新 attach 的会话实例
     * 从引擎缺省链起步，全量回放必须覆盖到它；对已有实例重复下发是幂等的。
     * name 放参数区、值区只放 value：
     * 参数区 = [int32 0x100][u8 nameLen][name][补零到 4 对齐]。
     * 走 AudioEffect 的 @hide setParameter(byte[], byte[])——framework 会
     * 把它包成 legacy effect_param_t 塞进 AIDL VendorExtension 透传。
     */
    @Synchronized
    fun setParam(name: String, value: ByteArray?): Boolean {
        // AND-18：入口限额先行。超长 name 此前在 buildParamArea 抛错
        // 穿透 executor 使结果悬挂；超大 value 直达 HAL 也必然被拒。
        if (!ParamGuard.nameOk(name) || !ParamGuard.valueOk(value)) {
            Log.w(TAG, "root effect setParam rejected: bad name/value size")
            return false
        }
        // 缓存最近一次 SET（含尚无句柄时的待命期写入）：守望线程新 attach
        // 的会话实例据此回放，不依赖 Dart 侧再次全量推送。
        lastSetParams.put(name, (value ?: ByteArray(0)).copyOf())
        // 无活句柄时参数已进回放缓存（增强模式待命/新会话 attach 后
        // 会自动回放），按「已接收」返回，HRIR 等一次性资源不误报失败。
        if (effects.isEmpty()) return true
        val area = buildParamArea(name)
        var ok = false
        for ((sid, e) in effects) {
            try {
                if (setParamBytesMethod.invoke(e, area, value ?: ByteArray(0)) as Int ==
                    AudioEffect.SUCCESS
                ) ok = true
            } catch (t: Throwable) {
                Log.w(TAG, "root effect setParam($name) failed (session=$sid): ${t.message}")
            }
        }
        return ok
    }

    /**
     * 参数回读：从主句柄（首个 attach 且仍在）读，返回 value 区的 capacity
     * 字节；失败返回 null。viz.frame / liveprog.status 走这条通道。
     */
    @Synchronized
    fun getParam(name: String, capacity: Int): ByteArray? {
        val e = effects[primarySession] ?: effects.values.firstOrNull() ?: return null
        // AND-18：capacity 无上限直达 ByteArray 分配，先按 HAL vsize 上限钳住。
        if (!ParamGuard.nameOk(name) || !ParamGuard.capacityOk(capacity)) return null
        return try {
            val value = ByteArray(capacity)
            // JNI native_getParameter 成功时返回读回的 vsize（>0），失败返回负错误码。
            val rc = getParamBytesMethod.invoke(e, buildParamArea(name), value) as Int
            if (rc <= 0) return null
            if (rc < capacity) value.copyOf(rc) else value
        } catch (t: Throwable) {
            Log.w(TAG, "root effect getParam($name) failed: ${t.message}")
            null
        }
    }

    private fun int32LE(v: Int): ByteArray = byteArrayOf(
        (v and 0xFF).toByte(),
        ((v ushr 8) and 0xFF).toByte(),
        ((v ushr 16) and 0xFF).toByte(),
        ((v ushr 24) and 0xFF).toByte(),
    )

    /** 参数区：[int32 0x100][u8 nameLen][name UTF-8]，补零到 4 字节对齐。 */
    private fun buildParamArea(name: String): ByteArray {
        val nameBytes = name.toByteArray(Charsets.UTF_8)
        require(nameBytes.size in 1..255) { "param name length out of range" }
        val raw = 4 + 1 + nameBytes.size
        val psize = (raw + 3) and -4
        val out = ByteArray(psize)
        System.arraycopy(int32LE(NAMED_PARAM_ID), 0, out, 0, 4)
        out[4] = nameBytes.size.toByte()
        System.arraycopy(nameBytes, 0, out, 5, nameBytes.size)
        return out
    }

    private val setParamBytesMethod: Method by lazy {
        AudioEffect::class.java.getMethod(
            "setParameter", ByteArray::class.java, ByteArray::class.java)
    }

    private val getParamBytesMethod: Method by lazy {
        AudioEffect::class.java.getMethod(
            "getParameter", ByteArray::class.java, ByteArray::class.java)
    }

    /**
     * 增强模式会话表：su 身份跑 `dumpsys media.audio_policy`（+ Android 13+
     * 补 `dumpsys audio`），复用 [SessionDump] 解析（root 不需要 DUMP 授权）。
     * 包名映射经 `pm list packages -U` 一次取全量并缓存 60s，避免每 2s
     * 轮询都跑两条 shell 命令。
     *
     * 返回值区分两种「没有会话」：null = su/dumpsys 失败（未知，调用方
     * 必须保持现有 attach 不动，不能按「无会话」全部释放）；空列表 =
     * 查询成功且当前确实没有活跃会话。
     */
    fun sessions(): List<Map<String, Any?>>? {
        val started = android.os.SystemClock.elapsedRealtime()
        val policy = rootExec("dumpsys media.audio_policy") ?: return null
        val policyOk = SessionDump.hasPlayerSection(policy)
        var audio: String? = null
        var audioOk = false
        if (!policyOk) {
            audio = rootExec("dumpsys audio")
            audioOk = audio != null && SessionDump.hasAudioServiceSection(audio)
            if (!audioOk) {
                // AND-06：退出码已在 rootExec 把关，这里再验特征段——su
                // 授权页/错误文本即便退出码为 0 也不能被解析成「确无会话」
                // 全量 detach。
                Log.w(TAG, "root sessions: dumpsys output lacks player/audio section")
                return null
            }
        }
        val pkgMap = packageMap()
        val selfUid = android.os.Process.myUid()
        val parsed = SessionDump.parseMerged(policy, audio, selfUid) { uid -> pkgMap[uid] }
        Log.i(
            TAG,
            "root sessions: n=${parsed.size} policyOk=$policyOk audioOk=$audioOk " +
                "ms=${android.os.SystemClock.elapsedRealtime() - started}",
        )
        return parsed.map {
            mapOf(
                "sessionId" to it.sessionId,
                "uid" to it.uid,
                "packageName" to it.packageName,
                "usage" to it.usage,
                "captureAllowed" to it.captureAllowed,
            )
        }
    }

    private var pkgMapCache: HashMap<Int, String>? = null
    private var pkgMapAtMs = 0L

    @Synchronized
    private fun packageMap(): HashMap<Int, String> {
        val now = System.currentTimeMillis()
        pkgMapCache?.let { cached ->
            if (now - pkgMapAtMs < 60_000L) return cached
        }
        val map = HashMap<Int, String>()
        rootExec("pm list packages -U")?.lineSequence()?.forEach { line ->
            val pkg = Regex("""package:(\S+)""").find(line)?.groupValues?.get(1)
            val uid = Regex("""uid:(\d+)""").find(line)?.groupValues?.get(1)?.toIntOrNull()
            if (pkg != null && uid != null) map[uid] = pkg
        }
        if (map.isNotEmpty()) {
            pkgMapCache = map
            pkgMapAtMs = now
        }
        return map
    }

    /** su 执行并取 stdout（默认 4s 墙钟超时；读线程防 waitFor 被管道卡死）。 */
    private fun rootExec(cmd: String, timeoutMs: Long = 4000): String? {
        var process: Process? = null
        val t0 = android.os.SystemClock.elapsedRealtime()
        return try {
            process = ProcessBuilder("su", "-c", cmd).redirectErrorStream(true).start()
            val out = StringBuilder()
            val reader = Thread {
                runCatching {
                    process.inputStream.bufferedReader().forEachLine { out.appendLine(it) }
                }
            }.apply {
                isDaemon = true
                start()
            }
            if (!process.waitFor(timeoutMs, TimeUnit.MILLISECONDS)) {
                process.destroyForcibly()
                reader.join(200)
                Log.w(
                    TAG,
                    "root exec timeout (${android.os.SystemClock.elapsedRealtime() - t0}ms): $cmd",
                )
                null
            } else {
                reader.join(300)
                val ms = android.os.SystemClock.elapsedRealtime() - t0
                if (ms > 800) Log.i(TAG, "root exec slow: ${ms}ms $cmd")
                // AND-06：非零退出 = 查询失败（null），绝不把错误输出当
                // 成功结果解析——sessions() 的契约是失败保持 attach。
                val exit = process.exitValue()
                if (exit != 0) {
                    Log.w(TAG, "root exec exit=$exit: $cmd")
                    null
                } else {
                    out.toString()
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "root exec failed: $cmd: ${t.message}")
            null
        } finally {
            runCatching { process?.destroy() }
        }
    }

    /**
     * A-04/A-05：Root 模式文件型效果（卷积 IR / DDC）中转。
     *
     * HAL 引擎运行在 audioserver 进程（u:r:audioserver:s0），读不到 App
     * 私有目录 /data/user/0/...。这里把文件经 root 复制到
     * /data/misc/audioserver/auradsp/（audioserver 自己的数据目录，SELinux
     * 允许其读取），返回 HAL 可打开的路径。内容 SHA-256 命名，同一文件
     * 重复加载复用；空路径/失败返回 null。
     */
    fun stageFile(path: String): String? {
        val src = path.trim()
        if (src.isEmpty()) return ""
        if (src.startsWith(STAGE_DIR + "/")) return src
        val ext = try {
            val name = src.substringAfterLast('/').substringAfterLast('\\')
            val dot = name.lastIndexOf('.')
            if (dot > 0 && name.length - dot <= 9) {
                name.substring(dot).filter { it.isLetterOrDigit() || it == '.' }
            } else ""
        } catch (_: Throwable) {
            ""
        }
        val hash = try {
            val md = java.security.MessageDigest.getInstance("SHA-256")
            val f = java.io.File(src)
            if (f.isFile && f.canRead()) {
                f.inputStream().use { input ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        md.update(buf, 0, n)
                    }
                }
            } else {
                md.update(src.toByteArray(Charsets.UTF_8))
            }
            md.digest().joinToString("") {
                (it.toInt() and 0xFF).toString(16).padStart(2, '0')
            }.substring(0, 24)
        } catch (_: Throwable) {
            Integer.toHexString(src.hashCode())
        }
        val dest = "$STAGE_DIR/auradsp-$hash$ext"
        val qSrc = shellQuote(src)
        val qDest = shellQuote(dest)
        val qTmp = shellQuote("$dest.tmp")
        val qDir = shellQuote(STAGE_DIR)
        val script = buildString {
            append("mkdir -p ").append(qDir)
            append(" && chown audioserver:audioserver ").append(qDir)
            append(" && chmod 0700 ").append(qDir)
            append(" && cp -f ").append(qSrc).append(" ").append(qTmp)
            append(" && chown audioserver:audioserver ").append(qTmp)
            append(" && chmod 0644 ").append(qTmp)
            append(" && (chcon u:object_r:audioserver_data_file:s0 ").append(qTmp)
                .append(" 2>/dev/null || restorecon ").append(qTmp)
                .append(" 2>/dev/null || true)")
            append(" && mv -f ").append(qTmp).append(" ").append(qDest)
            append(" && find ").append(qDir)
                .append(" -type f -name 'auradsp-*' -mmin +10080 -delete 2>/dev/null || true")
            append("; echo STAGED")
        }
        val out = rootExec(script, 15000)
        if (out != null && out.contains("STAGED")) {
            Log.i(TAG, "root stage: $src -> $dest")
            return dest
        }
        // App 本身以 root 运行时（部分 KSU 设备）su 不可用也可直接落盘。
        if (android.os.Process.myUid() == 0) {
            try {
                val dir = java.io.File(STAGE_DIR)
                dir.mkdirs()
                java.io.File(src).copyTo(java.io.File(dest), overwrite = true)
                java.io.File(dest).setReadable(true, false)
                Log.i(TAG, "root stage direct: $src -> $dest")
                return dest
            } catch (t: Throwable) {
                Log.w(TAG, "root stage direct failed: ${t.message}")
            }
        }
        Log.w(TAG, "root stage failed: $src")
        return null
    }

    private fun shellQuote(s: String): String = "'" + s.replace("'", "'\\''") + "'"

    @Synchronized
    fun status(): Map<String, Any?> {
        val enabled = effects.values.any {
            try {
                it.enabled
            } catch (_: Throwable) {
                false
            }
        }
        return mapOf(
            "attached" to effects.isNotEmpty(),
            "enabled" to enabled,
            "session" to primarySession,
            "sessions" to effects.keys.toList(),
        )
    }
}
