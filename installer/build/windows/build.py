#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""installer/build/windows/build.py - Windows 平台构建器。

全栈流程（引擎/AC/桥/测试目标/Flutter/staging/projectM/manifest/打包验签）
继续由权威脚本 `installer/build/windows/build_windows.ps1` 完成；本模块负责
统一参数校验、环境自检、旧 PowerShell 参数兼容与调用透传，避免重写流程
造成回归。
"""

from __future__ import annotations

import os
import shutil
import sys
from pathlib import Path
from typing import List

# 直接脚本执行时补齐仓库根，统一按 installer.build 包导入。
_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from installer.build.common import (  # noqa: E402
    BuildError,
    log,
    resolve_tool,
    ui_step,
    warn,
)
from installer.build.params import (  # noqa: E402
    BuildConfig,
    BuildParams,
    Platform,
    normalize_config,
)

ROOT = _REPO_ROOT
BUILD_WINDOWS_PS1 = ROOT / "installer" / "build" / "windows" / "build_windows.ps1"

# build_windows.ps1 的测试目标集合（与旧 build.py 清单保持一致）。
TEST_TARGETS = [
    "test_plugin_chain", "test_host_quarantine", "test_dll_dirs",
    "rt_drain_test", "vaio_pump_wait_test", "vm_detect",
    "vm_pump_test", "vm_parallel_test", "apo_inspect",
    "silence_gate_test", "AuraApo", "apo_config",
    "channel_map_test", "auradsp_test_latency", "apo_engine_test",
]


def _ensure_repo_root() -> None:
    if str(_REPO_ROOT) not in sys.path:
        sys.path.insert(0, str(_REPO_ROOT))


def invoke_build_script(argv: List[str], *, script: Path | None = None,
                        cwd: Path | str | None = None,
                        stream: bool = True,
                        ps_runner=None):
    """调用权威 PowerShell 构建脚本（默认走 packkit 已验证的 run_ps_file）。"""
    script_path = Path(script) if script else BUILD_WINDOWS_PS1
    if ps_runner is None:
        _ensure_repo_root()
        from installer.packkit.windows.signing import run_ps_file as ps_runner
    return ps_runner(script_path, list(argv),
                     cwd=cwd if cwd is not None else ROOT, stream=stream)


def staging_build_argv(build_type: str = "Release",
                       skip_drivers: bool = False,
                       force: bool = False) -> List[str]:
    """构造 `pack.py --build-staging` 透传给构建脚本的参数。"""
    argv = ["-BuildType", normalize_config(build_type)]
    if skip_drivers:
        argv.append("-SkipDrivers")
    argv.append("-Force" if force else "-NoForce")
    return argv


def _effective_skips(params: BuildParams) -> dict[str, bool]:
    """把统一 --targets 与 --skip-* 合并成 ps1 的跳过开关。"""
    targets = {str(t).strip().lower() for t in (params.targets or ["all"])}
    all_targets = "all" in targets

    def selected(name: str) -> bool:
        return all_targets or name in targets

    return {
        "engine": bool(params.skip_engine) or not selected("engine"),
        "drivers": bool(params.skip_drivers) or not selected("drivers"),
        "flutter": bool(params.skip_flutter) or not selected("flutter"),
        "test_targets": (bool(params.skip_test_targets)
                         or not selected("test-targets")),
        "host_x86": bool(params.skip_host_x86),
        "host_arm64": bool(params.skip_host_arm64),
    }


def build_script_args(params: BuildParams) -> List[str]:
    """将 BuildParams 映射为 build_windows.ps1 参数列表。"""
    skips = _effective_skips(params)
    argv = ["-BuildType", params.config.value]
    if skips["engine"]:
        argv.append("-SkipEngine")
    if skips["drivers"]:
        argv.append("-SkipDrivers")
    if skips["flutter"]:
        argv.append("-SkipFlutter")
    if skips["host_x86"]:
        argv.append("-SkipHostX86")
    if skips["host_arm64"]:
        argv.append("-SkipHostArm64")
    if skips["test_targets"]:
        argv.append("-SkipTestTargets")
    argv.append("-Force" if params.force else "-NoForce")
    if params.package:
        argv.append("-Package")
    if params.build_addons:
        argv.append("-BuildAddons")
    return argv


class WindowsBuilder:
    """Windows 平台构建器。"""

    def __init__(self, project_root: Path | str | None = None):
        self.project_root = Path(project_root or _REPO_ROOT).resolve()
        self.build_script = (self.project_root / "installer" / "build" / "windows"
                             / "build_windows.ps1")
        self.build_dir = self.project_root / "build" / "windows" / "x64"
        self.engine_out = self.project_root / "core" / "desktop" / "windows" / "out"
        self.engine_out_x86 = self.project_root / "core" / "desktop" / "windows" / "build-x86"
        self.bridge_out = self.project_root / "core" / "desktop" / "windows-drivers" / "out"
        self.flutter_build_dir = self.project_root / "app" / "auradsp_app" / "build" / "windows"
        self.test_targets = list(TEST_TARGETS)

    def validate_environment(self, params: BuildParams | None = None) -> bool:
        """验证 Windows 构建环境（不做真实编译）。"""
        log("验证 Windows 构建环境")

        if os.name != "nt":
            print("  失败: Windows 构建只能在 Windows 上执行")
            return False

        if not self.build_script.is_file():
            print(f"  失败: 缺少构建脚本 {self.build_script}")
            return False

        skips = _effective_skips(params) if params is not None else {
            "engine": False, "drivers": False, "flutter": False,
            "test_targets": False, "host_x86": False, "host_arm64": False,
        }
        required = ["cmake", "git", "python"]
        if not skips["flutter"]:
            required.append("flutter")

        missing: List[str] = []
        for name in required:
            resolved = resolve_tool(name)
            if resolved:
                print(f"  通过 {name} ({resolved})")
            else:
                missing.append(name)
                print(f"  失败 {name}: 未找到（检查 toolchain.local.json 或 PATH）")

        ps_exe = None
        for name in ("pwsh", "powershell"):
            ps_exe = resolve_tool(name)
            if ps_exe:
                print(f"  通过 {name} ({ps_exe})")
                break
        if not ps_exe:
            missing.append("pwsh/powershell")
            print("  失败 PowerShell: 未找到 pwsh 或 powershell")

        if missing:
            print(f"[build] 缺失工具: {', '.join(missing)}")
            print("修复建议:")
            print("  1. 检查 toolchain.local.json 配置")
            print("  2. 确认工具在 PATH 中")
            print("  3. 运行: python tools/run.py check-toolchain --probe")
            return False

        log("环境验证通过")
        return True

    def clean(self, config: str = "Release") -> None:
        """清理 Windows 构建产物目录。"""
        cfg = normalize_config(config)
        log(f"清理 Windows {cfg} 构建产物")
        dirs = [
            self.build_dir,
            self.engine_out,
            self.engine_out_x86,
            self.bridge_out,
            self.flutter_build_dir,
        ]
        for dir_path in dirs:
            if not dir_path.exists():
                continue
            try:
                shutil.rmtree(dir_path)
                try:
                    rel = dir_path.relative_to(self.project_root)
                except ValueError:
                    rel = dir_path
                print(f"  已清理: {rel}")
            except OSError as exc:
                warn(f"清理失败 {dir_path}: {exc}")
        log("清理完成")

    def build(self, params: BuildParams | str = "Release", **legacy) -> None:
        """执行 Windows 构建（委托 build_windows.ps1）。"""
        if isinstance(params, BuildParams):
            p = params
        else:
            # 兼容旧式关键字调用：build(config="Release", targets=..., ...)
            targets = legacy.pop("targets", None) or ["all"]
            if isinstance(targets, str):
                targets = [t.strip() for t in targets.split(",") if t.strip()]
            p = BuildParams(
                platform=Platform.WINDOWS,
                config=BuildConfig(normalize_config(str(params))),
                targets=list(targets),
                skip_engine=bool(legacy.pop("skip_engine", False)),
                skip_drivers=bool(legacy.pop("skip_drivers", False)),
                skip_flutter=bool(legacy.pop("skip_flutter", False)),
                skip_host_x86=bool(legacy.pop("skip_host_x86", False)),
                skip_host_arm64=bool(legacy.pop("skip_host_arm64", False)),
                skip_test_targets=bool(legacy.pop("skip_test_targets", False)),
                force=bool(legacy.pop("force", False)),
                package=bool(legacy.pop("package", False)),
                build_addons=bool(legacy.pop("build_addons", False)),
            )
            if legacy:
                raise TypeError(f"未知构建参数: {', '.join(sorted(legacy))}")

        if p.platform != Platform.WINDOWS:
            raise BuildError("WindowsBuilder 只接受 windows 平台参数")
        if p.package and p.config != BuildConfig.RELEASE:
            raise BuildError("-Package/--package 要求 Release 配置"
                             f"（当前: {p.config.value}）")

        argv = build_script_args(p)
        log(f"Windows 构建: {self.build_script.name} {' '.join(argv)}")
        ui_step("调用 build_windows.ps1")
        result = invoke_build_script(
            argv, script=self.build_script, cwd=self.project_root, stream=True)
        if result.returncode != 0:
            raise BuildError(
                f"build_windows.ps1 失败（exit={result.returncode}）："
                "构建输出已实时打印，详见上方终端与 build/reports/ 日志")
        log(f"Windows {p.config.value} 构建成功")


def main(argv: list[str] | None = None) -> int:
    """Windows 平台构建命令行入口（兼容旧 PowerShell 参数）。"""
    from installer.build.build import run_cli
    return run_cli(platform=Platform.WINDOWS, argv=argv, prog="build-windows")


if __name__ == "__main__":
    sys.exit(main())
