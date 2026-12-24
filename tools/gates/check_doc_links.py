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


def main() -> int:
    missing = []
    checked = 0
    for src in iter_markdown():
        try:
            text = open(src, encoding="utf-8").read()
        except OSError as exc:
            print(f"[READFAIL] {src}: {exc}")
            continue
        for m in LINK_RE.finditer(strip_code_fences(text)):
            raw = m.group(2)
            dst = resolve(src, raw)
            if dst is None:
                continue
            checked += 1
            if not os.path.exists(dst):
                missing.append((os.path.relpath(src, ROOT), raw, os.path.relpath(dst, ROOT)))

    print(f"checked {checked} relative links; missing {len(missing)}")
    for src, raw, dst in missing:
        print(f"MISSING  {src}  ->  {raw}  ({dst})")
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
