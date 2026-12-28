cmake_minimum_required(VERSION 3.20)
project(auravm_drivers LANGUAGES C CXX)

# APO-only 构建（2026-11-10 立项 P2）：只建 03_system_apo 家族，
# 跳过需要 Steinberg ASIO SDK 的 04/桥/VAIO 段——供无 SDK 的 CI
# 给 AuraApo/apo_config 与 APO 冒烟宿主做编译（及运行）覆盖；
# 本机全量构建默认 OFF，行为不变。
option(AURADSP_DRIVERS_APO_ONLY "Build only the System APO family (no ASIO SDK needed)" OFF)

# M3（2026-10-29）：产物路径保持 out/<Config>/（verify_dll_copies.py、Flutter runner
# 同步与桥 smoke 依赖它）；构建中间文件由根工程统一到 build/<platform>/<arch>/。
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out")
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out")
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out")

# 独立于引擎构建（解耦铁律）；用户态只需要 Windows SDK。
set(VMCLIENT "${CMAKE_CURRENT_SOURCE_DIR}/02_voicemeeter_client")
set(APO "${CMAKE_CURRENT_SOURCE_DIR}/03_system_apo")
# 常驻桥统一收敛到 bridge/（不编号）：vm_bridge / asio_bridge ……
# 02/03/04 是传输/宿主实现，桥只是薄 FFI 适配层，单列编号会造成"有的单出、有的集成"的混乱。
set(BRIDGEDIR "${CMAKE_CURRENT_SOURCE_DIR}/bridge")
set(BRIDGECOMMON "${BRIDGEDIR}/common")
set(VMBRIDGE "${BRIDGEDIR}/vm_bridge")
set(ASIOBRIDGE "${BRIDGEDIR}/asio_bridge")
set(VAIOBRIDGE "${BRIDGEDIR}/vaio_bridge")

if(NOT AURADSP_DRIVERS_APO_ONLY)
# ---- 04 ASIO 宿主（Steinberg ASIO SDK 2.3.4，GPLv3 路线）----
# SDK 为外部工具链（同 NDK/Flutter SDK 铁律）：不 vendor、按路径引用。
# 本机默认路径见 04_asio_client/README.md；换机/升级改这个 cache 变量即可。
set(ASIO_SDK_ROOT "$ENV{ASIO_SDK_ROOT}"
    CACHE PATH "Steinberg ASIO SDK 2.3.4 root (see 04_asio_client/README.md)")
if(NOT EXISTS "${ASIO_SDK_ROOT}/common/asio.h")
    message(FATAL_ERROR
        "ASIO SDK not found at ${ASIO_SDK_ROOT}\n"
        "下载 Steinberg ASIO SDK 2.3.x 解压后设置 -DASIO_SDK_ROOT=<路径>；"
        "许可与登记规则见 core/desktop/windows-drivers/04_asio_client/README.md")
endif()
set(ASIODIR "${CMAKE_CURRENT_SOURCE_DIR}/04_asio_client")
# Windows 宿主最小源集（asiodrvr.cpp 在 WINDOWS 下 #error do not use this；
# combase/register/dllentry 为驱动侧或 DLL 侧，宿主不需要——2026-10-14 实测）。
add_library(auraasio_host STATIC
    "${ASIODIR}/AsioHost.cpp"
    "${ASIO_SDK_ROOT}/common/asio.cpp"
    "${ASIO_SDK_ROOT}/host/asiodrivers.cpp"
    "${ASIO_SDK_ROOT}/host/pc/asiolist.cpp")
target_include_directories(auraasio_host PUBLIC
    "${ASIODIR}" "${ASIO_SDK_ROOT}/common" "${ASIO_SDK_ROOT}/host" "${ASIO_SDK_ROOT}/host/pc")
target_compile_options(auraasio_host PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auraasio_host PROPERTY CXX_STANDARD 20)
set_property(TARGET auraasio_host PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

add_executable(asio_probe "${ASIODIR}/asio_probe.cpp")
target_link_libraries(asio_probe PRIVATE auraasio_host ole32 version)

add_executable(asio_tone "${ASIODIR}/asio_tone.cpp")
target_link_libraries(asio_tone PRIVATE auraasio_host ole32 version)

foreach(tgt asio_probe asio_tone)
    target_compile_options(${tgt} PRIVATE /utf-8 /W1 /EHsc)
    set_property(TARGET ${tgt} PROPERTY CXX_STANDARD 20)
    set_property(TARGET ${tgt} PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
endforeach()

# ASIO-Client 常驻桥（Phase 2；app isolate 经 FFI 调用，镜像 VmBridge 契约）。
# 注意：这是 Client 线（打开第三方驱动）。Driver 线（自身作为驱动被 DAW 打开）
# 另行立项、单开目录，不进 bridge/（见 docs/20-执行双线规划）。
# 引擎 DLL 动态加载逻辑与测试注入复用 02 的 VmPumpCore.h（与 vm_bridge 同源，
# 不出现第二套搜索路径/第二套测试信号数学）；ASIO 传输面走 auraasio_host
#（宿主仍在 04_asio_client，桥只含 FFI 适配层）。
add_library(auraasio_bridge SHARED
    "${ASIOBRIDGE}/AsioBridge.cpp"
    "${ASIOBRIDGE}/AsioBridge.def"
)
target_include_directories(auraasio_bridge PRIVATE "${VMCLIENT}" "${ASIODIR}" "${ASIOBRIDGE}" "${BRIDGECOMMON}"
    "${CMAKE_CURRENT_SOURCE_DIR}/04_asio_driver"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
target_link_libraries(auraasio_bridge PRIVATE auraasio_host ole32 version)
target_compile_options(auraasio_bridge PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auraasio_bridge PROPERTY CXX_STANDARD 20)
set_property(TARGET auraasio_bridge PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

add_library(auravm STATIC
    "${VMCLIENT}/VmRemoteLoader.cpp"
    "${VMCLIENT}/VmAudioCallback.cpp"
)

target_include_directories(auravm PUBLIC "${VMCLIENT}" "${BRIDGECOMMON}"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
target_compile_options(auravm PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auravm PROPERTY CXX_STANDARD 20)
set_property(TARGET auravm PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

add_executable(vm_detect
    "${VMCLIENT}/vm_detect.cpp"
)
target_link_libraries(vm_detect PRIVATE auravm version)
target_compile_options(vm_detect PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET vm_detect PROPERTY CXX_STANDARD 20)
set_property(TARGET vm_detect PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

add_executable(vm_pump_test
    "${VMCLIENT}/vm_pump_test.cpp"
)
target_link_libraries(vm_pump_test PRIVATE auravm version)
target_compile_options(vm_pump_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET vm_pump_test PROPERTY CXX_STANDARD 20)
set_property(TARGET vm_pump_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

endif()  # AURADSP_DRIVERS_APO_ONLY（04/VM 段）

# Z17 组间并行验收：不链 auravm（不碰 02 冻结副本），直接包含共享头
# VmPumpCore.h 驱动 OnVbCallback 串/并行双路对账（smoke_vm_parallel.py）。
add_executable(vm_parallel_test
    "${VMBRIDGE}/vm_parallel_test.cpp"
)
target_include_directories(vm_parallel_test PRIVATE "${VMCLIENT}" "${BRIDGECOMMON}"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
target_link_libraries(vm_parallel_test PRIVATE version)
target_compile_options(vm_parallel_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET vm_parallel_test PROPERTY CXX_STANDARD 20)
set_property(TARGET vm_parallel_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# D2 验收：RtInBlockGuard（成对/嵌套）+ WaitRtDrained（立即/等待/超时/排空延迟）。
# 同样不链 auravm，只包含共享头 VmPumpCore.h；驱动无关，CI 可跑。
add_executable(rt_drain_test
    "${VMBRIDGE}/rt_drain_test.cpp"
)
target_include_directories(rt_drain_test PRIVATE "${VMCLIENT}" "${BRIDGECOMMON}"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
target_compile_options(rt_drain_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET rt_drain_test PROPERTY CXX_STANDARD 20)
set_property(TARGET rt_drain_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# P3 门禁：桥层静音门控状态机（三桥共用 bridge/common/SilenceGate.h）。
# 驱动无关（不链任何桥 DLL），CI 无 VM/ASIO/VAIO 也能跑。
add_executable(silence_gate_test
    "${BRIDGECOMMON}/silence_gate_test.cpp"
)
target_include_directories(silence_gate_test PRIVATE "${BRIDGECOMMON}")
target_compile_options(silence_gate_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET silence_gate_test PROPERTY CXX_STANDARD 20)
set_property(TARGET silence_gate_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# WIN-04（2026-12-28）：原生引擎调用 SEH 守卫单测（注入访问违例）。
add_executable(seh_engine_guard_test
    "${CMAKE_CURRENT_SOURCE_DIR}/common/seh_engine_guard_test.cpp"
)
target_include_directories(seh_engine_guard_test PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/common"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
target_compile_options(seh_engine_guard_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET seh_engine_guard_test PROPERTY CXX_STANDARD 20)
set_property(TARGET seh_engine_guard_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# S3-A1 门禁：原生桥控制锁（ab_start/ab_stop/set_param/set_param_str/bypass/
# get_param 串行化，无重叠进入 legacy 实现、无死锁）。驱动无关。
add_executable(bridge_control_lock_test
    "${BRIDGECOMMON}/bridge_control_lock_test.cpp"
)
target_include_directories(bridge_control_lock_test PRIVATE "${BRIDGECOMMON}")
target_compile_options(bridge_control_lock_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET bridge_control_lock_test PROPERTY CXX_STANDARD 20)
set_property(TARGET bridge_control_lock_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# WIN-59（2026-12-28）：ASIO STA 控制队列有界等待单测（不依赖 ASIO SDK）。
add_executable(asio_control_queue_test
    "${ASIOBRIDGE}/asio_control_queue_test.cpp"
)
target_include_directories(asio_control_queue_test PRIVATE "${ASIOBRIDGE}")
target_compile_options(asio_control_queue_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET asio_control_queue_test PROPERTY CXX_STANDARD 20)
set_property(TARGET asio_control_queue_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")



add_library(auraapo_inspect STATIC
    "${APO}/ApoInspector.cpp"
)
target_include_directories(auraapo_inspect PUBLIC "${APO}")
target_compile_options(auraapo_inspect PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auraapo_inspect PROPERTY CXX_STANDARD 20)
set_property(TARGET auraapo_inspect PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

add_executable(apo_inspect
    "${APO}/apo_inspect.cpp"
)
# MMDevice/PropertyStore/COM 在 ole32。
target_link_libraries(apo_inspect PRIVATE auraapo_inspect ole32 version)
target_compile_options(apo_inspect PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET apo_inspect PROPERTY CXX_STANDARD 20)
set_property(TARGET apo_inspect PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# APO 挂载管理 CLI（apo_config.py 的原生移植，2026-11-09 §2.3 方案 A）：
# 注册表操作在 advapi32，提权/管理员判定在 shell32；端点枚举复用
# auraapo_inspect。随安装包 driver/ 分发，替代 python 运行时依赖。
# 本 exe 为唯一实现（全面复审 S6 / APO-13：原生化前的 apo_config.py
# 已删，App 只定位 apo_config.exe，勿再新增 Python 平行实现）。
add_executable(apo_config
    "${APO}/apo_config.cpp"
)
target_link_libraries(apo_config PRIVATE auraapo_inspect ole32 version advapi32 shell32)
target_compile_options(apo_config PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET apo_config PROPERTY CXX_STANDARD 20)
set_property(TARGET apo_config PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# 安装计划矩阵单测（计划书 Part II W1）：apo_install_plan.h 纯
# 逻辑（模式 × --only × 方向 × OS → 写/清理集合），无 Win32 链接。
add_executable(apo_plan_test
    "${APO}/apo_plan_test.cpp"
)
target_compile_options(apo_plan_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET apo_plan_test PROPERTY CXX_STANDARD 20)
set_property(TARGET apo_plan_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

add_executable(apo_selftest
    "${APO}/apo_selftest.cpp"
)

# APO 真处理端到端冒烟宿主（2026-11-10 立项 P4）：进程内 COM
# 直驱 CAuraApo，断言参数通道→worker→引擎真处理全链（见源头
# 注）。需要 auradsp_engine_apo.dll 与 AuraApo.dll 同目录
# （CI J5b 经 J5 artifact 注入；本机由 sync/手动放置）。
add_executable(apo_engine_test
    "${APO}/apo_engine_test.cpp"
)

# Part I Q2 冒烟资产：最小 CLAP 增益插件（与 Linux 门禁共用
# test/smoke/probe_gain.c），供 apo_engine_test 插件段经插件块
# 加载；产物须带 .clap 后缀（CLAP 驱动按扩展名识别）、与
# apo_engine_test 同目录（out/<Config>）。
add_library(apo_probe_gain MODULE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/smoke/probe_gain.c"
)
target_include_directories(apo_probe_gain PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../vendor/plugin-api")
# /utf-8 必备（BUILD-1）：探针源码含 UTF-8 中文注释且无 BOM，缺此旗标时
# MSVC 按系统码页（GBK）误读，LF 检出下会吞掉 #include 行致 CLAP 类型全灭；
# 本文件其余目标均带 /utf-8，此前仅探针遗漏，CRLF 工作副本偶然掩盖。
target_compile_options(apo_probe_gain PRIVATE /std:c11 /utf-8)
set_target_properties(apo_probe_gain PROPERTIES
    OUTPUT_NAME "probe_gain" SUFFIX ".clap" PREFIX ""
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out")
# Part I Q4：崩溃探针（process 内空写 AV）——与 probe_gain 同
# 供货方式，验逐槽 SEH 闩锁 + 邻槽续处理 + 整机不透传。
add_library(apo_probe_crash MODULE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../test/smoke/probe_crash.c"
)
target_include_directories(apo_probe_crash PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../vendor/plugin-api")
target_compile_options(apo_probe_crash PRIVATE /std:c11 /utf-8)
set_target_properties(apo_probe_crash PROPERTIES
    OUTPUT_NAME "probe_crash" SUFFIX ".clap" PREFIX ""
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out")
target_link_libraries(apo_engine_test PRIVATE ole32 audiomediatypecrt advapi32)
# The executable is test-only too: it drives both the production DLL and the
# explicitly trusted fixture DLL. Production AuraApo never receives this macro.
target_compile_definitions(apo_engine_test PRIVATE
    AURADSP_APO_PLUGIN_TRUSTED_TEST_ONLY=1)
target_compile_options(apo_engine_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET apo_engine_test PROPERTY CXX_STANDARD 20)
set_property(TARGET apo_engine_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(apo_selftest PRIVATE ole32 audiomediatypecrt)
target_compile_options(apo_selftest PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET apo_selftest PROPERTY CXX_STANDARD 20)
set_property(TARGET apo_selftest PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

add_executable(tone_play
    "${APO}/tone_play.cpp"
)
target_link_libraries(tone_play PRIVATE ole32)
target_compile_options(tone_play PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET tone_play PROPERTY CXX_STANDARD 20)
set_property(TARGET tone_play PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

add_executable(set_default_endpoint
    "${APO}/set_default_endpoint.cpp"
)
target_link_libraries(set_default_endpoint PRIVATE ole32)
target_compile_options(set_default_endpoint PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET set_default_endpoint PROPERTY CXX_STANDARD 20)
set_property(TARGET set_default_endpoint PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# 自研 APO（CBaseAudioProcessingObject 基类在 audiobaseprocessingobject.lib；
# RegisterAPO 在 audioeng.lib；ConvertStringSecurityDescriptor 在 advapi32）。
add_library(AuraApo SHARED
    "${APO}/AuraApo.cpp"
    "${APO}/ApoEngineHost.cpp"
    "${APO}/ApoClassFactory.cpp"
    "${APO}/AuraApoMain.cpp"
    "${APO}/AuraApo.def"
)
target_include_directories(AuraApo PRIVATE "${APO}"
    # ApoEngineHost 仅借 auradsp_engine.h 的 ABI 类型/签名（符号
    # 运行期解析，不静态链接引擎——解耦铁律不变）。
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
# /guard:cf 必需：audiodg 全 CFG instrumented，无 CFG 位图的 APO 会在首个
# 被保护的虚调用点 fail-fast（0xC0000409/0xA，2026-10-14 dump 定罪）。
target_compile_options(AuraApo PRIVATE /utf-8 /W1 /EHsc /guard:cf)
target_link_options(AuraApo PRIVATE /guard:cf)
# advapi32 延迟加载：APO 住 audiodg，加载期绝不解析非预载依赖，
# 避免 loader-order 牵连 apphelp 初始化链（2026-10-14 验证方向）。
target_link_options(AuraApo PRIVATE "/DELAYLOAD:advapi32.dll")
set_property(TARGET AuraApo PROPERTY CXX_STANDARD 20)
# 静态 CRT（/MT）：APO 住在 audiodg 里，绝不可首次拉入 System32 版
# VCRUNTIME/MSVCP140（曾致 loader-log 路径崩，2026-10-14 定罪方向）。
# 其它工具目标保持 /MD 不动。
set_property(TARGET AuraApo PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")
target_link_libraries(AuraApo PRIVATE
    audiobaseprocessingobject ole32 advapi32 uuid version audioeng
    audiomediatypecrt legacy_stdio_definitions delayimp)

# Test-only host for the controlled gain/crash fixtures. Keeping this as a
# separate DLL is load-bearing: apo_engine_test.exe does not compile
# ApoEngineHost.cpp, so defining the macro on the executable alone would leave
# the production DLL unchanged and could not test the trusted loading path.
add_library(AuraApoTrustedTest SHARED EXCLUDE_FROM_ALL
    "${APO}/AuraApo.cpp"
    "${APO}/ApoEngineHost.cpp"
    "${APO}/ApoClassFactory.cpp"
    "${APO}/AuraApoMain.cpp"
    "${APO}/AuraApo.def"
)
target_compile_definitions(AuraApoTrustedTest PRIVATE
    AURADSP_APO_PLUGIN_TRUSTED_TEST_ONLY=1)
target_include_directories(AuraApoTrustedTest PRIVATE "${APO}"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
target_compile_options(AuraApoTrustedTest PRIVATE /utf-8 /W1 /EHsc /guard:cf)
target_link_options(AuraApoTrustedTest PRIVATE /guard:cf
    "/DELAYLOAD:advapi32.dll")
set_property(TARGET AuraApoTrustedTest PROPERTY CXX_STANDARD 20)
set_property(TARGET AuraApoTrustedTest PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")
target_link_libraries(AuraApoTrustedTest PRIVATE
    audiobaseprocessingobject ole32 advapi32 uuid version audioeng
    audiomediatypecrt legacy_stdio_definitions delayimp)
add_dependencies(apo_engine_test
    AuraApoTrustedTest apo_probe_gain apo_probe_crash)


add_executable(classfact_probe
    "${APO}/classfact_probe.cpp"
)
target_link_libraries(classfact_probe PRIVATE ole32)
target_compile_options(classfact_probe PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET classfact_probe PROPERTY CXX_STANDARD 20)
set_property(TARGET classfact_probe PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")


add_executable(auditses_probe
    "${APO}/auditses_probe.cpp"
)
target_link_libraries(auditses_probe PRIVATE ole32)
target_compile_options(auditses_probe PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auditses_probe PROPERTY CXX_STANDARD 20)
set_property(TARGET auditses_probe PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")


add_executable(audioclient_probe
    "${APO}/audioclient_probe.cpp"
)
target_link_libraries(audioclient_probe PRIVATE ole32)
target_compile_options(audioclient_probe PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET audioclient_probe PROPERTY CXX_STANDARD 20)
set_property(TARGET audioclient_probe PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")


add_executable(ases_probe
    "${APO}/ases_probe.cpp"
)
target_link_libraries(ases_probe PRIVATE ole32)
target_compile_options(ases_probe PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET ases_probe PROPERTY CXX_STANDARD 20)
set_property(TARGET ases_probe PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")


# 常驻 VB 桥（app isolate 经 FFI 调用；VmRemoteLoader 编进本 DLL，
# 复用 02 自省逻辑；泵回调核心走 VmPumpCore.h，与 vm_pump_test 同源）。
if(NOT AURADSP_DRIVERS_APO_ONLY)
add_library(auravm_bridge SHARED
    "${VMBRIDGE}/VmBridge.cpp"
    "${VMCLIENT}/VmRemoteLoader.cpp"
    "${VMBRIDGE}/VmBridge.def"
)
target_include_directories(auravm_bridge PRIVATE "${VMCLIENT}" "${VMBRIDGE}" "${BRIDGECOMMON}"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
target_compile_options(auravm_bridge PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auravm_bridge PROPERTY CXX_STANDARD 20)
set_property(TARGET auravm_bridge PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(auravm_bridge PRIVATE version)

# 常驻 AuraVAIO 桥（Mode 1 虚拟声卡模式；app isolate 经 FFI 调用）。
# 通过共享内存零拷贝连接 AuraVaioDriver 内核驱动，实时拉取音频进入 auradsp_engine，并输出到 WASAPI 物理设备。
add_library(auravaio_bridge SHARED
    "${VAIOBRIDGE}/VaioBridge.cpp"
    "${VAIOBRIDGE}/VaioFormatSync.cpp"
    "${VAIOBRIDGE}/VaioBridge.def"
)
target_include_directories(auravaio_bridge PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine"
    "${VMCLIENT}"
    "${CMAKE_CURRENT_SOURCE_DIR}/01_vaio_driver/src"
    "${CMAKE_CURRENT_SOURCE_DIR}/common"
    "${BRIDGECOMMON}"
    "${VAIOBRIDGE}"
)
target_compile_options(auravaio_bridge PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auravaio_bridge PROPERTY CXX_STANDARD 20)
set_property(TARGET auravaio_bridge PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(auravaio_bridge PRIVATE ole32 avrt version setupapi cfgmgr32)

# 第五十五轮：声道适配统一表数值单测（engine/chain/channel_map.h，
# 驱动无关）。位置映射 + 离散 gather/scatter + 矩阵下混全表；
# 前身为第五十四轮的 vaio_channel_map_test（随表收编改名扩容）。
add_executable(channel_map_test
    "${BRIDGECOMMON}/channel_map_test.cpp"
)
target_include_directories(channel_map_test PRIVATE "${BRIDGECOMMON}" "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine")
target_compile_options(channel_map_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET channel_map_test PROPERTY CXX_STANDARD 20)
set_property(TARGET channel_map_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# 多声道能力与扬声器向导端到端测试探针
# D3 验收：VAIO 泵的节拍等待（事件驱动 + 上界）。驱动无关，只包含共享头
# vaio_pump_wait.h，不链 auravaio_bridge —— CI 无虚拟声卡驱动也能跑。
add_executable(vaio_pump_wait_test
    "${VAIOBRIDGE}/vaio_pump_wait_test.cpp"
)
target_include_directories(vaio_pump_wait_test PRIVATE "${VAIOBRIDGE}")
target_compile_options(vaio_pump_wait_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET vaio_pump_wait_test PROPERTY CXX_STANDARD 20)
set_property(TARGET vaio_pump_wait_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# Deterministic host-only geometry regressions. The test includes the
# production bridge TU to exercise its real control helpers without a device.
add_executable(vaio_geometry_test
    "${VAIOBRIDGE}/vaio_geometry_test.cpp"
)
target_include_directories(vaio_geometry_test PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine"
    "${VMCLIENT}"
    "${CMAKE_CURRENT_SOURCE_DIR}/01_vaio_driver/src"
    "${CMAKE_CURRENT_SOURCE_DIR}/common"
    "${BRIDGECOMMON}"
    "${VAIOBRIDGE}"
)
target_compile_options(vaio_geometry_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET vaio_geometry_test PROPERTY CXX_STANDARD 20)
set_property(TARGET vaio_geometry_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(vaio_geometry_test PRIVATE ole32 avrt version setupapi cfgmgr32)
add_test(NAME vaio_geometry_test COMMAND vaio_geometry_test)

add_executable(vaio_multichannel_probe
    "${CMAKE_CURRENT_SOURCE_DIR}/tools/vaio_multichannel_probe.cpp"
)
target_link_libraries(vaio_multichannel_probe PRIVATE ole32 setupapi)
target_compile_options(vaio_multichannel_probe PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET vaio_multichannel_probe PROPERTY CXX_STANDARD 20)
set_property(TARGET vaio_multichannel_probe PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# ---- 04 ASIO 自研虚拟驱动（Driver 线）----
# 属性：COM In-Proc Server DLL (auraasio_driver.dll)
# 职责：实现 IASIO 接口，承载外部宿主（DAW）协商与双缓冲时钟泵，解耦零音效处理。
set(ASIODRVDIR "${CMAKE_CURRENT_SOURCE_DIR}/04_asio_driver")
add_library(auraasio_driver SHARED
    "${ASIODRVDIR}/AuraAsioDriver.cpp"
    "${ASIODRVDIR}/AuraAsioClassFactory.cpp"
    "${ASIODRVDIR}/AuraAsioWasapiSink.cpp"
    "${ASIODRVDIR}/AuraAsioDriverMain.cpp"
    "${ASIODRVDIR}/AuraAsioDriver.def"
)
target_include_directories(auraasio_driver PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../engine"
    "${ASIODRVDIR}"
    "${ASIO_SDK_ROOT}/common"
)
target_compile_options(auraasio_driver PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auraasio_driver PROPERTY CXX_STANDARD 20)
set_property(TARGET auraasio_driver PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(auraasio_driver PRIVATE ole32 advapi32 winmm avrt version)


# M3（2026-10-29）：桥的统一构建入口。三桥仍是各自独立的 DLL（Dart 按后端分别
# 加载，合并会破坏惰性加载与故障域隔离），这里只提供聚合 target，供根预设 /
# build_windows.ps1 一次构建（cmake --build --preset ... --target auradsp_bridges）。
add_custom_target(auradsp_bridges
    DEPENDS auravm_bridge auravaio_bridge auraasio_bridge)
endif()  # AURADSP_DRIVERS_APO_ONLY（桥/驱动段）
