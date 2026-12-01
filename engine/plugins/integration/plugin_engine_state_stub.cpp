// plugin_engine_state_stub.cpp — NO_PLUGINS 配置的插件状态生命周期
// 桩（BUILD-2，2026-12-01），与 plugin_chain_adapter_stub.cpp /
// plugin_abi_stub.cpp 同属 CP-02 桩族。
//
// 背景：PluginEngineState 被 engine_internal.h 的 handle 按值内嵌，
// 凡 auradsp_create 的链接者都需要其 ctor/dtor；其析构又经
// unique_ptr 需要 PluginChainComponent 的 ctor/dtor。真实实现
// （plugin_engine_state.cpp + plugin_chain_component.cpp）在插件
// 源表里，NO_PLUGINS 的核心直链目标（如 dsp_boundary_test）链接
// 期缺这四个符号（2026-11-28 该测试注册进双平台 CMake 时引入，
// CI J2/J5 干净树实证）。
//
// 语义：NO_PLUGINS 配置下链组件永不被构造——构造点只在真实的
// adapter/host 代码里，该配置下全部被桩替代，故 state.chain 恒
// 为 nullptr，本文件的 defaulted 生命周期与真实实现行为等价。
// 若将来有人在桩配置下构造组件，prepare/process 等成员符号会
// 在链接期缺失——按构造失败关闭，不会静默跑偏。
//
// 生命周期闭包共三层：State 的析构经 unique_ptr 需要 Component
// 的析构，Component 的析构经 unique_ptr 需要 HostManager 的
// 析构；三者的真实定义分别在各自的插件层 TU 里。HostManager 的
// 成员（slot 数组/vector/mutex/thread/shared_ptr）析构全部可
// 内联展开，IPluginInstance 的虚析构在头文件内 = default，故
// 闭包到此终止——本文件补齐这三对 ctor/dtor 即完整。
#include "plugins/integration/plugin_engine_state.h"
#include "plugins/driver/plugin_chain_component.h"

namespace auradsp {

PluginEngineState::PluginEngineState() = default;
PluginEngineState::~PluginEngineState() = default;

PluginChainComponent::PluginChainComponent() = default;
PluginChainComponent::~PluginChainComponent() = default;

PluginHostManager::~PluginHostManager() = default;

} // namespace auradsp
