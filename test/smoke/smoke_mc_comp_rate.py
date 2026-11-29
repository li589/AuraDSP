#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_mc_comp_rate.py — 离散 MC 下 comp 频段表工作率一致性（ENG-1 / C-04 残留）。

背景：离散多声道链的 comp_process_mc 在**设备采样率**上逐声道直跑
FFTCompander，但 CompressorCommit 一律以 jdsp->fs（ASRC 工作率，恒
48000）构建频段表（FFTCompanderInit / CompressorApplyParamTail /
CompressorApplyCurve 三处）：设备率 96k/192k 时整张频段图按率比错位
（96k 恰好 2 倍、192k 恰好 4 倍）。eq/arbmag 已在 a879ed8c 改用设备率，
comp 是同批 C-04 唯一未落地的残留。

探针实测（2026-11-30，仅 gain6=-0.9、其余 0，扫频取稳态峰值）：
  - 48k：作用中心在信号 13600 Hz（峰值 0.097），10200/17000 为肩部；
    立体声路径同率下图谱完全一致——结频 3400 的 ×4 落点是 legacy
    compander 曲线轴的既有约定（ApplyCurve 以 i*fs/fftLen*0.25 查表），
    两路径共有，不在本项范围；本项只钉**率一致性**。
  - 96k（修复前）：整图上移 2 倍——13600 只剩裙边 0.465，作用中心移到
    27200（0.097）。这就是本项要消灭的错位。

断言：同一场景（8ch 离散、仅 FL 选中、仅 gain6=-0.9、13600 Hz 热正弦）
在 48k / 96k / 192k 三档设备率下压缩量一致：
  - 48k 对照组真实压缩（峰值 < 0.35）且未被压没（> 0.02）；
  - 96k、192k 组同样真实压缩，且与 48k 相对差 < 30%。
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
FREQ = 13600.0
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
    """8ch 离散、FL 单声道、仅 gain6(结频 3400)=-0.9，喂 13600Hz/0.5
    正弦（48k 下该段的实测作用中心），返回稳态后 FL 峰值。"""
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

    total = BLOCK * CH
    inbuf = (ctypes.c_float * total)()
    outbuf = (ctypes.c_float * total)()
    peak = 0.0
    blocks = 120
    for b in range(blocks):
        for i in range(BLOCK):
            t = (b * BLOCK + i) / sr
            inbuf[i * CH] = 0.5 * math.sin(2.0 * math.pi * FREQ * t)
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
check("48k 对照组真实压缩（峰值 < 0.35）", p48 < 0.35, "peak48=%.4f" % p48)
check("48k 对照组未被压没（峰值 > 0.02）", p48 > 0.02, "peak48=%.4f" % p48)

for sr, tag in ((96000.0, "96k"), (192000.0, "192k")):
    p = run_case(sr)
    check("%s 组同样真实压缩（峰值 < 0.35）" % tag, p < 0.35,
          "peak%s=%.4f" % (tag, p))
    rel = abs(p - p48) / p48 if p48 > 0 else 1.0
    check("%s 与 48k 压缩量一致（相对差 < 30%%）" % tag, rel < 0.30,
          "peak48=%.4f peak%s=%.4f rel=%.3f" % (p48, tag, p, rel))

print("smoke_mc_comp_rate: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
