#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""installer/build/linux/build.py - Linux 平台构建器。

从干净拉取到 bundle 就绪（原 pack.sh 52–61 行）：

  cmake 预设 linux-x64（-DAURADSP_BUILD_HOST_X86=ON，32 位桥是发行必需）
    → cmake --build linux-x64-release
    → libprojectM SDK（缺失或来源印章不符时自 vendor 源码构建）
    → projectM 桥独立构建（RPath 钉 $ORIGIN，与 Windows 独立 configure 同口径）
    → flutter build linux --release --no-tree-shake-icons
    → tools/build/sync_artifacts.py（退出码 0/2 容忍）

两个刻意的口径：

- **必须 `--no-tree-shake-icons`**：项目用动态 IconData，摇树会砍掉图标。
- **sync_artifacts 非零不致命（仅 rc=2）**：它退出码 2 表示「有可选目标被
  跳过」（如 dist 分发目录不存在）。bundle 是否真的完整，以下一步的
  `bundle.check_bundle` 为准，而不是靠 sync 的返回值猜。
"""

from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Callable, Iterable, List, Sequence

_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from installer.build.common import (  # noqa: E402
    BuildError,
    build_environment,
    die,
    host_platform,
    host_supports,
    load_toolchain_module,
    log,
    resolve_tool,
    warn,
)
from installer.build.params import (  # noqa: E402
    BuildConfig,
    BuildParams,
    Platform,
    normalize_config,
)

ROOT = _REPO_ROOT
APP_DIR = ROOT / "app" / "auradsp_app"
SYNC_ARTIFACTS = ROOT / "tools" / "build" / "sync_artifacts.py"

# projectM 桥接线（PM-LNX-1，2026-12-08）：SDK 与桥构建目录都在
# build/ 下（.gitignore 覆盖），布局与 Windows 侧
# build/projectm-sdk/windows-x64-msvc + build/projectm-bridge 对位。
PM_SDK_INSTALL = ROOT / "build" / "projectm-sdk" / "linux-x64" / "install"
PM_BRIDGE_SRC = ROOT / "core" / "desktop" / "visualizer" / "projectm_bridge"
PM_BRIDGE_BUILD = ROOT / "build" / "projectm-bridge-linux"
PM_BRIDGE_SO = PM_BRIDGE_BUILD / "auradsp_projectm_bridge.so"

# libprojectM 构建选项（与 Android 静态构建的特性口径对齐）：
# 共享库、桌面 GL（非 GLES）、playlist 关、内置 GLM 与
# projectM-eval（不依赖系统包），安装布局 lib/ 钉死以便桥的
# find_library 定位。SDK 唯一来源 vendor/libprojectm（PM-NORM-1）。
_PM_SDK_CMAKE_OPTS = [
    "-DCMAKE_BUILD_TYPE=Release",
    "-DBUILD_SHARED_LIBS=ON",
    "-DENABLE_GLES=OFF",
    "-DENABLE_PLAYLIST=OFF",
    "-DENABLE_SYSTEM_GLM=OFF",
    "-DENABLE_SYSTEM_PROJECTM_EVAL=OFF",
    "-DENABLE_DEBUG_POSTFIX=OFF",
    "-DBUILD_TESTING=OFF",
    "-DBUILD_DOCS=OFF",
    "-DENABLE_CXX_INTERFACE=OFF",
    "-DENABLE_VERBOSE_LOGGING=OFF",
    "-DCMAKE_INSTALL_LIBDIR=lib",
]

# INS-10：SDK 来源印章。现存 SDK 不再盲信——印章记录 vendor 源码树
# 指纹 + 构建选项，任一不符（vendor 更新/异机拷贝/无印章旧 SDK）即
# 重编，PM-NORM-1「三平台同源 vendor」才闭环到复用路径。
_SDK_STAMP = ".auradsp-sdk-stamp.json"

ALL_STEPS = ("engine", "projectm", "flutter", "sync")


def _fail_with(fail) -> Exception:
    """将 die 风格的工厂统一成异常对象。"""
    exc = fail("构建失败")
    if isinstance(exc, BaseException):
        return exc
    return BuildError(str(exc))


def _die_fn(die_fn=None) -> Callable[[str], BaseException]:
    """返回 (msg) -> BaseException 的失败工厂。

    common.die / packkit.common.die 返回 SystemExit（调用方 raise 它），
    BuildError 本身是异常类，构造函数同样返回异常对象。
    """
    fail = die_fn or die

    def _make(msg: str) -> BaseException:
        result = fail(msg)
        if isinstance(result, BaseException):
            return result
        return BuildError(str(result))

    return _make


def _run(cmd: Sequence[str], cwd: Path, what: str, *,
         log_fn=None, die_fn=None, runner=None, env=None) -> None:
    """执行构建命令；失败抛 die_fn 生成的异常（默认 SystemExit）。

    env 非 None 时透传给子进程（toolchain overlay）；None 时保持旧调用形态，
    兼容既有单测的 `run(cmd, cwd, what)` 3 参替身。
    """
    logger = log_fn or log
    fail = _die_fn(die_fn)
    logger(f"{what}: {' '.join(str(x) for x in cmd)}")
    run = runner or subprocess.run
    kwargs = {"env": env} if env is not None else {}
    r = run(list(cmd), cwd=str(cwd), **kwargs)
    if r.returncode != 0:
        raise fail(f"{what} 失败（rc={r.returncode}）")


def _call_run(run_fn, cmd, cwd, what, env=None):
    """按 env 是否给定向 run_fn 透传 kwarg，保住 3 参替身契约。"""
    if env is None:
        return run_fn(cmd, cwd, what)
    return run_fn(cmd, cwd, what, env=env)


def _call_fn(fn, env=None, *args, **kwargs):
    """调用可注入的构建阶段函数；env 非 None 时作为关键字参数传入。"""
    if env is not None:
        kwargs["env"] = env
    return fn(*args, **kwargs)


# ---------------------------------------------------------------------------
# 外部 projectM SDK（2026-12-24 补充计划 B2.2）
# ---------------------------------------------------------------------------

def _normalize_projectm_sdk_root(root) -> Path | None:
    """校验 projectM SDK 布局并返回规范化根（Release 布局下返回 Release 子目录）。

    判据与 `tools/run.py::_projectm_root` 的 Linux 分支一致：
      1. 目录存在；
      2. `include/projectM-4/core.h`（或 `Release/include/...`）存在；
      3. `lib/`、`bin/` 或 `Release/src/libprojectM/` 下有
         `libprojectM-4.so` 或版本化 `libprojectM-4.so.*`。
    """
    try:
        r = Path(str(root)).expanduser()
    except (TypeError, ValueError):
        return None
    if not r.is_dir():
        return None
    if not (r / "include" / "projectM-4" / "core.h").is_file():
        alt = r / "Release" / "include" / "projectM-4" / "core.h"
        if not alt.is_file():
            return None
        r = r / "Release"
    for libdir in (r / "lib", r / "bin",
                   r / "Release" / "src" / "libprojectM"):
        if not libdir.is_dir():
            continue
        if (libdir / "libprojectM-4.so").is_file():
            return r
        if any(libdir.glob("libprojectM-4.so.*")):
            return r
    return None


def _external_projectm_sdk() -> Path | None:
    """从根 toolchain 配置解析有效的外部 projectM SDK；无效/未登记返回 None。

    候选顺序：`sdk.projectm_linux_x64` → `sdk.projectm`。只做判据校验，
    不读取任何环境变量（构建子进程的 `AURADSP_PROJECTM_ROOT` 由本解析
    结果决定，避免 toolchain 导入期副作用与构建层重复来源）。
    """
    tc = load_toolchain_module()
    if tc is None:
        return None
    for key in ("projectm_linux_x64", "projectm"):
        try:
            raw = tc.sdk(key)
        except Exception:  # noqa: BLE001
            raw = ""
        if not raw:
            continue
        valid = _normalize_projectm_sdk_root(raw)
        if valid is not None:
            return valid
    return None


def _registered_projectm_sdk_raw() -> str:
    """返回 toolchain 登记的第一个非空 projectM Linux SDK 原值（仅展示用）。"""
    tc = load_toolchain_module()
    if tc is None:
        return ""
    for key in ("projectm_linux_x64", "projectm"):
        try:
            raw = tc.sdk(key)
        except Exception:  # noqa: BLE001
            raw = ""
        if raw:
            return str(raw)
    return ""


def _vendor_fingerprint(src: Path) -> str:
    """vendor 源码树指纹：相对路径 + 内容哈希（链接记目标）。"""
    src = Path(src)
    h = hashlib.sha256()
    for path in sorted(src.rglob("*")):
        rel = path.relative_to(src).as_posix()
        if path.is_symlink():
            h.update(f"{rel}\0link:{os.readlink(path)}\0".encode())
        elif path.is_file():
            h.update(f"{rel}\0".encode())
            with path.open("rb") as fh:
                for chunk in iter(lambda: fh.read(1 << 20), b""):
                    h.update(chunk)
            h.update(b"\0")
    return h.hexdigest()


def _write_sdk_stamp(install: Path, src: Path, *,
                     cmake_opts: Sequence[str] | None = None,
                     fingerprint_fn: Callable[[Path], str] | None = None) -> None:
    opts = list(_PM_SDK_CMAKE_OPTS if cmake_opts is None else cmake_opts)
    fingerprint = (fingerprint_fn or _vendor_fingerprint)(Path(src))
    stamp = {
        "vendor_fingerprint": fingerprint,
        "cmake_opts": opts,
        "platform": "linux-x64",
    }
    (Path(install) / _SDK_STAMP).write_text(
        json.dumps(stamp, indent=2) + "\n", encoding="utf-8")


def _sdk_rebuild_reason(install: Path, src: Path, *,
                        cmake_opts: Sequence[str] | None = None,
                        fingerprint_fn: Callable[[Path], str] | None = None
                        ) -> str | None:
    """SDK 可复用返回 None；否则返回需重编的原因（平实文案，直接打日志）。"""
    install = Path(install)
    src = Path(src)
    opts = list(_PM_SDK_CMAKE_OPTS if cmake_opts is None else cmake_opts)
    fingerprint = (fingerprint_fn or _vendor_fingerprint)
    lib = install / "lib"
    if not (lib / "libprojectM-4.so").exists():
        return "SDK 共享库缺失"
    if not (lib / "libprojectM-4.so.4").exists():
        return "SDK soname 链接 libprojectM-4.so.4 缺失"
    if not (install / "include" / "projectM-4" / "core.h").exists():
        return "SDK 头文件缺失"
    stamp_path = install / _SDK_STAMP
    if not stamp_path.is_file():
        return "SDK 无来源印章（旧构建或异机拷贝）"
    try:
        stamp = json.loads(stamp_path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return "SDK 来源印章损坏"
    if stamp.get("cmake_opts") != opts:
        return "SDK 构建选项已变更"
    if stamp.get("vendor_fingerprint") != fingerprint(src):
        return "vendor/libprojectm 源码已更新"
    return None


def _cmake_exe() -> str:
    """解析 cmake 路径；找不到时仍返回 \"cmake\" 交 PATH/子进程报错。"""
    try:
        return resolve_tool("cmake") or "cmake"
    except Exception:  # noqa: BLE001
        return "cmake"


def _build_pm_sdk(*, root: Path | None = None,
                  pm_sdk_install: Path | None = None,
                  run=None, die_fn=None, log_fn=None,
                  write_stamp=None, env=None) -> None:
    """自 vendor 源码构建 libprojectM SDK（原 tools/linux 脚本迁入）。

    产物：build/projectm-sdk/linux-x64/install（与 Windows SDK 同
    布局）。构建后自检头文件与共享库在位，缺一即失败。
    """
    root_p = ROOT if root is None else Path(root)
    install = PM_SDK_INSTALL if pm_sdk_install is None else Path(pm_sdk_install)
    fail = _die_fn(die_fn)
    run_fn = run or _run
    stamp_fn = write_stamp or _write_sdk_stamp
    src = root_p / "vendor" / "libprojectm" / "source"
    build_dir = root_p / "build" / "projectm-sdk" / "linux-x64" / "build"
    cmake = _cmake_exe()

    _call_run(run_fn, [cmake, "-S", str(src), "-B", str(build_dir),
                       f"-DCMAKE_INSTALL_PREFIX={install}",
                       *_PM_SDK_CMAKE_OPTS],
              root_p, "libprojectM SDK configure", env)
    _call_run(run_fn, [cmake, "--build", str(build_dir),
                       "-j", str(os.cpu_count() or 4)],
              root_p, "libprojectM SDK", env)
    _call_run(run_fn, [cmake, "--install", str(build_dir)], root_p,
              "libprojectM SDK install", env)
    if not (install / "include" / "projectM-4" / "core.h").exists():
        raise fail(f"libprojectM SDK 安装后头文件缺失: "
                   f"{install}/include/projectM-4/core.h")
    if not (install / "lib" / "libprojectM-4.so").exists():
        raise fail(f"libprojectM SDK 安装后共享库缺失: "
                   f"{install}/lib/libprojectM-4.so")
    if not (install / "lib" / "libprojectM-4.so.4").exists():
        raise fail(f"libprojectM SDK 安装后 soname 链接缺失: "
                   f"{install}/lib/libprojectM-4.so.4")
    stamp_fn(install, src)


def _build_projectm(*, root: Path | None = None,
                    pm_sdk_install: Path | None = None,
                    pm_bridge_src: Path | None = None,
                    pm_bridge_build: Path | None = None,
                    pm_bridge_so: Path | None = None,
                    run=None, build_pm_sdk=None, sdk_rebuild_reason=None,
                    die_fn=None, log_fn=None, env=None,
                    external_sdk=None) -> None:
    """确保 libprojectM SDK 在位并构建 projectM 桥。

    2026-12-24 补充计划（B2.2）：优先使用根 toolchain 登记的**有效**外部
    projectM SDK（跳过本地印章校验与 vendor 重编）；无效或未登记时回退
    本地 `build/projectm-sdk/linux-x64/install` 的印章校验 + vendor 重编。

    桥照 Windows 范式独立 configure——桥 CMake 只认 AURADSP_PROJECTM_ROOT
    下的 include/ 与 lib/。桥是发行必需件（bundle 门禁同口径），构建失败
    或产物缺失直接失败，不降级。
    `external_sdk=False` 强制走本地路径（测试密封注入点）。
    """
    root_p = ROOT if root is None else Path(root)
    install = PM_SDK_INSTALL if pm_sdk_install is None else Path(pm_sdk_install)
    bridge_src = (PM_BRIDGE_SRC if pm_bridge_src is None
                  else Path(pm_bridge_src))
    bridge_build = (PM_BRIDGE_BUILD if pm_bridge_build is None
                    else Path(pm_bridge_build))
    bridge_so = (PM_BRIDGE_SO if pm_bridge_so is None
                 else Path(pm_bridge_so))
    fail = _die_fn(die_fn)
    logger = log_fn or log
    run_fn = run or _run
    rebuild_sdk = build_pm_sdk or _build_pm_sdk
    rebuild_reason_fn = sdk_rebuild_reason or _sdk_rebuild_reason
    cmake = _cmake_exe()

    if external_sdk is None:
        external: Path | None = _external_projectm_sdk()
    elif external_sdk is False:
        external = None
    else:
        external = _normalize_projectm_sdk_root(external_sdk)

    if external is not None:
        logger(f"使用外部 projectM SDK：{external}")
        sdk_root = external
    else:
        # INS-10：现存 SDK 先验印章，不符即自 vendor 重编（cmake 增量，
        # 便宜）；重编后仍不符说明构建产出异常，不带病编桥。
        vendor_src = root_p / "vendor" / "libprojectm" / "source"
        reason = rebuild_reason_fn(install, vendor_src)
        if reason is not None:
            logger(f"libprojectM SDK 需重编：{reason}")
            _call_fn(rebuild_sdk, env)
            reason = rebuild_reason_fn(install, vendor_src)
            if reason is not None:
                raise fail(f"libprojectM SDK 重编后仍不合格：{reason}"
                           f"（{install}）")
        sdk_root = install

    # RUNPATH 必须钉 $ORIGIN：桥与 libprojectM 在 bundle lib/ 同目录
    # 并置，不钉时 CMake 会把 SDK 安装目录的绝对路径写进构建 rpath，
    # 产物在本机能跑、到用户机器找不到 libprojectM-4.so.4（P4 审计
    # 实测踩中）。BUILD_WITH_INSTALL_RPATH 让原地产物直接带安装 rpath。
    _call_run(run_fn,
              [cmake, "-S", str(bridge_src), "-B", str(bridge_build),
               "-DCMAKE_BUILD_TYPE=Release",
               "-DCMAKE_BUILD_WITH_INSTALL_RPATH=ON",
               "-DCMAKE_INSTALL_RPATH=$ORIGIN",
               "-DAURADSP_BUILD_PROJECTM_BRIDGE=ON",
               f"-DAURADSP_PROJECTM_ROOT={sdk_root}"],
              root_p, "projectM bridge configure", env)
    _call_run(run_fn,
              [cmake, "--build", str(bridge_build),
               "-j", str(os.cpu_count() or 4)],
              root_p, "projectM bridge", env)
    if not bridge_so.exists():
        raise fail(f"projectM 桥构建未产出: {bridge_so}")


def _normalize_targets(targets: Iterable[str] | None) -> set[str]:
    if not targets:
        return set(ALL_STEPS)
    normalized = {str(t).strip().lower() for t in targets if str(t).strip()}
    if not normalized or "all" in normalized:
        return set(ALL_STEPS)
    return normalized


def _require_tool(name: str, missing_msg: str, fail) -> str:
    found = resolve_tool(name)
    if found:
        return found
    raise fail(missing_msg)


def build_linux(*, root: Path | None = None,
                app_dir: Path | None = None,
                sync_artifacts: Path | None = None,
                targets: Iterable[str] | None = None,
                config: str = "Release",
                run=None, build_projectm=None,
                die_fn=None, log_fn=None, warn_fn=None,
                runner=None, env=None,
                external_sdk=None) -> None:
    """执行 Linux 构建（默认全步骤；可按 targets 选择步骤）。

    env 非 None 时透传给 cmake / flutter / sync / projectM 各子进程（构建
    入口与 packkit 薄壳注入 `common.build_environment()`）；为 None 时保持
    旧调用形态，兼容既有 3 参 run 替身契约。`external_sdk=False` 密封
    外部 projectM SDK 解析（测试注入点）。
    """
    root_p = ROOT if root is None else Path(root)
    app_p = APP_DIR if app_dir is None else Path(app_dir)
    sync_p = SYNC_ARTIFACTS if sync_artifacts is None else Path(sync_artifacts)
    steps = _normalize_targets(targets)
    cfg = normalize_config(config)
    fail = _die_fn(die_fn)
    logger = log_fn or log
    warning = warn_fn or warn
    run_fn = run or _run
    cfg_suffix = "debug" if cfg == "Debug" else "release"
    flutter_mode = "--debug" if cfg == "Debug" else "--release"

    if "engine" in steps or "projectm" in steps:
        _require_tool(
            "cmake",
            "找不到 cmake（引擎构建需要，装 cmake + ninja）",
            fail,
        )

    if "engine" in steps:
        cmake = resolve_tool("cmake") or "cmake"
        _call_run(run_fn, [cmake, "--preset", "linux-x64",
                           "-DAURADSP_BUILD_HOST_X86=ON"],
                  root_p, "configure", env)
        _call_run(run_fn, [cmake, "--build", "--preset",
                           f"linux-x64-{cfg_suffix}"],
                  root_p, "engine", env)

    if "projectm" in steps:
        projectm_fn = build_projectm or _build_projectm
        if external_sdk is None and env is None:
            projectm_fn()
        else:
            kwargs = {}
            if env is not None:
                kwargs["env"] = env
            if external_sdk is not None:
                kwargs["external_sdk"] = external_sdk
            projectm_fn(**kwargs)

    if "flutter" in steps:
        flutter = _require_tool(
            "flutter",
            "找不到 flutter（先安装 Flutter 并加入 PATH）",
            fail,
        )
        _call_run(run_fn, [flutter, "build", "linux", flutter_mode,
                           "--no-tree-shake-icons"],
                  app_p, "flutter bundle", env)

    if "sync" in steps:
        logger(f"sync: {sync_p}")
        sync_run = runner or subprocess.run
        sync_kwargs = {"env": env} if env is not None else {}
        r = sync_run([sys.executable, str(sync_p)], cwd=str(root_p),
                     **sync_kwargs)
        if r.returncode not in (0, 2):
            raise fail(f"sync_artifacts 失败（rc={r.returncode}）")
        if r.returncode == 2:
            warning("sync_artifacts 有跳过项，以 bundle 完整性检查为准")


class LinuxBuilder:
    """Linux 平台构建器。"""

    def __init__(self, project_root: Path | str | None = None):
        self.project_root = Path(project_root or ROOT).resolve()
        self.app_dir = self.project_root / "app" / "auradsp_app"
        self.sync_artifacts = (self.project_root / "tools" / "build"
                               / "sync_artifacts.py")
        self.pm_sdk_install = (self.project_root / "build" / "projectm-sdk"
                               / "linux-x64" / "install")
        self.pm_bridge_src = (self.project_root / "core" / "desktop"
                              / "visualizer" / "projectm_bridge")
        self.pm_bridge_build = (self.project_root / "build"
                                / "projectm-bridge-linux")
        self.pm_bridge_so = (self.pm_bridge_build
                             / "auradsp_projectm_bridge.so")

    @staticmethod
    def _fail(msg: str) -> BuildError:
        return BuildError(msg)

    def _run(self, cmd, cwd, what, *, env=None):
        return _run(cmd, cwd, what, log_fn=log, die_fn=self._fail,
                    env=env)

    def _build_pm_sdk(self, *, env=None):
        return _build_pm_sdk(
            root=self.project_root,
            pm_sdk_install=self.pm_sdk_install,
            run=self._run,
            die_fn=self._fail,
            log_fn=log,
            write_stamp=self._write_sdk_stamp,
            env=env,
        )

    def _write_sdk_stamp(self, install: Path, src: Path):
        return _write_sdk_stamp(install, src)

    def _build_projectm(self, *, env=None, external_sdk=None):
        return _build_projectm(
            root=self.project_root,
            pm_sdk_install=self.pm_sdk_install,
            pm_bridge_src=self.pm_bridge_src,
            pm_bridge_build=self.pm_bridge_build,
            pm_bridge_so=self.pm_bridge_so,
            run=self._run,
            build_pm_sdk=self._build_pm_sdk,
            sdk_rebuild_reason=_sdk_rebuild_reason,
            die_fn=self._fail,
            log_fn=log,
            env=env,
            external_sdk=external_sdk,
        )

    def validate_environment(self, params: BuildParams | None = None) -> bool:
        """验证 Linux 构建环境（不做真实编译）。"""
        log("验证 Linux 构建环境")
        if not host_supports("linux"):
            print(f"  失败: Linux 构建只能在 Linux 宿主执行"
                  f"（当前宿主: {host_platform()}）")
            return False
        targets = (set(_normalize_targets(params.targets))
                   if params is not None else set(ALL_STEPS))
        if params is not None and params.skip_flutter:
            targets.discard("flutter")
        required: List[str] = []
        if "engine" in targets or "projectm" in targets:
            required.extend(["cmake", "ninja"])
        if "flutter" in targets:
            required.append("flutter")

        missing: List[str] = []
        for name in required:
            resolved = resolve_tool(name)
            if resolved:
                print(f"  通过 {name} ({resolved})")
            else:
                missing.append(name)
                print(f"  失败 {name}: 未找到（检查 toolchain.local.json 或 PATH）")

        if not self.app_dir.is_dir() and "flutter" in targets:
            print(f"  失败 应用目录缺失: {self.app_dir}")
            missing.append("app_dir")

        if "projectm" in targets:
            external = _external_projectm_sdk()
            if external is not None:
                print(f"  通过 projectM SDK (外部): {external}")
            else:
                raw = _registered_projectm_sdk_raw()
                why = (f"登记路径无效: {raw}" if raw
                       else "未登记 sdk.projectm_linux_x64")
                print(f"  提示 projectM SDK: {why}；"
                      f"回退本地自编 {self.pm_sdk_install}")

        if missing:
            print(f"[build] 缺失: {', '.join(missing)}")
            print("修复建议:")
            print("  1. 检查 toolchain.local.json 配置")
            print("  2. 确认工具在 PATH 中")
            print("  3. 运行: python tools/run.py check-toolchain --probe")
            return False

        log("环境验证通过")
        return True

    def clean(self, config: str = "Release") -> None:
        cfg = normalize_config(config)
        log(f"清理 Linux {cfg} 构建产物")
        dirs = [
            self.project_root / "build" / "linux",
            self.project_root / "build" / "projectm-sdk" / "linux-x64",
            self.pm_bridge_build,
            self.app_dir / "build" / "linux",
        ]
        external = _external_projectm_sdk()
        for dir_path in dirs:
            if not dir_path.exists():
                continue
            # 外部 projectM SDK 由用户自己管理，clean 绝不删除其路径。
            if external is not None:
                ext = external.resolve()
                target = dir_path.resolve()
                if ext == target or target in ext.parents:
                    print(f"  跳过外部 projectM SDK: {ext}")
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

    def build(self, params: BuildParams) -> None:
        if params.platform != Platform.LINUX:
            raise BuildError("LinuxBuilder 只接受 linux 平台参数")
        targets = list(params.targets or ["all"])
        if params.skip_flutter:
            normalized = _normalize_targets(targets)
            normalized.discard("flutter")
            targets = [step for step in ALL_STEPS if step in normalized]
            if not targets:
                return
        build_linux(
            root=self.project_root,
            app_dir=self.app_dir,
            sync_artifacts=self.sync_artifacts,
            targets=targets,
            config=params.config.value,
            run=self._run,
            build_projectm=self._build_projectm,
            die_fn=self._fail,
            log_fn=log,
            warn_fn=warn,
            runner=subprocess.run,
            env=build_environment(),
        )


def main(argv: list[str] | None = None) -> int:
    """Linux 平台构建命令行入口。"""
    from installer.build.build import run_cli
    return run_cli(platform=Platform.LINUX, argv=argv, prog="build-linux")


if __name__ == "__main__":
    sys.exit(main())
