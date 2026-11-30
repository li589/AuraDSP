#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_mc_comp_binaural_rate.py — 双耳 + 离散 MC 下 comp 判率契约（R-C04-A）。

定罪与修复（2026-12-01，R-C04-A）：
  - 初判曾以为双耳只改混响归属——错。auradsp_process 的顶层派发在
    spatial.binaural && spatial.enable && 声道数>=4 时（与
    channels.mode 无关）把全流折成双耳立体声对、复用完整立体声链
    （其余声道置零），comp 随之在 jdsp.fs 工作率（ASRC）消费，而非
    comp_process_mc 的设备率。ENG-1 的建表率只按 pending_mode 判
    读，离散+双耳时按设备率建表、按工作率消费：96k 实测压缩深度
    由 ~0.08 塌到 0.2781（48k 因两率相同无感，属同类错位）。
  - 修复：apply_comp 的判率改为有效消费路径（pending_mode 离散
    且未双耳折叠才用设备率），hook_spatial_enable/binaural 在折叠
    状态变化时重提交 comp，使表率不依赖下一次 comp 调参收敛。
  - 本 smoke 钉住修复后契约：与 smoke_mc_comp_rate 同场景（8ch 离
    散、仅 FL、仅 gain6=-0.9、13600 Hz 热正弦）叠加 spatial.enable
    + spatial.binaural，48k/96k/192k 落点断言与无双耳时一致。
  - 另加一条顺序用例（96k）：先在矩阵模式提交 comp 参数（表按
    jdsp->fs 建），再切离散 + 双耳且不再触碰任何 comp 参数，稳态
    落点必须仍然正确——钉「几何切换后表率自动收敛、无首块起持续
    旁路」：若引擎不重提交，表停在工作率，13600 只剩裙边。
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


def _setters(h):
    def set_i(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)

    return set_i, set_f


def _comp_params(set_i, set_f):
    set_i("limiter.enable", 0)
    set_i("comp.enable", 1)
    set_i("comp.autogain", 0)
    set_i("comp.granularity", 2)
    set_i("comp.tfresolution", 1)
    set_i("comp.channels", 0x01)  # 仅 FL
    for n in range(1, 8):
        set_f("comp.gain%d" % n, -0.9 if n == 6 else 0.0)


def _measure(h, sr, blocks=120):
    total = BLOCK * CH
    inbuf = (ctypes.c_float * total)()
    outbuf = (ctypes.c_float * total)()
    peak = 0.0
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
    return peak


def run_binaural(sr):
    """几何 → 双耳 → comp 参数（宿主常规顺序）。"""
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr
    set_i, set_f = _setters(h)
    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 1) == 0  # 离散
    set_i("spatial.enable", 1)
    set_i("spatial.binaural", 1)
    _comp_params(set_i, set_f)
    peak = _measure(h, sr)
    dll.auradsp_destroy(h)
    return peak


def run_reversed_order(sr):
    """comp 参数（矩阵模式下提交）→ 切离散 + 双耳，不再触碰 comp。"""
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr
    set_i, set_f = _setters(h)
    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 0) == 0  # 先矩阵：表按工作率建
    _comp_params(set_i, set_f)
    _measure(h, sr, blocks=10)  # 让矩阵模式表真正生效一程
    assert set_i("channels.mode", 1) == 0  # 再切离散
    set_i("spatial.enable", 1)
    set_i("spatial.binaural", 1)
    peak = _measure(h, sr)
    dll.auradsp_destroy(h)
    return peak


p48 = run_binaural(48000.0)
check("双耳 48k 对照组真实压缩（峰值 < 0.35）", p48 < 0.35, "peak48=%.4f" % p48)
check("双耳 48k 对照组未被压没（峰值 > 0.02）", p48 > 0.02, "peak48=%.4f" % p48)

p96 = run_binaural(96000.0)
check("双耳 96k 组同样真实压缩（峰值 < 0.35）", p96 < 0.35, "peak96=%.4f" % p96)
rel96 = abs(p96 - p48) / p48 if p48 > 0 else 1.0
check("双耳 96k 与 48k 压缩量一致（相对差 < 30%）", rel96 < 0.30,
      "peak48=%.4f peak96=%.4f rel=%.3f" % (p48, p96, rel96))

p192 = run_binaural(192000.0)
check("双耳 192k 组落点回归（峰值 < 0.20）", p192 < 0.20, "peak192=%.4f" % p192)
check("双耳 192k 组未被压没（峰值 > 0.02）", p192 > 0.02, "peak192=%.4f" % p192)

prev = run_reversed_order(96000.0)
check("逆序 96k：几何切换后表率收敛（峰值 < 0.35）", prev < 0.35,
      "peakRev=%.4f" % prev)
relrev = abs(prev - p96) / p96 if p96 > 0 else 1.0
check("逆序 96k 与常规顺序一致（相对差 < 30%）", relrev < 0.30,
      "peak96=%.4f peakRev=%.4f rel=%.3f" % (p96, prev, relrev))

print("smoke_mc_comp_binaural_rate: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
