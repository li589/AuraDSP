package com.auradsp.auradsp_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
    }
}
