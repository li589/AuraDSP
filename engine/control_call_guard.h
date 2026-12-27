// control_call_guard.h — 控制调用在途守卫（M14 / RV27-B-01）。
//
// 全部带句柄的控制面导出（auradsp_engine.cpp 的参数/几何/viz 面、
// plugin_abi.cpp 的 auradsp_plugin_*、spatial_hrtf_import.cpp 的
// auradsp_hrtf_*）入口统一套本守卫：先计数（ctrl_in_flight+1）再复检
// destroying。destroy 置 destroying 后等待计数归零才释放句柄，因此
// 已进入（含正等待 ctrl_mutex / 插件长调用）的调用不会被 delete 抢先；
// destroy 开始后新到的调用 ok()==false，调用方按各自空句柄默认值返回。
// Dekker 序：计数与 destroying 读写均为 seq_cst，两侧必有一方看见对方。
//
// RT 面（process/process_geometry）不走本守卫——它有自己的
// rt_in_flight 排空（ENG-10）。无句柄纯函数（probe/remap/decode/
// editor 名单/version/abi）不触碰句柄，无需守卫；plugin_abi_stub 的
// 占位实现从不解引用句柄，同样不套。
#pragma once

#include "auradsp_engine.h"

struct ControlCallGuard {
    auradsp_handle h;
    bool entered = false;

    explicit ControlCallGuard(auradsp_handle handle);
    ~ControlCallGuard();

    ControlCallGuard(const ControlCallGuard&) = delete;
    ControlCallGuard& operator=(const ControlCallGuard&) = delete;

    bool ok() const { return entered; }
};
