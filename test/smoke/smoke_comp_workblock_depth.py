#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_comp_workblock_depth.py — 多段压缩深度的块长/率不变性钉。

【2026-12-01 订正】本 smoke 初版（同日）钉的是「深度取决于每次
StageSet 调用的工作帧 W」的特征化结论，该结论已被证伪：原协议
按**等块数**（160 块）比较，而 CWT 压限器的增益包络按工作率帧
推进、约需 81920 个工作样本（48k 下约 1.7 s）才收敛到稳态深度
——块越小/率越高，等块数下的工作时长越短，测得越浅；「W=128
退化带」「192k/512 与 48k/128 恒等」都是工作时长恒等的伪影。
判别实验：引擎侧攒块量化（2413c843）使 StageSet 实收 256 帧
调用（插桩实证），深度纹丝不动；等工作时长协议下全部构型比
值 0.100、GR 22.8 dB，无块长/采样率依赖。量化已回滚
（f688efdd）：无缺陷可修，附加延迟与复杂度无收益。

现行协议：每构型处理等量**工作样本**（≈81920，按设备率与块
长折算块数），断言全部构型同达全深度、且 192k 与 48k 深度相
对差 <30%（R-ENG6 验收口径）。场景与
smoke_mc_comp_binaural_rate 同族：仅 gain6=-0.9、阈值 -40、
比率 4、13.6 kHz 正弦 0.5（CWT 曲线 ×0.25 采样使 3400 结在
13.6k 起作用；STFT 路径按真实频率采样、13.6k 超最高结，本场
景不适用 tfres=0）。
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


WORK_SAMPLES = 81920   # 每构型的工作域样本数（收敛后稳态）


def depth(sr, block):
    # 等工作时长：设备样本数 = 工作样本 × 设备率/工作率(48k)
    nblocks = max(20, int(WORK_SAMPLES * sr / 48000.0 / block + 0.5))
    po, _ = run(sr, block, False, nblocks)
    pn, gr = run(sr, block, True, nblocks)
    return (pn / po if po else 1.0), gr


results = {}
for sr, block in [(48000.0, 512), (48000.0, 256), (48000.0, 128),
                  (48000.0, 64), (96000.0, 512), (192000.0, 512),
                  (192000.0, 2048)]:
    r, gr = depth(sr, block)
    results[(sr, block)] = r
    print("      %gk/%d: ratio %.3f gr %.2f" % (sr / 1000, block, r, gr))
    check("%gk 块 %d 全深度（等工作时长）" % (sr / 1000, block),
          r < 0.13 and gr > 20.0)

rel = abs(results[(192000.0, 512)] - results[(48000.0, 512)]) / \
    results[(48000.0, 512)]
check("192k 与 48k 深度相对差 <30%（R-ENG6 验收）", rel < 0.30,
      "rel=%.3f" % rel)

print("smoke_comp_workblock_depth: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
