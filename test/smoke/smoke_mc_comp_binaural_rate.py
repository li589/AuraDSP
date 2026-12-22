#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_mc_comp_binaural_rate.py — 双耳 + 离散 MC 下 comp 判率契约（R-C04-A）。

定罪与修复（2026-12-01，R-C04-A）：
  - 初判曾以为双耳只改混响归属——错。auradsp_process 的顶层派发在
    spatial.binaural && spatial.enable && 声道数>=4 时（与
    channels.mode 无关）把全流折成双耳立体声对、复用完整立体声链
    （其余声道置零），comp 随之在 jdsp.fs 工作率（ASRC）消费，而非
    comp_process_mc 的设备率。ENG-1 的建表率只按 pending_mode 判
    读，离散+双耳时按设备率建表、按工作率消费：96k 实测 comp 对折
    叠后信号零作用（ON/OFF 峰值比 1.000），48k 因两率相同无感。
  - 修复：apply_comp 的判率改为有效消费路径（pending_mode 离散
    且未双耳折叠才用设备率），hook_spatial_enable/binaural 在折叠
    状态变化时重提交 comp，使表率不依赖下一次 comp 调参收敛。
  - 测量口径：双耳折叠本身对 FL 有约 ×0.53 的混合增益，绝对峰值
    混杂折叠增益与压缩深度，故一律用同配置 comp OFF 峰值归一化
    （ratio = ON/OFF），ratio 即纯压缩深度。
  - 192k（2026-12-01 订正）：初版曾钉「192k 下 comp 不作用
    （ratio≈1.0）」并移交 R-ENG6——该读数是测量时长伪影：120 块
    在 192k 只有 15360 个工作样本，CWT 包络尚未收敛（见
    smoke_comp_workblock_depth 的订正说明）。以 720 块复测，
    192k 深度 0.420 与 48k 的 0.419 一致，折叠路径在 192k 完整
    工作；现按与 48k/96k 相同的真实压缩断言钉住。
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

BLOCK = 512
CH = 8
FREQ = 3400.0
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


def _open(sr):
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr
    set_i, set_f = _setters(h)
    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 1) == 0  # 离散
    set_i("spatial.enable", 1)
    set_i("spatial.binaural", 1)
    return h, set_i, set_f


def run_binaural(sr, comp_on, blocks=120):
    """几何 → 双耳 →（可选）comp 参数，返回 FL 稳态峰值。
    blocks 可调：高率下须按工作时长放大块数（收敛伪影，见头注）。"""
    h, set_i, set_f = _open(sr)
    set_i("limiter.enable", 0)
    if comp_on:
        _comp_params(set_i, set_f)
    else:
        set_i("comp.enable", 0)
    peak = _measure(h, sr, blocks=blocks)
    dll.auradsp_destroy(h)
    return peak


def run_reversed_order(sr, comp_on):
    """comp 参数（矩阵模式下提交）→ 切离散 + 双耳，不再触碰 comp。"""
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr
    set_i, set_f = _setters(h)
    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 0) == 0  # 先矩阵：表按工作率建
    set_i("limiter.enable", 0)
    if comp_on:
        _comp_params(set_i, set_f)
    else:
        set_i("comp.enable", 0)
    _measure(h, sr, blocks=10)  # 让矩阵模式状态真正生效一程
    assert set_i("channels.mode", 1) == 0  # 再切离散
    set_i("spatial.enable", 1)
    set_i("spatial.binaural", 1)
    peak = _measure(h, sr)
    dll.auradsp_destroy(h)
    return peak


def ratio(sr, comp_on_pair):
    off, on = comp_on_pair
    return on / off if off > 0 else 1.0


r48 = ratio(48000.0, (run_binaural(48000.0, False), run_binaural(48000.0, True)))
check("双耳 48k 真实压缩（归一深度 ratio < 0.65）", r48 < 0.65, "ratio48=%.3f" % r48)
check("双耳 48k 未被压没（ratio > 0.05）", r48 > 0.05, "ratio48=%.3f" % r48)

r96 = ratio(96000.0, (run_binaural(96000.0, False), run_binaural(96000.0, True)))
check("双耳 96k 真实压缩（ratio < 0.65）", r96 < 0.65, "ratio96=%.3f" % r96)
rel96 = abs(r96 - r48) / r48 if r48 > 0 else 1.0
check("双耳 96k 与 48k 压缩深度一致（相对差 < 35%）", rel96 < 0.35,
      "ratio48=%.3f ratio96=%.3f rel=%.3f" % (r48, r96, rel96))

r192 = ratio(192000.0, (run_binaural(192000.0, False, blocks=720),
                        run_binaural(192000.0, True, blocks=720)))
check("双耳 192k 真实压缩（ratio < 0.65，长时协议）", r192 < 0.65,
      "ratio192=%.3f" % r192)
rel192 = abs(r192 - r48) / r48 if r48 > 0 else 1.0
check("双耳 192k 与 48k 压缩深度一致（相对差 < 35%）", rel192 < 0.35,
      "ratio48=%.3f ratio192=%.3f rel=%.3f" % (r48, r192, rel192))

rrev = ratio(96000.0, (run_reversed_order(96000.0, False),
                       run_reversed_order(96000.0, True)))
check("逆序 96k：几何/折叠切换后表率收敛（ratio < 0.65）", rrev < 0.65,
      "ratioRev=%.3f" % rrev)
relrev = abs(rrev - r96) / r96 if r96 > 0 else 1.0
check("逆序 96k 与常规顺序深度一致（相对差 < 35%）", relrev < 0.35,
      "ratio96=%.3f ratioRev=%.3f rel=%.3f" % (r96, rrev, relrev))

print("smoke_mc_comp_binaural_rate: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
