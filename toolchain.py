#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""toolchain.py — 仓库根 `toolchain.json` 的唯一读取入口。

为什么要这个模块
----------------
本仓的构建链跨 Python / PowerShell / Bash / CMake / Flutter / Gradle，
工具路径此前散落在各处（`.mcp.json` 写死 AOCI、`signing.py` 写死 Windows
Kits、教程里写死 Python 安装目录……）。换一台机器部署就要满仓翻找。

现在所有工具位置只在**仓库根 `toolchain.json`** 里写一次，各脚本经本模块
（或 shell 侧的同名逻辑）取。**新设备部署 = 改那一个文件。**

设计取舍
--------
* 用 JSON 而不是 YAML/TOML：零第三方依赖（本仓其余工具都只用标准库）。
* 只做「查表 + 落环境变量」，不替调用方决定怎么拼命令行——那因工具而异。
* 解析失败一律**不抛异常打断构建**：找不到就退回 PATH，让具体工具自己报错；
  真正的诊断交给 `python tools/run.py check-toolchain`。
* 结果按文件内容缓存：同一进程内多次 import 不重复解析。

shell 侧（PowerShell）有一个等价实现：
`tools/build/toolchain.ps1` 的 `Get-ToolchainEnv`，两边读同一份 JSON。
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent
CONFIG_PATH = REPO_ROOT / "toolchain.json"

_cache: dict | None = None


# ---------------------------------------------------------------------------
# 读取
# ---------------------------------------------------------------------------

def load(reload: bool = False) -> dict:
    """读并缓存 toolchain.json；文件缺失返回空结构（不抛异常）。"""
    global _cache
    if _cache is not None and not reload:
        return _cache
    try:
        with open(CONFIG_PATH, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        data = {}
    _cache = data
    return data


def _section(name: str) -> dict:
    v = load().get(name)
    return v if isinstance(v, dict) else {}


# ---------------------------------------------------------------------------
# 工具解析
# ---------------------------------------------------------------------------

def tool(name: str) -> str:
    """取工具路径。显式路径 → search_dirs → PATH；都没有则返回原名。

    返回原名而不是空串：调用方（subprocess / cmd）会在 PATH 里再试一次，
    这样「配置没填但环境可用」的场景不会因此失败。
    """
    entry = _section("tools").get(name)
    raw = ""
    if isinstance(entry, str):
        raw = entry
    elif isinstance(entry, dict):
        raw = entry.get("path") or ""

    if raw:
        p = Path(raw)
        if p.is_absolute() or (len(raw) > 1 and raw[1] == ":"):
            return raw if p.exists() else raw   # 显式给的即使不存在也返回
        found = shutil.which(raw)
        if found:
            return found

    # search_dirs
    for d in load().get("search_dirs") or []:
        cand = Path(d) / (raw or name)
        if cand.is_file():
            return str(cand)
        for ext in (".exe", ".bat", ".cmd"):
            alt = Path(d) / ((raw or name) + ext)
            if alt.is_file():
                return str(alt)

    return shutil.which(raw or name) or (raw or name)


def tool_args(name: str) -> list[str]:
    """<tool>.args 的固定前缀参数。"""
    entry = _section("tools").get(name)
    if isinstance(entry, dict):
        a = entry.get("args")
        if isinstance(a, list):
            return [str(x) for x in a]
    return []


def command(name: str, *extra: str) -> list[str]:
    """拼一条可直接交给 subprocess 的命令：tool + 固定 args + 追加 args。"""
    return [tool(name), *tool_args(name), *[str(x) for x in extra]]


def sdk(key: str) -> str:
    """取 sdk.<key>；空值回落对应环境变量。"""
    v = _section("sdk").get(key)
    if isinstance(v, str) and v.strip():
        return v
    env_map = {
        "windows_sdk_root": "WindowsSdkDir",
        "windows_sdk_version": "WindowsSDKVersion",
        "wdk_root": "WDKContentRoot",
        "vs_root": "VSINSTALLDIR",
    }
    return os.environ.get(env_map.get(key, ""), "")


def android(key: str) -> str:
    """取 android.<key>；空值回落环境变量。"""
    v = _section("android").get(key)
    if isinstance(v, str) and v.strip():
        return v
    env_map = {
        "sdk_root": "ANDROID_HOME",
        "ndk_root": "ANDROID_NDK_ROOT",
        "java_home": "JAVA_HOME",
    }
    default_env = env_map.get(key, "")
    val = os.environ.get(default_env, "")
    if not val and key == "sdk_root":
        val = os.environ.get("ANDROID_SDK_ROOT", "")
    return val


def var(key: str, default: str = "") -> str:
    """取 vars.<key>（任意自定义变量）。"""
    v = _section("vars").get(key)
    return v if isinstance(v, str) and v else default


def preferred_shell() -> str:
    """本仓脚本应优先使用的 shell 名：powershell / pwsh / bash。"""
    return str(load().get("shell") or "powershell")


def shell_path() -> str:
    """preferred_shell() 对应的可执行文件路径。"""
    name = preferred_shell()
    return tool(name) if name in _section("tools") else (shutil.which(name) or name)


# ---------------------------------------------------------------------------
# 环境变量合成
# ---------------------------------------------------------------------------

def overlay_env(base: dict | None = None) -> dict:
    """在原环境上叠加配置：env 段 + SDK/Android 的已知变量。

    值为 null 的键从结果中删除（不是设成字符串 "None"）。
    返回新 dict，不修改入参。
    """
    env = dict(os.environ if base is None else base)

    for k, v in (_section("env") or {}).items():
        if k.startswith("_"):
            continue
        if v is None:
            env.pop(k, None)
        else:
            env[k] = str(v)

    # SDK / Android：只在配置里给了值时才覆盖，避免把环境里正确的值冲掉
    if sdk("windows_sdk_root"):
        env["WindowsSdkDir"] = sdk("windows_sdk_root")
    if android("sdk_root"):
        env["ANDROID_HOME"] = android("sdk_root")
        env.setdefault("ANDROID_SDK_ROOT", android("sdk_root"))
    if android("ndk_root"):
        env["ANDROID_NDK_ROOT"] = android("ndk_root")
    if android("java_home"):
        env["JAVA_HOME"] = android("java_home")

    return env


# ---------------------------------------------------------------------------
# 自检（供 tools/run.py check-toolchain 使用）
# ---------------------------------------------------------------------------

def probe(name: str, timeout_s: float = 10.0) -> tuple[bool, str]:
    """探测工具是否可执行，返回 (ok, 描述)。"""
    path = tool(name)
    if not path:
        return False, "未配置且不在 PATH"
    if not (shutil.which(path) or Path(path).exists()):
        return False, f"不存在: {path}"
    try:
        r = subprocess.run([path, *tool_args(name), "--version"],
                           capture_output=True, text=True, timeout=timeout_s,
                           encoding="utf-8", errors="replace")
        first = ((r.stdout or "") + (r.stderr or "")).strip().splitlines()
        return True, (first[0][:90] if first else "(无版本输出)")
    except (OSError, subprocess.SubprocessError) as e:
        return False, f"无法执行: {type(e).__name__} {e}"


def main() -> int:
    """CLI：打印解析结果，便于人工核对与 CI 记录。

    --probe   逐个执行 `--version` 探测可用性；缺失只警告不失败
              （新设备部署时用，看清哪些工具还没装）
    """
    argv = sys.argv[1:]
    do_probe = "--probe" in argv or "--check" in argv

    cfg = load()
    if not cfg:
        print(f"[toolchain] 未找到或无法解析 {CONFIG_PATH}")
        return 1
    print(f"[toolchain] {CONFIG_PATH}")
    print(f"  shell      : {preferred_shell()} -> {shell_path()}")
    print("  tools:")
    missing = []
    for name in sorted(_section("tools")):
        path = tool(name)
        if do_probe:
            ok, desc = probe(name)
            mark = "OK  " if ok else "WARN"
            if not ok:
                missing.append(name)
            print(f"    {mark} {name:<12} {desc}")
        else:
            print(f"         {name:<12} {path}")
    print(f"  windows sdk: {sdk('windows_sdk_root') or '(未配置)'}")
    print(f"  android sdk: {android('sdk_root') or '(未配置)'}")

    if do_probe and missing:
        print(f"\n[toolchain] {len(missing)} 个工具暂不可用：{', '.join(missing)}")
        print("  新设备部署：在 toolchain.json 的 tools 段补上路径后重跑。")
        print("  缺失不算失败（多数工具只在特定任务里用到）。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
