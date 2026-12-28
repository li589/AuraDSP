/* 平台端口 Linux 实现：动态模块加载（M2 插件平台归类，2026-10-29 契约；
 * S2 Linux 落地，2026-11-01）。
 * 与 plugins/platform/win32/plugin_module.cpp 对称的唯一 dlopen 落点：
 * dlopen(RTLD_NOW | RTLD_LOCAL) / dlsym / dlclose。
 * 与 Windows 的已知语义差（诊断时注意）：LoadLibraryExW 用
 * LOAD_WITH_ALTERED_SEARCH_PATH 从插件所在目录解析依赖；dlopen 给定
 * 绝对路径时，其依赖走 DT_NEEDED + rpath/系统路径，不含模块所在目录。
 * 错误快照契约（port/module.h CP-11）：dlerror() 读取即清除，必须在
 * 失败点就地快照到线程局部缓冲；module_last_error 返回失败点的
 * errno（dlopen 失败时 errno 不可靠，可能为 0——数值仅作参考，
 * 诊断以 module_last_error_text 的文本为准）。
 * A-10（2026-12-28）：可信加载优先 dlopen("/proc/self/fd/N") 锁定已校验
 * inode；带 $ORIGIN 依赖的插件在 /proc/self/fd 下解析失败时，复核 fstat
 * 后回退原路径 dlopen（持 fd，残余窗口已登记文档）。 */
#include "platform/port/module.h"

#ifdef _WIN32
#error "module_linux.cpp 仅用于非 Windows 构建"
#endif

#include <dlfcn.h>

#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <mutex>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

namespace auradsp {
namespace platform {

namespace {

thread_local char g_err_text[320] = {};
thread_local unsigned long g_err_code = 0;
thread_local const ModuleTrustedIdentity* g_thread_trust = nullptr;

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

void set_trust_error(const char* msg) {
    snprintf(g_err_text, sizeof(g_err_text), "%s", msg ? msg : "");
    g_err_code = static_cast<unsigned long>(EACCES);
}

std::string normalize_trust_path(const std::string& path) {
    std::string s = path;
    while (s.size() > 1 && s.back() == '/') s.pop_back();
    return s;
}

bool same_trust_path(const std::string& a, const std::string& b) {
    return normalize_trust_path(a) == normalize_trust_path(b);
}

bool is_path_inside(const std::string& child, const std::string& parent) {
    std::string c = normalize_trust_path(child);
    std::string p = normalize_trust_path(parent);
    if (p.empty()) return false;
    if (p.back() != '/') p.push_back('/');
    if (c.size() <= p.size()) return false;
    return c.compare(0, p.size(), p) == 0;
}

uint64_t timespec_to_us(const timespec& ts) {
    return static_cast<uint64_t>(ts.tv_sec) * 1000000ULL +
           static_cast<uint64_t>(ts.tv_nsec) / 1000ULL;
}

bool verify_fd_identity(int fd, bool expectDirectory, uint64_t size,
                        uint64_t modifiedUs, uint64_t changedUs, uint32_t mode) {
    struct stat st {};
    if (fstat(fd, &st) != 0) {
        set_trust_error("trusted plugin identity check failed: fstat failed");
        return false;
    }
    const bool isDir = S_ISDIR(st.st_mode);
    if (isDir != expectDirectory) {
        set_trust_error(expectDirectory
                            ? "trusted plugin identity check failed: bundle is not a directory"
                            : "trusted plugin identity check failed: binary is not a file");
        return false;
    }
    if (static_cast<uint64_t>(st.st_size) != size) {
        set_trust_error("trusted plugin identity check failed: size changed");
        return false;
    }
    if (timespec_to_us(st.st_mtim) != modifiedUs) {
        set_trust_error("trusted plugin identity check failed: modified time changed");
        return false;
    }
    if (timespec_to_us(st.st_ctim) != changedUs) {
        set_trust_error("trusted plugin identity check failed: changed time changed");
        return false;
    }
    if (static_cast<uint32_t>(st.st_mode) != mode) {
        set_trust_error("trusted plugin identity check failed: mode changed");
        return false;
    }
    return true;
}

void* open_trusted(const char* utf8_path, const ModuleTrustedIdentity& trust) {
    clear_error();
    if (!utf8_path || !*utf8_path) {
        set_trust_error("trusted plugin identity check failed: empty path");
        return nullptr;
    }
    if (trust.resolvedPath.empty()) {
        set_trust_error("trusted plugin identity check failed: missing resolved path");
        return nullptr;
    }
    if (trust.isDirectory) {
        if (!trust.hasBinary || trust.binaryPath.empty()) {
            set_trust_error("trusted plugin identity check failed: bundle binary missing");
            return nullptr;
        }
        if (!same_trust_path(utf8_path, trust.binaryPath)) {
            set_trust_error("trusted plugin identity check failed: binary path mismatch");
            return nullptr;
        }
        if (!is_path_inside(trust.binaryPath, trust.resolvedPath)) {
            set_trust_error("trusted plugin identity check failed: binary outside bundle");
            return nullptr;
        }
    } else {
        if (!same_trust_path(utf8_path, trust.resolvedPath)) {
            set_trust_error("trusted plugin identity check failed: path mismatch");
            return nullptr;
        }
        if (trust.hasBinary && !same_trust_path(trust.binaryPath, trust.resolvedPath)) {
            set_trust_error("trusted plugin identity check failed: binary path mismatch");
            return nullptr;
        }
    }

    int dirFd = -1;
    if (trust.isDirectory) {
        dirFd = ::open(trust.resolvedPath.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (dirFd < 0) {
            set_trust_error("trusted plugin identity check failed: cannot open bundle directory");
            return nullptr;
        }
        if (!verify_fd_identity(dirFd, true, trust.size, trust.modifiedUs,
                                trust.changedUs, trust.mode)) {
            ::close(dirFd);
            return nullptr;
        }
    }

    const std::string& binPath = trust.isDirectory ? trust.binaryPath : trust.resolvedPath;
    const int binFd = ::open(binPath.c_str(), O_RDONLY | O_CLOEXEC);
    if (binFd < 0) {
        if (dirFd >= 0) ::close(dirFd);
        set_trust_error("trusted plugin identity check failed: cannot open plugin binary");
        return nullptr;
    }
    const uint64_t expectSize = trust.isDirectory ? trust.binarySize : trust.size;
    const uint64_t expectModified =
        trust.isDirectory ? trust.binaryModifiedUs : trust.modifiedUs;
    const uint64_t expectChanged =
        trust.isDirectory ? trust.binaryChangedUs : trust.changedUs;
    const uint32_t expectMode = trust.isDirectory ? trust.binaryMode : trust.mode;
    if (!verify_fd_identity(binFd, false, expectSize, expectModified,
                            expectChanged, expectMode)) {
        ::close(binFd);
        if (dirFd >= 0) ::close(dirFd);
        return nullptr;
    }

    char procPath[64];
    snprintf(procPath, sizeof(procPath), "/proc/self/fd/%d", binFd);
    clear_error();
    errno = 0;
    void* h = dlopen(procPath, RTLD_NOW | RTLD_LOCAL);
    if (h) {
        ::close(binFd);
        if (dirFd >= 0) ::close(dirFd);
        return h;
    }
    snapshot_error();

    char firstErr[320];
    snprintf(firstErr, sizeof(firstErr), "%s", g_err_text);
    bool fallback = strstr(firstErr, "cannot open shared object file") != nullptr ||
                    strstr(firstErr, "No such file or directory") != nullptr ||
                    strstr(firstErr, "not found") != nullptr;
#if defined(__ANDROID__)
    fallback = true;
#endif
    if (!fallback) {
        ::close(binFd);
        if (dirFd >= 0) ::close(dirFd);
        return nullptr;
    }

    if (!verify_fd_identity(binFd, false, expectSize, expectModified,
                            expectChanged, expectMode)) {
        ::close(binFd);
        if (dirFd >= 0) ::close(dirFd);
        return nullptr;
    }
    clear_error();
    errno = 0;
    h = dlopen(binPath.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (!h) snapshot_error();
    ::close(binFd);
    if (dirFd >= 0) ::close(dirFd);
    return h;
}

} // namespace

const ModuleTrustedIdentity* module_thread_trust() { return g_thread_trust; }

void module_set_thread_trust(const ModuleTrustedIdentity* identity) {
    g_thread_trust = identity;
}

void* module_open_utf8(const char* utf8_path) {
    if (!utf8_path) {
        g_err_text[0] = '\0';
        g_err_code = static_cast<unsigned long>(EINVAL);
        return nullptr;
    }
    if (const ModuleTrustedIdentity* trust = module_thread_trust()) {
        return open_trusted(utf8_path, *trust);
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
