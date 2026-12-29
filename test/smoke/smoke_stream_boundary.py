#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_stream_boundary.py — ENG-03 流边界清理（第三轮 owner 裁定口径）。

第三轮 owner 裁定（2026-12-29）撤销 L-9 内容粘滞自动离散：矩阵模式恒
走矩阵上混，真多声道块不再把后续纯立体声块锁死为离散链。auradsp_stream_boundary
仍保留导出与符号契约，负责清 upmix_hold（新流不继承旧流门控保持窗）。

场景：
  1. 8ch 矩阵 + fill=1：真多声道块后纯立体声块仍按矩阵上混（无粘滞）；
     stream_boundary 返回 OK，随后仍上混；
  2. fill=0：有源块后保持窗内环绕回填；stream_boundary 清保持窗，
     下一静音块不再回填；
  3. 空句柄返回 E_PARAM（非 0）。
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


def run_block(h, ch, active, silence=False):
    src = (ctypes.c_float * (F * ch))()
    dst = (ctypes.c_float * (F * ch))()
    if not silence:
        for i in range(F):
            v = 0.25 * math.sin(2 * math.pi * 440.0 * i / 48000.0)
            for c in range(ch):
                src[i * ch + c] = v if c in active else 0.0
    lib.auradsp_process(h, src, dst, F)
    return dst


def fill_rms(dst, ch, chans):
    return math.sqrt(sum(dst[i * ch + c] ** 2
                         for i in range(F) for c in chans) / (F * len(chans)))


def new_matrix(ch, fill):
    h = ctypes.c_void_p(lib.auradsp_create(ctypes.c_float(48000.0), 2048))
    assert h
    set_i32(h, "channels.count", ch)
    set_i32(h, "channels.mode", 0)
    set_i32(h, "channels.upmix_fill", fill)
    return h


# --- 1. 矩阵模式恒上混：真多声道块不锁死后续立体声块 ---
h = new_matrix(8, 1)
run_block(h, 8, {0, 1, 4, 5})            # 真多声道块（矩阵上混）
d = run_block(h, 8, {0, 1})              # 纯立体声块
r = fill_rms(d, 8, (2, 4, 5, 6, 7))
check(r > 1e-3, "真多声道块后纯立体声仍按矩阵上混（无粘滞）", f"rms={r:.2e}")
check(lib.auradsp_stream_boundary(h) == 0, "stream_boundary 返回 OK")
d = run_block(h, 8, {0, 1})
r = fill_rms(d, 8, (2, 4, 5, 6, 7))
check(r > 1e-3, "boundary 后纯立体声继续矩阵上混（填充能量）", f"rms={r:.2e}")
lib.auradsp_destroy(h)

# --- 2. fill=0：stream_boundary 清 upmix_hold 保持窗 ---
h = new_matrix(8, 0)
run_block(h, 8, {0, 1, 4})               # SL 有源，置 250ms 保持窗
d = run_block(h, 8, {0, 1})              # 立体声块：保持窗内 SL 仍回填
r = fill_rms(d, 8, (4,))
check(r > 1e-4, "fill=0 保持窗内环绕仍回填（对照组）", f"rms={r:.2e}")
check(lib.auradsp_stream_boundary(h) == 0, "stream_boundary 再次返回 OK")
d = run_block(h, 8, {0, 1})
r = fill_rms(d, 8, (2, 4, 5, 6, 7))
check(r < 1e-6, "boundary 清保持窗后立体声块不回填", f"rms={r:.2e}")
lib.auradsp_destroy(h)

check(lib.auradsp_stream_boundary(None) != 0, "空句柄返回错误")

print("smoke_stream_boundary: " + ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
