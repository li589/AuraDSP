#!/usr/bin/env python3
"""check_doc_links.py - AuraDSP 文档相对链接检查。

范围：
  - 根目录 README.md / AGENT.md / CLAUDE.md
  - docs/ 下所有 .md（跳过第三方只读镜像 docs/参考技术手册/ 与 forensics 原始材料）
  - engine/AGENT.md、core/desktop/windows-drivers/README.md

规则：
  - 只检查 markdown 行内链接与图片链接的相对路径；
  - 跳过 http(s)://、mailto:、纯锚点；
  - 支持 file:/// 绝对路径（去掉 #Lxx 片段后按本地路径检查）；
  - 跳过 fenced code block 内的示例链接；
  - 不检查锚点是否存在（跨文件 #anchor 只校验文件）。

missing 分类（RV27-F-02）：
  - 活文档 missing 判红（退出码 1）；
  - dated/归档文档（路径任一段含 YYYY-MM-DD 或 YYYY_MM_DD 日期，
    或位于 docs/90-归档/）内的 missing 单列 HISTORICAL 计数与清单、
    不判红——这类链接多为开发机 file:/// 绝对路径、未跟踪 source/
    克隆或构建产物目录，干净克隆上本就不可复现，且 dated 记录按
    AGENT.md §3.3 不原地改写；`--strict` 时历史 missing 也判红。
  - 判读口径：活文档 0 missing 为硬要求；HISTORICAL 存量为已知登记，
    只判读本轮是否新增，不得声称「missing 已清零」。
  - 本门禁不进 CI（owner 裁定 2026-12-11），大量文档更新后手跑。
"""
from __future__ import annotations

import os
import re
import sys
import urllib.parse

# TLS-01: pin UTF-8 so Chinese status output cannot crash on
# cp1252/GBK consoles.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DOCS = os.path.join(ROOT, "docs")
EXTRA = [
    os.path.join(ROOT, "README.md"),
    os.path.join(ROOT, "AGENT.md"),
    os.path.join(ROOT, "CLAUDE.md"),
    os.path.join(ROOT, "engine", "AGENT.md"),
    os.path.join(ROOT, "core", "desktop", "windows-drivers", "README.md"),
]
SKIP_DIRS = {"参考技术手册", "android_guides_cn", "forensics"}
LINK_RE = re.compile(r"(!?\[[^\]]*\]\()([^)]+)(\))")
# 行内代码（单/双反引号）里的 `[x](...)` 只是示例，不应按链接检查。
# 例如 review 文档里的反例 `[x](docs/missing.md#anchor)`。
INLINE_CODE_RE = re.compile(r"(?<!`)(`+)([^\n]+?)\1(?!`)")
# dated 记录：路径任一段（目录名或文件名）含日期即为历史快照，
# 如 docs/30-审查/review-2026-12-27/x.md、code_review_2026_12_05.md。
DATED_RE = re.compile(r"(?:19|20)\d{2}[-_]\d{2}[-_]\d{2}")
# 归档前缀按正斜杠书写：判定前先把分隔符归一，Windows 的 os.sep 才不会让
# 正斜杠写法的路径（单测夹具、CI 日志）漏判为活文档（2026-12-27）。
ARCHIVE_PREFIX = "docs/90-归档/"


def is_historical_doc(relpath: str) -> bool:
    """dated/归档文档判定（相对仓根路径，/ 或 os.sep 分隔均可）。"""
    relpath = relpath.replace("\\", "/")
    return relpath.startswith(ARCHIVE_PREFIX) or bool(DATED_RE.search(relpath))


def iter_markdown():
    for path in EXTRA:
        if os.path.isfile(path):
            yield path
    for dirpath, dirs, files in os.walk(DOCS):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for fn in files:
            if fn.lower().endswith(".md"):
                yield os.path.join(dirpath, fn)


def strip_code_fences(text: str) -> str:
    out = []
    fenced = False
    for line in text.splitlines():
        if line.lstrip().startswith("```"):
            fenced = not fenced
            out.append("")
            continue
        out.append("" if fenced else line)
    return INLINE_CODE_RE.sub("", "\n".join(out))


def resolve(src: str, raw: str):
    raw = raw.strip()
    if raw.startswith(("http://", "https://", "mailto:", "#")):
        return None
    if raw.startswith("file:///"):
        target = urllib.parse.unquote(raw[8:])
        # CP-22（2026-11-01）：反斜杠仅在 Windows 上需要；POSIX 保持正斜杠。
        if os.name == "nt":
            target = target.replace("/", "\\")
        return os.path.normpath(re.split(r"#", target)[0])
    target = urllib.parse.unquote(raw.split("#", 1)[0].strip())
    if not target:
        return None
    if target.startswith("<") and target.endswith(">"):
        target = target[1:-1]
    return os.path.normpath(os.path.join(os.path.dirname(src), target))


def _display_rel(path: str, root: str) -> str:
    """清单里相对仓根的展示路径（统一正斜杠，与输出/单测断言跨平台一致）。

    file:/// 链接可以指向另一个盘符（开发机上的绝对路径），此时
    os.path.relpath 在 Windows 上抛 ValueError（"path is on mount 'd:',
    start on mount 'C:'"），整条门禁随之崩溃；跨盘时退回规范化原路径。
    """
    try:
        rel = os.path.relpath(path, root)
    except ValueError:
        rel = os.path.normpath(path)
    return rel.replace(os.sep, "/")


def scan_markdown(paths, root: str):
    """扫描给定 markdown 文件，返回 (checked, live_missing, historical)。

    missing 条目为 (源文件相对 root 路径, 原始链接, 目标相对 root 路径)。
    """
    live_missing = []
    historical = []
    checked = 0
    for src in paths:
        try:
            text = open(src, encoding="utf-8").read()
        except OSError as exc:
            print(f"[READFAIL] {src}: {exc}")
            continue
        src_rel = _display_rel(src, root)
        bucket = historical if is_historical_doc(src_rel) else live_missing
        for m in LINK_RE.finditer(strip_code_fences(text)):
            raw = m.group(2)
            dst = resolve(src, raw)
            if dst is None:
                continue
            checked += 1
            if not os.path.exists(dst):
                bucket.append((src_rel, raw, _display_rel(dst, root)))
    return checked, live_missing, historical


def main(argv=None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    strict = "--strict" in argv
    checked, missing, historical = scan_markdown(iter_markdown(), ROOT)
    print(f"checked {checked} relative links; missing {len(missing)}"
          f" (live docs); historical {len(historical)}"
          " (dated/archived, not failing"
          + (", --strict counts them as failures" if strict else "")
          + ")")
    for src, raw, dst in missing:
        print(f"MISSING  {src}  ->  {raw}  ({dst})")
    for src, raw, dst in historical:
        print(f"HISTORICAL  {src}  ->  {raw}  ({dst})")
    if missing or (strict and historical):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
