#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Batch 2 MC visualization tap regressions."""
import ctypes
import os
import random
import sys
import traceback

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "tools", "lib"))
from viz_frame import VizFrame  # noqa: E402

DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()
dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_viz_read.restype = ctypes.c_uint32
dll.auradsp_viz_read.argtypes = [ctypes.c_void_p, ctypes.POINTER(VizFrame), ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]


def i32(v):
    return ctypes.c_int32(v)


def set_i(h, pid, v):
    return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)


def set_str(h, pid, value):
    raw = value.encode("utf-8")
    buf = (ctypes.c_char * len(raw)).from_buffer_copy(raw)
    return dll.auradsp_set_param(h, pid.encode(), buf, len(raw))


def isolate(h):
    set_i(h, "channels.count", 8)
    set_i(h, "channels.mode", 1)
    for pid in (
        "bass.enable", "eq.enable", "tube.enable", "crossfeed.enable",
        "limiter.enable", "convolver.enable", "ddc.enable", "liveprog.enable",
        "shelf.enable", "bassmono.enable", "haas.enable", "exciter.enable",
        "stereo.enable", "arbmag.enable", "spatial.enable", "gate.enable",
        "filter.enable", "dyneq.enable", "loudness.enable", "comp.enable",
        "liveprogmc.enable",
    ):
        set_i(h, pid, 0)
    set_i(h, "reverb.preset", -1)


def latest_frame(h):
    frames = (VizFrame * 8)()
    count = dll.auradsp_viz_read(h, frames, 8)
    assert count > 0, "no visualization frame emitted"
    return frames[count - 1]


def check_eq_in():
    block, ch = 512, 8
    h = dll.auradsp_create(48000.0, block)
    assert h
    isolate(h)
    curve = "60:9;300:0;1000:-9;8000:0;16000:9"
    assert set_str(h, "eq.curve", curve) == 0
    assert set_i(h, "eq.enable", 1) == 0
    src = (ctypes.c_float * (block * ch))()
    dst = (ctypes.c_float * (block * ch))()
    rng = random.Random(1234)
    for _ in range(200):
        for i in range(block * ch):
            src[i] = rng.uniform(-0.3, 0.3)
        dll.auradsp_process(h, src, dst, block)
    frame = latest_frame(h)
    dll.auradsp_destroy(h)
    peak = max(frame.eq_in_spectrum)
    assert frame.channel_count == 8, f"wrong channel count: {frame.channel_count}"
    assert peak > 0.05, f"MC eq_in_spectrum is empty: peak={peak:.6f}"
    print(f"PASS MC EQ input tap peak={peak:.6f}")


def check_binaural_liveprog():
    block, ch = 512, 8
    h = dll.auradsp_create(48000.0, block)
    assert h
    isolate(h)
    assert set_i(h, "spatial.enable", 1) == 0
    assert set_i(h, "spatial.binaural", 1) == 0
    script = "@init\n// zero binaural output\n@sample\nspl0 = 0;\nspl1 = 0;\n"
    assert set_str(h, "liveprogmc.code", script) == 0
    assert set_i(h, "liveprogmc.enable", 1) == 0
    src = (ctypes.c_float * (block * ch))()
    dst = (ctypes.c_float * (block * ch))()
    rng = random.Random(5678)
    for _ in range(200):
        for i in range(block * ch):
            src[i] = rng.uniform(-0.3, 0.3)
        dll.auradsp_process(h, src, dst, block)
    frame = latest_frame(h)
    dll.auradsp_destroy(h)
    assert frame.level_l_dbfs <= -110.0 and frame.level_r_dbfs <= -110.0, (
        f"binaural viz tap precedes MC LiveProg: L={frame.level_l_dbfs:.3f} "
        f"R={frame.level_r_dbfs:.3f}")
    print(f"PASS binaural viz includes MC LiveProg L={frame.level_l_dbfs:.3f} "
          f"R={frame.level_r_dbfs:.3f}")


def run_mode(mode):
    if mode == "eq_in":
        check_eq_in()
    elif mode == "binaural_liveprog":
        check_binaural_liveprog()
    else:
        raise SystemExit(2)


def main():
    modes = sys.argv[1:] or ["eq_in", "binaural_liveprog"]
    for mode in modes:
        run_mode(mode)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except AssertionError as exc:
        print(f"FAIL: {exc}")
        traceback.print_exc()
        sys.exit(1)
