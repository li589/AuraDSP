#pragma once
// win32_util.h —— POSIX 平台对应物（二期阶段一，2026-11-02）。
//
// 与 platform/win32/win32_util.h 同名同签名：插件层各源文件以裸名
// include 本头，构建按平台把 platform/win32 或 platform/posix 放进
// include 路径（二选一），源码零改动。语义按 Linux 重表达：
//   - 路径原生 UTF-8，宽字符仅作编解码过桥（Linux wchar_t 为
//     UTF-32）；
//   - 位数探测 pluginBinaryBitness 改判 ELF class（与双宿主架构的
//     位数路由同语义）；
//   - PE 版本资源在 ELF 无对应物，三个提取函数返回空——插件
//     元数据的主路径是加载后查工厂信息（CLAP/VST3 皆然），本组
//     函数在 Windows 也只是预加载富化，缺失不改变元数据正确性；
//   - DLL 搜索目录在 dlopen 语义下为空操作（依赖解析走
//     DT_NEEDED/RPATH，与 AddDllDirectory 无对应关系）；
//   - 默认搜索路径返回 Linux 插件目录（与 App 侧预置目录对齐）。
#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <string>
#include <vector>

#include "plugin_host_arch.h"
#include "win32_compat.h"

namespace fs = std::filesystem;

namespace auradsp {

constexpr UINT_PTR kSizeSettleTimerId = 0x4143;  // 与 Win32 版同值
constexpr UINT_PTR kEditorIdleTimerId = 0x4144;  // 与 Win32 版同值

// 编辑器存活查询（状态轮询专用）：绝不阻塞。POSIX 垫片的窗口表
// 全局锁可被 GUI 分发/插件回调占用，阻塞查询会把音频 isolate 的
// 状态轮询拖死（2026-12-09 死锁定罪）；争用时按在册回答。
// Win32 版即 IsWindow 本身（系统调用、无全局锁）。
inline bool isWindowAliveNonBlocking(HWND hwnd) {
    return guiX11IsWindowAlive(hwnd);
}

// UTF-8 ↔ UTF-32（Linux wchar_t）逐码点转换。
inline std::wstring utf8ToWide(const std::string& utf8) {
    // PLG-74: strict UTF-8 validation; invalid/overlong/surrogate
    // sequences become U+FFFD (advance one byte) instead of decoding
    // garbage code points from unchecked continuation bytes.
    std::wstring out;
    for (size_t i = 0; i < utf8.size();) {
        unsigned char c = static_cast<unsigned char>(utf8[i]);
        if (c < 0x80) { out.push_back(static_cast<wchar_t>(c)); ++i; continue; }
        size_t n = (c & 0xE0) == 0xC0 ? 2 : (c & 0xF0) == 0xE0 ? 3 : (c & 0xF8) == 0xF0 ? 4 : 0;
        uint32_t cp = n == 2 ? (c & 0x1F) : n == 3 ? (c & 0x0F) : n == 4 ? (c & 0x07) : 0;
        bool ok = n > 0 && i + n <= utf8.size();
        for (size_t k = 1; ok && k < n; ++k) {
            unsigned char cc = static_cast<unsigned char>(utf8[i + k]);
            if ((cc & 0xC0) != 0x80) ok = false;
            else cp = (cp << 6) | (cc & 0x3F);
        }
        if (ok) {
            const uint32_t minCp = n == 2 ? 0x80 : n == 3 ? 0x800 : 0x10000;
            ok = cp >= minCp && cp <= 0x10FFFF && !(cp >= 0xD800 && cp <= 0xDFFF);
        }
        if (!ok) { out.push_back(static_cast<wchar_t>(0xFFFD)); ++i; continue; }
        out.push_back(static_cast<wchar_t>(cp));
        i += n;
    }
    return out;
}

inline std::string wideToUtf8(const std::wstring& wide) {
    std::string out;
    for (wchar_t wc : wide) {
        uint32_t cp = static_cast<uint32_t>(wc);
        // PLG-74: surrogates / out-of-range become U+FFFD.
        if (cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) cp = 0xFFFD;
        if (cp < 0x80) {
            out.push_back(static_cast<char>(cp));
        } else if (cp < 0x800) {
            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp < 0x10000) {
            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else {
            out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }
    return out;
}

inline std::string normalizeModuleKey(const std::wstring& wpath) {
    std::error_code ec;
    fs::path canonical = fs::weakly_canonical(fs::path(wpath), ec);
    std::string key = wideToUtf8(ec ? wpath : canonical.wstring());
    std::transform(key.begin(), key.end(), key.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return key;
}

std::vector<std::string> defaultPluginSearchPaths();

std::string extractVendorFromPath(const std::string& filePath);
// 二进制位数探测（双宿主路由用）：64 / 32 / 0（未知或不可读），以 ELF class
// 给出三态。（与 Win32 版同名的 bool peIs64Bit 全仓零调用方——PLG-57，
// 2026-12-28 已删除，两个平台一并。）
int pluginBinaryBitness(const std::wstring& binaryPath);

/* 二进制架构（PLG-57，2026-12-28）：与 Win32 版同语义，按 ELF e_machine
 * 区分 x86 / x64 / ARM64；pluginBinaryBitness() 仍保持 32/64/0 三态。 */
PluginBinaryArch pluginBinaryArch(const std::wstring& binaryPath);
/// 规范小写名："x86" / "x64" / "arm64"；Unknown 返回空串。
const char* pluginBinaryArchName(PluginBinaryArch arch);
/// 当前编译目标架构。
PluginBinaryArch hostNativeArch();
/// 当前编译目标架构名（"x86" / "x64" / "arm64"）。
const char* hostNativeArchName();
/// 当前 OS 是否能运行该架构的宿主可执行体（POSIX 原生架构；Linux x64
/// 额外允许既有 x86 位桥）。
bool hostArchRunnable(PluginBinaryArch arch);

/* 二进制目标平台（2026-12-07）：插件文件自身编译的目标 OS。
 * 与 Win32 版同语义：区分「跨平台插件」「32 位插件」「文件损坏」——
 * 三者在 pluginBinaryBitness() 上都表现为 0。只读 magic，零代码执行。 */
enum class PluginBinaryPlatform {
    Unknown = 0,
    Windows,
    Linux,
    MacOS,
};
PluginBinaryPlatform pluginBinaryPlatform(const std::wstring& binaryPath);
/// 规范小写名："windows" / "linux" / "macos"；Unknown 返回空串。
const char* pluginBinaryPlatformName(PluginBinaryPlatform platform);
/// 当前编译目标平台名（"windows" / "linux" / "macos"）。
const char* hostBinaryPlatformName();

// VST2 入口判定（PE 版解析导出表；POSIX 版解析 ELF 动态符号表，
// 同口径：只读文件、零代码执行）。查 VSTPluginMain / main。
bool peHasVst2Entry(const std::wstring& binaryPath);
std::string extractCompanyFromVersionInfo(const std::wstring& binaryPath);
std::string extractProductVersionFromVersionInfo(const std::wstring& binaryPath);
std::string extractVendorFromLegalCopyright(const std::wstring& binaryPath);

void setupPluginDllDirectories(const std::string& pluginPath);
void releasePluginDllDirectories(const std::string& pluginPath);
size_t pluginDllDirectoryCount();
std::vector<std::string> pluginDllDirectoryList();
size_t pluginDllDirectoryRefs();
void ResizeDirectChildren(HWND hwnd);
void FlashEditorToFront(HWND hwnd);
void EnsureClapWindowClassRegistered();
void EnsureVst3WindowClassRegistered();
void EnsureVst2WindowClassRegistered();

} // namespace auradsp
