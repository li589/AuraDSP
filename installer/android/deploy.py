#!/usr/bin/env python3
"""AuraDSP Android 真机部署入口（薄壳）。

实现收在 `installer/packkit/android/deploy.py`（与 pack.py 同一分层）：

  python installer/android/deploy.py --list-devices
  python installer/android/deploy.py --serial <SN> --status
  python installer/android/deploy.py --serial <SN> --install-app
  python installer/android/deploy.py --serial <SN> --uninstall-app
  python installer/android/deploy.py --serial <SN> --flash-module --reboot --wait
  python installer/android/deploy.py --serial <SN> --uninstall-module --reboot --wait
  python installer/android/deploy.py --serial <SN> --unlock
  python installer/android/deploy.py --serial <SN> --unlock --install-app

安全口径：必须显式 `--serial` 或环境变量 `AURADSP_ANDROID_SERIAL`；
可选白名单 `AURADSP_ANDROID_ALLOWED_SERIALS` 固化「禁止触碰的设备」。
adb 发现：`--adb` → `AURADSP_ADB` → PATH → `ANDROID_HOME/ANDROID_SDK_ROOT`。
模块刷入/卸载均由 ksud 暂存，重启后生效；`--reboot --wait` 可一步到位。
锁屏解锁的凭据只从 `AURADSP_UNLOCK_PIN` / `_PIN_FILE` / `_PATTERN` 读，
只读不打印、不落盘；详见 docs/20-执行/Android构建部署速查-2026-12-06.md §4.1。
"""

from __future__ import annotations

import sys
from pathlib import Path

_INSTALLER_DIR = Path(__file__).resolve().parents[1]
if str(_INSTALLER_DIR) not in sys.path:
    sys.path.insert(0, str(_INSTALLER_DIR))

from packkit.android.deploy import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
