/* 平台端口 Android 实现：宿主调试日志（B1-T1，2026-12-03）。
 * 仅限控制线程（create / load / unload）；严禁进入 auradsp_process 音频 RT 路径。
 * 通道：logcat (__android_log_print, tag "AURADSP")；格式逐字保留
 * "[AuraDSP][file:line] msg"。级别受 AURADSP_LOG (0/1/2) 首次读取粘性缓存。 */
#include "platform/port/log.h"

#ifdef _WIN32
#error "log_android.cpp 仅用于非 Windows 构建"
#endif

#include <android/log.h>

#include <atomic>
#include <cstdio>
#include <cstdlib>

namespace auradsp {
namespace platform {

namespace {

std::atomic<int>& cached_level() {
    static std::atomic<int> lvl{-1};
    return lvl;
}

} // namespace

int log_level() {
    int v = cached_level().load(std::memory_order_relaxed);
    if (v < 0) {
        v = 2;
        const char* e = getenv("AURADSP_LOG");
        if (e && e[0]) {
            v = atoi(e);
            if (v < 0) v = 0;
            if (v > 2) v = 2;
        }
        cached_level().store(v, std::memory_order_relaxed);
    }
    return v;
}

void log_emit(int min_level, const char* file, int line, const char* msg) {
    if (log_level() < min_level) return;
    const char* base = file ? file : "";
    for (const char* p = base; *p; ++p)
        if (*p == '\\' || *p == '/') base = p + 1;
    const int prio = (min_level <= 1) ? ANDROID_LOG_WARN : ANDROID_LOG_DEBUG;
    __android_log_print(prio, "AURADSP", "[AuraDSP][%s:%d] %s\n",
                        base, line, msg ? msg : "");
}

} // namespace platform
} // namespace auradsp
