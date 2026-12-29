"""Windows 四个打包模式：driver / portable / setup / staging。

模式只负责「把输入变成一件产物」，门禁判定留在 `cli.py` 的 main 流程里
（那里是唯一能同时看到全部模式、决定拦截还是降级的地方）。
"""

from __future__ import annotations

import hashlib
import json
import tempfile
from pathlib import Path

from ..archives import zip_dir
from ..common import die, log, normalize_config
from ..defaults import apply_defaults
from ..manifest import refresh_dist_manifest
from ..naming import ArtifactNames
from ..paths import INSTALL_DRIVER_PS1
from ..staging import prepare_staging_copy
from .driver import build_driver, find_driver_dir
from .driver_payload import stage_driver_files
from .installer_build import STAMP_NAME, resolve_installer_dir
from .payload import complete_payload_tree
from .setup_image import assemble, build_wizard_zip
from .signing import check_driver_payload_signed
from .toolchain import find_asio_driver, resolve_apo_assets

# 2026-12-29 owner 第一批反馈：便携包共享 %APPDATA%/AuraDSP 会继承
# 安装版的 System APO/VB 模式配置。便携 zip 与 dist 绿色目录写
# portable.flag（App 侧据此把配置/数据落 exe 同目录 portable_data/）；
# Setup 载荷组装前剥离标记，安装版继续用 %APPDATA%。
PORTABLE_FLAG = "portable.flag"


def _write_portable_flag(work: Path) -> None:
    (work / PORTABLE_FLAG).write_text("1\n", encoding="utf-8")


def _strip_portable_flag(work: Path) -> None:
    flag = work / PORTABLE_FLAG
    if flag.is_file():
        flag.unlink()


def _config(args) -> str:
    return normalize_config(getattr(args, "build_type", "Release") or "Release")


def mode_driver(args, ver: dict[str, str], out: Path) -> Path:
    names = ArtifactNames(ver["AURADSP_TAG"])
    cfg = _config(args)
    driver_dir = find_driver_dir(args.driver_dir, cfg)
    asio = find_asio_driver(args.asio_driver, cfg)
    if driver_dir is None:
        raise die("找不到 VAIO 驱动产物目录（含 .sys 的目录）；"
                  "先在 Windows 构建驱动，或用 --driver-dir 指定")
    if asio is None:
        raise die("找不到 auraasio_driver.dll；先跑 build_windows.ps1 全量构建"
                  "（含 auraasio_driver 目标），或用 --asio-driver 指定")
    if not INSTALL_DRIVER_PS1.is_file():
        raise die(f"缺 install_driver.ps1: {INSTALL_DRIVER_PS1}")

    apo = resolve_apo_assets(args)
    dest = out / names.build("driver")
    if args.what_if:
        log(f"what-if: driver 包 ← {driver_dir} + {INSTALL_DRIVER_PS1.name} + {asio}")
        return dest

    with tempfile.TemporaryDirectory(prefix="auradsp-driver-") as td:
        stage = Path(td) / "driver"
        stage_driver_files(
            stage, driver_dir, asio, INSTALL_DRIVER_PS1, apo,
            include_asio_dll=True,
            sign_warn_only=getattr(args, "allow_unsigned_driver", False))
        n = zip_dir(stage, dest, args.zip_level)
    log(f"driver: {dest.name}（{n} 条目，{dest.stat().st_size / 1e6:.1f} MB）")
    return dest


def mode_portable(args, ver: dict[str, str], out: Path) -> Path:
    names = ArtifactNames(ver["AURADSP_TAG"])
    dest = out / names.build("portable")
    # 资产校验前置到 what-if 之前（细审 R-C L-6）：--what-if 预检也要报
    # 缺资产，与 driver 模式同口径；组装时复用。
    if not INSTALL_DRIVER_PS1.is_file():
        raise die(f"缺 install_driver.ps1: {INSTALL_DRIVER_PS1}")
    resolve_apo_assets(args)
    if args.what_if:
        log(f"what-if: portable 包 ← {args.staging}（resources={args.resources}）")
        return dest

    td, work = prepare_staging_copy(args)
    with td:
        # 与 setup 载荷同布局：ASIO 本体进根 + driver/ 恒保留。便携与安装
        # 跑同一个 app，缺 driver/ 时 VAIO/ASIO/APO 面板找不到随包工具
        # （真机报告 2026-11-09：便携包无 apo_config.exe）。
        complete_payload_tree(work, args)
        _write_portable_flag(work)
        n = zip_dir(work, dest, args.zip_level)
    log(f"portable: {dest.name}（{n} 条目，{dest.stat().st_size / 1e6:.1f} MB）")
    return dest


def mode_verify(args, ver: dict[str, str], out: Path) -> Path:
    """只验签不打包：对 staging 的 driver/ 跑非 warn 签名门（INS-4）。

    build_windows.ps1 -Package 的直压路径在 Compress-Archive 前调
    本模式——此前该路径只有 staging 的 warn-only 检查，等于无门
    （2026-11-29 未签名包成因）。

    TLS-108：缺 driver/ 时旧行为是"无载荷可验，警告后通过"，于是
    -Package 仍会产出无驱动 zip（签名门形同虚设）。发行路径传
    --require-driver 后改为硬失败：必需载荷缺失不得静默出包
    （与 PM-NORM-1 缺桥拒包同口径）。未传该开关时保留原语义，
    供 staging 日常测试（确实可能不带驱动）使用。
    """
    driver_dir = args.staging / "driver"
    if not driver_dir.is_dir():
        if getattr(args, "require_driver", False):
            raise die(
                f"verify: {driver_dir} 不存在，必需驱动载荷缺失——拒绝出包"
                "（TLS-108；发行打包不得省略 driver/）")
        log(f"verify: {driver_dir} 不存在，无随包驱动载荷可验（跳过签名门）")
        return args.staging
    check_driver_payload_signed(driver_dir, warn_only=False)
    return args.staging


def mode_staging(args, ver: dict[str, str], out: Path) -> Path:
    """就地补齐 staging 文件夹本体（dist 绿色目录）。

    该文件夹既是打包输入、也是日常测试入口：此前 driver/ 只进 zip/安装
    载荷的临时副本，文件夹本体恒缺，测驱动面板必须先解压便携包（用户
    2026-11-10 报告）。build_windows.ps1 Step 5 亦调用本模式。
    """
    # [加固 2026-11-30] --build-driver 此前只在 cli 里定义、无人消费——
    # 帮助文本承诺「打包前重编并测试签名」而实际什么都不做（实踩：驱动
    # 未签名时按提示加了开关仍被签名门拒绝）。这里接上真实行为。
    if args.what_if:
        # INS-32：dry-run 不 dry 是事故面——staging 模式的全部
        # 副作用（重编驱动/补齐载荷/默认层/清单刷新）一律跳过。
        log(f"what-if: staging 补齐 ← {args.staging}"
            f"（build_driver={bool(getattr(args, 'build_driver', False))}）")
        return args.staging
    if getattr(args, "build_driver", False):
        build_driver(config=_config(args))
    complete_payload_tree(args.staging, args, sign_warn_only=True)
    apply_defaults(args.staging, args.what_if)
    _write_portable_flag(args.staging)
    refresh_dist_manifest(args.staging)
    log(f"staging: {args.staging} 已补齐（driver/ 含 ASIO 本体），"
        "可直接打开文件夹运行测试")
    return args.staging


def mode_setup(args, ver: dict[str, str], out: Path) -> Path:
    names = ArtifactNames(ver["AURADSP_TAG"])
    dest = out / names.build("setup")

    cfg = _config(args)
    asio = find_asio_driver(args.asio_driver, cfg)
    if asio is None:
        raise die("setup 模式必须有 auraasio_driver.dll；先跑 build_windows.ps1 "
                  "全量构建（含 auraasio_driver 目标），或用 --asio-driver 指定")
    driver_dir = find_driver_dir(args.driver_dir, cfg)
    if driver_dir is None:
        raise die("setup 模式必须有 VAIO 驱动产物（payload 的 driver/ 子目录）；"
                  "用 --driver-dir 指定")
    # 资产校验前置到 what-if 之前（细审 R-C L-6，同 portable）。
    if not INSTALL_DRIVER_PS1.is_file():
        raise die(f"缺 install_driver.ps1: {INSTALL_DRIVER_PS1}")
    resolve_apo_assets(args)
    if args.what_if:
        # INS-32：what-if 不得触发 --build-installer 真构建
        # （含 rmtree installer dist 毁待复用构建）。
        log(f"what-if: setup ← staging {args.staging} "
            f"+ asio {asio} + driver {driver_dir}"
            f"（installer {'将构建' if getattr(args, 'build_installer', False) else '复用现成'}）")
        return dest
    inst_dir = resolve_installer_dir(args)

    td, work = prepare_staging_copy(args)
    with td:
        # 载荷增补：driver/ 子目录（恒保留，含 ASIO 驱动本体、手动安装
        # 脚本、驱动与签名说明；2026-12-02 起 ASIO 本体只进 driver/，
        # 向导按 driver/ 路径注册，根目录不再放驱动）。
        complete_payload_tree(work, args)
        # 安装版不得带便携标记：否则装到 Program Files 后配置会尝试写
        # 安装目录 portable_data/（无权限）。
        _strip_portable_flag(work)

        payload_zip = Path(td.name) / "payload.zip"
        zip_dir(work, payload_zip, args.zip_level, arc_prefix="payload/")
        payload_bytes = payload_zip.read_bytes()
        payload_sha = hashlib.sha256(payload_bytes).hexdigest()

        stamp = json.loads((inst_dir / STAMP_NAME).read_text(encoding="utf-8"))
        setup_check = stamp.get("setupSignatureCheck", "verify")
        if setup_check == "skip":
            log("警告: 本 Setup 为 skip 验签构建（提权续跑不校验发布者，"
                "仅限测试/未签名包）")
        wizard_zip = Path(td.name) / "wizard.zip"
        build_wizard_zip(inst_dir / "wizard", wizard_zip, ver, payload_bytes,
                         setup_signature_check=setup_check)
        wizard_bytes = wizard_zip.read_bytes()
        shell_bytes = (inst_dir / "bootstrapper.exe").read_bytes()

        assemble(dest, shell_bytes, wizard_bytes, payload_bytes)

    log(f"setup: {dest.name}（{dest.stat().st_size / 1e6:.1f} MB，"
        f"payload sha256 {payload_sha[:12]}…）")
    return dest


MODE_FUNCS = {
    "driver": mode_driver,
    "portable": mode_portable,
    "setup": mode_setup,
    "staging": mode_staging,
    "verify": mode_verify,
}
