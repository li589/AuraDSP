#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""installer/build/android/build.py - Android 平台构建器。

`--build` 的固定顺序：

  1. `flutter build apk --release --split-per-abi`
  2. `flutter build apk --release`（universal）
  3. `flutter build appbundle --release`
  4. `core/android/ksu_module/build_module.py`（有 HAL 效果库时）

三条 Flutter 命令都带 `--no-tree-shake-icons`（动态 IconData 会被摇树
裁成空白）与 `--target-platform android-arm,android-arm64`（发行只覆盖
两个 ABI；x86_64 仅用于模拟器，不进入 split 包）。

KSU 模块是可选件：`ksu=auto` 时 HAL `.so` 缺失只告警跳过；`require`
时缺失即失败；`skip` 时完全不碰。
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from installer.build.common import (  # noqa: E402
    BuildError,
    build_environment,
    die,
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
ANDROID_KSU_DIR = ROOT / "core" / "android" / "ksu_module"
ANDROID_KSU_OUT = ANDROID_KSU_DIR / "out"
ANDROID_KSU_MODULE_PROP = ANDROID_KSU_DIR / "module.prop"
ANDROID_HAL_EFFECT_DIR = ROOT / "core" / "android" / "hal" / "effect"
ANDROID_HAL_BUILD_DIR = ANDROID_HAL_EFFECT_DIR / "build"
ANDROID_HAL_EFFECT_SO = ANDROID_HAL_BUILD_DIR / "libauradsp_effect.so"
ANDROID_HAL_ABI = "arm64-v8a"
ANDROID_HAL_PLATFORM = "android-34"

FLUTTER_TARGETS = "android-arm,android-arm64"


class HalUnavailable(BuildError):
    """HAL 构建前置缺失（NDK / SDK CMake / aidl-gen）。

    与编译失败区分：`--ksu auto` 只对前置缺失告警跳过；真正的
    编译/配置失败仍向上抛出，避免把坏 HAL 静默当成「没有 HAL」。
    """


def find_flutter_exe() -> str | None:
    """定位 flutter：优先 toolchain 钉版路径，再回退 PATH。"""
    try:
        resolved = resolve_tool("flutter")
    except Exception:  # noqa: BLE001
        resolved = None
    if resolved and Path(resolved).is_file():
        return str(resolved)
    for name in ("flutter", "flutter.bat", "flutter.exe"):
        found = shutil.which(name)
        if found:
            return found
        if name.endswith((".bat", ".exe")) and sys.platform != "win32":
            continue
    return None


# 兼容旧命名（packkit 壳层与测试使用 flutter_exe 这个名字）。
flutter_exe = find_flutter_exe


def _version_key(name: str) -> tuple[int, ...]:
    return tuple(int(part) if part.isdigit() else 0
                 for part in re.split(r"[.\-]", name))


def _toolchain_android_value(key: str) -> str:
    tc = load_toolchain_module()
    if tc is None:
        return ""
    try:
        return str(tc.android(key) or "").strip()
    except Exception:  # noqa: BLE001
        return ""


def find_android_sdk(env: dict[str, str] | None = None,
                     root: Path | None = None) -> Path | None:
    """定位 Android SDK：显式 env → toolchain android.sdk_root → local.properties。"""
    env_map = env if env is not None else os.environ
    for key in ("ANDROID_HOME", "ANDROID_SDK_ROOT", "ANDROID_SDK"):
        raw = env_map.get(key)
        if raw:
            p = Path(str(raw)).expanduser()
            if p.is_dir():
                return p
    raw = _toolchain_android_value("sdk_root")
    if raw:
        p = Path(raw).expanduser()
        if p.is_dir():
            return p
    root_p = Path(root) if root is not None else ROOT
    local = root_p / "app" / "auradsp_app" / "android" / "local.properties"
    if local.is_file():
        try:
            text = local.read_text(encoding="utf-8", errors="replace")
        except OSError:
            return None
        for line in text.splitlines():
            line = line.strip()
            if line.startswith("sdk.dir="):
                p = Path(line.split("=", 1)[1].strip()).expanduser()
                if p.is_dir():
                    return p
    return None


def find_android_ndk(env: dict[str, str] | None = None,
                     root: Path | None = None) -> Path | None:
    """定位 Android NDK：显式 env → toolchain android.ndk_root → SDK ndk/*。"""
    env_map = env if env is not None else os.environ
    for key in ("ANDROID_NDK_ROOT", "ANDROID_NDK_HOME", "ANDROID_NDK"):
        raw = env_map.get(key)
        if raw:
            p = Path(str(raw)).expanduser()
            if p.is_dir():
                return p
    raw = _toolchain_android_value("ndk_root")
    if raw:
        p = Path(raw).expanduser()
        if p.is_dir():
            return p
    sdk = find_android_sdk(env_map, root)
    if sdk is not None and (sdk / "ndk").is_dir():
        dirs = [p for p in (sdk / "ndk").iterdir() if p.is_dir()]
        if dirs:
            return max(dirs, key=lambda p: _version_key(p.name))
    return None


def find_android_cmake(sdk: Path | None = None,
                       env: dict[str, str] | None = None) -> str | None:
    """定位 Android SDK 自带 CMake（优先）或 toolchain/PATH 的 cmake。"""
    if sdk is not None:
        cmake_root = Path(sdk) / "cmake"
        if cmake_root.is_dir():
            dirs = [p for p in cmake_root.iterdir() if p.is_dir()]
            for d in sorted(dirs, key=lambda p: _version_key(p.name),
                            reverse=True):
                for name in ("cmake.exe", "cmake"):
                    cand = d / "bin" / name
                    if cand.is_file():
                        return str(cand)
    return resolve_tool("cmake")


def find_android_ninja(sdk: Path | None = None,
                       env: dict[str, str] | None = None) -> str | None:
    """定位 ninja：toolchain/PATH → SDK cmake/*/bin/ninja。"""
    found = resolve_tool("ninja")
    if found:
        return found
    if sdk is not None:
        cmake_root = Path(sdk) / "cmake"
        if cmake_root.is_dir():
            dirs = [p for p in cmake_root.iterdir() if p.is_dir()]
            for d in sorted(dirs, key=lambda p: _version_key(p.name),
                            reverse=True):
                for name in ("ninja.exe", "ninja"):
                    cand = d / "bin" / name
                    if cand.is_file():
                        return str(cand)
    return shutil.which("ninja") or shutil.which("ninja.exe")


def _run(cmd: list[str], cwd: Path, what: str,
         env: dict[str, str] | None = None, *,
         log_fn=None, die_fn=None, runner=None) -> None:
    logger = log_fn or log
    fail = die_fn or die
    logger(f"{what}: {' '.join(cmd)}")
    run_kwargs = {"env": env} if env is not None else {}
    run = runner or subprocess.run
    r = run(cmd, cwd=str(cwd), **run_kwargs)
    if r.returncode != 0:
        raise fail(f"{what} 失败（rc={r.returncode}）")


def build_apks(env: dict[str, str] | None = None, *,
               flutter_exe: str | None = None,
               config: str = "Release",
               app_dir: Path | None = None,
               log_fn=None,
               die_fn=None,
               runner=None) -> None:
    logger = log_fn or log
    fail = die_fn or die
    flutter = flutter_exe or find_flutter_exe()
    if not flutter:
        raise fail("找不到 flutter（先安装 Flutter 并加入 PATH）")

    cfg = normalize_config(config)
    mode = "--debug" if cfg == "Debug" else "--release"
    base = [flutter, "build"]
    common = [mode, "--target-platform", FLUTTER_TARGETS,
              "--no-tree-shake-icons"]
    cwd = Path(app_dir) if app_dir is not None else APP_DIR
    _run([*base, "apk", *common, "--split-per-abi"],
         cwd, "Android split APK", env=env,
         log_fn=logger, die_fn=fail, runner=runner)
    _run([*base, "apk", *common],
         cwd, "Android universal APK", env=env,
         log_fn=logger, die_fn=fail, runner=runner)
    _run([*base, "appbundle", *common],
         cwd, "Android AAB", env=env,
         log_fn=logger, die_fn=fail, runner=runner)


def build_hal(env: dict[str, str] | None = None, *,
              config: str = "Release",
              root: Path | None = None,
              hal_src: Path | None = None,
              hal_build: Path | None = None,
              hal_so: Path | None = None,
              cmake_exe: str | None = None,
              ndk_root: Path | None = None,
              ninja_exe: str | None = None,
              log_fn=None,
              warn_fn=None,
              die_fn=None,
              runner=None) -> Path:
    """用 toolchain 的 NDK/SDK CMake 构建 HAL 效果库（libauradsp_effect.so）。

    前置缺失（NDK / CMake / aidl-gen）抛 HalUnavailable，供 `--ksu auto`
    告警跳过；配置/编译命令失败按普通构建失败抛出。
    """
    logger = log_fn or log
    fail = die_fn or die
    root_p = Path(root) if root is not None else ROOT
    src = Path(hal_src) if hal_src is not None else root_p / "core" / "android" / "hal" / "effect"
    build_dir = Path(hal_build) if hal_build is not None else src / "build"
    so = Path(hal_so) if hal_so is not None else build_dir / "libauradsp_effect.so"
    cfg = normalize_config(config)
    env_map = env if env is not None else build_environment()

    ndk = Path(ndk_root) if ndk_root is not None else find_android_ndk(env_map, root_p)
    toolchain_file = (ndk / "build" / "cmake" / "android.toolchain.cmake") if ndk else None
    if ndk is None or toolchain_file is None or not toolchain_file.is_file():
        raise HalUnavailable(
            "找不到 Android NDK（在 toolchain*.json 的 android.ndk_root 配置，"
            "或设置 ANDROID_NDK_ROOT）")

    sdk = find_android_sdk(env_map, root_p)
    cmake = str(cmake_exe) if cmake_exe is not None else find_android_cmake(sdk, env_map)
    if not cmake:
        raise HalUnavailable(
            "找不到 Android SDK CMake（检查 SDK cmake/<ver>/bin 或 PATH 的 cmake）")
    if not (src / "CMakeLists.txt").is_file():
        raise HalUnavailable(f"HAL 源码目录缺失: {src}")
    aidl_gen = root_p / "core" / "android" / "aidl-gen" / "gen-src"
    if not aidl_gen.is_dir():
        raise HalUnavailable(
            "aidl-gen/gen-src 缺失（本地生成物，不入库）："
            "按 core/android/README.md §2 用 aidl 重新生成")

    ninja = str(ninja_exe) if ninja_exe is not None else find_android_ninja(sdk, env_map)
    configure = [
        cmake, "-S", str(src), "-B", str(build_dir), "-G", "Ninja",
        f"-DCMAKE_TOOLCHAIN_FILE={toolchain_file}",
        f"-DANDROID_ABI={ANDROID_HAL_ABI}",
        f"-DANDROID_PLATFORM={ANDROID_HAL_PLATFORM}",
        f"-DCMAKE_BUILD_TYPE={cfg}",
    ]
    if ninja:
        configure.append(f"-DCMAKE_MAKE_PROGRAM={ninja}")
    _run(configure, root_p, "HAL configure", env=env_map,
         log_fn=logger, die_fn=fail, runner=runner)
    _run([cmake, "--build", str(build_dir)], root_p, "HAL build",
         env=env_map, log_fn=logger, die_fn=fail, runner=runner)
    if not so.is_file():
        raise fail(f"HAL 构建未产出: {so}")
    logger(f"HAL 效果库: {so.name}（{so.stat().st_size / 1e6:.1f} MB）")
    return so


def read_module_prop(path: Path | None = None, *, die_fn=None) -> dict[str, str]:
    """读取 KSU `module.prop`。"""
    fail = die_fn or die
    prop_path = Path(path) if path is not None else ANDROID_KSU_MODULE_PROP
    if not prop_path.is_file():
        raise fail(f"KSU module.prop 缺失: {prop_path}")
    props: dict[str, str] = {}
    for line in prop_path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        props[key.strip()] = value.strip()
    for key in ("version", "versionCode"):
        if not props.get(key):
            raise fail(f"KSU module.prop 缺少 {key}: {prop_path}")
    return props


def ksu_zip_path(prop: dict[str, str], out_dir: Path | None = None) -> Path:
    """KSU 模块 zip 产物路径（与 build_module.py 命名一致）。"""
    base = Path(out_dir) if out_dir is not None else ANDROID_KSU_OUT
    return base / f"AuaraDSP_Engine_v{prop['version']}.zip"


def build_ksu(ksu: str = "auto",
              env: dict[str, str] | None = None, *,
              log_fn=None, warn_fn=None, die_fn=None,
              root: Path | None = None,
              hal_so: Path | None = None,
              ksu_dir: Path | None = None,
              ksu_out: Path | None = None,
              module_prop: Path | None = None,
              read_prop=None,
              ksu_path_fn=None,
              runner=None) -> Path | None:
    logger = log_fn or log
    warning = warn_fn or warn
    fail = die_fn or die

    if ksu == "skip":
        logger("KSU 模块: 跳过（--ksu skip）")
        return None

    hal_path = Path(hal_so) if hal_so is not None else ANDROID_HAL_EFFECT_SO
    if not hal_path.is_file():
        message = f"HAL 效果库缺失: {hal_path}"
        if ksu == "require":
            raise fail(message + "（--ksu require）")
        warning(message + "；跳过 KSU 模块（先构建 core/android/hal/effect）")
        return None

    ksu_root = Path(root) if root is not None else ROOT
    ksu_module_dir = Path(ksu_dir) if ksu_dir is not None else ANDROID_KSU_DIR
    _run([sys.executable, str(ksu_module_dir / "build_module.py")],
         ksu_root, "KSU module", env=env,
         log_fn=logger, die_fn=fail, runner=runner)

    if read_prop is not None:
        prop = read_prop()
    else:
        prop = read_module_prop(module_prop, die_fn=fail)
    if ksu_path_fn is not None:
        out = Path(ksu_path_fn(prop))
    else:
        out = ksu_zip_path(prop, out_dir=ksu_out)
    if not out.is_file():
        raise fail(f"KSU 模块打包后未找到产物: {out}")
    logger(f"KSU 模块: {out.name}（{out.stat().st_size / 1e6:.1f} MB）")
    return out


def build_all(ksu: str = "auto",
              env: dict[str, str] | None = None, *,
              config: str = "Release",
              log_fn=None, warn_fn=None, die_fn=None,
              flutter_exe: str | None = None,
              runner=None) -> None:
    build_apks(env=env, flutter_exe=flutter_exe, config=config,
               log_fn=log_fn, die_fn=die_fn, runner=runner)
    if ksu != "skip":
        try:
            build_hal(env=env, config=config, log_fn=log_fn,
                      warn_fn=warn_fn, die_fn=die_fn, runner=runner)
        except HalUnavailable as exc:
            if ksu == "require":
                raise
            (warn_fn or warn)(f"{exc}；跳过 HAL 构建（--ksu auto）")
    build_ksu(ksu, env=env, log_fn=log_fn, warn_fn=warn_fn,
              die_fn=die_fn, runner=runner)


class AndroidBuilder:
    """Android 平台构建器。"""

    def __init__(self, project_root: Path | str | None = None):
        self.project_root = Path(project_root or _REPO_ROOT).resolve()
        self.app_dir = self.project_root / "app" / "auradsp_app"
        self.ksu_dir = self.project_root / "core" / "android" / "ksu_module"
        self.ksu_out = self.ksu_dir / "out"
        self.hal_src = (self.project_root / "core" / "android" / "hal"
                        / "effect")
        self.hal_build_dir = self.hal_src / "build"
        self.hal_so = self.hal_build_dir / "libauradsp_effect.so"
        self.module_prop = self.ksu_dir / "module.prop"

    @staticmethod
    def _fail(msg: str) -> BuildError:
        return BuildError(msg)

    def validate_environment(self, params: BuildParams | None = None) -> bool:
        log("验证 Android 构建环境")
        ok = True
        if not self.app_dir.is_dir():
            print(f"  失败: Flutter 应用目录缺失 {self.app_dir}")
            ok = False
        else:
            print(f"  通过 应用目录 ({self.app_dir})")

        flutter = find_flutter_exe()
        if flutter:
            print(f"  通过 flutter ({flutter})")
        else:
            print("  失败 flutter: 未找到（检查 toolchain.local.json 或 PATH）")
            ok = False

        # 展示构建子进程实际拿到的 SDK/JDK 解析（2026-12-24 补充计划：
        # 默认从根 toolchain*.json 的 android 段读取，显式 env 最高优先）。
        env = build_environment()
        targets = {t.lower() for t in ((params.targets if params else None)
                                       or ["all"])}
        want_all = "all" in targets
        explicit_hal = "hal" in targets and not want_all
        ksu_policy = params.ksu if params is not None else "auto"
        want_hal = (want_all or "hal" in targets) and not (
            ksu_policy == "skip" and not explicit_hal)
        hal_ready = False
        if want_hal:
            ndk = find_android_ndk(env, self.project_root)
            sdk_path = find_android_sdk(env, self.project_root)
            cmake = find_android_cmake(sdk_path, env)
            aidl = (self.project_root / "core" / "android" / "aidl-gen"
                    / "gen-src").is_dir()
            missing = []
            if not ndk:
                missing.append("NDK")
            if not cmake:
                missing.append("CMake")
            if not aidl:
                missing.append("aidl-gen/gen-src")
            if missing:
                msg = "HAL 构建依赖缺失: " + ", ".join(missing)
                if params is not None and (ksu_policy == "require" or explicit_hal):
                    print(f"  失败 {msg}")
                    ok = False
                else:
                    print(f"  提示 {msg}（--ksu auto 将跳过 HAL）")
            else:
                hal_ready = True
                print(f"  通过 Android NDK ({ndk})")
                print(f"  通过 Android CMake ({cmake})")

        if params is not None:
            needs_ksu = want_all or "ksu" in targets
            if needs_ksu and ksu_policy == "require" and not self.hal_so.is_file():
                if want_hal and hal_ready:
                    print("  提示 HAL 效果库将在构建阶段生成")
                else:
                    print(f"  失败 HAL 效果库缺失: {self.hal_so}")
                    ok = False
            elif needs_ksu and not self.hal_so.is_file():
                print(f"  提示 HAL 效果库缺失: {self.hal_so}（auto 将跳过 KSU）")

        sdk = env.get("ANDROID_HOME") or env.get("ANDROID_SDK_ROOT") or ""
        if sdk:
            print(f"  通过 Android SDK ({sdk})")
        else:
            print("  提示 Android SDK 未配置：Gradle 将依赖 local.properties "
                  "或系统 PATH；建议写入 toolchain.local.json 的 "
                  "android.sdk_root")
        if env.get("ANDROID_NDK_ROOT"):
            print(f"  通过 ANDROID_NDK_ROOT ({env['ANDROID_NDK_ROOT']})")
        if env.get("JAVA_HOME"):
            print(f"  通过 JAVA_HOME ({env['JAVA_HOME']})")
        else:
            print("  提示 JAVA_HOME 未配置（可用 toolchain android.java_home "
                  "或 tools.java）")
        if env.get("GRADLE_USER_HOME"):
            print(f"  通过 GRADLE_USER_HOME ({env['GRADLE_USER_HOME']})")
        return ok

    def clean(self, config: str = "Release") -> None:
        cfg = normalize_config(config)
        log(f"清理 Android {cfg} 构建产物")
        for dir_path in (self.app_dir / "build", self.ksu_out,
                         self.hal_build_dir):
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

    def build(self, params: BuildParams) -> None:
        if params.platform != Platform.ANDROID:
            raise BuildError("AndroidBuilder 只接受 android 平台参数")
        targets = {t.lower() for t in (params.targets or ["all"])}
        want_all = "all" in targets
        explicit_hal = "hal" in targets and not want_all
        do_flutter = (want_all or "flutter" in targets) and not params.skip_flutter
        do_hal = (want_all or "hal" in targets) and not (
            params.ksu == "skip" and not explicit_hal)
        do_ksu = want_all or "ksu" in targets

        fail = self._fail
        env = build_environment()
        if do_flutter:
            build_apks(env=env, config=params.config.value,
                       app_dir=self.app_dir, log_fn=log,
                       die_fn=fail)
        if do_hal:
            try:
                build_hal(env=env, config=params.config.value,
                          root=self.project_root, hal_src=self.hal_src,
                          hal_build=self.hal_build_dir, hal_so=self.hal_so,
                          log_fn=log, warn_fn=warn, die_fn=fail)
            except HalUnavailable as exc:
                if params.ksu == "auto" and not explicit_hal:
                    warn(f"{exc}；跳过 HAL 构建（--ksu auto）")
                else:
                    raise
        if do_ksu:
            build_ksu(params.ksu, env=env, log_fn=log, warn_fn=warn,
                      die_fn=fail, root=self.project_root,
                      hal_so=self.hal_so, ksu_dir=self.ksu_dir,
                      ksu_out=self.ksu_out, module_prop=self.module_prop)


def main(argv: list[str] | None = None) -> int:
    """Android 平台构建命令行入口。"""
    from installer.build.build import run_cli
    return run_cli(platform=Platform.ANDROID, argv=argv, prog="build-android")


if __name__ == "__main__":
    sys.exit(main())
