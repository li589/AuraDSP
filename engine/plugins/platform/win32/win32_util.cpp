#include "win32_util.h"

#include "debug_log.h"  // E5/P-027：厂商/版本提取异常路径留痕

#include <windows.h>
#include <winver.h>
#pragma comment(lib, "version.lib")
#include <shlobj.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <map>
#include <mutex>
#include <vector>

namespace auradsp {
namespace {

/// 扩展名大小写不敏感比较（lowerExt 必须已是小写）。
static bool extensionEqualsCI(const fs::path& p, const char* lowerExt) {
    std::string ext = p.extension().string();
    std::transform(ext.begin(), ext.end(), ext.begin(), ::tolower);
    return ext == lowerExt;
}

/// 读取 PE 头的 IMAGE_FILE_MACHINE。无法解析（非 PE / 读失败）返回 0。
static WORD peMachineType(const std::wstring& binaryPath) {
    std::ifstream f(binaryPath, std::ios::binary);
    if (!f) return 0;
    IMAGE_DOS_HEADER dos{};
    f.read(reinterpret_cast<char*>(&dos), sizeof(dos));
    if (!f || dos.e_magic != IMAGE_DOS_SIGNATURE) return 0;
    if (dos.e_lfanew <= 0) return 0;
    f.seekg(static_cast<std::streamoff>(dos.e_lfanew));
    DWORD signature = 0;
    f.read(reinterpret_cast<char*>(&signature), sizeof(signature));
    if (!f || signature != IMAGE_NT_SIGNATURE) return 0;
    WORD machine = 0;
    f.read(reinterpret_cast<char*>(&machine), sizeof(machine));
    if (!f) return 0;
    return machine;
}

} // namespace

std::string extractVendorFromPath(const std::string& filePath) {
    try {
        fs::path p(filePath);
        while (p.has_filename() && (extensionEqualsCI(p, ".vst3") || extensionEqualsCI(p, ".clap") ||
               extensionEqualsCI(p, ".dll") || extensionEqualsCI(p, ".so") ||
               extensionEqualsCI(p, ".vst") ||
               p.filename() == "Contents" || p.filename() == "x86_64-win" ||
               p.filename() == "x86-win" || p.filename() == "arm64-win" ||
               p.filename() == "Resources")) {
            p = p.parent_path();
        }

        while (p.has_filename()) {
            std::string folderName = p.filename().string();
            std::string lowerName = folderName;
            std::transform(lowerName.begin(), lowerName.end(), lowerName.begin(), ::tolower);

            if (lowerName != "vst3" && lowerName != "clap" && lowerName != "common files" &&
                lowerName != "plugins" && lowerName != "vstplugins" && lowerName != "program files" &&
                lowerName != "program files (x86)" && lowerName != "steinberg" && !lowerName.empty() &&
                folderName.back() != ':') {
                return folderName;
            }
            p = p.parent_path();
        }
    } catch (...) {
        /* [PATCHED-AuraDSP P-027 E5] 异常路径留痕：此前把"读失败"与"字段不存在"
         * 静默合并为空串。兜底链语义保持不变（异常仍按缺失继续降级，终点
         * "Unknown"），但 PE 解析抛异常（缓冲分配失败等）从此可观测。WARN 仅
         * Debug 构建落盘——Release 按设计剥离（B-1 门禁：Release DLL 零调试串），
         * 这是 P2 的刻意权衡，不是遗漏。 */
        AURADSP_WARN_S("[DBG PE] vendor/version 提取异常: extractVendorFromPath path="
                       << filePath);
    }
    return "";
}

PluginBinaryArch pluginBinaryArch(const std::wstring& binaryPath) {
    const WORD m = peMachineType(binaryPath);
    if (m == IMAGE_FILE_MACHINE_I386) return PluginBinaryArch::X86;
    if (m == IMAGE_FILE_MACHINE_AMD64) return PluginBinaryArch::X64;
    if (m == IMAGE_FILE_MACHINE_ARM64) return PluginBinaryArch::Arm64;
    return PluginBinaryArch::Unknown;
}

const char* pluginBinaryArchName(PluginBinaryArch arch) {
    switch (arch) {
        case PluginBinaryArch::X86:   return "x86";
        case PluginBinaryArch::X64:   return "x64";
        case PluginBinaryArch::Arm64: return "arm64";
        default:                      return "";
    }
}

PluginBinaryArch hostNativeArch() {
    return pluginArchForHostArch(hostNativeHostArch());
}

const char* hostNativeArchName() {
    return pluginBinaryArchName(hostNativeArch());
}

bool hostArchRunnable(PluginBinaryArch arch) {
    // 可运行性取决于 OS 原生架构，而不是当前进程架构：ARM64 Windows 上的
    // x64 引擎进程仍可拉起原生 ARM64 宿主（plugin_host_arm64.exe）。
    SYSTEM_INFO si{};
    GetNativeSystemInfo(&si);
    PluginBinaryArch osArch = hostNativeArch();
    switch (si.wProcessorArchitecture) {
        case PROCESSOR_ARCHITECTURE_ARM64: osArch = PluginBinaryArch::Arm64; break;
        case PROCESSOR_ARCHITECTURE_AMD64: osArch = PluginBinaryArch::X64; break;
        case PROCESSOR_ARCHITECTURE_INTEL: osArch = PluginBinaryArch::X86; break;
        default: break;
    }
    switch (arch) {
        case PluginBinaryArch::X86:
            return true;  // x86 可在 x86 / x64 / ARM64 Windows 运行
        case PluginBinaryArch::X64:
            return osArch == PluginBinaryArch::X64 ||
                   osArch == PluginBinaryArch::Arm64;
        case PluginBinaryArch::Arm64:
            return osArch == PluginBinaryArch::Arm64;
        default:
            return false;
    }
}

/// 由 PE 头判定位数（32 / 64 / 0）。ARM64 与 AMD64 同为 64 位；
/// 架构区分走 pluginBinaryArch()。
int pluginBinaryBitness(const std::wstring& binaryPath) {
    switch (pluginBinaryArch(binaryPath)) {
        case PluginBinaryArch::X86:   return 32;
        case PluginBinaryArch::X64:
        case PluginBinaryArch::Arm64: return 64;
        default:                      return 0;
    }
}

/* 目标平台探测（2026-12-07）：只看文件头 magic。
 * 在 Windows 上，ELF / Mach-O 插件的位数探测同样是 0——若不区分类别，
 * 用户会被告知「32 位不兼容」，而实际问题是他把别的平台的包放进了扫描
 * 目录。这里把「Windows 之外」的事实交给上层生成准确文案。 */
PluginBinaryPlatform pluginBinaryPlatform(const std::wstring& binaryPath) {
    std::ifstream f(binaryPath, std::ios::binary);
    if (!f) return PluginBinaryPlatform::Unknown;
    unsigned char h[8] = {0};
    f.read(reinterpret_cast<char*>(h), sizeof(h));
    const std::streamsize n = f.gcount();

    if (n >= 2 && h[0] == 'M' && h[1] == 'Z') {
        return PluginBinaryPlatform::Windows;
    }
    if (n >= 4 && h[0] == 0x7F && h[1] == 'E' && h[2] == 'L' && h[3] == 'F') {
        return PluginBinaryPlatform::Linux;   // ELF（Linux / Android）
    }
    if (n >= 4) {
        const std::uint32_t be =
            (static_cast<std::uint32_t>(h[0]) << 24) |
            (static_cast<std::uint32_t>(h[1]) << 16) |
            (static_cast<std::uint32_t>(h[2]) << 8) |
            static_cast<std::uint32_t>(h[3]);
        /* thin: MH_MAGIC/MH_MAGIC_64 及其字节序翻转；
         * fat : FAT_MAGIC/FAT_CIGAM。两种字节序都要认，否则 Intel 机器
         * 上的 arm64 通用包会被当成 Unknown。 */
        if (be == 0xFEEDFACEu || be == 0xFEEDFACFu || be == 0xCEFAEDFEu ||
            be == 0xCFFAEDFEu || be == 0xCAFEBABEu || be == 0xBEBAFECAu) {
            return PluginBinaryPlatform::MacOS;
        }
    }
    return PluginBinaryPlatform::Unknown;
}

const char* pluginBinaryPlatformName(PluginBinaryPlatform platform) {
    switch (platform) {
        case PluginBinaryPlatform::Windows: return "windows";
        case PluginBinaryPlatform::Linux:   return "linux";
        case PluginBinaryPlatform::MacOS:   return "macos";
        default:                            return "";
    }
}

const char* hostBinaryPlatformName() {
    return "windows";
}

namespace {

bool readExactAt(std::ifstream& f, std::uint64_t off, void* buf, std::size_t n) {
    f.clear();
    f.seekg(static_cast<std::streamoff>(off));
    if (!f) return false;
    f.read(reinterpret_cast<char*>(buf), static_cast<std::streamsize>(n));
    return static_cast<std::size_t>(f.gcount()) == n;
}

std::uint64_t peRvaToOffset(const std::vector<IMAGE_SECTION_HEADER>& sections, std::uint32_t rva) {
    for (const auto& s : sections) {
        const std::uint32_t start = s.VirtualAddress;
        const std::uint32_t span = s.Misc.VirtualSize ? s.Misc.VirtualSize : s.SizeOfRawData;
        if (span == 0) continue;
        if (rva >= start && rva < start + span) {
            return static_cast<std::uint64_t>(s.PointerToRawData) + (rva - start);
        }
    }
    return 0;
}

} // namespace

bool peHasVst2Entry(const std::wstring& binaryPath) {
    // 2026-11-03：VST2 没有 bundle，扫描目录下每个 .dll 都可能是插件，
    // 也可能是同目录的依赖库。这里只解析 PE 导出表，不 LoadLibrary，
    // 既避免普通 DLL 的 DllMain 副作用，也避免为过滤付出加载成本。
    std::ifstream f(binaryPath, std::ios::binary);
    if (!f) return false;

    IMAGE_DOS_HEADER dos{};
    if (!readExactAt(f, 0, &dos, sizeof(dos)) || dos.e_magic != IMAGE_DOS_SIGNATURE ||
        dos.e_lfanew <= 0) {
        return false;
    }
    DWORD signature = 0;
    if (!readExactAt(f, static_cast<std::uint64_t>(dos.e_lfanew), &signature, sizeof(signature)) ||
        signature != IMAGE_NT_SIGNATURE) {
        return false;
    }
    IMAGE_FILE_HEADER fileHeader{};
    if (!readExactAt(f, static_cast<std::uint64_t>(dos.e_lfanew) + sizeof(DWORD), &fileHeader,
                     sizeof(fileHeader))) {
        return false;
    }
    if (fileHeader.NumberOfSections == 0 || fileHeader.NumberOfSections > 96) return false;

    const std::uint64_t optOff = static_cast<std::uint64_t>(dos.e_lfanew) + sizeof(DWORD) +
                                 sizeof(IMAGE_FILE_HEADER);
    WORD optMagic = 0;
    if (!readExactAt(f, optOff, &optMagic, sizeof(optMagic))) return false;

    IMAGE_DATA_DIRECTORY exportDir{};
    if (optMagic == IMAGE_NT_OPTIONAL_HDR64_MAGIC) {
        IMAGE_OPTIONAL_HEADER64 oh{};
        if (!readExactAt(f, optOff, &oh, sizeof(oh))) return false;
        exportDir = oh.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT];
    } else if (optMagic == IMAGE_NT_OPTIONAL_HDR32_MAGIC) {
        IMAGE_OPTIONAL_HEADER32 oh{};
        if (!readExactAt(f, optOff, &oh, sizeof(oh))) return false;
        exportDir = oh.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT];
    } else {
        return false;
    }
    if (exportDir.VirtualAddress == 0 || exportDir.Size == 0) return false;

    std::vector<IMAGE_SECTION_HEADER> sections(fileHeader.NumberOfSections);
    const std::uint64_t sectionOff = optOff + fileHeader.SizeOfOptionalHeader;
    if (!readExactAt(f, sectionOff, sections.data(),
                     sections.size() * sizeof(IMAGE_SECTION_HEADER))) {
        return false;
    }

    const std::uint64_t exportOff = peRvaToOffset(sections, exportDir.VirtualAddress);
    if (exportOff == 0) return false;
    IMAGE_EXPORT_DIRECTORY exportTable{};
    if (!readExactAt(f, exportOff, &exportTable, sizeof(exportTable))) return false;
    if (exportTable.NumberOfNames == 0 || exportTable.NumberOfNames > 65535) return false;

    const std::uint64_t namesOff = peRvaToOffset(sections, exportTable.AddressOfNames);
    if (namesOff == 0) return false;
    for (DWORD i = 0; i < exportTable.NumberOfNames; ++i) {
        DWORD nameRva = 0;
        if (!readExactAt(f, namesOff + static_cast<std::uint64_t>(i) * sizeof(DWORD), &nameRva,
                         sizeof(nameRva)) ||
            nameRva == 0) {
            continue;
        }
        const std::uint64_t nameOff = peRvaToOffset(sections, nameRva);
        if (nameOff == 0) continue;
        char name[64] = {};
        if (!readExactAt(f, nameOff, name, sizeof(name) - 1)) continue;
        name[sizeof(name) - 1] = '\0';
        if (std::strcmp(name, "VSTPluginMain") == 0 || std::strcmp(name, "main") == 0) {
            return true;
        }
    }
    return false;
}

std::string extractCompanyFromVersionInfo(const std::wstring& binaryPath) {
    try {
        DWORD dummy = 0;
        DWORD size = GetFileVersionInfoSizeW(binaryPath.c_str(), &dummy);
        if (size == 0) return "";
        std::vector<BYTE> buffer(size);
        if (!GetFileVersionInfoW(binaryPath.c_str(), 0, size, buffer.data())) return "";

        struct LANGANDCODEPAGE {
            WORD wLanguage;
            WORD wCodePage;
        } *lpTranslate = nullptr;
        UINT cbTranslate = 0;
        if (VerQueryValueW(buffer.data(), L"\\VarFileInfo\\Translation", reinterpret_cast<LPVOID*>(&lpTranslate), &cbTranslate) &&
            cbTranslate >= sizeof(LANGANDCODEPAGE) && lpTranslate != nullptr) {
            for (unsigned int i = 0; i < (cbTranslate / sizeof(LANGANDCODEPAGE)); i++) {
                wchar_t subBlock[64];
                swprintf_s(subBlock, L"\\StringFileInfo\\%04x%04x\\CompanyName", lpTranslate[i].wLanguage, lpTranslate[i].wCodePage);
                LPWSTR companyName = nullptr;
                UINT companyLen = 0;
                if (VerQueryValueW(buffer.data(), subBlock, reinterpret_cast<LPVOID*>(&companyName), &companyLen) &&
                    companyLen > 0 && companyName && companyName[0] != L'\0') {
                    std::string comp = wideToUtf8(companyName);
                    if (!comp.empty()) return comp;
                }
            }
        }

        static const wchar_t* const defaultSubBlocks[] = {
            L"\\StringFileInfo\\040904b0\\CompanyName",
            L"\\StringFileInfo\\040904E4\\CompanyName",
            L"\\StringFileInfo\\000004b0\\CompanyName",
            L"\\StringFileInfo\\04090000\\CompanyName"
        };
        for (const auto* sb : defaultSubBlocks) {
            LPWSTR companyName = nullptr;
            UINT companyLen = 0;
            if (VerQueryValueW(buffer.data(), sb, reinterpret_cast<LPVOID*>(&companyName), &companyLen) &&
                companyLen > 0 && companyName && companyName[0] != L'\0') {
                std::string comp = wideToUtf8(companyName);
                if (!comp.empty()) return comp;
            }
        }
    } catch (...) {
        /* [PATCHED-AuraDSP P-027 E5] 异常路径留痕：此前把"读失败"与"字段不存在"
         * 静默合并为空串。兜底链语义保持不变（异常仍按缺失继续降级，终点
         * "Unknown"），但 PE 解析抛异常（缓冲分配失败等）从此可观测。WARN 仅
         * Debug 构建落盘——Release 按设计剥离（B-1 门禁：Release DLL 零调试串），
         * 这是 P2 的刻意权衡，不是遗漏。 */
        AURADSP_WARN_S("[DBG PE] vendor/version 提取异常: extractCompanyFromVersionInfo path="
                       << wideToUtf8(binaryPath));
    }
    return "";
}

std::string extractProductVersionFromVersionInfo(const std::wstring& binaryPath) {
    try {
        DWORD dummy = 0;
        DWORD size = GetFileVersionInfoSizeW(binaryPath.c_str(), &dummy);
        if (size == 0) return "";
        std::vector<BYTE> buffer(size);
        if (!GetFileVersionInfoW(binaryPath.c_str(), 0, size, buffer.data())) return "";

        static const wchar_t* const defaultSubBlocks[] = {
            L"\\StringFileInfo\\040904b0\\ProductVersion",
            L"\\StringFileInfo\\040904E4\\ProductVersion",
            L"\\StringFileInfo\\000004b0\\ProductVersion",
            L"\\StringFileInfo\\040904b0\\FileVersion"
        };
        for (const auto* sb : defaultSubBlocks) {
            LPWSTR ver = nullptr;
            UINT verLen = 0;
            if (VerQueryValueW(buffer.data(), sb, reinterpret_cast<LPVOID*>(&ver), &verLen) &&
                verLen > 0 && ver && ver[0] != L'\0') {
                std::string v = wideToUtf8(ver);
                if (!v.empty()) return v;
            }
        }
    } catch (...) {
        /* [PATCHED-AuraDSP P-027 E5] 异常路径留痕：此前把"读失败"与"字段不存在"
         * 静默合并为空串。兜底链语义保持不变（异常仍按缺失继续降级，终点
         * "Unknown"），但 PE 解析抛异常（缓冲分配失败等）从此可观测。WARN 仅
         * Debug 构建落盘——Release 按设计剥离（B-1 门禁：Release DLL 零调试串），
         * 这是 P2 的刻意权衡，不是遗漏。 */
        AURADSP_WARN_S("[DBG PE] vendor/version 提取异常: extractProductVersionFromVersionInfo path="
                       << wideToUtf8(binaryPath));
    }
    return "";
}

std::string extractVendorFromLegalCopyright(const std::wstring& binaryPath) {
    try {
        DWORD dummy = 0;
        DWORD size = GetFileVersionInfoSizeW(binaryPath.c_str(), &dummy);
        if (size == 0) return "";
        std::vector<BYTE> buffer(size);
        if (!GetFileVersionInfoW(binaryPath.c_str(), 0, size, buffer.data())) return "";

        static const wchar_t* const defaultSubBlocks[] = {
            L"\\StringFileInfo\\040904b0\\LegalCopyright",
            L"\\StringFileInfo\\040904E4\\LegalCopyright",
            L"\\StringFileInfo\\000004b0\\LegalCopyright",
            L"\\StringFileInfo\\04090000\\LegalCopyright"
        };
        for (const auto* sb : defaultSubBlocks) {
            LPWSTR copyText = nullptr;
            UINT copyLen = 0;
            if (VerQueryValueW(buffer.data(), sb, reinterpret_cast<LPVOID*>(&copyText), &copyLen) &&
                copyLen > 0 && copyText && copyText[0] != L'\0') {
                std::string comp = wideToUtf8(copyText);
                if (!comp.empty()) {
                    std::string clean = comp;
                    const char* prefixes[] = {"Copyright (C) ", "Copyright (c) ", "Copyright ", "\xc2\xa9 "};
                    for (const char* pfx : prefixes) {
                        size_t pos = clean.find(pfx);
                        if (pos != std::string::npos) {
                            clean = clean.substr(pos + std::strlen(pfx));
                            break;
                        }
                    }
                    while (clean.size() >= 5 && isdigit((unsigned char)clean[0]) && isdigit((unsigned char)clean[1]) &&
                           isdigit((unsigned char)clean[2]) && isdigit((unsigned char)clean[3]) && (clean[4] == ' ' || clean[4] == '-')) {
                        clean = clean.substr(5);
                    }
                    if (!clean.empty()) return clean;
                    return comp;
                }
            }
        }
    } catch (...) {
        /* [PATCHED-AuraDSP P-027 E5] 异常路径留痕：此前把"读失败"与"字段不存在"
         * 静默合并为空串。兜底链语义保持不变（异常仍按缺失继续降级，终点
         * "Unknown"），但 PE 解析抛异常（缓冲分配失败等）从此可观测。WARN 仅
         * Debug 构建落盘——Release 按设计剥离（B-1 门禁：Release DLL 零调试串），
         * 这是 P2 的刻意权衡，不是遗漏。 */
        AURADSP_WARN_S("[DBG PE] vendor/version 提取异常: extractVendorFromLegalCopyright path="
                       << wideToUtf8(binaryPath));
    }
    return "";
}

/* F1（2026-10-24）：插件依赖 DLL 搜索目录的通用化实现。
 *
 * 原实现只服务 iZotope：`if (path 含 izotope|ozone) { 6 条 C:\Program Files\
 * iZotope\Ozone 12\... 字面量目录 }`。四个脆点：版本钉死（升 13 即失效）、
 * 盘符钉死（装 D 盘/Program Files (x86) 无效）、子串误判（C:\Users\ozone\…
 * 也命中）、**cookie 丢弃 + 每次 showEditor 再调一次** → 进程搜索路径单调
 * 增长，后续插件解析同名 DLL 可能绑到别人的私有副本（ABI 不匹配 → 崩溃）。
 *
 * 现在：① 插件目录 + 父目录 + 常见子目录（win64/Cores/bin/x64/lib/lib64）
 * ② 环境变量 AURADSP_PLUGIN_DLL_DIRS（分号分隔，客服/用户可配）
 * ③ cookie 记账 + 引用计数，插件卸载时 RemoveDllDirectory 回收。
 * iZotope（及其它把依赖放安装根而非 bundle 内的厂商）由 ① 自然覆盖，代码
 * 不再认识任何厂商名。 */
namespace {

struct DllDirEntry {
    DLL_DIRECTORY_COOKIE cookie = nullptr;
    int refs = 0;      // 引用计数：同一目录可能被多个插件共用
    bool permanent = false;  // 环境变量目录：进程级，不随插件卸载回收
};

struct DllDirState {
    std::mutex mutex;
    bool defaultsSet = false;
    bool envParsed = false;
    std::map<std::string, DllDirEntry> dirs;                 // 小写路径 → cookie/引用数
    // PLG-11: holder count per plugin path -- two instances of the same
    // plugin each hold; directories are removed only when the last
    // holder releases (previously first release stripped them).
    struct PluginHold { int holders = 0; std::vector<std::string> dirs; };
    std::map<std::string, PluginHold> byPlugin;
};

DllDirState& dllDirState() {
    static DllDirState s;  // 有意泄漏：进程退出阶段 Win32 目录已无意义，避免静态析构序问题
    return s;
}

std::string lowerKey(const std::wstring& w) {
    std::string key = wideToUtf8(w);
    std::transform(key.begin(), key.end(), key.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return key;
}

std::string trimAscii(const std::string& s) {
    size_t b = 0, e = s.size();
    while (b < e && (s[b] == ' ' || s[b] == '\t' || s[b] == '"')) ++b;
    while (e > b && (s[e - 1] == ' ' || s[e - 1] == '\t' || s[e - 1] == '"')) --e;
    return s.substr(b, e - b);
}

/// 登记一个目录（已登记则只加引用）。调用方必须持锁。
void addDirLocked(DllDirState& st, const std::wstring& wdir, const std::string& pluginKey,
                  bool permanent) {
    std::error_code ec;
    if (!fs::is_directory(fs::path(wdir), ec) || ec) return;
    const std::string key = lowerKey(wdir);
    auto it = st.dirs.find(key);
    if (it != st.dirs.end()) {
        it->second.refs++;
        if (!permanent) st.byPlugin[pluginKey].dirs.push_back(key);
        return;
    }
    DLL_DIRECTORY_COOKIE cookie = AddDllDirectory(wdir.c_str());
    if (!cookie) return;
    st.dirs[key] = DllDirEntry{cookie, 1, permanent};
    if (!permanent) st.byPlugin[pluginKey].dirs.push_back(key);
}

/// 环境变量 AURADSP_PLUGIN_DLL_DIRS（分号分隔）——进程级永久目录。持锁调用。
void parseEnvDirsLocked(DllDirState& st) {
    if (st.envParsed) return;
    st.envParsed = true;
    wchar_t buf[4096] = {};
    const DWORD n = GetEnvironmentVariableW(L"AURADSP_PLUGIN_DLL_DIRS", buf,
                                           (DWORD)(sizeof(buf) / sizeof(buf[0])));
    if (n == 0 || n >= sizeof(buf) / sizeof(buf[0])) return;
    std::wstring all(buf, n);
    size_t start = 0;
    while (start <= all.size()) {
        size_t sep = all.find(L';', start);
        std::wstring one = all.substr(start, sep == std::wstring::npos ? std::wstring::npos : sep - start);
        if (!one.empty()) addDirLocked(st, one, "__env__", true);
        if (sep == std::wstring::npos) break;
        start = sep + 1;
    }
}

}  // namespace

void setupPluginDllDirectories(const std::string& pluginPath) {
    try {
        DllDirState& st = dllDirState();
        std::lock_guard<std::mutex> lock(st.mutex);
        if (!st.defaultsSet) {
            SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_DEFAULT_DIRS | LOAD_LIBRARY_SEARCH_USER_DIRS);
            st.defaultsSet = true;
        }
        parseEnvDirsLocked(st);

        const std::wstring wpath = utf8ToWide(pluginPath);
        if (wpath.empty()) return;
        const std::string pluginKey = lowerKey(wpath);
        auto existing = st.byPlugin.find(pluginKey);
        if (existing != st.byPlugin.end()) {
            existing->second.holders++;  // PLG-11: another instance holds
            return;
        }

        fs::path p(wpath);
        std::error_code ec;
        fs::path dir = (fs::is_directory(p, ec) && !ec) ? p : p.parent_path();
        if (dir.empty()) return;
        fs::path parent = dir.parent_path();

        // ① 插件目录 + 父目录（iZotope/Ozone 这类把依赖放安装根的厂商由此覆盖）
        addDirLocked(st, dir.wstring(), pluginKey, false);
        if (!parent.empty()) addDirLocked(st, parent.wstring(), pluginKey, false);
        // ② 常见依赖子目录（相对插件目录与安装根各扫一遍，只加真实存在的）
        static const wchar_t* const kSubDirs[] = {L"win64", L"Cores", L"bin",
                                                  L"x64", L"lib", L"lib64"};
        for (const auto* sub : kSubDirs) {
            addDirLocked(st, (dir / sub).wstring(), pluginKey, false);
            if (!parent.empty()) {
                addDirLocked(st, (parent / sub).wstring(), pluginKey, false);
            }
        }
        st.byPlugin[pluginKey].holders = 1;
    } catch (...) {
    }
}

void releasePluginDllDirectories(const std::string& pluginPath) {
    try {
        if (pluginPath.empty()) return;
        DllDirState& st = dllDirState();
        std::lock_guard<std::mutex> lock(st.mutex);
        const std::string pluginKey = lowerKey(utf8ToWide(pluginPath));
        auto it = st.byPlugin.find(pluginKey);
        if (it == st.byPlugin.end()) return;
        if (--it->second.holders > 0) return;  // PLG-11: still held
        for (const auto& dirKey : it->second.dirs) {
            auto d = st.dirs.find(dirKey);
            if (d == st.dirs.end()) continue;
            if (d->second.permanent) continue;   // 环境变量目录不回收
            if (--d->second.refs <= 0) {
                if (d->second.cookie) RemoveDllDirectory(d->second.cookie);
                st.dirs.erase(d);
            }
        }
        st.byPlugin.erase(it);
    } catch (...) {
    }
}

size_t pluginDllDirectoryCount() {
    DllDirState& st = dllDirState();
    std::lock_guard<std::mutex> lock(st.mutex);
    return st.dirs.size();
}

std::vector<std::string> pluginDllDirectoryList() {
    DllDirState& st = dllDirState();
    std::lock_guard<std::mutex> lock(st.mutex);
    std::vector<std::string> out;
    out.reserve(st.dirs.size());
    for (const auto& kv : st.dirs) out.push_back(kv.first);
    return out;
}

size_t pluginDllDirectoryRefs() {
    DllDirState& st = dllDirState();
    std::lock_guard<std::mutex> lock(st.mutex);
    size_t total = 0;
    for (const auto& kv : st.dirs) total += (size_t)kv.second.refs;
    return total;
}

}  // namespace auradsp
