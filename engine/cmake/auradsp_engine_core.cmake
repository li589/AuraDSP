# engine/cmake/auradsp_engine_core.cmake — 跨平台引擎构建公共模块（Dir-P1 / B1-T2）
#
# 目的：收敛 Windows / Linux / Android 共用的 auradsp_core 源表过滤、核心头目录、
#       POSIX (GCC/Clang) C11/C++20 垫片与插件裁剪 stub 列表，避免各平台 CMake
#       重复复制一份。
#
# 约定：
#   - 核心头搜索路径只收 engine/、engine/chain/、engine/plugins/{api,driver}、
#     engine/legacy/、engine/legacy/jdsp/（可选追加 PLUGIN_API_DIR），严禁纳入
#     legacy/jdsp/Effects/eel2/ —— 该目录下的 dirent.h 是 Windows 桩，加入
#     include 路径会在 Linux/Android 下遮蔽系统 <dirent.h>。
#   - 严禁在本文件加入 platform/ 源（保持核心目标零 OS 适配源，适配文件只归
#     各自平台的 auradsp_engine 共享库目标）。

set(AURADSP_ENGINE_ROOT "${CMAKE_CURRENT_LIST_DIR}/..")

function(auradsp_collect_core_sources out_legacy out_cxx)
    cmake_parse_arguments(ARG "EXCLUDE_JAMESDSP_C" "" "" ${ARGN})
    include("${AURADSP_ENGINE_ROOT}/core_sources.cmake")
    set(_legacy "${AURADSP_CORE_LEGACY_C}")
    if(ARG_EXCLUDE_JAMESDSP_C)
        # Linux/Android App C ABI 目标排除 legacy/jamesdsp.c（Android 旧 AELI
        # 入口 + GCC constructor 双跑）；core_sources.cmake 已排除 eel2/cpthread.c。
        list(FILTER _legacy EXCLUDE REGEX "legacy/jamesdsp\\.c$")
    endif()
    set(${out_legacy} "${_legacy}" PARENT_SCOPE)
    set(${out_cxx} "${AURADSP_CORE_CXX_SOURCES}" PARENT_SCOPE)
endfunction()

function(auradsp_add_core_include_dirs target engine_dir)
    cmake_parse_arguments(ARG "" "PLUGIN_API_DIR" "" ${ARGN})
    target_include_directories(${target} PUBLIC
        "${engine_dir}"
        "${engine_dir}/chain"
        "${engine_dir}/plugins/api"
        "${engine_dir}/plugins/driver"
        "${engine_dir}/legacy"
        "${engine_dir}/legacy/jdsp"
    )
    if(ARG_PLUGIN_API_DIR)
        target_include_directories(${target} PUBLIC "${ARG_PLUGIN_API_DIR}")
    endif()
endfunction()

function(auradsp_apply_posix_core_options target engine_dir)
    set_property(TARGET ${target} PROPERTY C_STANDARD 11)
    set_property(TARGET ${target} PROPERTY C_EXTENSIONS ON)
    set_property(TARGET ${target} PROPERTY CXX_STANDARD 20)
    set_property(TARGET ${target} PROPERTY POSITION_INDEPENDENT_CODE ON)
    target_compile_options(${target} PRIVATE
        $<$<COMPILE_LANGUAGE:C>:-include stdint.h>
        # legacy .c（TwoStageFFTConvolver / digitalFilters）含非 static C99
        # inline；在 Debug (-O0) 下需 GNU89 inline 语义发出外部定义，避免缺符号。
        $<$<COMPILE_LANGUAGE:C>:-fgnu89-inline>
        $<$<COMPILE_LANGUAGE:CXX>:-include ${engine_dir}/auradsp_gcc_shim.h>
    )
    # 冻结 legacy C 对现代 GCC>=14 与 Android NDK Clang 的严格Cdiag降级回警告。
    if(CMAKE_C_COMPILER_ID STREQUAL "GNU" AND
       CMAKE_C_COMPILER_VERSION VERSION_GREATER_EQUAL 14)
        target_compile_options(${target} PRIVATE
            $<$<COMPILE_LANGUAGE:C>:-Wno-error=incompatible-pointer-types>
            $<$<COMPILE_LANGUAGE:C>:-Wno-error=implicit-function-declaration>
            $<$<COMPILE_LANGUAGE:C>:-Wno-error=int-conversion>
            $<$<COMPILE_LANGUAGE:C>:-Wno-error=implicit-int>
            $<$<COMPILE_LANGUAGE:C>:-Wno-error=return-mismatch>
        )
    elseif(CMAKE_C_COMPILER_ID MATCHES "Clang")
        target_compile_options(${target} PRIVATE
            $<$<COMPILE_LANGUAGE:C>:-Wno-incompatible-function-pointer-types>
            $<$<COMPILE_LANGUAGE:C>:-Wno-incompatible-pointer-types>
            $<$<COMPILE_LANGUAGE:C>:-Wno-visibility>
            $<$<COMPILE_LANGUAGE:C>:-Wno-enum-conversion>
            $<$<COMPILE_LANGUAGE:C>:-Wno-implicit-int>
            $<$<COMPILE_LANGUAGE:C>:-Wno-implicit-function-declaration>
            $<$<COMPILE_LANGUAGE:C>:-Wno-int-conversion>
        )
    endif()
endfunction()

function(auradsp_get_plugin_stub_sources out_var engine_dir)
    set(${out_var}
        "${engine_dir}/plugins/integration/plugin_chain_adapter_stub.cpp"
        "${engine_dir}/plugins/integration/plugin_abi_stub.cpp"
        PARENT_SCOPE
    )
endfunction()
