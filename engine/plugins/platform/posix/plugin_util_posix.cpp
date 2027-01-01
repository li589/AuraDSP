// plugin_util_posix.cpp —— win32_util.h 的 POSIX 实现（二期阶段一）。
// 与 platform/win32/win32_util.cpp 对位；语义差异见 win32_util.h 头注。
#include "win32_util.h"

#include <cstdlib>
#include <cstring>
#include <cstdint>

namespace auradsp {

std::vector<std::string> defaultPluginSearchPaths() {
    std::vector<std::string> paths;
    if (const char* home = std::getenv("HOME")) {
        paths.push_back(std::string(home) + "/.vst3");
        paths.push_back(std::string(home) + "/.clap");
        paths.push_back(std::string(home) + "/.vst");
    }
    paths.push_back("/usr/lib/vst3");
    paths.push_back("/usr/local/lib/vst3");
    paths.push_back("/usr/lib/clap");
    paths.push_back("/usr/local/lib/clap");
    paths.push_back("/usr/lib/vst");
    paths.push_back("/usr/local/lib/vst");
    return paths;
}

std::string extractVendorFromPath(const std::string& filePath) {
    // 与 Win32 版同策略：父目录的父级名作厂商候选（粗略启发；
    // 元数据的正式来源是插件工厂信息，本函数只是回退）。
    std::error_code ec;
    fs::path parent = fs::path(filePath).parent_path().parent_path();
    if (parent.empty()) return std::string();
    return parent.filename().string();
}

int pluginBinaryBitness(const std::wstring& binaryPath) {
    const std::string path = wideToUtf8(binaryPath);
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) return 0;
    unsigned char ident[5] = {0};
    const size_t n = std::fread(ident, 1, 5, f);
    std::fclose(f);
    if (n < 5 || ident[0] != 0x7F || ident[1] != 'E' || ident[2] != 'L' ||
        ident[3] != 'F') {
        return 0;
    }
    if (ident[4] == 1) return 32;  // ELFCLASS32
    if (ident[4] == 2) return 64;  // ELFCLASS64
    return 0;
}

PluginBinaryArch pluginBinaryArch(const std::wstring& binaryPath) {
    const std::string path = wideToUtf8(binaryPath);
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) return PluginBinaryArch::Unknown;
    unsigned char h[20] = {0};
    const size_t n = std::fread(h, 1, sizeof(h), f);
    std::fclose(f);
    if (n < 20 || h[0] != 0x7F || h[1] != 'E' || h[2] != 'L' || h[3] != 'F') {
        return PluginBinaryArch::Unknown;
    }
    if (h[4] != 1 && h[4] != 2) return PluginBinaryArch::Unknown;
    const bool le = (h[5] == 1);
    if (!le && h[5] != 2) return PluginBinaryArch::Unknown;
    const uint16_t machine = le
        ? static_cast<uint16_t>(h[18] | (static_cast<uint16_t>(h[19]) << 8))
        : static_cast<uint16_t>((static_cast<uint16_t>(h[18]) << 8) | h[19]);
    switch (machine) {
        case 3:   return PluginBinaryArch::X86;    // EM_386
        case 62:  return PluginBinaryArch::X64;    // EM_X86_64
        case 183: return PluginBinaryArch::Arm64;  // EM_AARCH64
        default:  return PluginBinaryArch::Unknown;
    }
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
    if (arch == PluginBinaryArch::Unknown) return false;
    if (arch == hostNativeArch()) return true;
    // Linux x64 既有 32 位位桥（plugin_host_x86）：可执行性由 start() 的
    // X_OK 检查兜底，这里不把 x86 判成不可运行。
    return hostNativeArch() == PluginBinaryArch::X64 &&
           arch == PluginBinaryArch::X86;
}

/* 目标平台探测（2026-12-07）：与 Win32 版同语义。POSIX 宿主上扫到 PE
 * 或 Mach-O 插件时，位数探测同样是 0；必须区分「平台不同」与「32 位」
 * 「文件损坏」，否则用户会看到错误的 32 位提示。 */
PluginBinaryPlatform pluginBinaryPlatform(const std::wstring& binaryPath) {
    const std::string path = wideToUtf8(binaryPath);
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) return PluginBinaryPlatform::Unknown;
    unsigned char h[8] = {0};
    const size_t n = std::fread(h, 1, sizeof(h), f);
    std::fclose(f);

    if (n >= 2 && h[0] == 'M' && h[1] == 'Z') {
        return PluginBinaryPlatform::Windows;
    }
    if (n >= 4 && h[0] == 0x7F && h[1] == 'E' && h[2] == 'L' && h[3] == 'F') {
        return PluginBinaryPlatform::Linux;
    }
    if (n >= 4) {
        const std::uint32_t be =
            (static_cast<std::uint32_t>(h[0]) << 24) |
            (static_cast<std::uint32_t>(h[1]) << 16) |
            (static_cast<std::uint32_t>(h[2]) << 8) |
            static_cast<std::uint32_t>(h[3]);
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
#if defined(__APPLE__)
    return "macos";
#else
    /* Linux 与 Android 共用 ELF 口径：Android 上的 .so 插件与桌面 Linux
     * 同属 linux 目标平台，判定不应把二者互相标成「外来平台」。 */
    return "linux";
#endif
}

bool peHasVst2Entry(const std::wstring& binaryPath) {
    // PE 版解析导出表；POSIX 版解析 ELF 动态符号表，同口径：只读
    // 文件、零代码执行。走程序头（PT_DYNAMIC → DT_SYMTAB/DT_STRTAB；
    // 符号数取 DT_HASH 的 nchain，无 DT_HASH 时由 DT_GNU_HASH 桶链
    // 推导——发行版工具链默认只发 GNU 哈希），不依赖节头——strip
    // 后的 .so 节头可能不全，程序头恒在。查 VSTPluginMain / main
    // （与 PE 版的导出名集合一致）。
    const std::string path = wideToUtf8(binaryPath);
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) return false;
    std::fseek(f, 0, SEEK_END);
    const long fsize = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    // 上界比较必须走 int64_t：32 位进程里 long 只有 32 位，(1L << 31)
    // 溢出为负数会让一切正常文件都被判超限拒读（x86 宿主首跑实测：
    // 32 位 VST2 深扫全数回退快扫值，CI J3 抓到）。
    // PLG-33: cap whole-file read at 512MiB (was 2GiB).
    if (fsize < 64 || static_cast<int64_t>(fsize) > (static_cast<int64_t>(512) << 20)) {
        std::fclose(f);
        return false;
    }
    std::vector<unsigned char> buf(static_cast<size_t>(fsize));
    const bool readOk = std::fread(buf.data(), 1, buf.size(), f) == buf.size();
    std::fclose(f);
    if (!readOk) return false;
    const unsigned char* b = buf.data();
    const size_t n = buf.size();
    if (n < 52 || b[0] != 0x7F || b[1] != 'E' || b[2] != 'L' || b[3] != 'F') {
        return false;
    }
    const bool is64 = (b[4] == 2);
    if (b[4] != 1 && !is64) return false;
    const bool le = (b[5] == 1);
    if (!le) return false;  // 目标平台恒小端；大端 ELF 不在支持面

    auto rd16 = [&](size_t off) -> uint32_t {
        return static_cast<uint32_t>(b[off]) |
               (static_cast<uint32_t>(b[off + 1]) << 8);
    };
    auto rd32 = [&](size_t off) -> uint32_t {
        return rd16(off) | (static_cast<uint32_t>(rd16(off + 2)) << 16);
    };
    auto rd64 = [&](size_t off) -> uint64_t {
        return static_cast<uint64_t>(rd32(off)) |
               (static_cast<uint64_t>(rd32(off + 4)) << 32);
    };

    const uint64_t phoff = is64 ? rd64(32) : rd32(28);
    const uint32_t phentsize = rd16(is64 ? 54 : 42);
    const uint32_t phnum = rd16(is64 ? 56 : 44);
    if (phoff == 0 || phnum == 0 || phnum > 128 || phentsize < (is64 ? 56u : 32u)) {
        return false;
    }
    // PLG-33: overflow-safe program-header table bounds.
    if (phoff > n || static_cast<uint64_t>(phnum) * phentsize > n - phoff) {
        return false;
    }
    struct Seg { uint64_t vaddr, offset, filesz; };
    std::vector<Seg> loads;
    uint64_t dynOff = 0, dynSize = 0;
    for (uint32_t i = 0; i < phnum; ++i) {
        const size_t po = static_cast<size_t>(phoff) + i * phentsize;
        if (po + phentsize > n) return false;
        const uint32_t type = rd32(po);
        uint64_t off, vaddr, filesz;
        if (is64) {
            off = rd64(po + 8); vaddr = rd64(po + 16); filesz = rd64(po + 32);
        } else {
            off = rd32(po + 4); vaddr = rd32(po + 8); filesz = rd32(po + 16);
        }
        if (type == 1) {  // PT_LOAD
            loads.push_back({vaddr, off, filesz});
        } else if (type == 2) {  // PT_DYNAMIC
            dynOff = off; dynSize = filesz;
        }
    }
    if (dynOff == 0 || dynSize == 0) return false;
    if (dynOff > n || dynSize > n - dynOff) return false;  // PLG-33
    // PLG-33: bool+out so a legit file offset 0 is not the failure value.
    auto v2o = [&](uint64_t vaddr, uint64_t& out) -> bool {
        for (const Seg& s : loads) {
            if (vaddr >= s.vaddr && vaddr - s.vaddr < s.filesz) {
                out = s.offset + (vaddr - s.vaddr);
                return out < n;
            }
        }
        return false;
    };
    uint64_t symtab = 0, strtab = 0, strsz = 0, hash = 0, gnuHash = 0;
    const size_t dynEnt = is64 ? 16 : 8;
    for (uint64_t doff = dynOff; doff + dynEnt <= dynOff + dynSize && doff + dynEnt <= n;
         doff += dynEnt) {
        const int64_t tag = is64 ? static_cast<int64_t>(rd64(static_cast<size_t>(doff)))
                                 : static_cast<int32_t>(rd32(static_cast<size_t>(doff)));
        const uint64_t val = is64 ? rd64(static_cast<size_t>(doff) + 8)
                                  : rd32(static_cast<size_t>(doff) + 4);
        if (tag == 0) break;  // DT_NULL
        if (tag == 6) symtab = val;        // DT_SYMTAB
        else if (tag == 5) strtab = val;   // DT_STRTAB
        else if (tag == 10) strsz = val;   // DT_STRSZ
        else if (tag == 4) hash = val;     // DT_HASH
        else if (tag == 0x6ffffef5) gnuHash = val;  // DT_GNU_HASH
    }
    if (!symtab || !strtab || !strsz || (!hash && !gnuHash)) return false;
    uint64_t symOff = 0, strOff = 0;
    if (!v2o(symtab, symOff) || !v2o(strtab, strOff)) return false;
    if (strOff > n || strsz > n - strOff) return false;  // PLG-33
    uint32_t nsyms = 0;
    if (hash) {
        uint64_t hashOff = 0;
        if (!v2o(hash, hashOff) || hashOff + 8 > n) return false;
        nsyms = rd32(static_cast<size_t>(hashOff) + 4);  // nchain
    } else {
        // DT_GNU_HASH：符号数由桶链推导（取最大桶值后沿链走到
        // 链尾）。现代发行版工具链默认只发 GNU 哈希（无 DT_HASH），
        // 这是主路径而非边角。
        uint64_t gOff = 0;
        if (!v2o(gnuHash, gOff) || gOff + 16 > n) return false;
        const uint32_t nbuckets = rd32(static_cast<size_t>(gOff));
        const uint32_t symndx = rd32(static_cast<size_t>(gOff) + 4);
        const uint32_t bloomSize = rd32(static_cast<size_t>(gOff) + 8);
        if (nbuckets == 0 || nbuckets > (1u << 20)) return false;
        const uint64_t bucketsOff = gOff + 16 +
            static_cast<uint64_t>(bloomSize) * (is64 ? 8 : 4);
        if (bucketsOff + static_cast<uint64_t>(nbuckets) * 4 > n) return false;
        uint32_t maxSym = 0;
        for (uint32_t i = 0; i < nbuckets; ++i) {
            const uint32_t bv = rd32(static_cast<size_t>(bucketsOff) + i * 4);
            if (bv > maxSym) maxSym = bv;
        }
        if (maxSym < symndx) return false;
        // PLG-33: chain base must not underflow.
        if (bucketsOff + static_cast<uint64_t>(nbuckets) * 4 <
            static_cast<uint64_t>(symndx) * 4) return false;
        const uint64_t chainOff = bucketsOff +
            static_cast<uint64_t>(nbuckets) * 4 -
            static_cast<uint64_t>(symndx) * 4;
        uint32_t cur = maxSym;
        for (;;) {
            const uint64_t coff = chainOff + static_cast<uint64_t>(cur) * 4;
            if (coff + 4 > n) return false;
            const uint32_t cv = rd32(static_cast<size_t>(coff));
            ++cur;
            if (cv & 1u) break;
            if (cur > (1u << 20)) return false;
        }
        nsyms = cur;
    }
    if (nsyms == 0 || nsyms > (1u << 20)) return false;
    const size_t symEnt = is64 ? 24 : 16;
    for (uint32_t i = 0; i < nsyms; ++i) {
        const uint64_t soff = symOff + static_cast<uint64_t>(i) * symEnt;
        if (soff + symEnt > n) return false;
        const uint32_t nameOff = rd32(static_cast<size_t>(soff));
        if (nameOff == 0 || nameOff >= strsz) continue;
        const uint64_t noff = strOff + nameOff;
        if (noff >= n) continue;
        const size_t maxLen = static_cast<size_t>(
            std::min<uint64_t>(strsz - nameOff, n - noff));
        const char* name = reinterpret_cast<const char*>(b + noff);
        if (std::memchr(name, '\0', maxLen) == nullptr) continue;
        if (std::strcmp(name, "VSTPluginMain") == 0 ||
            std::strcmp(name, "main") == 0) {
            return true;
        }
    }
    return false;
}

// ELF 无 PE 版本资源对应物：返回空，元数据走工厂信息/路径回退。
std::string extractCompanyFromVersionInfo(const std::wstring&) {
    return std::string();
}
std::string extractProductVersionFromVersionInfo(const std::wstring&) {
    return std::string();
}
std::string extractVendorFromLegalCopyright(const std::wstring&) {
    return std::string();
}

// dlopen 的依赖解析走 DT_NEEDED/RPATH/LD_LIBRARY_PATH，无
// AddDllDirectory 对应物：空操作（插件依赖目录问题在 Linux 由
// 插件自身 rpath/打包解决，属打包议题而非宿主 API）。
void setupPluginDllDirectories(const std::string&) {}
void releasePluginDllDirectories(const std::string&) {}
size_t pluginDllDirectoryCount() { return 0; }
std::vector<std::string> pluginDllDirectoryList() { return {}; }
size_t pluginDllDirectoryRefs() { return 0; }

// 编辑器窗口辅助（ResizeDirectChildren / FlashEditorToFront）：
// 编辑器阶段（2026-11-04）：与 Win32 版同实现——两者都只用窗口
// 兼容 API（现已是 X11 真实现），逻辑逐行对等。
void ResizeDirectChildren(HWND hwnd) {
    RECT rc;
    if (!GetClientRect(hwnd, &rc)) return;
    const int cw = rc.right - rc.left;
    const int ch = rc.bottom - rc.top;
    HWND child = GetWindow(hwnd, GW_CHILD);
    while (child) {
        MoveWindow(child, 0, 0, cw, ch, TRUE);
        child = GetWindow(child, GW_HWNDNEXT);
    }
}

// Z16 对等：先 SetForegroundWindow，再 TOPMOST→NOTOPMOST 组合
// 抬升（X11 侧 SetWindowPos 的 z 序以 XRaiseWindow 实现，语义
// 近似——无常驻置顶概念，抬升后由窗口管理器正常管理）。
void FlashEditorToFront(HWND hwnd) {
    if (!hwnd || !IsWindow(hwnd)) return;
    SetForegroundWindow(hwnd);
    SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE);
}
void EnsureClapWindowClassRegistered() {}
void EnsureVst3WindowClassRegistered() {}
void EnsureVst2WindowClassRegistered() {}

} // namespace auradsp
