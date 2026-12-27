"""完整载荷布局：驱动只进 `driver/`（含 ASIO 本体），根目录不放驱动。

portable / setup 的临时副本与 staging 绿色目录本体共用这一份组装，保证
三处布局逐字一致。缺资产一律 die——「三模式同口径」是细审 R-C L-6 的整改
结论，不允许某条路径悄悄少件。

布局口径（user 裁定 2026-12-02）：driver/ 只放驱动、桥与引擎放 App 同
目录。ASIO 驱动旧版同时投放根目录（供向导按根路径注册）与 driver/，
解压版出现两份 ASIO 驱动；向导规范路径已同步改到 driver/，根副本废止。
"""

from __future__ import annotations

from pathlib import Path

from ..common import die, normalize_config
from ..paths import INSTALL_DRIVER_PS1
from .driver import find_driver_dir
from .driver_payload import stage_driver_files
from .toolchain import find_asio_driver, resolve_apo_assets


def complete_payload_tree(work: Path, args, *, sign_warn_only: bool = False) -> None:
    """把完整载荷布局落到 work。"""
    if not INSTALL_DRIVER_PS1.is_file():
        raise die(f"缺 install_driver.ps1: {INSTALL_DRIVER_PS1}")

    cfg = normalize_config(getattr(args, "build_type", "Release") or "Release")
    apo = resolve_apo_assets(args)
    asio = find_asio_driver(args.asio_driver, cfg)
    driver_dir = find_driver_dir(args.driver_dir, cfg)
    if asio is None:
        raise die("找不到 auraasio_driver.dll；先跑 build_windows.ps1 全量构建"
                  "（含 auraasio_driver 目标），或用 --asio-driver 指定")
    if driver_dir is None:
        raise die("找不到 VAIO 驱动产物目录（含 .sys 的目录）；"
                  "先在 Windows 构建驱动，或用 --driver-dir 指定")

    # INS-35：根目录旧 ASIO 副本与 2026-12-02 布局裁定冲突
    # （driver/ 只放驱动、根不放），组装前清掉存量残留。
    for stale_name in ("auraasio_driver.dll", "AuraAsioDriver.dll"):
        stale = work / stale_name
        if stale.is_file():
            try:
                stale.chmod(0o666)
            except OSError:
                pass
            stale.unlink()
    stage_driver_files(
        work / "driver", driver_dir, asio, INSTALL_DRIVER_PS1, apo,
        include_asio_dll=True,
        sign_warn_only=sign_warn_only or getattr(
            args, "allow_unsigned_driver", False))
