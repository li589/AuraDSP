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
 * A-02 第 9 轮真机：Android 13 的 media.audio_policy 不再输出播放器段，
 * 活跃播放会话只在 `dumpsys audio`（AudioService）的 PlaybackActivityMonitor
 * `AudioPlaybackConfiguration` 行里（u/pid:uid/pid ... usage=... content=...
 * sessionId:N）。parseMerged 合并两份 dump；policy 仍提供捕获白名单。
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
    private static final Pattern AUDIO_SERVICE_SECTION =
        Pattern.compile("PlaybackActivityMonitor\\s+dump\\s+time|AudioPlaybackConfiguration\\b");
    private static final Pattern AUDIO_SERVICE_PLAYER =
        Pattern.compile("AudioPlaybackConfiguration\\b[^\\r\\n]*?\\bu(?:id)?/pid:(\\d+)/(\\d+)\\b[^\\r\\n]*?\\busage=(\\w+)[^\\r\\n]*?\\bcontent=(\\w+)[^\\r\\n]*?\\bsessionId:(\\d+)");
    private static final Pattern CAPTURE_ALLOWED =
        Pattern.compile("allowPlaybackCapture=(\\S+)(?:\\s*,)[^\\r\\n]*?packageName=(\\S+)");

    private SessionParser() {
    }

    /** 输出是否含播放器段（新旧段头都认；无特征段视为查询失败）。 */
    public static boolean hasPlayerSection(String dump) {
        return dump != null && PLAYER_SECTION.matcher(dump).find();
    }

    /** 输出是否含 AudioService 播放活动段（dumpsys audio 特征）。 */
    public static boolean hasAudioServiceSection(String dump) {
        return dump != null && AUDIO_SERVICE_SECTION.matcher(dump).find();
    }

    public static List<Entry> parse(String dump, int selfUid, Map<Integer, String> pkgOfUid) {
        HashMap<String, Boolean> allowedByPkg = new HashMap<>();
        collectCaptureAllowed(dump, allowedByPkg);
        LinkedHashMap<Integer, Entry> bySession = new LinkedHashMap<>();
        parsePolicyInto(dump, selfUid, pkgOfUid, allowedByPkg, bySession);
        return new ArrayList<>(bySession.values());
    }

    /**
     * 合并 audio_policy 与 audio 两份 dump：旧设备/模拟器从 policy 播放器段
     * 取会话，Android 13+ 从 AudioService 的 PlaybackActivityMonitor 取；
     * 捕获白名单两份都收。任一份可为 null（只解析有效源）。
     */
    public static List<Entry> parseMerged(String policyDump, String audioDump,
            int selfUid, Map<Integer, String> pkgOfUid) {
        HashMap<String, Boolean> allowedByPkg = new HashMap<>();
        if (policyDump != null) collectCaptureAllowed(policyDump, allowedByPkg);
        if (audioDump != null) collectCaptureAllowed(audioDump, allowedByPkg);

        LinkedHashMap<Integer, Entry> bySession = new LinkedHashMap<>();
        if (policyDump != null && hasPlayerSection(policyDump)) {
            parsePolicyInto(policyDump, selfUid, pkgOfUid, allowedByPkg, bySession);
        }
        if (audioDump != null && hasAudioServiceSection(audioDump)) {
            parseAudioServiceInto(audioDump, selfUid, pkgOfUid, allowedByPkg, bySession);
        }
        return new ArrayList<>(bySession.values());
    }

    private static void collectCaptureAllowed(String dump, HashMap<String, Boolean> allowedByPkg) {
        if (dump == null) return;
        Matcher am = CAPTURE_ALLOWED.matcher(dump);
        while (am.find()) {
            boolean allowed = am.group(1).trim().toLowerCase().equals("true");
            String pkg = am.group(2).replaceFirst("^shared:", "");
            allowedByPkg.put(pkg, allowed);
        }
    }

    private static void parsePolicyInto(String dump, int selfUid,
            Map<Integer, String> pkgOfUid, Map<String, Boolean> allowedByPkg,
            LinkedHashMap<Integer, Entry> bySession) {
        List<MatchResult> matches = new ArrayList<>();
        Matcher m = SESSION.matcher(dump);
        while (m.find()) matches.add(new MatchResult(m.group(1), m.group(2), m.group(3), m.group(4)));
        m = SESSION_33.matcher(dump);
        while (m.find()) matches.add(new MatchResult(m.group(1), m.group(2), m.group(3), m.group(4)));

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
    }

    private static void parseAudioServiceInto(String dump, int selfUid,
            Map<Integer, String> pkgOfUid, Map<String, Boolean> allowedByPkg,
            LinkedHashMap<Integer, Entry> bySession) {
        Matcher m = AUDIO_SERVICE_PLAYER.matcher(dump);
        while (m.find()) {
            Integer uid = parseInt(m.group(1));
            Integer sid = parseInt(m.group(5));
            if (uid == null || sid == null || sid <= 0) continue;
            if (isExcludedUid(uid, selfUid)) continue;
            String usage = m.group(3);
            String contentType = m.group(4);
            String pkg = pkgOfUid.get(uid);
            if (pkg == null) pkg = String.valueOf(uid);
            Boolean allowed = allowedByPkg.get(pkg);
            if (!bySession.containsKey(sid)) {
                bySession.put(sid, new Entry(
                    sid, uid, pkg, usage, contentType,
                    allowed == null ? true : allowed));
            }
        }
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
