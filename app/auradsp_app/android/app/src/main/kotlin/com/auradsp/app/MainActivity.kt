package com.auradsp.app

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    // 解包是重 IO，放在单线程池里跑，不占平台主线程（主线程卡住会被 ANR）。
    private val ioExecutor = Executors.newSingleThreadExecutor()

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
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // 先给 SAF 桥判：它只认自己的 requestCode，其余仍走 Flutter 的插件分派
        if (SafBridge.onActivityResult(this, requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}
