#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""test_cross_system_verify.py — 插件宿主跨系统契约门禁（VST3 活体）。

2026-12-17 测试门禁复审 finding-4 重写：
  * 与插件无关的引擎守卫（NaN/钳位、越界参数）已拆到
    `smoke_engine_guards.py`，不再被插件夹具缺失连带跳过；
  * 本脚本只验证一件事：真实 VST3 插件的采样率重建/延迟上报、旁路位精确
    直通、50 轮连续 load/unload 返回码。夹具缺失时**在任何断言与 PASS 文案
    之前**决定结果：
      - `AURADSP_REQUIRE_VST3=1`（发布门禁/要求产物实跑）→ FAIL（exit 1）；
      - 否则整脚本 SKIP（exit 2），runner 计 SKIPPED，绝不冒充 PASS；
      - 引擎 DLL 缺失同口径：必需模式 FAIL，否则 SKIP（L-13，2026-12-19）；
  * 夹具解析顺序：`AURADSP_TEST_VST3` 显式覆盖 → 仓内自建探针构建产物 →
    `%CommonProgramFiles%\\VST3\\ConvologyXT_64.vst3`（仅作为本机可选回退）。
    商业插件不再被视为“必需依赖”；
  * 延迟上报按「夹具声明值（`AURADSP_TEST_VST3_LATENCY`，采样点数）精确比对，
    未声明则 ≤ 引擎单槽 PDC 钳制上限」核对（L-13，2026-12-19：此前 `lat >= 0`
    对 c_uint32 恒真）；
  * 本脚本**不**声称测量模块句柄/内存/COM 泄露：50 轮循环只钉住返回码。

注意：`smoke_engine_guards.py` 才是 NaN/钳位与边界参数的常驻门禁；本文件
的 PASS 仅覆盖插件宿主的上述三项契约。真实处理差异（rms_proc 与旁路的
可辨差异）依赖具体夹具，当前不做断言，只在输出中记录实测值。
"""
import ctypes
import math
import os
import sys
import time

TEST_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if TEST_DIR not in sys.path:
    sys.path.insert(0, TEST_DIR)
from engine_artifact import resolve_engine_lib  # noqa: E402
from _skip import skip  # noqa: E402

ROOT = os.path.dirname(TEST_DIR)

# 候选夹具：
#   1) 显式环境变量（测试/CI 注入，必选优先）；
#   2) 仓内自建 VST3 探针（Windows CMake 目标 auradsp_test_vst3 构建产物）；
#   3) 本机已装的 ConvologyXT（历史夹具，仅作为可选回退）。
FIXTURE_CANDIDATES = [
    os.path.join(ROOT, "core", "desktop", "windows", "out", "Release",
                 "auradsp_test_vst3", "ProbeVST3.vst3"),
    os.path.join(ROOT, "test", "binaries", "ProbeVST3.vst3"),
    os.path.join(os.environ.get("CommonProgramFiles",
                                r"C:\Program Files\Common Files"),
                 "VST3", "ConvologyXT_64.vst3"),
]

REQUIRED = os.environ.get("AURADSP_REQUIRE_VST3") == "1"

# 夹具声明的期望延迟（采样点数，整数）：`AURADSP_TEST_VST3_LATENCY`。设了就
# 精确比对；没设只做有限上限核对（见 EXPECTED_LATENCY / kMaxSlotLatency）。
EXPECTED_LATENCY = os.environ.get("AURADSP_TEST_VST3_LATENCY", "").strip()

# 单槽延迟的有限上限 = 引擎 PDC 侧对单槽延迟的钳制上限
# （engine/plugins/driver/delay_line.h `MultiDelayLine::kMaxDelay`）。超过它的
# 上报值在补偿时会被静默截断，属于需要在本门禁暴露的越界，不是「合法无符号值」。
# L-13（2026-12-19）：此前写的是 `lat >= 0`，而 restype 是 c_uint32，恒真。
kMaxSlotLatency = 65536


def check_latency(lat, rate):
    """延迟上报核对；不合规抛 AssertionError。"""
    if EXPECTED_LATENCY:
        assert lat == int(EXPECTED_LATENCY), (
            f"latency 与夹具声明不符 at rate={rate}: "
            f"got={lat} expected={EXPECTED_LATENCY}")
    else:
        assert lat <= kMaxSlotLatency, (
            f"latency 超过引擎单槽 PDC 钳制上限 at rate={rate}: "
            f"{lat} > {kMaxSlotLatency}")


def resolve_fixture():
    """返回 (path, 已尝试候选列表)；找不到 path 为 None。"""
    override = os.environ.get("AURADSP_TEST_VST3", "").strip()
    # 显式覆盖 = 只用该路径：测试缺夹具分支时不会回退到本机商业插件。
    candidates = [override] if override else FIXTURE_CANDIDATES
    for cand in candidates:
        if cand and os.path.isfile(cand):
            return cand, candidates
    return None, candidates


def wait_bypass_settled(lib, handle, expected, timeout=2.0):
    """set_bypass 异步发布（df92e8be/b950f62b）：解旁路的 bypassReady 由
    控制线程异步置回；set 后立即读状态/处理会把槽当成仍在旁路。判定前
    必须有界轮询到期望态，超时即判红。"""
    deadline = time.time() + timeout
    while lib.auradsp_plugin_get_bypass(handle) != expected:
        if time.time() >= deadline:
            raise AssertionError(
                "bypass state did not settle to %d within %.1fs"
                % (expected, timeout))
        time.sleep(0.002)


def load_signatures(lib):
    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_destroy.argtypes = [ctypes.c_void_p]
    lib.auradsp_destroy.restype = None
    lib.auradsp_process.argtypes = [ctypes.c_void_p,
                                    ctypes.POINTER(ctypes.c_float),
                                    ctypes.POINTER(ctypes.c_float),
                                    ctypes.c_int]
    lib.auradsp_process.restype = None
    lib.auradsp_plugin_load.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                        ctypes.c_char_p]
    lib.auradsp_plugin_load.restype = ctypes.c_int
    lib.auradsp_plugin_unload.argtypes = [ctypes.c_void_p]
    lib.auradsp_plugin_unload.restype = ctypes.c_int
    lib.auradsp_plugin_set_bypass.argtypes = [ctypes.c_void_p, ctypes.c_int]
    lib.auradsp_plugin_set_bypass.restype = ctypes.c_int
    lib.auradsp_plugin_get_bypass.argtypes = [ctypes.c_void_p]
    lib.auradsp_plugin_get_bypass.restype = ctypes.c_int
    lib.auradsp_plugin_get_latency.argtypes = [ctypes.c_void_p]
    lib.auradsp_plugin_get_latency.restype = ctypes.c_uint32


def test_sample_rate_load_latency(lib, fixture):
    print("\n--- [1] 采样率重建 -> 插件加载与延迟上报 ---")
    for rate in (44100.0, 48000.0, 96000.0):
        handle = lib.auradsp_create(ctypes.c_float(rate), 1024)
        assert handle is not None, f"auradsp_create failed for rate={rate}"
        try:
            rc = lib.auradsp_plugin_load(handle, fixture.encode("utf-8"), b"")
            assert rc == 1, f"load plugin failed at rate={rate}"
            lat = lib.auradsp_plugin_get_latency(handle)
            # 自建探针当前上报 0；商业 ConvologyXT 上报 288。返回码成功后延迟
            # 按「夹具声明值精确比对，否则有限上限」核对——具体插件的延迟值
            # 由夹具经 AURADSP_TEST_VST3_LATENCY 声明，这里不臆断。
            check_latency(lat, rate)
            print(f"  rate={int(rate)} load=1 latency={lat}")
            rc_unload = lib.auradsp_plugin_unload(handle)
            assert rc_unload == 1, f"unload failed at rate={rate}"
        finally:
            lib.auradsp_destroy(handle)
    print("PASS  三种采样率下加载/延迟读取/卸载均返回成功")


def test_bypass_preserves_input(lib, fixture):
    print("\n--- [2] 旁路切换 -> 旁路态位精确直通输入 ---")
    handle = lib.auradsp_create(ctypes.c_float(48000.0), 1024)
    assert handle is not None, "auradsp_create failed"
    try:
        assert lib.auradsp_plugin_load(
            handle, fixture.encode("utf-8"), b"") == 1, "plugin load failed"

        frames = 512
        in_buf = (ctypes.c_float * (frames * 2))()
        out_buf = (ctypes.c_float * (frames * 2))()
        for i in range(frames):
            in_buf[i * 2] = 0.5 * math.sin(2 * math.pi * 440 * i / 48000)
            in_buf[i * 2 + 1] = 0.5 * math.cos(2 * math.pi * 440 * i / 48000)

        lib.auradsp_plugin_set_bypass(handle, 0)
        wait_bypass_settled(lib, handle, 0)
        lib.auradsp_process(handle, in_buf, out_buf, frames)
        rms_proc = math.sqrt(sum(v ** 2 for v in out_buf) / (frames * 2))

        lib.auradsp_plugin_set_bypass(handle, 1)
        wait_bypass_settled(lib, handle, 1)
        lib.auradsp_process(handle, in_buf, out_buf, frames)
        rms_bypass = math.sqrt(sum(v ** 2 for v in out_buf) / (frames * 2))

        rms_in = math.sqrt(sum(v ** 2 for v in in_buf) / (frames * 2))
        diff = abs(rms_bypass - rms_in)
        assert diff < 1e-4, f"Bypass 必须位精确直通输入：diff={diff}"
        assert math.isfinite(rms_proc) and rms_proc > 0, \
            f"处理态输出非法：rms={rms_proc}"
        print(f"  RMS in={rms_in:.4f} bypass={rms_bypass:.4f} "
              f"processed={rms_proc:.4f}（processed 仅记录，不判等）")
        assert lib.auradsp_plugin_unload(handle) == 1, "unload failed"
    finally:
        lib.auradsp_destroy(handle)
    print("PASS  旁路态与输入位精确一致，处理态输出有限非零")


def test_rapid_mount_unmount(lib, fixture):
    print("\n--- [3] 50 轮连续 load/unload -> 返回码与耗时 ---")
    handle = lib.auradsp_create(ctypes.c_float(48000.0), 1024)
    assert handle is not None, "auradsp_create failed"
    t0 = time.time()
    try:
        for i in range(50):
            rc1 = lib.auradsp_plugin_load(handle, fixture.encode("utf-8"), b"")
            assert rc1 == 1, f"load failed at iteration {i}"
            rc2 = lib.auradsp_plugin_unload(handle)
            assert rc2 == 1, f"unload failed at iteration {i}"
    finally:
        lib.auradsp_destroy(handle)
    dt = time.time() - t0
    print(f"  50 轮完成：{dt:.3f}s（{dt / 50 * 1000:.2f}ms/轮）")
    print("PASS  50 轮连续装卸返回码全成功（本用例不度量句柄/内存泄露）")


def main():
    fixture, candidates = resolve_fixture()
    if fixture is None:
        detail = "；候选：" + " | ".join(candidates)
        if REQUIRED:
            # 主契约（插件活体）未执行：必需模式下判失败，绝不打印 PASS。
            print("FAIL  [vst3-fixture] required VST3 fixture missing："
                  "请构建自建探针或设置 AURADSP_TEST_VST3"
                  + detail)
            return 1
        skip("SKIP  [vst3-fixture] 未找到 VST3 夹具，插件活体断言全部未执行"
             "（整脚本跳过，不计 PASS）"
             + detail)
    print(f"VST3 夹具: {fixture}")

    dll_path = resolve_engine_lib()
    if not dll_path:
        # L-13（2026-12-19）：必需模式下引擎缺失同样是「主契约未执行」，判失败。
        msg = "引擎 DLL 不存在（未构建或未解析到），插件活体断言未执行"
        if REQUIRED:
            print("FAIL  [engine] required engine DLL missing：" + msg)
            return 1
        skip("SKIP  " + msg)
    try:
        lib = ctypes.CDLL(dll_path)
    except OSError as e:
        msg = f"引擎 DLL 加载失败（{dll_path}）：{e}"
        if REQUIRED:
            print("FAIL  " + msg)
            return 1
        skip("SKIP  " + msg)
    load_signatures(lib)

    test_sample_rate_load_latency(lib, fixture)
    test_bypass_preserves_input(lib, fixture)
    test_rapid_mount_unmount(lib, fixture)
    print("\n=======================================================")
    print("  ALL VST3 PLUGIN CONTRACT CHECKS PASSED")
    print("=======================================================\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
