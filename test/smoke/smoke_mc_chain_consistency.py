#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Batch 2 MC chain consistency regressions."""
import ctypes
import math
import os
import random
import sys

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()

ZERO_EFFECTS = [
    "bass.enable", "eq.enable", "tube.enable", "crossfeed.enable",
    "limiter.enable", "convolver.enable", "ddc.enable", "liveprog.enable",
    "shelf.enable", "bassmono.enable", "haas.enable", "exciter.enable",
    "stereo.enable", "arbmag.enable", "spatial.enable", "gate.enable",
    "filter.enable", "dyneq.enable", "loudness.enable", "comp.enable",
]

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
dll.auradsp_get_latency_ms.restype = ctypes.c_double
dll.auradsp_get_latency_ms.argtypes = [ctypes.c_void_p]
dll.auradsp_probe_component_topology.restype = ctypes.c_int
dll.auradsp_probe_component_topology.argtypes = [
    ctypes.c_char_p, ctypes.c_char_p, ctypes.c_double, ctypes.c_double,
    ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.c_uint32)]


def i32(v):
    return ctypes.c_int32(v)


def f32(v):
    return ctypes.c_float(v)


class Engine:
    def __init__(self, sr=48000.0, block=512, ch=8):
        self.sr = sr
        self.block = block
        self.ch = ch
        self.h = dll.auradsp_create(ctypes.c_float(sr), block)
        assert self.h, "engine create failed"

    def close(self):
        if self.h:
            dll.auradsp_destroy(self.h)
            self.h = None

    def set_i(self, pid, v):
        return dll.auradsp_set_param(self.h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(self, pid, v):
        return dll.auradsp_set_param(self.h, pid.encode(), ctypes.byref(f32(v)), 4)

    def get_f(self, pid):
        v = f32(0)
        rc = dll.auradsp_get_param(self.h, pid.encode(), ctypes.byref(v), 4)
        if rc != 0:
            raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
        return rc, v.value

    def isolate(self):
        self.set_i("channels.count", self.ch)
        self.set_i("channels.mode", 1 if self.ch > 2 else 0)
        for pid in ZERO_EFFECTS:
            self.set_i(pid, 0)
        self.set_i("reverb.preset", -1)
        for pid in ("stereo.mix", "post.gain", "bass.gain", "haas.mix", "exciter.amount"):
            self.set_f(pid, 0.0)

    def process(self, values):
        n = self.block * self.ch
        src = (ctypes.c_float * n)(*values)
        dst = (ctypes.c_float * n)()
        dll.auradsp_process(self.h, src, dst, self.block)
        return list(dst)


def noise(seed, n):
    rng = random.Random(seed)
    return [rng.uniform(-0.2, 0.2) for _ in range(n)]


def check_noop_asrc():
    e = Engine(96000.0, 512, 8)
    e.isolate()
    src = dst = None
    for block in range(6):
        src = noise(1000 + block, e.block * e.ch)
        dst = e.process(src)
    dev = max(abs(a - b) for a, b in zip(src, dst))
    e.close()
    assert dev < 1e-5, f"MC empty chain must not run empty ASRC stages: maxdev={dev:.6f}"
    print(f"PASS MC no-op 96k passthrough maxdev={dev:.3g}")


def check_limiter_mask():
    e = Engine(48000.0, 512, 8)
    e.isolate()
    e.set_i("limiter.enable", 1)
    e.set_i("limiter.lookahead", 1)
    e.set_i("limiter.link", 0)
    e.set_i("limiter.channels", 1)
    e.set_f("limiter.threshold", -24.0)
    values = []
    for _ in range(e.block):
        values.extend([0.1, 0.8, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
    for _ in range(10):
        dst = e.process(values)
    peak = max(abs(dst[i * e.ch + 1]) for i in range(e.block))
    e.close()
    assert peak > 0.75, f"unmasked lookahead channel must stay transparent: peak={peak:.6f}"
    print(f"PASS MC limiter unmasked lookahead peak={peak:.6f}")


def check_comp_gr():
    e = Engine(48000.0, 512, 8)
    e.isolate()
    e.set_i("comp.enable", 1)
    e.set_i("comp.mode", 0)
    e.set_i("comp.channels", 0x0C)
    # 夹具口径：默认阈值 -18dB 下，±0.2 噪声的逐带电平够不到门限，
    # GR 恒为 0 是生产语义而非缺陷——把阈值压到 -40dB 并加大驱动
    # 电平，让多带压缩真实触发后读回真实 gr.comp（断言不变）。
    e.set_f("comp.threshold", -40.0)
    e.set_f("comp.ratio", 4.0)
    rng = random.Random(2000)
    loud = [rng.uniform(-0.9, 0.9) for _ in range(e.block * e.ch)]
    for block in range(30):
        e.process(loud)
    rc, gr = e.get_f("gr.comp")
    e.close()
    assert rc == 0 and gr > 0.05, f"MC compressor GR must be real: rc={rc} gr={gr:.6f}"
    print(f"PASS MC compressor GR={gr:.6f} dB")


def check_latency_rate():
    mc = Engine(96000.0, 512, 8)
    matrix = Engine(96000.0, 512, 8)
    mc.isolate()
    matrix.isolate()
    matrix.set_i("channels.mode", 0)
    for engine in (mc, matrix):
        engine.set_i("comp.enable", 1)
    mc_ms = dll.auradsp_get_latency_ms(mc.h)
    matrix_ms = dll.auradsp_get_latency_ms(matrix.h)
    mc.close()
    matrix.close()
    assert matrix_ms > 0.0 and mc_ms < matrix_ms * 0.75, (
        f"MC comp latency must use device rate: mc={mc_ms:.6f}ms matrix={matrix_ms:.6f}ms")
    print(f"PASS MC comp latency rate mc={mc_ms:.6f}ms matrix={matrix_ms:.6f}ms")


def check_probe_topology():
    out = ctypes.c_uint32(0)
    rc = dll.auradsp_probe_component_topology(
        b"comp", None, 0.0, 96000.0, 8, 1, 0, ctypes.byref(out))
    assert rc == 0 and out.value > 0, f"MC topology probe failed: rc={rc} samples={out.value}"
    print(f"PASS MC topology probe comp samples={out.value}")


def check_probe_spatial_binaural():
    """[五域 T14] 4 声道 + 双耳 + spatial：修复前基线趟被 topology 重新打开
    spatial，基线与目标能量相等，探针恒返 -3。修复后 rc==0。"""
    out = ctypes.c_uint32(0)
    rc = dll.auradsp_probe_component_topology(
        b"spatial", None, 0.0, 48000.0, 4, 0, 1, ctypes.byref(out))
    assert rc == 0, f"spatial binaural probe failed: rc={rc}"
    print(f"PASS spatial binaural probe samples={out.value}")


def _custom_reverb(sr, ch, room, width):
    e = Engine(sr, 512, ch)
    e.isolate()
    e.set_i("reverb.preset", -2)
    e.set_i("freeverb.enable", 1)
    e.set_f("freeverb.decay", 0.7)
    e.set_f("freeverb.damp", 0.4)
    e.set_f("freeverb.wet", 0.35)
    e.set_f("freeverb.dry", 0.8)
    e.set_f("freeverb.roomsize", room)
    e.set_f("freeverb.width", width)
    return e


def check_reverb_range(kind):
    if kind == "room":
        a = _custom_reverb(48000.0, 8, 2.0, 1.0)
        b = _custom_reverb(48000.0, 8, 2.5, 1.0)
    else:
        a = _custom_reverb(48000.0, 2, 1.2, 1.0)
        b = _custom_reverb(48000.0, 2, 1.2, 2.0)
    last_a = last_b = None
    for block in range(12):
        src = noise(3000 + block, a.block * a.ch)
        last_a = a.process(src)
        last_b = b.process(src)
    dev = max(abs(x - y) for x, y in zip(last_a, last_b))
    a.close()
    b.close()
    assert dev > 1e-5, f"reverb {kind} upper range is a dead zone: maxdev={dev:.3g}"
    print(f"PASS reverb {kind} range maxdev={dev:.6f}")


def check_flfr_merge():
    """B2-R1：bass 与尾链合并成一次 FL/FR vendor 调用后的行为守卫。

    为什么不用"两次转换 vs 一次转换"的延迟差做判据：这里的 ASRC 是
    **最小相位**设计（`isminphase = 1`），群延迟不体现在冲激首达上，
    会和 basspsycho 的线性相位 FIR（192 帧 @48k，96k 下 384 帧）混在一起
    测不出来。能确定性守住的是合并语义本身：

      · 空链仍然逐样本对齐（不因为改了分支就多跑一次转换）；
      · 只开 bass、只开尾链、两者同开都必须有声（合并没把哪一级吃掉）；
      · 两级串联：同开的延迟不小于任一单级，也不超过两级之和（不是并联
        或重复处理）。
    """
    def probe(bass_on, tail_on):
        e = Engine(96000.0, 512, 8)
        e.isolate()
        e.set_f("bass.gain", 6.0)
        e.set_i("bass.enable", 1 if bass_on else 0)
        # stereo.enable 只有在 mix>0 时才真的置位（apply_stereo 的门控），
        # 而 isolate() 会把 mix 归零，所以这里显式给一个非零 mix。
        e.set_i("stereo.enable", 1 if tail_on else 0)
        e.set_f("stereo.mix", 0.5 if tail_on else 0.0)
        frames = e.block * 6
        src = [0.0] * (frames * e.ch)
        src[0] = 0.5
        out = []
        for block in range(6):
            chunk = src[block * e.block * e.ch:(block + 1) * e.block * e.ch]
            out.extend(e.process(chunk))
        e.close()
        first = -1
        peak = 0.0
        for i in range(frames):
            v = out[i * e.ch]
            if first < 0 and abs(v) > 1e-4:
                first = i
            peak = max(peak, abs(v))
        return first, peak

    none_delay, none_peak = probe(False, False)
    bass_delay, bass_peak = probe(True, False)
    tail_delay, tail_peak = probe(False, True)
    both_delay, both_peak = probe(True, True)
    print(f"PASS MC FL/FR merge delay none={none_delay} bass={bass_delay} "
          f"tail={tail_delay} both={both_delay} "
          f"peaks={none_peak:.3f}/{bass_peak:.3f}/{tail_peak:.3f}/{both_peak:.3f}")
    assert none_delay == 0, f"empty MC chain must stay sample-aligned, got {none_delay}"
    assert bass_peak > 1e-3, "bass-only path went silent"
    assert tail_peak > 1e-3, "tail-only path went silent"
    assert both_peak > 1e-3, "merged FL/FR path went silent"
    assert bass_delay > 0 and tail_delay > 0, (
        f"both vendor segments must still delay: bass={bass_delay} tail={tail_delay}")
    assert both_delay >= max(bass_delay, tail_delay) - 1, (
        "merged path must be the series of both stages: "
        f"bass={bass_delay} tail={tail_delay} both={both_delay}")
    assert both_delay <= bass_delay + tail_delay + 8, (
        "merged path must not run either stage twice: "
        f"bass={bass_delay} tail={tail_delay} both={both_delay}")


def run_mode(mode):
    if mode == "noop_asrc":
        check_noop_asrc()
    elif mode == "flfr_merge":
        check_flfr_merge()
    elif mode == "limiter_mask":
        check_limiter_mask()
    elif mode == "comp_gr":
        check_comp_gr()
    elif mode == "reverb_room":
        check_reverb_range("room")
    elif mode == "reverb_width":
        check_reverb_range("width")
    elif mode == "probe_topology":
        check_probe_topology()
    elif mode == "probe_spatial_binaural":
        check_probe_spatial_binaural()
    elif mode == "latency_rate":
        check_latency_rate()
    else:
        raise SystemExit(2)


def main():
    modes = sys.argv[1:] or [
        "noop_asrc", "flfr_merge", "limiter_mask", "comp_gr", "reverb_room",
        "reverb_width", "probe_topology", "probe_spatial_binaural",
        "latency_rate",
    ]
    for mode in modes:
        run_mode(mode)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except AssertionError as exc:
        print(f"FAIL: {exc}")
        sys.exit(1)
