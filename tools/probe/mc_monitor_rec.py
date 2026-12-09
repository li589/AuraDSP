#!/usr/bin/python3
"""Multichannel monitor recorder (pa_simple FFI, explicit engine-order map).

Usage: mc_monitor_rec.py <source-name> <seconds>
Prints one row per second: the loudest channel index (engine order
FL FR C LFE SL SR BL BR) and per-channel RMS for that second.
Avoids paplay/parecord, which zero non-FL/FR channel volumes on
PipeWire's Pulse server.

Must run under the system python3: the miniconda python3.13 on the
Kali box segfaults inside pa_simple_read with the system libpulse
(verified 2026-12-09, faulthandler pins the read call). run_mc_walk.sh
therefore calls /usr/bin/python3 explicitly.
"""
import ctypes
import math
import sys

RATE = 48000
CH = 8
# engine order positions: FL FR C LFE SL SR BL BR
POS = [1, 2, 3, 7, 10, 11, 5, 6]
NAMES = ["FL", "FR", "C", "LFE", "SL", "SR", "BL", "BR"]


class Spec(ctypes.Structure):
    _fields_ = [("format", ctypes.c_int32), ("rate", ctypes.c_uint32),
                ("channels", ctypes.c_uint8)]


class ChanMap(ctypes.Structure):
    _fields_ = [("channels", ctypes.c_uint8),
                ("map", ctypes.c_int32 * 32)]


class BufAttr(ctypes.Structure):
    _fields_ = [("maxlength", ctypes.c_uint32), ("tlength", ctypes.c_uint32),
                ("prebuf", ctypes.c_uint32), ("minreq", ctypes.c_uint32),
                ("fragsize", ctypes.c_uint32)]


def main():
    device = sys.argv[1]
    seconds = int(sys.argv[2])
    lib = ctypes.CDLL("libpulse-simple.so.0")
    lib.pa_simple_new.restype = ctypes.c_void_p
    lib.pa_simple_read.restype = ctypes.c_int
    spec = Spec(5, RATE, CH)  # PA_SAMPLE_FLOAT32LE
    cmap = ChanMap()
    cmap.channels = CH
    for i, p in enumerate(POS):
        cmap.map[i] = p
    attr = BufAttr(0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF,
                   4096 * CH * 4)
    err = ctypes.c_int(0)
    s = lib.pa_simple_new(None, b"AuraDSP-McRec", 2,  # PA_STREAM_RECORD
                          device.encode(), b"mc monitor",
                          ctypes.byref(spec), ctypes.byref(cmap),
                          ctypes.byref(attr), ctypes.byref(err))
    if not s:
        print(f"pa_simple_new failed err={err.value}")
        return 1
    chunk_frames = RATE // 4
    buf = (ctypes.c_float * (chunk_frames * CH))()
    per_sec = []
    cur = [0.0] * CH
    cnt = [0] * CH
    chunks_per_sec = 4
    for sec in range(seconds):
        peak = [0.0] * CH
        sums = [0.0] * CH
        n = 0
        for _ in range(chunks_per_sec):
            rc = lib.pa_simple_read(s, buf, ctypes.sizeof(buf),
                                    ctypes.byref(err))
            if rc < 0:
                print(f"pa_simple_read failed err={err.value}")
                return 1
            for i in range(chunk_frames):
                base = i * CH
                for c in range(CH):
                    v = buf[base + c]
                    sums[c] += v * v
                    if abs(v) > peak[c]:
                        peak[c] = abs(v)
            n += chunk_frames
        rms = [round(math.sqrt(sums[c] / n), 3) for c in range(CH)]
        loud = max(range(CH), key=lambda c: rms[c])
        print(f"t={sec}s loudest={NAMES[loud]}({loud}) rms={rms}")
        per_sec.append(loud)
    print("walk sequence (engine idx):", per_sec)
    lib.pa_simple_free(ctypes.c_void_p(s))
    return 0


if __name__ == "__main__":
    sys.exit(main())
