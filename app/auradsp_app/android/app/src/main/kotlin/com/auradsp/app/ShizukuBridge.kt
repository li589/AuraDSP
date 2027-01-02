package com.auradsp.app

import android.content.Context
import android.content.pm.PackageManager
import android.util.Log
import java.io.File
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import rikka.shizuku.Shizuku

/**
 * Shizuku 适配（B5b）：探测 / 授权 / 命令执行。
 *
 * 进程模型：Shizuku 服务以 shell（或 root）身份运行；[exec] 经
 * Shizuku.newProcess 借它的 shell 通道执行命令，dumpsys 会话表与
 * `pm grant` 自动授权都走这里。
 *
 * 所有 exec/探测都可能阻塞，调用方（MainActivity channel）一律放 IO 线程。
 */
object ShizukuBridge {
    private const val TAG = "AuraDSP"

    const val SHIZUKU_PKG = "moe.shizuku.privileged.api"

    /** Shizuku 权限请求的 requestCode（跨进程回收结果用）。 */
    const val REQ_SHIZUKU_PERMISSION = 4401

    fun installed(ctx: Context): Boolean = try {
        ctx.packageManager.getPackageInfo(SHIZUKU_PKG, 0)
        true
    } catch (_: Exception) {
        false
    }

    fun running(): Boolean = try {
        Shizuku.pingBinder()
    } catch (_: Throwable) {
        false
    }

    fun granted(): Boolean = try {
        running() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
    } catch (_: Throwable) {
        false
    }

    /** root 可用性（su -c id）。经典/增强模式的入口判据。 */
    fun rootAvailable(): Boolean {
        var process: Process? = null
        return try {
            process = ProcessBuilder("su", "-c", "id").redirectErrorStream(true).start()
            val outRef = AtomicReference("")
            // Drain stdout on a daemon thread so waitFor enforces a real 2s wall-clock timeout.
            val reader = Thread {
                outRef.set(
                    runCatching { process.inputStream.bufferedReader().readText() }
                        .getOrDefault(""),
                )
            }.apply {
                isDaemon = true
                start()
            }
            if (!process.waitFor(2, TimeUnit.SECONDS)) {
                process.destroyForcibly()
                reader.join(200)
                return false
            }
            reader.join(200)
            process.exitValue() == 0 && outRef.get().contains("uid=0")
        } catch (_: Throwable) {
            runCatching { process?.destroyForcibly() }
            false
        }
    }

    /**
     * 模块部署探测：效果库已进 /vendor/lib64/soundfx 即视为模块生效。
     * 不用 /data/adb/modules：应用进程无权限访问 /data/adb（目录 0700），
     * File.exists() 必然 false；soundfx 目录全局可读，是真实的部署事实。
     */
    fun moduleInstalled(): Boolean = try {
        File("/vendor/lib64/soundfx/libauradsp_effect.so").exists()
    } catch (_: Throwable) {
        false
    }

    /**
     * 经 Shizuku shell 执行命令并返回 stdout；服务未运行/失败返回 null。
     *
     * api 13.x 把 `Shizuku.newProcess` 收成私有，官方通道只剩反射
     * （RootlessJamesDSP 同款做法：getDeclaredMethod + setAccessible）。
     */
    fun exec(cmd: String): String? {
        if (!running()) return null
        return try {
            val m = Shizuku::class.java.getDeclaredMethod(
                "newProcess",
                Array<String>::class.java,
                Array<String>::class.java,
                String::class.java,
            )
            m.isAccessible = true
            val process = m.invoke(null, arrayOf("sh", "-c", cmd), null, null) as Process
            // readText 到 EOF 即命令结束；ShizukuRemoteProcess 的退出探测有
            // 竞态（waitFor 偶尔抛 "process hasn't exited"），收尾错误不影响输出。
            val out = process.inputStream.bufferedReader().readText()
            try {
                process.waitFor(5, TimeUnit.SECONDS)
            } catch (_: Throwable) {
            }
            try {
                process.destroy()
            } catch (_: Throwable) {
            }
            out
        } catch (t: Throwable) {
            Log.w(TAG, "shizuku exec failed: ${t.message}")
            null
        }
    }

    /**
     * 自动授权：DUMP（dumpsys 会话表）与 RECORD_AUDIO（免手动对话框）。
     * DUMP 是 development 级签名权限，shell 身份可 pm grant。
     */
    fun grantSelf(ctx: Context): Boolean {
        val pkg = ctx.packageName
        val out = exec(
            "pm grant $pkg android.permission.DUMP; " +
                "pm grant $pkg android.permission.RECORD_AUDIO; echo granted",
        ) ?: return false
        return out.contains("granted")
    }

    /** 会话表原始 dump（dumpsys media.audio_policy）。 */
    fun dumpAudioPolicy(): String? = exec("dumpsys media.audio_policy")

    /** AudioService 原始 dump（dumpsys audio；Android 13+ 活跃播放会话来源）。 */
    fun dumpAudioService(): String? = exec("dumpsys audio")

    /** AudioFlinger 原始 dump（API 29/30 无 sessionId 时按 pid 反查）。 */
    fun dumpAudioFlinger(): String? = exec("dumpsys media.audio_flinger")
}
