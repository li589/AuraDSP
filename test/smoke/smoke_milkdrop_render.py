#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_milkdrop_render.py — 内置 MilkDrop 预设「真能出画面」的运行时实证。

为什么需要这个门禁
------------------
2026-12-14 业主反馈「所有预设都是黑的」。排查发现**两件事同时成立**：

1. 预设本身确实有 bug——`texsize` 在 comp shader 域不存在（只在 warp 侧）、
   局部变量误用 projectM 保留宏 `ang`、基础色直接乘 q11（静音时 q11=0
   → 整幅纯黑）。这些在静态检查里可以抓（见 tools/gen/check_milkdrop_presets.py）。

2. **测试方法本身也会造假象**：在同一个 projectM 实例里连续 load 多个预设，
   过渡动画尚未结束就采样，抓到的过渡中间帧看起来就是黑屏。
   业主明确要求：「测试 milk 脚本时一开始检测到的不是 projectM 的启动动画」。

因此本用例的判定口径是：
  * 每个预设用**全新实例**（不复用，避免上一个预设立场残留）；
  * 加载后**等到过渡结束**（连续多次采样的色彩数稳定）才开始判定；
  * 判据用「独特色彩数 + 平均亮度」，而不是「非黑像素比例」——
    projectM 的 idle 过渡本身就很亮，比例判据会把过渡误判成预设生效。

产物经环境变量定位；未设置时整脚本 SKIP 退出 2（T11/T14）。
  AURADSP_PM_BRIDGE_DLL  桥 DLL 路径
  AURADSP_PM_SDK_BIN     projectM-4.dll 所在目录
仅 Windows 有意义。
"""
from __future__ import annotations

import ctypes
import os
import pathlib
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
MILK = ROOT / "assets" / "milkdrop"

W = H = 96
SETTLE_MAX_S = 2.5
SETTLE_SAMPLES = 3


def _resolve_from_toolchain() -> tuple[str, str]:
    """未设环境变量时按 toolchain.json 的 artifacts 段自动解析。

    业主口径（2026-12-15）：跑测试不该要求先在命令行设一堆环境变量。
    解析不到就返回空串，调用方维持 SKIP 语义。
    """
    try:
        import sys as _sys
        tools_lib = str(ROOT / "tools" / "lib")
        if tools_lib not in _sys.path:
            _sys.path.insert(0, tools_lib)
        import toolchain  # noqa: PLC0415

        return (toolchain.resolve_artifact("projectm_bridge"),
                toolchain.resolve_artifact("projectm_sdk_bin"))
    except Exception:  # noqa: BLE001
        return "", ""


def frame_stats(px: bytes) -> tuple[int, float]:
    """返回 RGB 独特色数与不含 alpha 的平均亮度。

    回读格式固定为 RGBA8；把 alpha=255 计入均值会给每像素增加约
    63.75，导致很暗但颜色数较多的帧绕过 mean<18 的黑屏判据。
    """
    if not px or len(px) % 4:
        return 0, 0.0
    rgb_sum = 0
    uniq: set[bytes] = set()
    for i in range(0, len(px), 4):
        rgb = px[i:i + 3]
        uniq.add(rgb)
        rgb_sum += rgb[0] + rgb[1] + rgb[2]
    pixel_count = len(px) // 4
    return len(uniq), rgb_sum / (pixel_count * 3)


def main() -> int:
    bridge = os.environ.get("AURADSP_PM_BRIDGE_DLL", "")
    sdk_bin = os.environ.get("AURADSP_PM_SDK_BIN", "")
    if not bridge or not sdk_bin:
        auto_bridge, auto_sdk = _resolve_from_toolchain()
        bridge = bridge or auto_bridge
        sdk_bin = sdk_bin or auto_sdk
        if bridge and sdk_bin:
            print(f"[milkdrop-render] 自动解析产物：{bridge}")
    if not bridge or not sdk_bin:
        print("SKIP: 未设置 AURADSP_PM_BRIDGE_DLL / AURADSP_PM_SDK_BIN，"
              "且 toolchain.json 未解析到（整脚本跳过，未执行渲染断言）")
        return 2
    if not pathlib.Path(bridge).is_file():
        print(f"SKIP: 找不到桥 {bridge}")
        return 2

    os.add_dll_directory(os.path.abspath(sdk_bin))
    dll = ctypes.CDLL(os.path.abspath(bridge))
    # ABI（2026-12-17 复审修正）：按 projectm_bridge_api.h 现行签名声明，
    # 此前漏传 create 的第三个参数 fps、render_pixels 多传 4 个整型。
    dll.auradsp_projectm_create.restype = ctypes.c_void_p
    dll.auradsp_projectm_create.argtypes = [ctypes.c_int, ctypes.c_int,
                                            ctypes.c_float]
    dll.auradsp_projectm_load_preset.restype = ctypes.c_int
    dll.auradsp_projectm_load_preset.argtypes = [ctypes.c_void_p,
                                                 ctypes.c_char_p]
    dll.auradsp_projectm_render_pixels.restype = ctypes.c_int
    dll.auradsp_projectm_render_pixels.argtypes = [
        ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint8)]
    dll.auradsp_projectm_destroy.restype = ctypes.c_int
    dll.auradsp_projectm_destroy.argtypes = [ctypes.c_void_p]

    files = sorted(MILK.rglob("*.milk"))
    if not files:
        print(f"SKIP: {MILK} 下没有预设")
        return 2

    fails: list[str] = []
    print(f"[milkdrop-render] 逐个用全新实例加载 {len(files)} 个预设")
    print(f"{'预设':<34} {'rc':>3} {'独特色':>7} {'均值':>7}  判定")
    print("-" * 68)

    for f in files:
        handle = dll.auradsp_projectm_create(W, H, 60.0)
        if not handle:
            fails.append(f"{f.name}: create 失败")
            continue
        buf = (ctypes.c_uint8 * (W * H * 4))()
        try:
            rc = dll.auradsp_projectm_load_preset(handle,
                                                  str(f).encode("utf-8"))
            # 等过渡结束：色彩数连续多次稳定才认定画面已就位
            t0 = time.time()
            prev = None
            stable = 0
            px = b""
            while time.time() - t0 < SETTLE_MAX_S:
                dll.auradsp_projectm_render_pixels(handle, buf)
                px = bytes(buf)
                uniq, _mean = frame_stats(px)
                if prev is not None and abs(uniq - prev) <= max(2, uniq // 50):
                    stable += 1
                    if stable >= SETTLE_SAMPLES:
                        break
                else:
                    stable = 0
                prev = uniq
                time.sleep(0.06)
        finally:
            dll.auradsp_projectm_destroy(handle)

        uniq, mean = frame_stats(px)
        # 判据：颜色太少 = 纯色/黑屏；太暗 = 视觉上等同黑屏
        bad = uniq <= 3 or mean < 18.0
        verdict = "黑屏" if uniq <= 3 else ("过暗" if mean < 18.0 else "OK")
        if bad or rc != 0:
            fails.append(f"{f.parent.name}/{f.name}: rc={rc} "
                         f"独特色={uniq} 均值={mean:.1f}")
            print(f"{f.parent.name + '/' + f.name:<34} {rc:>3} "
                  f"{uniq:>7} {mean:>7.1f}  {verdict}")

    print("-" * 68)
    if fails:
        print(f"smoke_milkdrop_render: FAIL ({len(fails)}/{len(files)})")
        for x in fails[:12]:
            print(f"   {x}")
        return 1
    print(f"smoke_milkdrop_render: all {len(files)} presets render OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
