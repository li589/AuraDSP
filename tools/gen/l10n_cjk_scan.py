#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""l10n_cjk_scan.py — 硬编码中文扫描/基线生成（P2-2，2026-10-23）

用途：
    python tools/gen/l10n_cjk_scan.py            # 打印各文件当前硬编码中文条数
    python tools/gen/l10n_cjk_scan.py --baseline # 重写 test/l10n_cjk_baseline.txt

扫描面：lib/features、lib/ui、lib/core 与 lib/main.dart。
规则（与 test/l10n_cjk_guard_test.dart 完全一致）：
    1. 去掉 /* ... */ 块注释；
    2. 跳过以 // 或 /// 开头的整行（注释里的示例串不算）；
       含 `l10n-ignore` 标记的行跳过（设备名匹配关键词、语言自称等不该翻译的串）；
    3. 统计「字符串字面量内含 CJK」的出现次数（'...' / "..."）。

棘轮语义：基线只允许**变小**。新增硬编码 → 守卫测试红；还清债务 → 手动
重跑 --baseline 把数字降下来（提交时基线文件随代码一起改）。
"""
import io
import os
import re
import sys

# TLS-01: pin UTF-8 so Chinese status output cannot crash on
# cp1252/GBK consoles.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # tools/gen/<x>.py -> <repo>
APP_LIB = os.path.join(ROOT, "app", "auradsp_app", "lib")
SCAN_DIRS = [os.path.join(APP_LIB, d) for d in ("features", "ui", "core")]
SCAN_FILES = [os.path.join(APP_LIB, "main.dart")]
BASE = os.path.join(ROOT, "app", "auradsp_app", "test", "l10n_cjk_baseline.txt")

BLOCK = re.compile(r"/\*.*?\*/", re.S)
CJK = re.compile(r"'[^'\n]*[\u4e00-\u9fff][^'\n]*'|\"[^\"\n]*[\u4e00-\u9fff][^\"\n]*\"")


def count_text(text):
    text = BLOCK.sub("", text)
    n = 0
    prev_ignore = False
    for line in text.splitlines():
        s = line.strip()
        if s.startswith("//"):
            # 注释行本身不计数；带 l10n-ignore 的注释豁免**下一行**
            prev_ignore = "l10n-ignore" in line
            continue
        if prev_ignore or "l10n-ignore" in line:
            prev_ignore = False
            continue
        n += len(CJK.findall(line))
        prev_ignore = False
    return n


def scan():
    out = {}
    app_root = os.path.join(ROOT, "app", "auradsp_app")
    for base in SCAN_DIRS:
        for dirpath, _dirs, files in os.walk(base):
            for f in files:
                if not f.endswith(".dart"):
                    continue
                p = os.path.join(dirpath, f)
                rel = os.path.relpath(p, app_root).replace("\\", "/")
                n = count_text(io.open(p, encoding="utf-8").read())
                if n > 0:
                    out[rel] = n
    for p in SCAN_FILES:
        if not os.path.isfile(p):
            continue
        rel = os.path.relpath(p, app_root).replace("\\", "/")
        n = count_text(io.open(p, encoding="utf-8").read())
        if n > 0:
            out[rel] = n
    return out


def main():
    res = scan()
    total = sum(res.values())
    if "--baseline" in sys.argv:
        lines = ["# 硬编码中文基线（P2-2 棘轮）：条目只允许减少。",
                 "# 重生成：python tools/gen/l10n_cjk_scan.py --baseline",
                 "# 格式：<相对路径> <条数>"]
        for k in sorted(res):
            lines.append("%s %d" % (k, res[k]))
        io.open(BASE, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
        print("baseline written: %d files, %d strings" % (len(res), total))
        return 0
    for k in sorted(res, key=lambda x: -res[x]):
        print("%5d  %s" % (res[k], k))
    print("TOTAL %d strings / %d files" % (total, len(res)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
