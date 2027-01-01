package com.auradsp.app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.IBinder
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.FileInputStream
import java.io.InputStreamReader

/**
 * 会话表解析（B5b）：`dumpsys media.audio_policy` 的播放器段。
 * 段头跨版本：旧版为 `Players:`，Android 10+/13+ 为 `AudioTrack Clients:`
 * 或 `AudioTrack clients (N):`（A-05 真机反馈刷新不出应用即旧检查只认 Players）。
 *
 * 兼容两代格式（与 RootlessJamesDSP 同源，API 29/33 回归风险由冒烟单测覆盖）：
 *  - API 29+：`Session Id: N UID: M ... Content type: X Usage: Y`
 *  - API 33+：`Session ID: N; uid M; ... Content type: X Usage: Y`
 *
 * 另解析 `allowPlaybackCapture=..., packageName=...` 日志段：被应用自己
 * 声明禁止捕获（ALLOW_CAPTURE_BY_NONE）的包在 UI 里要如实标注。
 *
 * AND-20（2026-12-29）：与守护进程 SessionParser 同口径，排除自身 uid
 * 与 audioserver（1047）。
 */
object SessionDump {
    /** Android AID_AUDIOSERVER（与守护进程 SessionParser.AID_AUDIOSERVER 同值）。 */
    const val AID_AUDIOSERVER = 1047
    data class Entry(
        val sessionId: Int,
        val uid: Int,
        val packageName: String,
        val usage: String,
        val contentType: String,
        val captureAllowed: Boolean,
    )

    /**
     * 跨行扫描段必须以「下一个会话块头」为界。原实现用裸 `[\S\s]*?`
     * 跨过玩家边界，会把下一玩家的 Content type/Usage 配到当前玩家
     * 的 session/uid 上。
     */
    private const val BLOCK_BODY =
        """(?:(?!\r?\n\s*Session I[Dd]:)[\S\s])*?"""

    private val playerSectionRegex = Regex(
        """(?i)(?:\bPlayers\b|AudioTrack\s+clients?\b)""",
    )
    private val sessionRegex = Regex(
        """Session Id:\s*(\d+)\s+UID:\s*(\d+)$BLOCK_BODY Attributes:$BLOCK_BODY Content type:\s*(\w+)\s*Usage:\s*(\w+)""",
    )
    private val sessionRegex33 = Regex(
        """Session ID:\s*(\d+);\s*(?:uid|UID)\s*(\d+);?$BLOCK_BODY Attributes:$BLOCK_BODY Content type:\s*(\w+)\s*Usage:\s*(\w+)""",
    )
    private val captureAllowedRegex = Regex(
        """allowPlaybackCapture=(\S+)(?:\s*,).+packageName=(\S+)""",
    )

    /** 输出是否含播放器段（新旧段头都认；无特征段视为查询失败）。 */
    fun hasPlayerSection(dump: String): Boolean =
        playerSectionRegex.containsMatchIn(dump)

    /**
     * 当前应用是否持有 DUMP 权限。Rootless 附加模式 / Shizuku 模式用它
     * 直接向 audio_policy 取会话表（无需 Shizuku 服务在跑）；权限可经
     * 一次性 `adb shell pm grant` 或 Shizuku 的 `grantSelf` 获得。
     */
    fun hasDumpPermission(context: Context): Boolean = try {
        context.checkSelfPermission(Manifest.permission.DUMP) ==
            PackageManager.PERMISSION_GRANTED
    } catch (_: Throwable) {
        false
    }

    /**
     * 直接 binder dump `media.audio_policy`（需要 DUMP 权限）。
     * 与 RootlessJamesDSP 的 DumpUtils 同路径：ServiceManager.getService
     * 拿 binder，dumpAsync 写进管道再读取。失败/无权限返回 null。
     */
    fun dumpDirect(context: Context): String? {
        if (!hasDumpPermission(context)) return null
        HiddenApiExempt.ensure(
            "Landroid/os/ServiceManager;",
            "Landroid/os/IBinder;",
        )
        var readPipe: ParcelFileDescriptor? = null
        var writePipe: ParcelFileDescriptor? = null
        try {
            val serviceManager = Class.forName("android.os.ServiceManager")
            val getService = serviceManager.getMethod(
                "getService",
                String::class.java,
            )
            val binder = getService.invoke(null, "media.audio_policy") as? IBinder
                ?: return null
            val pipe = ParcelFileDescriptor.createPipe()
            readPipe = pipe[0]
            writePipe = pipe[1]
            val fd = writePipe.fileDescriptor
            val dumpAsync = try {
                IBinder::class.java.getMethod(
                    "dumpAsync",
                    Int::class.javaPrimitiveType,
                    Array<String>::class.java,
                )
            } catch (_: Throwable) {
                null
            }
            if (dumpAsync != null) {
                dumpAsync.invoke(binder, fd, emptyArray<String>())
            } else {
                IBinder::class.java.getMethod(
                    "dump",
                    Int::class.javaPrimitiveType,
                    Array<String>::class.java,
                ).invoke(binder, fd, emptyArray<String>())
            }
            runCatching { writePipe.close() }
            writePipe = null
            val fis = FileInputStream(readPipe.fileDescriptor)
            val reader = InputStreamReader(fis, Charsets.UTF_8)
            val dump = reader.readText()
            reader.close()
            fis.close()
            return dump
        } catch (t: Throwable) {
            Log.w("AuraDSP", "direct audio_policy dump failed: ${t.message}")
            return null
        } finally {
            runCatching { writePipe?.close() }
            runCatching { readPipe?.close() }
        }
    }

    /** 会话 usage 是否可被 AudioPlaybackCapture 捕获（MEDIA/GAME/UNKNOWN）。 */
    fun isRecordableUsage(usage: String): Boolean {
        val u = usage.uppercase().trim()
        return u.contains("USAGE_UNKNOWN") ||
            u.contains("USAGE_MEDIA") ||
            u.contains("USAGE_GAME")
    }

    /**
     * [pkgOfUid] 把 uid 解析成包名（PackageManager 查询）；查不到回退 uid 串。
     * 自身 uid 的会话被过滤（我们的处理音输出不该出现在"当前出声应用"里）。
     */
    fun parse(dump: String, selfUid: Int, pkgOfUid: (Int) -> String?): List<Entry> {
        val allowedByPkg = HashMap<String, Boolean>()
        captureAllowedRegex.findAll(dump).forEach { m ->
            val allowed = m.groupValues[1].trim().lowercase() == "true"
            val pkg = m.groupValues[2].removePrefix("shared:")
            allowedByPkg[pkg] = allowed
        }

        // 两代格式各自匹配后合并：同一份 dump 可能同时含两代块（系统升级
        // 后的日志/混合输出），不能因为 29 式先命中就丢掉全部 33 式条目。
        // 同 session id 由 bySession 覆盖去重。
        val matches = sessionRegex.findAll(dump).toList() +
            sessionRegex33.findAll(dump).toList()

        val bySession = LinkedHashMap<Int, Entry>()
        for (m in matches) {
            val sid = m.groupValues[1].toIntOrNull() ?: continue
            val uid = m.groupValues[2].toIntOrNull() ?: continue
            if (uid == selfUid || uid == AID_AUDIOSERVER) continue
            val contentType = m.groupValues[3]
            val usage = m.groupValues[4]
            val pkg = pkgOfUid(uid) ?: uid.toString()
            bySession[sid] = Entry(
                sessionId = sid,
                uid = uid,
                packageName = pkg,
                usage = usage,
                contentType = contentType,
                captureAllowed = allowedByPkg[pkg] ?: true,
            )
        }
        return bySession.values.toList()
    }
}
