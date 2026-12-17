#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_engine_guards.py — 引擎防御层（NaN/Inf 清洗与 ±10 钳位、越界参数）回归。

从 `test_cross_system_verify.py` 拆出（2026-12-17 测试门禁复审 finding-4）：
原来「引擎守卫」断言与「商业/自建 VST3 插件」断言写在同一个脚本里，插件
夹具缺失时整脚本被计 SKIP（或更早的版本直接打印 PASS），导致这些**与插件
无关、本可无条件执行**的引擎断言被一起吞掉。拆分后本脚本只依赖
`auradsp_engine.dll`：

  1. 注入 NaN / Inf / 爆音大样本 → 输出无 NaN/Inf 且被钳位到 [-10, +10]；
  2. 越界 index、max_len<=1、空指针路径 → 返回安全错误码，不崩溃不死锁。

引擎 DLL 缺失时整脚本 SKIP（exit 2）；引擎存在但断言失败 exit 1。
"""
import ctypes
import math
import os
import sys

TEST_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if TEST_DIR not in sys.path:
    sys.path.insert(0, TEST_DIR)
from engine_artifact import resolve_engine_lib  # noqa: E402


def fail(message):
    print("FAIL  " + message)
    return 1


def test_nan_and_clamp_guard(lib):
    print("\n--- [1] 注入 NaN / Inf / 爆音大样本 -> 清洗与 [-10, +10] 钳位 ---")
    handle = lib.auradsp_create(ctypes.c_float(48000.0), 1024)
    if not handle:
        return fail("auradsp_create 失败")

    frames = 128
    in_buf = (ctypes.c_float * (frames * 2))()
    out_buf = (ctypes.c_float * (frames * 2))()
    for i in range(frames):
        in_buf[i * 2] = 999.0 if i % 2 == 0 else -999.0
        in_buf[i * 2 + 1] = (float('nan') if i == 10 else
                             (float('inf') if i == 20 else 0.5))

    lib.auradsp_process(handle, in_buf, out_buf, frames)
    lib.auradsp_destroy(handle)

    for i in range(frames * 2):
        val = out_buf[i]
        if math.isnan(val):
            return fail(f"输出含 NaN（index={i}）")
        if math.isinf(val):
            return fail(f"输出含 Inf（index={i}）")
        if not (-10.0 <= val <= 10.0):
            return fail(f"输出越界 [-10, 10]：val={val} at {i}")
    print("PASS  NaN/Inf 已清洗且音频钳位在 [-10, 10]，未崩溃")
    return 0


def test_boundary_parameters(lib):
    print("\n--- [2] 越界 index / 小缓冲 / 空指针 -> 安全错误码 ---")
    handle = lib.auradsp_create(ctypes.c_float(48000.0), 1024)
    if not handle:
        return fail("auradsp_create 失败")

    rc = 0
    try:
        buf = ctypes.create_string_buffer(4096)
        written = lib.auradsp_plugin_get_item(handle, -1, buf, 4096)
        if written != 0:
            rc = fail(f"负 index 应返回 0，实得 {written}")

        written2 = lib.auradsp_plugin_get_item(handle, 999999, buf, 4096)
        if written2 <= 0:
            rc = fail(f"超大越界 index 应安全返回非零 JSON，实得 {written2}")
        elif b"{}" not in buf.value:
            rc = fail(f"越界 index 期望 '{{}}'，实得 {buf.value!r}")

        small_buf = ctypes.create_string_buffer(2)
        w_small = lib.auradsp_plugin_get_status(handle, small_buf, 1)
        if w_small != 0:
            rc = fail(f"max_len<=1 应返回 0，实得 {w_small}")

        rc_null = lib.auradsp_plugin_load(handle, None, None)
        if rc_null != 0:
            rc = fail(f"空指针路径应返回 0，实得 {rc_null}")
    finally:
        lib.auradsp_destroy(handle)

    if rc == 0:
        print("PASS  越界与边界参数守卫全部验证通过")
    return rc


def main():
    # TST1-24：resolve_engine_lib 缺失时返回 None，环境变量错位判 FAIL。
    dll_path = resolve_engine_lib()
    if not dll_path:
        print("SKIP（auradsp_engine.dll 不存在：未构建或未解析到，整脚本跳过）")
        return 2
    try:
        lib = ctypes.CDLL(dll_path)
    except OSError as e:
        return fail(f"引擎 DLL 加载失败（{dll_path}）：{e}")

    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_destroy.argtypes = [ctypes.c_void_p]
    lib.auradsp_destroy.restype = None
    lib.auradsp_process.argtypes = [ctypes.c_void_p,
                                    ctypes.POINTER(ctypes.c_float),
                                    ctypes.POINTER(ctypes.c_float),
                                    ctypes.c_int]
    lib.auradsp_process.restype = None
    lib.auradsp_plugin_get_item.argtypes = [ctypes.c_void_p, ctypes.c_int,
                                            ctypes.c_char_p, ctypes.c_int]
    lib.auradsp_plugin_get_item.restype = ctypes.c_int
    lib.auradsp_plugin_get_status.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                              ctypes.c_int]
    lib.auradsp_plugin_get_status.restype = ctypes.c_int
    lib.auradsp_plugin_load.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                        ctypes.c_char_p]
    lib.auradsp_plugin_load.restype = ctypes.c_int

    print(f"引擎: {dll_path}")
    rc = test_nan_and_clamp_guard(lib)
    if rc:
        return rc
    rc = test_boundary_parameters(lib)
    if rc:
        return rc
    print("\n=======================================================")
    print("  ENGINE GUARDS PASS（NaN/钳位 + 边界参数）")
    print("=======================================================\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
