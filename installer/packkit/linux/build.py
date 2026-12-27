"""Linux 构建兼容薄壳：实现已迁入 `installer.build.linux.build`。

`packkit` 的 `--build` 仍通过本模块调用；保留原模块常量与 patch 点
（`ROOT` / `PM_SDK_INSTALL` / `PM_BRIDGE_SO` / `_run` / `_build_pm_sdk`
等），确保既有单测与外部 patch 语义不失效。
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

from installer.build.common import build_environment  # noqa: E402
from installer.build.linux import build as _impl  # noqa: E402

from ..common import die, log, warn  # noqa: E402
from ..paths import APP_DIR, ROOT, SYNC_ARTIFACTS  # noqa: E402

# 保留全部模块常量（单测与外部脚本会直接读取/替换这些名字）。
PM_SDK_INSTALL = _impl.PM_SDK_INSTALL
PM_BRIDGE_SRC = _impl.PM_BRIDGE_SRC
PM_BRIDGE_BUILD = _impl.PM_BRIDGE_BUILD
PM_BRIDGE_SO = _impl.PM_BRIDGE_SO
_PM_SDK_CMAKE_OPTS = list(_impl._PM_SDK_CMAKE_OPTS)
_SDK_STAMP = _impl._SDK_STAMP


def _run(cmd: list[str], cwd: Path, what: str, *, env=None) -> None:
    _impl._run(cmd, cwd, what, log_fn=log, die_fn=die, env=env)


def _vendor_fingerprint(src: Path) -> str:
    return _impl._vendor_fingerprint(src)


def _write_sdk_stamp(install: Path, src: Path) -> None:
    _impl._write_sdk_stamp(
        install, src,
        cmake_opts=_PM_SDK_CMAKE_OPTS,
        fingerprint_fn=_vendor_fingerprint,
    )


def _sdk_rebuild_reason(install: Path, src: Path) -> str | None:
    return _impl._sdk_rebuild_reason(
        install, src,
        cmake_opts=_PM_SDK_CMAKE_OPTS,
        fingerprint_fn=_vendor_fingerprint,
    )


def _build_pm_sdk(*, env=None) -> None:
    _impl._build_pm_sdk(
        root=ROOT,
        pm_sdk_install=PM_SDK_INSTALL,
        run=_run,
        die_fn=die,
        log_fn=log,
        write_stamp=_write_sdk_stamp,
        env=env,
    )


def _build_projectm(*, env=None, external_sdk=None) -> None:
    _impl._build_projectm(
        root=ROOT,
        pm_sdk_install=PM_SDK_INSTALL,
        pm_bridge_src=PM_BRIDGE_SRC,
        pm_bridge_build=PM_BRIDGE_BUILD,
        pm_bridge_so=PM_BRIDGE_SO,
        run=_run,
        build_pm_sdk=_build_pm_sdk,
        sdk_rebuild_reason=_sdk_rebuild_reason,
        die_fn=die,
        log_fn=log,
        env=env,
        external_sdk=external_sdk,
    )


def build_linux() -> None:
    build_linux_config("Release")


def build_linux_config(config: str = "Release") -> None:
    env = build_environment()
    _impl.build_linux(
        root=ROOT,
        app_dir=APP_DIR,
        sync_artifacts=SYNC_ARTIFACTS,
        targets=["all"],
        config=config,
        run=_run,
        build_projectm=_build_projectm,
        die_fn=die,
        log_fn=log,
        warn_fn=warn,
        runner=subprocess.run,
        env=env,
    )
