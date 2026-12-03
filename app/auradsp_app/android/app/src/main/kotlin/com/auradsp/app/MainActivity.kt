package com.auradsp.app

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
    }

    override fun onDestroy() {
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}
