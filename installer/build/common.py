#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""installer/build/common.py - 构建系统共享函数。

提供构建系统共用的功能：
  1. 日志/错误口径
  2. 工具链配置读取
  3. 环境验证与清理
  4. 进程执行
  5. 路径处理
"""

from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Tuple, Union


LOG_PREFIX = "[build]"

_ui = None
_ui_cls = None


class BuildError(Exception):
    """构建错误基类"""


class ToolchainError(BuildError):
    """工具链错误"""


class EnvironmentError(BuildError):
    """环境错误"""


class ProcessError(BuildError):
    """进程执行错误"""


def reconfigure_streams() -> None:
    """把标准流钉成 UTF-8 并开启行缓冲（管道下也逐行实时输出）。"""
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace",
                               line_buffering=True)  # type: ignore[union-attr]
        except (AttributeError, ValueError, OSError):
            pass


def log(msg: str) -> None:
    print(f"{LOG_PREFIX} {msg}", flush=True)
    ui = _ui
    if ui is not None:
        try:
            ui.log(msg)
        except Exception:
            pass


def warn(msg: str) -> None:
    log(f"警告: {msg}")


# ---------------------------------------------------------------------------
# 进度小窗：tools/build/progress_ui.py 的 ProgressUI 按路径加载，注册后
# log() 自动镜像、入口可用 ui_step() 推进度。UI 全程旁观：加载/发送失败
# 都静默无窗，命令行输出语义不变。
# ---------------------------------------------------------------------------


def open_progress_ui(title: str, total: int | None = None):
    """创建并注册进度窗，返回句柄（禁用/失败时返回 None，调用方无需防御）。"""
    global _ui, _ui_cls
    try:
        if _ui_cls is None:
            path = get_project_root() / "tools" / "build" / "progress_ui.py"
            spec = importlib.util.spec_from_file_location(
                "auradsp_progress_ui_build", path)
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)  # type: ignore[union-attr]
            _ui_cls = mod.ProgressUI
            reconfigure_streams()
        _ui = _ui_cls(title, total=total)
        # 子进程（build_windows.ps1 / pack.py）复用同一窗口，不另开窗；
        # 中继模式下把事件文件路径传下去，PS1 步骤横幅会追加进同一窗口。
        os.environ.setdefault("AURADSP_UI_NESTED", "1")
        events_path = getattr(_ui, "events_path", None)
        if events_path:
            os.environ["AURADSP_PROGRESS_EVENTS"] = events_path
        return _ui
    except Exception:
        _ui = None
        return None


def set_ui(ui) -> None:
    global _ui
    _ui = ui


def get_ui():
    return _ui


def ui_step(text: str) -> None:
    ui = _ui
    if ui is not None:
        try:
            ui.step(text)
        except Exception:
            pass


def ui_cancelled() -> bool:
    """进度窗「取消运行」是否已被按下（无窗时恒 False）。"""
    ui = _ui
    if ui is None:
        return False
    try:
        return bool(ui.cancelled())
    except Exception:
        return False


def die(msg: str) -> SystemExit:
    """返回（而非抛出）SystemExit，调用方写 `raise die(...)` 保留栈语义。"""
    return SystemExit(f"{LOG_PREFIX} error: {msg}")


def get_project_root() -> Path:
    """获取项目根目录（installer/build/common.py 向上两级）。"""
    return Path(__file__).resolve().parents[2]


def host_platform() -> str:
    """当前宿主平台：windows / linux / macos / other。"""
    if os.name == "nt":
        return "windows"
    if sys.platform.startswith("linux"):
        return "linux"
    if sys.platform == "darwin":
        return "macos"
    return "other"


def host_supports(platform: str) -> bool:
    """目标平台是否允许在当前宿主构建（README 宿主限制口径）。"""
    host = host_platform()
    if platform == "windows":
        return host == "windows"
    if platform == "linux":
        return host == "linux"
    if platform == "android":
        return host in ("windows", "linux")
    return False


def host_requirement(platform: str) -> str:
    return {"windows": "Windows", "linux": "Linux",
            "android": "Windows/Linux"}.get(platform, platform)


def host_error(platform: str) -> str:
    return (f"{platform} 目标只能在 {host_requirement(platform)} 宿主构建"
            f"（当前宿主: {host_platform()}）")


def get_toolchain_config() -> Dict:
    """读取工具链配置（模板 + 本机覆盖深合并）。"""
    project_root = get_project_root()
    config_file = project_root / "toolchain.json"
    local_file = project_root / "toolchain.local.json"

    if not config_file.exists():
        raise ToolchainError(f"工具链配置文件不存在: {config_file}")

    with open(config_file, "r", encoding="utf-8") as f:
        config = json.load(f)

    if local_file.exists():
        with open(local_file, "r", encoding="utf-8") as f:
            local_config = json.load(f)
        merge_dict(config, local_config)

    return config


def merge_dict(base: Dict, override: Dict) -> None:
    """深度合并字典（override 覆盖 base；dict 递归合并）。"""
    for key, value in override.items():
        if key.startswith("_"):
            continue
        if key in base and isinstance(base[key], dict) and isinstance(value, dict):
            merge_dict(base[key], value)
        else:
            base[key] = value


def load_toolchain_module():
    """加载仓库 `tools/lib/toolchain.py`；不可用时返回 None。

    与 `tools/run.py` 同源，避免构建层重复实现一套解析规则。
    """
    try:
        path = get_project_root() / "tools" / "lib" / "toolchain.py"
        if not path.is_file():
            return None
        spec = importlib.util.spec_from_file_location("aura_build_toolchain", path)
        if spec is None or spec.loader is None:
            return None
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod
    except Exception:  # noqa: BLE001
        return None


def resolve_tool(name: str) -> Optional[str]:
    """解析工具路径；找不到返回 None。

    优先 toolchain.json（含本机覆盖），再回退 PATH。
    """
    raw = name
    tc = load_toolchain_module()
    if tc is not None:
        try:
            candidate = tc.tool(name)
            if candidate:
                raw = candidate
        except Exception:  # noqa: BLE001
            raw = name
    path = Path(raw)
    if path.is_file():
        return str(path)
    found = shutil.which(raw)
    if found:
        return found
    if raw != name:
        found = shutil.which(name)
        if found:
            return found
    return None


def get_tool_path(tool_name: str) -> Optional[str]:
    """获取工具路径（兼容旧接口：找不到时返回命令名交给 PATH）。"""
    resolved = resolve_tool(tool_name)
    return resolved or tool_name


def build_environment(base: Optional[Dict[str, str]] = None) -> Dict[str, str]:
    """构建子进程环境：在 base（默认 os.environ）上叠加 toolchain env 段。

    与 `tools/run.py` 的 `overlay_env` 同源，使直接调用构建入口时也能拿到
    GRADLE_USER_HOME / Android SDK 等本机配置。
    """
    env = dict(os.environ if base is None else base)
    tc = load_toolchain_module()
    if tc is not None:
        try:
            env = tc.overlay_env(env)
        except Exception:  # noqa: BLE001  配置问题不得中止构建
            pass
    return env


def run_command(
    cmd: Union[str, List[str]],
    cwd: Optional[Path] = None,
    env: Optional[Dict[str, str]] = None,
    check: bool = True,
    capture_output: bool = False,
    timeout: Optional[float] = None,
    shell: bool = False,
) -> Tuple[int, str, str]:
    """运行命令并返回 (exit_code, stdout, stderr)。"""
    if cwd is None:
        cwd = get_project_root()

    process_env = os.environ.copy()
    if env:
        process_env.update(env)

    if sys.platform == "win32":
        process_env = clean_windows_env(process_env)

    try:
        result = subprocess.run(
            cmd,
            cwd=cwd,
            env=process_env,
            capture_output=capture_output,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
            shell=shell,
        )

        stdout = result.stdout if capture_output else ""
        stderr = result.stderr if capture_output else ""

        if check and result.returncode != 0:
            error_msg = f"命令执行失败 (exit={result.returncode}): {cmd}"
            if stderr:
                error_msg += f"\n{stderr}"
            raise ProcessError(error_msg)

        return result.returncode, stdout, stderr

    except subprocess.TimeoutExpired:
        raise ProcessError(f"命令执行超时: {cmd}")
    except FileNotFoundError:
        raise ProcessError(f"命令不存在: {cmd}")
    except ProcessError:
        raise
    except Exception as e:
        raise ProcessError(f"执行命令时出错: {cmd}\n{e}")


def clean_windows_env(env: Dict[str, str]) -> Dict[str, str]:
    """清理 Windows 环境变量中的大小写重复键。

    Windows 环境块可能同时包含 PATH、Path、path 等，导致 .NET
    ProcessStartInfo 抛出异常。PATH 变体合并去重，其他变量保留首次出现。
    """
    cleaned: Dict[str, str] = {}
    seen: Dict[str, str] = {}
    path_key = "PATH"

    for key, value in env.items():
        key_lower = key.lower()
        if key_lower == "path":
            if "path" in seen:
                existing_key = seen["path"]
                existing = cleaned.get(existing_key, "").split(";")
                for item in value.split(";"):
                    if item and item not in existing:
                        existing.append(item)
                cleaned[existing_key] = ";".join(existing)
            else:
                seen["path"] = path_key
                cleaned[path_key] = value
        elif key_lower in seen:
            continue
        else:
            seen[key_lower] = key
            cleaned[key] = value

    return cleaned


def validate_git_environment() -> bool:
    """验证 Git 环境，剥离不完整的 GIT_CONFIG_* 变量。"""
    gkeys = ["GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0"]
    if all(os.environ.get(k) for k in gkeys):
        return True
    found = [k for k in os.environ if k.startswith("GIT_CONFIG_")]
    if not found:
        return True
    print(f"警告: 发现不完整的 Git 配置环境变量: {found}")
    for key in found:
        os.environ.pop(key, None)
    print("已清除不完整的 GIT_CONFIG_* 环境变量")
    return True


def ensure_directory(path: Path) -> Path:
    """确保目录存在"""
    path.mkdir(parents=True, exist_ok=True)
    return path


def copy_artifacts(src_patterns: List[str], dst_dir: Path,
                   exclude_patterns: Optional[List[str]] = None) -> int:
    """复制构建产物（目录递归；exclude_patterns 暂未使用）。"""
    copied = 0
    dst_dir = ensure_directory(dst_dir)

    for pattern in src_patterns:
        src_path = Path(pattern)
        if not src_path.exists():
            continue
        if src_path.is_file():
            shutil.copy2(src_path, dst_dir / src_path.name)
            copied += 1
        elif src_path.is_dir():
            for item in src_path.rglob("*"):
                if not item.is_file():
                    continue
                rel_path = item.relative_to(src_path)
                dst_path = dst_dir / rel_path
                ensure_directory(dst_path.parent)
                shutil.copy2(item, dst_path)
                copied += 1
    return copied


def log_step(step: str, status: str = "开始"):
    """记录构建步骤"""
    print(f"[{status}] {step}", flush=True)


def log_success(step: str):
    """记录成功步骤"""
    print(f"[✓] {step}", flush=True)


def log_error(step: str, error: str):
    """记录错误"""
    print(f"[✗] {step}: {error}", file=sys.stderr, flush=True)


def create_temp_dir(prefix: str = "build_") -> Path:
    """创建临时目录"""
    return Path(tempfile.mkdtemp(prefix=prefix))


def cleanup_temp_dir(path: Path):
    """清理临时目录"""
    if path.exists():
        shutil.rmtree(path, ignore_errors=True)
