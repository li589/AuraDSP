#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""installer/build/build.py - 统一构建系统入口。

用法：
  python installer/build/build.py --platform windows --config Release
  python tools/run.py build --platform linux --verify
  python installer/build/windows/build.py -BuildType Release -SkipDrivers
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

# 直接脚本执行时 sys.path[0] 是脚本目录；统一从仓库根按包导入。
_REPO_ROOT = Path(__file__).resolve().parents[2]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from installer.build.common import (  # noqa: E402
    BuildError,
    host_error,
    host_supports,
    log,
    open_progress_ui,
    reconfigure_streams,
    ui_cancelled,
    ui_step,
)
from installer.build.params import (  # noqa: E402
    BuildConfig,
    BuildParams,
    Platform,
    convert_old_build_args,
    create_build_parser,
    normalize_config,
    validate_params,
)


class BuildSystem:
    """统一构建系统。"""

    def __init__(self, project_root: Path | str | None = None):
        self.project_root = Path(project_root or _REPO_ROOT).resolve()

    def _create_builder(self, platform: Platform):
        if platform == Platform.WINDOWS:
            from installer.build.windows.build import WindowsBuilder
            return WindowsBuilder(self.project_root)
        if platform == Platform.LINUX:
            from installer.build.linux.build import LinuxBuilder
            return LinuxBuilder(self.project_root)
        if platform == Platform.ANDROID:
            from installer.build.android.build import AndroidBuilder
            return AndroidBuilder(self.project_root)
        raise BuildError(f"不支持的平台: {platform.value}")

    @staticmethod
    def _as_platform(platform: Platform | str) -> Platform:
        if isinstance(platform, Platform):
            return platform
        try:
            return Platform(str(platform).strip().lower())
        except ValueError as exc:
            raise BuildError(
                f"不支持的平台: {platform}（可选: windows, linux, android）"
            ) from exc

    def build(self, params: BuildParams) -> int:
        """按参数执行构建/验证。失败抛 BuildError。"""
        errors = validate_params(params)
        if errors:
            raise BuildError("参数错误:\n" + "\n".join(f"  - {e}" for e in errors))
        if not host_supports(params.platform.value):
            raise BuildError(host_error(params.platform.value))

        log(f"开始构建 {params.platform.value} ({params.config.value})")
        builder = self._create_builder(params.platform)
        ui_step(f"环境验证（{params.platform.value}）")
        if not builder.validate_environment(params):
            raise BuildError(f"{params.platform.value} 环境验证失败")

        if params.clean:
            if ui_cancelled():
                raise BuildError("用户从进度窗取消构建")
            ui_step("清理构建产物")
            builder.clean(params.config.value)
        if params.verify:
            log("环境验证通过")
            return 0

        if ui_cancelled():
            raise BuildError("用户从进度窗取消构建")
        ui_step(f"构建 {params.platform.value}")
        builder.build(params)
        log(f"{params.platform.value} 构建成功")
        return 0

    def clean(self, platform: Platform | str, config: str = "Release") -> None:
        """清理指定平台构建产物。"""
        p = self._as_platform(platform)
        builder = self._create_builder(p)
        builder.clean(normalize_config(config))

    def verify(self, platform: Platform | str, config: str = "Release") -> bool:
        """只验证指定平台构建环境。"""
        p = self._as_platform(platform)
        params = BuildParams(
            platform=p,
            config=BuildConfig(normalize_config(config)),
            targets=["all"],
            verify=True,
        )
        builder = self._create_builder(p)
        ok = bool(builder.validate_environment(params))
        if not ok:
            raise BuildError(f"{p.value} 环境验证失败")
        return True


def _finish_ui(ui, ok: bool, text: str = "") -> None:
    if ui is None:
        return
    try:
        ui.done(ok=ok, text=text)
    except Exception:
        pass


def run_cli(platform: Platform | None = None,
            argv: list[str] | None = None,
            prog: str | None = None) -> int:
    """统一 CLI 执行函数；平台专用入口传入固定 platform。"""
    reconfigure_streams()
    parser = create_build_parser(include_platform=platform is None, prog=prog)
    raw_args = list(sys.argv[1:] if argv is None else argv)
    converted = convert_old_build_args(raw_args)

    args = parser.parse_args(converted)
    if platform is not None:
        args.platform = platform.value
    if getattr(args, "no_progress_ui", False):
        os.environ["AURADSP_NO_UI"] = "1"

    try:
        params = BuildParams.from_args(args)
    except ValueError as exc:
        print(f"[build] 参数错误: {exc}", file=sys.stderr, flush=True)
        return 1

    # 只读的 --verify 不开窗（与 pack --verify/--what-if 同口径）；
    # --help 在 parse_args 阶段已退出，不会走到这里。
    ui = None if params.verify else open_progress_ui(
        f"AuraDSP 构建（{params.platform.value}）")
    try:
        rc = BuildSystem().build(params)
        _finish_ui(ui, rc == 0, "构建完成" if rc == 0 else f"退出码 {rc}")
        return rc
    except BuildError as exc:
        print(f"[build] 构建失败: {exc}", file=sys.stderr, flush=True)
        _finish_ui(ui, False, str(exc)[:120])
        return 1
    except SystemExit as exc:
        code = exc.code
        if isinstance(code, int):
            _finish_ui(ui, code == 0, "" if code == 0 else f"退出码 {code}")
            return code
        print(f"[build] 构建失败: {code}", file=sys.stderr, flush=True)
        _finish_ui(ui, False, str(code)[:120])
        return 1
    except KeyboardInterrupt:
        print("[build] 构建已取消", file=sys.stderr, flush=True)
        _finish_ui(ui, False, "构建已取消")
        return 130
    except Exception as exc:  # noqa: BLE001
        print(f"[build] 构建失败: {exc}", file=sys.stderr, flush=True)
        _finish_ui(ui, False, str(exc)[:120])
        return 1


def main(argv: list[str] | None = None) -> int:
    """统一构建命令行入口。"""
    return run_cli(platform=None, argv=argv, prog="build")


if __name__ == "__main__":
    sys.exit(main())
