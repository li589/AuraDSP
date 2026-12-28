#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""doc_path_scan.py — 文档内脚本路径存在性门禁（ENVCFG-1 剩余缺口 ①）

背景
----
2026-12-12 「tools/bin/」拆为 「tools/gates|build|gen|lib」并清除兼容层时，
**只改了代码引用，文档侧引用成片失效**（AGENT.md 7 处、MEMORY.md 4 处，
含 §3.3 铁律里的命令）：照抄即「文件不存在」。check_doc_links 只查
markdown 相对链接、**查不出行内代码里的路径**，靠它防不住这类漂移。

本门禁就是那道缺口：把「文档里写的脚本路径」当成契约来查。

规则
----
R1  活文档里出现的**脚本路径 token**必须能在仓内定位。
    · 扫描范围 = 活文档白名单（见 LIVE_DOCS / LIVE_DOC_DIRS）；
      dated 记录（ADR / 20-执行 / 30-审查 / 40-回顾 / 90-归档 / 日期日记）
      **不在范围**——按 AGENT.md「dated 记录不原地改写」，门禁不得逼着
      改写历史记录。
    · token 取自行内代码、围栏代码块与正文散文——命令示例与
      「真相源：docs/xxx.md」这类散文引用都是失效重灾区。
    · 只查「脚本路径」：带脚本/源码扩展名，或位于 「tools/」 之下。
      纯目录引用（engine/、core/desktop/）是结构描述，不查存在性。
    · 定位口径 = 已入库路径集（git ls-files）：token 是某条已入库路径的
      **前缀或后缀**即算存在（仓内既有简称：test/xxx.dart ≡
      app/auradsp_app/test/xxx.dart；tools/tests/test_ ≡ 前缀）。
    · 占位符（xxx / …）、裸文件名（无目录）、机器绝对路径、pub 包名、
      行号引用（path:1375 取 path 部分）一律跳过。
R2  历史引用不算失效：EXEMPTIONS 豁免表逐条写明理由（理由本身也是
    文档漂移的登记处）。

退出码：0 = 通过；1 = 有失效路径；2 = 扫描范围不可用（未验证，不得冒充通过）。

用法
----
    python tools/gates/doc_path_scan.py            # 检查
    python tools/gates/doc_path_scan.py -v         # 逐条列出
    python tools/gates/doc_path_scan.py --json     # 机器可读
    python tools/gates/doc_path_scan.py --self-check  # 规则自检（合成样本）
"""
from __future__ import annotations

import argparse
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        _stream.reconfigure(encoding="utf-8", errors="replace")

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# ---------------------------------------------------------------- 扫描范围
# 活文档 = 会长期被读者当真相源的规范/索引/记忆层。dated 记录不在范围。
LIVE_DOCS = [
    "AGENT.md",
    "CLAUDE.md",
    "README.md",
    "docs/README.md",
    "tools/README.md",
    "engine/AGENT.md",
    "core/desktop/windows-drivers/README.md",
    ".ai/memory/MEMORY.md",
    # RV22-TLS-09: 高频引用区纳入守备
    "installer/README.md",
    "app/auradsp_app/AGENT.md",
    "app/auradsp_app/README.md",
    "test/README.md",
    "tools/remote/README.md",
    "core/android/README.md",
]
LIVE_DOC_DIRS = [
    "docs/00-总览",          # 开发规范（活规范）
    # installer/docs 多为 dated/计划文档，不整目录纳入（dated 规则）；
    # 其失效引用（tools/windows/build_windows.ps1 等）属历史记录。
]
# 明确不扫的 dated 记录（AGENT.md「dated 记录不原地改写」）：
#   docs/adr/                    决策记录（回退须新增编号，不得原地改写）
#   docs/10-架构/                dated 方案书
#   docs/20-执行/ 30-审查/ 40-回顾/   dated 报告
#   docs/90-归档/                归档区
#   .ai/memory/YYYY-MM-DD*.md    日期日记
#   test/date/                   任务归档
#   source/                      第三方只读快照


# ---------------------------------------------------------------- 规则表
SCRIPT_EXTS = (
    ".py", ".ps1", ".psm1", ".sh", ".bash", ".bat", ".cmd",
    ".dart", ".c", ".cc", ".cpp", ".h", ".hpp", ".m", ".mm",
    ".kt", ".java", ".cmake", ".gradle", ".md",
    ".yml", ".yaml", ".json", ".toml", ".kts", ".inf", ".def",
    ".arb", ".properties",
)

# 运行期产物目录（.gitignore 忽略，不入库，但文档按「产物落这里」引用是正当的）
GENERATED_DIRS = (
    "tools/logs/",       # run.py 运行日志
    "tools/data/",       # run.py 运行数据
    "tools/archive/",    # 诊断过程产物归档
)

# 历史引用豁免（前缀匹配，归一化后的 token）。每条必须写清原因。
EXEMPTIONS = {
    "tools/bin/": "2026-12-12 tools/ 重排前的旧目录；AGENT.md/README/MEMORY "
                  "以「已拆为 gates/build/gen」的历史标注保留引用",
    "tools/probe/prefix_toggle.py":
        "2026-12-09 随 c8be7a45 删除且无替代品；MEMORY.md 以历史标注保留引用",
    "tools/probe/audio_quality_eval.py":
        "2026-12-09 随 c8be7a45 删除且无替代品；README 以历史标注保留引用",
    "tools/build_windows.ps1":
        "AGENT.md §3.9 的 2026-11-25 历史事故叙述（当时路径）；"
        "现址 installer/build/windows/build_windows.ps1",
    "gates/my_gate.py":
        "tools/README.md 登记指南里的示例文件名（模板），非真实路径",
}


FENCE_RE = re.compile(r"^\s*\x60{3}")
SPAN_RE = re.compile(r"\x60([^\x60\n]+)\x60")
SPLIT_RE = re.compile(r"[\s,;()\[\]{}<>\"'\x60]+")
FULLWIDTH_SPLIT = "，。；：、（）【】「」《》"
TRAIL_STRIP = ".,;:!?、，。；："
LINE_REF_RE = re.compile(r":\d+(?:-\d+)?$")
BAD_CHARS = set('<>|*"\'$%&^!;{}()')  # =#?@ 已在预处理剥离


def repo_root() -> str:
    return ROOT


def tracked_paths(root: str = ROOT) -> list[str]:
    """已入库路径（相对仓库根，正斜杠）。git 不可用时返回空列表。"""
    try:
        r = subprocess.run(
            ["git", "-c", "core.quotepath=false", "ls-files"],
            cwd=root, capture_output=True, text=True,
            encoding="utf-8", errors="replace")
    except OSError:
        return []
    if r.returncode != 0:
        return []
    return [ln.strip() for ln in r.stdout.splitlines() if ln.strip()]


def live_doc_files(root: str = ROOT) -> list[str]:
    """活文档清单（相对仓库根，正斜杠）。"""
    out = []
    for rel in LIVE_DOCS:
        if os.path.isfile(os.path.join(root, rel)):
            out.append(rel)
    for d in LIVE_DOC_DIRS:
        base = os.path.join(root, d)
        if not os.path.isdir(base):
            continue
        for dirpath, _dirs, files in os.walk(base):
            for fn in sorted(files):
                if fn.endswith(".md"):
                    rel = os.path.relpath(os.path.join(dirpath, fn), root)
                    out.append(rel.replace(os.sep, "/"))
    return out


def missing_live_docs(root: str = ROOT) -> list[str]:
    """白名单里不存在的活文档（被删/改名不得静默缩水，RV22-TLS-09）。"""
    return [rel for rel in LIVE_DOCS
            if not os.path.isfile(os.path.join(root, rel))]


def _split_tokens(chunk: str) -> list[str]:
    chunk = chunk
    for ch in FULLWIDTH_SPLIT:
        chunk = chunk.replace(ch, " ")
    parts = SPLIT_RE.split(chunk)
    return [p.rstrip(TRAIL_STRIP) for p in parts]


def extract_tokens(text: str) -> list[tuple[str, int, str]]:
    """抽出候选 token：(token, 行号, 整行原文)。

    行内代码、围栏代码块、正文散文都取——这三处都是读者会照抄的地方。
    散文整行入池后靠规则里的「首段必须是仓内顶层目录」等条件过滤噪声。
    """
    out: list[tuple[str, int, str]] = []
    in_fence = False
    for lineno, line in enumerate(text.splitlines(), 1):
        if FENCE_RE.match(line):
            in_fence = not in_fence
            continue
        chunks = []
        if in_fence:
            chunks.append(line)
        chunks.append(line)
        chunks.extend(SPAN_RE.findall(line))
        for chunk in chunks:
            for tok in _split_tokens(chunk):
                if tok:
                    out.append((tok, lineno, line))
    return out


def normalize(tok: str) -> str:
    return tok.replace("\\", "/")


def is_script_path(tok: str) -> bool:
    """是否属于「脚本路径」这一类（值得查存在性的那类引用）。"""
    norm = normalize(tok)
    if not norm:
        return False
    low = norm.lower()
    for ext in SCRIPT_EXTS:
        if low.endswith(ext):
            return True
    # tools/ 下的裸目录引用（tools/bin/、tools/gates/ …）
    if norm.startswith("tools/"):
        return True
    return False


def exemption_for(tok: str) -> str | None:
    """命中的豁免前缀（EXEMPTIONS / GENERATED_DIRS），无命中返回 None。

    豁免是整前缀放行（RV22-TLS-10）：不收窄口径，但命中必须可计数、
    可点名，供人工复核「新文档误写旧目录」与历史标注的区分。"""
    norm = normalize(tok).rstrip("/")
    for prefix in list(EXEMPTIONS) + list(GENERATED_DIRS):
        p = prefix.rstrip("/")
        if norm == p or norm.startswith(p + "/"):
            return prefix
    return None


def is_exempt(tok: str) -> bool:
    return exemption_for(tok) is not None


class Repo:
    """已入库路径索引：前缀 / 后缀匹配。"""

    def __init__(self, paths: list[str], root: str = ROOT):
        self.root = root
        self.paths = paths
        self.lower = [p.lower() for p in paths]
        self.tops = {p.split("/")[0] for p in paths}
        self.tops_lower = {t.lower() for t in self.tops}

    def known_top(self, seg: str) -> bool:
        low = seg.lower()
        if low in self.tops_lower:
            return True
        # .ai / .github 这类点目录：文档里写成 ai/… 也认（点前缀变体）
        return ("." + low) in self.tops_lower

    def exists_token(self, tok: str) -> bool:
        """token 是否指向仓内某个路径（前缀/后缀命中已入库路径，或盘上已在位）。

        盘上判定是必要的：**新增脚本尚未提交**时，「先写文档、后提交」的
        工作流会被本门禁卡住（已入库路径集里还没有它）。
        """
        t = normalize(tok).rstrip("/")
        if not t:
            return False
        # RV22-TLS-08: 大小写敏感（Linux 照抄即不存在）；前缀匹配须段边界
        # （tools/tests/test_ 简称保留，tools/run.p 截断不算存在）。
        for p in self.paths:
            if p == t or p.endswith("/" + t):
                return True
            if p.startswith(t + "/"):
                return True
            if t.endswith(("_", "-")) and p.startswith(t):
                return True
            if "." not in t.rsplit("/", 1)[-1] and p.startswith(t):
                return True               # 目录简称 tools/test ≡ tools/tests/
        return os.path.exists(os.path.join(self.root, t.replace("/", os.sep)))


def analyze_text(text: str, doc_rel: str, repo: Repo,
                 exempt_hits: dict | None = None) -> list[dict]:
    """对一份文档做规则判定（纯函数，可被单测直接喂文本）。

    exempt_hits 非 None 时按豁免前缀累计命中数（同文档同行同 token
    只计一次，RV22-TLS-10），供汇总输出人工复核。"""
    violations = []
    seen = set()
    seen_exempt = set()
    for tok, lineno, line in extract_tokens(text):
        norm = normalize(tok)
        if not norm:
            continue
        # --config=路径 / FOO=路径：取 = 后路径部分判，不整条丢弃
        if "=" in norm:
            norm = norm.rsplit("=", 1)[-1]
        # 路径#锚点 / 路径?query / 路径@ref：剥后缀判文件部分
        norm = re.split(r"[#?]", norm)[0]
        norm = re.sub(r"@[^/]*$", "", norm)
        if not norm:
            continue
        if any(ch in BAD_CHARS for ch in norm):
            continue
        if re.match(r"^[A-Za-z]:[\\/]", norm) or norm.startswith("/"):
            continue                      # 机器绝对路径 → 归 Gate B 管
        if norm.startswith("~"):
            continue                      # 家目录写法
        norm = LINE_REF_RE.sub("", norm)   # path:1375 → path
        if ":" in norm:
            continue                      # pub 包名 / 其他带冒号的写法
        if "xxx" in norm.lower() or "..." in norm:
            continue                      # 模板占位
        if "/" not in norm:
            continue                      # 裸文件名（无目录）无法定位
        head = norm.split("/")[0]
        if not repo.known_top(head):
            # 顶层目录整体删除/改名后引用仍须判红（RV22-TLS-07）：
            # 形似仓内相对脚本路径（无域名点、带脚本扩展名）不放行。
            strong = norm.lower().endswith(
                (".py", ".ps1", ".psm1", ".sh", ".bash", ".bat", ".cmd",
                 ".dart", ".yml", ".yaml", ".kts"))
            if "." in head[1:] or not strong:
                continue
        last = norm.rstrip("/").split("/")[-1]
        if last.startswith(".") and len(last) > 1:
            continue                      # 简写（foo.h/.cpp）
        if any(seg in ("Debug", "Release") for seg in norm.split("/")):
            continue                      # 构建产物落点，非仓内源码引用
        if not is_script_path(norm):
            continue
        exempt_prefix = exemption_for(norm)
        if exempt_prefix is not None:
            if exempt_hits is not None:
                ekey = (doc_rel, lineno, norm)
                if ekey not in seen_exempt:
                    seen_exempt.add(ekey)
                    exempt_hits[exempt_prefix] = \
                        exempt_hits.get(exempt_prefix, 0) + 1
            continue
        if repo.exists_token(norm):
            continue
        key = (doc_rel, lineno, norm)
        if key in seen:
            continue
        seen.add(key)
        violations.append({
            "file": doc_rel,
            "line": lineno,
            "token": tok,
            "resolved": norm,
            "context": line.strip()[:120],
        })
    return violations


def scan(root: str = ROOT) -> tuple[list[dict], list[str], list[str], dict]:
    tracked = tracked_paths(root)
    if not tracked:
        return [], [], [], {}
    repo = Repo(tracked, root)
    docs = live_doc_files(root)
    violations = []
    exempt_hits: dict = {}
    for rel in docs:
        path = os.path.join(root, rel)
        try:
            text = io.open(path, encoding="utf-8", errors="replace").read()
        except OSError as exc:
            violations.append({
                "file": rel, "line": 0, "token": "(读文件失败)",
                "resolved": str(exc), "context": "",
            })
            continue
        violations.extend(analyze_text(text, rel, repo, exempt_hits))
    return violations, docs, tracked, exempt_hits


def self_check() -> int:
    """合成样本自检：规则必须咬合，且不得误伤正常写法。"""
    bt = chr(96)
    # 合成仓根放在临时目录里，「盘上已在位」只认这里新建的那一个文件。
    # 此前直接用真实仓根：在大小写不敏感的文件系统（Windows / macOS）
    # 上 tools/RUN.py 也算盘上在位，大小写用例永远咬不住（2026-12-27
    # 本机 --self-check 必红）。
    tmp_root = tempfile.mkdtemp(prefix="doc_path_scan_self_check_")
    try:
        os.makedirs(os.path.join(tmp_root, "tools", "gates"), exist_ok=True)
        with open(os.path.join(tmp_root, "tools", "gates",
                               "doc_path_scan.py"), "wb"):
            pass
        repo = Repo([
            "tools/run.py", "tools/gates/check_doc_links.py",
            "tools/tests/test_toolchain.py", "tools/gates/",
            "app/auradsp_app/test/preset_defaults_contract_test.dart",
            "engine/dsp/dsp_mc_reverb.cpp", "docs/00-总览/项目架构与开发规范.md",
        ], root=tmp_root)
        return _self_check_cases(repo, bt)
    finally:
        shutil.rmtree(tmp_root, ignore_errors=True)


def _self_check_cases(repo: "Repo", bt: str) -> int:
    cases = [
        ("命令：" + bt + "python tools/run.py gate all" + bt, 0,
         "存在的路径不判红"),
        ("脚本 " + bt + "tools/gates/does_not_exist.py" + bt + " 已删", 1,
         "失效路径必须判红"),
        ("模板 " + bt + "engine/dsp/dsp_xxx.cpp" + bt, 0, "占位符不判红"),
        ("旧目录 " + bt + "tools/bin/" + bt + " 已拆", 0, "豁免表命中不判红"),
        ("已删脚本 " + bt + "tools/probe/prefix_toggle.py" + bt, 0,
         "已删脚本豁免不判红"),
        ("行号引用 " + bt + "engine/dsp/dsp_mc_reverb.cpp:110-112" + bt, 0,
         "带行号的引用按文件部分判"),
        ("机器路径 C:\\some\\where\\x.py", 0, "机器绝对路径归 Gate B"),
        ("裸目录 " + bt + "engine/" + bt + "、" + bt + "core/desktop/" + bt,
         0, "结构描述不查存在性"),
        ("简称 " + bt + "test/preset_defaults_contract_test.dart" + bt, 0,
         "后缀别名可解析"),
        ("盘上已在位 " + bt + "tools/gates/doc_path_scan.py" + bt, 0,
         "未入库但盘上已在位的脚本也算存在（先写文档后提交的工作流）"),
        ("前缀 " + bt + "tools/tests/test_" + bt, 0, "前缀命中可解析"),
        ("包名 package:flutter/material.dart", 0, "pub 包名不判红"),
        ("链接 [x](docs/missing.md#anchor)", 1, "锚点链接失效判红"),
        ("命令 " + bt + "--config=tools/gates/missing.py" + bt, 1,
         "键=路径失效判红"),
        ("命令 " + bt + "FOO=tools/run.py" + bt, 0, "键=存在路径不判红"),
        ("旧顶层 " + bt + "scripts/missing.py" + bt, 1, "未知顶层仍判红"),
        ("截断 " + bt + "tools/run.p" + bt, 1, "无边界前缀不算存在"),
        ("大小写 " + bt + "tools/RUN.py" + bt, 1, "大小写不一致判红"),
        ("配置 " + bt + ".github/workflows/missing.yml" + bt, 1,
         "yml 引用判红"),
    ]
    bad = []
    for text, expect, why in cases:
        got = analyze_text(text, "AGENT.md", repo)
        if len(got) != expect:
            bad.append("%s：期望 %d 实得 %d（%s）" % (why, expect, len(got), text))
    print("doc_path_scan 自检：%d 例" % len(cases))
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
    missing = missing_live_docs(root)
    if missing:
        print("错误: 活文档白名单缺失 %s——被删/改名未登记，扫描范围缩水，"
              "未验证" % "、".join(missing), file=sys.stderr)
        return 2
    violations, docs, tracked, exempt_hits = scan(root)
    if not tracked:
        print("错误: 取不到已入库路径集（git 不可用？）——扫描范围不可用，"
              "不得判通过", file=sys.stderr)
        return 2
    if not docs:
        print("错误: 活文档清单为空——扫描范围不可用，不得判通过",
              file=sys.stderr)
        return 2

    if args.json:
        print(json.dumps({
            "docs": len(docs),
            "tracked": len(tracked),
            "violations": len(violations),
            "items": violations,
            "exempt_hits": exempt_hits,
        }, ensure_ascii=False, indent=2))
        return 1 if violations else 0

    print("文档脚本路径门禁 —— 活文档 %d 份 / 已入库 %d 条，失效引用 %d 处"
          % (len(docs), len(tracked), len(violations)))
    # 豁免命中计数（RV22-TLS-10）：整前缀放行必须可见，供人工复核
    # 历史标注是否被新误写搭便车；零命中也明示（豁免表可能已可摘）。
    if exempt_hits:
        print("豁免命中 %d 处（整前缀放行，人工复核）：" % sum(exempt_hits.values()))
        for prefix in sorted(exempt_hits):
            print("  %s × %d" % (prefix, exempt_hits[prefix]))
    else:
        print("豁免命中 0 处")
    if violations:
        print("\n违规 %d 处：" % len(violations))
        for v in violations:
            print("  %s:%d  %s" % (v["file"], v["line"], v["token"]))
            if args.verbose:
                print("      原文：%s" % v["context"])
        return 1
    print("\n全部通过：活文档里的脚本路径均可在仓内定位。")
    if args.verbose:
        print("  扫描：%s" % "、".join(docs))
    return 0


if __name__ == "__main__":
    sys.exit(main())
