#pragma once
// Win32/UTF/PE/版本资源工具。Phase 2 从 plugin_host_util.h 抽出；
// 本头不包含 VST3/CLAP SDK。

#include <windows.h>

#include <algorithm>
#include <cctype>
#include <filesystem>
#include <string>
#include <vector>

#include "plugin_host_arch.h"

namespace fs = std::filesystem;

namespace auradsp {

constexpr UINT_PTR kSizeSettleTimerId = 0x4143;  // 避免与 CLAP 插件自己的定时器 ID 冲突
/* VST2（2026-11-03）：编辑器 idle 心跳定时器。VST2 没有 CLAP 的 timer
 * 扩展，宿主必须自己按 ~30ms 调 effEditIdle，否则插件表针/波形不刷新。 */
constexpr UINT_PTR kEditorIdleTimerId = 0x4144;

// 编辑器存活查询（状态轮询专用）：绝不阻塞。Win32 的 IsWindow 是
// 无全局锁的系统查询，直接用；POSIX 版走垫片的 try-lock 查询
// （见 platform/posix/win32_util.h，2026-12-09 死锁定罪）。
inline bool isWindowAliveNonBlocking(HWND hwnd) {
    return ::IsWindow(hwnd) != FALSE;
}

inline std::wstring utf8ToWide(const std::string& utf8) {
    if (utf8.empty()) return std::wstring();
    int size = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
    if (size <= 0) return std::wstring();
    std::wstring wide(size - 1, 0);
    MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, &wide[0], size);
    return wide;
}

inline std::string wideToUtf8(const std::wstring& wide) {
    if (wide.empty()) return std::string();
    int size = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, nullptr, 0, nullptr, nullptr);
    if (size <= 0) return std::string();
    std::string utf8(size - 1, 0);
    WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, &utf8[0], size, nullptr, nullptr);
    return utf8;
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
// 二进制位数探测（双宿主路由用）：64 / 32 / 0（未知或不可读），以 PE Machine
// 给出三态。（历史上的 bool peIs64Bit 对未知格式回退 true、不适合路由决策，
// 全仓零调用方——PLG-57，2026-12-28 已删除。）
int pluginBinaryBitness(const std::wstring& binaryPath);

/* 二进制架构（PLG-57，2026-12-28）：区分 x86 / x64 / ARM64。
 * pluginBinaryBitness() 仍保持 32/64/0 三态；本函数用于宿主路由与
 * 「架构不兼容」文案，避免把 ARM64 插件误送进 x64 宿主。只读文件头。 */
PluginBinaryArch pluginBinaryArch(const std::wstring& binaryPath);
/// 规范小写名："x86" / "x64" / "arm64"；Unknown 返回空串。
const char* pluginBinaryArchName(PluginBinaryArch arch);
/// 当前编译目标架构。
PluginBinaryArch hostNativeArch();
/// 当前编译目标架构名（"x86" / "x64" / "arm64"）。
const char* hostNativeArchName();
/// 当前 OS 是否能运行该架构的宿主可执行体（按 OS 原生架构判定：Windows x64
/// 不能运行 ARM64；Windows ARM64 可模拟运行 x64/x86 并原生运行 ARM64，
/// 即使当前进程是 x64 模拟进程；POSIX 仅原生架构）。
bool hostArchRunnable(PluginBinaryArch arch);

/* 二进制目标平台（2026-12-07）：插件文件自身编译的目标 OS。
 *
 * 存在的理由：在 Windows 上扫到 Linux 插件时 pluginBinaryBitness() 也是 0，
 * 与「32 位」「文件已损坏」共用同一个返回码。若只按位数解释，用户会看到
 * 「32 位不兼容」而插件其实位数正确、只是平台不同。本函数只读 magic，
 * 零代码执行，用于把三种原因分开。 */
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

/* VST2（2026-11-03）：只看 PE 导出表是否含 VSTPluginMain 或旧式 main，
 * 不 LoadLibrary。用于扫描阶段把普通依赖 DLL 从 VST2 候选里剔掉。 */
bool peHasVst2Entry(const std::wstring& binaryPath);
std::string extractCompanyFromVersionInfo(const std::wstring& binaryPath);
std::string extractProductVersionFromVersionInfo(const std::wstring& binaryPath);
std::string extractVendorFromLegalCopyright(const std::wstring& binaryPath);

/* F1（2026-10-24）：插件依赖 DLL 搜索目录（通用化，不识别任何厂商名）。
 * 幂等：同一 pluginPath 重复调用不会重复 AddDllDirectory（原实现每次
 * showEditor 都加一遍，进程搜索路径单调增长）。
 * 加的目录 = 插件目录 + 父目录 + 常见子目录（win64/Cores/bin/x64/lib/lib64）
 * + 环境变量 AURADSP_PLUGIN_DLL_DIRS（分号分隔，进程级）。 */
void setupPluginDllDirectories(const std::string& pluginPath);
/* 回收：插件卸载/析构时调用，按引用计数 RemoveDllDirectory（环境变量目录
 * 不回收）。与 setup 成对，缺 release 只会泄漏搜索路径，不会崩。 */
void releasePluginDllDirectories(const std::string& pluginPath);
/* 内省（测试与诊断用）：当前登记的目录数 / 目录列表（小写 UTF-8）/ 引用计数总和。 */
size_t pluginDllDirectoryCount();
std::vector<std::string> pluginDllDirectoryList();
size_t pluginDllDirectoryRefs();
void ResizeDirectChildren(HWND hwnd);
/// Z16：编辑器窗口「闪现置顶」。插件宿主进程与 Flutter App 是不同进程，
/// SetForegroundWindow 受前台进程限制常静默失败（用户观感：插件界面
/// 压在 App 下面）。TOPMOST→NOTOPMOST 瞬间抬升不依赖前台权限，且立即
/// 降级非常驻置顶（不挡屏、不招投诉）。
void FlashEditorToFront(HWND hwnd);
void EnsureClapWindowClassRegistered();
void EnsureVst3WindowClassRegistered();
void EnsureVst2WindowClassRegistered();

} // namespace auradsp
