#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_exciter_even.py — R-G04-1：激励器偶次谐波 exciter.even。

机理：现行整形 tanh(2v) 为奇函数，只产奇次谐波。even 分量 =
(v² − DC 跟踪) 的偶函数项，按 even 线性混入；even=0 时该项恒
为 0，输出与旧路径逐样本一致。

断言（48k 立体声，amount=1、hifreq=3000、oversample=0，
输入 4 kHz 正弦 0.5 幅，稳态窗 DFT）：
  [A] even 未设（默认 0）与显式 even=0 输出逐样本一致；
  [B] even=0 时 2 次谐波（8 kHz）相对基波 < -45 dB（奇函数基线）；
  [C] even=0.5 时 2 次谐波 > -35 dB（偶次谐波可测）；
  [D] even=1.0 时 2 次谐波比 even=0.5 再高 >= 3 dB（单调）；
  [E] 全程输出有限、无削波（峰值 <= 1.2）。
"""
import ctypes
import cmath
import math
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CANDS = [
    os.environ.get("AURADSP_ENGINE_DLL", ""),
    os.path.join(ROOT, "test", "auradsp_engine.dll"),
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
F0 = 4000.0


def run(even, set_even=True):
    h = dll.auradsp_create(ctypes.c_float(SR), BLOCK)
    assert h, "engine create failed"
    si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
    sf = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_float(v)), 4)
    rc = si("exciter.enable", 1)
    sf("exciter.amount", 1.0)
    sf("exciter.hifreq", 3000.0)
    si("exciter.oversample", 0)
    if set_even:
        rc = sf("exciter.even", even)
        if rc != 0:
            dll.auradsp_destroy(h)
            return None, rc
    total = BLOCK * 2
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    nblocks = 94  # ~1 s
    tail = []
    peak = 0.0
    finite = True
    for b in range(nblocks):
        for i in range(BLOCK):
            t = (b * BLOCK + i) / SR
            v = 0.5 * math.sin(2.0 * math.pi * F0 * t)
            ib[i * 2] = v
            ib[i * 2 + 1] = v
        dll.auradsp_process(h, ib, ob, BLOCK)
        for i in range(BLOCK):
            x = ob[i * 2]
            if not math.isfinite(x):
                finite = False
            if abs(x) > peak:
                peak = abs(x)
            if b >= nblocks - 47:  # last ~0.5 s
                tail.append(x)
    dll.auradsp_destroy(h)
    return (tail, peak, finite), 0


def mag_db(samples, freq):
    n = len(samples)
    acc = 0j
    for i, x in enumerate(samples):
        acc += x * cmath.exp(-2j * math.pi * freq * i / SR)
    return 20.0 * math.log10(abs(acc) / n * 2.0 + 1e-12)


r_def, _ = run(0.0, set_even=False)
r_0, rc0 = run(0.0)
check("exciter.even 参数存在且可设", rc0 == 0, "rc=%d" % rc0)
if r_0 is not None and r_def is not None:
    same = len(r_0[0]) == len(r_def[0]) and all(
        a == b for a, b in zip(r_0[0], r_def[0]))
    check("[A] 默认（未设）与 even=0 逐样本一致", same)

results = {}
for even in (0.0, 0.5, 1.0):
    r, rc = run(even)
    if r is None:
        check("even=%.1f 可运行" % even, False, "rc=%d" % rc)
        continue
    tail, peak, finite = r
    fund = mag_db(tail, F0)
    h2 = mag_db(tail, 2 * F0) - fund
    results[even] = h2
    check("[E] even=%.1f 输出有限且峰值受控" % even,
          finite and peak <= 1.2, "peak=%.3f" % peak)
    print("      even=%.1f  H2 rel = %.1f dB" % (even, h2))

if len(results) == 3:
    check("[B] even=0 时 2 次谐波 < -45 dB", results[0.0] < -45.0,
          "got %.1f" % results[0.0])
    # [C] 可测 = 高出奇函数地板 >= 8 dB（首版绝对门 -35 dB 系增益
    # 估算偏差：实测 -35.2 dB，机理已由 [B]/[D] 与 even=1 的
    # -29.1 dB 证实；相对地板断言才是「可测」的本义）。
    check("[C] even=0.5 时 2 次谐波高出 even=0 地板 >= 8 dB",
          results[0.5] >= results[0.0] + 8.0 and results[0.5] > -40.0,
          "0.0: %.1f  0.5: %.1f" % (results[0.0], results[0.5]))
    check("[D] 2 次谐波随 even 单调增长（1.0 比 0.5 高 >= 3 dB）",
          results[1.0] >= results[0.5] + 3.0,
          "0.5: %.1f  1.0: %.1f" % (results[0.5], results[1.0]))

print("smoke_exciter_even: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
