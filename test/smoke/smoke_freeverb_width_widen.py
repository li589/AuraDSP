#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_freeverb_width_widen.py — 立体声 vendor 路径 freeverb.width>1 真加宽（ENG-2）。

背景：freeverb.width 语义域 [0.2, 2.0]，MC FDN 路径全域兑现；立体声
vendor（Progenitor2）路径的 width 域只有 0..1，>1 此前饱和 1.0、仅
erefwidth 部分补偿。用户 2026-11-30 裁定立体声也要真加宽。

实现（P-071）：vendor 仍按 width=1.0 渲染，stage_reverb 在 ReverbProcess
前后对 tmpBuffer 做进场快照，差值（混响贡献量）的 M/S 侧分量按真实
width 放大后写回——与 MC 路径「只加宽湿声」语义一致；width<=1 不启用，
既有音色逐样本不变。

探针：双声道矩阵模式、自定义混响（preset=-2）、wet=1/dry=0，喂单声道
（L=R）确定性噪声突发后静音，量晚期尾音的 side/mid 能量：
  - width=1.0 对照组尾音真实存在（mid 能量 > 阈值）；
  - width=2.0 的 side 能量应约为对照 4 倍（侧分量 ×2），断言 > 2.2 倍；
  - mid 能量两组基本一致（[0.6, 1.6]），证明只动侧分量。
"""
import ctypes
import os
import sys

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()

BLOCK = 512
FAIL = []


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


def tail_energies(width):
    """返回 (mid_energy, side_energy)：晚期尾音段的 M/S 能量。"""
    h = dll.auradsp_create(ctypes.c_float(48000), BLOCK)
    assert h, "engine create failed"

    def set_i(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)

    assert set_i("channels.count", 2) == 0
    assert set_i("channels.mode", 0) == 0  # 矩阵 → vendor 立体声路径
    set_i("limiter.enable", 0)
    assert set_i("reverb.preset", -2) == 0  # 自定义
    set_f("freeverb.decay", 0.85)
    set_f("freeverb.damp", 0.1)
    set_f("freeverb.wet", 1.0)
    set_f("freeverb.dry", 0.0)
    set_f("freeverb.roomsize", 1.2)
    set_f("freeverb.width", width)

    inbuf = (ctypes.c_float * (BLOCK * 2))()
    outbuf = (ctypes.c_float * (BLOCK * 2))()

    def block(samples):
        for i, s in enumerate(samples):
            inbuf[i * 2] = s
            inbuf[i * 2 + 1] = s
        dll.auradsp_process(h, inbuf, outbuf, BLOCK)
        return [(outbuf[i * 2], outbuf[i * 2 + 1]) for i in range(BLOCK)]

    silence = [0.0] * BLOCK
    for _ in range(10):  # 预热：让混响状态与参数应用稳定
        block(silence)
    # 确定性伪随机单声道突发（LCG），幅度 0.5
    state = 0x12345678
    burst = []
    for _ in range(BLOCK):
        state = (state * 1103515245 + 12345) & 0x7FFFFFFF
        burst.append(((state / 0x7FFFFFFF) - 0.5) * 1.0)
    for _ in range(12):
        block(burst)
    mid_e = 0.0
    side_e = 0.0
    for b in range(220):
        out = block(silence)
        if b >= 120:  # 晚期尾音：输入早已结束，只剩混响贡献
            for l, r in out:
                mid = (l + r) * 0.5
                side = (l - r) * 0.5
                mid_e += mid * mid
                side_e += side * side
    dll.auradsp_destroy(h)
    return mid_e, side_e


m1, s1 = tail_energies(1.0)
m2, s2 = tail_energies(2.0)
print("width=1.0: mid=%.6g side=%.6g" % (m1, s1))
print("width=2.0: mid=%.6g side=%.6g" % (m2, s2))

check("对照组尾音真实存在（mid 能量 > 1e-6）", m1 > 1e-6, "mid=%g" % m1)
check("width=2 side 能量显著放大（>2.2 倍，期望约 4 倍）",
      s1 > 0 and s2 / s1 > 2.2, "ratio=%.3f" % (s2 / s1 if s1 else -1))
check("width=2 mid 能量基本不变（[0.6, 1.6]）",
      m1 > 0 and 0.6 < m2 / m1 < 1.6, "ratio=%.3f" % (m2 / m1 if m1 else -1))

print("smoke_freeverb_width_widen: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
