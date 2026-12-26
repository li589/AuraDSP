"""Android 构建兼容薄壳：实现已迁入 `installer.build.android.build`。

保留原签名与 patch 点（`flutter_exe`、`subprocess.run`、`artifacts`、
`paths`），`packkit` 的 `--build` 与 release_plan 继续通过这里调用。
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

_INSTALLER_DIR = Path(__file__).resolve().parents[2]
_ROOT_DIR = Path(__file__).resolve().parents[3]
for _p in (str(_INSTALLER_DIR), str(_ROOT_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from installer.build.android import build as _impl  # noqa: E402

from .. import paths  # noqa: E402
from ..common import die, log, warn  # noqa: E402
from . import artifacts  # noqa: E402

FLUTTER_TARGETS = _impl.FLUTTER_TARGETS
HalUnavailable = _impl.HalUnavailable


def flutter_exe() -> str | None:
    return _impl.find_flutter_exe()


def hal_prerequisites(env: dict[str, str] | None = None,
                      root: Path | None = None,
                      hal_src: Path | None = None
                      ) -> tuple[list[str], dict[str, str]]:
    return _impl.hal_prerequisites(env=env, root=root, hal_src=hal_src)


def build_apks(env: dict[str, str] | None = None, *,
               config: str = "Release") -> None:
    _impl.build_apks(
        env=env,
        flutter_exe=flutter_exe(),
        config=config,
        app_dir=paths.ANDROID_APP_DIR,
        log_fn=log,
        die_fn=die,
        runner=subprocess.run,
    )


def build_hal(env: dict[str, str] | None = None, *,
              config: str = "Release") -> Path:
    return _impl.build_hal(
        env=env,
        config=config,
        root=paths.ROOT,
        hal_src=paths.ANDROID_HAL_EFFECT_DIR,
        hal_build=paths.ANDROID_HAL_EFFECT_DIR / "build",
        hal_so=paths.ANDROID_HAL_EFFECT_SO,
        log_fn=log,
        warn_fn=warn,
        die_fn=die,
        runner=subprocess.run,
    )


def build_ksu(ksu: str = "auto",
              env: dict[str, str] | None = None) -> Path | None:
    return _impl.build_ksu(
        ksu,
        env=env,
        log_fn=log,
        warn_fn=warn,
        die_fn=die,
        root=paths.ROOT,
        hal_so=paths.ANDROID_HAL_EFFECT_SO,
        ksu_dir=paths.ANDROID_KSU_DIR,
        ksu_out=paths.ANDROID_KSU_OUT,
        module_prop=paths.ANDROID_KSU_MODULE_PROP,
        read_prop=artifacts.read_module_prop,
        ksu_path_fn=artifacts.ksu_zip_path,
        runner=subprocess.run,
    )


def build_all(ksu: str = "auto",
              env: dict[str, str] | None = None, *,
              config: str = "Release") -> None:
    build_apks(env=env, config=config)
    if ksu != "skip":
        try:
            build_hal(env=env, config=config)
        except HalUnavailable as exc:
            if ksu == "require":
                raise
            warn(f"{exc}；跳过 HAL 构建（--ksu auto）")
    build_ksu(ksu, env=env)
