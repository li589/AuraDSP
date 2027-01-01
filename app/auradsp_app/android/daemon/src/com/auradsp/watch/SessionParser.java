package com.auradsp.watch;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * `dumpsys media.audio_policy` 播放器段解析（守护进程版）。
 * 段头跨版本：旧版 `Players:`，Android 10+/13+ `AudioTrack Clients:` /
 * `AudioTrack clients (N):`（A-05 真机反馈刷新不出应用即旧检查只认 Players）。
 *
 * 与 App 侧 SessionDump.kt 规则一致（两代格式），保持同步：
 *  - API 29+：`Session Id: N UID: M ... Content type: X Usage: Y`
 *  - API 33+：`Session ID: N; uid M; ... Content type: X Usage: Y`
 * 另解析 allowPlaybackCapture/packageName 日志段，供 UI 标注。
 *
 * AND-20（2026-12-29）：排除集合 = 调用方自身 uid（App 的 ownerUid，
 * 不再用守护进程的 root uid 0）+ audioserver（1047）。前者避免自处理
 * 回路，后者避免给 audioserver 内部会话挂效果；空名单「其余全部处理」
 * 的语义不变。
 */
public final class SessionParser {

    /** Android AID_AUDIOSERVER（system/core/include/private/android_filesystem_config.h）。 */
    public static final int AID_AUDIOSERVER = 1047;

    public static boolean isExcludedUid(int uid, int selfUid) {
        return uid == selfUid || uid == AID_AUDIOSERVER;
    }

    public static final class Entry {
        public final int sessionId;
        public final int uid;
        public final String packageName;
        public final String usage;
        public final String contentType;
        public final boolean captureAllowed;

        Entry(int sessionId, int uid, String packageName, String usage,
              String contentType, boolean captureAllowed) {
            this.sessionId = sessionId;
            this.uid = uid;
            this.packageName = packageName;
            this.usage = usage;
            this.contentType = contentType;
            this.captureAllowed = captureAllowed;
        }
    }

    /** 跨行扫描段以「下一个会话块头」为界，避免跨玩家串用 Content type/Usage。 */
    private static final String BLOCK_BODY =
        "(?:(?!\\r?\\n\\s*Session I[Dd]:)[\\S\\s])*?";
    private static final Pattern SESSION =
        Pattern.compile("Session Id:\\s*(\\d+)\\s+UID:\\s*(\\d+)" + BLOCK_BODY + "Attributes:" + BLOCK_BODY + "Content type:\\s*(\\w+)\\s*Usage:\\s*(\\w+)");
    private static final Pattern SESSION_33 =
        Pattern.compile("Session ID:\\s*(\\d+);\\s*(?:uid|UID)\\s*(\\d+);?" + BLOCK_BODY + "Attributes:" + BLOCK_BODY + "Content type:\\s*(\\w+)\\s*Usage:\\s*(\\w+)");
    private static final Pattern PLAYER_SECTION =
        Pattern.compile("(?i)(?:\\bPlayers\\b|AudioTrack\\s+clients?\\b)");
    private static final Pattern CAPTURE_ALLOWED =
        Pattern.compile("allowPlaybackCapture=(\\S+)(?:\\s*,).+packageName=(\\S+)");

    private SessionParser() {
    }

    /** 输出是否含播放器段（新旧段头都认；无特征段视为查询失败）。 */
    public static boolean hasPlayerSection(String dump) {
        return dump != null && PLAYER_SECTION.matcher(dump).find();
    }

    public static List<Entry> parse(String dump, int selfUid, Map<Integer, String> pkgOfUid) {
        HashMap<String, Boolean> allowedByPkg = new HashMap<>();
        Matcher am = CAPTURE_ALLOWED.matcher(dump);
        while (am.find()) {
            boolean allowed = am.group(1).trim().toLowerCase().equals("true");
            String pkg = am.group(2).replaceFirst("^shared:", "");
            allowedByPkg.put(pkg, allowed);
        }

        List<MatchResult> matches = new ArrayList<>();
        Matcher m = SESSION.matcher(dump);
        while (m.find()) matches.add(new MatchResult(m.group(1), m.group(2), m.group(3), m.group(4)));
        m = SESSION_33.matcher(dump);
        while (m.find()) matches.add(new MatchResult(m.group(1), m.group(2), m.group(3), m.group(4)));

        LinkedHashMap<Integer, Entry> bySession = new LinkedHashMap<>();
        for (MatchResult r : matches) {
            Integer sid = parseInt(r.sid);
            Integer uid = parseInt(r.uid);
            if (sid == null || uid == null) continue;
            if (isExcludedUid(uid, selfUid)) continue;
            String pkg = pkgOfUid.get(uid);
            if (pkg == null) pkg = String.valueOf(uid);
            Boolean allowed = allowedByPkg.get(pkg);
            bySession.put(sid, new Entry(
                sid, uid, pkg, r.usage, r.contentType,
                allowed == null ? true : allowed));
        }
        return new ArrayList<>(bySession.values());
    }

    private static Integer parseInt(String s) {
        try {
            return Integer.parseInt(s.trim());
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static final class MatchResult {
        final String sid;
        final String uid;
        final String contentType;
        final String usage;

        MatchResult(String sid, String uid, String contentType, String usage) {
            this.sid = sid;
            this.uid = uid;
            this.contentType = contentType;
            this.usage = usage;
        }
    }
}
