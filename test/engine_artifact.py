# -*- coding: utf-8 -*-
"""engine_artifact — 引擎构建产物的单一路径解析器（S1，2026-11-01）。

背景：《Linux适配方案》T2/D-4 —— 此前 100+ 个 smoke 各自拼
`core/desktop/windows/out/Release/auradsp_engine.dll`，另有十余处硬编码
作者机绝对路径（仓库根的旧机器地址）。产物位置一旦变化
（新平台、新构建目录）就要全仓改。产物路径只许在这里定义一次：

  Windows: core/desktop/windows/out/<Config>/auradsp_engine.dll
  Linux:   core/desktop/linux/out/<Config>/libauradsp_engine.so

smoke / 工具需要引擎产物时用 find_engine_lib() 或 engine_lib_path()，
不要再拼字面路径。新 smoke 请 `sys.path` 加入 test/ 后 import 本模块
（与 smoke_platform_isolation.py 定位 runner.py 的手法一致）。

TST1-24（2026-12-12）：产物定位统一口径——构建真相源优先于 test/
运行副本；env 显式指向不存在的文件是配置错误，判 FAIL 不得静默
回落旧副本；实际选中的路径与 mtime 必须打印，回落副本时明示
警告（副本可能陈旧）。smoke 顶层用 resolve_engine_lib() /
resolve_artifact()（env 错位直接 SystemExit(1)），缺失返回 None
由调用方按惯例 SKIP；find_engine_lib() 保留旧签名兼容既有调用方。
"""
import datetime
import os
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def current_platform():
    if sys.platform.startswith("win"):
        return "windows"
    if sys.platform.startswith("linux"):
        return "linux"
    if sys.platform == "darwin":
        return "macos"
    return "other"


def engine_lib_name(platform=None):
    platform = platform or current_platform()
    if platform == "windows":
        return "auradsp_engine.dll"
    if platform == "linux":
        return "libauradsp_engine.so"
    raise ValueError(f"平台 {platform} 暂无引擎产物定义")


def engine_lib_path(root=None, platform=None, config="Release"):
    """构建真相源路径（core/desktop/<platform>/out/<Config>/<lib>）。"""
    platform = platform or current_platform()
    root = root or REPO_ROOT
    return os.path.join(root, "core", "desktop", platform, "out", config,
                        engine_lib_name(platform))


def engine_lib_candidates(root=None, platform=None, config="Release"):
    """候选位置，顺序即优先级：构建真相源 → test/ 运行副本。

    test/<lib> 是 verify_dll_copies 的分发副本位置（Windows 既有政策）；
    Linux 暂无分发政策，候选保留同构位置，缺失自动跳过。
    """
    root = root or REPO_ROOT
    return [
        engine_lib_path(root, platform, config),
        os.path.join(root, "test", engine_lib_name(platform)),
    ]


class ArtifactError(RuntimeError):
    """env 显式指向的产物不存在——配置错误，不得回落旧副本掩盖。"""


def _mtime_text(path):
    try:
        stamp = datetime.datetime.fromtimestamp(os.path.getmtime(path))
    except OSError:
        return "mtime=?"
    return "mtime=" + stamp.strftime("%Y-%m-%d %H:%M:%S")


def _announce(label, chosen, candidates, env_var=None):
    """打印实际选中产物；回落非真相源候选时明示陈旧风险。"""
    print(f"[artifact] {label}: {chosen} ({_mtime_text(chosen)})")
    truth = candidates[0] if candidates else None
    if truth and os.path.abspath(chosen) != os.path.abspath(truth):
        if os.path.isfile(truth):
            if os.path.getmtime(chosen) < os.path.getmtime(truth):
                print(f"[artifact] WARN {label} 选中文件旧于构建真相源 "
                      f"{truth} ({_mtime_text(truth)})，可能在测旧产物")
        else:
            print(f"[artifact] WARN {label} 构建真相源缺失（{truth}），"
                  "回落副本可能陈旧——手动构建后请刷新副本或先构建真相源")


def resolve_artifact(candidates, env_var=None, label="artifact",
                     announce=True):
    """按候选顺序（构建真相源在前）解析产物路径。

    env_var 已设置且非空时：文件存在则用它（显式指定优先），不存在
    抛 ArtifactError——写错路径必须红，不许静默回落 test/ 旧副本
    （TST1-24）。无 env 时返回第一个存在的候选；全缺失返回 None，
    由调用方决定 SKIP/FAIL。announce 时打印实际路径与新鲜度警告。
    """
    if env_var:
        explicit = os.environ.get(env_var, "")
        if explicit:
            if not os.path.isfile(explicit):
                raise ArtifactError(
                    f"{env_var}={explicit} 不存在（显式指定错误，"
                    "拒绝回落旧副本）")
            if announce:
                _announce(label, explicit, candidates, env_var)
            return explicit
    for path in candidates:
        if path and os.path.isfile(path):
            if announce:
                _announce(label, path, candidates, env_var)
            return path
    return None


def resolve_artifact_or_fail(candidates, env_var=None, label="artifact"):
    """smoke 顶层版：env 错位打印 FAIL 并 SystemExit(1)；缺失返回 None。"""
    try:
        return resolve_artifact(candidates, env_var=env_var, label=label)
    except ArtifactError as exc:
        print(f"FAIL {exc}")
        raise SystemExit(1)


def resolve_engine_lib(env_var="AURADSP_ENGINE_DLL", root=None,
                       platform=None, config="Release"):
    """引擎产物统一解析（构建真相源 → test/ 副本）；缺失返回 None。"""
    return resolve_artifact_or_fail(
        engine_lib_candidates(root, platform, config),
        env_var=env_var, label="engine")


def bridge_lib_candidates(bridge_dll, root=None, config="Release"):
    """Windows 桥产物候选：windows-drivers 构建真相源 → test/ 副本。"""
    root = root or REPO_ROOT
    return [
        os.path.join(root, "core", "desktop", "windows-drivers", "out",
                     config, bridge_dll),
        os.path.join(root, "test", bridge_dll),
    ]


def find_engine_lib(root=None, platform=None, config="Release"):
    """返回第一个存在的候选；都不存在时返回真相源路径（供报错展示）。

    兼容旧调用方（它们以 isfile 判缺失后 SKIP）；回落 test/ 副本时
    向 stderr 明示警告，免得整批对旧引擎判绿而无人察觉（TST1-24）。
    新代码请用 resolve_engine_lib()（缺失返回 None、env 错位判红）。
    """
    candidates = engine_lib_candidates(root, platform, config)
    for path in candidates:
        if os.path.isfile(path):
            if path != candidates[0]:
                print(f"[artifact] WARN engine 构建真相源缺失"
                      f"（{candidates[0]}），回落副本 {path} "
                      f"({_mtime_text(path)}) 可能陈旧",
                      file=sys.stderr)
            return path
    return candidates[0]


def repo_root_from(file_path, levels=2):
    """由 __file__ 推导仓库根：test/smoke/x.py 与 tools/gates/x.py 均为 2 层。

    替代 `ROOT = <作者机绝对路径>` 硬编码（S1-②）。
    """
    path = os.path.dirname(os.path.abspath(file_path))
    for _ in range(levels):
        path = os.path.dirname(path)
    return path
