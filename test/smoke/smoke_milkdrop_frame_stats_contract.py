#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_milkdrop_frame_stats_contract.py — 帧统计纯函数契约（finding-8 回归）。

背景（2026-12-17 测试门禁复审 finding-8）：`smoke_milkdrop_render.py` 的
黑屏判据曾用 `mean = sum(px)/len(px)`（把 RGBA 的 alpha 计入），主路径
alpha=255 时均值恒 ≥63.75，`mean<18` 对任何帧都不成立，很暗但颜色数 >3
的帧会绕过亮度判据。修复改为只统计 RGB 三通道。

本文件把 `frame_stats()` 的契约钉死为**跨平台纯函数回归**（不依赖
projectM 桥/DLL/GPU/显示），因此 Linux CI 也能跑（原渲染 smoke 是
Windows-only，抓不到这一层）：

  * 黑帧 → (1, 0.0)；
  * alpha 不参与统计：同 RGB 不同 alpha 结果完全一致；
  * 4 个很暗 RGB 帧 → uniq=4、mean≈11.5（旧公式会得 64.875 而误判 OK）；
  * 亮帧 → 不被亮度判据拦截（正向对照，防「一切皆黑」）；
  * 非 4 倍数长度 → fail-closed；
  * 反向对照：旧公式在该反例上确实 >18，证明本用例有判别力。
"""
import importlib.util
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TARGET = os.path.join(ROOT, "test", "smoke", "smoke_milkdrop_render.py")
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def load_module():
    spec = importlib.util.spec_from_file_location("milkdrop_render_contract", TARGET)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)  # 只执行模块级常量/函数定义，不跑 main()
    return mod


def main():
    mod = load_module()
    stats = mod.frame_stats

    # 1. 不透明纯黑帧
    black = bytes([0, 0, 0, 255]) * 16
    uniq, mean = stats(black)
    check("不透明纯黑帧 uniq=1", uniq == 1, f"got {uniq}")
    check("不透明纯黑帧 mean=0.0", abs(mean - 0.0) < 1e-9, f"got {mean}")

    # 2. alpha 独立：同 RGB、alpha 0 vs 255 必须完全一致
    rgb = b"".join(bytes([v, v, v]) for v in (10, 11, 12, 13)) * 4
    alpha0 = b"".join(bytes([v, v, v, 0]) for v in (10, 11, 12, 13)) * 4
    alpha255 = b"".join(bytes([v, v, v, 255]) for v in (10, 11, 12, 13)) * 4
    check("alpha=0 与 alpha=255 的 RGB 均值一致",
          abs(stats(alpha0)[1] - stats(alpha255)[1]) < 1e-9)
    check("alpha 不改变颜色去重数",
          stats(alpha0)[0] == stats(alpha255)[0] == 4)

    # 3. 很暗但 4 种 RGB：修复后应被判「过暗」；旧公式会误判 OK。
    uniq255, mean255 = stats(alpha255)
    check("很暗 4 色帧 uniq=4", uniq255 == 4, f"got {uniq255}")
    check("很暗 4 色帧 RGB 均值≈11.5", abs(mean255 - 11.5) < 1e-9,
          f"got {mean255}")
    check("很暗 4 色帧命中 mean<18 判据（修复目标）", mean255 < 18.0)
    # 反向对照：旧实现（含 alpha 的全字节均值）在该反例上 >18，
    # 证明本用例对 finding-8 的旧公式有判别力，而不是恒绿。
    old_mean = sum(alpha255) / len(alpha255)
    check("反向对照：旧 alpha 均值公式 >18（会漏判）", old_mean > 18.0,
          f"old={old_mean}")

    # 4. 正向对照：够亮的多色帧不应被亮度判据拦截
    bright = b"".join(bytes([v, v, v, 255]) for v in (80, 81, 82, 83)) * 4
    uniq_b, mean_b = stats(bright)
    check("亮帧 uniq>3", uniq_b == 4, f"got {uniq_b}")
    check("亮帧 mean>=18（不误判黑）", mean_b >= 18.0, f"got {mean_b}")

    # 5. fail-closed：空/非 4 倍数输入
    check("空输入 fail-closed", stats(b"") == (0, 0.0))
    check("长度非 4 倍数 fail-closed", stats(b"\x00" * 7) == (0, 0.0))

    # 6. 判据组合（与 smoke_milkdrop_render main() 内 bad 判据一致）
    def is_bad(u, m):
        return u <= 3 or m < 18.0

    check("组合判据：暗帧判黑、亮帧通过",
          is_bad(uniq255, mean255) and not is_bad(uniq_b, mean_b))

    print()
    if FAIL:
        print("milkdrop frame stats contract FAILURES:", FAIL)
        return 1
    print("milkdrop frame stats contract: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
