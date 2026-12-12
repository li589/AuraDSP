#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_psycho_mc.py — R-G04-2：psycho 心理声学低音全声道。

旧实现：离散 MC 路径只把 FL/FR 抽到 scratch 过立体声 psycho，
C/LFE/SL/SR/BL/BR 永远得不到谐波合成（G-04②）。
新实现：basspsycho_process_mc 逐声道独立状态处理全部声道。

断言（48k，bass.enable=1、harmonics=1、blend=1、oversample=0，
60 Hz 正弦 0.8 幅驱动单个声道，其余声道恒 0 输入）：
  [A] 8ch：驱动 ch5（SR）→ ch5 出现 180 Hz 谐波（相对基波
      > -30 dB）；其余声道输出恒 0（逐样本，无串扰）。
      注：整形为 tanh（奇函数），谐波列为奇次（180/300Hz…），
      心理声学正是靠该谐波列的间距暗示基频——测 3 次谐波。
  [B] 8ch：驱动 ch0（FL）→ FL 有谐波；其余声道恒 0。
  [C] 4ch/6ch：驱动最后一声道 → 有谐波；其余恒 0。
  [D] harmonics=0 → 驱动声道输出与输入逐样本一致（直通）。
"""
import ctypes
import cmath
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
CANDS = [
    os.environ.get("AURADSP_ENGINE_DLL", ""),
    EA.resolve_engine_lib(),
    os.path.join(ROOT, "core", "desktop", "windows", "out", "Release", "auradsp_engine.dll"),
]
CANDS = [p for p in CANDS if p]
DLL = next((p for p in CANDS if os.path.exists(p)), None)
if not DLL:
    print("SKIP（auradsp_engine.dll 不存在）")
    sys.exit(0)

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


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
SR = 48000.0
F0 = 60.0


def run(ch_count, drive_ch, harmonics=1.0):
    h = dll.auradsp_create(ctypes.c_float(SR), BLOCK)
    assert h, "engine create failed"
    si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
    sf = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_float(v)), 4)
    si("channels.mode", 1)
    si("channels.count", ch_count)
    si("bass.enable", 1)
    sf("bass.harmonics", harmonics)
    sf("bass.harmonicblend", 1.0)
    si("bass.oversample", 0)
    total = BLOCK * ch_count
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    nblocks = 60
    tail = []
    others_zero = True
    passthrough = True
    for b in range(nblocks):
        for i in range(BLOCK):
            t = (b * BLOCK + i) / SR
            v = 0.8 * math.sin(2.0 * math.pi * F0 * t)
            for c in range(ch_count):
                ib[i * ch_count + c] = v if c == drive_ch else 0.0
        dll.auradsp_process(h, ib, ob, BLOCK)
        for i in range(BLOCK):
            for c in range(ch_count):
                x = ob[i * ch_count + c]
                if c != drive_ch and x != 0.0:
                    others_zero = False
            if harmonics == 0.0:
                if ob[i * ch_count + drive_ch] != ib[i * ch_count + drive_ch]:
                    passthrough = False
            if b >= nblocks - 47:
                tail.append(ob[i * ch_count + drive_ch])
    dll.auradsp_destroy(h)
    return tail, others_zero, passthrough


def mag_rel(samples, f_num, f_den):
    def mag(f):
        acc = 0j
        for i, x in enumerate(samples):
            acc += x * cmath.exp(-2j * math.pi * f * i / SR)
        return abs(acc)
    return 20.0 * math.log10(mag(f_num) / max(mag(f_den), 1e-12))


for tag, ch_count, drive in (("A", 8, 5), ("B", 8, 0), ("C4", 4, 3), ("C6", 6, 5)):
    tail, others_zero, _ = run(ch_count, drive)
    h3 = mag_rel(tail, 3 * F0, F0)
    check("[%s] %dch 驱动 ch%d 出现 180Hz 谐波（> -30 dB）" % (tag, ch_count, drive),
          h3 > -30.0, "got %.1f dB" % h3)
    check("[%s] 其余声道输出恒 0（无串扰）" % tag, others_zero)

_, _, pt = run(8, 5, harmonics=0.0)
check("[D] harmonics=0 时驱动声道逐样本直通", pt)

print("smoke_psycho_mc: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
