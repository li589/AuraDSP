# core/android/hal/effect/CMakeLists.txt — libauradsp_effect.so（B4/M-A1）
#
# AuraDSP 引擎的进程外效果库：registrar 核心（AIDL IEffect + FMQ 数据面）
# + engine/ 唯一内核（auradsp C ABI，单核源表）+ AIDL NDK 生成桩。
#
# 构建（推荐统一入口，自动解析 NDK/CMake/Ninja 并在 aidl-gen 缺失时生成）：
#   python tools/run.py build --platform android --targets hal --config Release
#   （或 python tools/run.py pack --platform android --build --ksu require）
#   产物：core/android/hal/effect/build/libauradsp_effect.so
#
# 手工排障构建（Windows Git Bash）：
#   NDK=/d/myPrograms/AndroidDevelop/Android-SDK/ndk/30.0.14904198
#   CM=/d/myPrograms/AndroidDevelop/Android-SDK/cmake/3.22.1/bin/cmake.exe
#   "$CM" -S core/android/hal/effect -B core/android/hal/effect/build -G Ninja \
#     -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
#     -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-34 \
#     -DCMAKE_BUILD_TYPE=Release
#   "$CM" --build core/android/hal/effect/build
#   产物：build/libauradsp_effect.so
#
# 约束：
#   - NDK clang 与 registrar/build.sh 同档（android34 / C++20 / 16KB 页对齐）
#   - aidl-gen/ 是本地生成物（gitignore）；构建层会在缺失时自动生成，
#     手工构建前按 core/android/README.md §2 再生成
#   - 导出集只允许 createEffect/queryEffect/destroyEffect（version_script），
#     引擎 C ABI 符号全部 local——audioserver 进程内零符号冲突
cmake_minimum_required(VERSION 3.20)
project(auradsp_effect LANGUAGES C CXX)

if(NOT ANDROID)
    message(FATAL_ERROR "core/android/hal/effect 仅用于 Android NDK 构建。")
endif()

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Release" CACHE STRING "Build type" FORCE)
endif()

set(HAL_DIR "${CMAKE_CURRENT_LIST_DIR}/..")
set(ANDROID_DIR "${HAL_DIR}/..")
set(REPO_ENGINE_DIR "${ANDROID_DIR}/../../engine")
set(AIDL_GEN_DIR "${ANDROID_DIR}/aidl-gen")
set(PLATFORM_SRC "${ANDROID_DIR}/platform-src")
set(STUBS_DIR "${ANDROID_DIR}/stubs")

if(NOT EXISTS "${AIDL_GEN_DIR}/gen-src")
    message(FATAL_ERROR
        "aidl-gen/gen-src 缺失（本地生成物，不入库）："
        "先运行 python tools/run.py build --platform android --targets hal"
        "（构建层自动生成），或按 core/android/README.md §2 手工生成")
endif()

# ---- 引擎唯一内核（单核源表，与 App/桌面同一份） ----
include("${REPO_ENGINE_DIR}/cmake/auradsp_engine_core.cmake")
auradsp_collect_core_sources(AURADSP_CORE_C AURADSP_CORE_CXX EXCLUDE_JAMESDSP_C)

add_library(auradsp_core OBJECT ${AURADSP_CORE_C} ${AURADSP_CORE_CXX})
auradsp_add_core_include_dirs(auradsp_core "${REPO_ENGINE_DIR}")
auradsp_apply_posix_core_options(auradsp_core "${REPO_ENGINE_DIR}")
set_source_files_properties(${AURADSP_CORE_C} PROPERTIES LANGUAGE C)
target_compile_definitions(auradsp_core PRIVATE AURADSP_NO_PLUGINS=1)

# App 内引擎目标的 Android 平台适配层（文件/环境/日志/模块）+ 插件裁 stub
auradsp_get_plugin_stub_sources(AURADSP_PLUGIN_STUBS "${REPO_ENGINE_DIR}")
add_library(auradsp_android_platform OBJECT
    "${REPO_ENGINE_DIR}/platform/android/fs_android.cpp"
    "${REPO_ENGINE_DIR}/platform/android/env_android.cpp"
    "${REPO_ENGINE_DIR}/platform/android/log_android.cpp"
    "${REPO_ENGINE_DIR}/platform/android/module_android.cpp"
    ${AURADSP_PLUGIN_STUBS}
)
set_property(TARGET auradsp_android_platform PROPERTY CXX_STANDARD 20)
set_property(TARGET auradsp_android_platform PROPERTY POSITION_INDEPENDENT_CODE ON)
target_compile_definitions(auradsp_android_platform PRIVATE AURADSP_NO_PLUGINS=1)
target_compile_options(auradsp_android_platform PRIVATE
    $<$<COMPILE_LANGUAGE:CXX>:-include ${REPO_ENGINE_DIR}/auradsp_gcc_shim.h>
)
auradsp_add_core_include_dirs(auradsp_android_platform "${REPO_ENGINE_DIR}")

# ---- AIDL NDK 生成桩（约 140 个 .cpp，本地生成物） ----
file(GLOB_RECURSE AIDL_GEN_SOURCES CONFIGURE_DEPENDS
     "${AIDL_GEN_DIR}/gen-src/*.cpp")

# ---- 效果库本体 ----
add_library(auradsp_effect SHARED
    ${AIDL_GEN_SOURCES}
    "${PLATFORM_SRC}/libfmq/EventFlag.cpp"
    "${PLATFORM_SRC}/libfmq/FmqInternal.cpp"
    "${STUBS_DIR}/stub_impl.cpp"
    "${HAL_DIR}/src/AidlEffectBase.cpp"
    "${HAL_DIR}/src/Exports.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/AuradspEngine.cpp"
    "${CMAKE_CURRENT_LIST_DIR}/main.cpp"
)
set_property(TARGET auradsp_effect PROPERTY CXX_STANDARD 20)

target_compile_options(auradsp_effect PRIVATE
    -O2 -fPIC -fvisibility=hidden -frtti -fexceptions
)
# T10（2026-12-05 审查 G3-10）：正式效果库的 FMQ 后备必须失败关闭——memfd/ashmem
# 都拿不到时直接让 ashmem_create_region 返回 -1，不再回退普通文件（框架 libfmq
# 会把它静音成 "invalid efGroup"）。spike 示例构建不定义该宏，保留文件后备。
target_compile_definitions(auradsp_effect PRIVATE AURADSP_EFFECT_LIB=1)
target_include_directories(auradsp_effect PRIVATE
    "${HAL_DIR}/include"
    "${STUBS_DIR}/include"
    "${PLATFORM_SRC}/libfmq/include"
    "${PLATFORM_SRC}/libfmq/base"
    "${PLATFORM_SRC}/frameworks_native/binder-ndk/include_cpp"
    "${PLATFORM_SRC}/frameworks_native/binder-ndk/include_ndk"
    "${PLATFORM_SRC}/frameworks_native/binder-ndk/include_platform"
    "${AIDL_GEN_DIR}/include"
    "${REPO_ENGINE_DIR}"
)

target_link_libraries(auradsp_effect PRIVATE
    auradsp_core
    auradsp_android_platform
    binder_ndk
    log
)
target_link_options(auradsp_effect PRIVATE
    -Wl,-z,max-page-size=16384
    -static-libstdc++
    "-Wl,--version-script=${HAL_DIR}/version_script.txt"
)

set_target_properties(auradsp_effect PROPERTIES
    OUTPUT_NAME "auradsp_effect"
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}/build"
)
