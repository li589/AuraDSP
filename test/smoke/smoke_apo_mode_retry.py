#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_apo_mode_retry.py — APO 数值槽应用失败必须可重试（APO-2 源码契约）。

背景：ApoEngineHost::ApplySnapshot 的 applyNumericSlot 无论 fnSetParam_
成败都把值写进 diff 基线 appliedNum_，后续快照同值即被 diff 抑制、
永不重试。对普通参数这只是「失败值等下次变化」；对优先槽 bass.mode
是真丢失：优先循环以其返回值为门决定依赖槽（harmonics/blend）强制
重放，mode 一次瞬时失败 → 本快照依赖不重放、后续快照 mode 被抑制
→ 模式与配方永久停留在旧值（显式值却已更新），两管线出声不一致。

端到端注入单次 set 失败需要 stub 引擎，apo_engine_test 走真实 DLL
无此接缝，故本项以源码契约钉住修复机制（与 APO-4 同口径）：
  1. 主机有逐槽失败记录 numFailed_[APO_NUM_PARAM_COUNT]；
  2. diff 抑制条件必须咨询失败记录（失败槽不被抑制、下轮快照重试）；
  3. fnSetParam_ 通用下发点把成败写入失败记录；
  4. appliedNum_ 基线写入保留（成功路径的 diff 语义不变）。
行为回归由 apo_engine_test 的 bass 增量重放节守（模式往返后显式
谐波恢复断言）。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HDR = os.path.join(
    ROOT, "core", "desktop", "windows-drivers", "03_system_apo",
    "ApoEngineHost.h")
CPP = os.path.join(
    ROOT, "core", "desktop", "windows-drivers", "03_system_apo",
    "ApoEngineHost.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


hdr = open(HDR, encoding="utf-8").read()
cpp = open(CPP, encoding="utf-8").read()

check("主机声明逐槽失败记录 numFailed_",
      re.search(r"bool\s+numFailed_\[APO_NUM_PARAM_COUNT\]", hdr) is not None)

check("diff 抑制条件咨询失败记录（失败槽下轮重试）",
      re.search(r"snapshotValid_\s*&&\s*!numFailed_\[i\]\s*&&\s*"
                r"appliedNum_\[i\]\s*==\s*values\[i\]", cpp) is not None)

check("fnSetParam_ 通用下发点记录成败",
      "numFailed_[i] = !appliedNow;" in cpp)

check("appliedNum_ 基线写入保留（成功路径 diff 语义不变）",
      "appliedNum_[i] = values[i];" in cpp)

print("smoke_apo_mode_retry: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
