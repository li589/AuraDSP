package com.auradsp.app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Process
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import rikka.shizuku.Shizuku

class MainActivity : FlutterActivity() {
    // 解包与文件 IO 用独立单线程池；root_effect 与慢 shell 探测分道，避免 head-of-line 阻塞。
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val probeExecutor = Executors.newSingleThreadExecutor()
    private val rootExecutor = Executors.newSingleThreadExecutor()

    /** org.json → Flutter StandardMessageCodec 可承载的 Map/List/标量。 */
    private fun jsonToWireMap(json: org.json.JSONObject): Map<String, Any?> {
        val out = LinkedHashMap<String, Any?>()
        val keys = json.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            out[k] = jsonToWireValue(json.opt(k))
        }
        return out
    }

    private fun jsonToWireValue(value: Any?): Any? = when (value) {
        is org.json.JSONObject -> jsonToWireMap(value)
        is org.json.JSONArray -> (0 until value.length()).map { jsonToWireValue(value.opt(it)) }
        org.json.JSONObject.NULL, null -> null
        else -> value
    }

    private var captureChannel: MethodChannel? = null

    /** 正在等系统授权框返回的 Dart 调用；同时只允许一个。 */
    private var pendingCapture: MethodChannel.Result? = null
    private var pendingHandle = 0L
    private var pendingFrames = 256
    private var pendingSampleRate = 48000
    private var pendingOutput = "music"
    private var pendingMuteMedia = false
    private var pendingUids: IntArray = intArrayOf()
    private var pendingMuteSessions = false

    /** Shizuku 授权请求的等待方（对话框结果经 listener 回来）。 */
    private var pendingShizuku: MethodChannel.Result? = null
    private var shizukuListener: Shizuku.OnRequestPermissionResultListener? = null

    /** 「获取应用列表」权限请求的等待方（A-05 第 9 轮）。 */
    private var pendingAppListPermission: MethodChannel.Result? = null

    /** 本 Activity 装的服务状态回调（onDestroy 只摘自己的，AND-23）。 */
    private var serviceStateListener: ((Boolean, String?, Boolean) -> Unit)? = null

    /**
     * executor 任务统一收尾（AND-23/18）：任务抛错（参数类型擦除
     * ClassCast、桥内异常）或 executor 已关停时，结果必须 error
     * 回传，绝不让 Dart Future 悬挂。
     */
    private fun <T> submit(
        executor: java.util.concurrent.ExecutorService,
        result: MethodChannel.Result,
        task: () -> T,
    ) {
        try {
            executor.execute {
                try {
                    val value = task()
                    // 成功路径必须回传：MethodChannel.Result 只能被调用一次，
                    // Dart 侧的 Future 靠它 settle。此前这里只写了 `value`
                    // （无副作用），导致所有经 submit 的成功调用（root 效果、
                    // Shizuku 会话、媒体会话状态）的 Future 永久挂起。
                    runOnUiThread { result.success(value) }
                } catch (t: Throwable) {
                    android.util.Log.w("AuraDSP", "channel task failed: $t")
                    runOnUiThread {
                        result.error("task_failed", t.message ?: t.javaClass.simpleName, null)
                    }
                }
            }
        } catch (t: Throwable) {
            result.error("task_rejected", t.message ?: "executor unavailable", null)
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // 崩溃恢复（S1 设计）：上次独占压在捕获中被杀，媒体音量还停在 0，
        // 而服务不会自启（START_NOT_STICKY）。捕获仍在跑时不能动音量。
        if (!AuraForegroundService.capturing) {
            ExclusiveAudio.restoreOnLaunch(applicationContext)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.auradsp/storage",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStoragePaths" -> {
                    result.success(
                        mapOf(
                            "filesDir" to applicationContext.filesDir.absolutePath,
                            "cacheDir" to applicationContext.cacheDir.absolutePath,
                        ),
                    )
                }

                else -> result.notImplemented()
            }
        }

        // 资源包解包（M-A2）：参数 assets = APK 内资产路径列表，destDir = 目标根目录。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.auradsp/resources",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "unpack" -> {
                    val assets = call.argument<List<String>>("assets")
                    val destDir = call.argument<String>("destDir")
                    if (assets == null || destDir.isNullOrBlank()) {
                        result.error("bad_args", "assets/destDir required", null)
                        return@setMethodCallHandler
                    }
                    val ctx = applicationContext
                    try {
                    ioExecutor.execute {
                        try {
                            val count = ResourceBridge.unpack(ctx, assets, destDir)
                            runOnUiThread { result.success(count) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("unpack_failed", e.message ?: "unpack failed", null)
                            }
                        }
                    }
                    } catch (t: Throwable) {
                        result.error("task_rejected", t.message ?: "executor unavailable", null)
                    }
                }

                else -> result.notImplemented()
            }
        }

        // SAF 资源导入（M-A2）：选文件 → 拷进 cache → 回真实路径。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SafBridge.CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openFile" -> {
                    SafBridge.openFile(
                        this,
                        call.argument<List<String>>("extensions"),
                        result,
                    )
                }

                // 目录树 URI 拿不到真实路径（DocumentFile 不能当 File 用），
                // Android 侧明确不支持；Dart 侧据此保持 null，不静默失败。
                "pickDirectory" -> result.error(
                    "unsupported",
                    "directory picking is not supported on Android",
                    null,
                )

                else -> result.notImplemented()
            }
        }

        // 前台服务骨架（M-A2）：只保活，不接音频（见 AuraForegroundService）。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.auradsp/service",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    // 注意：不在这里申请 POST_NOTIFICATIONS。本方法由 App 退到
                    // 后台时调用，Activity 已不在前台，权限对话框弹不出来，
                    // 系统会直接按拒绝处理（真机实测 importance=NONE）。
                    // 正确的申请时机是 M-A3 用户点「开始处理」那一刻，
                    // 与 MediaProjection 授权一次讲清；届时补一个
                    // requestNotificationPermission 通道方法即可。
                    try {
                        AuraForegroundService.start(applicationContext)
                        result.success(true)
                    } catch (e: Exception) {
                        // Android 12+ 后台启动前台服务有限制；失败要如实回给 Dart
                        result.error("service_start_failed", e.message ?: "start failed", null)
                    }
                }

                "stop" -> {
                    try {
                        AuraForegroundService.stop(applicationContext)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("service_stop_failed", e.message ?: "stop failed", null)
                    }
                }

                "status" -> result.success(AuraForegroundService.running)

                else -> result.notImplemented()
            }
        }

        // 无 Root 捕获（M-A3）：MediaProjection 授权必须由 Activity 发起，
        // 拿到结果再启动前台服务的捕获态。句柄是 Dart 侧建的引擎地址。
        val capture = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.auradsp/capture",
        )
        captureChannel = capture
        capture.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> startCaptureWithConsent(call, result)

                "stop" -> {
                    // AND-23：同意框还挂着时 stop 必须取消待决启动，
                    // 否则用户随后同意仍会开始捕获（已停却开）。
                    pendingCapture?.success(
                        mapOf("started" to false, "error" to "cancelled"))
                    pendingCapture = null
                    try {
                        AuraForegroundService.stopCapture(applicationContext)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("capture_stop_failed", e.message ?: "stop failed", null)
                    }
                }

                // 独占前置检查：返回可选输出流（notification → alarm → null）。
                // Dart 侧据此决定 output 参数；null = 拒绝独占（避免双重音频/无声）。
                "exclusiveOutput" -> result.success(
                    ExclusiveAudio.chooseOutput(applicationContext),
                )
                "canExclusive" -> result.success(
                    ExclusiveAudio.canExclusive(applicationContext),
                )

                // 供启动时对齐状态：进程重启后 Dart 不知道服务是否还在捕获
                "status" -> result.success(
                    mapOf(
                        "capturing" to AuraForegroundService.capturing,
                        "error" to AuraForegroundService.lastError,
                        "exclusive" to AuraForegroundService.exclusive,
                    ),
                )

                else -> result.notImplemented()
            }
        }
        // 服务态变化推回 Dart（不轮询）：捕获起停、被系统撤销、泵内异常都走这里。
        val listener: (Boolean, String?, Boolean) -> Unit =
            { capturing, error, exclusive ->
                capture.invokeMethod(
                    "state",
                    mapOf(
                        "capturing" to capturing,
                        "error" to error,
                        "exclusive" to exclusive,
                    ),
                )
            }
        serviceStateListener = listener
        AuraForegroundService.stateListener = listener

        // 系统全局效果（2026-12-04）：session 0 的内置 DynamicsProcessing。
        // 免捕获/免 Root，无双重音频；能力限于 EQ/低音/压限/限制器近似。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.auradsp/systemfx",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(SystemFxBridge.isSupported())
                "status" -> result.success(SystemFxBridge.status())
                "attach", "update" -> {
                    val raw = (call.arguments as? Map<*, *>) ?: emptyMap<Any?, Any?>()
                    val params = HashMap<String, Any?>()
                    raw.forEach { (k, v) -> if (k is String) params[k] = v }
                    SystemFxBridge.run(
                        { SystemFxBridge.attachOrUpdate(params) },
                    ) { result.success(it) }
                }
                "detach" -> SystemFxBridge.run(
                    { SystemFxBridge.detach() },
                ) { result.success(it) }
                else -> result.notImplemented()
            }
        }

        // Shizuku（B5b）：探测 / 授权 / 会话表。所有 shell 交互在原生侧，
        // Dart 只拿结果；异常一律收敛成"不可用"由 UI 走降级。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.auradsp/shizuku",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "probe" -> submit(probeExecutor, result) {
                    val map = mapOf(
                        "installed" to ShizukuBridge.installed(applicationContext),
                        "running" to ShizukuBridge.running(),
                        "granted" to ShizukuBridge.granted(),
                        "rootAvailable" to ShizukuBridge.rootAvailable(),
                        "moduleInstalled" to ShizukuBridge.moduleInstalled(),
                        "dumpGranted" to SessionDump.hasDumpPermission(applicationContext),
                    )
                    android.util.Log.i("AuraDSP", "shizuku probe: $map")
                    map
                }

                "requestPermission" -> requestShizukuPermission(result)

                "grant" -> submit(probeExecutor, result) {
                    val ok = ShizukuBridge.grantSelf(applicationContext)
                    ok
                }

                // 未运行时引导用户去 Shizuku App 启动服务
                "openShizuku" -> {
                    val intent = packageManager.getLaunchIntentForPackage(
                        ShizukuBridge.SHIZUKU_PKG,
                    )
                    if (intent == null) {
                        result.success(false)
                    } else {
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                }

                "sessions" -> submit(probeExecutor, result) {
                    val policy = ShizukuBridge.dumpAudioPolicy()
                    val policyOk = policy != null &&
                        SessionDump.hasPlayerSection(policy)
                    val audio = if (policyOk) null else ShizukuBridge.dumpAudioService()
                    val audioOk = audio != null &&
                        SessionDump.hasAudioServiceSection(audio)
                    val pm = applicationContext.packageManager
                    val selfUid = Process.myUid()
                    // Android 11+ 包可见性：getPackagesForUid/getNameForUid 对
                    // 未声明 queries 的应用都返回 null，包名解析必须借 shell
                    // 通道（pm list packages -U），一次拿全量 uid→包名映射。
                    val shellMap = HashMap<Int, String>()
                    ShizukuBridge.exec("pm list packages -U")?.lineSequence()?.forEach { line ->
                        val pkg = Regex("""package:(\S+)""").find(line)?.groupValues?.get(1)
                        val uid = Regex("""uid:(\d+)""").find(line)?.groupValues?.get(1)?.toIntOrNull()
                        if (pkg != null && uid != null) shellMap[uid] = pkg
                    }
                    fun pkgOf(uid: Int): String? =
                        pm.getPackagesForUid(uid)?.firstOrNull() ?: shellMap[uid]
                    val list = if (!policyOk && !audioOk) {
                        emptyList()
                    } else {
                        SessionDump.parseMerged(policy, audio, selfUid) { uid ->
                            pkgOf(uid)
                        }.map {
                            mapOf(
                                "sessionId" to it.sessionId,
                                "uid" to it.uid,
                                "packageName" to it.packageName,
                                "usage" to it.usage,
                                "captureAllowed" to it.captureAllowed,
                            )
                        }
                    }
                    android.util.Log.i(
                        "AuraDSP",
                        "shizuku sessions: parsed=${list.size} policyOk=$policyOk " +
                            "audioOk=$audioOk shellMap=${shellMap.size}",
                    )
                    list
                }

                else -> result.notImplemented()
            }
        }

        // Root 经典模式（B5c）：App 进程内的 AudioEffect attach 桥。
        // 效果库由 KSU 模块注册；句柄生命周期跟随本进程。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.auradsp/root_effect",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "attach" -> submit(rootExecutor, result) {
                    val session = call.argument<Int>("session") ?: 0
                    val priority = call.argument<Int>("priority") ?: 0
                    val map = RootEffectBridge.attach(session, priority)
                    map
                }

                "detach" -> submit(rootExecutor, result) {
                    RootEffectBridge.detach()
                    true
                }

                "setEnabled" -> submit(rootExecutor, result) {
                    val ok = RootEffectBridge.setEnabled(call.argument<Boolean>("enabled") ?: false)
                    ok
                }

                "setParam" -> submit(rootExecutor, result) {
                    val name = call.argument<String>("name") ?: ""
                    val value = call.argument<ByteArray>("value")
                    val ok = RootEffectBridge.setParam(name, value)
                    ok
                }

                "getParam" -> submit(rootExecutor, result) {
                    val name = call.argument<String>("name") ?: ""
                    val capacity = call.argument<Int>("capacity") ?: 4
                    val bytes = RootEffectBridge.getParam(name, capacity)
                    bytes
                }

                // A-04/A-05：把 App 私有文件（IR/VDC）中转给 HAL 可读目录。
                "stageFile" -> submit(rootExecutor, result) {
                    val path = call.argument<String>("path") ?: ""
                    RootEffectBridge.stageFile(path)
                }

                "status" -> submit(rootExecutor, result) {
                    val map = RootEffectBridge.status()
                    map
                }

                // B5d 增强模式：su 会话表（当前出声应用）与按会话释放。
                "sessions" -> submit(rootExecutor, result) {
                    val list = RootEffectBridge.sessions()
                    list
                }

                "detachSession" -> submit(rootExecutor, result) {
                    val session = call.argument<Int>("session") ?: -1
                    val ok = RootEffectBridge.detachSession(session)
                    ok
                }

                // B5d 后台守望（2026-12-06）：会话轮询与 attach/detach 在
                // 独立 root 守护进程里跑（App 退后台整个 UID cgroup 被 OEM
                // 冻结，进程内轮询——Dart 或 Java——都会停）。
                "watchStart" -> submit(rootExecutor, result) {
                    val uids = call.argument<List<Int>>("uids")?.toIntArray() ?: intArrayOf()
                    val ok = WatchDaemonClient.ensureAndStart(this, uids)
                    ok
                }

                "watchUids" -> submit(rootExecutor, result) {
                    val uids = call.argument<List<Int>>("uids")?.toIntArray() ?: intArrayOf()
                    val ok = WatchDaemonClient.updateUids(uids)
                    ok
                }

                "watchStop" -> submit(rootExecutor, result) {
                    val ok = WatchDaemonClient.stop()
                    ok
                }

                "watchStatus" -> submit(rootExecutor, result) {
                    val map = WatchDaemonClient.status()?.let { jsonToWireMap(it) }
                    map
                }

                "watchSetParam" -> submit(rootExecutor, result) {
                    val name = call.argument<String>("name") ?: ""
                    val value = call.argument<ByteArray>("value")
                    val ok = WatchDaemonClient.setParam(name, value)
                    ok
                }

                "watchGetParam" -> submit(rootExecutor, result) {
                    val name = call.argument<String>("name") ?: ""
                    val capacity = call.argument<Int>("capacity") ?: 4
                    val bytes = WatchDaemonClient.getParam(name, capacity)
                    bytes
                }

                // A-05 第 9 轮：会话列表应用图标（仅获得「获取应用列表」权限时加载）。
                "appListPermission" -> submit(probeExecutor, result) {
                    mapOf(
                        "available" to AppIconBridge.permissionAvailable(applicationContext),
                        "granted" to AppIconBridge.permissionGranted(applicationContext),
                    )
                }

                "requestAppListPermission" -> {
                    if (!AppIconBridge.permissionAvailable(applicationContext)) {
                        result.success(false)
                    } else if (AppIconBridge.permissionGranted(applicationContext)) {
                        result.success(true)
                    } else {
                        pendingAppListPermission?.success(false)
                        pendingAppListPermission = result
                        try {
                            requestPermissions(
                                arrayOf(AppIconBridge.PERMISSION),
                                REQ_APP_LIST,
                            )
                        } catch (t: Throwable) {
                            pendingAppListPermission = null
                            result.error(
                                "request_failed",
                                t.message ?: "request failed",
                                null,
                            )
                        }
                    }
                }

                "appIcons" -> {
                    val packages = call.argument<List<*>>("packages")
                        ?.filterIsInstance<String>()
                        ?: emptyList()
                    submit(ioExecutor, result) {
                        AppIconBridge.icons(applicationContext, packages)
                    }
                }

                else -> result.notImplemented()
            }
        }

        // 测试源直通播放（2026-12-04）：Android 本地引擎没有输出设备，
        // 波形/文件走 AudioTrack/MediaPlayer 直通试听（不经过本地 DSP）。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.auradsp/testsource",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startTone", "updateTone" -> {
                    val shape = call.argument<String>("shape") ?: "sine"
                    val freq = call.argument<Double>("freq") ?: 440.0
                    val sweep = call.argument<Boolean>("sweep") ?: false
                    val map = if (call.method == "startTone") {
                        TestSourcePlayer.startTone(shape, freq, sweep)
                    } else {
                        TestSourcePlayer.updateTone(shape, freq, sweep)
                    }
                    result.success(map)
                }

                "startFile" -> {
                    val path = call.argument<String>("path") ?: ""
                    if (path.isEmpty()) {
                        result.success(mapOf("error" to "bad_args"))
                        return@setMethodCallHandler
                    }
                    submit(ioExecutor, result) {
                        val map = TestSourcePlayer.startFile(path)
                        map
                    }
                }

                "pause" -> {
                    TestSourcePlayer.pause()
                    result.success(true)
                }

                "resume" -> {
                    TestSourcePlayer.resume()
                    result.success(true)
                }

                "seek" -> {
                    TestSourcePlayer.seek(call.argument<Double>("ratio") ?: 0.0)
                    result.success(true)
                }

                "stop" -> {
                    TestSourcePlayer.stop()
                    result.success(true)
                }

                "status" -> result.success(TestSourcePlayer.status())

                else -> result.notImplemented()
            }
        }

        // 媒体会话（2026-12-04）：歌词同步读取当前播放曲目。
        // 需要用户授予「通知使用权」（AuraNotificationListenerService）。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.auradsp/mediasession",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> submit(probeExecutor, result) {
                    val map = MediaSessionBridge.status(applicationContext)
                    map
                }

                "openSettings" -> {
                    MediaSessionBridge.openSettings(applicationContext)
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }
    }

    /** 请求 Shizuku 授权（对话框必须由前台 Activity 发起）。 */
    private fun requestShizukuPermission(result: MethodChannel.Result) {
        if (!ShizukuBridge.running()) {
            result.success(false)
            return
        }
        if (ShizukuBridge.granted()) {
            result.success(true)
            return
        }
        pendingShizuku?.success(false)
        pendingShizuku = result
        if (shizukuListener == null) {
            val listener = object : Shizuku.OnRequestPermissionResultListener {
                override fun onRequestPermissionResult(requestCode: Int, grantResult: Int) {
                    if (requestCode != ShizukuBridge.REQ_SHIZUKU_PERMISSION) return
                    val pending = pendingShizuku ?: return
                    pendingShizuku = null
                    pending.success(grantResult == PackageManager.PERMISSION_GRANTED)
                }
            }
            shizukuListener = listener
            Shizuku.addRequestPermissionResultListener(listener)
        }
        try {
            Shizuku.requestPermission(ShizukuBridge.REQ_SHIZUKU_PERMISSION)
        } catch (e: Exception) {
            pendingShizuku = null
            result.error("shizuku_request_failed", e.message ?: "request failed", null)
        }
    }

    private fun startCaptureWithConsent(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        val handle = (call.argument<Number>("handle"))?.toLong() ?: 0L
        if (handle == 0L) {
            result.error("bad_args", "engine handle is required", null)
            return
        }
        // 连点两下电源开关时，把上一次还在等授权的调用如实收尾
        pendingCapture?.success(mapOf("started" to false, "error" to "superseded"))
        pendingCapture = result
        pendingHandle = handle
        pendingFrames = (call.argument<Number>("frames"))?.toInt() ?: 256
        pendingSampleRate = (call.argument<Number>("sampleRate"))?.toInt() ?: 48000
        pendingOutput = call.argument<String>("output") ?: "music"
        pendingMuteMedia = call.argument<Boolean>("muteMedia") == true
        pendingUids = (call.argument<List<*>>("uids") ?: emptyList<Any?>())
            .filterIsInstance<Number>()
            .map { it.toInt() }
            .toIntArray()
        pendingMuteSessions = call.argument<Boolean>("muteSessions") == true

        // Android 13+ 不允许同一轮连续两次 requestPermissions()：需要 RECORD_AUDIO 时
        // 把 POST_NOTIFICATIONS 合并进同一次请求；已持有 RECORD_AUDIO 且仅缺通知权限时，
        // 先完成通知权限回调再弹投射授权，避免并发弹窗丢失。
        val needRecordAudio = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        val needNotification = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        if (needRecordAudio) {
            val perms = mutableListOf(Manifest.permission.RECORD_AUDIO)
            if (needNotification) {
                perms.add(Manifest.permission.POST_NOTIFICATIONS)
            }
            requestPermissions(perms.toTypedArray(), REQ_RECORD_AUDIO)
            return
        }
        if (needNotification) {
            requestNotificationPermissionIfNeeded()
            return
        }
        launchProjectionConsent(result)
    }

    /** 弹系统投射授权框（RECORD_AUDIO 已就位时才会走到这里）。 */
    private fun launchProjectionConsent(result: MethodChannel.Result) {
        val manager = getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(manager.createScreenCaptureIntent(), REQ_PROJECTION)
        } catch (e: Exception) {
            pendingCapture = null
            result.error("consent_failed", e.message ?: "cannot show consent", null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == REQ_NOTIFICATION) {
            pendingCapture?.let { launchProjectionConsent(it) }
            return
        }
        if (requestCode == REQ_APP_LIST) {
            val pending = pendingAppListPermission
            pendingAppListPermission = null
            pending?.success(AppIconBridge.permissionGranted(applicationContext))
            return
        }
        if (requestCode == REQ_RECORD_AUDIO) {
            val pending = pendingCapture
            val idx = permissions.indexOf(Manifest.permission.RECORD_AUDIO)
            val granted = if (idx >= 0 && idx < grantResults.size) {
                grantResults[idx] == PackageManager.PERMISSION_GRANTED
            } else {
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            }
            if (granted) {
                if (pending != null) launchProjectionConsent(pending)
            } else {
                // 录音权限被拒 → 捕获必然抓不到数据，如实回错误码，不装作在跑
                pendingCapture = null
                pending?.success(mapOf("started" to false, "error" to "mic_denied"))
            }
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    /**
     * Android 13+ 前台服务通知需要 POST_NOTIFICATIONS 才能在通知栏可见。
     * 拒绝不影响服务运行（系统仍会显示 FGS 的豁免卡片），所以这里 fire-and-forget。
     */
    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFICATION)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PROJECTION) {
            val pending = pendingCapture
            pendingCapture = null
            // 2026-12-12（Codex review #46 P2）：迟到的授权必须忽略。
            // 若用户在授权弹窗期间调用了 stop，stop 已把 pendingCapture 置空
            // 并回了 "cancelled"；此时用户再点同意，下面仍会 startCapture，
            // 于是「已经返回 cancelled 的 start」之后服务却真的开始捕获。
            // pending 为 null 即表示这次请求已被取消/被取代，直接返回。
            if (pending == null) {
                android.util.Log.i(
                    "AuraDSP",
                    "忽略迟到的投影授权（请求已取消或已被取代）",
                )
                return
            }
            if (resultCode == Activity.RESULT_OK && data != null) {
                try {
                    AuraForegroundService.startCapture(
                        applicationContext,
                        resultCode,
                        data,
                        pendingHandle,
                        pendingFrames,
                        pendingSampleRate,
                        pendingOutput,
                        pendingMuteMedia,
                        pendingUids,
                        pendingMuteSessions,
                    )
                    pending.success(mapOf("started" to true, "error" to null))
                } catch (e: Exception) {
                    pending.error("capture_start_failed", e.message ?: "start failed", null)
                }
            } else {
                // 用户拒绝：如实回 false，Dart 侧保持旁路态并给出说明
                pending.success(mapOf("started" to false, "error" to "denied"))
            }
            return
        }
        // 先给 SAF 桥判：它只认自己的 requestCode，其余仍走 Flutter 的插件分派
        if (SafBridge.onActivityResult(this, requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if ((keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) &&
            AuraForegroundService.capturing && AuraForegroundService.exclusive
        ) {
            if (ExclusiveAudio.adjustVolume(
                    applicationContext,
                    raise = keyCode == KeyEvent.KEYCODE_VOLUME_UP,
                )
            ) {
                return true
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onDestroy() {
        // AND-23：全部待决结果收尾、listener 摘除（闭包捕获 Activity，
        // 不摘会在重建时累积并泄漏旧实例）。
        pendingCapture?.success(mapOf("started" to false, "error" to "activity_destroyed"))
        pendingCapture = null
        pendingShizuku?.success(false)
        pendingShizuku = null
        pendingAppListPermission?.success(false)
        pendingAppListPermission = null
        shizukuListener?.let {
            runCatching { Shizuku.removeRequestPermissionResultListener(it) }
        }
        shizukuListener = null
        if (AuraForegroundService.stateListener === serviceStateListener) {
            AuraForegroundService.stateListener = null
        }
        serviceStateListener = null
        ioExecutor.shutdownNow()
        probeExecutor.shutdownNow()
        rootExecutor.shutdownNow()
        super.onDestroy()
    }

    private companion object {
        const val REQ_PROJECTION = 4301
        const val REQ_NOTIFICATION = 4201
        const val REQ_RECORD_AUDIO = 4302
        const val REQ_APP_LIST = 4303
    }
}
