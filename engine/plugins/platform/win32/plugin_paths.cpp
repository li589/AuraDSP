#include "win32_util.h"

#include <windows.h>

#include <algorithm>
#include <string>
#include <vector>

namespace auradsp {
namespace {

void addExisting(std::vector<std::string>& paths, const std::string& path) {
    if (path.empty()) return;
    std::error_code ec;
    if (!fs::exists(path, ec)) return;
    if (std::find(paths.begin(), paths.end(), path) == paths.end()) {
        paths.push_back(path);
    }
}

// PLG-54: wide APIs throughout; ANSI variants mangled non-ANSI paths
// and silently truncated at MAX_PATH*2.
std::string envValue(const wchar_t* name) {
    DWORD need = GetEnvironmentVariableW(name, nullptr, 0);
    if (need == 0) return {};
    std::wstring buf(need, L'\0');
    const DWORD n = GetEnvironmentVariableW(name, buf.data(), need);
    if (n == 0 || n >= need) return {};
    buf.resize(n);
    return wideToUtf8(buf);
}

std::string readVst2RegistryPath(HKEY root, REGSAM view) {
    HKEY key = nullptr;
    if (RegOpenKeyExW(root, L"SOFTWARE\\VST", 0, KEY_READ | view, &key) != ERROR_SUCCESS) {
        return {};
    }
    DWORD type = 0;
    DWORD size = 0;
    LONG rc = RegQueryValueExW(key, L"VSTPluginsPath", nullptr, &type,
                               nullptr, &size);
    if (rc != ERROR_SUCCESS || (type != REG_SZ && type != REG_EXPAND_SZ) ||
        size < sizeof(wchar_t)) {
        RegCloseKey(key);
        return {};
    }
    std::wstring buf(size / sizeof(wchar_t), L'\0');
    rc = RegQueryValueExW(key, L"VSTPluginsPath", nullptr, &type,
                          reinterpret_cast<LPBYTE>(buf.data()), &size);
    RegCloseKey(key);
    if (rc != ERROR_SUCCESS) return {};
    while (!buf.empty() && buf.back() == L'\0') buf.pop_back();
    if (type == REG_EXPAND_SZ) {
        DWORD need = ExpandEnvironmentStringsW(buf.c_str(), nullptr, 0);
        if (need > 0) {
            std::wstring expanded(need, L'\0');
            const DWORD n = ExpandEnvironmentStringsW(buf.c_str(), expanded.data(), need);
            if (n > 0 && n <= need) {
                expanded.resize(n - 1);
                return wideToUtf8(expanded);
            }
        }
    }
    return wideToUtf8(buf);
}

} // namespace

std::vector<std::string> defaultPluginSearchPaths() {
    std::vector<std::string> paths;

    // 1. %CommonProgramFiles%\VST3 / CLAP / VST2
    const std::string commonPf = envValue(L"CommonProgramFiles");
    if (!commonPf.empty()) {
        addExisting(paths, commonPf + "\\VST3");
        addExisting(paths, commonPf + "\\CLAP");
        addExisting(paths, commonPf + "\\VST2");
    } else {
        // 路径兜底禁写死盘符（F1 反模式）：由 SystemDrive 派生。
        const std::string sysDrive = envValue(L"SystemDrive");
        if (!sysDrive.empty()) {
            const std::string fallback = sysDrive + "\\Program Files\\Common Files";
            addExisting(paths, fallback + "\\VST3");
            addExisting(paths, fallback + "\\CLAP");
            addExisting(paths, fallback + "\\VST2");
        }
    }

    // 2. %LOCALAPPDATA%\Programs\Common\VST3 / CLAP / VST2
    const std::string localApp = envValue(L"LOCALAPPDATA");
    if (!localApp.empty()) {
        addExisting(paths, localApp + "\\Programs\\Common\\VST3");
        addExisting(paths, localApp + "\\Programs\\Common\\CLAP");
        addExisting(paths, localApp + "\\Programs\\Common\\VST2");
    }

    // 3. VST2 传统目录：Program Files 与 Program Files (x86) 下的 VstPlugins
    const std::string programFiles = envValue(L"ProgramFiles");
    if (!programFiles.empty()) addExisting(paths, programFiles + "\\VstPlugins");
    const std::string programFilesX86 = envValue(L"ProgramFiles(x86)");
    if (!programFilesX86.empty()) addExisting(paths, programFilesX86 + "\\VstPlugins");

    // 4. 注册表登记的 VST2 路径（HKCU/HKLM × 32/64 位视图）
    addExisting(paths, readVst2RegistryPath(HKEY_CURRENT_USER, KEY_WOW64_64KEY));
    addExisting(paths, readVst2RegistryPath(HKEY_CURRENT_USER, KEY_WOW64_32KEY));
    addExisting(paths, readVst2RegistryPath(HKEY_LOCAL_MACHINE, KEY_WOW64_64KEY));
    addExisting(paths, readVst2RegistryPath(HKEY_LOCAL_MACHINE, KEY_WOW64_32KEY));

    return paths;
}

} // namespace auradsp
