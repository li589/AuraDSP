#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_oversample_latency.py — R-M03：过采样级 21 样本延迟上报互证。

激励器（exciter）与心理声学低音（basspsycho）在过采样开启时走
HalfbandOversampler2x：半带 FIR 群延迟 21 样本（输入域），干声被
同长度延迟对齐，故整级附加延迟恰为 21 样本。两级都在 ASRC 之外
处理**设备率**样本，换算必须按设备采样率。compute_latency 此前
完全不计这两项，开着过采样时上报值偏小 21 样本（48k 下 0.4375ms）。

口径：全部断言都是**同配置差分**（开 OS 前后），以消去链路固有
偏移（ASRC 环、vendor bass 的 4ms 项等已正确计入的部分）：
  [A] 激励器：enable+amount>0+OS → 上报增量 == 21 帧（设备率），
      冲激首达位移 == 21，两者互证差 <= 1 样本；
      OS 关 → 增量 0、无位移；amount=0（零量早退）→ 增量 0。
  [B] psycho：以「bass 开、OS 关」为基线（vendor bass 4ms 已计），
      OS 开 → 增量/位移 == 21；harmonics=0 → 增量 0。
  [C] 两级同开（相对全关基线，扣 vendor bass 项后）== 42 帧。
采样率：44.1k/48k/96k/192k。冲激阈值 0.03（192k 下 ASRC 抽取会
摊薄冲激峰值；差分口径下摊薄在两配置间一致，不影响位移断言）。

[D] MC tube（2026-12-01 晚增补，R-M03 同类项，user 裁定修复）：
离散多声道路径的 tube_process_mc 在 tube.oversample 开时，湿声
走同一过采样器（群延迟 21 样本，设备率域）：mix∈(0,1) 时干声
被 21 样本延迟对齐、mix=1 时湿声本身滞后 21——整级附加延迟
恒为 21 样本（mix>0 时）。compute_latency 此前不计此项。
断言（差分）：离散模式 OS 开/关 → 上报增量与 FL 冲激位移均
== 21；mix=0（干声直通、湿声不用）→ 0；channels 掩码为空 → 0；
矩阵模式（走立体声链 vendor tube）→ 0。
"""
import ctypes
import os
import sys

# --- engine_artifact：测试二进制路径的唯一解析入口（T1，2026-12-12）---
# 二进制已集中到 test/binaries/<platform>/，禁止再拼 test/ 根字面路径。
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CANDS = [
    os.environ.get("AURADSP_ENGINE_DLL", ""),
    EA.resolve_engine_lib(),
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


def impulse_arrival(h):
    """冲激首达样本下标（立体声 ch0，阈值 0.03）；无则返回 -1。"""
    total = BLOCK * 2
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    for b in range(16):
        for i in range(total):
            ib[i] = 0.0
        if b == 0:
            ib[0] = 0.9
            ib[1] = 0.9
        dll.auradsp_process(h, ib, ob, BLOCK)
        for i in range(BLOCK):
            if abs(ob[i * 2]) > 0.03:
                return b * BLOCK + i
    return -1


def frames(ms, sr):
    return ms * sr / 1000.0


for sr in (44100, 48000, 96000, 192000):
    tag = "%gk" % (sr / 1000.0)

    def measure(setup):
        h, si, sf = open_engine(sr)
        setup(si, sf)
        ms = dll.auradsp_get_latency_ms(h)
        pos = impulse_arrival(h)
        dll.auradsp_destroy(h)
        return ms, pos

    base_ms, base_pos = measure(lambda si, sf: None)
    check("%s 基线冲激首达有限" % tag, base_pos >= 0, "pos=%d" % base_pos)

    # ---------- [A] 激励器 ----------
    def exc_os(si, sf):
        si("exciter.enable", 1); sf("exciter.amount", 0.5); si("exciter.oversample", 1)
    def exc_noos(si, sf):
        si("exciter.enable", 1); sf("exciter.amount", 0.5); si("exciter.oversample", 0)
    ms1, pos1 = measure(exc_os)
    ms0, pos0 = measure(exc_noos)
    check("%s 激励器 OS 上报增量 == 21 帧" % tag,
          abs(frames(ms1 - ms0, sr) - K_LAT) <= 1.0,
          "got %.2f frames" % frames(ms1 - ms0, sr))
    check("%s 激励器 OS 实测位移 == 21" % tag,
          abs((pos1 - pos0) - K_LAT) <= 1,
          "arrival %d vs %d" % (pos1, pos0))
    check("%s 激励器上报与实测互证（差 <= 1 样本）" % tag,
          abs(frames(ms1 - ms0, sr) - (pos1 - pos0)) <= 1.0)
    check("%s 激励器无 OS 相对基线不计费" % tag,
          abs(frames(ms0 - base_ms, sr)) <= 1.0,
          "got %.2f frames" % frames(ms0 - base_ms, sr))

    def exc_zero(si, sf):
        si("exciter.enable", 1); sf("exciter.amount", 0.0); si("exciter.oversample", 1)
    msz, _ = measure(exc_zero)
    check("%s 激励器量 0 不计费" % tag,
          abs(frames(msz - base_ms, sr)) <= 1.0,
          "got %.2f frames" % frames(msz - base_ms, sr))

    # ---------- [B] psycho（基线 = bass 开、OS 关） ----------
    def psy_os(si, sf):
        si("bass.enable", 1); sf("bass.harmonics", 0.5)
        sf("bass.harmonicblend", 0.5); si("bass.oversample", 1)
    def psy_noos(si, sf):
        si("bass.enable", 1); sf("bass.harmonics", 0.5)
        sf("bass.harmonicblend", 0.5); si("bass.oversample", 0)
    ms1, pos1 = measure(psy_os)
    ms0, pos0 = measure(psy_noos)
    check("%s psycho OS 上报增量 == 21 帧" % tag,
          abs(frames(ms1 - ms0, sr) - K_LAT) <= 1.0,
          "got %.2f frames" % frames(ms1 - ms0, sr))
    check("%s psycho OS 实测位移 == 21" % tag,
          abs((pos1 - pos0) - K_LAT) <= 1,
          "arrival %d vs %d" % (pos1, pos0))

    def psy_zero(si, sf):
        si("bass.enable", 1); sf("bass.harmonics", 0.0)
        sf("bass.harmonicblend", 0.5); si("bass.oversample", 1)
    def psy_zero_noos(si, sf):
        si("bass.enable", 1); sf("bass.harmonics", 0.0)
        sf("bass.harmonicblend", 0.5); si("bass.oversample", 0)
    msz, _ = measure(psy_zero)
    msz0, _ = measure(psy_zero_noos)
    check("%s psycho 量 0 不计费" % tag,
          abs(frames(msz - msz0, sr)) <= 1.0,
          "got %.2f frames" % frames(msz - msz0, sr))

    # ---------- [C] 两级同开 ----------
    def both_os(si, sf):
        exc_os(si, sf); psy_os(si, sf)
    def both_noos(si, sf):
        exc_noos(si, sf); psy_noos(si, sf)
    ms1, pos1 = measure(both_os)
    ms0, pos0 = measure(both_noos)
    check("%s 两级同开上报增量 == 42 帧" % tag,
          abs(frames(ms1 - ms0, sr) - 2 * K_LAT) <= 1.0,
          "got %.2f frames" % frames(ms1 - ms0, sr))
    check("%s 两级同开实测位移 == 42" % tag,
          abs((pos1 - pos0) - 2 * K_LAT) <= 1,
          "arrival %d vs %d" % (pos1, pos0))

# ---------- [D] MC tube 过采样（离散多声道，设备率域） ----------
MC_CH = 6


def measure_mc(sr, setup, mode=1):
    h = dll.auradsp_create(ctypes.c_float(sr), BLOCK)
    assert h, "engine create failed @%s" % sr
    si = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_int32(v)), 4)
    sf = lambda p, v: dll.auradsp_set_param(h, p.encode(), ctypes.byref(ctypes.c_float(v)), 4)
    si("comp.enable", 0)
    si("limiter.enable", 0)
    si("reverb.preset", -1)
    si("bass.enable", 0)
    si("exciter.enable", 0)
    assert si("channels.count", MC_CH) == 0
    assert si("channels.mode", mode) == 0
    setup(si, sf)
    ms = dll.auradsp_get_latency_ms(h)
    total = BLOCK * MC_CH
    ib = (ctypes.c_float * total)()
    ob = (ctypes.c_float * total)()
    pos = -1
    for b in range(16):
        for i in range(total):
            ib[i] = 0.0
        if b == 0:
            ib[0] = 0.9
        dll.auradsp_process(h, ib, ob, BLOCK)
        for i in range(BLOCK):
            if abs(ob[i * MC_CH]) > 0.03:
                pos = b * BLOCK + i
                break
        if pos >= 0:
            break
    dll.auradsp_destroy(h)
    return ms, pos


def tube_os(si, sf, mix=0.5):
    si("tube.enable", 1)
    sf("tube.gain", 0.0)
    sf("tube.mix", mix)
    si("tube.oversample", 1)


def tube_noos(si, sf, mix=0.5):
    si("tube.enable", 1)
    sf("tube.gain", 0.0)
    sf("tube.mix", mix)
    si("tube.oversample", 0)


for sr in (48000, 192000):
    tag = "MC %gk" % (sr / 1000.0)
    ms1, pos1 = measure_mc(sr, tube_os)
    ms0, pos0 = measure_mc(sr, tube_noos)
    check("%s tube OS 上报增量 == 21 帧" % tag,
          abs(frames(ms1 - ms0, sr) - K_LAT) <= 1.0,
          "got %.2f frames" % frames(ms1 - ms0, sr))
    check("%s tube OS 实测位移 == 21" % tag,
          pos0 >= 0 and abs((pos1 - pos0) - K_LAT) <= 1,
          "arrival %d vs %d" % (pos1, pos0))
    # mix=1：干声不参与，湿声自身滞后 21，仍计费
    ms1, pos1 = measure_mc(sr, lambda si, sf: tube_os(si, sf, mix=1.0))
    ms0, pos0 = measure_mc(sr, lambda si, sf: tube_noos(si, sf, mix=1.0))
    check("%s tube mix=1 上报增量 == 21 帧" % tag,
          abs(frames(ms1 - ms0, sr) - K_LAT) <= 1.0,
          "got %.2f frames" % frames(ms1 - ms0, sr))
    check("%s tube mix=1 实测位移 == 21" % tag,
          pos0 >= 0 and abs((pos1 - pos0) - K_LAT) <= 1,
          "arrival %d vs %d" % (pos1, pos0))

# 不计费构型（48k 单点即可）
ms1, _ = measure_mc(48000, lambda si, sf: tube_os(si, sf, mix=0.0))
ms0, _ = measure_mc(48000, lambda si, sf: tube_noos(si, sf, mix=0.0))
check("MC 48k tube mix=0 不计费", abs(frames(ms1 - ms0, 48000)) <= 1.0,
      "got %.2f frames" % frames(ms1 - ms0, 48000))


def tube_mask0(si, sf):
    tube_os(si, sf)
    si("tube.channels", 0)


def tube_mask0_noos(si, sf):
    tube_noos(si, sf)
    si("tube.channels", 0)


ms1, _ = measure_mc(48000, tube_mask0)
ms0, _ = measure_mc(48000, tube_mask0_noos)
check("MC 48k tube 掩码为空不计费", abs(frames(ms1 - ms0, 48000)) <= 1.0,
      "got %.2f frames" % frames(ms1 - ms0, 48000))
ms1, _ = measure_mc(48000, tube_os, mode=0)
ms0, _ = measure_mc(48000, tube_noos, mode=0)
check("矩阵 48k tube OS 不计费（立体声链口径）",
      abs(frames(ms1 - ms0, 48000)) <= 1.0,
      "got %.2f frames" % frames(ms1 - ms0, 48000))

print("smoke_oversample_latency: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
