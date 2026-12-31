package com.auradsp.app

import android.content.Context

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
