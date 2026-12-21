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
整脚本依赖引擎的冒烟直接用 require_engine_lib()（C3，2026-12-20）：
缺失即打印 SKIP 并 SystemExit(2)，不必各自再写 os.path.exists 守卫。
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
    """候选位置，顺序即优先级：构建真相源 → binaries/ → test/ 旧根。

    T1（2026-12-12 test 整理）：测试二进制集中到 `test/binaries/<platform>/`
    （由 sync_artifacts / build_engine.sh 写入）。旧位置 `test/<lib>` 保留在
    候选末尾作为兼容期回落，等全部同步脚本切换完成后再移除。
    """
    root = root or REPO_ROOT
    platform = platform or current_platform()
    name = engine_lib_name(platform)
    return [
        engine_lib_path(root, platform, config),
        binaries_path(name, root, platform),
        os.path.join(root, "test", name),          # 兼容期：旧位置
    ]


# ---------------------------------------------------------------------------
# 测试二进制集中区（T1，2026-12-12）
#
# 背景：test/ 根过去散着 10 个二进制（引擎库、插件宿主 exe、三桥 dll、
# nativeapi、两个测试插件 exe），与 smoke/ui/ 等源码目录混在一起。
# 现在统一到 test/binaries/<platform>/，路径只在本模块定义一次。
# ---------------------------------------------------------------------------

def binaries_dir(root=None, platform=None):
    """`test/binaries/<platform>/` 的绝对路径（目录可能不存在）。"""
    root = root or REPO_ROOT
    platform = platform or current_platform()
    return os.path.join(root, "test", "binaries", platform)


def binaries_path(name, root=None, platform=None):
    """某个测试二进制在新位置 `test/binaries/<platform>/<name>`。"""
    return os.path.join(binaries_dir(root, platform), name)


def binary_candidates(name, root=None, platform=None, config="Release",
                      truth_path=None):
    """任意测试二进制的候选顺序：构建真相源 → binaries/ → test/ 旧根。

    truth_path 给定时（如插件宿主 exe 的真实构建位置）放在最前，
    与 engine_lib_candidates 的语义一致：真相源优先，副本回落并告警。
    """
    root = root or REPO_ROOT
    platform = platform or current_platform()
    cands = []
    if truth_path:
        cands.append(truth_path if os.path.isabs(truth_path)
                     else os.path.join(root, truth_path))
    cands.append(binaries_path(name, root, platform))
    cands.append(os.path.join(root, "test", name))  # 兼容期：旧位置
    return cands


def resolve_binary(name, root=None, platform=None, truth_path=None,
                   env_var=None, label=None, config="Release"):
    """解析任意测试二进制；缺失返回 None（调用方按惯例 SKIP）。

    与 resolve_engine_lib 同口径：env 显式指定错误时抛 ArtifactError，
    不静默回落旧副本；回落非真相源候选时会告警。
    """
    cands = binary_candidates(name, root, platform, config, truth_path)
    return resolve_artifact_or_fail(cands, env_var=env_var,
                                    label=label or name)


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


def require_engine_lib(env_var="AURADSP_ENGINE_DLL", root=None,
                       platform=None, config="Release"):
    """smoke 顶层版：引擎产物缺失 → 打印 SKIP 并以 2 退出（整脚本未执行主契约）。

    C3（2026-12-20）：此前 90+ 个冒烟写 `DLL = resolve_engine_lib()` 后直接
    `os.path.exists(DLL)` / `ctypes.CDLL(DLL)`，引擎缺失时以 NoneType 崩溃判红
    （TypeError / AttributeError），runner 计 FAIL 且报错难懂。按
    test/smoke/_skip.py 的整脚本 SKIP 约定：缺失 → SKIP + SystemExit(2)，
    runner 计 SKIPPED；发布门禁要求「必须实跑」用 runner --strict-env-skip。
    env 显式错位仍与 resolve_engine_lib 同口径（FAIL + SystemExit(1)）。
    需要自己处理缺失（部分段落跳过）的脚本继续用 resolve_engine_lib()。
    """
    path = resolve_engine_lib(env_var=env_var, root=root, platform=platform,
                              config=config)
    if not path:
        print("SKIP（%s 不存在：未构建或未解析到，整脚本跳过）"
              % engine_lib_name(platform))
        raise SystemExit(2)
    return path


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
