#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_dis3_throttle.py — vizChannelPeaks 热路径必须节流留痕（DIS-3 源码契约）。

背景：AudioBridgeCore.vizChannelPeaks() 由可视化帧率驱动调用，其
catch 用未节流的 swallow——FFI 持续失败时按帧率刷调试日志（同文件
其余六处热路径出口均为 swallowThrottled）。运行时构造「恒抛的 FFI
函数」不可行（原生调用不抛 Dart 异常），故以源码契约钉住出口形态，
与 APO-2/APO-4 同口径；计数口径由 smoke_d4b 的热路径限流出口总数
断言联动（本项修复后 11 → 12）。

断言：
  1. vizChannelPeaks 函数体存在且其 catch 调用 swallowThrottled；
  2. 该函数体内不得出现未节流的 swallow( 调用。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "app", "auradsp_app", "lib", "engine",
                   "bridge_manager.dart")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


src = open(SRC, encoding="utf-8").read()

start = src.find("List<double>? vizChannelPeaks() {")
check("vizChannelPeaks 存在", start >= 0)
body = ""
if start >= 0:
    # 函数体到下一个顶层成员（行首两空格 + 标识符/文档注释）为止。
    rest = src[start:]
    m = re.search(r"\n  (?:///|\w)", rest[10:])
    body = rest[:10 + m.start()] if m else rest

check("vizChannelPeaks 的 catch 使用 swallowThrottled",
      "swallowThrottled(" in body)
check("vizChannelPeaks 内无未节流 swallow( 调用",
      re.search(r"\bswallow\(", body) is None)

print()
if FAIL:
    print("SMOKE FAIL: %d check(s) failed" % len(FAIL))
    sys.exit(1)
print("SMOKE PASS")
