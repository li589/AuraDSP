// 平台端口 module 的 Windows 实现（M2 插件平台归类，2026-10-29）。
// 插件二进制加载/符号解析/卸载的唯一 Win32 落点；UTF-8 路径经 utf8ToWide。
#include "platform/port/module.h"

#include <windows.h>

#include <cstdio>
#include <mutex>
#include <string>
#include <vector>

#include "win32_util.h"

namespace auradsp {
namespace platform {

namespace {

thread_local const ModuleTrustedIdentity* g_thread_trust = nullptr;
thread_local char g_trust_err[320] = {};

void clear_trust_error() { g_trust_err[0] = '\0'; }

void set_trust_error(const char* msg) {
    snprintf(g_trust_err, sizeof(g_trust_err), "%s", msg ? msg : "");
}

std::wstring normalize_trust_path(const std::string& utf8) {
    std::wstring w = utf8ToWide(utf8);
    for (auto& c : w) {
        if (c == L'/') c = L'\\';
    }
    if (w.rfind(L"\\\\?\\UNC\\", 0) == 0) {
        w = L"\\\\" + w.substr(8);
    } else if (w.rfind(L"\\\\?\\", 0) == 0) {
        w = w.substr(4);
    }
    while (w.size() > 3 && w.back() == L'\\') w.pop_back();
    return w;
}

bool same_trust_path(const std::string& a, const std::string& b) {
    const std::wstring wa = normalize_trust_path(a);
    const std::wstring wb = normalize_trust_path(b);
    return CompareStringOrdinal(wa.c_str(), static_cast<int>(wa.size()),
                                wb.c_str(), static_cast<int>(wb.size()),
                                TRUE) == CSTR_EQUAL;
}

bool is_path_inside(const std::string& child, const std::string& parent) {
    std::wstring wc = normalize_trust_path(child);
    std::wstring wp = normalize_trust_path(parent);
    if (wp.empty()) return false;
    if (wp.back() != L'\\') wp.push_back(L'\\');
    if (wc.size() <= wp.size()) return false;
    return CompareStringOrdinal(wc.c_str(), static_cast<int>(wp.size()),
                                wp.c_str(), static_cast<int>(wp.size()),
                                TRUE) == CSTR_EQUAL;
}

uint64_t filetime_to_us(const FILETIME& ft) {
    ULARGE_INTEGER u{};
    u.LowPart = ft.dwLowDateTime;
    u.HighPart = ft.dwHighDateTime;
    return u.QuadPart / 10ULL;
}

bool verify_handle_identity(HANDLE h, bool expectDirectory, uint64_t size,
                            uint64_t modifiedUs, uint64_t changedUs,
                            const char* what) {
    BY_HANDLE_FILE_INFORMATION info{};
    if (!GetFileInformationByHandle(h, &info)) {
        set_trust_error("trusted plugin identity check failed: cannot read handle info");
        return false;
    }
    const bool isDir = (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
    if (isDir != expectDirectory) {
        set_trust_error(expectDirectory
                            ? "trusted plugin identity check failed: bundle is not a directory"
                            : "trusted plugin identity check failed: binary is not a file");
        return false;
    }
    if (filetime_to_us(info.ftLastWriteTime) != modifiedUs) {
        set_trust_error("trusted plugin identity check failed: modified time changed");
        return false;
    }
    if (filetime_to_us(info.ftCreationTime) != changedUs) {
        set_trust_error("trusted plugin identity check failed: creation time changed");
        return false;
    }
    if (!expectDirectory) {
        const uint64_t actualSize =
            (static_cast<uint64_t>(info.nFileSizeHigh) << 32) |
            static_cast<uint64_t>(info.nFileSizeLow);
        if (actualSize != size) {
            set_trust_error("trusted plugin identity check failed: size changed");
            return false;
        }
    }
    (void)what;
    return true;
}

bool verify_directory_size(const std::string& path, uint64_t size) {
    WIN32_FILE_ATTRIBUTE_DATA data{};
    const std::wstring wide = normalize_trust_path(path);
    if (!GetFileAttributesExW(wide.c_str(), GetFileExInfoStandard, &data)) {
        set_trust_error("trusted plugin identity check failed: cannot stat bundle directory");
        return false;
    }
    const uint64_t actual =
        (static_cast<uint64_t>(data.nFileSizeHigh) << 32) |
        static_cast<uint64_t>(data.nFileSizeLow);
    if (actual != size) {
        set_trust_error("trusted plugin identity check failed: bundle size changed");
        return false;
    }
    return true;
}

void* open_trusted(const char* utf8_path, const ModuleTrustedIdentity& trust) {
    clear_trust_error();
    if (!utf8_path || !*utf8_path) {
        set_trust_error("trusted plugin identity check failed: empty path");
        SetLastError(ERROR_INVALID_PARAMETER);
        return nullptr;
    }
    if (trust.resolvedPath.empty()) {
        set_trust_error("trusted plugin identity check failed: missing resolved path");
        SetLastError(ERROR_INVALID_PARAMETER);
        return nullptr;
    }
    if (trust.isDirectory) {
        if (!trust.hasBinary || trust.binaryPath.empty()) {
            set_trust_error("trusted plugin identity check failed: bundle binary missing");
            SetLastError(ERROR_ACCESS_DENIED);
            return nullptr;
        }
        if (!same_trust_path(utf8_path, trust.binaryPath)) {
            set_trust_error("trusted plugin identity check failed: binary path mismatch");
            SetLastError(ERROR_ACCESS_DENIED);
            return nullptr;
        }
        if (!is_path_inside(trust.binaryPath, trust.resolvedPath)) {
            set_trust_error("trusted plugin identity check failed: binary outside bundle");
            SetLastError(ERROR_ACCESS_DENIED);
            return nullptr;
        }
    } else {
        if (!same_trust_path(utf8_path, trust.resolvedPath)) {
            set_trust_error("trusted plugin identity check failed: path mismatch");
            SetLastError(ERROR_ACCESS_DENIED);
            return nullptr;
        }
        if (trust.hasBinary && !same_trust_path(trust.binaryPath, trust.resolvedPath)) {
            set_trust_error("trusted plugin identity check failed: binary path mismatch");
            SetLastError(ERROR_ACCESS_DENIED);
            return nullptr;
        }
    }

    HANDLE dirHandle = INVALID_HANDLE_VALUE;
    if (trust.isDirectory) {
        const std::wstring wdir = normalize_trust_path(trust.resolvedPath);
        dirHandle = CreateFileW(wdir.c_str(), GENERIC_READ, FILE_SHARE_READ,
                                nullptr, OPEN_EXISTING,
                                FILE_ATTRIBUTE_NORMAL | FILE_FLAG_BACKUP_SEMANTICS,
                                nullptr);
        if (dirHandle == INVALID_HANDLE_VALUE) {
            set_trust_error("trusted plugin identity check failed: cannot open bundle directory");
            return nullptr;
        }
        if (!verify_handle_identity(dirHandle, true, trust.size, trust.modifiedUs,
                                    trust.changedUs, "bundle directory") ||
            !verify_directory_size(trust.resolvedPath, trust.size)) {
            CloseHandle(dirHandle);
            SetLastError(ERROR_ACCESS_DENIED);
            return nullptr;
        }
    }

    const std::wstring wbinary = normalize_trust_path(
        trust.isDirectory ? trust.binaryPath : trust.resolvedPath);
    HANDLE binHandle = CreateFileW(wbinary.c_str(), GENERIC_READ, FILE_SHARE_READ,
                                   nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL,
                                   nullptr);
    if (binHandle == INVALID_HANDLE_VALUE) {
        const DWORD openErr = GetLastError();
        if (dirHandle != INVALID_HANDLE_VALUE) CloseHandle(dirHandle);
        set_trust_error("trusted plugin identity check failed: cannot open plugin binary");
        SetLastError(openErr);
        return nullptr;
    }
    const uint64_t expectSize = trust.isDirectory ? trust.binarySize : trust.size;
    const uint64_t expectModified =
        trust.isDirectory ? trust.binaryModifiedUs : trust.modifiedUs;
    const uint64_t expectChanged =
        trust.isDirectory ? trust.binaryChangedUs : trust.changedUs;
    if (!verify_handle_identity(binHandle, false, expectSize, expectModified,
                                expectChanged, "plugin binary")) {
        CloseHandle(binHandle);
        if (dirHandle != INVALID_HANDLE_VALUE) CloseHandle(dirHandle);
        SetLastError(ERROR_ACCESS_DENIED);
        return nullptr;
    }

    SetLastError(0);
    HMODULE mod = LoadLibraryExW(wbinary.c_str(), nullptr,
                                 LOAD_WITH_ALTERED_SEARCH_PATH);
    const DWORD loadErr = mod ? 0 : GetLastError();
    CloseHandle(binHandle);
    if (dirHandle != INVALID_HANDLE_VALUE) CloseHandle(dirHandle);
    if (!mod) {
        SetLastError(loadErr);
        return nullptr;
    }
    clear_trust_error();
    return reinterpret_cast<void*>(mod);
}

} // namespace

const ModuleTrustedIdentity* module_thread_trust() { return g_thread_trust; }

void module_set_thread_trust(const ModuleTrustedIdentity* identity) {
    g_thread_trust = identity;
}

ModuleLoadToken module_open_utf8(const char* utf8_path) {
    ModuleLoadToken token;
    if (!utf8_path) {
        clear_trust_error();
        SetLastError(ERROR_INVALID_PARAMETER);
        return token;
    }
    if (const ModuleTrustedIdentity* trust = module_thread_trust()) {
        token.handle = open_trusted(utf8_path, *trust);
        return token;
    }
    clear_trust_error();
    const std::wstring wide = utf8ToWide(utf8_path);
    token.handle = reinterpret_cast<void*>(
        LoadLibraryExW(wide.c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH));
    return token;
}

void* module_symbol(ModuleLoadToken& token, const char* symbol_name) {
    if (!module_token_valid(token) || !symbol_name) return nullptr;
    return reinterpret_cast<void*>(
        GetProcAddress(reinterpret_cast<HMODULE>(token.handle), symbol_name));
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
        // 保命泄漏（port/module.h 2026-12-10 定罪）：登记后永不 FreeLibrary。
        // 同一 DLL 再被 LoadLibrary 时引用计数复用同一映像，登记仅作去重。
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
    FreeLibrary(reinterpret_cast<HMODULE>(handle));
    return ModuleReleaseOutcome::Closed;
}

unsigned long module_last_error() {
    return static_cast<unsigned long>(GetLastError());
}

const char* module_last_error_text() {
    thread_local char buf[320];
    if (g_trust_err[0] != '\0') {
        snprintf(buf, sizeof(buf), "%s", g_trust_err);
        return buf;
    }
    buf[0] = '\0';
    const DWORD code = GetLastError();
    if (code == 0) return buf;

    const DWORD n = FormatMessageA(
        FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS,
        nullptr, code, 0, buf, (DWORD)sizeof(buf), nullptr);
    if (n == 0) {
        snprintf(buf, sizeof(buf), "Win32 error %lu",
                 static_cast<unsigned long>(code));
        return buf;
    }
    // 系统文案自带尾部换行/回车；诊断串保持单行。
    DWORD len = n;
    while (len > 0 && (buf[len - 1] == '\n' || buf[len - 1] == '\r' ||
                       buf[len - 1] == ' ' || buf[len - 1] == '.')) {
        buf[--len] = '\0';
    }
    return buf;
}

} // namespace platform
} // namespace auradsp
