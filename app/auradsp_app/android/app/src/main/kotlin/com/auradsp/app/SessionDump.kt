package com.auradsp.app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.IBinder
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.FileDescriptor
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
 * A-02 第 9 轮真机：Android 13（API 33）的 `media.audio_policy` 不再输出
 * Players/AudioTrack Clients 段（`dumpsys media.audio_policy` 完全没有
 * 会话块），活跃播放会话只在 `dumpsys audio`（AudioService）的
 * `PlaybackActivityMonitor` `players:` 里以 `AudioPlaybackConfiguration`
 * 行出现（带 `u/pid:uid/pid ... usage=... content=... sessionId:N`）。
 * 因此会话发现合并两份 dump：audio_policy 提供旧设备播放器段与捕获白名单，
 * audio 提供现代设备活跃播放器；两者任一有效即视为查询成功。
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
    private val audioServiceSectionRegex = Regex(
        """PlaybackActivityMonitor\s+dump\s+time|AudioPlaybackConfiguration\b""",
    )
    private val sessionRegex = Regex(
        """Session Id:\s*(\d+)\s+UID:\s*(\d+)$BLOCK_BODY Attributes:$BLOCK_BODY Content type:\s*(\w+)\s*Usage:\s*(\w+)""",
    )
    private val sessionRegex33 = Regex(
        """Session ID:\s*(\d+);\s*(?:uid|UID)\s*(\d+);?$BLOCK_BODY Attributes:$BLOCK_BODY Content type:\s*(\w+)\s*Usage:\s*(\w+)""",
    )
    private val audioServicePlayerRegex = Regex(
        """AudioPlaybackConfiguration\b[^\r\n]*?\bu(?:id)?/pid:(\d+)/(\d+)\b[^\r\n]*?\busage=(\w+)[^\r\n]*?\bcontent=(\w+)(?:[^\r\n]*?\bsessionId:(\d+))?""",
    )
    private val flingerHeaderApi29 = Regex("""session\s+pid\s+count""", RegexOption.IGNORE_CASE)
    private val flingerHeaderApi30 =
        Regex("""session\s+cnt\s+pid\s+uid\s+name""", RegexOption.IGNORE_CASE)
    private val flingerRowApi29 = Regex("""^\s*(\d+)\s+(\d+)\s+(\d+)\b""")
    private val flingerRowApi30 = Regex("""^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\b""")
    private val captureAllowedRegex = Regex(
        """allowPlaybackCapture=(\S+)(?:\s*,)[^\r\n]*?packageName=(\S+)""",
    )

    /** 输出是否含播放器段（新旧段头都认；无特征段视为查询失败）。 */
    fun hasPlayerSection(dump: String): Boolean =
        playerSectionRegex.containsMatchIn(dump)

    /** 输出是否含 AudioService 播放活动段（dumpsys audio 特征）。 */
    fun hasAudioServiceSection(dump: String): Boolean =
        audioServiceSectionRegex.containsMatchIn(dump)

    /**
     * 当前应用是否持有 DUMP 权限。Rootless 附加模式 / Shizuku 模式用它
     * 直接向 audio_policy/audio 取会话表（无需 Shizuku 服务在跑）；权限可经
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
    fun dumpDirect(context: Context): String? =
        dumpServiceDirect(context, "media.audio_policy")

    /**
     * 直接 binder dump `audio`（AudioService，需要 DUMP 权限）。
     * Android 13+ 的活跃播放会话只在这里的 PlaybackActivityMonitor 段。
     */
    fun dumpAudioDirect(context: Context): String? =
        dumpServiceDirect(context, "audio")

    /**
     * 直接 binder dump `media.audio_flinger`（需要 DUMP 权限）。
     * API 29/30 的 AudioPlaybackConfiguration 没有 sessionId，用这里的
     * Global session refs 表按 pid 反查。
     */
    fun dumpAudioFlingerDirect(context: Context): String? =
        dumpServiceDirect(context, "media.audio_flinger")

    private fun dumpServiceDirect(context: Context, serviceName: String): String? {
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
            val binder = getService.invoke(null, serviceName) as? IBinder
                ?: return null
            val pipe = ParcelFileDescriptor.createPipe()
            readPipe = pipe[0]
            writePipe = pipe[1]
            val fd: FileDescriptor = writePipe.fileDescriptor
            val dumpAsync = try {
                IBinder::class.java.getMethod(
                    "dumpAsync",
                    FileDescriptor::class.java,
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
                    FileDescriptor::class.java,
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
            Log.w("AuraDSP", "direct $serviceName dump failed: ${t.message}")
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

    private fun parseCaptureAllowed(dump: String): HashMap<String, Boolean> {
        val allowedByPkg = HashMap<String, Boolean>()
        captureAllowedRegex.findAll(dump).forEach { m ->
            val allowed = m.groupValues[1].trim().lowercase() == "true"
            val pkg = m.groupValues[2].removePrefix("shared:")
            allowedByPkg[pkg] = allowed
        }
        return allowedByPkg
    }

    private fun parsePolicyEntries(
        dump: String,
        selfUid: Int,
        allowedByPkg: Map<String, Boolean>,
        pkgOfUid: (Int) -> String?,
    ): List<Entry> {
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

    /**
     * 解析 `dumpsys media.audio_flinger` 的 Global session refs 表，返回
     * pid→sessionId（API 29 `session pid count` / API 30+ `session cnt pid uid name`）。
     * 同一 pid 多条时保留首条（与 RootlessJamesDSP 的覆盖方向不同，避免把
     * 后出现的播放线程误配给已结束的旧会话）。
     */
    fun parseAudioFlingerSessionRefs(dump: String): Map<Int, Int> {
        val out = LinkedHashMap<Int, Int>()
        val lines = dump.lines()
        var i = 0
        while (i < lines.size) {
            if (!lines[i].contains("Global session refs")) {
                i++
                continue
            }
            if (i + 1 >= lines.size) break
            val header = lines[i + 1]
            val api30 = flingerHeaderApi30.containsMatchIn(header)
            val api29 = flingerHeaderApi29.containsMatchIn(header)
            if (!api30 && !api29) {
                i += 2
                continue
            }
            var j = i + 2
            while (j < lines.size) {
                val line = lines[j]
                if (line.isBlank()) break
                if (api30) {
                    val m = flingerRowApi30.find(line)
                    if (m == null) break
                    val sid = m.groupValues[1].toIntOrNull() ?: break
                    val pid = m.groupValues[3].toIntOrNull() ?: break
                    if (sid > 0 && pid > 0) out.putIfAbsent(pid, sid)
                } else {
                    val m = flingerRowApi29.find(line)
                    if (m == null) break
                    val sid = m.groupValues[1].toIntOrNull() ?: break
                    val pid = m.groupValues[2].toIntOrNull() ?: break
                    if (sid > 0 && pid > 0) out.putIfAbsent(pid, sid)
                }
                j++
            }
            i = j
        }
        return out
    }

    private fun parseAudioServiceEntries(
        dump: String,
        selfUid: Int,
        allowedByPkg: Map<String, Boolean>,
        pkgOfUid: (Int) -> String?,
        pidToSid: Map<Int, Int> = emptyMap(),
    ): List<Entry> {
        val bySession = LinkedHashMap<Int, Entry>()
        for (m in audioServicePlayerRegex.findAll(dump)) {
            val uid = m.groupValues[1].toIntOrNull() ?: continue
            val pid = m.groupValues[2].toIntOrNull() ?: continue
            val usage = m.groupValues[3]
            val contentType = m.groupValues[4]
            var sid = m.groupValues[5].toIntOrNull() ?: 0
            if (sid <= 0) sid = pidToSid[pid] ?: 0
            if (sid <= 0) continue
            if (uid == selfUid || uid == AID_AUDIOSERVER) continue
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

    /**
     * [pkgOfUid] 把 uid 解析成包名（PackageManager 查询）；查不到回退 uid 串。
     * 自身 uid 的会话被过滤（我们的处理音输出不该出现在"当前出声应用"里）。
     */
    fun parse(dump: String, selfUid: Int, pkgOfUid: (Int) -> String?): List<Entry> {
        val allowedByPkg = parseCaptureAllowed(dump)
        return parsePolicyEntries(dump, selfUid, allowedByPkg, pkgOfUid)
    }

    /**
     * 合并 audio_policy 与 audio 两份 dump：旧设备/模拟器从 policy 播放器段
     * 取会话，Android 13+ 从 AudioService 的 PlaybackActivityMonitor 取；
     * 捕获白名单两份都收。policyDump/audioDump 均可为 null（只解析有效源）。
     */
    fun parseMerged(
        policyDump: String?,
        audioDump: String?,
        selfUid: Int,
        pkgOfUid: (Int) -> String?,
    ): List<Entry> = parseMerged(policyDump, audioDump, null, selfUid, pkgOfUid)

    /**
     * 带 AudioFlinger 兜底的合并解析：Android 10/11 的 AudioService dump
     * 没有 sessionId 或给出 0 时，按 pid 从 Global session refs 反查。
     */
    fun parseMerged(
        policyDump: String?,
        audioDump: String?,
        audioFlingerDump: String?,
        selfUid: Int,
        pkgOfUid: (Int) -> String?,
    ): List<Entry> {
        val pidToSid = if (audioFlingerDump != null) {
            parseAudioFlingerSessionRefs(audioFlingerDump)
        } else {
            emptyMap()
        }
        val allowedByPkg = HashMap<String, Boolean>()
        if (policyDump != null) allowedByPkg.putAll(parseCaptureAllowed(policyDump))
        if (audioDump != null) allowedByPkg.putAll(parseCaptureAllowed(audioDump))

        val bySession = LinkedHashMap<Int, Entry>()
        if (policyDump != null && hasPlayerSection(policyDump)) {
            for (e in parsePolicyEntries(policyDump, selfUid, allowedByPkg, pkgOfUid)) {
                bySession[e.sessionId] = e
            }
        }
        if (audioDump != null && hasAudioServiceSection(audioDump)) {
            for (e in parseAudioServiceEntries(audioDump, selfUid, allowedByPkg, pkgOfUid, pidToSid)) {
                bySession.putIfAbsent(e.sessionId, e)
            }
        }
        return bySession.values.toList()
    }
}
