"""仓库内所有输入/输出路径的唯一解析点。

`packkit/paths.py` 位于 `installer/packkit/`，`parents[2]` 即仓库根——与
原 `installer/windows/pack.py` 的 `parents[2]` 同值，因此路径口径在拆分
前后完全一致（这是 fixture 测试能原样通过的前提之一）。
"""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

INSTALLER_DIR = ROOT / "installer"
WINDOWS_DIR = INSTALLER_DIR / "windows"
LINUX_DIR = INSTALLER_DIR / "linux"
ANDROID_DIR = INSTALLER_DIR / "android"
PACKKIT_DIR = INSTALLER_DIR / "packkit"
DOCS_DIR = INSTALLER_DIR / "docs"

# 设备侧部署（packkit/android/deploy.py 的输入）
KSU_MODULE_DIR = ROOT / "core" / "android" / "ksu_module"

DIST_DIR = ROOT / "dist"
STAGING_DIR = DIST_DIR / "AuraDSP-Windows-x64"
PACKS_DIR = DIST_DIR / "resources"

BUILD_DIR = ROOT / "build"
REPORTS_DIR = BUILD_DIR / "reports"

# 原生构建产物
DRIVERS_ROOT = ROOT / "core" / "desktop" / "windows-drivers"
DRIVER_SRC_ROOT = DRIVERS_ROOT / "01_vaio_driver"
BRIDGES_OUT = DRIVERS_ROOT / "out"
ENGINE_OUT = ROOT / "core" / "desktop" / "windows" / "out"

INSTALL_DRIVER_PS1 = DRIVER_SRC_ROOT / "install_driver.ps1"

# 安装器子项目
CUSTOM_INSTALLER_DIR = WINDOWS_DIR / "custom_installer"
BOOTSTRAPPER_SRC = CUSTOM_INSTALLER_DIR / "bootstrapper"
WIZARD_DIR = CUSTOM_INSTALLER_DIR / "wizard"
DRIVER_TEMPLATE_DIR = CUSTOM_INSTALLER_DIR / "driver"
INSTALLER_BUILD_DIR = BUILD_DIR / "installer" / "dist"

# 工具
# 构建/打包实现位于 installer/；tools/build/ 保留共享 helper
# （sync_artifacts / verify_dll_copies / win_env_sanitize / progress_ui）
# 与旧入口薄壳。路径常量必须指向真实文件（test_paths_exist 守）。
BUILD_WINDOWS_PS1 = ROOT / "installer" / "build" / "windows" / "build_windows.ps1"
RESOURCE_PIPELINE = ROOT / "installer" / "build" / "resources" / "build_packages.py"
DIST_MANIFEST = ROOT / "tools" / "gates" / "dist_manifest.py"
ENV_SANITIZER = ROOT / "tools" / "build" / "win_env_sanitize.py"
VERSION_RESOLVER = INSTALLER_DIR / "shared" / "version_resolver.py"

# ---- Linux 平台（packkit/linux 的输入） ----
LINUX_BUNDLE = ROOT / "app" / "auradsp_app" / "build" / "linux" / "x64" / "release" / "bundle"
LINUX_BUNDLE_DEBUG = ROOT / "app" / "auradsp_app" / "build" / "linux" / "x64" / "debug" / "bundle"
LINUX_SHARED = LINUX_DIR / "shared"
LINUX_APPRUN = LINUX_DIR / "appimage" / "AppRun"
LINUX_TOOLS_PINS = LINUX_DIR / "appimage" / "tools.pins"
LINUX_PORTABLE_README = LINUX_DIR / "portable" / "README.portable.md"
LINUX_RESERVED_MANIFESTS = (
    LINUX_DIR / "flatpak" / "org.auradsp.AuraDSP.yml",
    LINUX_DIR / "snap" / "snapcraft.yaml",
)
ICONS_DIR = ROOT / "app" / "auradsp_app" / "design" / "logo" / "icons"
ICON_SVG = ROOT / "app" / "auradsp_app" / "design" / "logo" / "auradsp-app-icon.svg"
SYNC_ARTIFACTS = ROOT / "tools" / "build" / "sync_artifacts.py"

# bundle 里必须存在的宿主侧载荷（缺一件即拒打包，2026-11-10 口径）
LINUX_BUNDLE_REQUIRED = (
    "auradsp_app",
    "lib/libauradsp_engine.so",
    "lib/plugin_host_x64",
    "lib/plugin_host_x86",
    # projectM 桥与核心库（PM-LNX-1）：MilkDrop 原生渲染的发行
    # 必需件，缺任一即拒打包（与 Android artifacts 门禁同口径）。
    "lib/auradsp_projectm_bridge.so",
    "lib/libprojectM-4.so.4",
)

# App 源码
APP_DIR = ROOT / "app" / "auradsp_app"

# ---- Android 平台（packkit/android 的输入） ----
ANDROID_APP_DIR = APP_DIR
ANDROID_DIST_DIR = DIST_DIR / "android"
ANDROID_APK_DIR = APP_DIR / "build" / "app" / "outputs" / "flutter-apk"
ANDROID_BUNDLE_DIR = APP_DIR / "build" / "app" / "outputs" / "bundle" / "release"
ANDROID_BUNDLE_DIR_DEBUG = APP_DIR / "build" / "app" / "outputs" / "bundle" / "debug"
ANDROID_LOCAL_PROPERTIES = APP_DIR / "android" / "local.properties"
ANDROID_KSU_DIR = ROOT / "core" / "android" / "ksu_module"
ANDROID_KSU_OUT = ANDROID_KSU_DIR / "out"
ANDROID_KSU_MODULE_PROP = ANDROID_KSU_DIR / "module.prop"
ANDROID_HAL_EFFECT_DIR = ROOT / "core" / "android" / "hal" / "effect"
ANDROID_HAL_EFFECT_SO = ANDROID_HAL_EFFECT_DIR / "build" / "libauradsp_effect.so"
