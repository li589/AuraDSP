/* 平台端口 Android 实现：动态模块加载（B1-T1，2026-12-03）。
 * 控制线程专用（严禁进 RT 路径）：dlopen(RTLD_NOW | RTLD_LOCAL) / dlsym / dlclose，
 * 线程局部快照 dlerror()，语义与 module_linux.cpp 逐项对齐。
 * 说明：Android App 与 HAL 进程的 linker namespace 及 SELinux 约束决定实际可加载路径。 */
#include "platform/port/module.h"

#ifdef _WIN32
#error "module_android.cpp 仅用于非 Windows 构建"
#endif

#include <dlfcn.h>

#include <cerrno>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <vector>

namespace auradsp {
namespace platform {

namespace {

thread_local char g_err_text[320] = {};
thread_local unsigned long g_err_code = 0;

void snapshot_error() {
    const char* e = dlerror();
    if (e) {
        snprintf(g_err_text, sizeof(g_err_text), "%s", e);
        size_t len = strlen(g_err_text);
        while (len > 0 && (g_err_text[len - 1] == '\n' || g_err_text[len - 1] == '\r' ||
                           g_err_text[len - 1] == ' ' || g_err_text[len - 1] == '.')) {
            g_err_text[--len] = '\0';
        }
    } else {
        g_err_text[0] = '\0';
    }
    g_err_code = static_cast<unsigned long>(errno);
}

void clear_error() {
    dlerror();
    g_err_text[0] = '\0';
    g_err_code = 0;
}

} // namespace

void* module_open_utf8(const char* utf8_path) {
    if (!utf8_path) {
        g_err_text[0] = '\0';
        g_err_code = static_cast<unsigned long>(EINVAL);
        return nullptr;
    }
    clear_error();
    errno = 0;
    void* h = dlopen(utf8_path, RTLD_NOW | RTLD_LOCAL);
    if (!h) snapshot_error();
    return h;
}

void* module_symbol(void* module, const char* symbol_name) {
    if (!module || !symbol_name) return nullptr;
    clear_error();
    errno = 0;
    void* sym = dlsym(module, symbol_name);
    if (!sym) snapshot_error();
    return sym;
}

void module_close(void* module) {
    if (module) dlclose(module);
}

void module_abandon(void* module) {
    // 保命泄漏（port/module.h 2026-12-10 定罪），与 module_linux.cpp 同义。
    if (!module) return;
    static std::mutex s_mutex;
    static std::vector<void*> s_abandoned;
    std::lock_guard<std::mutex> lock(s_mutex);
    for (void* h : s_abandoned) {
        if (h == module) return;
    }
    s_abandoned.push_back(module);
}

unsigned long module_last_error() {
    return g_err_code;
}

const char* module_last_error_text() {
    return g_err_text;
}

} // namespace platform
} // namespace auradsp
