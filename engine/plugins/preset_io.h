#pragma once
/*
 * preset_io.h — 插件预设文件的原子写与提交（2026-11-08 审计·预设中2）。
 *
 * 引擎侧三格式（VST3/CLAP/VST2）的预设保存统一口径：先写同目录 .tmp，
 * 写流无误后 rename 覆盖目标——保存途中崩溃/断电不留截断的目标文件
 * （对齐 App 侧 DocumentStore 的 APP-01 原子写口径）。rename 在 POSIX
 * 与 MSVC STL 的 std::filesystem 实现上均为原子替换既有文件。
 */
#include <atomic>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <string>
#include <system_error>

#if defined(_WIN32)
#include <fcntl.h>
#include <io.h>
#include <process.h>
#else
#include <fcntl.h>
#include <unistd.h>
#endif

namespace auradsp {
namespace preset_io {

inline std::string tmpPathFor(const std::string& targetPath) {
    // PLG-55（2026-12-28）：唯一临时名（pid + 进程内递增序号），避免并发
    // 保存/外部预置同名 .tmp 互相覆盖或跟随符号链接。
    static std::atomic<uint64_t> counter{0};
    const uint64_t seq = counter.fetch_add(1, std::memory_order_relaxed);
#if defined(_WIN32)
    const int pid = _getpid();
#else
    const int pid = static_cast<int>(getpid());
#endif
    return targetPath + ".tmp." + std::to_string(pid) + "." +
           std::to_string(seq);
}

inline void discardTmpFile(const std::string& tmpPath) {
    std::error_code ec;
    std::filesystem::remove(tmpPath, ec);
}

// PLG-55：把已关闭的临时文件刷到稳定存储（POSIX fsync / Windows _commit）。
// 失败时调用方必须丢弃 tmp，不得把未落盘内容 rename 成目标。
inline bool syncFile(const std::string& path) {
#if defined(_WIN32)
    const std::filesystem::path p(path);
    const int fd = _wopen(p.c_str(), _O_RDWR | _O_BINARY);
    if (fd < 0) return false;
    const bool ok = _commit(fd) == 0;
    _close(fd);
    return ok;
#else
    const int fd = ::open(path.c_str(), O_RDONLY);
    if (fd < 0) return false;
    const bool ok = ::fsync(fd) == 0;
    ::close(fd);
    return ok;
#endif
}

inline void syncParentDir(const std::string& targetPath) {
#if !defined(_WIN32)
    std::filesystem::path parent = std::filesystem::path(targetPath).parent_path();
    if (parent.empty()) parent = ".";
    const int fd = ::open(parent.c_str(), O_RDONLY);
    if (fd >= 0) {
        (void)::fsync(fd);
        ::close(fd);
    }
#else
    (void)targetPath;
#endif
}

// tmp 已写完、关闭并 syncFile 后调用：rename 覆盖目标；失败清 tmp 并返回 false。
inline bool commitTmpFile(const std::string& tmpPath,
                          const std::string& targetPath) {
    std::error_code ec;
    std::filesystem::rename(tmpPath, targetPath, ec);
    if (ec) {
        discardTmpFile(tmpPath);
        return false;
    }
    syncParentDir(targetPath);
    return true;
}

// 缓冲型保存（VST3/VST2/CLAP）：writeFn 向流写全部内容并报告流状态；
// 任一环节失败都清 tmp、目标文件保持原样；成功路径先 fsync 再 rename。
inline bool writeFileAtomic(
    const std::string& targetPath,
    const std::function<bool(std::ofstream&)>& writeFn) {
    const std::string tmpPath = tmpPathFor(targetPath);
    {
        std::ofstream ofs(tmpPath, std::ios::binary | std::ios::trunc);
        if (!ofs) return false;
        if (!writeFn(ofs) || !ofs.good()) {
            ofs.close();
            discardTmpFile(tmpPath);
            return false;
        }
        ofs.close();
        if (ofs.fail()) {
            discardTmpFile(tmpPath);
            return false;
        }
    }
    if (!syncFile(tmpPath)) {
        discardTmpFile(tmpPath);
        return false;
    }
    return commitTmpFile(tmpPath, targetPath);
}

}  // namespace preset_io
}  // namespace auradsp
