// aurabridge_impl.h — 统一 `ab_*` 导出面的实现（P5；2026-10-30 清理后唯一导出面）。
//
// 三桥的公共导出语义本来就同构，P5 不再复制 13 份实现：每座桥 cpp 尾部只做
//     #define AB_LEGACY vb
//     #define AB_CAPS_JSON "{...}"
//     static int AbStartAdapt(...) { ... }   // start 的宿主参数映射
//     #include "aurabridge_impl.h"
// 旧前缀实现体（vb_*/asio_*/vaio_*）仍留在各桥 cpp 内，但已从 .def 下线、
// 不再对外导出；本文件是公共面唯一出口。新代码只允许调用 ab_*。
#pragma once

#ifndef AB_LEGACY
#error "aurabridge_impl.h 需要先 #define AB_LEGACY（vb/asio/vaio）"
#endif
#ifndef AB_CAPS_JSON
#error "aurabridge_impl.h 需要先 #define AB_CAPS_JSON"
#endif

#include "aurabridge.h"

#include <cstring>
#include <mutex>

#define AB_PASTE2(a, b) a##b
#define AB_PASTE(a, b) AB_PASTE2(a, b)
#define AB_OLD(name) AB_PASTE(AB_LEGACY, name)

// S3-A1：控制面 worker 与音频 isolate 的桥生命周期并发访问。
// 只串行化控制写操作与 start/stop；RT 回调与 status/viz_read 不取此锁，
// 避免控制调用（尤其 liveprog 编译）阻塞音频泵。
static std::mutex g_abControlMutex;

extern "C" {

unsigned ab_abi_version(void) { return AURABRIDGE_ABI; }

int ab_capabilities(char* out, int cap) {
    if (!out || cap <= 0) return -1;
    const char* s = AB_CAPS_JSON;
    const size_t n = std::strlen(s);
    if ((int)n >= cap) return -1;
    std::memcpy(out, s, n);
    out[n] = '\0';
    return (int)n;
}

int ab_detect(char* out, int cap) { return AB_OLD(_detect)(out, cap); }

int ab_start(const char* engine_dll, const char* params_json,
             const char* config_json) {
    std::lock_guard<std::mutex> lock(g_abControlMutex);
    return AbStartAdapt(engine_dll, params_json, config_json);
}

int ab_stop(void) {
    std::lock_guard<std::mutex> lock(g_abControlMutex);
    return AB_OLD(_stop)();
}

int ab_status(char* out, int cap) { return AB_OLD(_status)(out, cap); }

int ab_set_param(const char* id, int isFloat, const void* v4) {
    std::lock_guard<std::mutex> lock(g_abControlMutex);
    return AB_OLD(_set_param)(id, isFloat, v4);
}

int ab_set_param_str(const char* id, const char* utf8, int bytes) {
    std::lock_guard<std::mutex> lock(g_abControlMutex);
    return AB_OLD(_set_param_str)(id, utf8, bytes);
}

int ab_get_param(const char* id, int isFloat, void* out4) {
    std::lock_guard<std::mutex> lock(g_abControlMutex);
    return AB_OLD(_get_param)(id, isFloat, out4);
}

int ab_get_param_str(const char* id, char* out, int cap) {
    std::lock_guard<std::mutex> lock(g_abControlMutex);
    return AB_OLD(_get_param_str)(id, out, cap);
}

int ab_viz_read(void* out1600, int count) {
    return AB_OLD(_viz_read)(out1600, count);
}

// 处理后 PCM 抽头：ASIO 透传引擎 auradsp_pcm_read；VM/VAIO 的引擎在
// App 自身进程（App 直读句柄），桥侧实现为诚实返回 0。
int ab_pcm_read(void* out, int frames) {
    return AB_OLD(_pcm_read)(out, frames);
}

int ab_bypass(int on) {
    std::lock_guard<std::mutex> lock(g_abControlMutex);
    return AB_OLD(_bypass)(on);
}

int ab_test_start(int kind, const float* pcm, int frames, int ch, int rate) {
    return AB_OLD(_test_start)(kind, pcm, frames, ch, rate);
}

int ab_test_stop(void) { return AB_OLD(_test_stop)(); }

}  // extern "C"
