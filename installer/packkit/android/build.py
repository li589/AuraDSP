"""Android 构建：Flutter APK/AAB + KSU 模块。

`--build` 的固定顺序：

  1. `flutter build apk --release --split-per-abi`
  2. `flutter build apk --release`（universal）
  3. `flutter build appbundle --release`
  4. `core/android/ksu_module/build_module.py`（有 HAL 效果库时）

三条 Flutter 命令都带 `--no-tree-shake-icons`（仓库硬性要求：动态
IconData 会被摇树裁成空白）与 `--target-platform android-arm,android-arm64`
（发行只覆盖两个 ABI；x86_64 仅用于模拟器，不进入 split 包）。

KSU 模块是可选件：`ksu=auto` 时 HAL `.so` 缺失只告警跳过；`require`
时缺失即失败；`skip` 时完全不碰。
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

from .. import paths
from ..common import die, log, warn
from . import artifacts

FLUTTER_TARGETS = "android-arm,android-arm64"


def flutter_exe() -> str | None:
    for name in ("flutter", "flutter.bat", "flutter.exe"):
        found = shutil.which(name)
        if found:
            return found
    return None


def _run(cmd: list[str], cwd: Path, what: str,
         env: dict[str, str] | None = None) -> None:
    log(f"{what}: {' '.join(cmd)}")
    run_kwargs = {"env": env} if env is not None else {}
    r = subprocess.run(cmd, cwd=str(cwd), **run_kwargs)
    if r.returncode != 0:
        raise die(f"{what} 失败（rc={r.returncode}）")


def build_apks(env: dict[str, str] | None = None) -> None:
    flutter = flutter_exe()
    if not flutter:
        raise die("找不到 flutter（先安装 Flutter 并加入 PATH）")

    base = [flutter, "build"]
    common = ["--release", "--target-platform", FLUTTER_TARGETS,
              "--no-tree-shake-icons"]
    _run([*base, "apk", *common, "--split-per-abi"],
         paths.ANDROID_APP_DIR, "Android split APK", env=env)
    _run([*base, "apk", *common],
         paths.ANDROID_APP_DIR, "Android universal APK", env=env)
    _run([*base, "appbundle", *common],
         paths.ANDROID_APP_DIR, "Android AAB", env=env)


def build_ksu(ksu: str = "auto",
              env: dict[str, str] | None = None) -> Path | None:
    if ksu == "skip":
        log("KSU 模块: 跳过（--ksu skip）")
        return None
    if not paths.ANDROID_HAL_EFFECT_SO.is_file():
        message = f"HAL 效果库缺失: {paths.ANDROID_HAL_EFFECT_SO}"
        if ksu == "require":
            raise die(message + "（--ksu require）")
        warn(message + "；跳过 KSU 模块（先构建 core/android/hal/effect）")
        return None

    _run([sys.executable, str(paths.ANDROID_KSU_DIR / "build_module.py")],
         paths.ROOT, "KSU module", env=env)
    prop = artifacts.read_module_prop()
    out = artifacts.ksu_zip_path(prop)
    if not out.is_file():
        raise die(f"KSU 模块打包后未找到产物: {out}")
    log(f"KSU 模块: {out.name}（{out.stat().st_size / 1e6:.1f} MB）")
    return out


def build_all(ksu: str = "auto",
              env: dict[str, str] | None = None) -> None:
    build_apks(env=env)
    build_ksu(ksu, env=env)
