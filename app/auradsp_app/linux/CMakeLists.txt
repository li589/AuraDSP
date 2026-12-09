# Project-level configuration.
cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "auradsp_app")
# The unique GTK application identifier for this application. See:
# https://wiki.gnome.org/HowDoI/ChooseApplicationID
set(APPLICATION_ID "com.auradsp.auradsp_app")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(SET CMP0063 NEW)

# Load bundled libraries from the lib/ directory relative to the binary.
set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

# Root filesystem for cross-building.
if(FLUTTER_TARGET_PLATFORM_SYSROOT)
  set(CMAKE_SYSROOT ${FLUTTER_TARGET_PLATFORM_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH ${CMAKE_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
  set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
endif()

# Define build configuration options.
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE "Debug" CACHE
    STRING "Flutter build mode" FORCE)
  set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
    "Debug" "Profile" "Release")
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_14)
  target_compile_options(${TARGET} PRIVATE -Wall -Werror)
  target_compile_options(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:-O3>")
  target_compile_definitions(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# System-level dependencies.
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Only the install-generated bundle's copy of the executable will launch
# correctly, since the resources must in the right relative locations. To avoid
# people trying to run the unbundled copy, put it in a subdirectory instead of
# the default top-level location.
set_target_properties(${BINARY_NAME}
  PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run"
)


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# By default, "installing" just makes a relocatable bundle in the build
# directory.
set(BUILD_BUNDLE_DIR "${PROJECT_BINARY_DIR}/bundle")
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

# Start with a clean build bundle directory every time.
install(CODE "
  file(REMOVE_RECURSE \"${BUILD_BUNDLE_DIR}/\")
  " COMPONENT Runtime)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/lib")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

# AuraDSP 引擎（S3，ADR-012）：随包分发 Linux 引擎 .so 到 bundle lib/
# （PlatformProfile 的裸名候选经 runner RPATH $ORIGIN/lib 命中）。
# 有则随包无则跳过，与 Windows 侧 EXISTS 口径一致（缺失不拦构建，
# App 启动走降级提示）。
set(AURADSP_ENGINE_SO
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../core/desktop/linux/out/Release/libauradsp_engine.so")
if(EXISTS "${AURADSP_ENGINE_SO}")
  install(FILES "${AURADSP_ENGINE_SO}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# projectM 桥 + libprojectM 核心库（PM-LNX-1，2026-12-08）：桥动态链
# libprojectM-4.so.4（SONAME），两件与引擎 .so 同置 lib/，经 runner
# RPATH $ORIGIN/lib 解析。产物由 packkit/linux 构建链产出（SDK 在
# build/projectm-sdk/linux-x64/install，桥在 build/projectm-bridge-
# linux）；核心库源路径是 SONAME 符号链接，install 落成真实文件。
# 有则随包无则跳过（与引擎口径一致），发行完整性由 packkit 的
# bundle 门禁把关。
set(AURADSP_PROJECTM_BRIDGE_SO
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../build/projectm-bridge-linux/auradsp_projectm_bridge.so")
if(EXISTS "${AURADSP_PROJECTM_BRIDGE_SO}")
  install(FILES "${AURADSP_PROJECTM_BRIDGE_SO}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()
set(AURADSP_PROJECTM_CORE_SO
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../build/projectm-sdk/linux-x64/install/lib/libprojectM-4.so.4")
if(EXISTS "${AURADSP_PROJECTM_CORE_SO}")
  install(FILES "${AURADSP_PROJECTM_CORE_SO}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# 进程外插件宿主（双宿主架构）：与引擎 .so 同目录分发——引擎侧
# 客户端以 dladdr 定位 .so 目录后按名找 plugin_host_x64（运行时
# 经 AURA_PLUGIN_HOST_MODE=process 启用）。有则随包无则跳过，
# 缺失时引擎自动走进程内路径，不拦构建。
set(AURADSP_PLUGIN_HOST_X64
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../core/desktop/linux/out/Release/plugin_host_x64")
if(EXISTS "${AURADSP_PLUGIN_HOST_X64}")
  install(PROGRAMS "${AURADSP_PLUGIN_HOST_X64}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# 32 位桥宿主（双宿主架构阶段五）：需 multilib 构建产物在位才随包；
# 缺失时 32 位插件按路由回落（与引擎侧口径一致），不拦构建。
set(AURADSP_PLUGIN_HOST_X86
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../core/desktop/linux/out/Release/plugin_host_x86")
if(EXISTS "${AURADSP_PLUGIN_HOST_X86}")
  install(PROGRAMS "${AURADSP_PLUGIN_HOST_X86}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# 声学资源包（与 Windows 侧同一清单，含 MilkDrop 分类库）：安装到
# bundle 根 resources/（ResourceLocator 按 exe 旁 resources/ 探测）。资源计划 P1
# （2026-11-12）：与 Windows 同口径全量存在性安装，不再写死
# convolver 3/8 分类子集；完整性由打包期资源合并（pack.sh
# --resources）与发行档位（标准 full / 轻量 light）负责。
set(AURADSP_ASSETS_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets")
if(EXISTS "${AURADSP_ASSETS_DIR}/manifest.json")
  foreach(_auradsp_res_dir convolver ddc liveprog plugins milkdrop)
    if(EXISTS "${AURADSP_ASSETS_DIR}/${_auradsp_res_dir}")
      install(DIRECTORY "${AURADSP_ASSETS_DIR}/${_auradsp_res_dir}"
        DESTINATION "${CMAKE_INSTALL_PREFIX}/resources"
        COMPONENT Runtime)
    endif()
  endforeach()
  install(FILES "${AURADSP_ASSETS_DIR}/manifest.json"
    DESTINATION "${CMAKE_INSTALL_PREFIX}/resources"
    COMPONENT Runtime)
endif()

foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
  install(FILES "${bundled_library}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endforeach(bundled_library)

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/linux/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()
