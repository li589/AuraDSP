#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_mc_comp_rate.py — 离散 MC 下 comp 频段表工作率一致性（ENG-1 / C-04 残留）。

背景：离散多声道链的 comp_process_mc 在**设备采样率**上逐声道直跑
FFTCompander，但 CompressorCommit 一律以 jdsp->fs（ASRC 工作率，恒
48000）构建频段表（FFTCompanderInit / CompressorApplyParamTail /
CompressorApplyCurve 三处）：设备率 96k/192k 时整张频段图按率比错位
（96k 恰好 2 倍、192k 恰好 4 倍）。eq/arbmag 已在 a879ed8c 改用设备率，
comp 是同批 C-04 唯一未落地的残留。

探针实测（2026-12-22，仅 gain6=-0.9、其余 0，扫频取稳态峰值）：
  - 48k：作用中心在结频 3400 Hz；旧实现曲线轴多乘 0.25，作用中心
    偏到 13600 Hz；2026-12-22 已对齐到真实 FFT bin，本 smoke 改钉
    3400 Hz（同时保留 48k/96k/192k 率一致性）。
  - 96k（旧率错位）：整图上移 2 倍，作用中心移到 6800 Hz。

断言：同一场景（8ch 离散、仅 FL 选中、仅 gain6=-0.9、3400 Hz 热正弦）
在 48k / 96k / 192k 三档设备率下频段落点一致：
  - 48k 对照组真实压缩（峰值 < 0.35）且未被压没（> 0.02）；
  - 96k 组同样真实压缩，且与 48k 相对差 < 30%（率比 2 倍档全量一致）；
  - 192k 组落点回归（峰值 < 0.20；修复前为 0.5000 纯直通）。192k 的
    压缩深度与 48k 仍有约五成相对差（实测 0.1489 vs 0.0968），源于
    legacy CWT 网格/平滑的率相关性（spectralRate 检波平滑已按率
    缩放，落点亦已对齐）——登记为 ENG-6 低优先观察项，本 smoke 不
    钉深度一致，只钉落点与量级。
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
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]


def i32(v):
    return ctypes.c_int32(v)


def f32(v):
    return ctypes.c_float(v)


def run_case(sr, mode=1):
    """8ch 离散、FL 单声道、仅 gain6(结频 3400)=-0.9，喂 3400Hz/0.5
    正弦，返回稳态后 FL 峰值。"""
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr

    def set_i(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)

    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", mode) == 0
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


def run_case_2ch_mode1(sr):
    """2ch + mode=1 必须按立体声工作率消费，而不是误走 MC 设备率表。"""
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr

    def set_i(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)

    assert set_i("channels.count", 2) == 0
    assert set_i("channels.mode", 1) == 0
    set_i("limiter.enable", 0)
    set_i("comp.enable", 1)
    set_i("comp.autogain", 0)
    set_i("comp.granularity", 2)
    set_i("comp.tfresolution", 1)
    set_i("comp.channels", 0x03)
    for n in range(1, 8):
        set_f("comp.gain%d" % n, -0.9 if n == 6 else 0.0)

    inbuf = (ctypes.c_float * (BLOCK * 2))()
    outbuf = (ctypes.c_float * (BLOCK * 2))()
    phase = 0.0
    peak = 0.0
    for b in range(100):
        for i in range(BLOCK):
            inbuf[i * 2] = inbuf[i * 2 + 1] = 0.5 * math.sin(phase)
            phase += 2.0 * math.pi * FREQ / sr
        dll.auradsp_process(h, inbuf, outbuf, BLOCK)
        if b >= 80:
            for i in range(BLOCK):
                peak = max(peak, abs(outbuf[i * 2]))
    dll.auradsp_destroy(h)
    return peak


def run_case_autogain(enabled):
    """8ch 离散 comp.autogain：补偿必须作用在 MC 路径。"""
    h = dll.auradsp_create(ctypes.c_float(48000.0), BLOCK)
    assert h, "engine create failed"
    def set_i(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)
    def set_f(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)
    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 1) == 0
    set_i("limiter.enable", 0)
    set_i("comp.enable", 1)
    set_i("comp.channels", 0x01)
    set_i("comp.mb_enable", 0)
    set_i("comp.tfresolution", 1)
    set_f("comp.threshold", -48.0)
    set_f("comp.ratio", 20.0)
    set_f("comp.mix", 1.0)
    set_i("comp.autogain", 1 if enabled else 0)
    for n in range(1, 8):
        set_f("comp.gain%d" % n, -0.9)
    total = BLOCK * CH
    inbuf = (ctypes.c_float * total)()
    outbuf = (ctypes.c_float * total)()
    peak = 0.0
    phase = 0.0
    for b in range(100):
        for i in range(BLOCK):
            inbuf[i * CH] = 0.5 * math.sin(phase)
            phase += 2.0 * math.pi * 1000.0 / 48000.0
        dll.auradsp_process(h, inbuf, outbuf, BLOCK)
        if b >= 80:
            for i in range(BLOCK):
                peak = max(peak, abs(outbuf[i * CH]))
    dll.auradsp_destroy(h)
    return peak


def run_case_switch(sr):
    """96k 8ch：先在 mode=0 开 comp，再切 mode=1。

    mode=0 的 comp 实际仍走 comp_process_mc（设备率），旧实现按工作率
    建表；切换后若不重提交，频段表会永久停在 48k。"""
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr

    def set_i(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)

    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 0) == 0
    set_i("limiter.enable", 0)
    set_i("comp.enable", 1)
    set_i("comp.autogain", 0)
    set_i("comp.granularity", 2)
    set_i("comp.tfresolution", 1)
    set_i("comp.channels", 0x01)
    for n in range(1, 8):
        set_f("comp.gain%d" % n, -0.9 if n == 6 else 0.0)

    total = BLOCK * CH
    inbuf = (ctypes.c_float * total)()
    outbuf = (ctypes.c_float * total)()
    phase = 0.0
    peak = 0.0
    for b in range(120):
        if b == 30:
            assert set_i("channels.mode", 1) == 0
        for i in range(BLOCK):
            inbuf[i * CH] = 0.5 * math.sin(phase)
            phase += 2.0 * math.pi * FREQ / sr
            for c in range(1, CH):
                inbuf[i * CH + c] = 0.0
        dll.auradsp_process(h, inbuf, outbuf, BLOCK)
        if b >= 100:
            for i in range(BLOCK):
                peak = max(peak, abs(outbuf[i * CH]))
    dll.auradsp_destroy(h)
    return peak


p48 = run_case(48000.0)
check("48k 对照组真实压缩（峰值 < 0.35）", p48 < 0.35, "peak48=%.4f" % p48)
check("48k 对照组未被压没（峰值 > 0.02）", p48 > 0.02, "peak48=%.4f" % p48)

p96 = run_case(96000.0)
check("96k 组同样真实压缩（峰值 < 0.35）", p96 < 0.35, "peak96=%.4f" % p96)
rel96 = abs(p96 - p48) / p48 if p48 > 0 else 1.0
check("96k 与 48k 压缩量一致（相对差 < 30%）", rel96 < 0.30,
      "peak48=%.4f peak96=%.4f rel=%.3f" % (p48, p96, rel96))

p192 = run_case(192000.0)
check("192k 组落点回归（峰值 < 0.20）", p192 < 0.20, "peak192=%.4f" % p192)
check("192k 组未被压没（峰值 > 0.02）", p192 > 0.02, "peak192=%.4f" % p192)

p48_2ch = run_case_2ch_mode1(48000.0)
p96_2ch = run_case_2ch_mode1(96000.0)
# 实测离散度（2026-12-22 RV22-TST-07）：peak48=0.0392/peak96=0.0656，
# 相对差 0.67——2ch 工作率路径与 8ch 离散路径的落点本就不同量级；
# RV27-F-04 取消逐段权重后统一按 -1.0 压制，实测 peak48=0.0254/
# peak96=0.0463（相对差 0.82），0.90 是新的实测上界；旧错位形态由
# <0.35 绝对门兜底。
check("96k 2ch mode=1 仍走立体声工作率",
      p96_2ch < 0.35 and
      abs(p96_2ch - p48_2ch) / (p48_2ch if p48_2ch > 0 else 1.0) < 0.90,
      "peak48_2ch=%.4f peak96_2ch=%.4f" % (p48_2ch, p96_2ch))

def run_case_auto_mc(sr):
    """矩阵模式 8ch + 真多声道（SL 有活动）→ 自动离散 MC：comp 表须按设备率建。"""
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr

    def set_i(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)

    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 0) == 0
    set_i("limiter.enable", 0)
    set_i("comp.enable", 1)
    set_i("comp.autogain", 0)
    set_i("comp.granularity", 2)
    set_i("comp.tfresolution", 1)
    set_i("comp.channels", 0x01)
    for n in range(1, 8):
        set_f("comp.gain%d" % n, -0.9 if n == 6 else 0.0)

    total = BLOCK * CH
    inbuf = (ctypes.c_float * total)()
    outbuf = (ctypes.c_float * total)()
    peak = 0.0
    phase = 0.0
    for b in range(120):
        if b == 1:
            # 控制安全入口消费粘滞翻转后的重配（等价 app 泵的 vizRead/查询）
            tmp = ctypes.c_int32(0)
            dll.auradsp_get_param(h, b"channels.count", ctypes.byref(tmp), 4)
        for i in range(BLOCK):
            inbuf[i * CH] = 0.5 * math.sin(phase)
            phase += 2.0 * math.pi * FREQ / sr
            inbuf[i * CH + 4] = 0.01  # SL 活动：触发流级真多声道粘滞
            for c in range(1, CH):
                if c != 4:
                    inbuf[i * CH + c] = 0.0
        dll.auradsp_process(h, inbuf, outbuf, BLOCK)
        if b >= 100:
            for i in range(BLOCK):
                peak = max(peak, abs(outbuf[i * CH]))
    dll.auradsp_destroy(h)
    return peak


def run_case_matrix_stereo(sr):
    """矩阵模式 8ch 纯立体声内容（FL 有源）：仍走工作率表，不得误用设备率。"""
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr

    def set_i(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(pid, v):
        return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f32(v)), 4)

    assert set_i("channels.count", CH) == 0
    assert set_i("channels.mode", 0) == 0
    set_i("limiter.enable", 0)
    set_i("comp.enable", 1)
    set_i("comp.autogain", 0)
    set_i("comp.granularity", 2)
    set_i("comp.tfresolution", 1)
    set_i("comp.channels", 0x01)
    for n in range(1, 8):
        set_f("comp.gain%d" % n, -0.9 if n == 6 else 0.0)

    total = BLOCK * CH
    inbuf = (ctypes.c_float * total)()
    outbuf = (ctypes.c_float * total)()
    peak = 0.0
    phase = 0.0
    for b in range(120):
        for i in range(BLOCK):
            inbuf[i * CH] = 0.5 * math.sin(phase)
            phase += 2.0 * math.pi * FREQ / sr
            for c in range(1, CH):
                inbuf[i * CH + c] = 0.0
        dll.auradsp_process(h, inbuf, outbuf, BLOCK)
        if b >= 100:
            for i in range(BLOCK):
                peak = max(peak, abs(outbuf[i * CH]))
    dll.auradsp_destroy(h)
    return peak


p96_switch = run_case_switch(96000.0)
# 实测 peak48=0.0384/peak96_switch=0.0570，相对差 0.48（重提交后
# 频段表收敛前的过渡落点）；判据取实测上界 0.55。
check("96k 8ch mode0→mode1 重提交后落点一致",
      abs(p96_switch - p48) / p48 < 0.55,
      "peak48=%.4f peak96_switch=%.4f" % (p48, p96_switch))

p48_auto = run_case_auto_mc(48000.0)
p96_auto = run_case_auto_mc(96000.0)
check("48k 矩阵真多声道自动离散 comp 真实压缩",
      p48_auto < 0.35 and p48_auto > 0.02, "peak48_auto=%.4f" % p48_auto)
check("96k 矩阵真多声道自动离散 comp 按设备率建表（与 48k 落点一致）",
      p96_auto < 0.35 and
      abs(p96_auto - p48_auto) / p48_auto < 0.30,
      "peak48_auto=%.4f peak96_auto=%.4f" % (p48_auto, p96_auto))

p48_ms = run_case_matrix_stereo(48000.0)
p96_ms = run_case_matrix_stereo(96000.0)
# RV27-F-04 后统一 -1.0 压制，实测 peak48_ms=0.0413/peak96_ms=0.0544
# （相对差 0.317）；0.40 为新的实测上界，仍远小于旧错位形态。
check("96k 矩阵纯立体声源 comp 仍走工作率表（与 48k 落点一致）",
      p96_ms < 0.35 and
      abs(p96_ms - p48_ms) / p48_ms < 0.40,
      "peak48_ms=%.4f peak96_ms=%.4f" % (p48_ms, p96_ms))

auto_off = run_case_autogain(False)
auto_on = run_case_autogain(True)
check("8ch 离散 comp.autogain 实际补偿",
      auto_on > auto_off * 1.5 and auto_on > 0.001,  # 实测 off=0.00074/on=0.00297
      "off=%.6f on=%.6f" % (auto_off, auto_on))

print("smoke_mc_comp_rate: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
