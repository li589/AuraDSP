#!/usr/bin/env python3
"""AuraDSP Android 发行打包入口（薄壳）。

实现收在 `installer/packkit/android/`（与 Windows/Linux 同一分层）：

  packkit/android/build.py        Flutter APK/AAB + KSU 模块构建
  packkit/android/signing.py      AURADSP_KEYSTORE* 状态、apksigner/jarsigner
  packkit/android/artifacts.py    ABI/.so/16KB/KSU 结构校验与命名归集
  packkit/android/cli.py          本入口的参数与执行顺序
  packkit/android/release_plan.py release.py 的 Android 平台策略

常用命令：

  python installer/android/pack.py --build
  python installer/android/pack.py --build --ksu require
  python installer/android/pack.py --what-if
  python installer/release.py --platform android --round 1 --build

默认只归集现有构建产物（不触发 Flutter），输出到 `dist/android/`；
`--build` 才构建。签名缺 `AURADSP_KEYSTORE*` 时 Gradle 回退 debug 签名，
本入口只告警并把 `signing: debug` 写进 `android-manifest.txt`。
"""

from __future__ import annotations

import sys
from pathlib import Path

_INSTALLER_DIR = Path(__file__).resolve().parents[1]
if str(_INSTALLER_DIR) not in sys.path:
    sys.path.insert(0, str(_INSTALLER_DIR))

from packkit.android.cli import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
