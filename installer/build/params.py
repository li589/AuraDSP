#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""installer/build/params.py - 构建系统参数定义与解析。

统一构建参数规范，同时兼容旧的 PowerShell 参数写法
（`-BuildType Release` / `-SkipDrivers` / `-Force` / `-Package` 等）。
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass, field
from enum import Enum
from typing import Any, Dict, List, Optional


class Platform(Enum):
    """支持的平台"""

    WINDOWS = "windows"
    LINUX = "linux"
    ANDROID = "android"


class BuildConfig(Enum):
    """构建配置"""

    RELEASE = "Release"
    DEBUG = "Debug"


CONFIG_VALUES = ("Release", "Debug")
PLATFORM_VALUES = tuple(p.value for p in Platform)
KSU_VALUES = ("skip", "auto", "require")

# 各平台允许的 --targets 取值（"all" 等价于全部步骤）。
ALLOWED_TARGETS: Dict[Platform, tuple[str, ...]] = {
    Platform.WINDOWS: ("all", "engine", "drivers", "flutter", "test-targets"),
    Platform.LINUX: ("all", "engine", "projectm", "flutter", "sync"),
    Platform.ANDROID: ("all", "flutter", "hal", "ksu"),
}


def normalize_config(value: str) -> str:
    """大小写无关地归一 Release/Debug。"""
    mapping = {"release": "Release", "debug": "Debug"}
    key = str(value).strip().lower()
    if key in mapping:
        return mapping[key]
    raise ValueError(f"不支持的构建配置: {value}（可选: Release, Debug）")


def _argparse_config(value: str) -> str:
    try:
        return normalize_config(value)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(str(exc)) from exc


def _parse_targets(raw: Any) -> List[str]:
    if raw is None:
        return ["all"]
    if isinstance(raw, (list, tuple)):
        parts = [str(x).strip().lower() for x in raw]
    else:
        parts = [x.strip().lower() for x in str(raw).split(",")]
    parts = [x for x in parts if x]
    if not parts:
        return ["all"]
    # 去重并保持顺序
    seen: set[str] = set()
    out: List[str] = []
    for p in parts:
        if p not in seen:
            seen.add(p)
            out.append(p)
    return out


@dataclass
class BuildParams:
    """构建参数规范"""

    # 核心参数
    platform: Platform
    config: BuildConfig = BuildConfig.RELEASE
    targets: List[str] = field(default_factory=lambda: ["all"])
    clean: bool = False
    verify: bool = False
    no_progress_ui: bool = False

    # Windows 特定参数（兼容旧 PowerShell 参数）
    skip_engine: bool = False
    skip_drivers: bool = False
    skip_flutter: bool = False
    skip_host_x86: bool = False
    skip_host_arm64: bool = False
    skip_test_targets: bool = False
    force: bool = False
    package: bool = False
    build_addons: bool = False

    # Android 特定参数
    ksu: str = "auto"

    @classmethod
    def from_args(cls, args: argparse.Namespace) -> "BuildParams":
        """从 argparse 参数创建构建参数。"""
        platform_raw = getattr(args, "platform", None)
        if isinstance(platform_raw, Platform):
            platform = platform_raw
        else:
            if not platform_raw:
                raise ValueError("缺少平台参数 --platform（windows/linux/android）")
            try:
                platform = Platform(str(platform_raw).strip().lower())
            except ValueError as exc:
                raise ValueError(
                    f"不支持的平台: {platform_raw}（可选: {', '.join(PLATFORM_VALUES)}）"
                ) from exc

        config_raw = getattr(args, "config", "Release")
        if isinstance(config_raw, BuildConfig):
            config = config_raw
        else:
            config = BuildConfig(normalize_config(config_raw))

        ksu = str(getattr(args, "ksu", "auto") or "auto").strip().lower()
        if ksu not in KSU_VALUES:
            raise ValueError(
                f"不支持的 --ksu 值: {ksu}（可选: {', '.join(KSU_VALUES)}）"
            )
        return cls(
            platform=platform,
            config=config,
            targets=_parse_targets(getattr(args, "targets", "all")),
            clean=bool(getattr(args, "clean", False)),
            verify=bool(getattr(args, "verify", False)),
            no_progress_ui=bool(getattr(args, "no_progress_ui", False)),
            skip_engine=bool(getattr(args, "skip_engine", False)),
            skip_drivers=bool(getattr(args, "skip_drivers", False)),
            skip_flutter=bool(getattr(args, "skip_flutter", False)),
            skip_host_x86=bool(getattr(args, "skip_host_x86", False)),
            skip_host_arm64=bool(getattr(args, "skip_host_arm64", False)),
            skip_test_targets=bool(getattr(args, "skip_test_targets", False)),
            force=bool(getattr(args, "force", False)),
            package=bool(getattr(args, "package", False)),
            build_addons=bool(getattr(args, "build_addons", False)),
            ksu=ksu,
        )


def create_build_parser(include_platform: bool = True,
                        prog: Optional[str] = None) -> argparse.ArgumentParser:
    """创建构建系统参数解析器。

    include_platform=False 供平台专用入口（如 build-windows）使用，
    平台由调用方注入。
    """
    kwargs = {"prog": prog} if prog else {}
    if include_platform:
        epilog = """
示例:
  %(prog)s --platform windows --config Release
  %(prog)s --platform linux --targets engine,flutter
  %(prog)s --platform android --targets all --ksu require
  %(prog)s --platform android --targets hal --config Debug
  %(prog)s --platform windows --verify
  %(prog)s --platform windows --package --build-addons   # --package 为遗留便携 zip 开关
        """
    else:
        epilog = """
示例:
  %(prog)s --config Release
  %(prog)s --targets engine,flutter
  %(prog)s --clean --config Debug
  %(prog)s --verify
  %(prog)s --package --build-addons   # --package 为遗留便携 zip 开关
  %(prog)s -BuildType Release -SkipDrivers
        """
    parser = argparse.ArgumentParser(
        description="AuraDSP 统一构建系统",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=epilog,
        **kwargs,
    )

    if include_platform:
        parser.add_argument(
            "--platform", "-p",
            required=True,
            type=str.lower,
            choices=list(PLATFORM_VALUES),
            help="目标平台（windows/linux/android）",
        )

    parser.add_argument(
        "--config", "-c",
        default="Release",
        type=_argparse_config,
        choices=list(CONFIG_VALUES),
        help="构建配置（Release/Debug，大小写无关）",
    )
    parser.add_argument(
        "--targets", "-t",
        default="all",
        help="构建目标，逗号分隔（默认 all；各平台允许值见文档）",
    )
    parser.add_argument("--clean", action="store_true", help="构建前清理")
    parser.add_argument("--verify", action="store_true", help="只验证环境，不构建")
    parser.add_argument("--no-progress-ui", action="store_true",
                        help="不打开进度小窗（默认打开；等效 AURADSP_NO_UI=1）")

    windows_group = parser.add_argument_group("Windows 特定参数")
    windows_group.add_argument("--skip-engine", action="store_true",
                               help="跳过引擎构建")
    windows_group.add_argument("--skip-drivers", action="store_true",
                               help="跳过驱动桥构建")
    windows_group.add_argument("--skip-flutter", action="store_true",
                               help="跳过 Flutter 构建")
    windows_group.add_argument("--skip-host-x86", action="store_true",
                               help="跳过 32 位宿主构建")
    windows_group.add_argument("--skip-host-arm64", action="store_true",
                               help="跳过 ARM64 原生宿主构建")
    windows_group.add_argument("--skip-test-targets", action="store_true",
                               help="跳过 smoke 测试目标构建")
    windows_group.add_argument("--force", action="store_true",
                               help="强制结束占用进程（PS1 -Force；"
                                    "默认不开启）")
    # RV27-C-05：-NoForce 的新 CLI 对应物。与 --force 同 dest、
    # 后出现者胜；default=SUPPRESS 防 store_false 的 True 默认
    # 覆盖 --force 的 False 默认。
    windows_group.add_argument("--no-force", dest="force",
                               action="store_false",
                               default=argparse.SUPPRESS,
                               help="显式不强制结束占用进程"
                                    "（PS1 -NoForce）")
    windows_group.add_argument("--package", action="store_true",
                               help="[遗留兼容] 构建后执行 Windows 便携 zip 校验/压缩"
                                    "（PS1 -Package）；完整打包请用 "
                                    "pack --platform windows --build")
    windows_group.add_argument("--build-addons", action="store_true",
                               help="构建并打包追加资源（PS1 -BuildAddons）")

    android_group = parser.add_argument_group("Android 特定参数")
    android_group.add_argument(
        "--ksu", default="auto", type=str.lower, choices=list(KSU_VALUES),
        help="KSU 模块构建策略（skip/auto/require，默认 auto；"
             "auto 缺 NDK/HAL 告警跳过，require 失败）",
    )

    return parser


# 旧 PowerShell 参数 -> 新 CLI 参数映射（键一律小写匹配）。
_OLD_VALUE_FLAGS = {
    "-buildtype": "--config",
    "--buildtype": "--config",
}
_OLD_SWITCH_FLAGS = {
    "-package": "--package",
    "--package": "--package",
    "-buildaddons": "--build-addons",
    "--buildaddons": "--build-addons",
    "-skipengine": "--skip-engine",
    "-skipdrivers": "--skip-drivers",
    "-skipflutter": "--skip-flutter",
    "-skiphostx86": "--skip-host-x86",
    "-skiphostarm64": "--skip-host-arm64",
    "-skiptesttargets": "--skip-test-targets",
    "-force": "--force",
    # RV27-C-05：显式关开关同样进转换表，:$true/1 -> --no-force、
    # :$false/0 与既有开关同规不输出（ps1 中 -NoForce:$false 亦
    # 只是不显式关闭，不等于开启 -Force）。
    "-noforce": "--no-force",
    "--noforce": "--no-force",
    "--no-force": "--no-force",
}


def convert_old_build_args(args: List[str]) -> List[str]:
    """把旧 PowerShell 风格构建参数转换为统一 CLI 参数。

    支持 `-BuildType Release`、`-BuildType:Release`、`-BuildType=Release`
    以及开关 `-Package` / `-BuildAddons` / `-Skip*` / `-Force` / `-NoForce`
    （大小写不敏感，开关也接受 `:$true/$false`）。
    """
    converted: List[str] = []
    i = 0
    while i < len(args):
        arg = args[i]
        lower = arg.lower()

        if lower in _OLD_VALUE_FLAGS:
            converted.append(_OLD_VALUE_FLAGS[lower])
            # 下一个 token 不是新选项时才作为值
            if i + 1 < len(args) and not args[i + 1].startswith("-"):
                converted.append(args[i + 1])
                i += 1
            i += 1
            continue

        if lower.startswith("-buildtype:") or lower.startswith("-buildtype=") \
                or lower.startswith("--buildtype:") or lower.startswith("--buildtype="):
            sep = ":" if ":" in arg else "="
            converted.extend(["--config", arg.split(sep, 1)[1]])
            i += 1
            continue

        if lower in _OLD_SWITCH_FLAGS:
            converted.append(_OLD_SWITCH_FLAGS[lower])
            i += 1
            continue

        matched = False
        for key, dest in _OLD_SWITCH_FLAGS.items():
            if lower.startswith(key + ":") or lower.startswith(key + "="):
                value = (arg.split(":", 1)[1] if ":" in arg
                         else arg.split("=", 1)[1]).strip().lower()
                if value in ("$true", "true", "1"):
                    converted.append(dest)
                # $false / 0 -> 显式关闭，不输出该开关
                matched = True
                break
        if matched:
            i += 1
            continue

        converted.append(arg)
        i += 1
    return converted


def validate_params(params: BuildParams) -> List[str]:
    """验证构建参数的有效性，返回错误列表。"""
    errors: List[str] = []

    platform = params.platform
    targets = params.targets or ["all"]
    allowed = ALLOWED_TARGETS.get(platform, ("all",))
    unknown = [t for t in targets if t not in allowed]
    if unknown:
        errors.append(
            f"{platform.value} 平台不支持的 --targets 值: {', '.join(unknown)}"
            f"（允许: {', '.join(allowed)}）"
        )

    if params.ksu not in KSU_VALUES:
        errors.append(
            f"不支持的 --ksu 值: {params.ksu}（可选: {', '.join(KSU_VALUES)}）"
        )

    if platform == Platform.WINDOWS:
        if params.package and params.config != BuildConfig.RELEASE:
            errors.append("-Package/--package 要求 Release 配置（当前: "
                          f"{params.config.value}）")
    else:
        if params.package:
            errors.append("--package 仅 Windows 平台支持")
        if params.build_addons:
            errors.append("--build-addons 仅 Windows 平台支持")

    if params.clean and params.verify:
        errors.append("不能同时指定 --clean 和 --verify")

    return errors


if __name__ == "__main__":
    # 自测：参数解析 / 旧参转换 / 校验
    parser = create_build_parser()
    args = parser.parse_args(["--platform", "windows", "--config", "Release", "--verify"])
    params = BuildParams.from_args(args)
    print(f"构建参数: {params}")
    old_args = ["-BuildType", "Release", "-SkipEngine", "-Force", "-Package"]
    new_args = convert_old_build_args(old_args)
    print(f"参数转换: {old_args} -> {new_args}")
    print(f"参数验证: {validate_params(params) or '通过'}")
