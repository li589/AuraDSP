# -*- coding: utf-8 -*-
"""Task 16: virtual-ASIO and WASAPI channel-layout regression.

No DAW, audio device, driver installation, or registry mutation is used.  The
native fixture exercises engine/chain/channel_map.h directly, source checks pin
the ASIO pump's complete active-geometry dispatch, and the engine DLL checks
cover matrix/discrete x upmix_fill plus the shared remap used by the WASAPI
manual pump.
"""
import ctypes
import os
import shutil
import subprocess
import sys
import tempfile

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DRIVER = os.path.join(
    ROOT, "core", "desktop", "windows-drivers", "04_asio_driver",
    "AuraAsioDriver.cpp")
SINK = os.path.join(
    ROOT, "core", "desktop", "windows-drivers", "04_asio_driver",
    "AuraAsioWasapiSink.cpp")
SINK_H = os.path.join(
    ROOT, "core", "desktop", "windows-drivers", "04_asio_driver",
    "AuraAsioWasapiSink.h")
ISOLATE = os.path.join(
    ROOT, "app", "auradsp_app", "lib", "engine", "audio_isolate.dart")
ENGINE_DLL = EA.require_engine_lib()

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


NATIVE = r'''
#include <cmath>
#include <cstdio>
#include <cstring>
#include "chain/channel_map.h"

static int failures = 0;
static void check(const char* name, bool ok) {
    std::printf("%s  %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) ++failures;
}
static bool near(float a, float b) { return std::fabs(a - b) < 1e-6f; }
static bool frame_near(const float* got, const float* want, int n) {
    for (int i = 0; i < n; ++i) if (!near(got[i], want[i])) return false;
    return true;
}

int main() {
    const float k = kChmapFoldK;
    const float s8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
    float d[8] = {};

    chmap_fold(s8, 8, d, 2, 1);
    const float m2[2] = {1 + (3 + 5 + 7) * k, 2 + (3 + 6 + 8) * k};
    check("VM-01 matrix 8->2 folds C/surrounds, excludes LFE", frame_near(d, m2, 2));

    chmap_fold(s8, 8, d, 4, 1);
    const float m4[4] = {1 + 3 * k, 2 + 3 * k, 7 + 5 * k, 8 + 6 * k};
    check("VM-02 matrix 8->4 keeps C out of BL/BR", frame_near(d, m4, 4));

    chmap_fold(s8, 8, d, 6, 1);
    const float m6[6] = {1, 2, 3, 4, 5 + 7 * k, 6 + 8 * k};
    check("VM-03 matrix 8->6 folds BL/BR into SL/SR", frame_near(d, m6, 6));

    chmap_fold(s8, 8, d, 8, 1);
    check("matrix 8->8 identity", frame_near(d, s8, 8));

    chmap_gather_discrete(s8, 8, d, 2, 1);
    const float d2[2] = {1, 2};
    check("discrete gather 8->2 slot identity", frame_near(d, d2, 2));
    chmap_gather_discrete(s8, 8, d, 4, 1);
    const float d4[4] = {1, 2, 7, 8};
    check("discrete gather 8->4 slot identity", frame_near(d, d4, 4));
    chmap_gather_discrete(s8, 8, d, 6, 1);
    check("discrete gather 8->6 slot identity", frame_near(d, s8, 6));
    chmap_gather_discrete(s8, 8, d, 8, 1);
    check("discrete gather 8->8 slot identity", frame_near(d, s8, 8));

    const float e4[4] = {1, 2, 7, 8};
    chmap_scatter_discrete(e4, 4, d, 8, 1);
    const float x4[8] = {1, 2, 0, 0, 0, 0, 7, 8};
    check("discrete scatter 4->8 targets BL/BR slots", frame_near(d, x4, 8));

    const float e4m[12] = {1, 2, 7, 8, 11, 12, 17, 18, 21, 22, 27, 28};
    float d6m[18] = {};
    chmap_scatter_discrete(e4m, 4, d6m, 6, 3);
    const float x46m[18] = {
        1, 2, 0, 0, 7, 8,
        11, 12, 0, 0, 17, 18,
        21, 22, 0, 0, 27, 28,
    };
    check("discrete scatter 4->6 preserves every frame",
          frame_near(d6m, x46m, 18));

    const float e2[2] = {1, 2};
    chmap_scatter_discrete(e2, 2, d, 6, 1);
    const float x2[6] = {1, 2, 0, 0, 0, 0};
    check("matrix/discrete expansion uses stream-pos targets", frame_near(d, x2, 6));

    // WIN-20/56：Windows dwChannelMask 位序 <-> 引擎规范序。
    check("mask normalize accepts 5.1 back/side and 7.1 wide/surround",
          chmap_mask_normalize(6, 0x3F) == 0x3F &&
          chmap_mask_normalize(6, 0x60F) == 0x60F &&
          chmap_mask_normalize(8, 0xFF) == 0xFF &&
          chmap_mask_normalize(8, 0x63F) == 0x63F);
    check("mask normalize rejects unknown/wrong-width masks",
          chmap_mask_normalize(6, 0x33) == 0 &&
          chmap_mask_normalize(8, 0x3F) == 0 &&
          chmap_mask_normalize(6, 0x800) == 0);
    {
        float p8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        chmap_mask_permute_to_engine(p8, 8, 0x63F, 1);
        const float want8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        check("mask permute 7.1 surround identity",
              frame_near(p8, want8, 8));
        float p8w[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        chmap_mask_permute_to_engine(p8w, 8, 0xFF, 1);
        const float want8w[8] = {1, 2, 3, 4, 7, 8, 5, 6};
        check("mask permute 7.1 wide Windows -> engine order",
              frame_near(p8w, want8w, 8));
        float p6[6] = {1, 2, 3, 4, 5, 6};
        chmap_mask_permute_to_engine(p6, 6, 0x3F, 1);
        check("mask permute 5.1 back is identity into engine slots",
              frame_near(p6, p6, 6));
    }
    {
        const float canon8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        float out8[8] = {};
        chmap_mask_remap(canon8, 8, out8, 8, 0x63F, 1);
        const float wantOut8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        check("mask remap engine -> 7.1 surround identity",
              frame_near(out8, wantOut8, 8));
        float out8w[8] = {};
        chmap_mask_remap(canon8, 8, out8w, 8, 0xFF, 1);
        const float wantOut8w[8] = {1, 2, 3, 4, 7, 8, 5, 6};
        check("mask remap engine -> 7.1 wide endpoint order",
              frame_near(out8w, wantOut8w, 8));
    }

    std::printf(failures ? "NATIVE CHANNEL MAP FAILURES: %d\n" : "NATIVE CHANNEL MAP ALL PASS\n", failures);
    return failures ? 1 : 0;
}
'''


def run_native_map():
    cxx = shutil.which("g++") or shutil.which("clang++") or shutil.which("c++")
    check("native C++ compiler available", cxx is not None)
    if not cxx:
        return
    with tempfile.TemporaryDirectory(prefix="auradsp_task16_map_") as td:
        src = os.path.join(td, "channel_map_regression.cpp")
        exe = os.path.join(td, "channel_map_regression.exe")
        with open(src, "w", encoding="utf-8", newline="\n") as f:
            f.write(NATIVE)
        build = subprocess.run(
            [cxx, "-std=c++17", "-I", os.path.join(ROOT, "engine"), src,
             "-o", exe], capture_output=True, text=True, errors="replace", timeout=120)
        if build.stdout:
            sys.stdout.write(build.stdout)
        if build.stderr:
            sys.stderr.write(build.stderr)
        check("native channel-map fixture compiles", build.returncode == 0,
              f"rc={build.returncode}")
        if build.returncode != 0:
            return
        run = subprocess.run([exe], capture_output=True, text=True, errors="replace", timeout=60)
        sys.stdout.write(run.stdout)
        if run.stderr:
            sys.stderr.write(run.stderr)
        check("native channel-map fixture rc=0", run.returncode == 0,
              f"rc={run.returncode}")


def engine_fixtures():
    if not os.path.isfile(ENGINE_DLL):
        check("engine DLL present", False, ENGINE_DLL)
        return
    lib = ctypes.WinDLL(ENGINE_DLL)
    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_destroy.argtypes = [ctypes.c_void_p]
    lib.auradsp_process.argtypes = [
        ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
        ctypes.POINTER(ctypes.c_float), ctypes.c_int]
    lib.auradsp_set_param.argtypes = [
        ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32]
    lib.auradsp_set_param.restype = ctypes.c_int

    def set_int(handle, name, value):
        v = ctypes.c_int32(value)
        return lib.auradsp_set_param(
            handle, name.encode("ascii"), ctypes.byref(v), 4)

    def process(mode, fill, fl=0.125, fr=0.25, lfe=0.375):
        h = lib.auradsp_create(48000.0, 64)
        if not h:
            raise RuntimeError("auradsp_create returned null")
        try:
            for name, value in (("channels.count", 8),
                                ("channels.mode", mode),
                                ("channels.upmix_fill", fill),
                                ("limiter.enable", 0)):
                if set_int(h, name, value) != 0:
                    raise RuntimeError("set_param failed: " + name)
            src = (ctypes.c_float * (64 * 8))()
            dst = (ctypes.c_float * (64 * 8))()
            # FL != FR 且 LFE 非零：映射来源错位（左右互换、LFE 被
            # 填充/被吞）都必须在精确期望上露馅（TST1-19）。旧写法
            # FL==FR 且排除 LFE 索引 3、只验幅值阈值，错源也绿。
            for i in range(64):
                src[i * 8 + 0] = fl
                src[i * 8 + 1] = fr
                src[i * 8 + 3] = lfe
            lib.auradsp_process(h, src, dst, 64)
            return [float(v) for v in dst]
        finally:
            lib.auradsp_destroy(h)

    # mx_upmix 精确口径（L-9 2026-12-22 + RV27 ENG-08 固定能量归一）：
    # C=(L+R)*k*n、SL=L*k*n、SR=R*k*n、BL=(L-R)*0.5*n、BR=(R-L)*0.5*n，
    # FL/FR 也乘 n（n=1/sqrt(2.5)≈0.63245553）；fill=0 且源声道无活动时
    # C/SL/SR/BL/BR 写 0。Phase 0 后 LFE 有源会走离散，所以矩阵用例喂
    # FL/FR 并在干净实例上验证；LFE 直通由离散用例覆盖。
    k = 0.70710678
    n = 0.63245553
    fl, fr, lfe = 0.125, 0.25, 0.375
    matrix_cases = [
        (0, [fl * n, fr * n, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
        (1, [fl * n, fr * n, (fl + fr) * k * n, 0.0,
             fl * k * n, fr * k * n,
             fl * k * n, fr * k * n]),
    ]
    for fill, frame in matrix_cases:
        got = process(0, fill, fl, fr, 0.0)
        expected = frame * 64
        check(f"matrix upmix_fill={fill} exact 8ch frame every frame "
              f"(LFE silent in matrix, FL/FR sources)",
              len(got) == len(expected) and
              all(abs(a - b) < 1e-6 for a, b in zip(got, expected)),
              f"frame0={got[:8]} want={frame}")
    for fill in (0, 1):
        discrete = process(1, fill)
        expected = [fl, fr, 0, lfe, 0, 0, 0, 0] * 64
        check(f"discrete upmix_fill={fill} preserves slot identity",
              all(abs(a - b) < 1e-6 for a, b in zip(discrete, expected)),
              f"frame0={discrete[:8]}")

    try:
        remap = lib.auradsp_remap_channels
    except AttributeError:
        check("VM-06 shared WASAPI remap export available", False,
              "auradsp_remap_channels missing")
        return
    check("VM-06 shared WASAPI remap export available", True)
    remap.argtypes = [
        ctypes.POINTER(ctypes.c_float), ctypes.c_int,
        ctypes.POINTER(ctypes.c_float), ctypes.c_int,
        ctypes.c_int, ctypes.c_int]
    remap.restype = ctypes.c_int
    def remap_samples(values, src_ch, dst_ch, frames, mode):
        src = (ctypes.c_float * len(values))(*values)
        dst = (ctypes.c_float * (frames * dst_ch))()
        rc = remap(src, src_ch, dst, dst_ch, frames, mode)
        return rc, [float(dst[i]) for i in range(frames * dst_ch)]

    def remap_frame(dst_ch, mode):
        return remap_samples([1, 2, 3, 4, 5, 6, 7, 8],
                             8, dst_ch, 1, mode)

    k = 0.70710678
    cases = [
        ("VM-06 WASAPI 8ch -> manual 4 matrix", 4, 0,
         [1 + 3 * k, 2 + 3 * k, 7 + 5 * k, 8 + 6 * k]),
        ("VM-06 WASAPI 8ch -> manual 6 matrix", 6, 0,
         [1, 2, 3, 4, 5 + 7 * k, 6 + 8 * k]),
        ("WASAPI 8ch -> manual 2 matrix", 2, 0,
         [1 + (3 + 5 + 7) * k, 2 + (3 + 6 + 8) * k]),
        ("VM-06 WASAPI 8ch -> manual 4 discrete", 4, 1, [1, 2, 7, 8]),
        ("VM-06 WASAPI 8ch -> manual 6 discrete", 6, 1, [1, 2, 3, 4, 5, 6]),
        ("WASAPI 8ch -> manual 8 discrete", 8, 1, [1, 2, 3, 4, 5, 6, 7, 8]),
    ]
    for name, dst_ch, mode, expected in cases:
        rc, got = remap_frame(dst_ch, mode)
        check(name, rc == 0 and len(got) == len(expected) and
              all(abs(a - b) < 1e-6 for a, b in zip(got, expected)),
              f"rc={rc} got={got} want={expected}")

    # Drive the same remap ABI called by the mismatched manual WASAPI pump with
    # three frames of distinct channel identities.  In particular, Quad BL/BR
    # must land at stream slots 6/7 for 7.1 and engine slots 4/5 for 5.1.
    src4 = [100 * f + c for f in range(3) for c in (1, 2, 7, 8)]
    expected46 = [v for f in range(3)
                  for v in (100 * f + 1, 100 * f + 2, 0, 0,
                            100 * f + 7, 100 * f + 8)]
    expected48 = [v for f in range(3)
                  for v in (100 * f + 1, 100 * f + 2, 0, 0, 0, 0,
                            100 * f + 7, 100 * f + 8)]
    expansion_cases = [
        ("WASAPI manual pump ABI discrete 4ch -> 6ch, all frames",
         6, 1, expected46),
        ("WASAPI manual pump ABI discrete 4ch -> 8ch, all frames",
         8, 1, expected48),
        ("WASAPI manual pump ABI matrix 4ch -> 6ch, all frames",
         6, 0, expected46),
        ("WASAPI manual pump ABI matrix 4ch -> 8ch, all frames",
         8, 0, expected48),
    ]
    for name, dst_ch, mode, expected in expansion_cases:
        rc, got = remap_samples(src4, 4, dst_ch, 3, mode)
        check(name, rc == 0 and
              all(abs(a - b) < 1e-6 for a, b in zip(got, expected)),
              f"rc={rc} got={got} want={expected}")


def main():
    print("== smoke_asio_driver_channel_map ==")
    with open(DRIVER, encoding="utf-8") as f:
        driver = f.read()
    driver_flat = " ".join(driver.split())
    check("ASIO pump snapshots requested and active geometry together",
          "m_requestedGeometry.Load(&requested)" in driver and
          "GetActiveGeometryGuarded(&m_engineLoader, m_engine, &activeAbi)" in driver and
          "const bool geometryReady" in driver)
    check("ASIO matrix narrowing delegates chmap_fold",
          "chmap_fold(m_interleavedIn, (int)ch, m_engIn, engCh" in driver)
    check("ASIO discrete narrowing gathers and expansion scatters",
          "if (m_channelMode != 0) { if (engCh < (int)ch) { "
          "chmap_gather_discrete(m_interleavedIn, (int)ch, m_engIn, engCh, "
          "(int)m_bufferSize); } else { "
          "chmap_scatter_discrete(m_interleavedIn, (int)ch, m_engIn, engCh, "
          "(int)m_bufferSize); }" in driver_flat)
    check("ASIO output scatter preserves slot sources",
          "chmap_scatter_discrete(engOut, engCh, m_proc, (int)ch" in driver)
    # WIN-20/56: sink output maps engine canonical order to the endpoint
    # Windows dwChannelMask order (6/8-wide BL/BR vs SL/SR), never prefix-push.
    check("WIN-20 sink output remaps by endpoint dwChannelMask",
          "chmap_mask_remap(m_proc, (int)ch, m_multiOut, sinkCh" in driver and
          "sink->GetTargetChannelMask()" in driver)
    check("WIN-01 no prefix push into wider sink",
          "else if (ch <= sinkCh)" not in driver)
    with open(SINK, encoding="utf-8") as f:
        sink = f.read()
    with open(SINK_H, encoding="utf-8") as f:
        sink_h = f.read()
    check("WIN-20 sink reads and exposes mix-format dwChannelMask",
          "dwChannelMask" in sink and
          "chmap_mask_normalize(m_targetChannels" in sink and
          "GetTargetChannelMask" in sink_h)
    check("ASIO process expected geometry comes from active snapshot",
          "const auradsp_geometry expected{\n"
          "                        active.generation, active.channels, active.mode}" in driver)

    run_native_map()
    engine_fixtures()

    with open(ISOLATE, encoding="utf-8") as f:
        isolate = f.read()
    check("VM-06 manual pump delegates mismatched raw width to shared remap",
          "lib!.remapChannels(" in isolate and
          "final rawCh = rawMulti.rawCh;" in isolate and
          "if (rawCh == engineChCount)" in isolate)
    check("manual WASAPI pump reuses one full-capacity output/raw buffer",
          "final outBufEng = outPtrEng8.asTypedList(maxBlock * 8);" in isolate and
          isolate.count("outPtrEng8.asTypedList(") == 1 and
          "rawMulti.fillRaw(outBufEng, frames, engineRateInt);" in isolate and
          "writtenDevFrames = writeDevice(outSrc, outChCount);" in isolate)

    print("RESULT:", "FAIL " + ",".join(FAIL) if FAIL else "PASS")
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
