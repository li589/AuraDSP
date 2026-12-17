"""smoke_plugin_bus.py — Phase 5 bus/multichannel expansion.

Verifies:
1. VST3 host enumerates main + auxiliary input buses (sidechain).
2. Auxiliary input buses are activated and fed silence while the main bus
   carries the real stereo signal (plugin still processes audio).
3. CLAP host enumerates all audio ports and allocates auxiliary port buffers.
4. Bus metadata survives the process-host IPC boundary.

Modes: inproc (default) and process (AURA_PLUGIN_HOST_MODE=process).

直通口径（2026-12-14）：VST3 (Blue Cat PatchWork) 是直通宿主，量级/RMS
是硬断言；Kushview Element FX 空图默认输出数字静音（已在独立 ctypes
CLAP 宿主复现），其量级只作 INFO。bus/processCalls/inRms/卸载仍为硬断言。
"""
import ctypes
import json
import math
import os
import sys
import time

DLL_PATH = os.path.join(
    "core", "desktop", "windows", "out", "Release", "auradsp_engine.dll"
)
VST3_PATH = r"C:\Program Files\Common Files\VST3\Blue Cat Audio\BC PatchWork VST3.vst3"
CLAP_PATH = r"C:\Program Files\Common Files\CLAP\KV-Element-FX.clap"


def load_dll():
    dll = ctypes.CDLL(os.path.abspath(DLL_PATH))
    dll.auradsp_create.restype = ctypes.c_void_p
    dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
    dll.auradsp_plugin_scan.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    dll.auradsp_plugin_scan.restype = ctypes.c_int
    dll.auradsp_plugin_load.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
    dll.auradsp_plugin_load.restype = ctypes.c_int
    dll.auradsp_plugin_set_bypass.argtypes = [ctypes.c_void_p, ctypes.c_int]
    dll.auradsp_plugin_set_bypass.restype = ctypes.c_int
    dll.auradsp_plugin_get_bypass.argtypes = [ctypes.c_void_p]
    dll.auradsp_plugin_get_bypass.restype = ctypes.c_int
    dll.auradsp_plugin_unload.argtypes = [ctypes.c_void_p]
    dll.auradsp_plugin_unload.restype = ctypes.c_int
    dll.auradsp_plugin_get_status.argtypes = [
        ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    dll.auradsp_plugin_get_status.restype = ctypes.c_int
    dll.auradsp_process.argtypes = [
        ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
        ctypes.POINTER(ctypes.c_float), ctypes.c_int]
    return dll


def require(cond, msg):
    """显式检查（assert 会被 python -O 抹除）。"""
    if not cond:
        raise AssertionError(msg)
    return cond


def get_status(dll, handle):
    buf = ctypes.create_string_buffer(16384)
    rc = dll.auradsp_plugin_get_status(handle, buf, len(buf))
    require(rc > 0 and rc <= len(buf), "get_status rc=%s" % rc)
    return json.loads(buf.value[:rc].decode("utf-8"))


def wait_bypass_settled(dll, handle, expected, timeout=2.0):
    """set_bypass 异步发布（df92e8be/b950f62b）：解旁路要等控制线程把
    bypassReady 置回，isBypassedSlot 才会报 false。立即读延迟/跑处理块会
    把槽当成仍在旁路——门禁必须显式等就绪。"""
    deadline = time.time() + timeout
    while dll.auradsp_plugin_get_bypass(handle) != expected:
        if time.time() >= deadline:
            raise AssertionError(
                "bypass state did not settle to %d within %.1fs" % (expected, timeout))
        time.sleep(0.002)


def process_blocks(dll, handle, frames=256, blocks=16):
    n = frames * 2
    tone = [0.25 * math.sin(2.0 * math.pi * 440.0 * i / 48000.0)
            for i in range(frames)]
    interleaved = [v for sample in tone for v in (sample, sample)]
    in_arr = (ctypes.c_float * n)(*interleaved)
    out_arr = (ctypes.c_float * n)()
    for _ in range(blocks):
        dll.auradsp_process(handle, in_arr, out_arr, frames)
    return list(out_arr)


def _check_format(dll, handle, path, label, blocks, want, expect_audio,
                  audio_reason):
    """单格式 bus 检查；无论断言成败，finally 都 unload（不泄漏
    进程外宿主占槽）。want: (inputs, outputs, aux_in, aux_out) 下限。

    expect_audio: 该插件是否应直通音频（插件自身属性，非宿主保证）。
    False 时量级/RMS 只打印 INFO；bus/processCalls/inRms/有限输出/卸载
    仍是硬断言。
    """
    loaded = False
    try:
        require(dll.auradsp_plugin_load(
            handle, path.encode("utf-8"), b"") == 1,
            "%s load failed" % label)
        loaded = True
        # P-041 挂载即旁路：显式解旁路（旁路槽不进路径，bus 处理测不到）。
        require(dll.auradsp_plugin_set_bypass(handle, 0) == 1,
                "%s set_bypass(0)" % label)
        wait_bypass_settled(dll, handle, 0)
        status = get_status(dll, handle)
        bus = status.get("busInfo") or {}
        print(f"  {label} busInfo: {bus}")
        require(bus.get("inputs", 0) >= want[0],
                "%s expected >=%d input buses/ports" % (label, want[0]))
        require(bus.get("outputs", 0) >= want[1],
                "%s expected >=%d output buses/ports" % (label, want[1]))
        require(bus.get("auxInputs", 0) >= want[2],
                "%s expected >=%d active auxiliary inputs" % (label, want[2]))
        if want[3]:
            require(bus.get("auxOutputs", 0) >= want[3],
                    "%s expected >=%d auxiliary outputs" % (label, want[3]))
        require(bus.get("mainInChannels") == 2,
                "%s main input bus should be stereo" % label)
        require(bus.get("mainOutChannels") == 2,
                "%s main output bus should be stereo" % label)

        out = process_blocks(dll, handle, blocks=blocks)
        require(all(math.isfinite(v) and abs(v) < 10.0 for v in out),
                "%s non-finite plugin output" % label)
        peak = max(abs(v) for v in out)
        print(f"  {label} processed peak = {peak:.6f}")
        status = get_status(dll, handle)
        in_rms = status.get("inRms", 0)
        out_rms = status.get("outRms", 0)
        # 引擎侧硬保证：输入确实到达槽（0.25 正弦 inRms≈0.176）。
        require(in_rms > 0.1,
                "%s engine input did not reach the slot (inRms=%s)"
                % (label, in_rms))
        if expect_audio:
            # 直通是插件契约：输入 0.25 幅正弦，峰值/RMS 须同量级，
            # 1e-3 挡不住衰减回归。
            require(0.02 <= peak <= 2.0,
                    "%s main bus audio peak magnitude (peak=%s)"
                    % (label, peak))
            require(out_rms > 0.01,
                    "%s output RMS is silent" % label)
        else:
            print(f"  [INFO] {label}: pass-through not expected "
                  f"({audio_reason}); observed peak={peak:.6f} "
                  f"outRms={out_rms}")
        require(status.get("processCalls", 0) >= blocks,
                "%s plugin process was not called" % label)
    finally:
        if loaded:
            rc = dll.auradsp_plugin_unload(handle)
            require(rc == 1, "%s unload rc=%s" % (label, rc))


def check_vst3(dll, handle):
    _check_format(dll, handle, VST3_PATH, "VST3", 16, (2, 1, 1, 0), True,
                  "Blue Cat PatchWork is a pass-through host")


def check_clap(dll, handle):
    _check_format(dll, handle, CLAP_PATH, "CLAP", 8, (2, 2, 1, 1), False,
                  "Kushview Element FX boots with an empty patch; its main "
                  "output is digital silence by design (reproduced in an "
                  "engine-independent ctypes CLAP host)")


def main():
    mode = os.environ.get("AURA_PLUGIN_HOST_MODE", "inproc")
    print(f"=== smoke_plugin_bus ({mode} mode) ===")
    formats = [("VST3", VST3_PATH, check_vst3),
               ("CLAP", CLAP_PATH, check_clap)]
    present = [(fmt, fn) for fmt, path, fn in formats
               if os.path.exists(path)]
    skipped = [fmt for fmt, path, _fn in formats
               if not os.path.exists(path)]
    for fmt in skipped:
        print(f"  [SKIP] {fmt} bus test plugin not installed")
    if not present:
        print("[SKIP] no bus test plugin installed")
        return 2
    if not os.path.exists(DLL_PATH):
        print(f"[FAIL] bus plugin installed but engine DLL missing: {DLL_PATH}")
        return 1

    dll = load_dll()
    handle = dll.auradsp_create(48000.0, 1024)
    require(handle, "auradsp_create failed")
    try:
        require(dll.auradsp_plugin_scan(handle, b"", 0) > 0, "scan failed")
        for _fmt, fn in present:
            fn(dll, handle)
    finally:
        dll.auradsp_destroy(handle)
    if skipped:
        # 主契约 = VST3+CLAP 双格式 bus 行为；缺任一格式即整覆盖未完成，
        # 按 T14 计整脚本 SKIP（rc=2），不得用 PARTIAL PASS 冒充全绿。
        print("PARTIAL: bus/multichannel smoke OK for %s; "
              "not installed: %s"
              % (",".join(fmt for fmt, _ in present), ",".join(skipped)))
        return 2
    print("ALL TESTS PASSED: bus/multichannel smoke OK (VST3+CLAP)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
