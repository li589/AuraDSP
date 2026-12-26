#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""installer/pack.py - 统一打包入口（pack --platform <p>）。

用法：
  python tools/run.py pack --platform windows [参数...]
  python tools/run.py pack --platform linux [参数...]
  python tools/run.py pack --platform android [参数...]

  python tools/run.py pack-windows [参数...]   # 等价别名
  python tools/run.py pack-linux [参数...]     # 等价别名
  python tools/run.py pack-android [参数...]   # 等价别名

本入口只负责解析 --platform 并把其余参数原样透传给对应平台打包 CLI
（installer/packkit/<platform>/cli.py）。平台专属参数与默认值保持不变。
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

_INSTALLER_DIR = Path(__file__).resolve().parent
_ROOT_DIR = _INSTALLER_DIR.parent
for _p in (str(_INSTALLER_DIR), str(_ROOT_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

PLATFORMS = ("windows", "linux", "android")

HELP_TEXT = """用法:
  python tools/run.py pack --platform <windows|linux|android> [参数...]
  python tools/run.py pack-<windows|linux|android> [参数...]   # 等价别名

统一入口按 --platform 分派到对应平台打包 CLI，平台专属参数原样透传。
  windows  packkit.windows.cli  （driver/portable/setup/staging/verify）
  linux    packkit.linux.cli    （deb/driver/AppImage/portable）
  android  packkit.android.cli  （APK/AAB/KSU）

常用示例:
  python tools/run.py pack --platform windows --mode all --signature-mode test --sha256sums
  python tools/run.py pack --platform linux --build
  python tools/run.py pack --platform android --build --ksu require

一键构建并打包统一使用 --build（Windows 等价 --build-staging --build-installer）。
--config Release|Debug 在三端打包入口同名同义；Windows 的 --build-type 为兼容别名。
"""


def _host_platform() -> str:
    if os.name == "nt":
        return "windows"
    if sys.platform.startswith("linux"):
        return "linux"
    return "mac"


def _extract_platform(argv: list[str]) -> tuple[str | None, list[str]]:
    platform: str | None = None
    rest: list[str] = []
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in ("--platform", "-p"):
            if i + 1 >= len(argv):
                raise ValueError("--platform 缺少取值（windows/linux/android）")
            platform = argv[i + 1].strip().lower()
            i += 2
            continue
        if arg.startswith("--platform="):
            platform = arg.split("=", 1)[1].strip().lower()
            i += 1
            continue
        if arg.startswith("-p="):
            platform = arg.split("=", 1)[1].strip().lower()
            i += 1
            continue
        rest.append(arg)
        i += 1
    return platform, rest


def _platform_main(platform: str):
    if platform == "windows":
        from packkit.windows.cli import main
    elif platform == "linux":
        from packkit.linux.cli import main
    elif platform == "android":
        from packkit.android.cli import main
    else:
        raise ValueError(f"不支持的平台: {platform}")
    return main


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)

    if not args:
        print(HELP_TEXT)
        return 2
    if args in (["-h"], ["--help"]):
        print(HELP_TEXT)
        return 0

    try:
        platform, rest = _extract_platform(args)
    except ValueError as exc:
        print(f"[pack] 参数错误: {exc}", file=sys.stderr)
        return 2

    if platform is None:
        if any(a in ("-h", "--help") for a in rest):
            print(HELP_TEXT)
            return 0
        print("[pack] 参数错误: 缺少 --platform（windows/linux/android）",
              file=sys.stderr)
        print(HELP_TEXT, file=sys.stderr)
        return 2

    if platform not in PLATFORMS:
        print(f"[pack] 参数错误: 不支持的平台 {platform!r}"
              f"（可选: {', '.join(PLATFORMS)}）", file=sys.stderr)
        return 2

    wants_help = any(a in ("-h", "--help") for a in rest)
    if not wants_help:
        host = _host_platform()
        if platform == "windows" and host != "windows":
            print("[pack] 错误: Windows 打包只能在 Windows 宿主执行",
                  file=sys.stderr)
            return 2
        if platform == "linux" and host != "linux":
            print("[pack] 错误: Linux 打包只能在 Linux 宿主执行",
                  file=sys.stderr)
            return 2
        if platform == "android" and host not in ("windows", "linux"):
            print("[pack] 错误: Android 打包只能在 Windows/Linux 宿主执行",
                  file=sys.stderr)
            return 2

    try:
        platform_main = _platform_main(platform)
    except Exception as exc:  # noqa: BLE001
        print(f"[pack] 无法加载 {platform} 打包入口: {exc}", file=sys.stderr)
        return 1
    return int(platform_main(rest) or 0)


if __name__ == "__main__":
    sys.exit(main())
