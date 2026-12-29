cmake_minimum_required(VERSION 3.20)
project(auradsp_engine LANGUAGES C CXX)

# M2（2026-10-29）：插件远程宿主是 Windows 强依赖组件（共享内存 + CreateProcess +
# Win32 窗口）。Windows 默认 ON（行为不变）；非 Windows / 裁剪构建置 OFF：引擎走
# AURADSP_HOST_INPROC 进程内路径，且不构建独立宿主进程。
option(AURADSP_PLUGIN_HOST_REMOTE "Build out-of-process plugin host (Windows only)" ON)
if(NOT WIN32)
    set(AURADSP_PLUGIN_HOST_REMOTE OFF CACHE BOOL "Build out-of-process plugin host (Windows only)" FORCE)
endif()

# CP-02（跨平台基础审查 2026-11-01）：插件子系统（VST3/CLAP 扫描/加载/编辑器）整体开关。
# Windows 默认 ON（行为不变）；Linux/macOS 置 OFF 时排除全部 Win32 插件源，改用
# plugins/integration/{plugin_chain_adapter_stub,plugin_abi_stub}.cpp 保持 C ABI 导出集。
option(AURADSP_ENABLE_PLUGINS "Build VST3/CLAP plugin hosting subsystem (Windows only)" ON)
if(NOT WIN32)
    set(AURADSP_ENABLE_PLUGINS OFF CACHE BOOL "Build VST3/CLAP plugin hosting subsystem (Windows only)" FORCE)
endif()
if(NOT AURADSP_ENABLE_PLUGINS)
    # 进程外宿主依赖插件子系统，裁剪时必须一并关闭。
    set(AURADSP_PLUGIN_HOST_REMOTE OFF CACHE BOOL "Build out-of-process plugin host (Windows only)" FORCE)
endif()

# PLG-57（2026-12-28）：目标架构归一化，供宿主目标名与 VST2 夹具目录使用。
if(CMAKE_SIZEOF_VOID_P EQUAL 4)
    set(AURADSP_TARGET_ARCH "x86")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(ARM64|arm64|aarch64)$" OR
       CMAKE_GENERATOR_PLATFORM MATCHES "^(ARM64|arm64)$")
    set(AURADSP_TARGET_ARCH "arm64")
else()
    set(AURADSP_TARGET_ARCH "x64")
endif()

# M3（2026-10-29）：产物路径保持 out/<Config>/（build_engine.sh、verify_dll_copies.py、
# Flutter runner 同步与历史 smoke 都依赖它）；构建中间文件由根工程统一到
# build/<platform>/<arch>/（本子工程单独配置时仍落在 out/）。
#
# CP-02 补充（2026-11-01）：裁剪构建（AURADSP_ENABLE_PLUGINS=OFF）使用独立的
# out-noplugins/<Config>/。两棵构建树如果共用 out/，OFF 构建会覆盖 ON 的
# auradsp_core.lib；下一次 ON 增量构建可能误链 NO_PLUGINS 版核心（handle 布局不同，
# 插件字段错位）。输出目录分离后，两种配置可并存且互不污染。
if(AURADSP_ENABLE_PLUGINS)
    set(AURADSP_OUT_DIR_NAME "out")
else()
    set(AURADSP_OUT_DIR_NAME "out-noplugins")
endif()
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/${AURADSP_OUT_DIR_NAME}")
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/${AURADSP_OUT_DIR_NAME}")
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/${AURADSP_OUT_DIR_NAME}")

set(PLUGIN_API "${CMAKE_CURRENT_SOURCE_DIR}/../../../vendor/plugin-api")
set(API        "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
set(LEGACY     "${API}/legacy")

set(AURADSP_PLUGIN_HOST_SOURCES
    "${API}/plugins/platform/win32/plugin_gui_win32.cpp"
    "${API}/plugins/platform/win32/win32_util.cpp"
    "${API}/plugins/platform/win32/plugin_paths.cpp"
    "${API}/plugins/platform/win32/plugin_module.cpp"
    "${API}/plugins/driver/plugin_bundle.cpp"
    "${API}/plugins/driver/plugin_scanner.cpp"
    "${API}/plugins/driver/plugin_driver_registry.cpp"
    "${API}/plugins/driver/plugin_json.cpp"
    "${API}/plugins/driver/plugin_thread.cpp"
    "${API}/plugins/driver/plugin_host_manager.cpp"
    "${API}/plugins/driver/plugin_chain_component.cpp"
    "${API}/plugins/formats/clap/clap_driver.cpp"
    "${API}/plugins/formats/clap/clap_instance.cpp"
    "${API}/plugins/formats/clap/clap_metadata.cpp"
    "${API}/plugins/formats/vst3/vst3_driver.cpp"
    "${API}/plugins/formats/vst3/vst3_instance.cpp"
    "${API}/plugins/formats/vst3/vst3_metadata.cpp"
    # VST2（2026-11-03）：驱动/实例/元数据。编译头是 vendor/plugin-api/vst2/vst.h
    # （Xaymar 净室，BSD-3-Clause）；仅在 Windows 目标编入。
    "${API}/plugins/formats/vst2/vst2_driver.cpp"
    "${API}/plugins/formats/vst2/vst2_instance.cpp"
    "${API}/plugins/formats/vst2/vst2_metadata.cpp"
)
set(AURADSP_PLUGIN_INTEGRATION_SOURCES
    "${API}/plugins/integration/plugin_host.cpp"
    "${API}/plugins/integration/plugin_engine_state.cpp"
    "${API}/plugins/integration/plugin_chain_adapter.cpp"
    "${API}/plugins/integration/plugin_abi.cpp"
)
set(AURADSP_PLUGIN_REMOTE_SOURCES
    "${API}/plugins/platform/win32/host/plugin_shared_region.cpp"
    "${API}/plugins/platform/win32/host/plugin_host_client.cpp"
    "${API}/plugins/platform/win32/host/process_plugin_proxy.cpp"
)
if(NOT AURADSP_PLUGIN_HOST_REMOTE)
    set(AURADSP_PLUGIN_REMOTE_SOURCES "")
endif()

# Part I Q1（D1/Q0-5）：APO 风味插件源表——真实插件子系统的裁剪版，
# 供 auradsp_engine_apo 使用（/MT + /guard:cf 不变）。纳入：管理器/
# 链组件/bundle/注册表/json/线程角色、格式九件、integration 四件、
# win32 平台件（util/module/paths）。排除：远程三件套（audiodg 内
# 不 spawn 子进程，目标另定义 AURADSP_HOST_INPROC=1 编掉管理器
# 远端分支）与 plugin_gui_win32（编辑器窗口实现；其五个 win32_util
# 辅助符号由 plugin_gui_apo_stub.cpp 空实现顶替，编辑器路径在
# APO 风味经 ABI 门 AURADSP_NO_PLUGIN_EDITOR 不可达）。
# 与 Q0-5 的一处执行偏差：plugin_scanner/plugin_paths 保留编入
# ——扫描器类与管理器同 TU 耦合（PluginScanner 声明在
# plugin_host.h、管理器扫描方法直接调用），剔除需在共享代码
# 散布 #ifdef，违 I.4；能力面由 ABI 门关闭（scan 入口返回不
# 支持），扫描代码在 APO 内无调用方、永不执行。
set(AURADSP_APO_PLUGIN_SOURCES
    "${API}/plugins/platform/win32/win32_util.cpp"
    "${API}/plugins/platform/win32/plugin_paths.cpp"
    "${API}/plugins/platform/win32/plugin_module.cpp"
    "${API}/plugins/platform/win32/plugin_gui_apo_stub.cpp"
    "${API}/plugins/driver/plugin_bundle.cpp"
    "${API}/plugins/driver/plugin_scanner.cpp"
    "${API}/plugins/driver/plugin_driver_registry.cpp"
    "${API}/plugins/driver/plugin_json.cpp"
    "${API}/plugins/driver/plugin_thread.cpp"
    "${API}/plugins/driver/plugin_host_manager.cpp"
    "${API}/plugins/driver/plugin_chain_component.cpp"
    "${API}/plugins/formats/clap/clap_driver.cpp"
    "${API}/plugins/formats/clap/clap_instance.cpp"
    "${API}/plugins/formats/clap/clap_metadata.cpp"
    "${API}/plugins/formats/vst3/vst3_driver.cpp"
    "${API}/plugins/formats/vst3/vst3_instance.cpp"
    "${API}/plugins/formats/vst3/vst3_metadata.cpp"
    "${API}/plugins/formats/vst2/vst2_driver.cpp"
    "${API}/plugins/formats/vst2/vst2_instance.cpp"
    "${API}/plugins/formats/vst2/vst2_metadata.cpp"
    "${API}/plugins/integration/plugin_host.cpp"
    "${API}/plugins/integration/plugin_engine_state.cpp"
    "${API}/plugins/integration/plugin_chain_adapter.cpp"
    "${API}/plugins/integration/plugin_abi.cpp"
)

# CP-02：引擎实际编入的插件源表。ON = 完整插件子系统；OFF = 两个 ABI/链阶段 stub，
# 导出集与 plugin_abi.cpp 同集（F3 要求不增不减），但所有能力返回「不可用」。
if(AURADSP_ENABLE_PLUGINS)
    set(AURADSP_ENGINE_PLUGIN_SOURCES
        ${AURADSP_PLUGIN_HOST_SOURCES}
        ${AURADSP_PLUGIN_INTEGRATION_SOURCES}
        ${AURADSP_PLUGIN_REMOTE_SOURCES}
    )
else()
    set(AURADSP_ENGINE_PLUGIN_SOURCES
        "${API}/plugins/integration/plugin_chain_adapter_stub.cpp"
        "${API}/plugins/integration/plugin_abi_stub.cpp"
    )
endif()

# CP-27 / Dir-P1：可移植核心源表与头目录公共模块（Win/Linux/Android 共享）。
include("${API}/cmake/auradsp_engine_core.cmake")
auradsp_collect_core_sources(AURADSP_CORE_LEGACY_C AURADSP_CORE_CXX_SOURCES)

# M3（2026-10-29）：可移植核心收口为静态库（legacy C + 根 C ABI + chain/dsp）。
# 插件宿主与测试继续复用 AURADSP_PLUGIN_HOST_SOURCES，不链核心。
add_library(auradsp_core STATIC
    ${AURADSP_CORE_LEGACY_C}
    ${AURADSP_CORE_CXX_SOURCES}
)
auradsp_add_core_include_dirs(auradsp_core "${API}" PLUGIN_API_DIR "${PLUGIN_API}")
target_compile_definitions(auradsp_core PRIVATE
    NDEBUG
    _CRT_SECURE_NO_WARNINGS
    _WIN32_WINNT=0x0601
    WINVER=0x0601
    NTDDI_VERSION=0x06010000
)
target_compile_options(auradsp_core PRIVATE /utf-8 /W1 /EHa)
# engine/legacy 的 essential.h 仅 include <errno.h>，MSVC 不会像 NDK 那样间接带入
# <stdint.h>；且 engine/legacy/jamesdsp.c 使用 GCC 扩展 __attribute__((constructor))。
# 按铁律 §3.3 不改上游，调用侧 /FI 前置 shim 统一处理（见 auradsp_msvc_shim.h 头注释）。
target_compile_options(auradsp_core PRIVATE /FI"${API}/auradsp_msvc_shim.h")
set_source_files_properties(${AURADSP_CORE_LEGACY_C} PROPERTIES LANGUAGE C)
set_property(TARGET auradsp_core PROPERTY C_STANDARD 11)
set_property(TARGET auradsp_core PROPERTY CXX_STANDARD 20)
set_property(TARGET auradsp_core PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
if(NOT AURADSP_ENABLE_PLUGINS)
    # CP-02：engine_internal.h 的 handle 定义在 core 内编译；裁剪时必须与引擎
    # 使用同一 AURADSP_NO_PLUGINS 视图，否则 handle 仍要求 PluginEngineState 符号。
    target_compile_definitions(auradsp_core PRIVATE AURADSP_NO_PLUGINS=1)
endif()

# R1（M6 审查遗留，2026-10-30）：Win7 CreateFile2 回退统一编入所有含
# <filesystem> 的目标（OBJECT 库 = 无条件随目标链接，与直接编入源文件等价；
# 静态库会有成员按需抽取问题，故不用 STATIC）。此前只有 auradsp_engine 编入，
# auradsp_plugin_host 与插件测试 EXE 编 plugin_scanner.cpp（<filesystem>）但缺
# __imp_CreateFile2，_WIN32_WINNT=0x0601 下 Win7 加载失败。
add_library(auradsp_wincompat OBJECT
    "${API}/platform/windows/win_compat.cpp"
)
set_property(TARGET auradsp_wincompat PROPERTY CXX_STANDARD 20)
set_property(TARGET auradsp_wincompat PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# 引擎 DLL：核心 + Windows 平台适配（M1/M2 唯一 OS 落点）+ 插件子系统。
add_library(auradsp_engine SHARED
    # M1 平台隔离（2026-10-29）：核心只依赖 platform/port 端口声明；
    # M1 平台隔离（2026-10-29）：核心只依赖 platform/port 端口声明；
    # Windows 实现（fs/env/log）直编入引擎，仍是唯一 OS 落点（含
    # Win7 CreateFile2 回退，见 auradsp_wincompat）。平台隔离门
    # （smoke_platform_isolation R6）钉此分层：core 零 platform/
    # 源、实现归 engine——核心直链的测试目标自带实现副本（见
    # dsp_boundary_test），不得把实现挪进 core。
    "${API}/platform/windows/fs_win.cpp"
    "${API}/platform/windows/env_win.cpp"
    "${API}/platform/windows/log_win.cpp"
    ${AURADSP_ENGINE_PLUGIN_SOURCES}
    "${API}/auradsp_engine.def"
)
target_link_libraries(auradsp_engine PRIVATE auradsp_core auradsp_wincompat)

add_executable(geometry_atomic_test
    "${API}/tests/geometry_atomic_test.cpp"
)
target_include_directories(geometry_atomic_test PRIVATE "${API}")
target_link_libraries(geometry_atomic_test PRIVATE auradsp_engine)
target_compile_options(geometry_atomic_test PRIVATE /utf-8 /W4 /EHsc)
set_property(TARGET geometry_atomic_test PROPERTY CXX_STANDARD 20)
set_property(TARGET geometry_atomic_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
add_test(NAME geometry_atomic_test COMMAND geometry_atomic_test)

# Batch 1 E-02: compile the real convolver/DFT code into a small native test.
# Separate CTest cases preserve pre-fix crash/guard evidence independently.
add_executable(convolver_safety_test
    "${API}/tests/convolver_safety_test.c"
    "${LEGACY}/jdsp/Effects/eel2/numericSys/FFTConvolver.c"
    "${LEGACY}/jdsp/Effects/eel2/numericSys/codelet.c"
)
target_include_directories(convolver_safety_test PRIVATE
    "${LEGACY}/jdsp/Effects/eel2/numericSys"
)
target_compile_definitions(convolver_safety_test PRIVATE
    NDEBUG
    _CRT_SECURE_NO_WARNINGS
)
target_compile_options(convolver_safety_test PRIVATE /utf-8 /W1)
set_property(TARGET convolver_safety_test PROPERTY C_STANDARD 11)
set_property(TARGET convolver_safety_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
foreach(case_name uninitialized oversized invalid refresh normal)
    add_test(NAME convolver_safety_${case_name}
        COMMAND convolver_safety_test ${case_name})
endforeach()

# Batch 1 C-02: recursive legacy mutex and SetSampleRate/Free lifecycle.
add_executable(legacy_mutex_test "${API}/tests/legacy_mutex_test.c")
target_include_directories(legacy_mutex_test PRIVATE "${API}")
target_link_libraries(legacy_mutex_test PRIVATE auradsp_core)
target_compile_definitions(legacy_mutex_test PRIVATE
    NDEBUG _CRT_SECURE_NO_WARNINGS _WIN32_WINNT=0x0601
    WINVER=0x0601 NTDDI_VERSION=0x06010000)
target_compile_options(legacy_mutex_test PRIVATE
    /utf-8 /FI"${API}/auradsp_msvc_shim.h")
set_property(TARGET legacy_mutex_test PROPERTY C_STANDARD 11)
set_property(TARGET legacy_mutex_test PROPERTY LINKER_LANGUAGE CXX)
add_test(NAME legacy_mutex_recursive COMMAND legacy_mutex_test recursive)
add_test(NAME legacy_mutex_sample_rate COMMAND legacy_mutex_test sample_rate)
add_test(NAME legacy_mutex_block_swap COMMAND legacy_mutex_test block_swap)
add_test(NAME legacy_mutex_rate_swap COMMAND legacy_mutex_test rate_swap)
set_tests_properties(legacy_mutex_recursive legacy_mutex_sample_rate
    legacy_mutex_block_swap legacy_mutex_rate_swap PROPERTIES TIMEOUT 10)

# Batch 1 C-06: concurrent biquad publication must yield coherent snapshots.
add_executable(biquad_snapshot_test "${API}/tests/biquad_snapshot_test.cpp")
target_include_directories(biquad_snapshot_test PRIVATE "${API}")
target_compile_definitions(biquad_snapshot_test PRIVATE
    AURADSP_NO_PLUGINS=1 NDEBUG _CRT_SECURE_NO_WARNINGS _WIN32_WINNT=0x0601
    WINVER=0x0601 NTDDI_VERSION=0x06010000)
target_compile_options(biquad_snapshot_test PRIVATE
    /utf-8 /EHsc /FI"${API}/auradsp_msvc_shim.h")
set_property(TARGET biquad_snapshot_test PROPERTY CXX_STANDARD 20)
set_property(TARGET biquad_snapshot_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
add_test(NAME biquad_snapshot_test COMMAND biquad_snapshot_test)
set_tests_properties(biquad_snapshot_test PROPERTIES TIMEOUT 10)

# Batch 1 C-06: EQ refresh must not free the active convolver or lose updates.
add_executable(multimodal_eq_concurrency_test
    "${API}/tests/multimodal_eq_concurrency_test.c")
target_include_directories(multimodal_eq_concurrency_test PRIVATE "${API}")
target_link_libraries(multimodal_eq_concurrency_test PRIVATE auradsp_core)
target_compile_definitions(multimodal_eq_concurrency_test PRIVATE
    NDEBUG _CRT_SECURE_NO_WARNINGS _WIN32_WINNT=0x0601
    WINVER=0x0601 NTDDI_VERSION=0x06010000)
target_compile_options(multimodal_eq_concurrency_test PRIVATE
    /utf-8 /FI"${API}/auradsp_msvc_shim.h")
set_property(TARGET multimodal_eq_concurrency_test PROPERTY C_STANDARD 11)
set_property(TARGET multimodal_eq_concurrency_test PROPERTY LINKER_LANGUAGE CXX)
add_test(NAME multimodal_eq_frozen_update
    COMMAND multimodal_eq_concurrency_test frozen)
add_test(NAME multimodal_eq_refresh_race
    COMMAND multimodal_eq_concurrency_test race)
add_test(NAME multimodal_eq_iir_race
    COMMAND multimodal_eq_concurrency_test race_iir)
add_test(NAME multimodal_eq_iir_control
    COMMAND multimodal_eq_concurrency_test iir_st)
add_test(NAME multimodal_eq_iir_set
    COMMAND multimodal_eq_concurrency_test race_iir_set)
set_tests_properties(multimodal_eq_frozen_update multimodal_eq_refresh_race
    multimodal_eq_iir_race multimodal_eq_iir_control multimodal_eq_iir_set
    PROPERTIES TIMEOUT 20)

# Batch 2 H-06: probe the real discrete MC topology, not a hardcoded stereo chain.
add_executable(probe_topology_test "${API}/tests/probe_topology_test.cpp")
target_include_directories(probe_topology_test PRIVATE "${API}")
target_link_libraries(probe_topology_test PRIVATE auradsp_engine)
set_property(TARGET probe_topology_test PROPERTY CXX_STANDARD 20)
set_property(TARGET probe_topology_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
add_test(NAME probe_topology_test COMMAND probe_topology_test)
set_tests_properties(probe_topology_test PROPERTIES TIMEOUT 10)

# T10（2026-12-17）：链路顺序三缓冲 + 原子发布的确定性回归。
add_executable(chain_order_race_test "${API}/tests/chain_order_race_test.cpp")
target_include_directories(chain_order_race_test PRIVATE "${API}")
target_link_libraries(chain_order_race_test PRIVATE auradsp_core auradsp_wincompat)
target_compile_options(chain_order_race_test PRIVATE
    /utf-8 /EHsc /FI"${API}/auradsp_msvc_shim.h")
set_property(TARGET chain_order_race_test PROPERTY CXX_STANDARD 20)
set_property(TARGET chain_order_race_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
add_test(NAME chain_order_race COMMAND chain_order_race_test)
set_tests_properties(chain_order_race PROPERTIES TIMEOUT 20)

# Batch 1 C-05/E-03: direct low-level DSP boundary calls. Reverb is compiled
# here so its handle view matches the test's AURADSP_NO_PLUGINS definition.
add_executable(dsp_boundary_test
    "${API}/tests/dsp_boundary_test.cpp"
    "${API}/dsp/dsp_mc_reverb.cpp"
    "${API}/plugins/integration/plugin_chain_adapter_stub.cpp"
    # BUILD-2（2026-12-01）：handle 内嵌插件状态的生命周期桩，
    # 桩配置下组件永不构造，见该文件头注。
    "${API}/plugins/integration/plugin_engine_state_stub.cpp"
    # BUILD-2（2026-12-01）：核心对象引用的平台端口实现——分层
    # 纪律（平台隔离门 R6）要求实现只归 engine 目标、core 保持
    # 零 platform/ 源，故核心直链的本目标自带一份实现副本（与
    # dsp_mc_reverb.cpp 直编同例）。
    "${API}/platform/windows/fs_win.cpp"
    "${API}/platform/windows/env_win.cpp"
    "${API}/platform/windows/log_win.cpp"
)
target_include_directories(dsp_boundary_test PRIVATE
    "${API}" "${API}/plugins/api" "${API}/plugins/driver")
target_link_libraries(dsp_boundary_test PRIVATE auradsp_core)
target_compile_definitions(dsp_boundary_test PRIVATE
    NDEBUG _CRT_SECURE_NO_WARNINGS _WIN32_WINNT=0x0601
    WINVER=0x0601 NTDDI_VERSION=0x06010000)
# BUILD-2 视图对齐（2026-12-01）：handle 布局视图必须与 auradsp_core
# 一致——AURADSP_NO_PLUGINS 只在插件关闭时与 core 同步定义（与 core
# 自身的条件同式）。此前无条件定义导致 PLUGINS=ON 时测试 TU 的
# handle 缺 plugin 成员，其隐式 ctor COMDAT 被选中后 create 不构造
# plugin 状态、destroy 按 core 视图析构垃圾指针，Windows 干净构建
# conv_alloc_fail 在 auradsp_destroy 崩溃（0xC0000005）。
if(NOT AURADSP_ENABLE_PLUGINS)
    target_compile_definitions(dsp_boundary_test PRIVATE AURADSP_NO_PLUGINS=1)
endif()
target_compile_options(dsp_boundary_test PRIVATE
    /utf-8 /EHsc /FI"${API}/auradsp_msvc_shim.h")
set_property(TARGET dsp_boundary_test PROPERTY CXX_STANDARD 20)
foreach(case_name liveprog reverb multimodal_eq pool_first_block limiter_deque gate_envelope deesser_envelope hrtf_staging_handshake harmonic_alignment tube_dc loudness_state spatial_geometry reverb_state compressor compressor_commit_retry conv_alloc_fail batch_f_guards)
    add_test(NAME dsp_boundary_${case_name}
        COMMAND dsp_boundary_test ${case_name})
endforeach()
set_tests_properties(dsp_boundary_liveprog dsp_boundary_reverb
    dsp_boundary_multimodal_eq dsp_boundary_pool_first_block
    dsp_boundary_limiter_deque dsp_boundary_gate_envelope dsp_boundary_deesser_envelope
    dsp_boundary_hrtf_staging_handshake
    dsp_boundary_harmonic_alignment dsp_boundary_tube_dc
    dsp_boundary_loudness_state dsp_boundary_spatial_geometry
    dsp_boundary_reverb_state dsp_boundary_compressor
    dsp_boundary_compressor_commit_retry
    dsp_boundary_conv_alloc_fail PROPERTIES TIMEOUT 10)
set_tests_properties(dsp_boundary_batch_f_guards PROPERTIES TIMEOUT 30)

target_include_directories(auradsp_engine PRIVATE
    "${API}"
    "${API}/chain"
    "${API}/plugins/api"
    "${API}/plugins/driver"
    "${API}/plugins/platform/win32/host"
    "${API}/plugins/platform/win32"
    "${LEGACY}"
    "${LEGACY}/jdsp"
    "${PLUGIN_API}"
)

target_compile_definitions(auradsp_engine PRIVATE
    NDEBUG
    _CRT_SECURE_NO_WARNINGS
    _WIN32_WINNT=0x0601
    WINVER=0x0601
    NTDDI_VERSION=0x06010000
)
if(NOT AURADSP_PLUGIN_HOST_REMOTE)
    # 远程宿主被裁剪：插件改在引擎进程内加载（与 auradsp_plugin_host / 测试的
    # AURADSP_HOST_INPROC=1 同一路径），不引用 ProcessPluginProxy / 共享内存 IPC。
    target_compile_definitions(auradsp_engine PRIVATE AURADSP_HOST_INPROC=1)
endif()
if(NOT AURADSP_ENABLE_PLUGINS)
    # CP-02：插件子系统整体裁剪。engine_internal.h 的 plugin 成员与
    # plugins/integration 的真实实现均被排除，改由两个 stub 提供 C ABI 导出。
    target_compile_definitions(auradsp_engine PRIVATE AURADSP_NO_PLUGINS=1)
endif()
# B-1 调试日志（计划 D1）：宿主 [DBG 诊断默认编译期剥离（Release DLL strings 扫描
# 无 [DBG 由 smoke_release_strings.py 门禁）；-DAURADSP_DBG_LOG=ON 重建可恢复输出
# （OutputDebugString 通道，运行期再受环境变量 AURADSP_LOG=0|1|2 控制）。
option(AURADSP_DBG_LOG "Emit host [DBG diagnostics via OutputDebugString (OFF in default builds)" OFF)
if(AURADSP_DBG_LOG)
    target_compile_definitions(auradsp_engine PRIVATE AURADSP_DBG_LOG)
endif()
target_compile_options(auradsp_engine PRIVATE /utf-8 /W1 /EHa)
# 与核心相同的强制 shim，保持历史编译行为（legacy C 已全部移入 auradsp_core）。
target_compile_options(auradsp_engine PRIVATE /FI"${API}/auradsp_msvc_shim.h")
set_property(TARGET auradsp_engine PROPERTY CXX_STANDARD 20)
set_property(TARGET auradsp_engine PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
# 只导出 .def 里声明的 auradsp_* 符号（防符号泄漏，对齐 Android 侧 version_script 策略）
set_property(TARGET auradsp_engine PROPERTY WINDOWS_EXPORT_ALL_SYMBOLS OFF)
target_link_libraries(auradsp_engine PRIVATE version)

# ---- APO 专用引擎变体（2026-11-10 立项 P2，设计 D2/R1）----
# System APO 把引擎拉进 audiodg 宿主：该进程的两条定罪纪律——
# 静态 CRT（/MT，绝不首次拉入 System32 版 VCRUNTIME）与 CFG
# （/guard:cf，无位图在被保护虚调用点 fail-fast）——主引擎的
# /MD 口径不满足，故同源另建纪律版 auradsp_engine_apo.dll：
# 核心源码清单与主引擎完全一致（core_sources.cmake 同一份变量），
# 差异为：MSVC_RUNTIME_LIBRARY=MultiThreaded、/guard:cf 编译+
# 链接。主引擎与其全部消费者（App/桥）零改动。产物纪律由
# smoke_apo_engine_binary.py 解析 PE 断言（导入表无动态
# VCRUNTIME/MSVCP + CFG 函数表在位），J5 在默认构建后实跑。
#
# Part I Q1 修订（2026-11-10，计划书 D1/Q0-5）：插件子系统由
# 「不进 audiodg」（CP-02 stub + AURADSP_NO_PLUGINS）改为真实
# 子系统裁剪版（AURADSP_APO_PLUGIN_SOURCES）：进程内托管、
# 无扫描/无编辑器（ABI 门 AURADSP_NO_PLUGIN_EDITOR）、无远程
# 宿主（AURADSP_HOST_INPROC=1）。handle 恢复 PluginEngineState
# 与主引擎同构；导出面（.def）不变。
option(AURADSP_BUILD_APO_ENGINE "Build auradsp_engine_apo (audiodg-hosted engine variant)" ON)
if(AURADSP_BUILD_APO_ENGINE)
    add_library(auradsp_core_apo STATIC
        ${AURADSP_CORE_LEGACY_C}
        ${AURADSP_CORE_CXX_SOURCES}
    )
    target_include_directories(auradsp_core_apo PUBLIC
        "${API}"
        "${API}/chain"
        "${API}/plugins/api"
        "${API}/plugins/driver"
        "${LEGACY}"
        "${LEGACY}/jdsp"
        "${PLUGIN_API}"
    )
    target_compile_definitions(auradsp_core_apo PRIVATE
        NDEBUG
        _CRT_SECURE_NO_WARNINGS
        _WIN32_WINNT=0x0601
        WINVER=0x0601
        NTDDI_VERSION=0x06010000
    )
    target_compile_options(auradsp_core_apo PRIVATE /utf-8 /W1 /EHa /guard:cf)
    target_compile_options(auradsp_core_apo PRIVATE /FI"${API}/auradsp_msvc_shim.h")
    set_property(TARGET auradsp_core_apo PROPERTY C_STANDARD 11)
    set_property(TARGET auradsp_core_apo PROPERTY CXX_STANDARD 20)
    set_property(TARGET auradsp_core_apo PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")

    add_library(auradsp_wincompat_apo OBJECT
        "${API}/platform/windows/win_compat.cpp"
    )
    target_compile_options(auradsp_wincompat_apo PRIVATE /guard:cf)
    set_property(TARGET auradsp_wincompat_apo PROPERTY CXX_STANDARD 20)
    set_property(TARGET auradsp_wincompat_apo PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")

    # Part I Q1：插件子系统裁剪版仅在全局插件开关 ON 时成立；
    # OFF 配置（核心带 AURADSP_NO_PLUGINS）必须回到 CP-02 两
    # stub，否则 handle 布局与核心不一致。
    if(AURADSP_ENABLE_PLUGINS)
        set(APO_PLUGIN_SRCS ${AURADSP_APO_PLUGIN_SOURCES})
    else()
        set(APO_PLUGIN_SRCS
            "${API}/plugins/integration/plugin_chain_adapter_stub.cpp"
            "${API}/plugins/integration/plugin_abi_stub.cpp")
    endif()
    add_library(auradsp_engine_apo SHARED
        "${API}/platform/windows/fs_win.cpp"
        "${API}/platform/windows/env_win.cpp"
        "${API}/platform/windows/log_win.cpp"
        ${APO_PLUGIN_SRCS}
        "${API}/auradsp_engine.def"
    )
    target_link_libraries(auradsp_engine_apo PRIVATE auradsp_core_apo auradsp_wincompat_apo)
    target_include_directories(auradsp_engine_apo PRIVATE
        "${API}"
        "${API}/chain"
        "${API}/plugins/api"
        "${API}/plugins/driver"
        "${API}/plugins/platform/win32/host"
        "${API}/plugins/platform/win32"
        "${LEGACY}"
        "${LEGACY}/jdsp"
        "${PLUGIN_API}"
    )
    target_compile_definitions(auradsp_engine_apo PRIVATE
        NDEBUG
        _CRT_SECURE_NO_WARNINGS
        _WIN32_WINNT=0x0601
        WINVER=0x0601
        NTDDI_VERSION=0x06010000
    )
    target_compile_options(auradsp_engine_apo PRIVATE /utf-8 /W1 /EHa /guard:cf)
    target_compile_options(auradsp_engine_apo PRIVATE /FI"${API}/auradsp_msvc_shim.h")
    target_link_options(auradsp_engine_apo PRIVATE /guard:cf)
    set_property(TARGET auradsp_engine_apo PROPERTY CXX_STANDARD 20)
    set_property(TARGET auradsp_engine_apo PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")
    set_property(TARGET auradsp_engine_apo PROPERTY WINDOWS_EXPORT_ALL_SYMBOLS OFF)
    target_link_libraries(auradsp_engine_apo PRIVATE version)
    if(AURADSP_ENABLE_PLUGINS)
        # Part I Q1（D1/Q0-5 单点行为定义）：进程内托管（编掉
        # 管理器远端分支）+ 扫描/编辑器 ABI 门。
        target_compile_definitions(auradsp_engine_apo PRIVATE
            AURADSP_HOST_INPROC=1
            AURADSP_NO_PLUGIN_EDITOR=1
        )
    else()
        target_compile_definitions(auradsp_core_apo PRIVATE AURADSP_NO_PLUGINS=1)
        target_compile_definitions(auradsp_engine_apo PRIVATE AURADSP_NO_PLUGINS=1)
    endif()
endif()

if(AURADSP_ENABLE_PLUGINS AND AURADSP_PLUGIN_HOST_REMOTE)
    if(AURADSP_TARGET_ARCH STREQUAL "x86")
        set(HOST_EXE_TARGET_NAME "plugin_host_x86")
    elseif(AURADSP_TARGET_ARCH STREQUAL "arm64")
        set(HOST_EXE_TARGET_NAME "plugin_host_arm64")
    else()
        set(HOST_EXE_TARGET_NAME "plugin_host_x64")
    endif()

    add_executable(${HOST_EXE_TARGET_NAME}
        "${API}/plugins/platform/win32/host/auradsp_plugin_host_main.cpp"
        # R-07（2026-11-05）：命令循环与 Op 分发下沉到平台无关层，
        # Win32 主程序只保留管道/看门狗/唤醒等平台原语。
        "${API}/plugins/platform/host/plugin_host_command.cpp"
        "${API}/plugins/platform/win32/host/plugin_shared_region.cpp"
        # 平台日志实现（与 Linux 宿主含 log_linux.cpp 对称）：S1 给宿主
        # 目标补了 AURADSP_DBG_LOG 定义后，ON 构建下格式/管理源会真实
        # 调用 log_level/log_emit，宿主源表缺此文件即 LNK2001——由
        # S2 的 J5 ON 步骤于 2026-11-08 首次实跑抓出。
        "${API}/platform/windows/log_win.cpp"
        ${AURADSP_PLUGIN_HOST_SOURCES}
    )
    target_include_directories(${HOST_EXE_TARGET_NAME} PRIVATE
        "${API}"
        "${API}/plugins/api"
        "${API}/plugins/driver"
        "${API}/plugins/platform/host"
        "${API}/plugins/platform/win32/host"
        "${API}/plugins/platform/win32"
        "${PLUGIN_API}"
    )
    target_compile_definitions(${HOST_EXE_TARGET_NAME} PRIVATE
        NDEBUG
        _CRT_SECURE_NO_WARNINGS
        AURADSP_HOST_INPROC=1
    )
    # 2026-11-08 审计补接线：[DBG 调用点绝大多数在宿主进程编入的源里，
    # 只给引擎定义时默认远程模式排障拿不到出事进程的日志。
    if(AURADSP_DBG_LOG)
        target_compile_definitions(${HOST_EXE_TARGET_NAME} PRIVATE AURADSP_DBG_LOG)
    endif()
    target_compile_options(${HOST_EXE_TARGET_NAME} PRIVATE /utf-8 /W1 /EHa)
    set_property(TARGET ${HOST_EXE_TARGET_NAME} PROPERTY CXX_STANDARD 20)
    set_property(TARGET ${HOST_EXE_TARGET_NAME} PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
    # R1：plugin_scanner.cpp 用 <filesystem> → 必须带 Win7 CreateFile2 回退。
    target_link_libraries(${HOST_EXE_TARGET_NAME} PRIVATE auradsp_wincompat version)

    # 多架构宿主（PLG-57）：x64 产出 plugin_host_x64.exe，x86 产出
    # plugin_host_x86.exe，ARM64 产出 plugin_host_arm64.exe。
endif()  # AURADSP_PLUGIN_HOST_REMOTE

# CP-02：三个插件测试 EXE 直接编译 AURADSP_PLUGIN_HOST_SOURCES，裁剪构建不产出。
if(AURADSP_ENABLE_PLUGINS)
# VST2 探针（2026-11-03）：最小增益插件，64 位与 32 位各产一份。
# 产物落 test/vst2/（x64）、test/vst2/x86/（Win32）或 test/vst2/arm64/（ARM64），
# 供 smoke_plugin_vst2.py 使用。
if(AURADSP_TARGET_ARCH STREQUAL "x86")
    set(VST2_FIXTURE_OUT "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/vst2/x86")
elseif(AURADSP_TARGET_ARCH STREQUAL "arm64")
    set(VST2_FIXTURE_OUT "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/vst2/arm64")
else()
    set(VST2_FIXTURE_OUT "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/vst2/x64")
endif()
add_library(test_vst2_fixture SHARED
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/fixtures/vst2_gain/gain_vst2.cpp"
)
target_include_directories(test_vst2_fixture PRIVATE "${PLUGIN_API}")
set_target_properties(test_vst2_fixture PROPERTIES
    OUTPUT_NAME "AuraTestVST2"
    PREFIX ""
    SUFFIX ".dll"
    CXX_STANDARD 20
    MSVC_RUNTIME_LIBRARY "MultiThreadedDLL"
    RUNTIME_OUTPUT_DIRECTORY "${VST2_FIXTURE_OUT}"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${VST2_FIXTURE_OUT}"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${VST2_FIXTURE_OUT}"
    LIBRARY_OUTPUT_DIRECTORY "${VST2_FIXTURE_OUT}"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${VST2_FIXTURE_OUT}"
    LIBRARY_OUTPUT_DIRECTORY_DEBUG "${VST2_FIXTURE_OUT}"
)
target_compile_options(test_vst2_fixture PRIVATE /utf-8 /W1 /EHsc)

# 自建 VST3 探针（2026-12-28）：单组件增益 0.5，Windows 导出 InitDll/ExitDll，
# 产物落 out/<Config>/auradsp_test_vst3/ProbeVST3.vst3，供
# test_cross_system_verify.py 作为 AURADSP_REQUIRE_VST3=1 的自建夹具。
add_library(auradsp_test_vst3 SHARED
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/smoke/probe_vst3.cpp"
)
target_include_directories(auradsp_test_vst3 PRIVATE "${PLUGIN_API}")
target_compile_options(auradsp_test_vst3 PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auradsp_test_vst3 PROPERTY CXX_STANDARD 20)
set_property(TARGET auradsp_test_vst3 PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
set_target_properties(auradsp_test_vst3 PROPERTIES
    OUTPUT_NAME "ProbeVST3"
    PREFIX ""
    SUFFIX ".vst3"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out/$<CONFIG>/auradsp_test_vst3"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_CURRENT_SOURCE_DIR}/out/Release/auradsp_test_vst3"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${CMAKE_CURRENT_SOURCE_DIR}/out/Debug/auradsp_test_vst3"
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out/$<CONFIG>/auradsp_test_vst3"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${CMAKE_CURRENT_SOURCE_DIR}/out/Release/auradsp_test_vst3"
    LIBRARY_OUTPUT_DIRECTORY_DEBUG "${CMAKE_CURRENT_SOURCE_DIR}/out/Debug/auradsp_test_vst3"
)

# A-10 测试夹具：DllMain 延迟 800ms，验证可信加载句柄锁定期间替换/删除被拒。
add_library(auradsp_test_slow_dll SHARED
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/fixtures/slow_dll/slow_dll.cpp"
)
target_compile_options(auradsp_test_slow_dll PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auradsp_test_slow_dll PROPERTY CXX_STANDARD 20)
set_property(TARGET auradsp_test_slow_dll PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
set_target_properties(auradsp_test_slow_dll PROPERTIES
    OUTPUT_NAME "SlowDll"
    PREFIX ""
    SUFFIX ".dll"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out/$<CONFIG>/auradsp_test_slow_dll"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_CURRENT_SOURCE_DIR}/out/Release/auradsp_test_slow_dll"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${CMAKE_CURRENT_SOURCE_DIR}/out/Debug/auradsp_test_slow_dll"
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out/$<CONFIG>/auradsp_test_slow_dll"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${CMAKE_CURRENT_SOURCE_DIR}/out/Release/auradsp_test_slow_dll"
    LIBRARY_OUTPUT_DIRECTORY_DEBUG "${CMAKE_CURRENT_SOURCE_DIR}/out/Debug/auradsp_test_slow_dll"
)

# 坏 magic 探针：导出 VSTPluginMain 但返回非法 AEffect，验证拒绝路径不崩溃。
if(AURADSP_TARGET_ARCH STREQUAL "x86")
    set(VST2_BAD_OUT "${VST2_FIXTURE_OUT}")
elseif(AURADSP_TARGET_ARCH STREQUAL "arm64")
    set(VST2_BAD_OUT "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/vst2/bad-arm64")
else()
    set(VST2_BAD_OUT "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/vst2/bad")
endif()
add_library(test_vst2_bad_fixture SHARED
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/fixtures/vst2_gain/bad_vst2.cpp"
)
target_include_directories(test_vst2_bad_fixture PRIVATE "${PLUGIN_API}")
set_target_properties(test_vst2_bad_fixture PROPERTIES
    OUTPUT_NAME "AuraTestVST2Bad"
    PREFIX ""
    SUFFIX ".dll"
    CXX_STANDARD 20
    MSVC_RUNTIME_LIBRARY "MultiThreadedDLL"
    RUNTIME_OUTPUT_DIRECTORY "${VST2_BAD_OUT}"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${VST2_BAD_OUT}"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${VST2_BAD_OUT}"
    LIBRARY_OUTPUT_DIRECTORY "${VST2_BAD_OUT}"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${VST2_BAD_OUT}"
    LIBRARY_OUTPUT_DIRECTORY_DEBUG "${VST2_BAD_OUT}"
)
target_compile_options(test_vst2_bad_fixture PRIVATE /utf-8 /W1 /EHsc)

add_executable(test_plugin_direct
    "${API}/plugins/tests/plugin_host_direct.cpp"
    ${AURADSP_PLUGIN_HOST_SOURCES}
)
target_include_directories(test_plugin_direct PRIVATE
    "${API}"
    "${API}/plugins/api"
    "${API}/plugins/driver"
    "${API}/plugins/platform/win32"
    "${PLUGIN_API}"
)
target_compile_definitions(test_plugin_direct PRIVATE NDEBUG _CRT_SECURE_NO_WARNINGS AURADSP_HOST_INPROC=1)
target_compile_options(test_plugin_direct PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET test_plugin_direct PROPERTY CXX_STANDARD 20)
set_property(TARGET test_plugin_direct PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(test_plugin_direct PRIVATE auradsp_engine auradsp_wincompat version)

add_executable(test_plugin_chain
    "${API}/plugins/tests/plugin_chain_consistency.cpp"
    ${AURADSP_PLUGIN_HOST_SOURCES}
)
target_include_directories(test_plugin_chain PRIVATE
    "${API}"
    "${API}/plugins/api"
    "${API}/plugins/driver"
    "${API}/plugins/platform/win32"
    "${PLUGIN_API}"
)
target_compile_definitions(test_plugin_chain PRIVATE NDEBUG _CRT_SECURE_NO_WARNINGS AURADSP_HOST_INPROC=1)
target_compile_options(test_plugin_chain PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET test_plugin_chain PROPERTY CXX_STANDARD 20)
set_property(TARGET test_plugin_chain PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(test_plugin_chain PRIVATE auradsp_engine auradsp_wincompat version)

# AUD-01 动态复现夹具（2026-11-23）：延迟随 state（预设）变化的
# 最小 CLAP 插件。smoke_aud01_pdc_repro.py 以进程外模式加载，
# 判别 loadPreset 后上报延迟的记账口径（见夹具源注释）。
add_library(auradsp_test_latency SHARED
    "${API}/plugins/tests/test_latency_plugin_clap.cpp"
)
target_include_directories(auradsp_test_latency PRIVATE "${PLUGIN_API}")
target_compile_definitions(auradsp_test_latency PRIVATE NDEBUG _CRT_SECURE_NO_WARNINGS)
target_compile_options(auradsp_test_latency PRIVATE /utf-8 /W1 /EHsc)
set_target_properties(auradsp_test_latency PROPERTIES
    OUTPUT_NAME "auradsp_test_latency" PREFIX "" SUFFIX ".clap"
    CXX_STANDARD 20
    MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# B 项端到端手测夹具（2026-12-11）：entry->init() 故意卡 >3s 的最小 CLAP
# 插件，供「预检超时弹框」端到端手测（缺初始化卡死实物）。预检路径只走
# entry->init + descriptor，故雷埋在入口 init；有限睡眠（默认 5s，env
# AURADSP_PROBE_STALL_MS 可覆盖），非死循环，可反复复测。
add_library(auradsp_probe_stall SHARED
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/smoke/probe_stall.c"
)
target_include_directories(auradsp_probe_stall PRIVATE "${PLUGIN_API}")
target_compile_definitions(auradsp_probe_stall PRIVATE NDEBUG _CRT_SECURE_NO_WARNINGS)
target_compile_options(auradsp_probe_stall PRIVATE /std:c11 /utf-8)
set_target_properties(auradsp_probe_stall PROPERTIES
    OUTPUT_NAME "probe_stall" PREFIX "" SUFFIX ".clap"
    MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# C-07：插件控制调用不得在调用线程或状态轮询线程等待宿主锁。
add_executable(test_plugin_control_async
    "${API}/plugins/tests/plugin_control_async.cpp"
    ${AURADSP_PLUGIN_HOST_SOURCES}
)
target_include_directories(test_plugin_control_async PRIVATE
    "${API}"
    "${API}/plugins/api"
    "${API}/plugins/driver"
    "${API}/plugins/platform/win32"
    "${PLUGIN_API}"
)
target_compile_definitions(test_plugin_control_async PRIVATE
    NDEBUG _CRT_SECURE_NO_WARNINGS AURADSP_HOST_INPROC=1)
target_compile_options(test_plugin_control_async PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET test_plugin_control_async PROPERTY CXX_STANDARD 20)
set_property(TARGET test_plugin_control_async PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(test_plugin_control_async PRIVATE
    auradsp_engine auradsp_wincompat version)
# pump 用例在测试源码内 #ifndef _WIN32（Win32 泵 API 不同），仅 Linux 注册。
foreach(case_name bypass status hint reuse fallback generation ready applied outcome interleaved
        interleaved_unload unload_lock unbypass reactivate_fail queue_stats process_bypass)
    add_test(NAME plugin_control_async_${case_name}
        COMMAND test_plugin_control_async ${case_name})
endforeach()
set_tests_properties(plugin_control_async_bypass plugin_control_async_status
    plugin_control_async_hint plugin_control_async_reuse plugin_control_async_fallback
    plugin_control_async_generation plugin_control_async_ready
    plugin_control_async_applied plugin_control_async_outcome
    plugin_control_async_interleaved plugin_control_async_interleaved_unload
    plugin_control_async_unload_lock plugin_control_async_unbypass
    plugin_control_async_reactivate_fail plugin_control_async_process_bypass PROPERTIES TIMEOUT 15)
set_tests_properties(plugin_control_async_queue_stats PROPERTIES TIMEOUT 30)

# PLG-55（2026-12-28）：预设原子写单测（唯一 tmp + fsync + 失败不覆盖）。
add_executable(test_preset_io
    "${API}/plugins/tests/preset_io_test.cpp"
)
target_include_directories(test_preset_io PRIVATE "${API}")
target_compile_options(test_preset_io PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET test_preset_io PROPERTY CXX_STANDARD 20)
set_property(TARGET test_preset_io PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
add_test(NAME preset_io_atomic COMMAND test_preset_io)
set_tests_properties(preset_io_atomic PROPERTIES TIMEOUT 15)

# PLG-24/63/74 钉子（与 Linux 同源）：delay 0 历史、JSON UTF-8、Sleep/线程 id/UTF。
add_executable(test_plugin_util_nails
    "${API}/plugins/tests/plugin_util_nails.cpp"
    "${API}/plugins/driver/plugin_json.cpp"
)
target_include_directories(test_plugin_util_nails PRIVATE
    "${API}"
    "${API}/plugins/api"
    "${API}/plugins/driver"
    "${API}/plugins/platform/win32"
    "${PLUGIN_API}"
)
target_compile_options(test_plugin_util_nails PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET test_plugin_util_nails PROPERTY CXX_STANDARD 20)
set_property(TARGET test_plugin_util_nails PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
add_test(NAME plugin_util_nails COMMAND test_plugin_util_nails)
set_tests_properties(plugin_util_nails PROPERTIES TIMEOUT 15)

# PLG-77（2026-12-28）：传输时间轴诚实口径单测（三格式 flags + VST2 samplePos 推进）。
add_executable(test_plugin_transport_clock
    "${API}/plugins/tests/plugin_transport_clock_test.cpp"
)
target_include_directories(test_plugin_transport_clock PRIVATE "${API}")
target_compile_options(test_plugin_transport_clock PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET test_plugin_transport_clock PROPERTY CXX_STANDARD 20)
set_property(TARGET test_plugin_transport_clock PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
add_test(NAME plugin_transport_clock COMMAND test_plugin_transport_clock)
set_tests_properties(plugin_transport_clock PROPERTIES TIMEOUT 15)

# B3 验收（2026-10-24）：RT 异常滞留时卸载必须隔离实例而不是硬清零后销毁。
# 假实例 process() 阻塞注入"插件死锁在音频线程内"，断言 dtor 未跑、
# 实例方法未被调用、计数清零且不下溢、槽可复用（smoke_plugin_quarantine.py）。
add_executable(test_host_quarantine
    "${API}/plugins/tests/plugin_host_quarantine.cpp"
    ${AURADSP_PLUGIN_HOST_SOURCES}
)
target_include_directories(test_host_quarantine PRIVATE
    "${API}"
    "${API}/plugins/api"
    "${API}/plugins/driver"
    "${API}/plugins/platform/win32"
    "${PLUGIN_API}"
)
target_compile_definitions(test_host_quarantine PRIVATE NDEBUG _CRT_SECURE_NO_WARNINGS AURADSP_HOST_INPROC=1)
target_compile_options(test_host_quarantine PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET test_host_quarantine PROPERTY CXX_STANDARD 20)
set_property(TARGET test_host_quarantine PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(test_host_quarantine PRIVATE auradsp_engine auradsp_wincompat version)
endif()  # AURADSP_ENABLE_PLUGINS

# F1 验收（2026-10-24）：插件依赖 DLL 搜索目录通用化 + cookie 回收
# （不依赖任何真插件，用临时目录树验证登记/幂等/引用计数/回收/环境变量）。
add_executable(test_dll_dirs
    "${API}/plugins/tests/test_dll_dirs.cpp"
    "${API}/plugins/platform/win32/win32_util.cpp"
)
target_include_directories(test_dll_dirs PRIVATE
    "${API}"
    "${API}/plugins/api"
    "${API}/plugins/driver"
    "${API}/plugins/platform/win32"
    "${PLUGIN_API}"
)
target_compile_definitions(test_dll_dirs PRIVATE NDEBUG _CRT_SECURE_NO_WARNINGS)
target_compile_options(test_dll_dirs PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET test_dll_dirs PROPERTY CXX_STANDARD 20)
set_property(TARGET test_dll_dirs PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
# R1：win32_util.h 头内用 <filesystem> → 同样需要 Win7 CreateFile2 回退。
target_link_libraries(test_dll_dirs PRIVATE auradsp_wincompat version shell32 ole32 user32)

# T12（2026-12-17，owner 裁定 A）：可自足的 Windows C++ 测试进 ctest。
# - plugin_chain_consistency：缺 ConvologyXT 夹具返回 77 → CTest 记 SKIP；
# - plugin_host_quarantine：假实例自足；
# - plugin_dll_dirs：临时目录树自足。
# test_plugin_host_direct 硬编码真实商业插件，不进 CI（保留本地手动）。
if(AURADSP_ENABLE_PLUGINS)
    add_test(NAME plugin_chain_consistency COMMAND test_plugin_chain)
    set_tests_properties(plugin_chain_consistency PROPERTIES
        SKIP_RETURN_CODE 77 TIMEOUT 60)
    add_test(NAME plugin_host_quarantine COMMAND test_host_quarantine)
    set_tests_properties(plugin_host_quarantine PROPERTIES TIMEOUT 60)
endif()
add_test(NAME plugin_dll_dirs COMMAND test_dll_dirs)
set_tests_properties(plugin_dll_dirs PROPERTIES TIMEOUT 60)
