#pragma once

// DllSearch.h — 产品自有 DLL 的统一搜索口径（user 裁定 2026-12-02）。
//
// 布局前提：driver\ 子目录只放驱动（VAIO/ASIO 驱动、系统 APO 及其纪律版
// 引擎）；桥（vm/vaio/asio bridge 等）与引擎 DLL 放 App 同目录。
//
// 搜索顺序（以「App 目录」为锚，依次尝试，首个命中为准）：
//   ① 系统默认安装路径：%ProgramFiles%\AuraDSP（由系统环境变量推导，
//      不写死盘符字面量——旧版 `C:\Program Files\AuraDSP` 字面量在便携
//      解压版/非 C 盘安装时全部落空，属硬植入路径，2026-12-02 废止）；
//   ② App 同目录（锚点本身）；
//   ③ App 同目录下的 driver\ 子目录。
//
// 锚点定义：以调用方模块（DLL/EXE）所在目录为准；若该目录叶名为
// `driver`，锚点取其父级——这样住在 driver\ 里的 ASIO 驱动找根目录的
// 引擎、住在根目录的桥找引擎/驱动，都收敛到同一棵产品目录树。
//
// 定罪背景（2026-12-02）：开发机以 staging 的 driver\auraasio_driver.dll
// 注册 ASIO 驱动，旧候选只有「驱动同目录 + 写死 Program Files」，引擎在
// staging 根目录、两处皆空 → 驱动 fail-closed 直通：声道模式无效、逐声道
// 电平恒只有 FL/FR、频谱全灭。统一口径后锚点=staging 根目录，②即命中。
//
// 纪律（沿 2026-11-22 N4 反劫持裁定）：候选只许出现在产品自己的目录树
// 与系统默认安装根内；不设环境变量覆盖、不试宿主 EXE 目录、不试裸名
// （裸名走系统搜索序等于把选择权交给 PATH/CWD）、不留开发树相对路径。
// 全候选落空即装载失败、由调用方 fail-closed，不做任何全局搜索。

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <string>
#include <vector>

namespace auradll {

// 调用方模块句柄：以本头文件内联函数的地址反查其所属模块（即包含调用方
// 代码的 DLL/EXE），与 ASIO 引擎加载器既有的 GetThisModuleAddress 同法。
inline HMODULE ThisModule() {
    HMODULE h = nullptr;
    GetModuleHandleExW(
        GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
            GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
        reinterpret_cast<LPCWSTR>(&ThisModule), &h);
    return h;
}

// 模块所在目录（无尾随分隔符）；失败返回空串。h 为空时取宿主 EXE 目录。
inline std::wstring ModuleDir(HMODULE h) {
    wchar_t path[MAX_PATH * 2] = {0};
    const DWORD n = GetModuleFileNameW(
        h, path, (DWORD)(sizeof(path) / sizeof(path[0])));
    if (n == 0 || n >= (DWORD)(sizeof(path) / sizeof(path[0]))) return {};
    std::wstring s(path, n);
    const size_t k = s.find_last_of(L"\\/");
    return (k == std::wstring::npos) ? std::wstring() : s.substr(0, k);
}

inline std::wstring LeafName(const std::wstring& dir) {
    const size_t k = dir.find_last_of(L"\\/");
    return (k == std::wstring::npos) ? dir : dir.substr(k + 1);
}

inline std::wstring ParentDir(const std::wstring& dir) {
    const size_t k = dir.find_last_of(L"\\/");
    return (k == std::wstring::npos) ? std::wstring() : dir.substr(0, k);
}

inline bool LeafIsDriver(const std::wstring& dir) {
    const std::wstring leaf = LeafName(dir);
    if (leaf.size() != 6) return false;
    const wchar_t want[6] = {L'd', L'r', L'i', L'v', L'e', L'r'};
    for (size_t i = 0; i < 6; ++i) {
        wchar_t c = leaf[i];
        if (c >= L'A' && c <= L'Z') c = (wchar_t)(c - L'A' + L'a');
        if (c != want[i]) return false;
    }
    return true;
}

// App 目录锚点：模块目录本身；模块住在 driver\ 里时取父级。
inline std::wstring AnchorAppDir(HMODULE self) {
    std::wstring dir = ModuleDir(self);
    if (dir.empty()) return dir;
    if (LeafIsDriver(dir)) {
        std::wstring parent = ParentDir(dir);
        if (!parent.empty()) return parent;
    }
    return dir;
}

// 系统默认安装路径：%ProgramFiles%\AuraDSP；环境变量缺失返回空串。
inline std::wstring SystemInstallDir() {
    wchar_t buf[MAX_PATH * 2] = {0};
    const DWORD n = GetEnvironmentVariableW(
        L"ProgramFiles", buf, (DWORD)(sizeof(buf) / sizeof(buf[0])));
    if (n == 0 || n >= (DWORD)(sizeof(buf) / sizeof(buf[0]))) return {};
    return std::wstring(buf, n) + L"\\AuraDSP";
}

// 统一候选清单（顺序即裁定顺序 ①②③，去重，跳过空基目录）。
// fileName 只给文件名（如 L"auradsp_engine.dll"），不带任何路径分隔符。
inline std::vector<std::wstring> LibraryCandidates(HMODULE self,
                                                   const wchar_t* fileName) {
    std::vector<std::wstring> out;
    if (!fileName || !*fileName) return out;
    const std::wstring anchor = AnchorAppDir(self);
    const std::wstring bases[3] = {SystemInstallDir(), anchor,
                                   anchor.empty() ? std::wstring()
                                                  : anchor + L"\\driver"};
    for (const auto& base : bases) {
        if (base.empty()) continue;
        const std::wstring full = base + L"\\" + fileName;
        bool dup = false;
        for (const auto& e : out)
            if (e == full) dup = true;
        if (!dup) out.push_back(full);
    }
    return out;
}

}  // namespace auradll
