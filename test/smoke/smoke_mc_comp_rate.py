#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_mc_comp_rate.py — 离散 MC 下 comp 频点工作率一致性（ENG-1 / C-04 残留）。

背景：离散多声道链的 comp_process_mc 在**设备采样率**上逐声道直跑
FFTCompander，但 CompressorCommit 曾一律以 jdsp->fs（ASRC 工作率
44.1k/48k）构建频段表：设备率 96k/192k 时，3400 Hz 的信号会被分析到
表里 ~6800 Hz 的位置，频段增益整体错位 2-4 倍。eq/arbmag 已在
a879ed8c 改用设备率，comp 是同批 C-04 唯一未落地的残留。

断言：同一场景（8ch 离散、仅 FL 选中、仅 3400 Hz 段增益 -0.9、
3400 Hz 热正弦）下——
  - 48k 对照组：3400 Hz 段被真实压缩（峰值显著低于直通 0.5）；
  - 96k 组：压缩量与 48k 对照一致（相对差 < 30%），而非因频点错位
    只剩零头压缩。
"""
import ctypes
import math
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = os.environ.get("AURADSP_DLL", os.path.join(
    ROOT, "core", "desktop", "windows", "out", "Release", "auradsp_engine.dll"))

BLOCK = 512
CH = 8
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


if not os.path.exists(DLL):
    print("SKIP（auradsp_engine.dll 不存在：%s）" % DLL)
    sys.exit(0)

dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]


def i32(v):
    return ctypes.c_int32(v)


def f32(v):
    return ctypes.c_float(v)


def run_case(sr):
    """8ch 离散、FL 单声道、仅 gain6(3400Hz)=-0.9，喂 3400Hz/0.5 正弦，
    返回稳态后 FL 峰值。"""
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr

    def set_i(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)

    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 1) == 0  # 离散
    set_i("limiter.enable", 0)
    set_i("comp.enable", 1)
    set_i("comp.autogain", 0)
    set_i("comp.granularity", 2)
    set_i("comp.tfresolution", 1)
    set_i("comp.channels", 0x01)  # 仅 FL
    for n in range(1, 8):
        set_f("comp.gain%d" % n, -0.9 if n == 6 else 0.0)

    freq = 3400.0
    total = BLOCK * CH
    inbuf = (ctypes.c_float * total)()
    outbuf = (ctypes.c_float * total)()
    peak = 0.0
    blocks = 120
    for b in range(blocks):
        for i in range(BLOCK):
            t = (b * BLOCK + i) / sr
            inbuf[i * CH] = 0.5 * math.sin(2.0 * math.pi * freq * t)
            for c in range(1, CH):
                inbuf[i * CH + c] = 0.0
        dll.auradsp_process(h, inbuf, outbuf, BLOCK)
        if b >= blocks - 20:  # 稳态尾段取峰值
            for i in range(BLOCK):
                v = abs(outbuf[i * CH])
                if v > peak:
                    peak = v
    dll.auradsp_destroy(h)
    return peak


p48 = run_case(48000.0)
check("48k 对照组 3400Hz 段真实压缩（峰值 < 0.35）", p48 < 0.35,
      "peak48=%.4f" % p48)
check("48k 对照组未被压没（峰值 > 0.02）", p48 > 0.02, "peak48=%.4f" % p48)

p96 = run_case(96000.0)
check("96k 组同样真实压缩（峰值 < 0.35）", p96 < 0.35, "peak96=%.4f" % p96)
rel = abs(p96 - p48) / p48 if p48 > 0 else 1.0
check("96k 与 48k 压缩量一致（相对差 < 30%）", rel < 0.30,
      "peak48=%.4f peak96=%.4f rel=%.3f" % (p48, p96, rel))

print("smoke_mc_comp_rate: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
