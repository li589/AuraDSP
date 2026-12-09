# ============================================================================
# AuraDSP projectM Android 桥（MilkDrop 视效引擎，2026-12-04）
#
# 产出 libauradsp_projectm_bridge.so：与桌面同源的 C ABI
# （core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp，内含
#  __ANDROID__ EGL/GLES3 平台层），内部静态链接 vendor/libprojectm/source
# 的 projectM 4.2.0（LGPL-2.1-or-later，见 vendor/libprojectm/ORIGIN.md）。
#
# 由 core/android/engine/CMakeLists.txt 末尾 add_subdirectory 引入，
# Gradle externalNativeBuild targets 追加 auradsp_projectm_bridge。
# 契约：16KB 页对齐（Android 15+）。
# ============================================================================

set(AURADSP_PROJECTM_VENDOR
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../../vendor/libprojectm")

# projectM 以子工程方式构建为静态库：GLES/EGL 由项目内置 glad 解析，
# 播放列表与 SDL 测试 UI 均不需要。
set(ENABLE_GLES ON CACHE BOOL "Android: OpenGL ES" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "Android: static projectM" FORCE)
set(ENABLE_PLAYLIST OFF CACHE BOOL "" FORCE)
set(ENABLE_SDL_UI OFF CACHE BOOL "" FORCE)
set(ENABLE_SYSTEM_GLM OFF CACHE BOOL "" FORCE)
set(ENABLE_SYSTEM_PROJECTM_EVAL OFF CACHE BOOL "" FORCE)
set(ENABLE_INSTALL OFF CACHE BOOL "" FORCE)
set(ENABLE_DEBUG_POSTFIX OFF CACHE BOOL "" FORCE)
set(ENABLE_VERBOSE_LOGGING OFF CACHE BOOL "" FORCE)
set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(BUILD_DOCS OFF CACHE BOOL "" FORCE)
set(ENABLE_CXX_INTERFACE OFF CACHE BOOL "" FORCE)
# 使用仓库内预生成的 Compiler.c/Scanner.c：禁止 find_package 探测到宿主机
# 的 bison/flex 后把重新生成结果写回 vendor 源码树（会污染受管目录）。
set(CMAKE_DISABLE_FIND_PACKAGE_BISON TRUE)
set(CMAKE_DISABLE_FIND_PACKAGE_FLEX TRUE)

add_subdirectory("${AURADSP_PROJECTM_VENDOR}/source"
                 "${CMAKE_CURRENT_BINARY_DIR}/projectm")

add_library(auradsp_projectm_bridge SHARED
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../desktop/visualizer/projectm_bridge/projectm_bridge.cpp"
)

set_target_properties(auradsp_projectm_bridge PROPERTIES
    CXX_STANDARD 17
    CXX_STANDARD_REQUIRED ON
    OUTPUT_NAME "auradsp_projectm_bridge"
)

target_compile_definitions(auradsp_projectm_bridge PRIVATE
    PROJECTM_STATIC_DEFINE
)

target_include_directories(auradsp_projectm_bridge PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../desktop/visualizer/projectm_bridge"
    "${AURADSP_PROJECTM_VENDOR}/include"
)

target_compile_options(auradsp_projectm_bridge PRIVATE
    # [五域 T18] 原先 default 可见性把静态链接的 libprojectM / libc++
    # 符号全部导出（与 auradsp_audio 冲突，G2-2）；改为 hidden + 版本脚本，
    # AURADSP_PROJECTM_EXPORT 标记的 13 个 C ABI 入口保持导出。
    -fvisibility=hidden
    -fexceptions
)

target_link_options(auradsp_projectm_bridge PRIVATE
    "LINKER:-z,max-page-size=16384"
    "LINKER:--version-script=${CMAKE_CURRENT_SOURCE_DIR}/projectm_bridge.map"
)

find_library(ANDROID_EGL_LIB EGL REQUIRED)
find_library(ANDROID_GLES_LIB GLESv3 REQUIRED)
find_library(ANDROID_LOG_LIB log REQUIRED)

target_link_libraries(auradsp_projectm_bridge PRIVATE
    projectM
    ${ANDROID_EGL_LIB}
    ${ANDROID_GLES_LIB}
    ${ANDROID_LOG_LIB}
    android
    m
    dl
)
