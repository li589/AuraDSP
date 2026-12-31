cmake_minimum_required(VERSION 3.20)
project(auradsp_bridge_ci_check LANGUAGES C CXX)

# CI 专用检查工程（第五轮 S4）：GitHub runner 没有 Steinberg ASIO
# SDK，上层 CMakeLists 的全量配置在 SDK 缺失时 FATAL，桥家族在
# CI 里长期零编译覆盖。本工程只收不依赖 SDK 的 VAIO/VM 桥与其
# 等待原语测试，给桥侧改动以真实 MSVC 编译（及可跑测试）覆盖；
# 本机全量构建不走这里。
# RV27-D-01：两桥按上层 CMakeLists 同源同参建为真 SHARED DLL
# （源/包含/链接/运行库逐项镜像 auravaio_bridge/auravm_bridge），
# J5b 上传为 auradsp-bridge-windows、J6b 下载后
# bridge_plugin_worker_test 等桥用例真执行。ASIO 桥依赖 Steinberg
# SDK 仍只能本机验，其用例在 CI 明示 skip（见 _engine_lib.dart）。
set(ROOT "${CMAKE_CURRENT_SOURCE_DIR}/..")

add_library(auravaio_bridge SHARED
    "${ROOT}/bridge/vaio_bridge/VaioBridge.cpp"
    "${ROOT}/bridge/vaio_bridge/VaioFormatSync.cpp"
    "${ROOT}/bridge/vaio_bridge/VaioBridge.def")
target_include_directories(auravaio_bridge PRIVATE
    "${ROOT}/../../../engine"
    "${ROOT}/02_voicemeeter_client"
    "${ROOT}/01_vaio_driver/src"
    "${ROOT}/common"
    "${ROOT}/bridge/common"
    "${ROOT}/bridge/vaio_bridge")
target_compile_options(auravaio_bridge PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auravaio_bridge PROPERTY CXX_STANDARD 20)
set_property(TARGET auravaio_bridge PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(auravaio_bridge PRIVATE ole32 avrt version setupapi cfgmgr32 advapi32)

add_library(auravm_bridge SHARED
    "${ROOT}/bridge/vm_bridge/VmBridge.cpp"
    "${ROOT}/02_voicemeeter_client/VmRemoteLoader.cpp"
    "${ROOT}/bridge/vm_bridge/VmBridge.def")
target_include_directories(auravm_bridge PRIVATE
    "${ROOT}/02_voicemeeter_client"
    "${ROOT}/bridge/vm_bridge"
    "${ROOT}/bridge/common"
    "${ROOT}/../../../engine")
target_compile_options(auravm_bridge PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET auravm_bridge PROPERTY CXX_STANDARD 20)
set_property(TARGET auravm_bridge PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
target_link_libraries(auravm_bridge PRIVATE version)

add_executable(vaio_pump_wait_test "${ROOT}/bridge/vaio_bridge/vaio_pump_wait_test.cpp")
target_include_directories(vaio_pump_wait_test PRIVATE "${ROOT}/bridge/vaio_bridge")
target_compile_options(vaio_pump_wait_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET vaio_pump_wait_test PROPERTY CXX_STANDARD 20)

add_executable(asio_control_queue_test
    "${ROOT}/bridge/asio_bridge/asio_control_queue_test.cpp")
target_include_directories(asio_control_queue_test PRIVATE
    "${ROOT}/bridge/asio_bridge")
target_compile_options(asio_control_queue_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET asio_control_queue_test PROPERTY CXX_STANDARD 20)

add_executable(ring_cursor_test "ring_cursor_test.cpp")
target_include_directories(ring_cursor_test PRIVATE
    "${ROOT}/01_vaio_driver/src"
    "${ROOT}/common")
target_compile_options(ring_cursor_test PRIVATE /utf-8 /W1 /EHsc)
set_property(TARGET ring_cursor_test PROPERTY CXX_STANDARD 20)
