"""projectM 构建与落盘（Windows，PM-NORM-1）。

编排归 packkit（规范见 installer/docs/07 §8.5）：libprojectM SDK
只许自 vendor/libprojectm 源码构建，布局与历史手工 SDK 一致
（build/projectm-sdk/windows-x64-msvc/install）；桥照既有范式独立
configure 到 build/projectm-bridge。桥 + projectM-4.dll 是发行
必需件：任一步失败即 SystemExit，不存在降级路径。

由 installer/build/windows/build_windows.ps1 以
``python installer/packkit/windows/projectm.py <staging 目录>``
调用；也可单独运行做桥对的构建与落盘核验。
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SDK_DIR = ROOT / "build" / "projectm-sdk" / "windows-x64-msvc"
SDK_INSTALL = SDK_DIR / "install"
BRIDGE_SRC = ROOT / "core" / "desktop" / "visualizer" / "projectm_bridge"
BRIDGE_BUILD = ROOT / "build" / "projectm-bridge"
BRIDGE_DLL = BRIDGE_BUILD / "Release" / "auradsp_projectm_bridge.dll"
CORE_DLL = SDK_INSTALL / "bin" / "projectM-4.dll"

# 与 Linux packkit 的 SDK 选项口径对齐（共享/桌面 GL/playlist 关/
# 内置 GLM 与 eval）。Windows 不钉 INSTALL_LIBDIR：GNUInstallDirs
# 默认即 lib/bin，与历史 SDK 布局一致（lib/projectM-4.lib +
# bin/projectM-4.dll）。
_SDK_OPTS = [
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
]


def _run(cmd: list[str], what: str) -> None:
    print(f"[projectm] {what}: {' '.join(cmd[:2])} ...", flush=True)
    r = subprocess.run(cmd, cwd=str(ROOT))
    if r.returncode != 0:
        raise SystemExit(f"[projectm] {what} 失败（rc={r.returncode}）——"
                         "projectM 是发行必需件，中止")


def ensure_sdk() -> None:
    """SDK 缺失时自 vendor 源码构建并安装；已在位则复用。"""
    if (SDK_INSTALL / "lib" / "projectM-4.lib").exists():
        return
    src = ROOT / "vendor" / "libprojectm" / "source"
    build_dir = SDK_DIR / "build"
    _run(["cmake", "-S", str(src), "-B", str(build_dir), "-A", "x64",
          f"-DCMAKE_INSTALL_PREFIX={SDK_INSTALL}", *_SDK_OPTS],
         "libprojectM SDK configure")
    _run(["cmake", "--build", str(build_dir), "--config", "Release",
          "-j", str(os.cpu_count() or 4)], "libprojectM SDK")
    _run(["cmake", "--install", str(build_dir), "--config", "Release"],
         "libprojectM SDK install")
    if not (SDK_INSTALL / "lib" / "projectM-4.lib").exists():
        raise SystemExit("[projectm] SDK 安装后 lib/projectM-4.lib 仍缺失")
    if not CORE_DLL.exists():
        raise SystemExit("[projectm] SDK 安装后 bin/projectM-4.dll 仍缺失")


def build_bridge() -> None:
    """独立 configure 构建桥。产物先删后建，防旧 DLL 冒充本轮产物。"""
    if BRIDGE_DLL.exists():
        BRIDGE_DLL.unlink()
    _run(["cmake", "-S", str(BRIDGE_SRC), "-B", str(BRIDGE_BUILD),
          "-A", "x64", "-DAURADSP_BUILD_PROJECTM_BRIDGE=ON",
          f"-DAURADSP_PROJECTM_ROOT={SDK_INSTALL}"], "bridge configure")
    _run(["cmake", "--build", str(BRIDGE_BUILD), "--config", "Release",
          "-j", str(os.cpu_count() or 4)], "bridge")
    if not BRIDGE_DLL.exists():
        raise SystemExit(f"[projectm] 桥构建未产出: {BRIDGE_DLL}")


def stage(staging: Path) -> None:
    """把桥对复制进 staging 并落地核对（缺一即中止）。"""
    staging.mkdir(parents=True, exist_ok=True)
    shutil.copy2(BRIDGE_DLL, staging / BRIDGE_DLL.name)
    shutil.copy2(CORE_DLL, staging / CORE_DLL.name)
    missing = [n for n in (BRIDGE_DLL.name, CORE_DLL.name)
               if not (staging / n).is_file()]
    if missing:
        raise SystemExit(f"[projectm] 落盘核对失败，staging 缺: {missing}")
    print(f"[projectm] 桥对已落 staging: {BRIDGE_DLL.name} + {CORE_DLL.name}",
          flush=True)


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        raise SystemExit("用法: projectm.py <staging 目录>")
    ensure_sdk()
    build_bridge()
    stage(Path(argv[1]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
