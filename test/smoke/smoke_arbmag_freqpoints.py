#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_arbmag_freqpoints.py — ArbMag 高采频点探针（R-C04-B）。

契约：GraphicEQ 节点频率（UI 显示频率）必须在引擎里落在同一物理
频率上——节点设计率、卷积工作率与显示频率三者一致，与设备采样率
（44.1k/48k/96k/192k）、处理路径（立体声链 / 离散 MC 池）与块长
无关。

方法：曲线 GraphicEQ: 100 0; 1000 +12; 10000 0，在对数网格上逐频
测稳态增益（RMS 比），断言：
  - 增益峰值频率 == 1000 Hz（网格分辨率内不许偏移）；
  - 1000 Hz 处增益与设计 +12 dB 的幅度误差 <= 0.5 dB；
  - 峰值对两侧裙边（250/4000 Hz）至少高 4 dB（峰形真实存在）；
  - 全程输出有限（无 NaN/Inf）；
  - 块长 256/512/1024 不移动频点（48k 离散复测）。
延迟记录：离散路径冲激首达差（arbmag 开 - 关），四率实测均为
0 样本（分块卷积首段直达）；断言 < 1 块并打印实测值存档。
"""
import ctypes
import math
import os
import sys

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()

FAIL = []
CURVE = "GraphicEQ: 100 0.0; 1000 12.0; 10000 0.0"
FREQS = [250, 354, 500, 707, 850, 1000, 1189, 1414, 2000, 4000]


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


if not os.path.exists(DLL):
    print("SKIP（auradsp_engine.dll 不存在：%s）" % DLL)
    sys.exit(2)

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


def _open(sr, mode, block):
    h = dll.auradsp_create(ctypes.c_float(sr), block)
    assert h, "engine create failed @%s" % sr
    set_i = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(i32(v)), 4)
    set_f = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(f32(v)), 4)
    if mode == 1:
        set_i("channels.count", 8)
        set_i("channels.mode", 1)
    set_i("limiter.enable", 0)
    bs = CURVE.encode()
    assert dll.auradsp_set_param(h, b"arbmag.string", bs, len(bs)) == 0
    set_i("arbmag.autogain", 0)
    set_f("arbmag.outgain", 0.0)
    set_i("arbmag.enable", 1)
    return h


def measure_gains(sr, mode, block):
    ch = 2 if mode == 0 else 8
    h = _open(sr, mode, block)
    gains = {}
    finite = True
    for f in FREQS:
        total = block * ch
        ib = (ctypes.c_float * total)()
        ob = (ctypes.c_float * total)()
        acc = 0.0
        cnt = 0
        blocks = 80
        for b in range(blocks):
            for i in range(block):
                t = (b * block + i) / sr
                v = 0.25 * math.sin(2.0 * math.pi * f * t)
                for c in range(ch):
                    ib[i * ch + c] = v
            dll.auradsp_process(h, ib, ob, block)
            if b >= blocks - 10:
                for i in range(block):
                    x = ob[i * ch]
                    if not math.isfinite(x):
                        finite = False
                    acc += x * x
                    cnt += 1
        rms = math.sqrt(acc / max(cnt, 1))
        gains[f] = (20.0 * math.log10(rms / (0.25 / math.sqrt(2.0)))
                    if rms > 0 else -999.0)
    dll.auradsp_destroy(h)
    return gains, finite


def impulse_delta(sr, block):
    """离散路径：arbmag 开/关的冲激首达位置差（样本）。"""
    def first_hit(arb_on):
        ch = 8
        h = dll.auradsp_create(ctypes.c_float(sr), block)
        assert h
        set_i = lambda p, v: dll.auradsp_set_param(
            h, p.encode(), ctypes.byref(i32(v)), 4)
        set_f = lambda p, v: dll.auradsp_set_param(
            h, p.encode(), ctypes.byref(f32(v)), 4)
        set_i("channels.count", 8)
        set_i("channels.mode", 1)
        set_i("limiter.enable", 0)
        if arb_on:
            bs = CURVE.encode()
            dll.auradsp_set_param(h, b"arbmag.string", bs, len(bs))
            set_i("arbmag.autogain", 0)
            set_f("arbmag.outgain", 0.0)
            set_i("arbmag.enable", 1)
        total = block * ch
        ib = (ctypes.c_float * total)()
        ob = (ctypes.c_float * total)()
        hit = -1
        for b in range(12):
            for i in range(total):
                ib[i] = 0.0
            if b == 2:
                ib[0] = 1.0
            dll.auradsp_process(h, ib, ob, block)
            if hit < 0:
                for i in range(block):
                    if abs(ob[i * ch]) > 1e-6:
                        hit = b * block + i
                        break
        dll.auradsp_destroy(h)
        return hit - 2 * block
    return first_hit(True) - first_hit(False)


for sr in (44100.0, 48000.0, 96000.0, 192000.0):
    for mode in (0, 1):
        gains, finite = measure_gains(sr, mode, 512)
        peak_f = max(gains, key=gains.get)
        tag = "%dk mode=%d" % (sr / 1000, mode)
        check("%s 频点峰值 == 1000 Hz" % tag, peak_f == 1000,
              "peak@%s gains=%s" % (peak_f, gains))
        check("%s 1000 Hz 幅度误差 <= 0.5 dB" % tag,
              abs(gains[1000] - 12.0) <= 0.5, "gain=%+.3f" % gains[1000])
        check("%s 峰形（对 250/4000 Hz 裙边 >= 4 dB）" % tag,
              gains[1000] - gains[250] >= 4.0 and
              gains[1000] - gains[4000] >= 4.0,
              "g250=%+.2f g4000=%+.2f" % (gains[250], gains[4000]))
        check("%s 输出全有限" % tag, finite)
    d = impulse_delta(sr, 512)
    print("INFO  %dk 离散 arbmag 附加延迟 = %d 样本" % (sr / 1000, d))
    check("%dk 离散 arbmag 附加延迟 < 1 块" % (sr / 1000), 0 <= d < 512,
          "delta=%d" % d)

for block in (256, 1024):
    gains, finite = measure_gains(48000.0, 1, block)
    peak_f = max(gains, key=gains.get)
    check("块长 %d 频点不移（peak == 1000）" % block, peak_f == 1000 and finite,
          "peak@%s" % peak_f)

print("smoke_arbmag_freqpoints: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
