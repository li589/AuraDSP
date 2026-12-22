#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_stream_boundary.py — ENG-03 流边界清粘滞（2026-12-22）。

场景（8ch 矩阵模式 + upmix_fill=1）：
  1. 真多声道块（环绕有源）→ 粘滞置位走离散链；
  2. 随后纯立体声块：粘滞未清时环绕恒 0（上混失效，对照组）；
  3. auradsp_stream_boundary 后纯立体声块：矩阵上混恢复，
     C/SL/SR/BL/BR 有填充能量；
  4. 几何兜底：粘滞后改 channels.count（拓扑重置）同样清粘滞；
  5. 空句柄返回 E_PARAM（非 0）。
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
F = 512
FAIL = []


def check(cond, name, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


if not os.path.exists(DLL):
    print("SKIP（auradsp_engine 不存在：%s）" % DLL)
    sys.exit(2)

lib = ctypes.CDLL(DLL)
lib.auradsp_create.restype = ctypes.c_void_p
lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
lib.auradsp_process.argtypes = [ctypes.c_void_p,
                                ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
lib.auradsp_set_param.restype = ctypes.c_int
lib.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
lib.auradsp_destroy.argtypes = [ctypes.c_void_p]
if not hasattr(lib, "auradsp_stream_boundary"):
    print("FAIL  引擎缺 auradsp_stream_boundary 导出")
    sys.exit(1)
lib.auradsp_stream_boundary.restype = ctypes.c_int
lib.auradsp_stream_boundary.argtypes = [ctypes.c_void_p]


def set_i32(h, pid, v):
    x = ctypes.c_int32(v)
    return lib.auradsp_set_param(h, pid.encode(), ctypes.byref(x), 4)


def run_block(h, ch, active):
    src = (ctypes.c_float * (F * ch))()
    dst = (ctypes.c_float * (F * ch))()
    for i in range(F):
        v = 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
        for c in range(ch):
            src[i * ch + c] = v if c in active else 0.0
    lib.auradsp_process(h, src, dst, F)
    return dst


def fill_rms(dst, ch, chans):
    return math.sqrt(sum(dst[i * ch + c] ** 2
                         for i in range(F) for c in chans) / (F * len(chans)))


def new_matrix(ch):
    h = ctypes.c_void_p(lib.auradsp_create(ctypes.c_float(48000.0), 2048))
    assert h
    set_i32(h, "channels.count", ch)
    set_i32(h, "channels.mode", 0)
    set_i32(h, "channels.upmix_fill", 1)
    return h


# --- 主场景：粘滞 → 对照（环绕 0）→ boundary → 上混恢复 ---
h = new_matrix(8)
run_block(h, 8, {0, 1, 4, 5})            # 真多声道：粘滞置位
d = run_block(h, 8, {0, 1})              # 纯立体声：粘滞恒离散
r = fill_rms(d, 8, (2, 4, 5, 6, 7))
check(r < 1e-6, "粘滞未清时立体声块环绕恒 0（对照组）", f"rms={r:.2e}")
check(lib.auradsp_stream_boundary(h) == 0, "stream_boundary 返回 OK")
d = run_block(h, 8, {0, 1})              # 新流立体声：矩阵上混
r = fill_rms(d, 8, (2, 4, 5, 6, 7))
check(r > 1e-3, "boundary 后上混恢复（填充能量）", f"rms={r:.2e}")
# 新流再来真多声道仍应重新粘滞
run_block(h, 8, {0, 1, 4, 5})
d = run_block(h, 8, {0, 1})
r = fill_rms(d, 8, (2, 4, 5, 6, 7))
check(r < 1e-6, "boundary 后真多声道可重新粘滞", f"rms={r:.2e}")
lib.auradsp_destroy(h)

# --- 几何兜底：拓扑重置清粘滞 ---
h = new_matrix(8)
run_block(h, 8, {0, 1, 4, 5})
set_i32(h, "channels.count", 6)
d = run_block(h, 6, {0, 1})
r = fill_rms(d, 6, (2, 4, 5))
check(r > 1e-3, "几何变化（拓扑重置）清粘滞，上混恢复", f"rms={r:.2e}")
lib.auradsp_destroy(h)

check(lib.auradsp_stream_boundary(None) != 0, "空句柄返回错误")

print("smoke_stream_boundary: " + ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
