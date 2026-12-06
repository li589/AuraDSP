cmake_minimum_required(VERSION 3.20)
project(auradsp_engine_android LANGUAGES C CXX)

# ============================================================================
# AuraDSP 引擎 Android 构建目标（B1-T2，2026-12-03）
#
# 产出：libauradsp_engine.so（App 内置 C ABI 引擎，与 Windows / Linux
# 共用 engine/ 唯一内核及 64 符号导出契约，强制关闭桌面插件子系统）。
#
# 契约：
#   - 16KB 页对齐：-Wl,-z,max-page-size=16384（Android 15+ 强制要求）。
#   - 导出集合：--version-script=engine/auradsp_engine.map（与 .def 恒等）。
#   - 严禁将 legacy/jdsp/Effects/eel2/ 加入 include 搜索路径，避免其
#     Windows dirent.h 桩遮蔽 bionic <dirent.h>。
#   - Gradle externalNativeBuild 会预先覆盖 CMAKE_LIBRARY_OUTPUT_DIRECTORY，
#     因此仅在未被外层传入时写入本目录 out/<ABI>/<BuildType>/。
# ============================================================================

if(NOT ANDROID)
    message(FATAL_ERROR "core/android/engine 仅用于 Android NDK 构建。")
endif()

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Release" CACHE STRING "Build type" FORCE)
endif()

set(AURADSP_ENABLE_PLUGINS OFF CACHE BOOL "Desktop VST3/CLAP plugin hosting disabled on Android" FORCE)
set(AURADSP_PLUGIN_HOST_REMOTE OFF CACHE BOOL "Out-of-process plugin host disabled on Android" FORCE)
option(AURADSP_DBG_LOG "Emit host [DBG diagnostics to logcat (OFF in default builds)" OFF)

if(NOT DEFINED CMAKE_RUNTIME_OUTPUT_DIRECTORY OR "${CMAKE_RUNTIME_OUTPUT_DIRECTORY}" STREQUAL "")
    set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out/${ANDROID_ABI}/${CMAKE_BUILD_TYPE}")
endif()
if(NOT DEFINED CMAKE_LIBRARY_OUTPUT_DIRECTORY OR "${CMAKE_LIBRARY_OUTPUT_DIRECTORY}" STREQUAL "")
    set(CMAKE_LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out/${ANDROID_ABI}/${CMAKE_BUILD_TYPE}")
endif()
if(NOT DEFINED CMAKE_ARCHIVE_OUTPUT_DIRECTORY OR "${CMAKE_ARCHIVE_OUTPUT_DIRECTORY}" STREQUAL "")
    set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out/${ANDROID_ABI}/${CMAKE_BUILD_TYPE}")
endif()

get_filename_component(API "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine" ABSOLUTE)
include("${API}/cmake/auradsp_engine_core.cmake")

auradsp_collect_core_sources(AURADSP_CORE_LEGACY_C AURADSP_CORE_CXX_SOURCES EXCLUDE_JAMESDSP_C)

add_library(auradsp_core OBJECT
    ${AURADSP_CORE_LEGACY_C}
    ${AURADSP_CORE_CXX_SOURCES}
)
auradsp_add_core_include_dirs(auradsp_core "${API}")
auradsp_apply_posix_core_options(auradsp_core "${API}")
set_source_files_properties(${AURADSP_CORE_LEGACY_C} PROPERTIES LANGUAGE C)
target_compile_definitions(auradsp_core PRIVATE AURADSP_NO_PLUGINS=1)

find_package(Threads REQUIRED)
find_library(ANDROID_LOG_LIB log REQUIRED)

auradsp_get_plugin_stub_sources(AURADSP_ANDROID_PLUGIN_STUBS "${API}")

add_library(auradsp_engine SHARED
    "${API}/platform/android/fs_android.cpp"
    "${API}/platform/android/env_android.cpp"
    "${API}/platform/android/log_android.cpp"
    "${API}/platform/android/module_android.cpp"
    ${AURADSP_ANDROID_PLUGIN_STUBS}
)
set_property(TARGET auradsp_engine PROPERTY CXX_STANDARD 20)
target_compile_definitions(auradsp_engine PRIVATE AURADSP_NO_PLUGINS=1)
if(AURADSP_DBG_LOG)
    target_compile_definitions(auradsp_engine PRIVATE AURADSP_DBG_LOG)
endif()
target_compile_options(auradsp_engine PRIVATE
    $<$<COMPILE_LANGUAGE:CXX>:-include ${API}/auradsp_gcc_shim.h>
)
target_include_directories(auradsp_engine PRIVATE
    "${API}"
    "${API}/chain"
    "${API}/plugins/api"
)
target_link_options(auradsp_engine PRIVATE
    "LINKER:--version-script=${API}/auradsp_engine.map"
    "LINKER:-z,max-page-size=16384"
)
set_property(TARGET auradsp_engine PROPERTY LINK_DEPENDS "${API}/auradsp_engine.map")
target_link_libraries(auradsp_engine PRIVATE
    auradsp_core
    Threads::Threads
    ${ANDROID_LOG_LIB}
    ${CMAKE_DL_LIBS}
    m
)

# ---------------------------------------------------------------------------
# auradsp_audio（M-A3，2026-12-03）：App 内音频泵的 JNI 入口。
#
# 为什么是独立 .so 而不是并进 auradsp_engine：后者的导出集被
# auradsp_engine.map 的 `local: *` 钉死为 Windows .def 的 64 个符号
# （ADR-012 / Linux 方案 §3.5），Java_* / JNI_OnLoad 会被一并收起；要并进去
# 就得给 Android 单独放一份导出脚本，破坏「.so 导出集 ≡ .def」这条跨平台
# 不变量。本库只依赖引擎已导出的 C ABI，因此引擎契约零改动。
#
# 依赖关系：AudioRecord/AudioTrack 在 Java 侧（MediaProjection 只能由系统
# API 发起），泵循环在 Kotlin 线程，每块经本库调一次 auradsp_process。
# ---------------------------------------------------------------------------
add_library(auradsp_audio SHARED
    "${API}/platform/android/audio_pump_android.cpp"
)
set_property(TARGET auradsp_audio PROPERTY CXX_STANDARD 20)
target_include_directories(auradsp_audio PRIVATE
    "${API}"
    "${API}/chain"
)
target_compile_options(auradsp_audio PRIVATE
    # [五域 T18] 隐藏除显式导出外的一切符号：JNIEXPORT 自带 default
    # 可见性，配合版本脚本只放 Java_*/JNI_OnLoad。
    -fvisibility=hidden
)
target_link_options(auradsp_audio PRIVATE
    "LINKER:-z,max-page-size=16384"
    "LINKER:--version-script=${CMAKE_CURRENT_SOURCE_DIR}/audio_jni.map"
)
target_link_libraries(auradsp_audio PRIVATE
    auradsp_engine
    log
)

# ---------------------------------------------------------------------------
# auradsp_projectm_bridge（2026-12-04）：MilkDrop 视效引擎桥。
# 独立 .so：静态链接 vendor/libprojectm/source（LGPL-2.1-or-later），
# 自带 EGL/GLES3 离屏上下文，导出与桌面相同的 projectM C ABI。
# 不并入 auradsp_engine，保持引擎导出集（.map/.def）不变。
# ---------------------------------------------------------------------------
add_subdirectory(
    "${CMAKE_CURRENT_SOURCE_DIR}/../visualizer/projectm_bridge"
    "${CMAKE_CURRENT_BINARY_DIR}/projectm_bridge"
)
