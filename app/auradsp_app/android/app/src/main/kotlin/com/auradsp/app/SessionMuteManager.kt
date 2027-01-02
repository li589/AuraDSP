package com.auradsp.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.media.AudioPlaybackConfiguration
import android.media.audiofx.AudioEffect
import android.media.audiofx.DynamicsProcessing
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock

/**
 * 逐会话静音原声（Rootless 附加模式 / Rootless Shizuku 模式）。
 *
 * 目标：AudioPlaybackCapture 抓到的是「原声 + 处理声重放」的前提；要避免
 * 双重音频，必须把正在被捕获的原始播放会话静音。实现与 RootlessJamesDSP
 * 的 rootless 模式同源：给每个活跃播放会话挂一个系统内置的静音
 * AudioEffect（DynamicsProcessing 输入增益 -200 dB；不可用时回退隐藏
 * Volume 效果 UUID），不改媒体/通知/闹钟流音量。
 *
 * 会话表来源（按优先级）：
 *  1. 本应用持有 DUMP 权限时直接 binder dump `media.audio_policy` +
 *     `audio`（无需 Shizuku 服务在跑；可由一次性 ADB `pm grant` 或
 *     Shizuku 授权自动获得）；
 *  2. Shizuku 已授权时经 Shizuku shell dump（Shizuku 模式）。
 * Android 13+ audio_policy 不再含播放器段，活跃播放会话从 `dumpsys audio`
 * 的 PlaybackActivityMonitor `AudioPlaybackConfiguration` 行解析，捕获
 * 白名单仍取自 audio_policy。
 * 另外始终监听 `ACTION_OPEN/CLOSE_AUDIO_EFFECT_CONTROL_SESSION` 广播，
 * 在拿不到 dump 权限时仍可为主动广播控制会话的应用静音。
 *
 * 边界（与 RootlessJamesDSP 一致）：部分应用禁止被捕获（DRM）或系统
 * 拒绝挂效果时，可能出现原声残留/丢音；只记录日志并跳过该会话，不中断
 * 捕获泵。
 */
object SessionMuteManager {
    private const val TAG = "AuraDSP"
    private const val POLL_INTERVAL_MS = 700L
    private const val RETRY_COOLDOWN_MS = 2000L

    private val volumeHiddenTypeUuid =
        UUID.fromString("09e8ede0-ddde-11db-b4f6-0002a5d5c51b")
    private val effectTypeNullUuid =
        UUID.fromString("ec7178ec-e5e1-4432-a3f4-4657e6795210")

    private val lock = Any()
    private val effects = LinkedHashMap<Int, AudioEffect>()
    private val effectPkgs = HashMap<Int, String>()
    private val failedAt = HashMap<Int, Long>()
    private val wakeLock = ReentrantLock()
    private val wakeSignal = wakeLock.newCondition()
    private val reaper = Executors.newSingleThreadExecutor { r ->
        Thread(r, "auradsp-session-mute-reaper").apply { isDaemon = true }
    }

    @Volatile
    private var running = false

    @Volatile
    private var appContext: Context? = null

    @Volatile
    private var targetUids: Set<Int>? = null

    @Volatile
    private var audioManager: AudioManager? = null

    private var playbackCallback: AudioManager.AudioPlaybackCallback? = null
    private var controlReceiver: BroadcastReceiver? = null
    private var watcher: Thread? = null

    @Volatile
    var lastError: String? = null
        private set

    val attachedCount: Int
        get() = synchronized(lock) { effects.size }

    /** 当前是否在逐会话静音守护中（服务状态/诊断用）。 */
    val isRunning: Boolean
        get() = running

    /** 当前应用是否持有 DUMP 权限（会话表直读前置）。 */
    fun hasDumpPermission(context: Context): Boolean =
        SessionDump.hasDumpPermission(context)

    /**
     * 开始逐会话静音。[uids] 为空/null = 静音全部可捕获 usage 的会话；
     * 非空 = 只静音名单内 uid 的会话（Shizuku 模式白名单）。
     */
    fun start(context: Context, uids: Set<Int>?) {
        val app = context.applicationContext
        synchronized(lock) {
            stopLocked()
            appContext = app
            targetUids = if (uids != null && uids.isNotEmpty()) uids.toSet() else null
            lastError = null
            failedAt.clear()
            running = true
            val am = app.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            audioManager = am
            val cb = object : AudioManager.AudioPlaybackCallback() {
                override fun onPlaybackConfigChanged(
                    configs: MutableList<AudioPlaybackConfiguration>?,
                ) {
                    wake()
                }
            }
            playbackCallback = cb
            runCatching {
                am?.registerAudioPlaybackCallback(cb, Handler(Looper.getMainLooper()))
            }
            val recv = object : BroadcastReceiver() {
                override fun onReceive(c: Context?, intent: Intent?) {
                    when (intent?.action) {
                        AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION -> {
                            val sid = intent.getIntExtra(AudioEffect.EXTRA_AUDIO_SESSION, -1)
                            val pkg = intent.getStringExtra(AudioEffect.EXTRA_PACKAGE_NAME)
                            if (sid > 0) handleControlOpen(app, sid, pkg)
                        }
                        AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION -> {
                            val sid = intent.getIntExtra(AudioEffect.EXTRA_AUDIO_SESSION, -1)
                            if (sid > 0) releaseSession(sid)
                        }
                    }
                }
            }
            controlReceiver = recv
            val filter = IntentFilter().apply {
                addAction(AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION)
                addAction(AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION)
            }
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    app.registerReceiver(recv, filter, Context.RECEIVER_EXPORTED)
                } else {
                    @Suppress("DEPRECATION")
                    app.registerReceiver(recv, filter)
                }
            }
            val t = Thread({ watchLoop() }, "auradsp-session-mute")
            t.isDaemon = true
            watcher = t
            t.start()
        }
    }

    fun stop() {
        synchronized(lock) {
            stopLocked()
        }
    }

    private fun stopLocked() {
        running = false
        wake()
        val app = appContext
        playbackCallback?.let { cb ->
            runCatching {
                audioManager?.unregisterAudioPlaybackCallback(cb)
            }
        }
        playbackCallback = null
        controlReceiver?.let { recv ->
            runCatching { app?.unregisterReceiver(recv) }
        }
        controlReceiver = null
        val t = watcher
        watcher = null
        if (t != null && t != Thread.currentThread()) {
            t.interrupt()
            runCatching { t.join(300) }
        }
        appContext = null
        targetUids = null
        audioManager = null
        failedAt.clear()
        val snapshot = effects.values.toList()
        effects.clear()
        effectPkgs.clear()
        for (e in snapshot) releaseEffect(e)
    }

    private fun wake() {
        wakeLock.lock()
        try {
            wakeSignal.signalAll()
        } finally {
            wakeLock.unlock()
        }
    }

    private fun watchLoop() {
        while (running) {
            try {
                syncNow()
            } catch (t: Throwable) {
                lastError = t.message ?: t.javaClass.simpleName
                Log.w(TAG, "session mute sync failed: ${t.message}")
            }
            wakeLock.lock()
            try {
                if (!running) return
                runCatching { wakeSignal.await(POLL_INTERVAL_MS, TimeUnit.MILLISECONDS) }
            } finally {
                wakeLock.unlock()
            }
        }
    }

    private fun syncNow() {
        val app = appContext ?: return
        if (!running) return
        val dumps = loadDumps(app) ?: return
        val pm = app.packageManager
        val selfUid = Process.myUid()
        val entries = SessionDump.parseMerged(
            dumps.first,
            dumps.second,
            dumps.third,
            selfUid,
        ) { uid ->
            runCatching { pm.getPackagesForUid(uid)?.firstOrNull() }.getOrNull()
        }
        val wanted = HashMap<Int, String>()
        val uids = targetUids
        for (entry in entries) {
            if (!SessionDump.isRecordableUsage(entry.usage)) continue
            if (uids != null && !uids.contains(entry.uid)) continue
            if (entry.sessionId <= 0) continue
            wanted[entry.sessionId] = entry.packageName
        }
        val now = System.currentTimeMillis()
        val desiredIds = wanted.keys
        val stale = synchronized(lock) {
            effects.keys.filter { it !in desiredIds }
        }
        for (sid in stale) releaseSession(sid)
        for ((sid, pkg) in wanted) {
            val existing = synchronized(lock) { effects.containsKey(sid) }
            if (existing) {
                maintainExisting(sid)
                continue
            }
            val failed = synchronized(lock) {
                val at = failedAt[sid]
                if (at != null && now - at < RETRY_COOLDOWN_MS) true else false
            }
            if (failed) continue
            if (attachEffect(sid, pkg)) {
                Log.i(TAG, "session mute attached: sid=$sid pkg=$pkg")
            } else {
                synchronized(lock) { failedAt[sid] = now }
                Log.w(TAG, "session mute attach failed: sid=$sid pkg=$pkg")
            }
        }
    }

    /**
     * 取会话来源：返回 (audio_policy, audio, audio_flinger) 三份 dump 的配对。
     * Android 13+ audio_policy 没有 Players 段，必须再取 dumpsys audio 的
     * PlaybackActivityMonitor；旧设备 policy 自带 Players 段时不再多跑一次。
     * Android 10/11 的 AudioService 行没有 sessionId（或为 0），补取
     * media.audio_flinger 的 Global session refs 按 pid 反查。
     * 两路都不可用返回 null（保持现有效果不动，避免误释放）。
     */
    private fun loadDumps(app: Context): Triple<String?, String?, String?>? {
        if (SessionDump.hasDumpPermission(app)) {
            val policy = SessionDump.dumpDirect(app)
            val policyOk = policy != null && SessionDump.hasPlayerSection(policy)
            val audio = if (policyOk) null else SessionDump.dumpAudioDirect(app)
            val audioOk = audio != null && SessionDump.hasAudioServiceSection(audio)
            if (policyOk || audioOk) {
                val flinger = if (audioOk) SessionDump.dumpAudioFlingerDirect(app) else null
                return Triple(policy, audio, flinger)
            }
        }
        if (ShizukuBridge.running() && ShizukuBridge.granted()) {
            val policy = ShizukuBridge.dumpAudioPolicy()
            val policyOk = policy != null && SessionDump.hasPlayerSection(policy)
            val audio = if (policyOk) null else ShizukuBridge.dumpAudioService()
            val audioOk = audio != null && SessionDump.hasAudioServiceSection(audio)
            if (policyOk || audioOk) {
                val flinger = if (audioOk) ShizukuBridge.dumpAudioFlinger() else null
                return Triple(policy, audio, flinger)
            }
        }
        return null
    }

    private fun maintainExisting(sid: Int) {
        val (e, pkg) = synchronized(lock) {
            val fx = effects[sid] ?: return
            fx to (effectPkgs[sid] ?: "")
        }
        try {
            // 每次轮询重施 -200 dB：部分应用会重置会话效果参数但不触发
            // enabled 变化；DP 写入幂等，开销远小于会话失控时的双声。
            if (e is DynamicsProcessing) {
                e.setInputGainAllChannelsTo(-200f)
            }
            if (!e.enabled) {
                e.enabled = true
            }
        } catch (t: Throwable) {
            Log.w(TAG, "session mute maintain failed: sid=$sid ${t.message}")
            onControlLost(sid, pkg, e)
        }
    }

    private fun handleControlOpen(app: Context, sid: Int, pkg: String?) {
        if (pkg == app.packageName) return
        val uids = targetUids
        if (uids != null) {
            if (pkg == null) return
            val uid = try {
                app.packageManager.getPackageUid(pkg, 0)
            } catch (_: Throwable) {
                return
            }
            if (!uids.contains(uid)) return
        }
        val existing = synchronized(lock) { effects.containsKey(sid) }
        if (existing) return
        if (attachEffect(sid, pkg ?: "unknown")) {
            Log.i(TAG, "session mute attached via control broadcast: sid=$sid pkg=$pkg")
        }
        wake()
    }

    private fun attachEffect(sid: Int, pkg: String): Boolean {
        synchronized(lock) {
            if (!running) return false
            if (effects.containsKey(sid)) return true
        }
        val effect = createMuteEffect(sid) ?: return false
        synchronized(lock) {
            if (!running) {
                releaseEffect(effect)
                return false
            }
            effects[sid] = effect
            effectPkgs[sid] = pkg
        }
        try {
            effect.setEnableStatusListener { fx, enabled ->
                if (!enabled && isTracked(sid, fx)) {
                    runCatching {
                        if (fx is DynamicsProcessing) {
                            fx.setInputGainAllChannelsTo(-200f)
                        }
                        fx.enabled = true
                    }.onFailure {
                        Log.w(TAG, "session mute re-enable failed: sid=$sid pkg=$pkg")
                        onControlLost(sid, pkg, fx)
                    }
                }
            }
            effect.setControlStatusListener { fx, controlGranted ->
                if (!isTracked(sid, fx)) return@setControlStatusListener
                if (!controlGranted) {
                    // 控制权被其它效果（或应用自己的音效）夺走：此时原声
                    // 不再被静音，必须先让应用释放控制会话再重挂，否则
                    // 用户会听到「原声 + 处理声」双声（A-02 网易云）。
                    Log.w(TAG, "session mute control lost: sid=$sid pkg=$pkg")
                    onControlLost(sid, pkg, fx)
                } else {
                    runCatching {
                        if (fx is DynamicsProcessing) {
                            fx.setInputGainAllChannelsTo(-200f)
                        }
                        fx.enabled = true
                    }.onFailure {
                        Log.w(TAG, "session mute regain control failed: sid=$sid pkg=$pkg")
                        onControlLost(sid, pkg, fx)
                    }
                }
            }
        } catch (_: Throwable) {
        }
        return true
    }

    private fun isTracked(sid: Int, effect: AudioEffect): Boolean =
        synchronized(lock) { effects[sid] === effect }

    /**
     * 会话控制丢失：释放本地静音效果，并向应用广播
     * CLOSE_AUDIO_EFFECT_CONTROL_SESSION 让它关闭自己的音效控制会话；
     * 下一轮轮询会重新挂上静音效果（与 RootlessJamesDSP 同路径）。
     */
    private fun onControlLost(sid: Int, pkg: String, effect: AudioEffect) {
        val pkgName = synchronized(lock) {
            if (effects[sid] !== effect) return
            effects.remove(sid)
            val name = effectPkgs.remove(sid) ?: pkg
            failedAt.remove(sid)
            name
        }
        releaseEffect(effect)
        val app = appContext ?: return
        val intent = Intent(AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION).apply {
            putExtra(AudioEffect.EXTRA_PACKAGE_NAME, pkgName)
            putExtra(AudioEffect.EXTRA_AUDIO_SESSION, sid)
            putExtra("rootlessjamesdsp.ignore", 1)
        }
        runCatching { app.sendBroadcast(intent) }
        Log.i(TAG, "session mute control session closed: sid=$sid pkg=$pkgName")
        wake()
    }

    private fun createMuteEffect(sid: Int): AudioEffect? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                val dp = DynamicsProcessing(Int.MAX_VALUE, sid, null)
                dp.setInputGainAllChannelsTo(-200f)
                dp.enabled = true
                // 不检查 hasControl()：部分 ROM/播放器在刚挂上时控制权
                // 异步授予（RootlessJamesDSP 同口径），检查会把可用效果
                // 误判失败并落到不生效的 Volume 回退，原声因此漏出。
                return dp
            } catch (t: Throwable) {
                Log.w(TAG, "DynamicsProcessing mute unavailable: sid=$sid ${t.message}")
            }
        }
        return createVolumeMute(sid)
    }

    private fun createVolumeMute(sid: Int): AudioEffect? {
        HiddenApiExempt.ensure("Landroid/media/audiofx/AudioEffect;")
        var effect: AudioEffect? = null
        return try {
            val ctor = AudioEffect::class.java.getDeclaredConstructor(
                UUID::class.java,
                UUID::class.java,
                Int::class.javaPrimitiveType,
                Int::class.javaPrimitiveType,
            )
            ctor.isAccessible = true
            effect = ctor.newInstance(
                volumeHiddenTypeUuid,
                effectTypeNullUuid,
                Int.MAX_VALUE,
                sid,
            ) as AudioEffect
            val setParam = AudioEffect::class.java.getMethod(
                "setParameter",
                Int::class.javaPrimitiveType,
                Int::class.javaPrimitiveType,
            )
            // VolumeParams 枚举序号：LEVEL=0、MUTE=2（与 RootlessJamesDSP 同源）。
            setParam.invoke(effect, 2, 1)
            setParam.invoke(effect, 0, -96)
            effect.enabled = true
            effect
        } catch (t: Throwable) {
            Log.w(TAG, "hidden Volume mute unavailable: sid=$sid ${t.message}")
            runCatching { effect?.release() }
            null
        }
    }

    private fun releaseSession(sid: Int) {
        val effect = synchronized(lock) {
            failedAt.remove(sid)
            effectPkgs.remove(sid)
            effects.remove(sid)
        }
        if (effect != null) releaseEffect(effect)
    }

    private fun releaseEffect(effect: AudioEffect) {
        runCatching { effect.enabled = false }
        reaper.execute {
            runCatching { effect.release() }
        }
    }
}
