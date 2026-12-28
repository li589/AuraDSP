cmake_minimum_required(VERSION 3.20)
project(auradsp_engine_linux LANGUAGES C CXX)

# ============================================================================
# AuraDSP 引擎 Linux 构建目标（S2，2026-11-01）
#
# 与 core/desktop/windows/CMakeLists.txt 对称：同一份可移植核心源表
# （engine/core_sources.cmake，CP-27 唯一真相）+ 本平台适配层。两个子工程
# 均可单独 `cmake -S <dir> -B <dir>/out` 配置，也可经根工程统一入口构建。
#
# 产物：out/<BuildType>/libauradsp_engine.so（与 Windows 的 out/<Config>/
# 布局对称；<BuildType> 单配置生成器取 CMAKE_BUILD_TYPE，缺省 Release）。
# 构建中间文件由根工程统一到 build/linux/x64（preset linux-x64）。
#
# 与 Windows 目标的刻意差异（全部来自《Linux适配方案-2026-11-01》取证）：
#   - 插件子系统（二期阶段一更新）：一期 D-7 按 CP-24 先行关闭；
#     《Linux插件宿主实施方案-2026-11-02》立项后已转正，启用路径见
#     下方 AURADSP_ENABLE_PLUGINS 块。关掉仍编 stub 且 C ABI 导出集
#     不变（实测 56 符号全等）。
#   - legacy 源表排除 jamesdsp.c（E4）：其 GCC constructor/destructor 会与
#     auradsp_engine.cpp 的 global_init()/有意不调 Deallocation 策略双跑；
#     它只是 Android effects HAL 入口，桌面引擎不需要。
#   - 导出控制用 version script（E2）：engine/auradsp_engine.map 由 .def
#     同源生成（tools/gates/gen_engine_map.py），其 local:* 条目使 .so 动态
#     导出集 == .def 的 56 符号。注意不叠加 -fvisibility=hidden：本仓 ABI
#     头没有 visibility 宏，hidden 会把 56 个 ABI 符号一并隐藏（S2 实测
#     导出归零），version script 单独即可完成导出集收口。
#   - stdint 垫片（E3）：C 源 -include stdint.h；C++ 源 -include
#     engine/auradsp_gcc_shim.h（与 MSVC 的 /FI auradsp_msvc_shim.h 对称，
#     另解 legacy min/max 宏与 extern "C" 内包含模板头两处 GCC 严格性）。
# ============================================================================

if(NOT CMAKE_SYSTEM_NAME STREQUAL "Linux")
    message(FATAL_ERROR "core/desktop/linux 仅用于 Linux 构建。")
endif()

# 单配置生成器（Ninja/Make）缺省 Release：与 Windows Release 成品对齐；
# -O0 会让 legacy 的 C99 inline 产生未定义符号（实测 task_start* 等），
# 且 Release 才是符号/性能验收口径。显式 -DCMAKE_BUILD_TYPE 优先。
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Release" CACHE STRING "Build type" FORCE)
endif()

# 插件子系统（《Linux插件宿主实施方案-2026-11-02》阶段一）：默认
# ON，进程内宿主——platform/posix 对应物 + driver/formats/integration
# 真实源表；OFF 编 stub（裁剪）。产物目录按开关分离（out / out-
# noplugins，与 Windows 同口径）：core 的 NO_PLUGINS 视图须与链接进
# 同一 .so 的源一致，独立目录防增量构建混杂。
option(AURADSP_ENABLE_PLUGINS "Build VST3/CLAP plugin hosting subsystem" ON)
# 进程外宿主（与 Windows 同名同义）：ON 时引擎编入远程客户端/代理
# （platform/posix/host），运行时经 AURA_PLUGIN_HOST_MODE=process
# 启用 plugin_host_x64 隔离宿主，未启用时同进程内直通（manager 的
# remoteMode 运行时分派，两路俱在）；OFF 时引擎定义 HOST_INPROC
# 恒进程内（裁剪构建）。宿主可执行体随 ON 一并产出。
option(AURADSP_PLUGIN_HOST_REMOTE "Build out-of-process plugin host (plugin_host_x64)" ON)
# B-1 调试日志（与 Windows 同名同义，2026-11-08 审计补接线）：宿主 [DBG
# 诊断默认编译期剥离；-DAURADSP_DBG_LOG=ON 重建可恢复输出（stderr 通道，
# 运行期再受环境变量 AURADSP_LOG=0|1|2 控制）。引擎与两个宿主目标统一
# 接线——默认远程模式下出事的往往是宿主进程，它也必须有日志。
option(AURADSP_DBG_LOG "Emit host [DBG diagnostics to stderr (OFF in default builds)" OFF)
if(AURADSP_ENABLE_PLUGINS)
    set(AURADSP_OUT_DIR_NAME "out")
else()
    set(AURADSP_OUT_DIR_NAME "out-noplugins")
endif()

# 产物路径：与 Windows 对称的 out/<Config>/，落在子工程目录内（根工程
# 统一入口构建时亦然，Flutter 同步与历史 smoke 的路径依赖由此保持）。
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/${AURADSP_OUT_DIR_NAME}/${CMAKE_BUILD_TYPE}")
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/${AURADSP_OUT_DIR_NAME}/${CMAKE_BUILD_TYPE}")
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/${AURADSP_OUT_DIR_NAME}/${CMAKE_BUILD_TYPE}")

set(PLUGIN_API "${CMAKE_CURRENT_SOURCE_DIR}/../../../vendor/plugin-api")
set(API        "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
set(LEGACY     "${API}/legacy")

# CP-27 / Dir-P1：可移植核心源表与 POSIX 核心编译配置（Win/Linux/Android 共用模块）。
include("${API}/cmake/auradsp_engine_core.cmake")

# E4：Linux 源表排除 jamesdsp.c（Android HAL 入口 + GCC constructor 双跑，
# 见文件头）。eel2/cpthread.c 的排除已在 core_sources.cmake 内完成。
auradsp_collect_core_sources(AURADSP_CORE_LEGACY_C AURADSP_CORE_CXX_SOURCES EXCLUDE_JAMESDSP_C)

# 注意：core 在 Linux 必须用 OBJECT 而非 STATIC——MSVC 靠 .def 的导出清单
# 强制抽取静态库成员，ELF 的 version script 没有这个作用，STATIC 归档成员
# 会因无人引用而不被抽取、产出空 .so（S2 首测实测导出 0 个）。这与 Windows
# 侧 auradsp_wincompat 用 OBJECT 库的理由相同（见 windows/CMakeLists.txt）。
add_library(auradsp_core OBJECT
    ${AURADSP_CORE_LEGACY_C}
    ${AURADSP_CORE_CXX_SOURCES}
)
auradsp_add_core_include_dirs(auradsp_core "${API}" PLUGIN_API_DIR "${PLUGIN_API}")
# C：gnu11（保住 legacy 的 GNU 扩展）+ -include stdint.h 解 E3。
# C++：c++20 + gcc shim 前置 + -fPIC + 现代 GCC/Clang legacy 诊断降级。
auradsp_apply_posix_core_options(auradsp_core "${API}")
set_source_files_properties(${AURADSP_CORE_LEGACY_C} PROPERTIES LANGUAGE C)
if(NOT AURADSP_ENABLE_PLUGINS)
    # 与 Windows 裁剪构建同义：core 内的 handle 定义必须与引擎使用同一
    # AURADSP_NO_PLUGINS 视图（CP-02）。
    target_compile_definitions(auradsp_core PRIVATE AURADSP_NO_PLUGINS=1)
endif()

find_package(Threads REQUIRED)

# 引擎 .so：核心 + Linux 平台适配（M1/M2 唯一 OS 落点）+ 插件层。
if(AURADSP_ENABLE_PLUGINS)
    # 插件层真实源表（与 Windows 工程同集，去平台专属文件）：
    # driver 全集 + formats 全集 + integration 真实实现；平台层用
    # platform/posix 对应物（include 路径二选一，源码以裸名取
    # win32_util.h / module_pump.h）。
    set(AURADSP_PLUGIN_SOURCES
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
        # VST2（2026-11-04 Linux 跟进）：驱动/实例/元数据，编译头是
        # vendor/plugin-api/vst2/vst.h（Xaymar 净室）；__cdecl 习语
        # 由 platform/posix/win32_compat.h 的空定义消解。
        "${API}/plugins/formats/vst2/vst2_driver.cpp"
        "${API}/plugins/formats/vst2/vst2_instance.cpp"
        "${API}/plugins/formats/vst2/vst2_metadata.cpp"
        "${API}/plugins/integration/plugin_host.cpp"
        "${API}/plugins/integration/plugin_engine_state.cpp"
        "${API}/plugins/integration/plugin_chain_adapter.cpp"
        "${API}/plugins/integration/plugin_abi.cpp"
        "${API}/plugins/platform/posix/plugin_util_posix.cpp"
        "${API}/plugins/platform/posix/plugin_gui_x11.cpp"
        # 注：vendor 的 Steinberg SDK 为单头 amalgamation
        # （<steinberg/vst3_static.h>），无 .cpp 实现单元，与
        # Windows 工程同口径不列 SDK 源。
    )
else()
    set(AURADSP_PLUGIN_SOURCES
        "${API}/plugins/integration/plugin_chain_adapter_stub.cpp"
        "${API}/plugins/integration/plugin_abi_stub.cpp"
    )
endif()
add_library(auradsp_engine SHARED
    # 平台实现归 engine、core 零 platform/ 源（平台隔离门 R6 的
    # 分层纪律，Windows 侧同式）；核心直链的测试目标自带实现
    # 副本（见 dsp_boundary_test）。
    "${API}/platform/linux/fs_linux.cpp"
    "${API}/platform/linux/env_linux.cpp"
    "${API}/platform/linux/log_linux.cpp"
    "${API}/platform/linux/module_linux.cpp"
    ${AURADSP_PLUGIN_SOURCES}
)
target_compile_options(auradsp_engine PRIVATE
    $<$<COMPILE_LANGUAGE:CXX>:-include ${API}/auradsp_gcc_shim.h>
)
if(AURADSP_DBG_LOG)
    target_compile_definitions(auradsp_engine PRIVATE AURADSP_DBG_LOG)
endif()
target_include_directories(auradsp_engine PRIVATE
    "${API}"
    "${API}/chain"
    "${API}/plugins/api"
)
if(AURADSP_ENABLE_PLUGINS)
    # 引擎目标 C++20（atomic::notify_all 等在插件层；探针实测）。
    set_property(TARGET auradsp_engine PROPERTY CXX_STANDARD 20)
    if(AURADSP_PLUGIN_HOST_REMOTE)
        # 远程模式：不定义 HOST_INPROC，manager 在运行时按
        # client.start()（环境变量 + 宿主在位）分派远程/进程内。
        target_sources(auradsp_engine PRIVATE
            "${API}/plugins/platform/posix/host/plugin_shared_region_posix.cpp"
            "${API}/plugins/platform/posix/host/plugin_host_client_posix.cpp"
            "${API}/plugins/platform/win32/host/process_plugin_proxy.cpp"
        )
    else()
        target_compile_definitions(auradsp_engine PRIVATE
            AURADSP_HOST_INPROC=1
        )
    endif()
    target_include_directories(auradsp_engine PRIVATE
        "${API}/plugins/driver"
        "${API}/plugins/platform/win32/host"
        "${API}/plugins/platform/posix"
        "${LEGACY}"
        "${LEGACY}/jdsp"
        "${PLUGIN_API}"
    )
endif()
# E2：version script 控导出集（由 .def 同源生成，gen_engine_map.py 守卫）。
target_link_options(auradsp_engine PRIVATE
    "LINKER:--version-script=${API}/auradsp_engine.map"
)
# VST2 净室头在头内定义两张已初始化的常量表（vst_host_supports /
# vst_effect_supports），多 TU 包含即多重定义：MSVC 链接器自行折叠，
# ELF ld 需显式允许。两份内容逐字节相同（同一头文件），取先者语义
# 精确；引擎代码不引用这两张表。（仅 PLUGINS 口味实际包含 VST2 源，
# 选项对裁剪口味无副作用。）
target_link_options(auradsp_engine PRIVATE
    "LINKER:--allow-multiple-definition"
)
set_property(TARGET auradsp_engine PROPERTY LINK_DEPENDS "${API}/auradsp_engine.map")
target_link_libraries(auradsp_engine PRIVATE
    auradsp_core
    Threads::Threads
    ${CMAKE_DL_LIBS}
    m
)

add_executable(geometry_atomic_test
    "${API}/tests/geometry_atomic_test.cpp"
)
target_include_directories(geometry_atomic_test PRIVATE "${API}")
target_link_libraries(geometry_atomic_test PRIVATE auradsp_engine ${CMAKE_DL_LIBS} Threads::Threads)
set_property(TARGET geometry_atomic_test PROPERTY CXX_STANDARD 20)
add_test(NAME geometry_atomic_test COMMAND geometry_atomic_test)

# Batch 1 E-02: same real-code native convolver regression as Windows.
add_executable(convolver_safety_test
    "${API}/tests/convolver_safety_test.c"
    "${LEGACY}/jdsp/Effects/eel2/numericSys/FFTConvolver.c"
    "${LEGACY}/jdsp/Effects/eel2/numericSys/codelet.c"
)
target_include_directories(convolver_safety_test PRIVATE
    "${LEGACY}/jdsp/Effects/eel2/numericSys"
)
target_compile_options(convolver_safety_test PRIVATE
    $<$<COMPILE_LANGUAGE:C>:-include stdint.h>
)
set_property(TARGET convolver_safety_test PROPERTY C_STANDARD 11)
set_property(TARGET convolver_safety_test PROPERTY C_EXTENSIONS ON)
target_link_libraries(convolver_safety_test PRIVATE m)
foreach(case_name uninitialized oversized invalid refresh normal)
    add_test(NAME convolver_safety_${case_name}
        COMMAND convolver_safety_test ${case_name})
endforeach()

# Unit tests only pull legacy C / standalone DSP objects; wrapping OBJECT core
# in a STATIC archive mirrors Windows selective archive linking without
# altering auradsp_engine's full OBJECT export closure or recompiling sources.
add_library(auradsp_core_static STATIC $<TARGET_OBJECTS:auradsp_core>)

# Batch 1 C-02: recursive legacy mutex and SetSampleRate/Free lifecycle.
add_executable(legacy_mutex_test "${API}/tests/legacy_mutex_test.c")
target_include_directories(legacy_mutex_test PRIVATE "${API}")
target_link_libraries(legacy_mutex_test PRIVATE auradsp_core_static Threads::Threads m)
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
target_compile_definitions(biquad_snapshot_test PRIVATE AURADSP_NO_PLUGINS=1)
target_compile_options(biquad_snapshot_test PRIVATE
    -include "${API}/auradsp_gcc_shim.h")
target_link_libraries(biquad_snapshot_test PRIVATE Threads::Threads)
set_property(TARGET biquad_snapshot_test PROPERTY CXX_STANDARD 20)
add_test(NAME biquad_snapshot_test COMMAND biquad_snapshot_test)
set_tests_properties(biquad_snapshot_test PROPERTIES TIMEOUT 10)

# Batch 1 C-06: EQ refresh must not free the active convolver or lose updates.
add_executable(multimodal_eq_concurrency_test
    "${API}/tests/multimodal_eq_concurrency_test.c")
target_include_directories(multimodal_eq_concurrency_test PRIVATE "${API}")
target_link_libraries(multimodal_eq_concurrency_test PRIVATE
    auradsp_core_static Threads::Threads m)
target_compile_options(multimodal_eq_concurrency_test PRIVATE
    $<$<COMPILE_LANGUAGE:C>:-include stdint.h>)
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
# RV18-ENG-15：与 Windows 同注册（POSIX 分支此前无 ctest 覆盖）。
add_test(NAME multimodal_eq_iir_set
    COMMAND multimodal_eq_concurrency_test race_iir_set)
set_tests_properties(multimodal_eq_frozen_update multimodal_eq_refresh_race
    multimodal_eq_iir_race multimodal_eq_iir_control multimodal_eq_iir_set
    PROPERTIES TIMEOUT 20)

# RV18-ENG-15：链序三集竞态与 Windows 同注册。
add_executable(chain_order_race_test "${API}/tests/chain_order_race_test.cpp")
target_include_directories(chain_order_race_test PRIVATE "${API}")
target_link_libraries(chain_order_race_test PRIVATE
    auradsp_core_static Threads::Threads m)
target_compile_options(chain_order_race_test PRIVATE
    -include "${API}/auradsp_gcc_shim.h")
set_property(TARGET chain_order_race_test PROPERTY CXX_STANDARD 20)
add_test(NAME chain_order_race COMMAND chain_order_race_test)
set_tests_properties(chain_order_race PROPERTIES TIMEOUT 20)

# Batch 2 H-06: probe the real discrete MC topology, not a hardcoded stereo chain.
add_executable(probe_topology_test "${API}/tests/probe_topology_test.cpp")
target_include_directories(probe_topology_test PRIVATE "${API}")
target_link_libraries(probe_topology_test PRIVATE auradsp_engine Threads::Threads ${CMAKE_DL_LIBS} m)
set_property(TARGET probe_topology_test PROPERTY CXX_STANDARD 20)
add_test(NAME probe_topology_test COMMAND probe_topology_test)
set_tests_properties(probe_topology_test PROPERTIES TIMEOUT 10)

# Batch 1 C-05/E-03: direct low-level DSP boundary calls. Reverb is compiled
# here because the test calls mc_reverb_process_mc directly.
# BUILD-2 视图对齐（2026-12-01）：本目标的 TU 与 auradsp_core 必须对
# engine_internal.h 的 handle 布局有一致视图——AURADSP_NO_PLUGINS 只在
# 插件关闭时与 core 同步定义（与 core 自身的条件同式）。此前无条件
# 定义：PLUGINS=ON 时测试 TU 看到的 handle 缺 plugin 成员、尺寸偏小，
# 其隐式 ctor COMDAT 被链接器选中后 create 不构造 plugin 状态，
# destroy 却按 core 视图析构该成员（读到垃圾指针）——Windows 干净
# 构建 conv_alloc_fail 在 auradsp_destroy 崩溃（0xC0000005），Linux
# 因新页清零侥幸无感。桩 TU 本身不依赖该宏。
add_executable(dsp_boundary_test
    "${API}/tests/dsp_boundary_test.cpp"
    "${API}/dsp/dsp_mc_reverb.cpp"
    "${API}/plugins/integration/plugin_chain_adapter_stub.cpp"
    # BUILD-2（2026-12-01）：handle 内嵌插件状态的生命周期桩，
    # 桩配置下组件永不构造，见该文件头注。
    "${API}/plugins/integration/plugin_engine_state_stub.cpp"
    # BUILD-2（2026-12-01）：核心对象引用的平台端口实现——分层
    # 纪律要求实现只归 engine 目标、core 保持零 platform/ 源，
    # 故核心直链的本目标自带一份实现副本（与 dsp_mc_reverb.cpp
    # 直编同例）。
    "${API}/platform/linux/fs_linux.cpp"
    "${API}/platform/linux/env_linux.cpp"
    "${API}/platform/linux/log_linux.cpp"
)
target_include_directories(dsp_boundary_test PRIVATE
    "${API}" "${API}/plugins/api" "${API}/plugins/driver")
target_link_libraries(dsp_boundary_test PRIVATE auradsp_core_static Threads::Threads m)
if(NOT AURADSP_ENABLE_PLUGINS)
    target_compile_definitions(dsp_boundary_test PRIVATE AURADSP_NO_PLUGINS=1)
endif()
target_compile_options(dsp_boundary_test PRIVATE
    -include "${API}/auradsp_gcc_shim.h")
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

# 进程外宿主 plugin_host_x64（双宿主架构，Linux 无扩展名）：与
# Windows 的 auradsp_plugin_host 目标对位——宿主自带一份插件层
# （driver/formats/posix 平台层，HOST_INPROC 语义），经 IPC 协议
# 与引擎协作；产物与引擎 .so 同目录（客户端 dladdr 定位）。
if(AURADSP_ENABLE_PLUGINS)
    set(AURADSP_LINUX_PLUGIN_HOST_COMMON_SOURCES
        "${API}/platform/linux/fs_linux.cpp"
        "${API}/platform/linux/env_linux.cpp"
        "${API}/platform/linux/log_linux.cpp"
        "${API}/platform/linux/module_linux.cpp"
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
        # VST2（2026-11-04 Linux 跟进）：驱动/实例/元数据，编译头是
        # vendor/plugin-api/vst2/vst.h（Xaymar 净室）；__cdecl 习语
        # 由 platform/posix/win32_compat.h 的空定义消解。
        "${API}/plugins/formats/vst2/vst2_driver.cpp"
        "${API}/plugins/formats/vst2/vst2_instance.cpp"
        "${API}/plugins/formats/vst2/vst2_metadata.cpp"
        "${API}/plugins/platform/posix/plugin_util_posix.cpp"
        "${API}/plugins/platform/posix/plugin_gui_x11.cpp"
    )

    add_executable(test_plugin_control_async
        "${API}/plugins/tests/plugin_control_async.cpp"
        ${AURADSP_LINUX_PLUGIN_HOST_COMMON_SOURCES}
    )
    set_property(TARGET test_plugin_control_async PROPERTY CXX_STANDARD 20)
    target_compile_definitions(test_plugin_control_async PRIVATE
        AURADSP_HOST_INPROC=1
    )
    target_compile_options(test_plugin_control_async PRIVATE
        $<$<COMPILE_LANGUAGE:CXX>:-include ${API}/auradsp_gcc_shim.h>
    )
    target_include_directories(test_plugin_control_async PRIVATE
        "${API}"
        "${API}/chain"
        "${API}/plugins/api"
        "${API}/plugins/driver"
        "${API}/plugins/platform/posix"
        "${LEGACY}"
        "${LEGACY}/jdsp"
        "${PLUGIN_API}"
    )
    target_link_options(test_plugin_control_async PRIVATE
        "LINKER:--allow-multiple-definition"
    )
    target_link_libraries(test_plugin_control_async PRIVATE
        auradsp_engine
        Threads::Threads
        ${CMAKE_DL_LIBS}
        m
    )
    foreach(case_name pump bypass status hint reuse fallback generation ready applied outcome interleaved
        interleaved_unload unload_lock unbypass reactivate_fail queue_stats process_bypass)
        add_test(NAME plugin_control_async_${case_name}
            COMMAND test_plugin_control_async ${case_name})
    endforeach()
    set_tests_properties(plugin_control_async_pump plugin_control_async_bypass plugin_control_async_status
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
    set_property(TARGET test_preset_io PROPERTY CXX_STANDARD 20)
    target_include_directories(test_preset_io PRIVATE "${API}")
    add_test(NAME preset_io_atomic COMMAND test_preset_io)
    set_tests_properties(preset_io_atomic PROPERTIES TIMEOUT 15)

    # PLG-24/63/74 钉子：delay 0 历史、JSON UTF-8 校验、POSIX Sleep/线程 id/UTF 严格。
    add_executable(test_plugin_util_nails
        "${API}/plugins/tests/plugin_util_nails.cpp"
        "${API}/plugins/driver/plugin_json.cpp"
    )
    set_property(TARGET test_plugin_util_nails PROPERTY CXX_STANDARD 20)
    target_compile_options(test_plugin_util_nails PRIVATE
        $<$<COMPILE_LANGUAGE:CXX>:-include ${API}/auradsp_gcc_shim.h>
    )
    target_include_directories(test_plugin_util_nails PRIVATE
        "${API}"
        "${API}/chain"
        "${API}/plugins/api"
        "${API}/plugins/driver"
        "${API}/plugins/platform/posix"
        "${LEGACY}"
        "${LEGACY}/jdsp"
        "${PLUGIN_API}"
    )
    target_link_libraries(test_plugin_util_nails PRIVATE Threads::Threads)
    add_test(NAME plugin_util_nails COMMAND test_plugin_util_nails)
    set_tests_properties(plugin_util_nails PROPERTIES TIMEOUT 15)
endif()

if(AURADSP_ENABLE_PLUGINS AND AURADSP_PLUGIN_HOST_REMOTE)
    set(AURADSP_HOST_SOURCES
        "${API}/plugins/platform/posix/host/plugin_host_main_posix.cpp"
        # R-07（2026-11-05）：命令循环与 Op 分发下沉到平台无关层，
        # POSIX 主程序只保留 socket/看门狗/唤醒等平台原语。
        "${API}/plugins/platform/host/plugin_host_command.cpp"
        "${API}/plugins/platform/posix/host/plugin_shared_region_posix.cpp"
        ${AURADSP_LINUX_PLUGIN_HOST_COMMON_SOURCES}
    )
    add_executable(plugin_host_x64 ${AURADSP_HOST_SOURCES})
    set_property(TARGET plugin_host_x64 PROPERTY CXX_STANDARD 20)
    target_compile_definitions(plugin_host_x64 PRIVATE
        AURADSP_HOST_INPROC=1
    )
    if(AURADSP_DBG_LOG)
        target_compile_definitions(plugin_host_x64 PRIVATE AURADSP_DBG_LOG)
    endif()
    target_compile_options(plugin_host_x64 PRIVATE
        $<$<COMPILE_LANGUAGE:CXX>:-include ${API}/auradsp_gcc_shim.h>
    )
    target_include_directories(plugin_host_x64 PRIVATE
        "${API}"
        "${API}/chain"
        "${API}/plugins/api"
        "${API}/plugins/driver"
        "${API}/plugins/platform/host"
        "${API}/plugins/platform/win32/host"
        "${API}/plugins/platform/posix"
        "${LEGACY}"
        "${LEGACY}/jdsp"
        "${PLUGIN_API}"
    )
    target_link_options(plugin_host_x64 PRIVATE
        "LINKER:--allow-multiple-definition"
    )
    target_link_libraries(plugin_host_x64 PRIVATE
        Threads::Threads
        ${CMAKE_DL_LIBS}
        m
    )

    # 32 位桥宿主 plugin_host_x86（双宿主架构阶段五）：同一份宿主
    # 源码以 -m32 独立构建，承载 32 位插件（路由见 manager 的
    # remoteClientFor）。需要 multilib 工具链（gcc-multilib /
    # g++-multilib），故默认 OFF，由 CI 或本机装齐后开启；缺
    # 宿主时 32 位插件按路由回落 x64 宿主（加载失败即现状行为）。
    option(AURADSP_BUILD_HOST_X86 "Build 32-bit bridge host (plugin_host_x86, needs multilib)" ON)
    if(AURADSP_BUILD_HOST_X86)
        add_executable(plugin_host_x86 ${AURADSP_HOST_SOURCES})
        set_property(TARGET plugin_host_x86 PROPERTY CXX_STANDARD 20)
        target_compile_definitions(plugin_host_x86 PRIVATE
            AURADSP_HOST_INPROC=1
        )
        if(AURADSP_DBG_LOG)
            target_compile_definitions(plugin_host_x86 PRIVATE AURADSP_DBG_LOG)
        endif()
        target_compile_options(plugin_host_x86 PRIVATE
            -m32
            $<$<COMPILE_LANGUAGE:CXX>:-include ${API}/auradsp_gcc_shim.h>
        )
        target_link_options(plugin_host_x86 PRIVATE -m32
            "LINKER:--allow-multiple-definition"
        )
        target_include_directories(plugin_host_x86 PRIVATE
            "${API}"
            "${API}/chain"
            "${API}/plugins/api"
            "${API}/plugins/driver"
            "${API}/plugins/platform/host"
            "${API}/plugins/platform/win32/host"
            "${API}/plugins/platform/posix"
            "${LEGACY}"
            "${LEGACY}/jdsp"
            "${PLUGIN_API}"
        )
        target_link_libraries(plugin_host_x86 PRIVATE
            Threads::Threads
            ${CMAKE_DL_LIBS}
            m
        )
    endif()
endif()
