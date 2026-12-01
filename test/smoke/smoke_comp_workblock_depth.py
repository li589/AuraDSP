#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_comp_workblock_depth.py — R-ENG6 特征化钉（2026-12-01）。

立体声/ASRC 路径的多段压缩深度取决于**每次 StageSet 调用的
工作率帧数 W**（= 设备块长 / ASRC 比），不是设备率本身：
  W >= 256：全深度（本场景比 ≈ 0.100，GR ≈ 22.8 dB）
  W == 128：深度退化带（比 0.10..0.25，GR 低 1~3.5 dB）
  W == 64 ：深度显著弱化（比 ≈ 0.43，GR ≈ 13.7 dB）
机理：CWT 压限器 fftLen 4096 / ovpCount 8（hop 512），逐调用
的帧反演在小 W 下边界效应吃掉增益包络。设备率映射：192k +
512 帧宿主块 = W 128（退化带）；192k + 2048 = W 512（全深）；
96k + 512 = W 256（全深）；48k + 512 = W 512（全深）。
场景与 smoke_mc_comp_binaural_rate 同族：仅 gain6=-0.9、
阈值 -40、比率 4、13.6 kHz 正弦 0.5（CWT 曲线 ×0.25 采样使
3400 结在 13.6k 起作用；STFT 路径按真实频率采样、13.6k 超
最高结，本场景不适用 tfres=0）。

本 smoke 钉的是**当前行为**：修复（引擎侧凑块）或口径变更
落地时这里会变红，届时按 R-ENG6 决策更新断言，不得静默放宽。
"""
import ctypes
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
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]


def sf(h, p, v):
    return dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_float(v)), 4)


def si(h, p, v):
    return dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)


def run(sr, block, comp_on, nblocks=160):
    h = dll.auradsp_create(ctypes.c_float(sr), block)
    assert h
    si(h, "channels.mode", 0)
    si(h, "comp.enable", 1 if comp_on else 0)
    sf(h, "comp.threshold", -40.0)
    sf(h, "comp.ratio", 4.0)
    for i in range(1, 8):
        sf(h, "comp.gain%d" % i, -0.9 if i == 6 else 0.0)
    total = block * 2
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    peak = 0.0
    for b in range(nblocks):
        for i in range(block):
            v = 0.5 * math.sin(2 * math.pi * 13600.0 * (b * block + i) / sr)
            ib[i * 2] = v
            ib[i * 2 + 1] = v
        dll.auradsp_process(h, ib, ob, block)
        if b >= nblocks - 20:
            for i in range(block):
                peak = max(peak, abs(ob[i * 2]))
    gv = ctypes.c_float(0.0)
    dll.auradsp_get_param(h, b"gr.comp", ctypes.byref(gv), 4)
    dll.auradsp_destroy(h)
    return peak, gv.value


def depth(sr, block):
    po, _ = run(sr, block, False)
    pn, gr = run(sr, block, True)
    return (pn / po if po else 1.0), gr


r, gr = depth(48000.0, 512)   # W=512
print("      48k/512 (W=512): ratio %.3f gr %.2f" % (r, gr))
check("W>=256 全深度（48k 块 512）", r < 0.13 and gr > 20.0)
r256, gr256 = depth(48000.0, 256)  # W=256
print("      48k/256 (W=256): ratio %.3f gr %.2f" % (r256, gr256))
check("W>=256 全深度（48k 块 256）", r256 < 0.13 and gr256 > 20.0)
r128, gr128 = depth(48000.0, 128)  # W=128
print("      48k/128 (W=128): ratio %.3f gr %.2f" % (r128, gr128))
check("W=128 退化带（48k 块 128）", 0.10 < r128 < 0.25 and gr128 > 18.0)
r192, gr192 = depth(192000.0, 512)  # W=128 via ASRC ratio 4
print("      192k/512 (W=128): ratio %.3f gr %.2f" % (r192, gr192))
check("192k 块 512 与 W=128 同带（率本身不是变量）",
      0.10 < r192 < 0.25 and abs(gr192 - gr128) < 3.5)
r192f, gr192f = depth(192000.0, 2048)  # W=512
print("      192k/2048 (W=512): ratio %.3f gr %.2f" % (r192f, gr192f))
check("192k 块 2048 恢复全深度", r192f < 0.13 and gr192f > 20.0)
r96, gr96 = depth(96000.0, 512)  # W=256
print("      96k/512 (W=256): ratio %.3f gr %.2f" % (r96, gr96))
check("96k 块 512 全深度（W=256）", r96 < 0.13 and gr96 > 20.0)

print("smoke_comp_workblock_depth: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
