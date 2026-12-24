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
ANDROID_HAL_EFFECT_SO = (ROOT / "core" / "android" / "hal" / "effect"
                         / "build" / "libauradsp_effect.so")

FLUTTER_TARGETS = "android-arm,android-arm64"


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
    build_ksu(ksu, env=env, log_fn=log_fn, warn_fn=warn_fn,
              die_fn=die_fn, runner=runner)


class AndroidBuilder:
    """Android 平台构建器。"""

    def __init__(self, project_root: Path | str | None = None):
        self.project_root = Path(project_root or _REPO_ROOT).resolve()
        self.app_dir = self.project_root / "app" / "auradsp_app"
        self.ksu_dir = self.project_root / "core" / "android" / "ksu_module"
        self.ksu_out = self.ksu_dir / "out"
        self.hal_so = (self.project_root / "core" / "android" / "hal" / "effect"
                       / "build" / "libauradsp_effect.so")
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

        if params is not None:
            targets = {t.lower() for t in (params.targets or ["all"])}
            needs_ksu = "all" in targets or "ksu" in targets
            if needs_ksu and params.ksu == "require" and not self.hal_so.is_file():
                print(f"  失败 HAL 效果库缺失: {self.hal_so}")
                ok = False
            elif needs_ksu and not self.hal_so.is_file():
                print(f"  提示 HAL 效果库缺失: {self.hal_so}（auto 将跳过 KSU）")

        # 展示构建子进程实际拿到的 SDK/JDK 解析（2026-12-24 补充计划：
        # 默认从根 toolchain*.json 的 android 段读取，显式 env 最高优先）。
        env = build_environment()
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
        for dir_path in (self.app_dir / "build", self.ksu_out):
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
        do_flutter = (want_all or "flutter" in targets) and not params.skip_flutter
        do_ksu = want_all or "ksu" in targets

        fail = self._fail
        env = build_environment()
        if do_flutter:
            build_apks(env=env, config=params.config.value,
                       app_dir=self.app_dir, log_fn=log,
                       die_fn=fail)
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
