#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_mc_comp_dual_table.py — ENG-02 双表预置（2026-12-22，P-123）。

纯 process 宿主场景：96k 设备 / 48k 工作率，8ch 矩阵模式开 comp
（仅 gain6=-0.9，结频 3400Hz）。参数设置完成后**不再调用任何控制
入口**（set/get/viz 皆无，drain 永不跑）：
  1. 纯立体声块走矩阵（工作率集消费）；
  2. 真多声道块触发粘滞翻转，RT 当块改走离散链在设备率消费——
     双表下频段表已按设备率预置，3400Hz 稳态峰值应真实压缩
     （<0.35，与 smoke_mc_comp_rate 的 96k 离散口径一致）；
     旧单表实现此处表停在 48k、作用中心错位 2×，峰值≈0.5 直通。
48k 同率短路 sanity：同场景峰值同样真实压缩（别名集不破消费）。
"""
import ctypes
import math
import os
import sys

_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()
BLOCK = 512
CH = 8
FREQ = 3400.0
FAIL = []


def check(cond, name, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


if not os.path.exists(DLL):
    print("SKIP（auradsp_engine 不存在：%s）" % DLL)
    sys.exit(2)

dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [ctypes.c_void_p,
                                ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]


def run_flip(sr):
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h

    def set_i(pid, v):
        x = ctypes.c_int32(v)
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(x), 4)

    def set_f(pid, v):
        x = ctypes.c_float(v)
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(x), 4)

    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 0) == 0   # 矩阵模式
    set_i("limiter.enable", 0)
    set_i("comp.enable", 1)
    set_i("comp.autogain", 0)
    set_i("comp.granularity", 2)
    set_i("comp.tfresolution", 1)
    set_i("comp.channels", 0x01)            # 仅 FL
    for n in range(1, 8):
        set_f("comp.gain%d" % n, -0.9 if n == 6 else 0.0)

    inbuf = (ctypes.c_float * (BLOCK * CH))()
    outbuf = (ctypes.c_float * (BLOCK * CH))()
    phase = 0.0

    def block(true_mc):
        nonlocal phase
        for i in range(BLOCK):
            v = 0.5 * math.sin(phase)
            phase += 2.0 * math.pi * FREQ / sr
            for c in range(CH):
                inbuf[i * CH + c] = 0.0
            inbuf[i * CH] = v
            inbuf[i * CH + 1] = v
            if true_mc:
                inbuf[i * CH + 4] = 0.1 * v   # SL 有源 → 粘滞翻转
        dll.auradsp_process(h, inbuf, outbuf, BLOCK)
        return max(abs(outbuf[i * CH]) for i in range(BLOCK))

    for _ in range(40):
        block(False)          # 矩阵立体声（工作率集）
    peak = 0.0
    for b in range(120):      # 翻转后纯 process，零控制调用
        p = block(True)
        if b >= 100:
            peak = max(peak, p)
    dll.auradsp_destroy(h)
    return peak


peak96 = run_flip(96000.0)
check(0.02 < peak96 < 0.35,
      "96k 纯process宿主翻转后设备率表当块生效（真实压缩）",
      f"peak={peak96:.4f}")
peak48 = run_flip(48000.0)
check(0.02 < peak48 < 0.35,
      "48k 同率短路别名集消费正常",
      f"peak={peak48:.4f}")

print("smoke_mc_comp_dual_table: " + ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
