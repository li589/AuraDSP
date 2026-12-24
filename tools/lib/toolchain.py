#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""toolchain.py — 仓库根 `toolchain.json` 的唯一读取入口（Python 侧）。

位置约定
--------
本模块在 `tools/lib/toolchain.py`（由 tools 统一管理，不在仓库根）。
**配置 JSON 仍留在仓库根 `toolchain.json`**——它是给人改的，
新设备部署第一眼就要看到的东西，埋进 tools/ 反而不便。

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
import re
import shutil
import subprocess
import sys
from pathlib import Path

# tools/lib/toolchain.py -> 上跳三层才是仓库根
REPO_ROOT = Path(__file__).resolve().parent.parent.parent
CONFIG_PATH = REPO_ROOT / "toolchain.json"            # 模板（入库）
LOCAL_PATH = REPO_ROOT / "toolchain.local.json"       # 本机覆盖（gitignore）

_cache: dict | None = None
_cache_stamp: tuple | None = None
# 测试用：强制走注入的 _cache，不比对文件 stamp
_cache_pinned = False


def _pin_cache(data: dict | None):
    """把 _cache 钉住（测试用），使其不被 load() 的文件 stamp 覆盖。"""
    global _cache, _cache_stamp, _cache_pinned
    _cache = data
    _cache_stamp = None
    _cache_pinned = data is not None


# ---------------------------------------------------------------------------
# 读取与合并
# ---------------------------------------------------------------------------

def _deep_merge(base: dict, override: dict) -> dict:
    """depth-first 合并：override 覆盖 base；dict 递归合并，其它类型直接替换。

    为什么不是浅覆盖：本机只想改 `tools.flutter.path` 一行，不该被迫把
    整个 tools 段照抄一遍（抄了就会跟着模板漂移）。
    """
    out = dict(base)
    for k, v in override.items():
        if k.startswith("_"):
            continue
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = _deep_merge(out[k], v)
        else:
            out[k] = v
    return out


def _read_json(path: Path) -> dict:
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def load(reload: bool = False) -> dict:
    """读模板 + 本机覆盖并合并；任一文件缺失都不抛异常。

    返回值 = toolchain.json 深合并 toolchain.local.json。
    `_` 开头的键（`_README`/`_comment`）在本机覆盖里会被忽略——
    它们只是给人看的说明，不该被覆盖或带入结果。
    """
    global _cache, _cache_stamp
    if _cache is not None and _cache_pinned and not reload:
        return _cache
    try:
        stamp = (CONFIG_PATH.stat().st_mtime_ns,
                 LOCAL_PATH.stat().st_mtime_ns if LOCAL_PATH.is_file() else 0)
    except OSError:
        stamp = (0, 0)
    if _cache is not None and not reload and _cache_stamp == stamp:
        return _cache

    base = _read_json(CONFIG_PATH)
    local = _read_json(LOCAL_PATH)
    _cache = _deep_merge(base, local) if local else base
    _cache_stamp = stamp
    return _cache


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
    """取第三方 SDK 路径：sdk.<key>，留空则回落已知环境变量。

    schema_version 2 起 sdk 段是扁平的「名字 -> 路径」登记区，只作记录与
    查询用，**不会自动进编译路径**（编译路径由 CMakePresets 与各 CMakeLists
    决定）。少数键有对应的标准环境变量，留空时回落以兼容系统安装。
    """
    v = _section("sdk").get(key)
    if isinstance(v, str) and v.strip():
        return v
    env_map = {
        "windows_sdk_root": "WindowsSdkDir",
        "windows_sdk_version": "WindowsSDKVersion",
        "wdk_root": "WDKContentRoot",
        "vs_root": "VSINSTALLDIR",
        "vulkan": "VULKAN_SDK",
        "opencl": "OPENCL_ROOT",
    }
    return os.environ.get(env_map.get(key, ""), "")


def sdk_dir() -> str:
    """本机存放各类 SDK 的根目录（sdk_dir 字段）。"""
    v = load().get("sdk_dir")
    return v if isinstance(v, str) else ""


def list_sdks() -> dict[str, str]:
    """已登记且非空的第三方 SDK：{名字: 路径}。

    用于 `check-toolchain` 展示与文档核对——只读，不产生副作用。
    """
    out = {}
    for k, v in _section("sdk").items():
        if k.startswith("_"):
            continue
        if isinstance(v, str) and v.strip():
            out[k] = v
    return out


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
# 构建产物定位（免环境变量）
# ---------------------------------------------------------------------------
#
# 业主口径（2026-12-15）：构建/测试/打包不应要求在命令行定义一堆环境变量，
# 根目录 json 配好就能自动跑；环境变量是兜底手段，两者共存时以命令行显式
# 指定为准。
#
# 因此这里统一按四级解析，顺序即优先级：
#   1. 环境变量（显式指定，最高）
#   2. toolchain.local.json 的 artifacts.<name>[.<platform>]
#   3. toolchain.json 模板的 artifacts.<name>[.<platform>]
#   4. 标准构建输出位置自动探测
#
# 每条记录形如：
#   {
#     "env": "AURADSP_PM_BRIDGE_DLL",          // 对应的环境变量名
#     "windows": "build/projectm-bridge/Release/auradsp_projectm_bridge.dll",
#     "linux":   "build/projectm-bridge/libauradsp_projectm_bridge.so"
#   }
# 路径可为相对（基于仓库根）或绝对。平台键缺省时用 "default"。

REPO_ROOT = Path(__file__).resolve().parents[2]


def _platform_key() -> str:
    import sys as _sys
    if _sys.platform.startswith("win"):
        return "windows"
    if _sys.platform == "darwin":
        return "macos"
    return "linux"


def _artifact_spec(name: str) -> dict:
    spec = _section("artifacts").get(name)
    return spec if isinstance(spec, dict) else {}


def _expand_artifact_path(raw: str) -> str:
    """相对路径基于仓库根；绝对路径原样。返回空串表示无效。"""
    if not raw or not raw.strip():
        return ""
    p = Path(os.path.expanduser(raw.strip()))
    if not p.is_absolute():
        p = REPO_ROOT / p
    return str(p)


def resolve_artifact(name: str, *, must_exist: bool = True) -> str:
    """按四级优先级解析一个构建产物路径；找不到返回空串。

    `must_exist=True`（默认）时只返回**真实存在**的路径——这样调用方可以
    用 `if not p:` 统一判断「没就绪」，不必自己 stat。
    """
    spec = _artifact_spec(name)

    # 1. 环境变量（显式最高优先级）
    env_name = spec.get("env")
    if isinstance(env_name, str) and env_name:
        v = os.environ.get(env_name, "").strip()
        if v and (not must_exist or os.path.exists(v)):
            return v

    # 2/3. 配置（local 已在 load() 里深合并进模板值，这里看到的即是最终值）
    plat = _platform_key()
    for key in (plat, "default"):
        raw = spec.get(key)
        if isinstance(raw, str) and raw.strip():
            v = _expand_artifact_path(raw)
            if v and (not must_exist or os.path.exists(v)):
                return v

    # 4. 自动探测：同目录下按文件名找（仅当 spec 给了 basename 提示）
    hint = spec.get("basename")
    if isinstance(hint, str) and hint:
        for base in ("build", "dist", "."):
            root = REPO_ROOT / base
            if not root.is_dir():
                continue
            for p in root.rglob(hint):
                if p.is_file():
                    return str(p)

    return ""


def artifact_env_name(name: str) -> str:
    """该产物对应的环境变量名（未登记时为空串）。"""
    v = _artifact_spec(name).get("env")
    return v if isinstance(v, str) else ""


def export_artifacts_env(names: list[str] | None = None) -> dict[str, str]:
    """把所有能解析到的产物注入环境。**已存在的不覆盖**。

    返回实际注入的 {环境变量名: 路径}。未解析到的条目跳过——调用方（如
    test/runner.py）据此维持「产物缺失 → 该用例 SKIP」的既有语义，不误报。
    """
    names = names or [k for k in _section("artifacts") if not k.startswith("_")]
    applied: dict[str, str] = {}
    for n in names:
        env_name = artifact_env_name(n)
        if not env_name:
            continue
        # os.environ 里已有值 = 调用方显式指定，绝不覆盖
        if os.environ.get(env_name):
            continue
        path = resolve_artifact(n)
        if not path:
            continue
        os.environ[env_name] = path
        applied[env_name] = path
    return applied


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

    # 只回填**环境里没有**的标准变量，不覆盖用户已经设好的值：
    # sdk 段是登记区，不是权威来源。硬覆盖会把正确的系统配置冲掉。
    if sdk("windows_sdk_root") and not env.get("WindowsSdkDir"):
        env["WindowsSdkDir"] = sdk("windows_sdk_root")
    if android("sdk_root"):
        env.setdefault("ANDROID_SDK_ROOT", android("sdk_root"))
        if not env.get("ANDROID_HOME"):
            env["ANDROID_HOME"] = android("sdk_root")
    if android("ndk_root") and not env.get("ANDROID_NDK_ROOT"):
        env["ANDROID_NDK_ROOT"] = android("ndk_root")
    if android("java_home") and not env.get("JAVA_HOME"):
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


def export_shell(shell: str = "auto") -> str:
    """生成可被 shell `eval` 的环境设置脚本（供构建脚本 source）。

    这是「build 脚本不写死工具路径」的接缝：build_engine.sh 等先
    `eval "$(python3 tools/lib/toolchain.py --export)"`，之后
    `$CMAKE` / `$FLUTTER` 就是配置里的真实路径。

    shell=auto 时按形势判断：Windows 的 Git Bash 也能吃 export，
    因此统一输出 POSIX 形式；PowerShell 侧用 tools/build/toolchain.ps1。
    """
    cfg = load()
    out = []

    def q(value):  # 双引号内转义，防 eval 注入（RV22-TLS-18）
        return str(value).replace("\\", "\\\\").replace('"', '\\"') \
            .replace("$", "\\$").replace("`", "\\`")
    out.append("# generated by tools/lib/toolchain.py --export")
    shell_name = str(cfg.get("shell") or "powershell")
    out.append(f"# toolchain shell hint: {shell_name}")

    # 工具变量：大写名，路径加引号（Windows 路径含空格/反斜杠）
    broken = []
    for name in sorted(_section("tools")):
        path = tool(name)
        if not path:
            continue
        var = name.upper().replace("-", "_")
        out.append(f'{var}="{q(path)}"')
        # 显式登记成绝对路径但文件不存在 -> 记下来报告，不静默用 PATH 顶替。
        # Windows 盘符路径在 POSIX 上 os.path.isabs 为假，须一并认（存量红）。
        is_abs = os.path.isabs(path) or bool(
            re.match(r"^[A-Za-z]:[\\/]", path))
        if is_abs and Path(path.replace("\\", "/")).suffix and \
                not Path(path).is_file():
            broken.append((name, path))

    # sdk 变量
    for name, path in sorted(list_sdks().items()):
        var = "SDK_" + name.upper().replace("-", "_")
        out.append(f'{var}="{q(path)}"')

    # android 段：NDK / SDK / JAVA_HOME（build 脚本侧不再写死路径）
    for env_name, value in (("ANDROID_NDK_ROOT", android("ndk_root")),
                             ("ANDROID_HOME", android("sdk_root")),
                             ("ANDROID_SDK_ROOT", android("sdk_root")),
                             ("JAVA_HOME", android("java_home"))):
        if value and not os.environ.get(env_name):
            out.append(f'export {env_name}="{q(value)}"')
            if not Path(value).exists():
                broken.append((env_name, value))

    # env 段
    for k, v in (_section("env") or {}).items():
        if k.startswith("_"):
            continue
        if v is None:
            out.append(f"unset {k} 2>/dev/null || true")
        else:
            out.append(f'export {k}="{q(v)}"')

    # 关键 SDK 导出成构建认识的名字
    pm = _projectm_from_env_or_config()
    if pm:
        out.append(f'export AURADSP_PROJECTM_ROOT="{q(pm)}"')
        out.append('export AURADSP_BUILD_PROJECTM_BRIDGE="ON"')

    # 配置错误必须可见：写进 stderr 并置一个变量，供脚本决定是否中止
    if broken:
        out.append(
            f'TOOLCHAIN_BROKEN_COUNT="{len(broken)}"')
        out.append('TOOLCHAIN_BROKEN_LIST="'
                   + " ".join(n for n, _ in broken) + '"')
    return "\n".join(out)


def _projectm_from_env_or_config() -> str:
    """toolchain 侧的 projectM 判断（不含 run.py 的 ABI 细节）。

    供 export_shell 使用；run.py 有自己的带 ABI 约束的 _projectm_root，
    两者判据必须一致——这里复用同样的规则。
    """
    plat = "linux" if sys.platform.startswith("linux") else (
        "mac" if sys.platform == "darwin" else "win")
    is_mingw = bool(os.environ.get("MSYSTEM") or os.environ.get("MINGW_PREFIX"))
    if plat == "win":
        order = (("projectm_windows_x64_mingw",) if is_mingw
                 else ("projectm_windows_x64_msvc",))
        allowed = (["libprojectM-4.dll.a"] if is_mingw else ["projectM-4.lib"])
    elif plat == "linux":
        order = ("projectm_linux_x64", "projectm")
        allowed = ["libprojectM-4.so"]
    else:
        order = ("projectm_macos_arm64", "projectm_macos_x64", "projectm")
        allowed = ["libprojectM-4.dylib", "libprojectM-4.so"]

    for key in order:
        root = sdk(key)
        if not root or not Path(root).is_dir():
            continue
        r = Path(root)
        if not (r / "include" / "projectM-4" / "core.h").is_file():
            alt = r / "Release" / "include" / "projectM-4" / "core.h"
            if not alt.is_file():
                continue
            r = r / "Release"
        for libdir in (r / "lib", r / "bin",
                       r / "Release" / "src" / "libprojectM"):
            if not libdir.is_dir():
                continue
            for name in allowed:
                if (libdir / name).is_file():
                    return str(r)
                if name.endswith(".so") and any(libdir.glob(name + ".*")):
                    return str(r)
    return ""


def main() -> int:
    """CLI：打印解析结果，便于人工核对与 CI 记录。

    --probe   逐个执行 `--version` 探测可用性；缺失只警告不失败
              （新设备部署时用，看清哪些工具还没装）
    """
    argv = sys.argv[1:]
    do_probe = "--probe" in argv or "--check" in argv
    if "--export" in argv:
        # 供 build 脚本 source：
        #   eval "$(python3 tools/lib/toolchain.py --export)"
        print(export_shell())
        return 0

    cfg = load()
    if not cfg:
        print(f"[toolchain] 未找到或无法解析 {CONFIG_PATH}")
        return 1
    local = _read_json(LOCAL_PATH)
    print(f"[toolchain] 模板: {CONFIG_PATH}")
    if local:
        print(f"[toolchain] 本机覆盖: {LOCAL_PATH}")
    else:
        print(f"[toolchain] 本机覆盖: (无) —— 如需改路径，"
              f"新建 {LOCAL_PATH.name}，只写要覆盖的键")
    print(f"  shell      : {preferred_shell()} -> {shell_path()}")

    # 标出哪些值来自本机覆盖，避免「我改了模板怎么没生效」的困惑
    local_tools = (local.get("tools") or {}) if isinstance(local, dict) else {}
    local_sdk = (local.get("sdk") or {}) if isinstance(local, dict) else {}

    print("  tools:")
    missing = []
    for name in sorted(_section("tools")):
        path = tool(name)
        src = " [local]" if name in local_tools else ""
        if do_probe:
            ok, desc = probe(name)
            mark = "OK  " if ok else "WARN"
            if not ok:
                missing.append(name)
            print(f"    {mark} {name:<12} {desc}{src}")
        else:
            print(f"         {name:<12} {path}{src}")
    print(f"  windows sdk: {sdk('windows_sdk_root') or '(未配置)'}")
    print(f"  android sdk: {android('sdk_root') or '(未配置)'}")

    sdks = list_sdks()
    if sdks:
        print(f"  registered sdks ({len(sdks)})  —— 仅登记，不自动进编译路径:")
        missing_sdk = []
        for k in sorted(sdks):
            p = Path(sdks[k])
            exists = p.exists()
            if not exists:
                missing_sdk.append(k)
            src = " [local]" if k in local_sdk else ""
            print(f"    {'    ' if exists else 'MISS'} {k:<18} {sdks[k]}{src}")
        if missing_sdk:
            print(f"    （{len(missing_sdk)} 个路径在当前机器上不存在，"
                  "在 toolchain.local.json 里改）")

    if do_probe and missing:
        print(f"\n[toolchain] {len(missing)} 个工具暂不可用：{', '.join(missing)}")
        print(f"  在本机覆盖文件 {LOCAL_PATH.name} 的 tools 段补上路径后重跑。")
        print("  缺失不算失败（多数工具只在特定任务里用到）。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
