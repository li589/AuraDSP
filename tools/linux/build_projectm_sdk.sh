#!/bin/bash
# AuraDSP Linux libprojectM SDK 构建脚本（PM-LNX-1 P1，2026-12-08）。
#
# 背景：桌面 projectM 桥（core/desktop/visualizer/projectm_bridge）的
# CMake 以 find_library(REQUIRED) 定位一份**已安装**的 libprojectM，
# 只认 AURADSP_PROJECTM_ROOT 下的 include/ 与 lib/。Windows 侧的 SDK
# 位于 build/projectm-sdk/windows-x64-msvc/install（仓库外手工构建），
# Linux 侧此前不存在等价物，桥开关无从打开。本脚本自仓库自带的
# vendor/libprojectm/source（4.2.0，ORIGIN.md 规定的唯一允许来源）
# 编共享库并安装到 build/projectm-sdk/linux-x64/install，与 Windows
# SDK 同布局，供桥构建与打包链引用。build/ 已被 .gitignore 覆盖，
# 产物不入库。
#
# 选项口径（与 Android 静态构建的差异均为桌面形态所需）：
#   BUILD_SHARED_LIBS=ON   桌面动态链方案（PM-LNX-1 登记裁定）；
#   ENABLE_GLES=OFF        桌面走 GLX/OpenGL，非 GLES；
#   ENABLE_PLAYLIST=OFF    桥只用 projectM-4 核心库，不用 playlist；
#   SYSTEM_GLM / SYSTEM_PROJECTM_EVAL=OFF  用 vendor 内置份，
#                          不依赖发行版包版本；
#   CMAKE_INSTALL_LIBDIR=lib  钉死 lib/，桥的 HINTS 只查 lib 与 bin，
#                          防止 GNUInstallDirs 在某些发行版落 lib64。
#
# 用法：bash tools/linux/build_projectm_sdk.sh [--clean]
#   --clean  先删整个 build/projectm-sdk/linux-x64 再重编。
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SRC="$ROOT/vendor/libprojectm/source"
SDK_DIR="$ROOT/build/projectm-sdk/linux-x64"
BUILD_DIR="$SDK_DIR/build"
INSTALL_DIR="$SDK_DIR/install"

if [[ "${1:-}" == "--clean" ]]; then
  rm -rf "$SDK_DIR"
fi

if [[ ! -f "$SRC/CMakeLists.txt" ]]; then
  echo "error: 找不到 vendor/libprojectm/source/CMakeLists.txt" >&2
  exit 1
fi

cmake -S "$SRC" -B "$BUILD_DIR" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$INSTALL_DIR" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DBUILD_SHARED_LIBS=ON \
  -DENABLE_GLES=OFF \
  -DENABLE_PLAYLIST=OFF \
  -DENABLE_SYSTEM_GLM=OFF \
  -DENABLE_SYSTEM_PROJECTM_EVAL=OFF \
  -DENABLE_DEBUG_POSTFIX=OFF \
  -DBUILD_TESTING=OFF \
  -DBUILD_DOCS=OFF \
  -DENABLE_CXX_INTERFACE=OFF \
  -DENABLE_VERBOSE_LOGGING=OFF

cmake --build "$BUILD_DIR" -j "$(nproc)"
cmake --install "$BUILD_DIR"

# 产物自检：桥 CMake 的两个硬前提（头文件与库）必须在位。
if [[ ! -f "$INSTALL_DIR/include/projectM-4/core.h" ]]; then
  echo "error: SDK 头文件缺失: $INSTALL_DIR/include/projectM-4/core.h" >&2
  exit 1
fi
LIB="$(ls "$INSTALL_DIR"/lib/libprojectM-4.so.* 2>/dev/null | head -1 || true)"
if [[ -z "$LIB" ]]; then
  echo "error: SDK 库缺失: $INSTALL_DIR/lib/libprojectM-4.so.*" >&2
  exit 1
fi
echo "libprojectM SDK 就绪: $INSTALL_DIR"
ls -l "$INSTALL_DIR/lib/" | grep -F "libprojectM" || true
echo "SONAME: $(objdump -p "$LIB" | awk '/SONAME/ {print $2}')"
