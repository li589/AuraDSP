#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_oversample_latency.py — R-M03：过采样级 21 样本延迟上报互证。

激励器（exciter）与心理声学低音（basspsycho）在过采样开启时走
HalfbandOversampler2x：半带 FIR 群延迟 21 样本（输入域），干声被
同长度延迟对齐，故整级附加延迟恰为 21 样本。两级都在 ASRC 之外
处理**设备率**样本，换算必须按设备采样率。compute_latency 此前
完全不计这两项，开着过采样时上报值偏小 21 样本（48k 下 0.4375ms）。

本测试在 44.1k/48k/96k/192k 下互证三件事：
  [A] 上报：开级 + 开过采样 → get_latency_ms 增量 == 21 帧（设备率
      换算，容差 1 样本）；级关 / 过采样关 / 量为 0（处理函数零量
      早退、恒等直通）→ 增量为 0，不得重复计费；
  [B] 实测：冲激首达（|out|>0.2 首样本）相对同配置基线的位移
      == 21 样本（容差 1）；与上报增量互证（差 ≤ 1 样本）；
  [C] 两级同开：增量叠加为 42 帧。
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
dll.auradsp_get_latency_ms.restype = ctypes.c_double
dll.auradsp_get_latency_ms.argtypes = [ctypes.c_void_p]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]

BLOCK = 512
K_LAT = 21  # HalfbandOversampler2x::kLatencySamples


def open_engine(sr):
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr
    si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
    sf = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_float(v)), 4)
    si("comp.enable", 0)
    si("limiter.enable", 0)
    si("reverb.preset", -1)
    si("bass.enable", 0)
    si("exciter.enable", 0)
    return h, si, sf


def impulse_arrival(h, sr):
    """冲激首达样本下标（立体声 ch0，阈值 0.2）；无则返回 -1。"""
    total = BLOCK * 2
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    pos = -1
    for b in range(6):
        for i in range(total):
            ib[i] = 0.0
        if b == 0:
            ib[0] = 0.9
            ib[1] = 0.9
        dll.auradsp_process(h, ib, ob, BLOCK)
        if pos < 0:
            for i in range(BLOCK):
                if abs(ob[i * 2]) > 0.2:
                    pos = b * BLOCK + i
                    break
    return pos


def frames_of_ms(ms, sr):
    return ms * sr / 1000.0


for sr in (44100, 48000, 96000, 192000):
    tag = "%gk" % (sr / 1000.0)
    # ---- 基线 ----
    h, si, sf = open_engine(sr)
    base_ms = dll.auradsp_get_latency_ms(h)
    base_pos = impulse_arrival(h, sr)
    dll.auradsp_destroy(h)
    check("%s 基线冲激首达有限" % tag, base_pos >= 0, "pos=%d" % base_pos)

    # ---- 激励器 ----
    h, si, sf = open_engine(sr)
    si("exciter.enable", 1)
    sf("exciter.amount", 0.5)
    si("exciter.oversample", 1)
    ms = dll.auradsp_get_latency_ms(h) - base_ms
    pos = impulse_arrival(h, sr)
    dll.auradsp_destroy(h)
    check("%s 激励器 OS 上报增量 == 21 帧" % tag,
          abs(frames_of_ms(ms, sr) - K_LAT) <= 1.0,
          "got %.2f frames (%.4f ms)" % (frames_of_ms(ms, sr), ms))
    check("%s 激励器 OS 实测位移 == 21" % tag,
          abs((pos - base_pos) - K_LAT) <= 1,
          "arrival %d vs base %d" % (pos, base_pos))
    check("%s 激励器上报与实测互证（差 <= 1 样本）" % tag,
          abs(frames_of_ms(ms, sr) - (pos - base_pos)) <= 1.0)

    # ---- 激励器：过采样关 → 不计费、无位移 ----
    h, si, sf = open_engine(sr)
    si("exciter.enable", 1)
    sf("exciter.amount", 0.5)
    si("exciter.oversample", 0)
    ms = dll.auradsp_get_latency_ms(h) - base_ms
    pos = impulse_arrival(h, sr)
    dll.auradsp_destroy(h)
    check("%s 激励器无 OS 不计费" % tag, abs(frames_of_ms(ms, sr)) <= 1.0,
          "got %.2f frames" % frames_of_ms(ms, sr))
    check("%s 激励器无 OS 无位移" % tag, abs(pos - base_pos) <= 1,
          "arrival %d vs base %d" % (pos, base_pos))

    # ---- 激励器：量为 0（早退直通）→ 不计费 ----
    h, si, sf = open_engine(sr)
    si("exciter.enable", 1)
    sf("exciter.amount", 0.0)
    si("exciter.oversample", 1)
    ms = dll.auradsp_get_latency_ms(h) - base_ms
    dll.auradsp_destroy(h)
    check("%s 激励器量 0 不计费" % tag, abs(frames_of_ms(ms, sr)) <= 1.0,
          "got %.2f frames" % frames_of_ms(ms, sr))

    # ---- 心理声学低音 ----
    h, si, sf = open_engine(sr)
    si("bass.enable", 1)
    sf("bass.harmonics", 0.5)
    sf("bass.harmonicblend", 0.5)
    si("bass.oversample", 1)
    ms = dll.auradsp_get_latency_ms(h) - base_ms
    pos = impulse_arrival(h, sr)
    dll.auradsp_destroy(h)
    check("%s psycho OS 上报增量 == 21 帧" % tag,
          abs(frames_of_ms(ms, sr) - K_LAT) <= 1.0,
          "got %.2f frames (%.4f ms)" % (frames_of_ms(ms, sr), ms))
    check("%s psycho OS 实测位移 == 21" % tag,
          abs((pos - base_pos) - K_LAT) <= 1,
          "arrival %d vs base %d" % (pos, base_pos))

    # ---- psycho：谐波量 0 → 不计费 ----
    h, si, sf = open_engine(sr)
    si("bass.enable", 1)
    sf("bass.harmonics", 0.0)
    sf("bass.harmonicblend", 0.5)
    si("bass.oversample", 1)
    ms = dll.auradsp_get_latency_ms(h) - base_ms
    dll.auradsp_destroy(h)
    check("%s psycho 量 0 不计费" % tag, abs(frames_of_ms(ms, sr)) <= 1.0,
          "got %.2f frames" % frames_of_ms(ms, sr))

    # ---- 两级同开：叠加 42 帧 ----
    h, si, sf = open_engine(sr)
    si("exciter.enable", 1)
    sf("exciter.amount", 0.5)
    si("exciter.oversample", 1)
    si("bass.enable", 1)
    sf("bass.harmonics", 0.5)
    sf("bass.harmonicblend", 0.5)
    si("bass.oversample", 1)
    ms = dll.auradsp_get_latency_ms(h) - base_ms
    pos = impulse_arrival(h, sr)
    dll.auradsp_destroy(h)
    check("%s 两级同开上报 == 42 帧" % tag,
          abs(frames_of_ms(ms, sr) - 2 * K_LAT) <= 1.0,
          "got %.2f frames" % frames_of_ms(ms, sr))
    check("%s 两级同开实测位移 == 42" % tag,
          abs((pos - base_pos) - 2 * K_LAT) <= 1,
          "arrival %d vs base %d" % (pos, base_pos))

print("smoke_oversample_latency: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
