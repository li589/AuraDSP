"""`--build`：从干净拉取到 bundle 就绪（原 pack.sh 52–61 行）。

固定顺序，每步都可能因环境缺件失败，因此逐条给出可执行的修复提示：

  cmake 预设 linux-x64（-DAURADSP_BUILD_HOST_X86=ON，32 位桥是发行必需）
    → cmake --build linux-x64-release
    → libprojectM SDK（缺失时本模块自 vendor 源码构建，PM-NORM-1：
      编排归 packkit，不再经 tools/ 脚本）
    → projectM 桥独立构建（照 Windows build_windows.ps1 的独立
      configure 口径，产物 build/projectm-bridge-linux/）
    → flutter build linux --release --no-tree-shake-icons
    → tools/build/sync_artifacts.py（把引擎 .so 与双宿主同步进 bundle/lib）

两个刻意的口径：

- **必须 `--no-tree-shake-icons`**：项目用动态 IconData，摇树会砍掉图标
  （CLAUDE.md 构建铁律）。
- **sync_artifacts 非零不致命**：它退出码 2 表示「有可选目标被跳过」
  （如 dist 分发目录不存在）。bundle 是否真的完整，以下一步的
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

from ..common import die, log, warn
from ..paths import APP_DIR, ROOT, SYNC_ARTIFACTS


def _run(cmd: list[str], cwd: Path, what: str) -> None:
    log(f"{what}: {' '.join(cmd)}")
    r = subprocess.run(cmd, cwd=str(cwd))
    if r.returncode != 0:
        raise die(f"{what} 失败（rc={r.returncode}）")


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


def _vendor_fingerprint(src: Path) -> str:
    """vendor 源码树指纹：相对路径 + 内容哈希（链接记目标）。"""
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


def _write_sdk_stamp(install: Path, src: Path) -> None:
    stamp = {
        "vendor_fingerprint": _vendor_fingerprint(src),
        "cmake_opts": _PM_SDK_CMAKE_OPTS,
        "platform": "linux-x64",
    }
    (install / _SDK_STAMP).write_text(
        json.dumps(stamp, indent=2) + "\n", encoding="utf-8")


def _sdk_rebuild_reason(install: Path, src: Path) -> str | None:
    """SDK 可复用返回 None；否则返回需重编的原因（平实文案，直接打日志）。"""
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
    if stamp.get("cmake_opts") != _PM_SDK_CMAKE_OPTS:
        return "SDK 构建选项已变更"
    if stamp.get("vendor_fingerprint") != _vendor_fingerprint(src):
        return "vendor/libprojectm 源码已更新"
    return None


def _build_pm_sdk() -> None:
    """自 vendor 源码构建 libprojectM SDK（原 tools/linux 脚本迁入）。

    产物：build/projectm-sdk/linux-x64/install（与 Windows SDK 同
    布局）。构建后自检头文件与共享库在位，缺一即 die。
    """
    src = ROOT / "vendor" / "libprojectm" / "source"
    build_dir = ROOT / "build" / "projectm-sdk" / "linux-x64" / "build"
    _run(["cmake", "-S", str(src), "-B", str(build_dir),
          f"-DCMAKE_INSTALL_PREFIX={PM_SDK_INSTALL}", *_PM_SDK_CMAKE_OPTS],
         ROOT, "libprojectM SDK configure")
    _run(["cmake", "--build", str(build_dir), "-j", str(os.cpu_count() or 4)],
         ROOT, "libprojectM SDK")
    _run(["cmake", "--install", str(build_dir)], ROOT, "libprojectM SDK install")
    if not (PM_SDK_INSTALL / "include" / "projectM-4" / "core.h").exists():
        raise die(f"libprojectM SDK 安装后头文件缺失: {PM_SDK_INSTALL}/include/projectM-4/core.h")
    if not (PM_SDK_INSTALL / "lib" / "libprojectM-4.so").exists():
        raise die(f"libprojectM SDK 安装后共享库缺失: {PM_SDK_INSTALL}/lib/libprojectM-4.so")
    if not (PM_SDK_INSTALL / "lib" / "libprojectM-4.so.4").exists():
        raise die(f"libprojectM SDK 安装后 soname 链接缺失: {PM_SDK_INSTALL}/lib/libprojectM-4.so.4")
    _write_sdk_stamp(PM_SDK_INSTALL, src)


def _build_projectm() -> None:
    """确保 libprojectM SDK 在位并构建 projectM 桥。

    SDK 缺失时从 vendor 源码现编（无网络依赖，失败即中止）；桥照
    Windows 范式独立 configure——桥 CMake 只认
    AURADSP_PROJECTM_ROOT 下的 include/ 与 lib/。桥是发行必需件
    （bundle 门禁同口径），构建失败或产物缺失直接 die，不降级。
    """
    # INS-10：现存 SDK 先验印章，不符即自 vendor 重编（cmake 增量，
    # 便宜）；重编后仍不符说明构建产出异常，die 不带病编桥。
    vendor_src = ROOT / "vendor" / "libprojectm" / "source"
    reason = _sdk_rebuild_reason(PM_SDK_INSTALL, vendor_src)
    if reason is not None:
        log(f"libprojectM SDK 需重编：{reason}")
        _build_pm_sdk()
        reason = _sdk_rebuild_reason(PM_SDK_INSTALL, vendor_src)
        if reason is not None:
            raise die(f"libprojectM SDK 重编后仍不合格：{reason}"
                      f"（{PM_SDK_INSTALL}）")
    # RUNPATH 必须钉 $ORIGIN：桥与 libprojectM 在 bundle lib/ 同目录
    # 并置，不钉时 CMake 会把 SDK 安装目录的绝对路径写进构建 rpath，
    # 产物在本机能跑、到用户机器找不到 libprojectM-4.so.4（P4 审计
    # 实测踩中）。BUILD_WITH_INSTALL_RPATH 让原地产物直接带安装 rpath。
    _run(["cmake", "-S", str(PM_BRIDGE_SRC), "-B", str(PM_BRIDGE_BUILD),
          "-DCMAKE_BUILD_TYPE=Release",
          "-DCMAKE_BUILD_WITH_INSTALL_RPATH=ON",
          "-DCMAKE_INSTALL_RPATH=$ORIGIN",
          "-DAURADSP_BUILD_PROJECTM_BRIDGE=ON",
          f"-DAURADSP_PROJECTM_ROOT={PM_SDK_INSTALL}"],
         ROOT, "projectM bridge configure")
    _run(["cmake", "--build", str(PM_BRIDGE_BUILD), "-j", str(os.cpu_count() or 4)],
         ROOT, "projectM bridge")
    if not PM_BRIDGE_SO.exists():
        raise die(f"projectM 桥构建未产出: {PM_BRIDGE_SO}")


def build_linux() -> None:
    if shutil.which("flutter") is None:
        raise die("找不到 flutter（先安装 Flutter 并加入 PATH）")
    if shutil.which("cmake") is None:
        raise die("找不到 cmake（引擎构建需要，装 cmake + ninja）")

    _run(["cmake", "--preset", "linux-x64", "-DAURADSP_BUILD_HOST_X86=ON"],
         ROOT, "configure")
    _run(["cmake", "--build", "--preset", "linux-x64-release"], ROOT, "engine")
    _build_projectm()
    _run(["flutter", "build", "linux", "--release", "--no-tree-shake-icons"],
         APP_DIR, "flutter bundle")

    # sync 退出码 2 表示有可选目标被跳过，不算失败
    log(f"sync: {SYNC_ARTIFACTS}")
    r = subprocess.run([sys.executable, str(SYNC_ARTIFACTS)], cwd=str(ROOT))
    if r.returncode not in (0, 2):
        raise die(f"sync_artifacts 失败（rc={r.returncode}）")
    if r.returncode == 2:
        warn("sync_artifacts 有跳过项，以 bundle 完整性检查为准")
