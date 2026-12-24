#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""hardcoded_path_scan.py — 全仓禁写死工具链/仓库绝对路径门禁
（ENVCFG-1 剩余缺口 ②）

背景
----
ENVCFG-1 的原始落地要求第 4 条是「**所有消费方都从 toolchain.json 取路径**」。
主体（toolchain.json + 读取器 + 接入 34 个文件）已在 12-12 落地，但这条要求
**从未被门禁守住**：2026-12-21 实测仍在仓里发现 5~6 处写死的机器绝对路径
（作者机的 SDK 根、外部脉冲库目录、仓库绝对路径）。本门禁就是那道缺口。

规则
----
R1  代码/脚本里不得出现指向**工具链自有根**的绝对路径。
    工具链自有根 =
      (a) 配置派生：合并后 toolchain 配置里登记的 sdk_dir / sdk.* /
          android.* / tools.* 所在目录 / vars.*（**前缀匹配**）——
          这条随设备变化，本机配了才认；
      (b) 静态标记表（CI 无本机配置时仍生效，**子串匹配**）：
          FreeRulesPrograms / BasicToolkits / Android-SDK / AndroidDevelop /
          myPrograms / SteinbergDev / Windows Kits。
    判定：绝对路径起点（Windows 盘符 / POSIX 机器根）之后出现标记即违规。
R2  代码/脚本里不得出现指向**本仓目录**的绝对路径。
    R2a 以仓库根绝对路径开头（作者机 checkout 路径写死）；
    R2b 路径后缀落在已入库目录树上（≥2 级，如 …/core/desktop/…）。

不在本门禁范围（有意为之）
--------------------------
  · 机器**平台约定**路径（C:\Program Files\… 下的插件扫描目录、
    Voicemeeter 默认安装位、Edge 路径等）：不是「工具链自有根」，也不是
    作者机路径，属产品行为常量，不在 R1 判定内。
  · POSIX 绝对路径里以仓内顶级目录名开头的写法（/core/…、/tools/…）：
    那是仓内相对路径的斜杠写法，不是机器路径。
  · dated 记录（docs/20-执行、30-审查、40-回顾）、source/（第三方快照）、
    vendor/ 与 engine/legacy/（只读参考核）、tools/archive/、
    core/android/_archive/、test/date/、assets/（生成物）、
    aoci.code.txt 与 .aoci/（AOCI 机器产物，AGENT.md §3.8 不手改）。
  · toolchain.json 本身（按定义它就是路径登记处）。

退出码：0 = 通过；1 = 有违规；2 = 扫描范围不可用（未验证，不得冒充通过）。

用法
----
    python tools/gates/hardcoded_path_scan.py          # 检查
    python tools/gates/hardcoded_path_scan.py -v       # 逐条列出
    python tools/gates/hardcoded_path_scan.py --json   # 机器可读
    python tools/gates/hardcoded_path_scan.py --self-check  # 规则自检
"""
from __future__ import annotations

import argparse
import io
import json
import os
import re
import subprocess
import sys

for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        _stream.reconfigure(encoding="utf-8", errors="replace")

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# ---------------------------------------------------------------- 扫描范围
CODE_EXTS = (
    ".py", ".sh", ".bash", ".ps1", ".psm1", ".bat", ".cmd",
    ".c", ".cc", ".cpp", ".h", ".hpp", ".m", ".mm",
    ".dart", ".kt", ".java", ".gradle", ".cmake", ".mk",
    ".yml", ".yaml", ".ini", ".cfg", ".toml", ".xml", ".json",
    ".kts", ".inf", ".def", ".txt", ".psd1", ".properties",
)
EXCLUDE_PREFIXES = (
    "source/",            # 第三方只读快照
    "vendor/",            # 行业接口标准只读源码
    "engine/legacy/",     # 只读参考核（视同 vendor）
    "tools/archive/",
    "core/android/_archive/",
    "test/date/",
    "assets/",
    "docs/",
    ".aoci/",
)
EXCLUDE_EXACT = {
    "aoci.code.txt", "aoci.meta.txt", "aoci.txt",
    "toolchain.json",                       # 路径登记处本身
    "tools/gates/hardcoded_path_scan.py",   # 门禁自身（含标记表）
    "tools/tests/test_path_gates.py",      # 门禁自测（含反例样本）
}

# 静态标记表：CI 无 toolchain.local.json 时仍能咬合。
# 前六项是本仓工具链的实际落位（FreeRulesPrograms 树 / Android NDK / Windows
# Kits / Steinberg SDK），后两项是 Python 工具链根的全用户装与按用户装两种
# 位置——tools.python.path 在模板里只是命令名（走 PATH），本机覆盖里才是
# 绝对路径，CI 侧只能靠静态标记兜底。
STATIC_MARKERS = (
    "FreeRulesPrograms",
    "BasicToolkits",
    "Android-SDK",
    "AndroidDevelop",
    "myPrograms",
    "SteinbergDev",
    "Windows Kits",
    r"Program Files\Python",
    r"AppData\Local\Programs\Python",
    # 通用工具链形态（RV22-TLS-03）：换机器/换 SDK 落位写死也要咬合。
    r"flutter\bin",
    "jdk-",
)
# 需带后续段才算写死落位的通用形态（裸 Android\Sdk / VS 通配搜索是
# 平台约定，不判；写死 ndk 子目录 / VS 版本号才判）。
STATIC_REGEX_MARKERS = (
    (r"android\\sdk\\(ndk|platform-tools|build-tools|cmdline-tools)",
     r"Android\Sdk\<子目录>"),
    (r"microsoft visual studio\\\d", r"Microsoft Visual Studio\<版本>"),
)

# POSIX 机器根（只有这些前缀下的绝对路径才算「机器路径」）
MACHINE_ROOTS = (
    "/home/", "/Users/", "/opt/", "/root/", "/srv/", "/mnt/",
    "/media/", "/usr/local/", "/usr/share/", "/Volumes/",
    "/data/", "/work/", "/workdir/",
    "/tmp/", "/usr/lib/", "/etc/", "/var/",
)

URL_RE = re.compile(r"(?:https?|ftp)://[^\s<>\"'`]+")  # file:// 不剥离：路径部分仍查（RV22-TLS-04）
ABS_WIN = re.compile(r"(?<![A-Za-z0-9_])[A-Za-z]:[\\/]")
ABS_UNC = re.compile(r"\\\\[A-Za-z0-9_.-]+[\\/]")
ABS_HOME = re.compile(
    r"(?<![A-Za-z0-9_])(?:~[\\/]|%[A-Za-z_][A-Za-z0-9_]*%[\\/]"
    r"|\$\{?HOME\}?[\\/])")
ABS_POSIX = re.compile(
    r"(?<![A-Za-z0-9_./])/(?:[A-Za-z0-9_.+-]+/)*[A-Za-z0-9_.+-]+")
# 路径 token 的终止符。**不含 ")"**——「Program Files (x86)」这种
# 官方目录名带括号，截断会漏判；右括号改在取完后 rstrip。
TOKEN_STOP = set("\"'" + chr(96) + ",;]<}>")


def repo_root() -> str:
    return ROOT


# ---------------------------------------------------------------- 工具链配置
def load_toolchain(root: str = ROOT):
    """读 tools/lib/toolchain.py（失败只降级，不打断门禁）。"""
    path = os.path.join(root, "tools", "lib", "toolchain.py")
    if not os.path.isfile(path):
        return None, "tools/lib/toolchain.py 不在位"
    try:
        import importlib.util
        spec = importlib.util.spec_from_file_location("aura_hc_tc", path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod, ""
    except Exception as exc:  # noqa: BLE001 —— 配置问题不得让门禁本身崩
        return None, "%s: %s" % (type(exc).__name__, exc)


def config_markers(tc) -> list[str]:
    """从（合并后的）toolchain 配置派生工具链根标记。

    tc.load() 抛错时向上抛（RV22-TLS-05）：配置损坏导致 R1 配置标记
    缺席时不得静默降级为「只查静态表还报通过」，由 scan() 计未验证。
    """
    out = []
    if tc is None:
        return out
    cfg = tc.load()
    if not isinstance(cfg, dict):
        raise ValueError("toolchain 配置不是 dict: %r" % type(cfg).__name__)

    def add(value):
        if not isinstance(value, str):
            return
        v = value.strip()
        if not v:
            return
        if not (re.match(r"^[A-Za-z]:[\\/]", v) or v.startswith("/")):
            return
        if v not in out:
            out.append(v)

    add(cfg.get("sdk_dir"))
    for value in (cfg.get("sdk") or {}).values():
        add(value)
    for value in (cfg.get("android") or {}).values():
        add(value)
    for value in (cfg.get("vars") or {}).values():
        add(value)
    for entry in (cfg.get("tools") or {}).values():
        raw = entry.get("path") if isinstance(entry, dict) else entry
        if isinstance(raw, str) and raw.strip():
            parent = os.path.dirname(raw.strip().rstrip("\\/"))
            add(parent or raw.strip())
    return out


# ---------------------------------------------------------------- 路径识别
def _norm_win(path: str) -> str:
    """归一路径用于比较：斜杠统一、连续反斜杠折叠、大小写归一。

    折叠连续反斜杠是必需的：源码里非 raw 字符串写成 "C:\\Program Files\\…"
    时**文本上是两个反斜杠**，不折叠就与标记 "Program Files\\Python" 对不上，
    写死路径会从门禁缝里溜过去。
    """
    s = path.replace("/", "\\").lower().rstrip("\\")
    while "\\\\" in s:
        s = s.replace("\\\\", "\\")
    return s


def strip_urls(line: str) -> str:
    return URL_RE.sub(" ", line)


def _token_from(text: str, start: int) -> str:
    """从绝对路径起点取到该路径 token（允许路径内含空格，止于引号等）。"""
    i = start
    n = len(text)
    while i < n and text[i] not in TOKEN_STOP:
        i += 1
    return text[start:i].strip().rstrip("\\/").rstrip(")").strip()


def abs_spans(line: str) -> list[tuple[str, int, str]]:
    """行内的机器绝对路径：(kind, 起点, 路径 token)。

    kind = "win"（盘符）/ "posix"（POSIX 机器根）。
    """
    out = []
    for m in ABS_WIN.finditer(line):
        tok = _token_from(line, m.start())
        if tok:
            out.append(("win", m.start(), tok))
    for m in ABS_UNC.finditer(line):
        tok = _token_from(line, m.start())
        if tok:
            out.append(("win", m.start(), tok))
    for m in ABS_HOME.finditer(line):
        tok = _token_from(line, m.start())
        if tok:
            out.append(("win", m.start(), tok))
    for m in ABS_POSIX.finditer(line):
        tok = _token_from(line, m.start())
        if tok and any(tok.startswith(r) for r in MACHINE_ROOTS):
            out.append(("posix", m.start(), tok))
    return out


def _tracked_dirs(paths: list[str]) -> set[str]:
    dirs = set()
    for p in paths:
        parts = p.split("/")
        for i in range(1, len(parts)):
            dirs.add("/".join(parts[:i]).lower())
    return dirs


class Ctx:
    """扫描上下文：已入库路径、目录集、工具链标记。"""

    def __init__(self, tracked: list[str], markers: list[str], root: str = ROOT):
        self.tracked = tracked
        self.dirs = _tracked_dirs(tracked)
        self.markers = markers
        self.root = root
        # RV22-TLS-01: 已是绝对路径（盘符或 / 开头）时原样规范化；
        # POSIX 上对 D:\some\repo 做 abspath 会拼上 cwd，R2a 永不命中。
        if re.match(r"^[A-Za-z]:[\\/]", root) or root.startswith("/"):
            self.root_norm = _norm_win(root)
        else:
            self.root_norm = _norm_win(os.path.abspath(root))
        self.repo_name = re.split(r"[\\/]", root.rstrip("\\/"))[-1].lower()
        self.top_dirs = {p.split("/")[0].lower() for p in tracked if "/" in p}
        self.tracked_lower = {p.lower() for p in tracked}

    def marker_for(self, tok: str) -> tuple[str, str]:
        """返回 (类别, 标记)；无命中返回 ("", "")。"""
        norm = _norm_win(tok)
        for mk in self.markers:
            mkn = _norm_win(mk)
            # 段边界：C:\sdk 不得命中 C:\sdkfoo（RV22-TLS-05）
            if norm == mkn or norm.startswith(mkn + "\\"):
                return ("R1-config", mk)
        for mk in STATIC_MARKERS:
            mkn = _norm_win(mk)
            i = norm.find(mkn)
            while i >= 0:
                before = norm[i - 1] if i else "\\"
                after_i = i + len(mkn)
                after = norm[after_i] if after_i < len(norm) else "\\"
                if before in "\\:" and after in "\\":
                    return ("R1-static", mk)
                i = norm.find(mkn, i + 1)
        for pat, label in STATIC_REGEX_MARKERS:
            if re.search(pat, norm):
                return ("R1-static", label)
        return ("", "")


def analyze_line(line: str, ctx: Ctx) -> list[dict]:
    """对一行做 R1/R2 判定（纯函数，可被单测直接喂行）。"""
    # 字符串拼接写死路径 "C:" + r"\Free..." 先拼回整段再判（RV22-TLS-04）
    bare = strip_urls(re.sub(r"""(["'])\s*\+\s*r?(["'])""", "", line))
    out = []
    for kind, pos, tok in abs_spans(bare):
        cat, mk = ctx.marker_for(tok)
        if cat:
            out.append({"rule": cat, "marker": mk, "path": tok[:140]})
            continue
        if _norm_win(tok).startswith(ctx.root_norm + "\\") or \
                _norm_win(tok) == ctx.root_norm:
            out.append({"rule": "R2a", "marker": "仓库根", "path": tok[:140]})
            continue
        comps = [c for c in re.split(r"[\\/]", tok) if c]
        for i in range(len(comps) - 1):
            two = (comps[i] + "/" + comps[i + 1]).lower()
            # 浅层仓内路径（RV22-TLS-03）：<repo名>/<顶层目录>/… 或
            # <顶层目录>/<已入库文件> 亦判（tools/run.py 不是目录对）。
            shallow = (comps[i].lower() == ctx.repo_name
                       and comps[i + 1].lower() in ctx.top_dirs)
            if two in ctx.dirs or two in ctx.tracked_lower or shallow:
                out.append({"rule": "R2b", "marker": two, "path": tok[:140]})
                break
    return out


def scan_file(rel: str, text: str, ctx: Ctx) -> list[dict]:
    out = []
    for lineno, line in enumerate(text.splitlines(), 1):
        for hit in analyze_line(line, ctx):
            hit["file"] = rel
            hit["line"] = lineno
            out.append(hit)
    return out


def scan(root: str = ROOT) -> tuple[list[dict], list[str], list[str]]:
    """返回 (violations, targets, unreadable)；unreadable 非空 = 未验证。

    扫描范围/配置取不到一律进 unreadable（main 转 rc=2），不得只 WARN
    后按违规数判通过（RV22-TLS-05）。"""
    try:
        r = subprocess.run(
            ["git", "-c", "core.quotepath=false", "ls-files"],
            cwd=root, capture_output=True, text=True,
            encoding="utf-8", errors="replace")
    except OSError as exc:
        print("错误: 调 git ls-files 失败（%s）——扫描范围不可用" % exc,
              file=sys.stderr)
        return [], [], ["git ls-files 调用失败: %s" % exc]
    if r.returncode != 0:
        print("错误: git ls-files 返回 %d——扫描范围不可用" % r.returncode,
              file=sys.stderr)
        return [], [], ["git ls-files rc=%d" % r.returncode]
    tracked = [ln.strip() for ln in r.stdout.splitlines() if ln.strip()]
    if not tracked:
        print("错误: 已入库路径集为空——扫描范围不可用", file=sys.stderr)
        return [], [], ["已入库路径集为空"]
    unreadable = []

    # 未入库但非忽略的新文件也要扫：否则「先写文件、后 git add」的工作流
    # 会让新文件里的写死路径逃过门禁（提交前必须过 git add 这一关）。
    try:
        r2 = subprocess.run(
            ["git", "-c", "core.quotepath=false", "ls-files",
             "--others", "--exclude-standard"],
            cwd=root, capture_output=True, text=True,
            encoding="utf-8", errors="replace")
        if r2.returncode == 0:
            tracked += [ln.strip() for ln in r2.stdout.splitlines() if ln.strip()]
        else:
            unreadable.append("git ls-files --others rc=%d" % r2.returncode)
    except OSError as exc:
        unreadable.append("git ls-files --others 调用失败: %s" % exc)

    tc, reason = load_toolchain(root)
    if tc is None:
        # toolchain.py 不在位/导入失败：R1 配置标记缺席，扫描不完整。
        # （无 toolchain.local.json 不在此列——load() 对缺省配置有默认。）
        unreadable.append("取不到 toolchain 配置: %s" % reason)
        markers = []
    else:
        try:
            markers = config_markers(tc)
        except Exception as exc:  # noqa: BLE001 —— 配置损坏计未验证
            unreadable.append("toolchain 配置加载失败: %s: %s"
                              % (type(exc).__name__, exc))
            markers = []
    ctx = Ctx(tracked, markers, root)

    targets = [p for p in tracked
               if p.lower().endswith(CODE_EXTS)
               and not p.startswith(EXCLUDE_PREFIXES)
               and p not in EXCLUDE_EXACT]
    violations = []
    for rel in targets:
        try:
            text = io.open(os.path.join(root, rel), encoding="utf-8",
                           errors="replace").read()
        except OSError as exc:
            unreadable.append("%s: %s" % (rel, exc))
            continue
        violations.extend(scan_file(rel, text, ctx))
    for u in unreadable:
        print("[hardcoded-paths] WARN 读文件失败 %s" % u, file=sys.stderr)
    return violations, targets, unreadable


def self_check() -> int:
    """合成样本自检：规则必须咬合，且不得误伤正常写法。"""
    ctx = Ctx(
        tracked=["core/desktop/windows/x.cpp", "tools/run.py",
                 "app/auradsp_app/lib/main.dart"],
        markers=[r"C:\FreeRulesPrograms\BasicToolkits",
                 r"C:\Program Files (x86)\Windows Kits\10"],
        root=r"D:\some\repo",
    )
    cases = [
        (r'gcc = r"C:\FreeRulesPrograms\BasicToolkits\msys64\bin\gcc.exe"',
         ["R1-config"]),
        (r'signtool = "C:\Program Files (x86)\Windows Kits\10\bin\x.exe"',
         ["R1-config"]),
        (r'ndk = "D:/myPrograms/AndroidDevelop/Android-SDK/ndk/30.0"',
         ["R1-static"]),
        (r'cd /d D:\some\repo\core\desktop', ["R2a"]),
        (r'lib = r"D:\other\machine\core\desktop\windows\out\a.dll"',
         ["R2b"]),
        (r'p = "../../core/desktop/windows/x.cpp"', []),
        (r'url = "https://example.com/core/desktop/x.cpp"', []),
        (r'p = r"C:\Program Files\Common Files\VST3\X.vst3"', []),
        (r'p = "/usr/include/core/foo.h"', []),
        (r'p = "C:/Program Files/Edge/msedge.exe"', []),
        (r'p = r"D:\other\repo\tools\run.py"', ["R2b"]),
        (r'p = "/home/alice/repo/tools/run.py"', ["R2b"]),
        (r'p = r"C:\Users\alice\flutter\bin\flutter.bat"', ["R1-static"]),
        (r'p = "file:///C:/FreeRulesPrograms/x.exe"', ["R1-static"]),
        (r'p = r"\\server\share\FreeRulesPrograms\x.exe"', ["R1-static"]),
        (r'p = "~/flutter/bin/flutter"', ["R1-static"]),
        (r'p = "C:" + r"\FreeRulesPrograms\x.exe"', ["R1-static"]),
        (r'p = "/home/runner/work/repo/repo/tools/run.py"', ["R2b"]),
    ]
    bad = []
    for text, expect in cases:
        got = [h["rule"] for h in analyze_line(text, ctx)]
        if got != expect:
            bad.append("期望 %s 实得 %s（%s）" % (expect, got, text))
    print("hardcoded_path_scan 自检：%d 例" % len(cases))
    for b in bad:
        print("  自检失败 %s" % b)
    if bad:
        return 1
    print("  全部符合预期")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("-v", "--verbose", action="store_true")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--self-check", action="store_true")
    args = ap.parse_args()

    if args.self_check:
        return self_check()

    root = repo_root()
    violations, targets, unreadable = scan(root)
    if unreadable:
        # 读失败 = 未验证，不得冒充通过（RV22-TLS-05）
        print("错误: %d 个文件读失败——扫描不完整，未验证" % len(unreadable),
              file=sys.stderr)
        return 2
    if not targets:
        print("错误: 扫描范围为空——未验证，不得判通过", file=sys.stderr)
        return 2

    if args.json:
        print(json.dumps({
            "files": len(targets),
            "violations": len(violations),
            "items": violations,
        }, ensure_ascii=False, indent=2))
        return 1 if violations else 0

    print("写死绝对路径门禁 —— 扫描 %d 个已入库代码文件，违规 %d 处"
          % (len(targets), len(violations)))
    if violations:
        print("\n违规 %d 处：" % len(violations))
        for v in violations:
            print("  %s:%d  [%s %s]  %s"
                  % (v["file"], v["line"], v["rule"], v["marker"], v["path"]))
        return 1
    print("\n全部通过：代码/脚本里没有写死的工具链或仓库绝对路径。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
