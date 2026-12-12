#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_reverb_rate_consistency.py — R-M05-DOC 证据钉。

M-05③ 的订正依据：reverb.c 的 SF 混响速率因子实际采用
`(float)osrate / 34125.0f`（保留 34125 设计基准、改浮点除法
消除整型截断），不是 2026-11-28 报告 Batch 3 建议的 `/44100`。
本 smoke 两部分：
  [S] 源码契约：totfactor 行存在且为浮点 /34125.0f，全文件
      不出现 /44100 改法。
  [R] 行为一致性：设备率 44100 与 48000 下，SF 混响预设
      （preset 16，osf=2）的冲激尾音能量重心时间（秒）相对
      差 < 5%——用户可感知的混响时间标度不随设备率漂移。
"""
import ctypes
import math
import os
import sys

# --- engine_artifact：测试二进制路径的唯一解析入口（T1，2026-12-12）---
# 二进制已集中到 test/binaries/<platform>/，禁止再拼 test/ 根字面路径。
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


src = open(os.path.join(ROOT, "engine", "legacy", "jdsp", "Effects",
                        "reverb.c"), encoding="utf-8").read()
check("[S] totfactor 为浮点 /34125.0f",
      "const float totfactor = (float)osrate / 34125.0f;" in src)
check("[S] 未采用报告建议的 /44100 改法", "/ 44100" not in src)

CANDS = [
    os.environ.get("AURADSP_ENGINE_DLL", ""),
    EA.resolve_engine_lib(),
    os.path.join(ROOT, "core", "desktop", "windows", "out", "Release", "auradsp_engine.dll"),
]
CANDS = [p for p in CANDS if p]
DLL = next((p for p in CANDS if os.path.exists(p)), None)
if not DLL:
    print("SKIP（auradsp_engine.dll 不存在，行为部分跳过）")
    sys.exit(0 if not FAIL else 1)

dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
BLOCK = 512


def si(h, p, v):
    return dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)


def centroid_s(sr):
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h
    si(h, "reverb.preset", 16)
    total = BLOCK * 2
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    nblocks = int(0.6 * sr / BLOCK)
    num = 0.0
    den = 0.0
    for b in range(nblocks):
        for i in range(BLOCK):
            v = 0.9 if (b == 0 and i == 0) else 0.0
            ib[i * 2] = v
            ib[i * 2 + 1] = v
        dll.auradsp_process(h, ib, ob, BLOCK)
        for i in range(BLOCK):
            e = ob[i * 2] * ob[i * 2] + ob[i * 2 + 1] * ob[i * 2 + 1]
            t = (b * BLOCK + i) / sr
            num += t * e
            den += e
    dll.auradsp_destroy(h)
    return num / den if den > 0 else 0.0


c44 = centroid_s(44100.0)
c48 = centroid_s(48000.0)
rel = abs(c44 - c48) / c48 if c48 > 0 else 1.0
print("      尾音能量重心：44.1k %.4f s / 48k %.4f s（相对差 %.2f%%）"
      % (c44, c48, rel * 100))
check("[R] 44.1k 与 48k 混响时间标度一致（<5%）", c48 > 0.01 and rel < 0.05)

print("smoke_reverb_rate_consistency: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
