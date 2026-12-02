/* 平台端口 Android 实现：环境变量读取（B1-T1，2026-12-03）。
 * 语义与 env_linux.cpp / env_win.cpp 逐项对齐：未设置、空值或放不进 buf
 * 时返回 false；无论成败 buf 恒以 NUL 结尾（buf==nullptr 或 cap==0 安全返回 false）。
 * 注：Android vendor HAL 进程下环境变量不可作为持久化配置源，仅用于诊断/门控。 */
#include "platform/port/env.h"

#ifdef _WIN32
#error "env_android.cpp 仅用于非 Windows 构建"
#endif

#include <cstdlib>
#include <cstring>

namespace auradsp {
namespace platform {

bool get_env(const char* name, char* buf, size_t cap) {
    if (!buf || cap == 0) return false;
    buf[0] = '\0';
    if (!name || !name[0]) return false;

    const char* v = getenv(name);
    if (!v) return false;
    const size_t n = strlen(v);
    if (n == 0 || n >= cap) return false;
    memcpy(buf, v, n + 1);
    return true;
}

} // namespace platform
} // namespace auradsp
