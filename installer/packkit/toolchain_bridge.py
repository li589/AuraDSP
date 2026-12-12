#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""toolchain_bridge — 把仓库根 toolchain.json 的工具目录前置到 PATH。

为什么要这一层
--------------
installer / packkit 里共 49 处外部工具调用（cmake / flutter / powershell /
signtool / java / adb / apksigner …），全部写的是裸命令名，靠系统 PATH
解析。把工具装在非 PATH 位置、或机器上有多个版本时，行为就不可预期；
`signing.py` 更曾硬编码 `C:\\Program Files (x86)\\Windows Kits`。

逐个改 49 个调用点风险高、收益低。这里采用与 `tools/build/windows/
build_windows.ps1` 相同的做法：**在包入口前置 PATH**，让裸名自动命中
toolchain 登记的版本（2026-12-12，方案 C）。

两条纪律与构建脚本一致：
  1. 只前置「登记了对应可执行文件」的目录；
  2. 目录里若含未登记的关键解释器（python.exe / git.exe），跳过该目录，
     避免遮蔽构建依赖。被跳过的工具仍可用 `tool_path()` 取绝对路径。
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

# 掩码：这些可执行文件若出现在某目录而我们没登记它，就不把该目录前置
_CRITICAL = ("python.exe", "python3.exe", "git.exe")
_PYTHON_ALIASES = ("python.exe", "python3.exe")

_applied = False


def _repo_root() -> Path | None:
    """从本文件上溯到仓库根（含 toolchain.json 的那一层）。"""
    for parent in Path(__file__).resolve().parents:
        if (parent / "toolchain.json").is_file():
            return parent
    return None


def _load_toolchain():
    """加载 tools/lib/toolchain.py；不可用返回 None（绝不抛异常）。"""
    root = _repo_root()
    if root is None:
        return None
    mod_path = root / "tools" / "lib" / "toolchain.py"
    if not mod_path.is_file():
        return None
    try:
        import importlib.util
        spec = importlib.util.spec_from_file_location("aura_toolchain", mod_path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod
    except Exception:  # noqa: BLE001
        return None


def tool_path(name: str) -> str:
    """取工具绝对路径；toolchain 不可用时返回原名（由 PATH 兜底）。"""
    tc = _load_toolchain()
    if tc is None:
        return name
    try:
        return tc.tool(name) or name
    except Exception:  # noqa: BLE001
        return name


def apply(verbose: bool = False) -> int:
    """把 toolchain 的工具目录前置到 PATH，返回前置的目录数。

    幂等：同一进程内重复调用只生效一次。失败静默（打包流程不应因
    配置问题而崩），诊断走 `python tools/run.py check-toolchain`。
    """
    global _applied
    if _applied:
        return 0

    tc = _load_toolchain()
    if tc is None:
        if verbose:
            print("[toolchain] 未找到配置，工具按系统 PATH 解析", file=sys.stderr)
        return 0

    try:
        registered: dict[str, set[str]] = {}
        for name in tc._section("tools"):
            path = tc.tool(name)
            if not path or not os.path.isfile(path):
                continue
            d = os.path.dirname(os.path.abspath(path))
            registered.setdefault(d, set()).add(
                os.path.basename(path).lower())
    except Exception:  # noqa: BLE001
        return 0

    safe: list[str] = []
    dropped: list[str] = []
    for d, names in registered.items():
        shadow = None
        for crit in _CRITICAL:
            if not os.path.isfile(os.path.join(d, crit)):
                continue
            covered = (
                bool(names & set(_PYTHON_ALIASES))
                if crit in _PYTHON_ALIASES
                else crit in names
            )
            if not covered:
                shadow = crit
                break
        if shadow:
            dropped.append(f"{d}（含未登记的 {shadow}）")
        else:
            safe.append(d)

    if safe:
        current = os.environ.get("PATH", "")
        parts = current.split(os.pathsep) if current else []
        # 已在 PATH 里的不重复前置，避免越跑越长
        fresh = [d for d in safe if d not in parts]
        if fresh:
            os.environ["PATH"] = os.pathsep.join(fresh + parts)
        _applied = True
        if verbose:
            print(f"[toolchain] 已前置 {len(fresh)} 个工具目录到 PATH",
                  file=sys.stderr)
            for dd in dropped:
                print(f"[toolchain] 跳过 {dd}", file=sys.stderr)

    # Android SDK / NDK / JAVA_HOME：只改 PATH 不够——installer 启动 Flutter
    # 时继承的是本进程环境，clean checkout 上没有 android/local.properties，
    # Flutter 只能靠 ANDROID_HOME / ANDROID_SDK_ROOT 发现 SDK。
    # 若只在 toolchain 里配了 android.sdk_root 而没导出，Android 构建会失败
    # （Codex review #45 P2 指出）。
    try:
        exported = tc.overlay_env()
        for key in ("ANDROID_HOME", "ANDROID_SDK_ROOT", "ANDROID_NDK_ROOT",
                    "JAVA_HOME"):
            val = exported.get(key)
            if val and not os.environ.get(key):
                os.environ[key] = val
                if verbose:
                    print(f"[toolchain] 导出 {key}={val}", file=sys.stderr)
    except Exception:  # noqa: BLE001
        pass

    # projectM：installer 的 projectm.py 也吃这个变量
    try:
        import importlib.util
        run_py = _repo_root() / "tools" / "run.py" if _repo_root() else None
        if run_py and run_py.is_file():
            spec = importlib.util.spec_from_file_location("aura_run", run_py)
            run_mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(run_mod)
            pm = run_mod._projectm_root(tc)
            if pm:
                os.environ.setdefault("AURADSP_PROJECTM_ROOT", pm)
                os.environ.setdefault("AURADSP_BUILD_PROJECTM_BRIDGE", "ON")
    except Exception:  # noqa: BLE001
        pass

    return len(safe)


if __name__ == "__main__":
    n = apply(verbose=True)
    print(f"前置 {n} 个目录")
