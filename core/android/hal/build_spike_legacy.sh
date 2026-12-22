#!/bin/bash
# ############################################################################
# ##  ⚠⚠⚠  遗留 spike 构建入口 —— 不产出正式 HAL 效果库  ⚠⚠⚠           ##
# ############################################################################
#
# 本脚本只用于构建 examples/spike_eq 的最小验证库（产物 out/libspikeeq.so），
# **不是**本项目的正式效果库：
#   · 正式产物：libauradsp_effect.so
#     入口：core/android/hal/effect/CMakeLists.txt
#           （App Gradle externalNativeBuild 或该目录独立 CMake 构建）
#   · 本脚本产物不得部署到设备，也不得作为效果 attach / 验收依据
#
# 保留原因：spike 示例作为「最小 EQ 接入」参考源码（examples/spike_eq/）。
# 2026-12-06 业主裁定：示例源码保留，构建缓存与产物清理，入口改名并降级。
# 原文件名：build.sh（旧文档里的 `bash hal/build.sh` 均指本脚本）。
#
# build_spike_legacy.sh — build legacy spike library (libspikeeq.so)
#
# Source layout (all source-integrated, no prebuilt packages):
#   ../aidl-gen/     AIDL NDK generated stubs (rebuildable from platform-src .aidl)
#   ../platform-src/   third-party sources: libfmq, binder-ndk headers, system_media, hw interfaces
#   ../stubs/        platform shims (cutils/libbase/libutils replacements)
set -e

REG_W="$(cd "$(dirname "$0")" && pwd -W 2>/dev/null || true)"   # windows path (D:/...)
# CP-13（2026-11-01）：macOS/Linux 无 cygpath/pwd -W 时提供直通实现。
if [ -z "$REG_W" ] || ! command -v cygpath >/dev/null 2>&1; then
    cygpath() { case "${1:-}" in -w|-m|-u) shift ;; esac; printf '%s' "${1:-}"; }
    export -f cygpath
    REG_W="$(cd "$(dirname "$0")" && pwd)"
fi
CORE_W="$(cd "$REG_W/.." && pwd -W 2>/dev/null || true)"
[ -n "$CORE_W" ] || CORE_W="$(cd "$REG_W/.." && pwd)"
REG="$(cygpath -u "$REG_W")"
CORE="$(cygpath -u "$CORE_W")"

# 工具链路径来自仓库根 toolchain.json（ENVCFG-1：换机器只改那一个文件）
# CORE 是 <repo>/core/android，仓库根在它的上两级（Codex 评审 P2：原写 $CORE/..
# 只到 <repo>/core，找不到 tools/lib/toolchain.py，配了 android.ndk_root 也会报未配置）
REPO_ROOT="$(cd "$CORE/../.." && pwd)"
# [RV22 C-05] 显式 env 优先于配置导出；导出失败不吞 stderr、
# 逐个试 python 候选（商店 stub 首命中失败不再放弃）。
_EXP_NDK="${ANDROID_NDK:-}"
_EXP_NDK_HOME="${ANDROID_NDK_HOME:-}"
_EXP_NDK_ROOT="${ANDROID_NDK_ROOT:-}"
if [ -f "$REPO_ROOT/tools/lib/toolchain.py" ]; then
    for _py in python3 python; do
        if command -v "$_py" >/dev/null 2>&1; then
            if _exp="$("$_py" "$REPO_ROOT/tools/lib/toolchain.py" --export)"; then
                eval "$_exp"
                break
            fi
            echo "WARN: $_py toolchain.py --export 失败，试下一个候选" >&2
        fi
    done
    unset _py _exp
fi
[ -n "$_EXP_NDK" ] && ANDROID_NDK="$_EXP_NDK"
[ -n "$_EXP_NDK_HOME" ] && ANDROID_NDK_HOME="$_EXP_NDK_HOME"
[ -n "$_EXP_NDK_ROOT" ] && ANDROID_NDK_ROOT="$_EXP_NDK_ROOT"
unset _EXP_NDK _EXP_NDK_HOME _EXP_NDK_ROOT

# NDK：显式 ANDROID_NDK → ANDROID_NDK_HOME → ANDROID_NDK_ROOT
# （toolchain 的 android.ndk_root 导出该变量作兜底）。都没有就明确报错退出，**不回退写死的机器
# 路径**（ENVCFG-1：工具链信息只在 toolchain.json / toolchain.local.json）。
NDK_ROOT="${ANDROID_NDK:-${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-${NDK_ROOT:-}}}}"
if [ -z "$NDK_ROOT" ]; then
    echo "ERROR: 未配置 NDK 路径——设 ANDROID_NDK_ROOT，或在 toolchain.local.json 写 android.ndk_root" >&2
    exit 2
fi
case "$(uname -s)" in
    Darwin) NDK_HOST_TAG=darwin-x86_64 ;;
    Linux)  NDK_HOST_TAG=linux-x86_64 ;;
    *)      NDK_HOST_TAG=windows-x86_64 ;;
esac
NDK_BIN="$NDK_ROOT/toolchains/llvm/prebuilt/$NDK_HOST_TAG/bin"
SYSROOT="$NDK_ROOT/toolchains/llvm/prebuilt/$NDK_HOST_TAG/sysroot"
CXX="$NDK_BIN/clang++"
NM="$NDK_BIN/llvm-nm"
if [ "$NDK_HOST_TAG" = "windows-x86_64" ]; then
    CXX="$CXX.exe"
    NM="$NM.exe"
fi
TARGET="--target=aarch64-linux-android34 --sysroot=$SYSROOT"

CXXFLAGS="$TARGET -std=c++20 -O2 -fPIC -fvisibility=hidden -frtti -fexceptions \
  -I$(cygpath -m "$REG_W")/include \
  -I$(cygpath -m "$REG_W")/examples/spike_eq \
  -I$(cygpath -m "$CORE_W")/stubs/include \
  -I$(cygpath -m "$CORE_W")/platform-src/libfmq/include \
  -I$(cygpath -m "$CORE_W")/platform-src/libfmq/base \
  -I$(cygpath -m "$CORE_W")/platform-src/frameworks_native/binder-ndk/include_cpp \
  -I$(cygpath -m "$CORE_W")/platform-src/frameworks_native/binder-ndk/include_ndk \
  -I$(cygpath -m "$CORE_W")/platform-src/frameworks_native/binder-ndk/include_platform \
  -I$(cygpath -m "$CORE_W")/aidl-gen/include"

OUT_DIR="$REG_W/out"
mkdir -p "$OUT_DIR/obj"

GEN_SRC_P="$CORE/aidl-gen/gen-src"

echo "=== [1/3] compiling AIDL generated stubs ($(find "$GEN_SRC_P" -name '*.cpp' | wc -l) files) ==="
find "$GEN_SRC_P" -name '*.cpp' -print0 | xargs -0 -P 8 -I{} bash -c '
  set -e
  in="{}"
  rel="${in#'"$GEN_SRC_P"'/}"
  b=$(echo "$rel" | tr "/" "_")
  out="'"$OUT_DIR"'/obj/${b}.o"
  [ -f "$out" ] || "'"$CXX"'" '"$CXXFLAGS"' -c "$(cygpath -w "$in")" -o "$(cygpath -w "$out")"' || true

N_OBJ=$(ls "$OUT_DIR/obj" 2>/dev/null | wc -l)
echo "  objects after stage1: $N_OBJ"
if [ "$N_OBJ" -lt 130 ]; then
  find "$GEN_SRC_P" -name '*.cpp' | while read -r in; do
    rel="${in#$GEN_SRC_P/}"
    b=$(echo "$rel" | tr "/" "_")
    out="$OUT_DIR/obj/${b}.o"
    if [ ! -f "$out" ]; then
      echo "    retry: $b"
      "$CXX" $CXXFLAGS -c "$(cygpath -w "$in")" -o "$(cygpath -w "$out")"
    fi
  done
fi

echo "=== [2/3] compiling libfmq + shims + registrar core + example ==="
for f in "$CORE/platform-src/libfmq/EventFlag.cpp" \
         "$CORE/platform-src/libfmq/FmqInternal.cpp" \
         "$CORE/stubs/stub_impl.cpp" \
         "$REG/src/AidlEffectBase.cpp" \
         "$REG/src/Exports.cpp" \
         "$REG/examples/spike_eq/SpikeEqEngine.cpp" \
         "$REG/examples/spike_eq/main.cpp"; do
  echo "  -- $(basename $f)"
  "$CXX" $CXXFLAGS -c "$(cygpath -w "$f")" -o "$OUT_DIR/obj/core_$(basename $f .cpp).o"
done

echo "=== [3/3] linking libspikeeq.so ==="
"$CXX" $CXXFLAGS -shared \
  -Wl,-z,max-page-size=16384 \
  -static-libstdc++ \
  -Wl,--version-script="$(cygpath -m "$REG_W")/version_script.txt" \
  -o "$OUT_DIR/libspikeeq.so" \
  "$OUT_DIR/obj"/*.o \
  -lbinder_ndk -llog

echo "=== symbols check ==="
"$NM" -D --defined-only "$(cygpath -w "$OUT_DIR/libspikeeq.so")"
echo "=== BUILD OK: $OUT_DIR/libspikeeq.so ==="
ls -la "$OUT_DIR/libspikeeq.so"
