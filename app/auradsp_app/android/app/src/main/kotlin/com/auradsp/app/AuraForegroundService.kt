package com.auradsp.app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * 前台服务（M-A2 保活骨架 → M-A3 承载无 Root 捕获）。
 *
 * 两种运行态，同一个服务实例承载（两个 mediaPlayback 类型的 FGS 并存既无意义
 * 也会让通知栏出现两张卡片）：
 *
 *  - **保活**（[ACTION_START]）：App 退到后台时的进程优先级托底，通知文案「空闲」。
 *  - **捕获**（[ACTION_START_CAPTURE]）：MediaProjection → AudioRecord 抓其它
 *    应用的播放 → 每块交给引擎 → AudioTrack 放回。通知文案「处理中」。
 *
 * 句柄是 Dart 侧建的引擎地址，本服务只借用（[AudioEngineBridge]）。参数、预设、
 * 可视化仍在 Dart 侧，服务重启不会重建引擎，也就不会出现两套 DSP 状态。
 */
class AuraForegroundService : Service() {

    companion object {
        private const val TAG = "AuraDSP"
        const val CHANNEL_ID = "auradsp_keepalive"
        const val NOTIFICATION_ID = 1001
        const val ACTION_START = "com.auradsp.app.action.KEEPALIVE_START"
        const val ACTION_STOP = "com.auradsp.app.action.KEEPALIVE_STOP"
        const val ACTION_START_CAPTURE = "com.auradsp.app.action.CAPTURE_START"
        const val ACTION_STOP_CAPTURE = "com.auradsp.app.action.CAPTURE_STOP"

        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_RESULT_DATA = "resultData"
        const val EXTRA_HANDLE = "handle"
        const val EXTRA_FRAMES = "frames"
        const val EXTRA_SAMPLE_RATE = "sampleRate"

        /** 处理音输出流：'music'（混音，默认）或 'notification'（独占）。 */
        const val EXTRA_OUTPUT = "output"

        /** 是否压零媒体音量（独占）。实际生效还要过 [ExclusiveAudio.canExclusive]。 */
        const val EXTRA_MUTE_MEDIA = "muteMedia"

        /** per-app 捕获白名单（Shizuku 模式）；空 = 按 usage 全量捕获。 */
        const val EXTRA_UIDS = "uids"

        /**
         * 是否逐会话静音原声（Rootless 附加 / Shizuku 模式）。
         * true 时输出走普通媒体流，靠 SessionMuteManager 给每个被捕获的
         * 原始播放会话挂静音效果；false 时保持普通混音/独占行为。
         */
        const val EXTRA_MUTE_SESSIONS = "muteSessions"

        /** 当前是否有实例在跑（Dart 侧 start 幂等判断用）。 */
        @Volatile
        var running: Boolean = false
            private set

        /** 是否正在捕获+处理。 */
        @Volatile
        var capturing: Boolean = false
            private set

        /** 独占静音是否在生效（媒体压零 + 通知流输出）。 */
        @Volatile
        var exclusive: Boolean = false
            private set

        /**
         * 捕获「已受理」（含正在建 AudioRecord 的那几百毫秒）。
         * [stop] 与 [capturing] 之间有空窗：startCapture 走
         * startForegroundService 是异步投递，Dart 侧紧接着可能因为 App
         * 回到前台来 stopService——只判 capturing 会在空窗里把服务杀掉。
         */
        @Volatile
        var engaged: Boolean = false
            private set

        /** 最近一次捕获失败原因（成功启动时清空）；null = 无错误。 */
        @Volatile
        var lastError: String? = null
            private set

        /**
         * 状态回调（主线程）：MainActivity 装一个转发到 MethodChannel 的 lambda，
         * 让 Dart 不必轮询。同进程静态引用，不引入 LocalBroadcastManager 依赖。
         */
        var stateListener: ((Boolean, String?, Boolean) -> Unit)? = null

        private fun publishState(isCapturing: Boolean, error: String?) {
            capturing = isCapturing
            lastError = error
            val ex = exclusive
            val cb = stateListener ?: return
            Handler(Looper.getMainLooper()).post { cb(isCapturing, error, ex) }
        }

        fun start(context: Context) {
            val intent = Intent(context, AuraForegroundService::class.java).apply {
                action = ACTION_START
            }
            context.startForegroundService(intent)
        }

        /** 仅停保活；捕获中调用只会降级为保活（不能静默掐掉用户的音频）。 */
        fun stop(context: Context) {
            // 捕获占用期间不能停服务：音频还在跑，停服务等于掐掉用户的处理。
            if (capturing || engaged) return
            context.stopService(Intent(context, AuraForegroundService::class.java))
        }

        fun startCapture(
            context: Context,
            resultCode: Int,
            resultData: Intent,
            handle: Long,
            frames: Int,
            sampleRate: Int,
            output: String,
            muteMedia: Boolean,
            uids: IntArray,
            muteSessions: Boolean = false,
        ) {
            val intent = Intent(context, AuraForegroundService::class.java).apply {
                action = ACTION_START_CAPTURE
                putExtra(EXTRA_RESULT_CODE, resultCode)
                putExtra(EXTRA_RESULT_DATA, resultData)
                putExtra(EXTRA_HANDLE, handle)
                putExtra(EXTRA_FRAMES, frames)
                putExtra(EXTRA_SAMPLE_RATE, sampleRate)
                putExtra(EXTRA_OUTPUT, output)
                putExtra(EXTRA_MUTE_MEDIA, muteMedia)
                putExtra(EXTRA_UIDS, uids)
                putExtra(EXTRA_MUTE_SESSIONS, muteSessions)
            }
            context.startForegroundService(intent)
        }

        fun stopCapture(context: Context) {
            if (!running && !capturing && !engaged) return
            val intent = Intent(context, AuraForegroundService::class.java).apply {
                action = ACTION_STOP_CAPTURE
            }
            try {
                context.startService(intent)
            } catch (_: IllegalStateException) {
                // Service not active while app is backgrounded.
            }
        }
    }

    private var captureThread: Thread? = null
    private var projection: MediaProjection? = null
    private val releaseLock = Any()
    private var recorder: AudioRecord? = null
    private var track: AudioTrack? = null

    /**
     * 一代捕获的设备所有权（AND-05）：泵 finally 与 stop 只释放自己
     * 这代的 recorder/track，绝不按服务字段盲放——旧泵迟到退出时
     * 字段可能已是新一轮的设备。released 在 releaseLock 内置位，
     * 保证每代设备只 release 一次。
     */
    private class CaptureSession(
        val generation: Int,
        val record: AudioRecord,
        val out: AudioTrack,
    ) {
        var thread: Thread? = null
        var released = false
    }

    @Volatile
    private var activeSession: CaptureSession? = null

    /** join 超时的僵尸泵闸门（AND-04）：旧泵未真正退出前拒绝新捕获。 */
    private val pumpGate = PumpGate()

    /** 每次起停自增；旧线程退出时据此判断自己是否已被新一轮取代。 */
    @Volatile
    private var generation = 0

    /**
     * 主动收尾标记：我们自己调 MediaProjection.stop() 时系统会回调
     * onStop——那是「停止的后果」，不是「系统撤销」。此前不做区分，
     * 用户点电源关闭也会弹「系统已撤销捕获」，把正常操作报成故障
     * （2026-12-03 ACE6T 真机实报）。start 时复位。
     */
    @Volatile
    private var internalStop = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val wasRunning = running
        // Mark active and satisfy startForeground() on every path before returning.
        running = true
        when (intent?.action) {
            ACTION_STOP -> {
                if (capturing || engaged) {
                    // 捕获/启动占用中不能整体停服务：降级为保活，音频继续。
                    promoteForeground(capturingService = false)
                } else {
                    if (!wasRunning) promoteForeground(capturingService = false)
                    running = false
                    stopSelf()
                    return START_NOT_STICKY
                }
            }

            ACTION_STOP_CAPTURE -> {
                if (!wasRunning) promoteForeground(capturingService = false)
                stopCaptureInternal(error = null)
            }

            ACTION_START_CAPTURE -> startCaptureInternal(intent, wasRunning = wasRunning)

            else -> promoteForeground(capturingService = capturing)
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        if (capturing || engaged || projection != null || captureThread != null ||
            recorder != null || track != null
        ) {
            stopCaptureInternal(error = null)
        } else {
            activeSession?.let { releaseSessionDevices(it) }
            activeSession = null
            ExclusiveAudio.restore(this)
            exclusive = false
            SessionMuteManager.stop()
        }
        super.onDestroy()
    }

    /** API 33 起 `getParcelableExtra(String)` 走泛型重载，旧签名仍可用但已废弃。 */
    @Suppress("DEPRECATION")
    private fun parcelableIntent(intent: Intent, key: String): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, Intent::class.java)
        } else {
            intent.getParcelableExtra(key) as? Intent
        }

    /* ---------------------------------------------------------------- 通知 */

    private fun createChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.notif_channel_name),
            // 保活/处理通知不该打扰：LOW = 无声、不弹横幅，只在通知栏挂着
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = getString(R.string.notif_channel_desc)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(capturingService: Boolean): Notification {
        val openApp = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_auradsp)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(
                getString(
                    if (capturingService) R.string.notif_capture_text
                    else R.string.notif_keepalive_text,
                ),
            )
            .setContentIntent(openApp)
            .setOngoing(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }

    /**
     * 抬到前台并声明服务类型。
     *
     * 捕获态必须带上 `mediaProjection`：Android 14+ 在
     * `MediaProjectionManager.getMediaProjection()` 处强制校验「调用方已有一个
     * 该类型的前台服务在跑」，顺序反了会直接 SecurityException。
     */
    private fun promoteForeground(capturingService: Boolean) {
        val notification = buildNotification(capturingService)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val types = if (capturingService) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                } else {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                }
                startForeground(NOTIFICATION_ID, notification, types)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            // 个别 OEM 会拒 mediaProjection 类型；退回纯保活类型，至少别把服务起崩。
            // 捕获随后会在 getMediaProjection 处以明确错误失败，不会假装成功。
            try {
                val fallback = buildNotification(false)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIFICATION_ID,
                        fallback,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                    )
                } else {
                    startForeground(NOTIFICATION_ID, fallback)
                }
            } catch (_: Exception) {
            }
        }
    }

    /* ------------------------------------------------------------ 捕获启动 */

    private fun startCaptureInternal(intent: Intent, wasRunning: Boolean) {
        // 先停旧的一轮（用户可能连点），再起新的
        stopCaptureInternal(error = null)
        // AND-04：旧泵 join 超时仍可能在 nativeProcess 里摸裸 handle，
        // 新泵与它并发触碰同一 handle 是 UAF 面——拒绝启动并如实上报，
        // 等旧泵真正退出（finally 放行闸门）后用户重试。
        val gateOpen = synchronized(releaseLock) { pumpGate.canStart() }
        if (!gateOpen) {
            if (!wasRunning) promoteForeground(capturingService = false)
            fail("pump_stuck", keepForeground = false, stopWhenIdle = !wasRunning)
            return
        }
        // startForegroundService 启动本服务时先入前台保活态，确保后续早退也不会触发超时崩溃。
        if (!wasRunning) promoteForeground(capturingService = false)
        // 从这一刻起服务不许被「回到前台」停掉：授权已给，泵马上就起
        engaged = true
        internalStop = false
        val stopWhenIdle = !wasRunning

        val handle = intent.getLongExtra(EXTRA_HANDLE, 0L)
        val frames = intent.getIntExtra(EXTRA_FRAMES, 256)
        val sampleRate = intent.getIntExtra(EXTRA_SAMPLE_RATE, 48000)
        val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, 0)
        val resultData = parcelableIntent(intent, EXTRA_RESULT_DATA)
        val output = intent.getStringExtra(EXTRA_OUTPUT) ?: "music"
        val muteMedia = intent.getBooleanExtra(EXTRA_MUTE_MEDIA, false)
        val uids = intent.getIntArrayExtra(EXTRA_UIDS) ?: intArrayOf()
        val muteSessions = intent.getBooleanExtra(EXTRA_MUTE_SESSIONS, false)

        if (handle == 0L || resultData == null) {
            fail("bad_args", keepForeground = false, stopWhenIdle = stopWhenIdle)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            fail("unsupported_api", keepForeground = false, stopWhenIdle = stopWhenIdle)
            return
        }
        // 播放捕获在系统眼里就是录音：没有 RECORD_AUDIO 时 AudioRecord 不会抛
        // 异常，只会一直回静音——必须在这里拦住并如实上报。
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            fail("mic_denied", keepForeground = false, stopWhenIdle = stopWhenIdle)
            return
        }

        // 1) 先上前台（mediaProjection 类型），再取投影句柄
        promoteForeground(capturingService = true)
        val manager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val mp = try {
            manager.getMediaProjection(resultCode, resultData)
        } catch (e: Exception) {
            fail("projection_denied: ${e.message}", keepForeground = false, stopWhenIdle = stopWhenIdle)
            return
        }
        if (mp == null) {
            fail("projection_denied", keepForeground = false, stopWhenIdle = stopWhenIdle)
            return
        }
        projection = mp
        // 用户从系统 UI 撤销投射时，系统回调这里；必须尽早注册
        mp.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() {
                // 忽略主动停止或已被新一轮取代的旧 projection 回调。
                if (internalStop || projection !== mp) return
                stopCaptureInternal(error = "projection_stopped")
            }
        }, Handler(Looper.getMainLooper()))

        // 2) 声道宽度自检：泵按立体声取数，引擎不是 2 声道就必须报错而不是喂错位音频
        val channels = try {
            AudioEngineBridge.nativeChannels(handle)
        } catch (e: Throwable) {
            0
        }
        Log.i(
            TAG,
            "capture requested handle=$handle rate=$sampleRate frames=$frames " +
                "channels=$channels uids=${uids.joinToString(",") { it.toString() }}",
        )
        if (channels != 2) {
            releaseSetupResources(mp, null, null)
            fail("engine_channels_$channels", keepForeground = false, stopWhenIdle = stopWhenIdle)
            return
        }

        // 3) 独占决策（2026-12-04 二修 + 竞态重判）：输出流可能在投射弹窗期间因 DND
        // 切换而失效，这里先校验 canExclusive 再实时重新选取可用流（如 notification→alarm）。
        val exclusiveRequested = muteMedia &&
            (output == "notification" || output == "alarm")
        val resolvedOutput = if (exclusiveRequested && ExclusiveAudio.canExclusive(this)) {
            ExclusiveAudio.chooseOutput(this)
        } else {
            null
        }
        val exclusiveOutput = exclusiveRequested && resolvedOutput != null
        val activeOutput = resolvedOutput ?: output
        if (exclusiveRequested && !exclusiveOutput) {
            Log.w(TAG, "exclusive preconditions not met; refusing to start")
            releaseSetupResources(mp, null, null)
            fail("exclusive_unavailable", keepForeground = false, stopWhenIdle = stopWhenIdle)
            return
        }

        // 4) 建 AudioRecord / AudioTrack
        var record: AudioRecord? = null
        var out: AudioTrack? = null
        try {
            record = buildRecorder(mp, sampleRate, frames, uids)
            out = buildTrack(
                sampleRate,
                frames,
                notification = exclusiveOutput && activeOutput == "notification",
                alarm = exclusiveOutput && activeOutput == "alarm",
            )
        } catch (e: Exception) {
            releaseSetupResources(mp, record, out)
            fail("audio_device: ${e.message}", keepForeground = false, stopWhenIdle = stopWhenIdle)
            return
        }

        // 5) 压零媒体流（通知流路径同时镜像通知音量）。失败则拒绝启动
        // ——回退混音意味着原声+处理声重叠（双重音频），必须如实报错。
        if (exclusiveOutput && !ExclusiveAudio.mute(this, activeOutput)) {
            Log.w(TAG, "exclusive mute failed; refusing mixing fallback")
            releaseSetupResources(mp, record, out)
            fail("exclusive_mute_failed", keepForeground = false, stopWhenIdle = stopWhenIdle)
            return
        }
        exclusive = exclusiveOutput

        // 逐会话静音原声（附加 / Shizuku 模式）：输出走普通媒体流，靠给
        // 被捕获的原始播放会话挂静音效果消除双重音频；不改流音量。
        if (muteSessions && !exclusiveOutput) {
            SessionMuteManager.start(
                this,
                if (uids.isNotEmpty()) uids.toSet() else null,
            )
        }

        generation += 1
        val myGen = generation
        recorder = record
        track = out
        val session = CaptureSession(myGen, record, out)
        activeSession = session
        lastError = null

        val bytesPerFrame = 2 * 4 // stereo * float32
        val blockBytes = frames * bytesPerFrame
        val thread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
            val inBuf = ByteBuffer.allocateDirect(blockBytes).order(ByteOrder.nativeOrder())
            val outBuf = ByteBuffer.allocateDirect(blockBytes).order(ByteOrder.nativeOrder())
            try {
                record.startRecording()
                out.play()
                Log.i(TAG, "capture pump running")
                publishState(true, null)
                var firstBlock = true
                var silentBlocks = 0
                var blocks = 0
                var lastGuardMs = 0L
                while (generation == myGen && !Thread.currentThread().isInterrupted) {
                    // 独占守护（200ms 周期）：及时收敛 DND/音量滑到 0 及背景按键引起的双音频窗。
                    if (exclusive) {
                        val nowMs = SystemClock.uptimeMillis()
                        if (nowMs - lastGuardMs >= 200) {
                            lastGuardMs = nowMs
                            if (!ExclusiveAudio.maintain(this, activeOutput)) {
                                stopCaptureInternal(error = "exclusive_lost")
                                return@Thread
                            }
                        }
                    }
                    inBuf.clear()
                    // 非阻塞读：READ_BLOCKING 在混音面没有生产者时会永久挂住
                    // （真机实测：授权、服务、投射都正常，read 却再不返回，
                    // 表现为"电平恒 -∞ 且无任何日志"）。这里空转 + 4ms 让出，
                    // 既不会卡死，也不会像忙等那样吃满一个核。
                    val read = record.read(inBuf, blockBytes, AudioRecord.READ_NON_BLOCKING)
                    if (read < 0) {
                        // 死对象 = 投射被系统收走，正常退出；其余错误必须报出来，
                        // 否则就是「一直在跑但永远没声」的静默失败。
                        if (read != AudioRecord.ERROR_DEAD_OBJECT) {
                            postError("read_error_$read")
                        }
                        break
                    }
                    if (read == 0) {
                        Thread.sleep(4)
                        continue
                    }
                    val gotFrames = read / bytesPerFrame
                    if (gotFrames <= 0) continue
                    blocks++
                    val peak = readPeak(inBuf, gotFrames)
                    if (firstBlock) {
                        // 首块留痕：排查「授权成功但抓不到声音」时先看这里——
                        // peak=0 说明系统压根没给数据（黑名单/无声），
                        // 非 0 才是引擎侧的问题。
                        firstBlock = false
                        Log.i(TAG, "first capture block frames=$gotFrames peak=$peak")
                    }
                    // 连续静音 3 秒（≈600 块）留一次痕：DRM / ALLOW_CAPTURE_BY_NONE
                    // 的应用在系统侧就被挡掉，表现为"授权成功但一直没声"。
                    if (peak > 0f) silentBlocks = 0 else silentBlocks++
                    if (silentBlocks == 600) {
                        Log.w(
                            TAG,
                            "capture silent for ~3s; source may be DRM-protected or capture-blocked",
                        )
                    }
                    val outBytes = gotFrames * bytesPerFrame
                    outBuf.position(0)
                    outBuf.limit(outBytes)
                    AudioEngineBridge.nativeProcess(handle, inBuf, outBuf, gotFrames)
                    // 抓取后 1s / 2s / 10s 各留一次采样，够定位"有没有数据"，
                    // 又不会在正常运行时刷屏。out 峰值 = 引擎出来的声音，
                    // 与 in 峰值并列才能区分"没抓到"和"抓到了但引擎没输出"。
                    // underrun 计数用于验证 2 块缓冲在真机上的余量。
                    if (blocks == 187 || blocks == 375 || blocks == 1875) {
                        Log.i(
                            TAG,
                            "capture sample at block $blocks: in=$peak " +
                                "out=${readPeak(outBuf, gotFrames)} " +
                                "trackUnderrun=${out.underrunCount}",
                        )
                    }
                    outBuf.position(0)
                    outBuf.limit(outBytes)
                    val written = out.write(outBuf, outBytes, AudioTrack.WRITE_BLOCKING)
                    if (written < 0) {
                        if (generation == myGen) {
                            val err = if (written == AudioTrack.ERROR_DEAD_OBJECT) {
                                "track_dead"
                            } else {
                                "write_error_$written"
                            }
                            stopCaptureInternal(error = err)
                        }
                        break
                    }
                }
            } catch (e: Throwable) {
                if (generation == myGen) {
                    // 泵异常中止同样是独占恢复点：媒体音量不允许悬在 0
                    ExclusiveAudio.restore(this)
                    exclusive = false
                    SessionMuteManager.stop()
                    postError("pump_failed: ${e.message}")
                }
            } finally {
                // AND-05：只释放本代设备；AND-04：退出即放行闸门。
                releaseSessionDevices(session)
                if (generation == myGen) {
                    SessionMuteManager.stop()
                }
                synchronized(releaseLock) { pumpGate.markFinished(myGen) }
            }
        }, "auradsp-capture")
        session.thread = thread
        captureThread = thread
        thread.start()
    }

    private fun buildRecorder(
        mp: MediaProjection,
        sampleRate: Int,
        frames: Int,
        uids: IntArray,
    ): AudioRecord {
        val configBuilder = AudioPlaybackCaptureConfiguration.Builder(mp)
        if (uids.isNotEmpty()) {
            // per-app 白名单（Shizuku 模式）：按 uid 精确捕获。
            // 注意 API 禁止「包含规则」与 excludeUid 混用；自身输出已由
            // AudioTrack 的 ALLOW_CAPTURE_BY_NONE 阻断，无需 excludeUid。
            uids.forEach { configBuilder.addMatchingUid(it) }
        } else {
            // 抓「用户会听的内容」：媒体与游戏；导航提示这类短音也一并覆盖。
            // 必须排除本进程：AudioTrack 也使用 USAGE_MEDIA，如果把自己的
            // 处理后输出再次抓入，输出会被延迟后反复送回引擎，形成回授/回音。
            configBuilder
                .excludeUid(Process.myUid())
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
        }
        val config = configBuilder.build()
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
            .setSampleRate(sampleRate)
            .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
            .build()
        val minBuf = AudioRecord.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_IN_STEREO,
            AudioFormat.ENCODING_PCM_FLOAT,
        )
        // 2 块（≈10.7ms @48k）而非 4 块：rootless 的处理声与原声并行，
        // 捕获+输出缓冲之和直接决定两路的时间差（听觉上是回声/梳状感的
        // 主要来源）。HAL 最小需求仍由 minBuf 兜底。
        val want = (frames * 2 * 4 * 2).coerceAtLeast(if (minBuf > 0) minBuf else 0)
        val record = AudioRecord.Builder()
            .setAudioFormat(format)
            .setBufferSizeInBytes(want)
            .setAudioPlaybackCaptureConfig(config)
            .build()
        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release()
            throw IllegalStateException("AudioRecord init failed")
        }
        return record
    }

    /**
     * [notification]/[alarm] = 独占输出：分别走通知流与闹钟流
     * （2026-12-04：DND 压制通知类播放时改用闹钟流，保证可闻）。
     */
    private fun buildTrack(
        sampleRate: Int,
        frames: Int,
        notification: Boolean,
        alarm: Boolean,
    ): AudioTrack {
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
            .setSampleRate(sampleRate)
            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
            .build()
        val attrsBuilder = when {
            alarm -> AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            notification -> AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            else -> AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // 第二道防线：禁止 AudioPlaybackCapture 把 AuraDSP 自己写回的
            // 处理音频再录进来（AudioRecord config 也会 excludeUid）。
            attrsBuilder.setAllowedCapturePolicy(AudioAttributes.ALLOW_CAPTURE_BY_NONE)
        }
        // DND 下通知类播放可能被压制：选择输出流时已在 Dart/Kotlin 侧
        // 改走闹钟流（闹钟流本身豁免 DND），这里不再设置隐藏的 BYPASS 标志
        // （AudioAttributes.FLAG_BYPASS_INTERRUPTION_POLICY 非公开 API）。
        val attrs = attrsBuilder.build()
        // 输出侧保留 4 块：2 块实测 10s 内 4 次 underrun（ACE6T），断续
        // 爆音比重叠感更烦人。延迟收益由录音侧 2 块承担，这里稳定优先。
        val want = (frames * 2 * 4 * 4).coerceAtLeast(
            AudioTrack.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_OUT_STEREO,
                AudioFormat.ENCODING_PCM_FLOAT,
            ).coerceAtLeast(0),
        )
        fun build(lowLatency: Boolean): AudioTrack = AudioTrack.Builder()
            .setAudioAttributes(attrs)
            .setAudioFormat(format)
            .setBufferSizeInBytes(want)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .apply {
                if (lowLatency) setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            }
            .build()

        val t = try {
            build(lowLatency = true)
        } catch (e: Exception) {
            // 少数 OEM 的 fast 通路不吃 float 流；退回默认性能模式而不是直接失败
            build(lowLatency = false)
        }
        if (t.state != AudioTrack.STATE_INITIALIZED) {
            t.release()
            throw IllegalStateException("AudioTrack init failed")
        }
        return t
    }

    /* ------------------------------------------------------------ 捕获停止 */

    private fun stopCaptureInternal(error: String?) {
        if (capturing || engaged) Log.i(TAG, "capture stopping: ${error ?: "requested"}")
        // 进入本函数即表明停止是「已受理的决定」（主动或故障上报），
        // 随后 mp.stop() 触发的那次 onStop 回调不再二次上报。
        internalStop = true
        engaged = false
        generation += 1 // 让旧线程看到换代并退出
        // AND-05：按会话快照停/放设备，不读可能已被新一轮改写的字段。
        val session = activeSession
        if (session != null) stopSessionDevices(session)
        val thread = captureThread
        captureThread = null
        var pumpAlive = false
        if (thread != null && thread != Thread.currentThread()) {
            thread.interrupt()
            try {
                thread.join(400)
            } catch (_: InterruptedException) {
            }
            pumpAlive = thread.isAlive
        }
        if (session != null) {
            // AND-04：join 超时不得宣称泵已停。标记僵尸代际阻止新捕获并发；
            // 设备仍释放以逼泵退出（其 finally 按身份释放，不会误放新一轮设备）。
            //
            // 竞态修复（2026-12-12）：`isAlive` 采样与 markStuck 必须在**同一把
            // releaseLock** 内完成，且与泵的 finally（markFinished）互斥。
            // 否则存在窗口：采样到 alive → 泵在这期间正常退出并 markFinished
            // （此时 stuckGeneration 还是 0，什么也没清）→ 这里才 markStuck，
            // 于是记录了一个**已经死掉**的代际，canStart() 永久 false，
            // 之后每次捕获都判 pump_stuck。
            val joinTimedOut = thread != null &&
                thread != Thread.currentThread() && pumpAlive
            if (joinTimedOut) {
                synchronized(releaseLock) {
                    // 锁内重新采样：若泵在本块执行前已退出，不再记录僵尸代际
                    if (thread.isAlive) {
                        pumpGate.markStuck(session.generation)
                        Log.w(TAG, "capture pump still alive after join timeout; restart gated")
                    }
                }
            }
            releaseSessionDevices(session)
            if (activeSession === session) activeSession = null
        }
        val mp = projection
        projection = null
        try {
            mp?.stop()
        } catch (_: Exception) {
        }
        // 独占静音的停顿回卷点：停止捕获/服务销毁/投射撤销都经这里。
        // 进程被杀的极端路径由 prefs 标记 + 下次启动 restoreOnLaunch 兜底。
        ExclusiveAudio.restore(this)
        exclusive = false
        SessionMuteManager.stop()
        if (error != null) postError(error) else publishState(false, null)
        // 捕获停止后服务继续以保活态存在（App 可能还在后台），通知同步改回空闲
        if (running) promoteForeground(capturingService = false)
    }

    /** 块内最大绝对值（浮点读；仅供诊断，不在 RT 关键路径上做第二遍处理）。 */
    private fun readPeak(buf: ByteBuffer, frames: Int): Float {
        var peak = 0f
        for (i in 0 until frames * 2) {
            val v = kotlin.math.abs(buf.getFloat(i * 4))
            if (v > peak) peak = v
        }
        return peak
    }

    private fun releaseSetupResources(
        mp: MediaProjection?,
        record: AudioRecord?,
        out: AudioTrack?,
    ) {
        internalStop = true
        if (projection === mp) projection = null
        try {
            record?.release()
        } catch (_: Exception) {
        }
        try {
            out?.release()
        } catch (_: Exception) {
        }
        try {
            mp?.stop()
        } catch (_: Exception) {
        }
    }

    private fun stopSessionDevices(session: CaptureSession) {
        synchronized(releaseLock) {
            try {
                if (session.record.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                    session.record.stop()
                }
            } catch (_: Exception) {
            }
            try {
                session.out.pause()
                session.out.flush()
            } catch (_: Exception) {
            }
        }
    }

    /** 只释放该代自己的设备且只放一次（AND-05 身份校验）。 */
    private fun releaseSessionDevices(session: CaptureSession) {
        synchronized(releaseLock) {
            if (session.released) return
            session.released = true
            if (recorder === session.record) recorder = null
            if (track === session.out) track = null
            try {
                if (session.record.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                    session.record.stop()
                }
            } catch (_: Exception) {
            }
            try {
                session.record.release()
            } catch (_: Exception) {
            }
            try {
                session.out.pause()
                session.out.flush()
            } catch (_: Exception) {
            }
            try {
                session.out.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun postError(msg: String) = publishState(false, msg)

    private fun fail(
        code: String,
        keepForeground: Boolean,
        stopWhenIdle: Boolean = false,
    ) {
        Log.w(TAG, "capture failed: $code")
        engaged = false
        if (keepForeground) {
            publishState(false, code)
        } else {
            // 起不来就别挂着「处理中」的通知：退回保活态（或停止自清）并如实上报
            postError(code)
            if (stopWhenIdle) {
                running = false
                stopSelf()
            } else if (running) {
                promoteForeground(capturingService = false)
            }
        }
    }
}
