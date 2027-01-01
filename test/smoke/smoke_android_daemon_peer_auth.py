# -*- coding: utf-8 -*-
"""smoke_android_daemon_peer_auth.py — AND-01：Root 守望守护进程的对端鉴权。

缺陷（审查登记 2026-12-12 AND-01）：守护进程以 root app_process 常驻，
`LocalServerSocket("auradsp-watch")` accept 即 serve，dispatch 不查对端。
抽象命名空间没有文件权限这道门，任何本地进程都能下发 start/uids/param/
stop——等于把「给哪些应用挂音效、挂什么参数」交给了任意应用。

修法：启动参数带所有者 uid（App 拉起时传 Process.myUid()），serve() 入口
取内核对端凭据比对，不符即关闭；判定逻辑在 PeerAuth（不依赖 Android API）。

本门禁三层：
  [A] 源码接线（任意平台，零工具链）
      A1 守护进程读对端凭据并交给 PeerAuth 判定；鉴权先于读命令行
      A2 缺所有者参数直接退出（失败关闭，不占 socket 名）
      A3 PROTO_VERSION 与 DAEMON_PROTO 同为 2 且相等
      A4 客户端拉起脚本在类名之后带上本进程 uid
      A5 finding-20：包巡检比较完整 UID，包消失/UID 变化退出，瞬时失败不误杀
  [B] 行为夹具（需 javac/java）：把**真实 PeerAuth.java / PackageWatch.java**
      接上驱动，在主机 JVM 上跑鉴权与包身份判定；带三组反向对照（改成恒放行 /
      去掉无主拒绝 / 忽略 UID 变化，夹具必须在判别断言上变红——证明信号是活的）
  [C] 入库 dex 新鲜度代理（零工具链）：守护进程源码里的日志字面量必须
      都能在 assets/watch_daemon.dex 里找到。背景：e3a9293e（2026-12-11，
      AND-21/22）只改了 Java 源、没有重建 dex，入库资产停在 12-07 版——
      AND-21 的有界客户端与 AND-22 的 proto 握手从未进入发布的资产，
      而产物新鲜度门 build_watch_dex.py --check 需要整个 Android SDK，
      没有接进任何冒烟或 CI 步骤。

用法：python test/smoke/smoke_android_daemon_peer_auth.py
      （退出码 0 = 全绿；缺 javac/java 时 [B] SKIP，[A][C] 照跑）
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = os.path.join(ROOT, "app", "auradsp_app")
DAEMON_DIR = os.path.join(APP, "android", "daemon", "src", "com", "auradsp", "watch")
DAEMON_MAIN = os.path.join(DAEMON_DIR, "WatchDaemon.java")
PEER_AUTH = os.path.join(DAEMON_DIR, "PeerAuth.java")
PACKAGE_WATCH = os.path.join(DAEMON_DIR, "PackageWatch.java")
SESSION_PARSER = os.path.join(DAEMON_DIR, "SessionParser.java")
DAEMON_CLIENT = os.path.join(APP, "android", "app", "src", "main", "kotlin",
                             "com", "auradsp", "app", "WatchDaemonClient.kt")
DAEMON_DEX = os.path.join(APP, "android", "app", "src", "main", "assets",
                          "watch_daemon.dex")

COMPILE_SECONDS = 120
RUN_SECONDS = 60

fails = []
passes = 0


def check(name, ok, note=""):
    global passes
    if ok:
        passes += 1
        print("PASS  " + name + (("  (%s)" % note) if note else ""))
    else:
        fails.append(name)
        print("FAIL  " + name + (("  (%s)" % note) if note else ""))


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as handle:
        return handle.read()


def method_body(source, signature):
    start = source.find(signature)
    if start < 0:
        return ""
    end = source.find("\n    }", start)
    return source[start:end if end >= 0 else len(source)]


def proto_value(source, name):
    match = re.search(r"%s\s*=\s*(\d+)\b" % re.escape(name), source)
    return int(match.group(1)) if match else None


# ------------------------------------------------------------ [A] 源码接线
print("== [A] 源码接线 ==")

daemon = read(DAEMON_MAIN)
peer_auth = read(PEER_AUTH)
package_watch = read(PACKAGE_WATCH)
session_parser = read(SESSION_PARSER)
client = read(DAEMON_CLIENT)
serve = method_body(daemon, "private void serve(LocalSocket client) {")
main_body = method_body(daemon, "public static void main(String[] args) {")
watchdog = method_body(daemon, "private void packageWatchdog() {")

check("守护进程读内核对端凭据", "client.getPeerCredentials().getUid()" in serve)
check("判定交给 PeerAuth（不手写比较）",
      "PeerAuth.isAllowed(peerUid, ownerUid)" in serve
      and "private final int ownerUid" in daemon)
check("鉴权先于读命令行与回包",
      serve.find("getPeerCredentials") >= 0
      and serve.find("getPeerCredentials") < serve.find("getInputStream")
      and serve.find("getPeerCredentials") < serve.find("out.write(")
      and serve.find("getPeerCredentials") < serve.find("dispatch("))
check("被拒连接不回包：留痕后直接 return（finally 关闭）",
      0 <= serve.find("rejected peer uid=") < serve.find("return;")
      and serve.find("return;") < serve.find("getInputStream"))
check("缺所有者参数直接退出，失败关闭",
      "PeerAuth.parseOwnerUid(args)" in main_body
      and "PeerAuth.ownerUidValid(ownerUid)" in main_body
      and "System.exit(2)" in main_body
      and main_body.find("System.exit(2)") < main_body.find("new WatchDaemon(ownerUid).run()"))

daemon_proto = proto_value(daemon, "PROTO_VERSION")
client_proto = proto_value(client, "DAEMON_PROTO")
check("PROTO_VERSION 与 DAEMON_PROTO 同为 4（含会话段头兼容）",
      daemon_proto == 4 and client_proto == 4,
      "daemon=%s client=%s" % (daemon_proto, client_proto))
check("客户端拉起脚本在类名后带本进程 uid",
      re.search(r"append\(DAEMON_CLASS\)\s*\.append\(\" \"\)\.append\("
                r"android\.os\.Process\.myUid\(\)\)", client) is not None)

# 纯判定类不得依赖 Android API（否则主机夹具编译不出来）。
check("PeerAuth 不依赖 Android API", "import android" not in peer_auth)
check("PackageWatch 不依赖 Android API", "import android" not in package_watch)
check("SessionParser 不依赖 Android API", "import android" not in session_parser)

# AND-20：守护进程排除 App 自身（ownerUid）与 audioserver（1047），
# 不再用守护进程自己的 root uid 0 作排除。
check("SessionParser 定义 AID_AUDIOSERVER=1047 并统一排除",
      "AID_AUDIOSERVER = 1047" in session_parser
      and "isExcludedUid(uid, selfUid)" in session_parser
      and "uid == selfUid || uid == AID_AUDIOSERVER" in session_parser)
effect_core = read(os.path.join(DAEMON_DIR, "EffectCore.java"))
check("EffectCore.sessionList 接收 selfUid 并合并 audio dump 交给 SessionParser",
      "public List<SessionParser.Entry> sessionList(int selfUid)" in effect_core
      and "SessionParser.parseMerged(policy, audio, selfUid, pkgMap)" in effect_core
      and "/system/bin/dumpsys audio" in effect_core
      and "SessionParser.hasAudioServiceSection(audio)" in effect_core)
check("WatchDaemon 用 ownerUid 调 sessionList",
      "core.sessionList(ownerUid)" in daemon)
session_dump = read(os.path.join(
    APP, "android", "app", "src", "main", "kotlin", "com", "auradsp", "app",
    "SessionDump.kt"))
check("App 侧 SessionDump 同步排除 audioserver",
      "AID_AUDIOSERVER = 1047" in session_dump
      and "uid == selfUid || uid == AID_AUDIOSERVER" in session_dump)
check("A-05：会话段头兼容 Players 与 AudioTrack clients",
      "hasPlayerSection" in session_dump
      and "AudioTrack" in session_dump
      and "clients?" in session_dump
      and "hasPlayerSection" in session_parser
      and "AudioTrack" in session_parser
      and "clients?" in session_parser
      and "SessionDump.hasPlayerSection(policy)" in read(os.path.join(
          APP, "android", "app", "src", "main", "kotlin", "com", "auradsp",
          "app", "RootEffectBridge.kt"))
      and "SessionParser.hasPlayerSection(policy)" in effect_core)
check("A-02 第 9 轮：SessionDump/SessionParser 支持 dumpsys audio 播放活动段并合并",
      "hasAudioServiceSection" in session_dump
      and "parseMerged" in session_dump
      and "dumpAudioDirect" in session_dump
      and "AudioPlaybackConfiguration" in session_dump
      and "hasAudioServiceSection" in session_parser
      and "parseMerged" in session_parser
      and "AudioPlaybackConfiguration" in session_parser)
check("A-02 第 9 轮：App 会话入口均接 audio dump 兜底",
      "parseMerged" in read(os.path.join(
          APP, "android", "app", "src", "main", "kotlin", "com", "auradsp",
          "app", "SessionMuteManager.kt"))
      and "dumpAudioService" in read(os.path.join(
          APP, "android", "app", "src", "main", "kotlin", "com", "auradsp",
          "app", "ShizukuBridge.kt"))
      and "SessionDump.parseMerged(policy, audio, selfUid)" in read(os.path.join(
          APP, "android", "app", "src", "main", "kotlin", "com", "auradsp",
          "app", "MainActivity.kt")))

check("finding-20 巡检查询包 UID 并限定 owner 用户",
      "pm list packages --user " in watchdog
      and '" -U " + PackageWatch.PKG' in watchdog
      and "PackageWatch.userIdForUid(ownerUid)" in watchdog)
check("finding-20 包消失与 UID 变化都退出",
      "PackageWatch.PACKAGE_GONE" in watchdog
      and "PackageWatch.OWNER_UID_CHANGED" in watchdog
      and watchdog.count("stopAllAndExit(200)") >= 3)
check("finding-20 pm 超时/异常不第一次就退出",
      "waitFor(15, TimeUnit.SECONDS)" in watchdog
      and "watch.noteFailure()" in watchdog
      and "PackageWatch.UNAVAILABLE" in watchdog)
check("finding-20 判定使用启动 ownerUid，而非仅 pm path",
      "watch.observe(p.exitValue(), output.toString(), ownerUid)" in watchdog
      and "pm path" not in watchdog)

# ------------------------------------------------------------ [C] dex 新鲜度
print("\n== [C] 入库 dex 新鲜度代理 ==")

check("入库 dex 在位且魔数正确",
      os.path.isfile(DAEMON_DEX) and open(DAEMON_DEX, "rb").read(4) == b"dex\n")
if not fails:
    dex = open(DAEMON_DEX, "rb").read()

    def _unescape(literal):
        return (literal.replace('\\"', '"').replace("\\\\", "\\")
                .replace("\\n", "\n").replace("\\t", "\t"))

    literals = []
    for name in sorted(os.listdir(DAEMON_DIR)):
        if not name.endswith(".java"):
            continue
        source = read(os.path.join(DAEMON_DIR, name))
        for match in re.finditer(
                r"Log\.[a-z]\(\s*(?:TAG|\"AuraDSP\")\s*,\s*\"((?:[^\"\\]|\\.)*)\"",
                source):
            text = _unescape(match.group(1))
            # 只取纯 ASCII 且足够长（短串碰巧在别处出现的概率高）的日志字面量。
            if len(text) >= 12 and all(ord(ch) < 128 for ch in text):
                literals.append((name, text))
    stale = [(name, text) for name, text in literals
             if text.encode("ascii") not in dex]
    check("守护进程源码的日志字面量全部在入库 dex 里（改了 Java 忘重建在此判红）",
          bool(literals) and not stale,
          "字面量 %d 条，缺失 %d 条" % (len(literals), len(stale)))
    for name, text in stale[:6]:
        print("       缺失 %s: %r" % (name, text))

# ------------------------------------------------------------ [B] 行为夹具
print("\n== [B] PeerAuth + PackageWatch 行为夹具（主机 JVM） ==")

DRIVER = r'''
import com.auradsp.watch.PeerAuth;
import com.auradsp.watch.PackageWatch;
import com.auradsp.watch.SessionParser;

public final class PeerAuthDriver {
    private static int fails = 0;

    private static void check(String label, boolean ok) {
        if (ok) {
            System.out.println("PASS  " + label);
        } else {
            fails += 1;
            System.out.println("FAIL  " + label);
        }
    }

    public static void main(String[] args) {
        final int owner = 10234;

        check("launch arg 10234 parses to 10234", PeerAuth.parseOwnerUid(new String[]{"10234"}) == 10234);
        check("launch arg with spaces parses", PeerAuth.parseOwnerUid(new String[]{" 10234 "}) == 10234);
        check("missing launch arg is an invalid owner", PeerAuth.parseOwnerUid(new String[0]) == -1);
        check("null launch args is an invalid owner", PeerAuth.parseOwnerUid(null) == -1);
        check("non-numeric launch arg is an invalid owner", PeerAuth.parseOwnerUid(new String[]{"com.auradsp.app"}) == -1);
        check("overflowing launch arg is an invalid owner", PeerAuth.parseOwnerUid(new String[]{"99999999999"}) == -1);
        check("owner uid 0 is not a valid owner", !PeerAuth.ownerUidValid(0));
        check("negative owner uid is not a valid owner", !PeerAuth.ownerUidValid(-1));
        check("a real app uid is a valid owner", PeerAuth.ownerUidValid(owner));
        check("the owner itself is allowed", PeerAuth.isAllowed(owner, owner));
        check("another app uid is rejected", !PeerAuth.isAllowed(owner + 1, owner));
        check("root uid 0 is rejected", !PeerAuth.isAllowed(0, owner));
        check("system uid 1000 is rejected", !PeerAuth.isAllowed(1000, owner));
        check("shell uid 2000 is rejected", !PeerAuth.isAllowed(2000, owner));
        check("ownerless daemon rejects everyone (fail closed)",
              !PeerAuth.isAllowed(0, -1) && !PeerAuth.isAllowed(10234, -1) && !PeerAuth.isAllowed(-1, -1));

        final String pkg = PackageWatch.PKG;
        final String sameUser = "package:" + pkg + " uid:" + owner;
        final String otherUser = "package:" + pkg + " uid:1010234";
        check("pm -U output parses owner uid",
              PackageWatch.parsePackageUid(sameUser, pkg) == owner);
        check("pm -U output parses multi-user uid",
              PackageWatch.parsePackageUid(otherUser, pkg) == 1010234);
        check("missing package row is PACKAGE_NOT_FOUND",
              PackageWatch.parsePackageUid("", pkg) == PackageWatch.PACKAGE_NOT_FOUND);
        check("other package rows do not satisfy target",
              PackageWatch.parsePackageUid("package:com.other.app uid:10234", pkg)
                  == PackageWatch.PACKAGE_NOT_FOUND);
        check("target row without uid is invalid, not uninstall",
              PackageWatch.parsePackageUid("package:" + pkg, pkg)
                  == PackageWatch.INVALID_UID);
        check("malformed uid is invalid, not uninstall",
              PackageWatch.parsePackageUid("package:" + pkg + " uid:not-a-number", pkg)
                  == PackageWatch.INVALID_UID);
        check("owner userId derived from full uid",
              PackageWatch.userIdForUid(1010234) == 10 && PackageWatch.userIdForUid(owner) == 0);

        PackageWatch present = new PackageWatch();
        check("same uid stays OK",
              present.observe(0, sameUser, owner) == PackageWatch.OK
                  && present.failureCount() == 0);
        check("changed uid exits immediately",
              present.observe(0, "package:" + pkg + " uid:" + (owner + 1), owner)
                  == PackageWatch.OWNER_UID_CHANGED);
        check("package gone with rc=0 empty output exits immediately",
              new PackageWatch().observe(0, "", owner) == PackageWatch.PACKAGE_GONE);
        check("nonzero pm exit is retry, not package-gone",
              new PackageWatch().observe(1, "", owner) == PackageWatch.RETRY);
        check("warning text without package row is retry",
              new PackageWatch().observe(0, "cmd: failure somewhere", owner)
                  == PackageWatch.RETRY);
        PackageWatch flaky = new PackageWatch();
        check("first two transient failures only retry",
              flaky.observe(1, "", owner) == PackageWatch.RETRY
                  && flaky.observe(0, "warning", owner) == PackageWatch.RETRY
                  && flaky.failureCount() == 2);
        check("third consecutive transient failure becomes unavailable",
              flaky.noteFailure() == PackageWatch.UNAVAILABLE
                  && flaky.failureCount() == 3);
        check("successful same-uid observation resets failure streak",
              flaky.observe(0, sameUser, owner) == PackageWatch.OK
                  && flaky.failureCount() == 0
                  && flaky.observe(1, "", owner) == PackageWatch.RETRY);

        final String dump =
            "Players:\n"
            + "  Player 0:\n"
            + "    Session Id: 11 UID: 10234 Attributes: a Content type: MUSIC Usage: MEDIA\n"
            + "    Session Id: 12 UID: 1047 Attributes: a Content type: MUSIC Usage: MEDIA\n"
            + "    Session Id: 13 UID: 1000 Attributes: a Content type: MUSIC Usage: MEDIA\n"
            + "    Session Id: 14 UID: 10345 Attributes: a Content type: MUSIC Usage: MEDIA\n"
            + "    Session Id: 15 UID: 0 Attributes: a Content type: MUSIC Usage: MEDIA\n";
        java.util.HashMap<Integer, String> pkgOfUid = new java.util.HashMap<>();
        pkgOfUid.put(10234, "com.auradsp.app");
        pkgOfUid.put(1047, "audioserver");
        pkgOfUid.put(1000, "android");
        pkgOfUid.put(10345, "com.example.player");
        pkgOfUid.put(0, "root");
        java.util.List<SessionParser.Entry> parsed = SessionParser.parse(dump, owner, pkgOfUid);
        java.util.Set<Integer> uids = new java.util.HashSet<>();
        for (SessionParser.Entry e : parsed) uids.add(e.uid);
        check("SessionParser excludes owner uid", !uids.contains(owner));
        check("SessionParser excludes audioserver 1047", !uids.contains(1047));
        check("SessionParser keeps other app uid", uids.contains(10345));
        check("SessionParser keeps system uid 1000", uids.contains(1000));
        check("SessionParser keeps root uid 0 when selfUid is app", uids.contains(0));
        check("SessionParser.isExcludedUid matches owner and audioserver",
              SessionParser.isExcludedUid(owner, owner)
              && SessionParser.isExcludedUid(1047, owner)
              && !SessionParser.isExcludedUid(1000, owner));
        check("SessionParser.hasPlayerSection accepts legacy Players",
              SessionParser.hasPlayerSection(dump));
        final String modernDump =
            "AudioTrack clients (1):\n"
            + "1. Port ID: 176; Session ID: 113; uid 10345; State: Inactive\n"
            + "AUDIO_FORMAT_PCM_16_BIT; 48000; Channel mask: 0x3\n"
            + "Attributes: { Content type: AUDIO_CONTENT_TYPE_MUSIC Usage: AUDIO_USAGE_MEDIA Source: AUDIO_SOURCE_DEFAULT Flags: 0x900 Tags: }\n";
        check("SessionParser.hasPlayerSection accepts AudioTrack clients",
              SessionParser.hasPlayerSection(modernDump));
        check("SessionParser.hasPlayerSection rejects unrelated output",
              !SessionParser.hasPlayerSection("Error: permission denied"));
        java.util.List<SessionParser.Entry> modernParsed =
            SessionParser.parse(modernDump, owner, pkgOfUid);
        check("SessionParser parses modern AudioTrack clients layout",
              modernParsed.size() == 1
              && modernParsed.get(0).sessionId == 113
              && modernParsed.get(0).uid == 10345
              && modernParsed.get(0).packageName.equals("com.example.player"));
        final String legacyClientsDump =
            "AudioTrack Clients:\n"
            + " Client 1:\n"
            + " - Port Id: 18 Session Id: 129 UID: 10345\n"
            + " - Format: 00000001 Sampling rate: 44100 Channels: 00000003\n"
            + " - Attributes: { Content type: AUDIO_CONTENT_TYPE_MUSIC Usage: AUDIO_USAGE_MEDIA Source: AUDIO_SOURCE_DEFAULT Flags: 0xc00 Tags: }\n";
        java.util.List<SessionParser.Entry> legacyClientsParsed =
            SessionParser.parse(legacyClientsDump, owner, pkgOfUid);
        check("SessionParser parses AudioTrack Clients legacy layout",
              legacyClientsParsed.size() == 1
              && legacyClientsParsed.get(0).sessionId == 129
              && legacyClientsParsed.get(0).uid == 10345);
        final String audioDump =
            "PlaybackActivityMonitor dump time: 22:52:28\n"
            + "  players:\n"
            + "  AudioPlaybackConfiguration piid:1343 deviceId:0 type:android.media.AudioTrack u/pid:10345/32598 state:started attr:AudioAttributes: usage=USAGE_MEDIA content=CONTENT_TYPE_MUSIC flags=0xA00 tags= bundle=null sessionId:1249\n"
            + "  AudioPlaybackConfiguration piid:1344 deviceId:0 type:android.media.AudioTrack u/pid:10234/1234 state:started attr:AudioAttributes: usage=USAGE_MEDIA content=CONTENT_TYPE_MUSIC flags=0x800 tags= bundle=null sessionId:1250\n"
            + "  AudioPlaybackConfiguration piid:1345 deviceId:0 type:android.media.AudioTrack u/pid:1047/1 state:started attr:AudioAttributes: usage=USAGE_MEDIA content=CONTENT_TYPE_MUSIC flags=0x800 tags= bundle=null sessionId:1251\n"
            + "  AudioPlaybackConfiguration piid:79 deviceId:0 type:android.media.SoundPool u/pid:1000/2115 state:idle attr:AudioAttributes: usage=USAGE_ASSISTANCE_SONIFICATION content=CONTENT_TYPE_SONIFICATION flags=0x800 tags= bundle=null sessionId:0\n";
        check("SessionParser.hasAudioServiceSection accepts dumpsys audio",
              SessionParser.hasAudioServiceSection(audioDump));
        check("SessionParser.hasAudioServiceSection rejects unrelated output",
              !SessionParser.hasAudioServiceSection("Error: permission denied"));
        java.util.List<SessionParser.Entry> merged = SessionParser.parseMerged(
            "  - uid=10345, allowPlaybackCapture=false , packageName=com.example.player\n",
            audioDump, owner, pkgOfUid);
        check("SessionParser.parseMerged parses dumpsys audio active player",
              merged.size() == 1
              && merged.get(0).sessionId == 1249
              && merged.get(0).uid == 10345
              && merged.get(0).usage.equals("USAGE_MEDIA")
              && merged.get(0).contentType.equals("CONTENT_TYPE_MUSIC"));
        check("SessionParser.parseMerged keeps policy capture allowlist",
              merged.size() == 1 && !merged.get(0).captureAllowed);

        if (fails == 0) {
            System.out.println("==== ALL PASS (fail=0)");
        } else {
            System.out.println("==== FAILURES (fail=" + fails + ")");
        }
        System.exit(fails == 0 ? 0 : 1);
    }
}
'''

EXPECTED_PASS = (
    "launch arg 10234 parses to 10234",
    "launch arg with spaces parses",
    "missing launch arg is an invalid owner",
    "null launch args is an invalid owner",
    "non-numeric launch arg is an invalid owner",
    "overflowing launch arg is an invalid owner",
    "owner uid 0 is not a valid owner",
    "negative owner uid is not a valid owner",
    "a real app uid is a valid owner",
    "the owner itself is allowed",
    "another app uid is rejected",
    "root uid 0 is rejected",
    "system uid 1000 is rejected",
    "shell uid 2000 is rejected",
    "ownerless daemon rejects everyone (fail closed)",
    "pm -U output parses owner uid",
    "pm -U output parses multi-user uid",
    "missing package row is PACKAGE_NOT_FOUND",
    "other package rows do not satisfy target",
    "target row without uid is invalid, not uninstall",
    "malformed uid is invalid, not uninstall",
    "owner userId derived from full uid",
    "same uid stays OK",
    "changed uid exits immediately",
    "package gone with rc=0 empty output exits immediately",
    "nonzero pm exit is retry, not package-gone",
    "warning text without package row is retry",
    "first two transient failures only retry",
    "third consecutive transient failure becomes unavailable",
    "successful same-uid observation resets failure streak",
    "SessionParser excludes owner uid",
    "SessionParser excludes audioserver 1047",
    "SessionParser keeps other app uid",
    "SessionParser keeps system uid 1000",
    "SessionParser keeps root uid 0 when selfUid is app",
    "SessionParser.isExcludedUid matches owner and audioserver",
    "SessionParser.hasPlayerSection accepts legacy Players",
    "SessionParser.hasPlayerSection accepts AudioTrack clients",
    "SessionParser.hasPlayerSection rejects unrelated output",
    "SessionParser parses modern AudioTrack clients layout",
    "SessionParser parses AudioTrack Clients legacy layout",
    "SessionParser.hasAudioServiceSection accepts dumpsys audio",
    "SessionParser.hasAudioServiceSection rejects unrelated output",
    "SessionParser.parseMerged parses dumpsys audio active player",
    "SessionParser.parseMerged keeps policy capture allowlist",
)
# 反向对照必须红在这些判别断言上（编译失败、驱动没跑起来不算信号活）。
DISCRIMINATING_ALWAYS_ALLOW = (
    "another app uid is rejected",
    "root uid 0 is rejected",
    "system uid 1000 is rejected",
    "shell uid 2000 is rejected",
    "ownerless daemon rejects everyone (fail closed)",
)
DISCRIMINATING_NO_OWNER_GUARD = (
    "ownerless daemon rejects everyone (fail closed)",
)
DISCRIMINATING_IGNORE_UID_CHANGE = (
    "changed uid exits immediately",
)

REAL_DECISION = "return ownerUidValid(ownerUid) && peerUid == ownerUid;"
UID_DECISION = "if (currentUid != ownerUid) {"


def find_jdk():
    javac = shutil.which("javac")
    java = shutil.which("java")
    if not javac or not java:
        return None
    return javac, java


def compile_and_run(javac, java, peer_auth_source, package_watch_source,
                    session_parser_source, workdir):
    with open(os.path.join(workdir, "PeerAuth.java"), "w", encoding="utf-8",
              newline="\n") as handle:
        handle.write(peer_auth_source)
    with open(os.path.join(workdir, "PackageWatch.java"), "w", encoding="utf-8",
              newline="\n") as handle:
        handle.write(package_watch_source)
    with open(os.path.join(workdir, "SessionParser.java"), "w",
              encoding="utf-8", newline="\n") as handle:
        handle.write(session_parser_source)
    with open(os.path.join(workdir, "PeerAuthDriver.java"), "w",
              encoding="utf-8", newline="\n") as handle:
        handle.write(DRIVER)
    out_dir = os.path.join(workdir, "classes")
    os.makedirs(out_dir, exist_ok=True)
    build = subprocess.run(
        [javac, "-encoding", "UTF-8", "-d", out_dir,
         os.path.join(workdir, "PeerAuth.java"),
         os.path.join(workdir, "PackageWatch.java"),
         os.path.join(workdir, "SessionParser.java"),
         os.path.join(workdir, "PeerAuthDriver.java")],
        capture_output=True, timeout=COMPILE_SECONDS)
    if build.returncode != 0:
        return None, (build.stdout or b"").decode("utf-8", "replace") + \
            (build.stderr or b"").decode("utf-8", "replace")
    run = subprocess.run([java, "-cp", out_dir, "PeerAuthDriver"],
                         capture_output=True, timeout=RUN_SECONDS)
    return run.returncode, (run.stdout or b"").decode("utf-8", "replace") + \
        (run.stderr or b"").decode("utf-8", "replace")


def fixture_failing_labels(output):
    return [label for label in EXPECTED_PASS if ("FAIL  " + label) in output.splitlines()]


def run_behavior_fixture(peer_auth_source, package_watch_source,
                         session_parser_source, tag):
    """返回 (rc, 输出)；编译失败或驱动没跑起来时 rc=None。"""
    javac, java = find_jdk()
    workdir = tempfile.mkdtemp(prefix="auradsp_peer_auth_%s_" % tag)
    try:
        rc, output = compile_and_run(javac, java, peer_auth_source,
                                     package_watch_source,
                                     session_parser_source, workdir)
    except subprocess.TimeoutExpired:
        return None, "timeout"
    finally:
        shutil.rmtree(workdir, ignore_errors=True)
    return rc, output


jdk = find_jdk()
if not jdk:
    print("SKIP  找不到 javac/java：PeerAuth 行为夹具未跑（源码接线与 dex 新鲜度已跑）")
elif fails:
    print("SKIP  [A]/[C] 已判红，行为夹具不跑")
else:
    anchors_ok = True
    if REAL_DECISION not in peer_auth:
        check("反向对照锚点存在（PeerAuth 的判定语句）", False,
              "PeerAuth.java 里找不到判定语句，反向对照需同步更新")
        anchors_ok = False
    if UID_DECISION not in package_watch:
        check("反向对照锚点存在（UID 变化判定）", False,
              "PackageWatch.java 里找不到 UID 比较，反向对照需同步更新")
        anchors_ok = False
    if anchors_ok:
        rc, output = run_behavior_fixture(peer_auth, package_watch,
                                          session_parser, "current")
        for line in output.splitlines():
            if line.startswith(("PASS", "FAIL", "====")):
                print("  " + line)
        check("真实 PeerAuth/PackageWatch：夹具跑完且全绿",
              rc == 0 and "FAIL  " not in output, "rc=%s" % rc)
        if rc is None:
            print(output[:2000])
        missing = [label for label in EXPECTED_PASS
                   if ("PASS  " + label) not in output.splitlines()]
        check("夹具断言名全集齐、ALL PASS 汇总在",
              not missing and "==== ALL PASS (fail=0)" in output.splitlines()
              and output.count("PASS  ") == len(EXPECTED_PASS),
              "缺 %s；PASS 数 %d/%d" % (missing, output.count("PASS  "), len(EXPECTED_PASS)))

        # 反向对照 1：判定改成恒放行（= 修前无鉴权的等价物）。
        rc, output = run_behavior_fixture(
            peer_auth.replace(REAL_DECISION, "return true;"),
            package_watch, session_parser, "always_allow")
        red = fixture_failing_labels(output)
        check("反向对照：恒放行必须在判别断言上变红",
              rc == 1 and all(label in red for label in DISCRIMINATING_ALWAYS_ALLOW),
              "rc=%s 红在 %d 条" % (rc, len(red)))

        # 反向对照 2：去掉无主拒绝（没有所有者时 peerUid == ownerUid 仍可能成立）。
        rc, output = run_behavior_fixture(
            peer_auth.replace(REAL_DECISION, "return peerUid == ownerUid;"),
            package_watch, session_parser, "no_owner_guard")
        red = fixture_failing_labels(output)
        check("反向对照：去掉无主拒绝必须判红",
              rc == 1 and all(label in red for label in DISCRIMINATING_NO_OWNER_GUARD),
              "rc=%s 红在 %d 条" % (rc, len(red)))

        # 反向对照 3：忽略 UID 变化（等价于旧的只看包名/包是否存在）。
        rc, output = run_behavior_fixture(
            peer_auth,
            package_watch.replace(UID_DECISION, "if (false) {"),
            session_parser, "ignore_uid_change")
        red = fixture_failing_labels(output)
        check("反向对照：忽略 UID 变化必须判红",
              rc == 1 and all(label in red
                              for label in DISCRIMINATING_IGNORE_UID_CHANGE),
              "rc=%s 红在 %d 条" % (rc, len(red)))

print()
if fails:
    print("AND-01 FAILURES (%d): %s" % (len(fails), fails))
    sys.exit(1)
print("AND-01 ALL PASSED (%d checks)" % passes)
