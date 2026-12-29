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
 * inode；带 $ORIGIN 依赖的插件在 /proc/self/fd 下解析失败时，解析 ELF
 * DT_NEEDED/DT_RUNPATH 预加载 $ORIGIN 直接依赖后重试 /proc/self/fd；
 * 仍失败（无 SONAME、运行时 $ORIGIN 等）才复核 fstat 回退原路径 dlopen
 * （持 fd，残余窗口已登记文档）。 */
#include "platform/port/module.h"

#ifdef _WIN32
#error "module_linux.cpp 仅用于非 Windows 构建"
#endif

#include <dlfcn.h>

#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <elf.h>
#include <fcntl.h>
#include <limits>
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

std::string dirname_of(const std::string& path) {
    const std::string p = normalize_trust_path(path);
    const size_t pos = p.find_last_of('/');
    if (pos == std::string::npos) return ".";
    if (pos == 0) return "/";
    return p.substr(0, pos);
}

bool expand_origin_path(const std::string& entry, const std::string& origin,
                        std::string& out) {
    out.clear();
    for (size_t i = 0; i < entry.size();) {
        if (entry[i] != '$') {
            out.push_back(entry[i++]);
            continue;
        }
        if (entry.compare(i, 7, "$ORIGIN") == 0) {
            out += origin;
            i += 7;
            continue;
        }
        if (entry.compare(i, 9, "${ORIGIN}") == 0) {
            out += origin;
            i += 9;
            continue;
        }
        return false;
    }
    return true;
}

struct ElfDeps {
    std::vector<std::string> needed;
    std::vector<std::string> searchPaths;
    bool runpath = false;
};

bool read_exact(int fd, uint64_t offset, void* buf, size_t len) {
    if (offset > static_cast<uint64_t>(std::numeric_limits<off_t>::max())) return false;
    unsigned char* p = static_cast<unsigned char*>(buf);
    size_t done = 0;
    while (done < len) {
        const ssize_t n = pread(fd, p + done, len - done,
                                static_cast<off_t>(offset + done));
        if (n <= 0) return false;
        done += static_cast<size_t>(n);
    }
    return true;
}

template <typename Ehdr, typename Phdr, typename Dyn>
bool parse_elf_deps_fd_typed(int fd, uint64_t fileSize, ElfDeps& out) {
    Ehdr eh {};
    if (!read_exact(fd, 0, &eh, sizeof(eh))) return false;
    if (eh.e_phentsize != sizeof(Phdr)) return false;
    const uint64_t phoff = static_cast<uint64_t>(eh.e_phoff);
    const uint64_t phnum = static_cast<uint64_t>(eh.e_phnum);
    if (phnum == 0 || phnum > 1024) return false;
    if (phoff > fileSize || phnum > (fileSize - phoff) / sizeof(Phdr)) return false;
    std::vector<Phdr> ph(static_cast<size_t>(phnum));
    if (!read_exact(fd, phoff, ph.data(), ph.size() * sizeof(Phdr))) return false;
    const Phdr* dynPh = nullptr;
    std::vector<Phdr> loads;
    for (uint64_t i = 0; i < phnum; ++i) {
        if (ph[i].p_type == PT_DYNAMIC) {
            dynPh = &ph[i];
        } else if (ph[i].p_type == PT_LOAD) {
            loads.push_back(ph[i]);
        }
    }
    if (!dynPh) return false;
    const uint64_t dynOff = static_cast<uint64_t>(dynPh->p_offset);
    const uint64_t dynSize = static_cast<uint64_t>(dynPh->p_filesz);
    if (dynSize == 0 || dynSize > 1024ULL * 1024ULL) return false;
    if (dynOff > fileSize || dynSize > fileSize - dynOff) return false;
    std::vector<unsigned char> dynBuf(static_cast<size_t>(dynSize));
    if (!read_exact(fd, dynOff, dynBuf.data(), dynBuf.size())) return false;
    auto vaddr_to_offset = [&](uint64_t vaddr, uint64_t& off) -> bool {
        for (const Phdr& ld : loads) {
            const uint64_t start = static_cast<uint64_t>(ld.p_vaddr);
            const uint64_t filesz = static_cast<uint64_t>(ld.p_filesz);
            if (vaddr >= start && vaddr - start < filesz) {
                const uint64_t candidate =
                    static_cast<uint64_t>(ld.p_offset) + (vaddr - start);
                if (candidate < fileSize) {
                    off = candidate;
                    return true;
                }
            }
        }
        return false;
    };
    uint64_t strtabVaddr = 0;
    uint64_t strsz = 0;
    bool haveStrtab = false;
    bool haveStrsz = false;
    uint64_t runpathOff = 0;
    uint64_t rpathOff = 0;
    bool haveRunpath = false;
    bool haveRpath = false;
    std::vector<uint64_t> neededOffs;
    const size_t dynCount = dynBuf.size() / sizeof(Dyn);
    for (size_t i = 0; i < dynCount; ++i) {
        Dyn d {};
        memcpy(&d, dynBuf.data() + i * sizeof(Dyn), sizeof(Dyn));
        const uint64_t tag = static_cast<uint64_t>(d.d_tag);
        const uint64_t val = static_cast<uint64_t>(d.d_un.d_val);
        if (tag == DT_NULL) break;
        if (tag == DT_NEEDED) {
            neededOffs.push_back(val);
        } else if (tag == DT_STRTAB) {
            strtabVaddr = val;
            haveStrtab = true;
        } else if (tag == DT_STRSZ) {
            strsz = val;
            haveStrsz = true;
        } else if (tag == DT_RUNPATH) {
            runpathOff = val;
            haveRunpath = true;
        } else if (tag == DT_RPATH) {
            rpathOff = val;
            haveRpath = true;
        }
    }
    if (!haveStrtab || !haveStrsz || strsz == 0) return false;
    if (strsz > 64ULL * 1024ULL * 1024ULL) return false;
    uint64_t strtabOff = 0;
    if (!vaddr_to_offset(strtabVaddr, strtabOff)) return false;
    if (strtabOff >= fileSize || strsz > fileSize - strtabOff) return false;
    std::vector<char> strtab(static_cast<size_t>(strsz));
    if (!read_exact(fd, strtabOff, strtab.data(), strtab.size())) return false;
    auto get_str = [&](uint64_t off, std::string& s) -> bool {
        if (off >= strsz) return false;
        const char* p = strtab.data() + off;
        const size_t maxLen = static_cast<size_t>(strsz - off);
        const void* nul = memchr(p, '\0', maxLen);
        if (!nul) return false;
        s.assign(p, static_cast<const char*>(nul) - p);
        return true;
    };
    for (uint64_t off : neededOffs) {
        std::string name;
        if (get_str(off, name) && !name.empty()) out.needed.push_back(name);
    }
    std::string paths;
    if (haveRunpath) {
        out.runpath = true;
        if (!get_str(runpathOff, paths)) return false;
    } else if (haveRpath) {
        if (!get_str(rpathOff, paths)) return false;
    }
    size_t start = 0;
    while (start <= paths.size()) {
        const size_t end = paths.find(':', start);
        const size_t stop = end == std::string::npos ? paths.size() : end;
        if (stop > start) out.searchPaths.push_back(paths.substr(start, stop - start));
        if (end == std::string::npos) break;
        start = end + 1;
    }
    return true;
}

bool parse_elf_deps_fd(int fd, uint64_t fileSize, ElfDeps& out) {
    unsigned char ident[EI_NIDENT] = {};
    if (!read_exact(fd, 0, ident, sizeof(ident))) return false;
    if (memcmp(ident, ELFMAG, SELFMAG) != 0) return false;
    if (ident[EI_DATA] != ELFDATA2LSB) return false;
    if (ident[EI_CLASS] == ELFCLASS64) {
        return parse_elf_deps_fd_typed<Elf64_Ehdr, Elf64_Phdr, Elf64_Dyn>(fd, fileSize, out);
    }
    if (ident[EI_CLASS] == ELFCLASS32) {
        return parse_elf_deps_fd_typed<Elf32_Ehdr, Elf32_Phdr, Elf32_Dyn>(fd, fileSize, out);
    }
    return false;
}

bool dependency_already_loaded(const std::string& name) {
#ifdef RTLD_NOLOAD
    void* h = dlopen(name.c_str(), RTLD_NOLOAD | RTLD_LAZY);
    if (h) {
        dlclose(h);
        return true;
    }
    return false;
#else
    (void)name;
    return true;
#endif
}

void preload_origin_dependencies(int binFd, const std::string& binPath,
                                 std::vector<void*>& handles) {
    struct stat st {};
    if (fstat(binFd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0) return;
    const uint64_t fileSize = static_cast<uint64_t>(st.st_size);
    if (fileSize > 512ULL * 1024ULL * 1024ULL) return;
    ElfDeps deps;
    if (!parse_elf_deps_fd(binFd, fileSize, deps)) return;
    if (deps.needed.empty() || deps.searchPaths.empty()) return;
    if (deps.runpath) {
        const char* ldPath = getenv("LD_LIBRARY_PATH");
        if (ldPath && *ldPath) return;
    }
    const std::string origin = dirname_of(binPath);
    for (const std::string& needed : deps.needed) {
        if (needed.find('/') != std::string::npos) continue;
        if (dependency_already_loaded(needed)) continue;
        for (const std::string& entry : deps.searchPaths) {
            if (entry.find("$ORIGIN") == std::string::npos &&
                entry.find("${ORIGIN}") == std::string::npos) {
                continue;
            }
            std::string expanded;
            if (!expand_origin_path(entry, origin, expanded) || expanded.empty()) continue;
            std::string candidate = expanded;
            if (candidate.back() != '/') candidate.push_back('/');
            candidate += needed;
            struct stat depSt {};
            if (stat(candidate.c_str(), &depSt) != 0 || !S_ISREG(depSt.st_mode)) continue;
            clear_error();
            errno = 0;
            void* dh = dlopen(candidate.c_str(), RTLD_NOW | RTLD_LOCAL);
            if (dh) {
                handles.push_back(dh);
                break;
            }
            dlerror();
        }
    }
    clear_error();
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
    const bool dependencyError =
        strstr(firstErr, "cannot open shared object file") != nullptr ||
        strstr(firstErr, "No such file or directory") != nullptr ||
        strstr(firstErr, "not found") != nullptr;
    bool fallback = dependencyError;
#if defined(__ANDROID__)
    fallback = true;
#endif
    if (!fallback) {
        ::close(binFd);
        if (dirFd >= 0) ::close(dirFd);
        return nullptr;
    }

    if (dependencyError) {
        std::vector<void*> preloaded;
        preload_origin_dependencies(binFd, binPath, preloaded);
        if (!preloaded.empty()) {
            clear_error();
            errno = 0;
            h = dlopen(procPath, RTLD_NOW | RTLD_LOCAL);
            if (h) {
                for (void* ph : preloaded) dlclose(ph);
                ::close(binFd);
                if (dirFd >= 0) ::close(dirFd);
                return h;
            }
            snapshot_error();
        }
        for (void* ph : preloaded) dlclose(ph);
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

ModuleLoadToken module_open_utf8(const char* utf8_path) {
    ModuleLoadToken token;
    if (!utf8_path) {
        g_err_text[0] = '\0';
        g_err_code = static_cast<unsigned long>(EINVAL);
        return token;
    }
    if (const ModuleTrustedIdentity* trust = module_thread_trust()) {
        token.handle = open_trusted(utf8_path, *trust);
        return token;
    }
    clear_error();
    errno = 0;
    token.handle = dlopen(utf8_path, RTLD_NOW | RTLD_LOCAL);
    if (!token.handle) snapshot_error();
    return token;
}

void* module_symbol(ModuleLoadToken& token, const char* symbol_name) {
    if (!module_token_valid(token) || !symbol_name) return nullptr;
    clear_error();
    errno = 0;
    void* sym = dlsym(token.handle, symbol_name);
    if (!sym) snapshot_error();
    return sym;
}

void module_mark_abandoned(ModuleLoadToken& token) {
    if (module_token_valid(token)) token.releaseMode = ModuleReleaseMode::Abandon;
}

ModuleReleaseOutcome module_release(ModuleLoadToken& token) {
    if (!module_token_valid(token)) {
        token.handle = nullptr;
        token.released = true;
        return ModuleReleaseOutcome::Invalid;
    }
    void* handle = token.handle;
    token.handle = nullptr;
    token.released = true;
    if (token.releaseMode == ModuleReleaseMode::Abandon) {
        static std::mutex s_mutex;
        static std::vector<void*> s_abandoned;
        std::lock_guard<std::mutex> lock(s_mutex);
        bool seen = false;
        for (void* h : s_abandoned) {
            if (h == handle) {
                seen = true;
                break;
            }
        }
        if (!seen) s_abandoned.push_back(handle);
        return ModuleReleaseOutcome::Abandoned;
    }
    dlclose(handle);
    return ModuleReleaseOutcome::Closed;
}

unsigned long module_last_error() {
    return g_err_code;
}

const char* module_last_error_text() {
    return g_err_text;
}

} // namespace platform
} // namespace auradsp
