/* 平台端口 Android 实现：UTF-8 路径 fopen（B1-T1，2026-12-03）。
 * Bionic 的 fopen 直接接收 UTF-8 字节路径，语义与 fs_linux.cpp 对齐：
 *   - 路径/模式非法 → invalid_path
 *   - 打开失败     → open_failed
 * 注意：Android 上若文件来自 SAF content:// URI，须由 APP 侧先拷贝或打开为
 * 私有可读路径后再传给引擎（vendor HAL 进程亦无直接读取外部 /sdcard 权限）。 */
#include "platform/port/fs.h"

#ifdef _WIN32
#error "fs_android.cpp 仅用于非 Windows 构建"
#endif

namespace auradsp {
namespace platform {

namespace {
void set_err(FsOpenError* out, FsOpenError v) {
    if (out) *out = v;
}
} // namespace

FILE* fopen_utf8(const char* utf8_path, const char* mode, FsOpenError* err) {
    set_err(err, FsOpenError::none);
    if (!utf8_path || !utf8_path[0] || !mode) {
        set_err(err, FsOpenError::invalid_path);
        return nullptr;
    }

    FILE* fp = fopen(utf8_path, mode);
    if (!fp) set_err(err, FsOpenError::open_failed);
    return fp;
}

} // namespace platform
} // namespace auradsp
