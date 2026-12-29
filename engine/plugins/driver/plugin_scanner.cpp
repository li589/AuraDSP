#include "plugin_host.h"

#include "plugins/plugin_limits.h"

#include "plugin_bundle.h"
#include "plugin_format_driver.h"
#include "plugin_metadata_util.h"
#include "win32_util.h"

#ifndef AURADSP_HOST_INPROC
#include "plugin_host_client.h"
#endif

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <memory>
#include <mutex>
#include <cstdio>
#include <random>
#include <thread>
#include <sstream>
#include <string>
#include <unordered_set>
#include <utility>
#include <vector>

namespace fs = std::filesystem;

namespace auradsp {
namespace {

/* 架构宿主可用性（PLG-57，2026-12-28）：PluginHostManager 构造时写入一次。
 * 本机架构恒可用（可进程内加载）；跨架构仅在对应宿主客户端成功启动后可用。
 * 默认 false（保守：没有宿主就说清楚缺什么）。 */
std::atomic<bool> g_archHostAvailableX64{false};
std::atomic<bool> g_archHostAvailableX86{false};
std::atomic<bool> g_archHostAvailableArm64{false};

std::atomic<bool>& archHostSlot(HostArch arch) {
    switch (arch) {
        case HostArch::X86:   return g_archHostAvailableX86;
        case HostArch::Arm64: return g_archHostAvailableArm64;
        default:              return g_archHostAvailableX64;
    }
}

std::string platformDisplayName(PluginBinaryPlatform p) {
    switch (p) {
        case PluginBinaryPlatform::Windows: return "Windows";
        case PluginBinaryPlatform::Linux:   return "Linux";
        case PluginBinaryPlatform::MacOS:   return "macOS";
        default:                            return "";
    }
}

PluginBinaryPlatform hostBinaryPlatform() {
    const std::string h = hostBinaryPlatformName();
    if (h == "windows") return PluginBinaryPlatform::Windows;
    if (h == "macos") return PluginBinaryPlatform::MacOS;
    return PluginBinaryPlatform::Linux;
}

bool isHostBinaryPlatform(PluginBinaryPlatform p) {
    const char* name = pluginBinaryPlatformName(p);
    if (name[0] == '\0') return false;
    return std::strcmp(name, hostBinaryPlatformName()) == 0;
}

std::string archIncompatibleMessage(PluginBinaryArch arch) {
    switch (arch) {
        case PluginBinaryArch::X86:
            return "32 位插件需要 plugin_host_x86：位桥缺失或被禁用";
        case PluginBinaryArch::Arm64:
            if (!hostArchRunnable(PluginBinaryArch::Arm64)) {
                return "ARM64 插件需要 ARM64 宿主：当前系统无法运行 ARM64 宿主";
            }
            return "ARM64 插件需要 plugin_host_arm64：ARM64 宿主缺失或不可用";
        case PluginBinaryArch::X64:
            if (!hostArchRunnable(PluginBinaryArch::X64)) {
                return "x64 插件需要 x64 宿主：当前系统无法运行 x64 宿主";
            }
            return "x64 插件需要 plugin_host_x64：x64 宿主缺失或不可用";
        default:
            return "插件架构与当前宿主不兼容";
    }
}

/* 架构不兼容的"可发现但不可加载"条目（PLG-57）：不 LoadLibrary，
 * 仅用 PE/ELF 版本资源与路径推导描述性字段。32 位沿用既有文案，
 * ARM64/x64 跨架构缺失宿主时点名所需宿主。 */
void fillArchIncompatible(PluginMetadata& meta, const std::string& filePath,
                          PluginFormat format, const std::wstring& wpath,
                          PluginBinaryArch arch) {
    meta.path = filePath;
    meta.format = format;
    meta.name = fs::path(filePath).stem().string();
    // 与 makeQuickMeta / applyClapDescriptor 同一规则：bundleName = 路径 stem。
    meta.bundleName = meta.name;
    meta.fromQuickScan = true;
    meta.binaryPlatform = hostBinaryPlatformName();
    meta.binaryArch = pluginBinaryArchName(arch);
    meta.is64Bit = (arch != PluginBinaryArch::X86);
    meta.isCompatible = false;
    meta.errorMessage = archIncompatibleMessage(arch);

    // vendor 兜底链与 makeQuickMeta / applyClapDescriptor 完全一致：
    // PE CompanyName -> LegalCopyright -> 上级目录 -> "Unknown"。
    // 不再含硬编码厂商签名表（2026-10-19：厂商识别数据移往 UI 层 vendor_table）。
    std::string vendor = extractCompanyFromVersionInfo(wpath);
    if (vendor.empty()) vendor = extractVendorFromLegalCopyright(wpath);
    if (vendor.empty()) vendor = extractVendorFromPath(filePath);
    if (vendor.empty()) vendor = "Unknown";
    meta.vendor = vendor;

    std::string peVer = extractProductVersionFromVersionInfo(wpath);
    meta.version = !peVer.empty() ? peVer : "1.0";
    // 与 makeQuickMeta 快扫缺省一致；深扫才有 subCategories，不兼容条目拿不到。
    meta.category = "AudioEffect";
}

/* 位数读不出（bits==0）时的归类（2026-12-07）。
 *
 * 0 同时覆盖三种完全不同的情况：另一个平台的插件、本平台但头部损坏、
 * 根本不是可执行文件。旧实现一律写「非当前系统可执行」，而 UI 角标
 * 又固定写「32 位不兼容」——用户把 Linux 的 .clap 放进扫描目录时会看到
 * 自相矛盾的两句话，且都不是事实。
 *
 * 这里先探测目标平台：跨平台给出平台名；同平台 / 无法识别才归为损坏。
 * is64Bit 一律保持 true：读不出位数不等于 32 位（B2 的教训）。 */
void fillUnreadableBinary(PluginMetadata& meta, const std::wstring& wpath) {
    const PluginBinaryPlatform bp = pluginBinaryPlatform(wpath);
    const char* bpName = pluginBinaryPlatformName(bp);

    meta.is64Bit = true;
    meta.isCompatible = false;
    meta.binaryArch.clear();
    if (bpName[0] == '\0') {
        meta.errorMessage = "无法识别的二进制格式或文件已损坏";
        return;
    }
    meta.binaryPlatform = bpName;
    if (isHostBinaryPlatform(bp)) {
        meta.errorMessage = "二进制头部无法解析：文件可能已损坏";
        return;
    }
    meta.errorMessage = platformDisplayName(bp) + " 平台二进制，当前 " +
                        platformDisplayName(hostBinaryPlatform()) + " 宿主无法加载";
}

void fill32BitIncompatible(PluginMetadata& meta, const std::string& filePath,
                           PluginFormat format, const std::wstring& wpath) {
    fillArchIncompatible(meta, filePath, format, wpath, PluginBinaryArch::X86);
    const int bits = pluginBinaryBitness(wpath);
    if (bits == 0) {
        fillUnreadableBinary(meta, wpath);
        return;
    }
    if (PluginScanner::archBridgeAvailable()) {
        meta.isCompatible = true;
        meta.errorMessage.clear();
    }
}

// 快扫元数据：PE 版本资源 + 路径/名称启发式（不加载 DLL）。
// 与深扫/加载路共用 bundleName 与 is64Bit 判定规则（D2）。
// PLG-23: identity path (bundle root, what load/session use) is
// separate from the binary path (what PE/ELF reads use).
PluginMetadata makeQuickMeta(const std::string& pStr, const std::string& binaryPath,
                             const std::string& nStr, PluginFormat fmt) {
    std::wstring wp = utf8ToWide(binaryPath);
    std::string peV = extractCompanyFromVersionInfo(wp);
    std::string copyV = extractVendorFromLegalCopyright(wp);
    std::string peVer = extractProductVersionFromVersionInfo(wp);
    std::string dirV = extractVendorFromPath(pStr);

    std::string vendor = !peV.empty() ? peV : (!copyV.empty() ? copyV : (!dirV.empty() ? dirV : "Unknown"));

    PluginMetadata q;
    q.path = pStr;
    q.name = nStr;
    // 与深扫/加载路同一规则：bundleName = 注册路径的 stem。
    // 快扫不加载 DLL，拿不到自报名，但 bundle 名不依赖 DLL。
    q.bundleName = fs::path(pStr).stem().string();
    q.format = fmt;
    // D2：is64Bit 由 PE 头判定（不再硬编码 true）。32 位条目保留在扫描结果
    // 中；能否加载取决于位桥是否就绪（2026-11-04 起按实际能力判定）。
    // 2026-12-07：bits==0 不再笼统当成「不可执行」——先探测目标平台，
    // 跨平台插件与头部损坏必须给出不同原因（见 fillUnreadableBinary）。
    const int bits = pluginBinaryBitness(wp);
    const PluginBinaryArch arch = pluginBinaryArch(wp);
    if (bits == 0) {
        fillUnreadableBinary(q, wp);
    } else if (bits == 64) {
        q.binaryPlatform = hostBinaryPlatformName();
        q.is64Bit = true;
        q.binaryArch = pluginBinaryArchName(arch);
        if (arch != PluginBinaryArch::Unknown && arch != hostNativeArch() &&
            !PluginScanner::archHostAvailable(hostArchForPluginArch(arch))) {
            q.isCompatible = false;
            q.errorMessage = archIncompatibleMessage(arch);
        }
    } else {
        q.binaryPlatform = hostBinaryPlatformName();
        q.is64Bit = false;
        q.binaryArch = pluginBinaryArchName(PluginBinaryArch::X86);
        if (!PluginScanner::archHostAvailable(HostArch::X86)) {
            q.isCompatible = false;
            q.errorMessage = archIncompatibleMessage(PluginBinaryArch::X86);
        }
    }
    q.vendor = vendor;
    q.version = !peVer.empty() ? peVer : "1.0";
    q.category = "AudioEffect";
    q.fromQuickScan = true;   // 文件头启发式，加载路不得当作真值种子
    return q;
}

// 单个候选的元数据提取。口径（2026-11-04 起全格式统一）：
//   快扫 = 纯文件头（makeQuickMeta：文件名 / 目录 / PE 版本资源），零代码执行；
//   深扫 = 载入模块读真值（driver->queryMetadata），由 scanStep 按位数分派宿主，
//          仅在宿主不可用的回退路径才会在本进程执行（VST2 除外，见下）。
// 原 CLAP「快扫也载入模块」（supportsQuickMetadata）已退役：快扫执行第三方
// 代码与「快扫绝对安全」的前提冲突，真实名称一律由深扫/加载路给出。
std::vector<PluginMetadata> scanCandidateMeta(const PluginScanner::ScanCandidate& c, bool deepScan) {
    std::vector<PluginMetadata> out;
    if (!deepScan) {
        out.push_back(makeQuickMeta(c.path, c.binaryPath, c.displayName, c.format));
        return out;
    }
#if !defined(AURADSP_HOST_INPROC)
    /* VST2 安全策略（2026-11-03 实测）：引擎进程内深扫 VST2 需要 LoadLibrary
     * 未知厂商 DLL，实测 Blue Cat / FabFilter 等真实插件会在
     * VSTPluginMain/effOpen 阶段直接 AV 崩溃（整进程 0xC0000005）。因此引擎
     * 进程内一律只做 PE 快扫；深扫由 scanStep 按位数分派宿主（崩溃隔离在
     * 子进程）。宿主进程自身（AURADSP_HOST_INPROC=1）就是隔离区，允许深扫。 */
    if (c.format == PluginFormat::VST2) {
        out.push_back(makeQuickMeta(c.path, c.binaryPath, c.displayName, c.format));
        return out;
    }
#endif
    auto* driver = PluginDriverRegistry::instance().find(c.format);
    if (driver) {
        std::vector<PluginMetadata> metas;
        if (PluginScanner::queryMetadata(c.binaryPath, c.format, metas) && !metas.empty()) {
            for (auto& m : metas) m.path = c.path;  // PLG-23 identity
            return metas;
        }
    }
    out.push_back(makeQuickMeta(c.path, c.binaryPath, c.displayName, c.format));
    return out;
}

// 深扫单项超时（2026-10-28 用户实测：个别插件在 LoadLibrary / 实例化阶段
// 挂死，整条扫描链路卡住，UI 永远停在「正在扫描」）。
//
// 策略：元数据查询放到 detached worker 线程，主扫描线程最多等
// kScanItemTimeoutMs。超时 → 放弃该候选并回退「快速信息」条目（仍出现在
// 列表里，标注超时；用户可正常尝试挂载——挂载路径有独立的异步超时保护），
// 扫描继续推进。
//
// 已知代价：挂死的线程无法安全终止（C++ 无取消语义），会一直停在
// LoadLibrary/DllMain 里。每个超时项泄漏一条线程；同一模块的后续
// LoadLibrary 可能被全局装载锁挡住——这是进程内托管的固有上限，故
// 宿主设「放弃线程上限」（scanStep 内检查），超过即中止本轮扫描并保留
// 已扫结果。深扫的崩溃隔离默认由「按候选位数借宿主」承担（2026-11-04 起，
// 见 deepScanHostEnabled），引擎进程内深扫只是宿主不可用时的回退。
// [裁定 2026-12-10] 2500 → 3000ms：本常量同时是**挂载前预检**（
// client->queryMetadata 的单项超时）与**深扫**的单项超时。预检超时原按「未知」
// 静默继续原加载；本轮改为 3s，并配合 Dart 侧在超时后弹基础 UI 选择框让用户
// 决定「仍要尝试 / 取消」（见 §6.2 裁定）。深扫沿用同一常量。
constexpr int kScanItemTimeoutMs = 3000;

// 放弃线程上限：超过即不再继续深扫（避免无限泄漏把进程拖垮）。
constexpr int kScanAbandonLimit = 4;

// D-2（2026-11-04）：深扫宿主开关。默认 host——深扫一律借「能加载它的那个
// 宿主」做隔离（X64 宿主可仅扫描用途懒启动）；AURA_PLUGIN_DEEP_SCAN=inproc
// 回到旧行为（VST3/CLAP 在引擎内深扫、VST2 只快扫），用于不想多一个常驻
// 进程的场景与整条链路的回退。注意与 AURA_PLUGIN_HOST_MODE 正交：若宿主
// 已因 process 模式在跑，深扫仍优先用它（inproc 只是不为扫描额外拉起进程）。
bool envEqualsNoCase(const char* v, const char* lit) {
    if (!v) return false;
    while (*v && *lit) {
        char a = *v, b = *lit;
        if (a >= 'A' && a <= 'Z') a = static_cast<char>(a - 'A' + 'a');
        if (b >= 'A' && b <= 'Z') b = static_cast<char>(b - 'A' + 'a');
        if (a != b) return false;
        ++v; ++lit;
    }
    return *v == '\0' && *lit == '\0';
}

bool deepScanHostEnabled() {
    return !envEqualsNoCase(std::getenv("AURA_PLUGIN_DEEP_SCAN"), "inproc");
}

struct GuardedMetaState {
    std::mutex m;
    std::condition_variable cv;
    bool done = false;
    std::vector<PluginMetadata> out;
};

// 返回 true = 在超时内完成；false = 超时（结果不可用，线程被放弃）。
bool queryMetaWithTimeout(const PluginScanner::ScanCandidate& c, bool deep,
                          int timeoutMs, std::vector<PluginMetadata>& out) {
    auto state = std::make_shared<GuardedMetaState>();
    std::thread([state, c, deep]() {
        std::vector<PluginMetadata> r = scanCandidateMeta(c, deep);
        {
            std::lock_guard<std::mutex> lk(state->m);
            state->out = std::move(r);
            state->done = true;
        }
        state->cv.notify_all();
    }).detach();

    std::unique_lock<std::mutex> lk(state->m);
    if (!state->cv.wait_for(lk, std::chrono::milliseconds(timeoutMs),
                            [&] { return state->done; })) {
        return false;
    }
    out = std::move(state->out);
    return true;
}

// 文件指纹：大小 + 修改时间。仅用于缓存有效性判定，失败时返回 false
// （= 不可缓存、每次都重扫——安全退化）。
bool fileStamp(const std::string& path, std::pair<uint64_t, int64_t>& out) {
    std::error_code ec;
    auto sz = fs::file_size(path, ec);
    if (ec) return false;
    auto mtime = fs::last_write_time(path, ec);
    if (ec) return false;
    int64_t t = static_cast<int64_t>(
        std::chrono::duration_cast<std::chrono::seconds>(mtime.time_since_epoch()).count());
    out = {static_cast<uint64_t>(sz), t};
    return true;
}

#ifndef AURADSP_HOST_INPROC
// 32 位 VST2 远程深扫结果 -> 本地元数据（2026-11-03）。桥宿主返回的是
// 定长 RemotePluginInfo；字段与 PluginMetadata 一一对应，format 数值同源。
PluginMetadata fromRemoteInfo(const ipc::RemotePluginInfo& r, const std::string& fallbackPath) {
    PluginMetadata m;
    m.path = r.path[0] ? r.path : fallbackPath;
    m.id = r.id;
    m.name = r.name;
    m.bundleName = r.bundleName;
    m.vendor = r.vendor[0] ? r.vendor : "Unknown";
    m.version = r.version[0] ? r.version : "1.0";
    m.category = r.category[0] ? r.category : "AudioEffect";
    m.description = r.description;
    m.format = (r.format <= static_cast<uint32_t>(PluginFormat::VST2))
                   ? static_cast<PluginFormat>(r.format)
                   : PluginFormat::Unknown;
    m.is64Bit = r.is64Bit != 0;
    m.latency = r.latency;
    m.isCompatible = r.isCompatible != 0;
    m.errorMessage = r.errorMessage;
    m.binaryPlatform = hostBinaryPlatformName();
    {
        std::string bin = m.path;
        if (auto* driver = PluginDriverRegistry::instance().findForPath(m.path)) {
            const std::string resolved = driver->resolveBinary(m.path);
            if (!resolved.empty()) bin = resolved;
        }
        m.binaryArch = pluginBinaryArchName(pluginBinaryArch(utf8ToWide(bin)));
    }
    if (m.bundleName.empty()) m.bundleName = fs::path(m.path).stem().string();
    if (m.name.empty()) m.name = m.bundleName;
    return m;
}
#endif

} // namespace

void PluginScanner::setArchHostAvailable(HostArch arch, bool available) {
    archHostSlot(arch).store(available, std::memory_order_release);
}

bool PluginScanner::archHostAvailable(HostArch arch) {
    if (arch == hostNativeHostArch()) return true;
    return archHostSlot(arch).load(std::memory_order_acquire);
}

void PluginScanner::setArchBridgeAvailable(bool available) {
    setArchHostAvailable(HostArch::X86, available);
}

bool PluginScanner::archBridgeAvailable() {
    return archHostAvailable(HostArch::X86);
}

std::vector<std::string> PluginScanner::getDefaultSearchPaths() {
    return defaultPluginSearchPaths();
}

std::string PluginScanner::resolveBundleBinary(const std::string& bundlePath, PluginFormat format,
                                               std::string* outArch) {
    auto* driver = PluginDriverRegistry::instance().find(format);
    if (!driver) return "";
    return driver->resolveBinary(bundlePath, outArch);
}

bool PluginScanner::queryMetadata(const std::string& filePath, PluginFormat format,
                                  std::vector<PluginMetadata>& outPlugins) {
    auto* driver = PluginDriverRegistry::instance().find(format);
    if (!driver) return false;

    std::string binaryPath = driver->resolveBinary(filePath);
    if (binaryPath.empty()) return false;
    std::wstring wpath = utf8ToWide(binaryPath);

    // D2：32 位插件不进入 LoadLibrary —— x64 进程加载 32 位 DLL 必然
    // ERROR_BAD_EXE_FORMAT(193)，旧实现把它当"打开失败"，扫描结果里直接
    // 消失。这里提前识别，产出"可发现但不可加载"条目（isCompatible=false）。
    //
    // B2（2026-12-07 审查）：pluginBinaryBitness 是**三态**——64 / 32 / 0。
    // 0 表示读不出头部（不是有效 PE/ELF、被加密壳包装、权限不足、路径指向
    // 了非文件）。旧写法 `!= 64` 把"未知"也判成 32 位并直接 return，
    // queryMetadata 永不执行：插件表现为「显示 32 位 + 永远挂不上」。
    // 未知不再下判断，交给驱动尝试；真打不开时走既有错误面。
    const int bits = pluginBinaryBitness(wpath);
    if (bits == 32) {
        PluginMetadata meta;
        fill32BitIncompatible(meta, filePath, format, wpath);
        outPlugins.push_back(meta);
        return true;
    }

    const PluginBinaryArch arch = pluginBinaryArch(wpath);
    if (arch != PluginBinaryArch::Unknown && arch != hostNativeArch()) {
        if (!PluginScanner::archHostAvailable(hostArchForPluginArch(arch))) {
            PluginMetadata meta;
            fillArchIncompatible(meta, filePath, format, wpath, arch);
            outPlugins.push_back(meta);
            return true;
        }
        // 跨架构插件有可用宿主：绝不在本进程加载，交给 scanStep 的宿主路径。
        return false;
    }

    return driver->queryMetadata(filePath, binaryPath, outPlugins);
}

std::vector<PluginScanner::ScanCandidate> PluginScanner::enumerate(const std::vector<std::string>& searchPaths) {
    // C2：只遍历目录树，不做任何 PE 读取 / LoadLibrary。这一步在每个
    // 候选上只有 stat 级成本，可安全地在扫描启动时一次性完成。
    std::vector<ScanCandidate> out;
    std::unordered_set<std::string> seen;

    for (const auto& dirPath : searchPaths) {
        std::error_code dirEc;
        if (!fs::exists(dirPath, dirEc)) continue;

        // PLG-67: per-entry error_code handling -- one bad entry
        // must not abandon the rest of the directory.
        std::error_code ec;
        fs::recursive_directory_iterator it(
            dirPath, fs::directory_options::skip_permission_denied, ec);
        const fs::recursive_directory_iterator end;
        for (; !ec && it != end; it.increment(ec)) {
            if (it.depth() > 6) {
                it.pop(ec);
                continue;
            }
            const auto& entry = *it;
            auto* driver = PluginDriverRegistry::instance().findForPath(entry.path().string());
            if (!driver) continue;

            ScanCandidate c;
            c.format = driver->format();
            std::error_code entryEc;
            if (entry.is_directory(entryEc)) {
                    it.disable_recursion_pending();
                    c.binaryPath = driver->resolveBinary(entry.path().string());
                    if (c.binaryPath.empty()) continue;   // 目录以 .vst3 结尾但不是有效 bundle
                    c.path = entry.path().string();
                    c.displayName = entry.path().stem().string();
                } else {
                    // VST2 的「是不是插件」判定在驱动 resolveBinary 里（PE 导出表）。
                    // 旧实现只对目录调用 resolveBinary，文件直接入列，于是同目录
                    // 的依赖 DLL 会被当成 VST2 候选。统一走驱动解析，空即跳过。
                    c.binaryPath = driver->resolveBinary(entry.path().string());
                    if (c.binaryPath.empty()) continue;
                    c.path = c.binaryPath;
                    c.displayName = entry.path().stem().string();
                }

            if (seen.insert(c.binaryPath).second) out.push_back(std::move(c));
        }
    }
    return out;
}

std::vector<PluginMetadata> PluginScanner::scan(const std::vector<std::string>& searchPaths, bool deepScan) {
    // 一次性扫描（保留原语义）：枚举 + 逐个取元数据。分块扫描走
    // PluginHostManager::scanBegin/scanStep，两边共用 enumerate 与同一套
    // 元数据提取实现，保证「一次性 == 分块」结果一致。
    std::vector<PluginMetadata> results;
    int abandoned = 0;
    for (const auto& c : enumerate(searchPaths)) {
        std::vector<PluginMetadata> metas;
        bool ok = true;
        if (deepScan && abandoned < kScanAbandonLimit) {
            ok = queryMetaWithTimeout(c, deepScan, kScanItemTimeoutMs, metas);
            if (!ok) ++abandoned;
        } else if (deepScan) {
            ok = false;   // 放弃线程已达上限：不再深扫，全部回退快扫
        } else {
            metas = scanCandidateMeta(c, deepScan);
        }
        if (!ok) {
            PluginMetadata q = makeQuickMeta(c.path, c.binaryPath, c.displayName, c.format);
            q.errorMessage = "深度扫描超时：插件无响应，已回退为快速信息";
            metas.push_back(std::move(q));
        }
        for (auto& m : metas) results.push_back(std::move(m));
        /* [审查 L8 2026-11-25] kMaxScannedPlugins 强制点（一次性扫描路）：
         * 结果达协议上限即截断收工，避免超大插件目录把扫描规模撑爆。 */
        if (results.size() >= auradsp::limits::kMaxScannedPlugins) {
            results.resize(auradsp::limits::kMaxScannedPlugins);
            break;
        }
    }
    return results;
}

//------------------------------------------------------------------------------
// PluginHostManager
//------------------------------------------------------------------------------
PluginHostManager::PluginHostManager() {
#ifndef AURADSP_HOST_INPROC
    {
        // PLG-68: unpredictable per-manager iso temp token.
        std::random_device rd;
        char buf[17] = {};
        std::snprintf(buf, sizeof(buf), "%08x%08x", rd(), rd());
        m_isoTempToken = buf;
    }
#endif
#ifndef AURADSP_HOST_INPROC
    /* 多架构宿主（PLG-57）：本机架构客户端遵循 AURA_PLUGIN_HOST_MODE=process
     * 与仅扫描语义；跨架构客户端只要 OS 可运行且 exe 在位即恒为远程。 */
    const HostArch native = hostNativeHostArch();
    for (HostArch arch : {HostArch::X64, HostArch::X86, HostArch::Arm64}) {
        auto client = std::make_shared<PluginHostClient>(arch);
        const bool allowScan = (arch != native) || deepScanHostEnabled();
        if (client->start(allowScan)) {
            m_remoteClients[static_cast<size_t>(arch)] = client;
            if (arch == native) m_remoteMode = client->processMode();
        }
    }
    for (HostArch arch : {HostArch::X64, HostArch::X86, HostArch::Arm64}) {
        const bool available = (arch == native) ||
            (m_remoteClients[static_cast<size_t>(arch)] != nullptr);
        PluginScanner::setArchHostAvailable(arch, available);
    }
    // 位桥可用性一次性写入（快扫的 32 位标记依赖它，见 D-5）。
    PluginScanner::setArchBridgeAvailable(
        native == HostArch::X86 ||
        m_remoteClients[static_cast<size_t>(HostArch::X86)] != nullptr);
#endif
    m_controlRunning.store(true, std::memory_order_release);
    m_controlThread = std::thread([this]() { controlLoop(); });
}

#ifndef AURADSP_HOST_INPROC
std::shared_ptr<PluginHostClient> PluginHostManager::remoteClientFor(
        const std::string& path) {
    // 多架构分派（PLG-57）：按插件二进制架构选宿主；架构未知回落到
    // 本机架构客户端（保持单宿主时代的原行为）。bundle 路径先经驱动
    // resolveBinary 落到真实二进制再探测（与进程内分支的解析口径一致）。
    std::string bin = path;
    if (auto* driver = PluginDriverRegistry::instance().findForPath(path)) {
        const std::string resolved = driver->resolveBinary(path);
        if (!resolved.empty()) bin = resolved;
    }
    const PluginBinaryArch arch = pluginBinaryArch(utf8ToWide(bin));
    if (arch == PluginBinaryArch::Unknown) {
        return m_remoteClients[static_cast<size_t>(hostNativeHostArch())];
    }
    return m_remoteClients[static_cast<size_t>(hostArchForPluginArch(arch))];
}

std::shared_ptr<PluginHostClient> PluginHostManager::remoteScanClientFor(
        const std::string& binaryPath) {
    /* D-1（2026-11-04）：深扫分派按「谁能加载这个 DLL」选宿主，与加载的
     * env 开关解耦。PLG-57 扩展为三架构：x86 → 桥；x64 → x64 宿主；
     * arm64 → ARM64 宿主。架构未知 → nullptr：宁可回退快扫，不做一次
     * 注定失败的 LoadLibrary。 */
    /* 2026-12-09 修复：bundle 路径（VST3 目录型）必须先经驱动
     * resolveBinary 落到真实二进制再判架构——与 remoteClientFor 同口径。
     * 旧实现直接拿目录路径读文件头，位数恒为未知 → 返回 nullptr →
     * 预检/深扫对全部 VST3 恒报 host-unavailable（用户实测 VST3 展开与
     * 加载预检全灭，引擎本体加载却正常，故障面只在分派层）。 */
    std::string bin = binaryPath;
    if (auto* driver = PluginDriverRegistry::instance().findForPath(binaryPath)) {
        const std::string resolved = driver->resolveBinary(binaryPath);
        if (!resolved.empty()) bin = resolved;
    }
    const PluginBinaryArch arch = pluginBinaryArch(utf8ToWide(bin));
    if (arch == PluginBinaryArch::Unknown) return nullptr;
    return ensureScanClient(hostArchForPluginArch(arch));
}

/* T8（2026-12-17，owner 裁定 A）：扫描/预检使用独立宿主 client。
 * 与 m_remoteClients（槽加载）生命周期完全分离：
 * - 懒创建：首次该架构的深扫/预检才拉起，避免空闲常驻进程；
 * - 同架构复用：多次扫描不再反复起进程；
 * - 进程死亡（超时被杀/崩溃）后下次扫描重建，不影响已挂槽宿主。 */
std::shared_ptr<PluginHostClient> PluginHostManager::ensureScanClient(HostArch arch) {
    std::shared_ptr<PluginHostClient> retired;
    std::shared_ptr<PluginHostClient> result;
    {
    std::lock_guard<std::mutex> lock(m_scanClientMutex);
    auto& slot = m_scanClients[static_cast<size_t>(arch)];
    /* [RV18-ENG-32] start() 只验 exe 不拉进程，alive() 初态恒 false：
     * 未拉起过（generation==0）的已 start client 是可复用的，不得
     * 未查询就被换掉；拉起过且已死才重建。 */
    if (slot && (slot->alive() || slot->generation() == 0)) return slot;
    auto client = std::make_shared<PluginHostClient>(arch);
    /* RV18-ENG-13：本机架构扫描宿主尊重 AURA_PLUGIN_DEEP_SCAN=inproc
     * 退出口径（用户显式要求进程内深扫时不拉起宿主，调用方回退）；
     * 跨架构宿主无进程内替代（架构不符无法加载），保持允许仅扫描拉起。 */
    const bool allowScanOnly = (arch != hostNativeHostArch()) || deepScanHostEnabled();
    if (!client->start(allowScanOnly)) return nullptr;
    retired = std::move(slot); /* 旧 client 移出锁外析构（shutdown 可等 ~2.5s） */
    slot = client;
    result = std::move(client);
    }
    retired.reset();
    return result;
}
#endif

bool PluginHostManager::probePluginViaHost(const std::string& path,
                                           std::vector<PluginMetadata>& out,
                                           std::string& err,
                                           const platform::ModuleTrustedIdentity* trusted) {
    out.clear();
    err.clear();
    if (path.empty()) {
        err = "invalid-arg";
        return false;
    }
#ifndef AURADSP_HOST_INPROC
    auto client = remoteScanClientFor(path);
    if (!client) {
        /* 位数未知或宿主不在位（裁剪构建 / 仅扫描实例未启用）。预检不是
         * 加载的必要条件：调用方据此降级为「不预检、直接走原加载」。 */
        err = "host-unavailable";
        return false;
    }
    std::vector<ipc::RemotePluginInfo> infos;
    bool timedOut = false;
    if (!client->queryMetadata(path, infos, kScanItemTimeoutMs, &timedOut,
                               trusted)) {
        /* 区分「宿主死了」与「插件拒绝/超时」：前者必须进加载隔离名单，
         * 后者只是这一条元数据读不到，不该影响后续挂载。alive() 是进程
         * 存活检测（WaitForSingleObject / kill(0) 同义）。
         *
         * 2026-12-10：超时不再一律报 host-crashed。requestLocked 在超时杀宿主
         * **前**已探测存活，timedOut=true 表示宿主原本还活着、只是这条查询没在
         * 3s 内回（典型：插件卡在 LoadLibrary/实例化）。此时报 probe-timeout，
         * 调用方据此弹框让用户决定「仍要尝试」，且**不**登记崩溃隔离名单——
         * 否则一次超时就被永久拉黑，用户连重试机会都没有。 */
        err = timedOut ? "probe-timeout"
                       : (client->alive() ? "probe-failed" : "host-crashed");
        return false;
    }
    if (infos.empty()) {
        err = "empty-result";
        return false;
    }
    out.reserve(infos.size());
    for (const auto& info : infos) out.push_back(fromRemoteInfo(info, path));
    return !out.empty();
#else
    /* 进程内裁剪构建没有宿主可借。绝不退回进程内加载来"凑"一次预检——
     * 那正是本函数要避免的崩溃面（插件在模块初始化里崩会把引擎带走）。 */
    (void)path;
    err = "host-unavailable";
    return false;
#endif
}

PluginHostManager::~PluginHostManager() {
#ifndef AURADSP_HOST_INPROC
    // PLUG-ISO-1：先停编辑器同步线程（它会调 loadPresetSlot），再谈卸载。
    m_editorSyncStop.store(true, std::memory_order_release);
    if (m_editorSyncThread.joinable()) m_editorSyncThread.join();
#endif
    // 先停止控制线程（在 m_controlMutex 下设退出状态并唤醒，避免丢通知死锁）
    m_controlRunning.store(false, std::memory_order_release);
    for (size_t s = 0; s < kMaxPluginSlots; ++s) {
        m_slots[s].bypassReadyCv.notify_all();
    }
    notifyControlWorker();
    if (m_controlThread.joinable()) m_controlThread.join();
    // 再同步卸载所有槽（控制线程已停，安全）
    for (size_t s = 0; s < kMaxPluginSlots; ++s) {
        unloadPluginSlot(s);
    }
#ifndef AURADSP_HOST_INPROC
    for (auto& client : m_remoteClients) {
        if (client) client->shutdown();
    }
    /* [RV18-ENG-32] 扫描 client 显式关停，不靠成员析构兜底。 */
    for (auto& client : m_scanClients) {
        if (client) client->shutdown();
    }
    if (m_editorClient) m_editorClient->shutdown();
#endif
}

int PluginHostManager::scanPlugins(const std::string& extraDirsJson, bool deepScan) {
    // PLG-27: do not hold m_hostMutex across the whole scan;
    // begin/step/end lock individually (step queries run unlocked).
    scanBegin(extraDirsJson, deepScan);
    while (scanStep(256) > 0) {
    }
    return scanEnd();
}

//------------------------------------------------------------------------------
// C2 分块扫描
//------------------------------------------------------------------------------

std::vector<std::string> PluginHostManager::collectSearchPathsLocked(const std::string& extraDirsJson) const {
    /* 2026-10-28（P-042）：扫描目录单源在 UI 列表——调用方传了目录就**只**
     * 扫这些目录（含平台预置条目，UI 已负责发现与勾选），不再叠加隐式默认
     * 目录（旧行为会让用户「移除/取消勾选」在引擎侧失效）。
     * 空输入保留默认目录兜底：兼容直接调 API 的脚本/冒烟与旧版调用方。 */
    std::vector<std::string> searchPaths;
    if (!extraDirsJson.empty()) {
        std::istringstream iss(extraDirsJson);
        std::string path;
        while (std::getline(iss, path, ';')) {
            if (!path.empty() && fs::exists(path)) searchPaths.push_back(path);
        }
        return searchPaths;
    }
    return PluginScanner::getDefaultSearchPaths();
}

int PluginHostManager::scanBegin(const std::string& extraDirsJson, bool deepScan) {
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);

    auto job = std::make_unique<ScanJob>();
    job->deep = deepScan;
    job->candidates = PluginScanner::enumerate(collectSearchPathsLocked(extraDirsJson));
    /* [审查 L8 2026-11-25] kMaxScannedPlugins 强制点（分块扫描路）：
     * 候选数按协议上限截断，扫描工作量有界（多插件 bundle 的结果数
     * 可略超候选数，量级仍受候选顶约束）。 */
    if (job->candidates.size() > auradsp::limits::kMaxScannedPlugins) {
        job->candidates.resize(auradsp::limits::kMaxScannedPlugins);
    }

    // 结果渐进写入 m_scannedPlugins：扫描过程中 get_all 即返回已扫到的部分
    // （UI 边扫边长），scanEnd 只负责收尾与刷新缓存。
    m_scannedPlugins.clear();
    ++m_scanGeneration;
    m_scanJob = std::move(job);
    return static_cast<int>(m_scanJob->candidates.size());
}

int PluginHostManager::scanStep(int maxItems) {
    // PLG-27: steps serialize on m_scanStepMutex, but per-item
    // queries (up to 3s) run WITHOUT m_hostMutex so unload/editor/
    // preset calls are not blocked behind a scan. Results are
    // committed under m_hostMutex only if the scan generation is
    // still current (a new scanBegin invalidates in-flight items).
    std::lock_guard<std::mutex> stepLock(m_scanStepMutex);
    if (maxItems <= 0) maxItems = 1;
    int processed = 0;
    while (processed < maxItems) {
        PluginScanner::ScanCandidate c;
        bool deep = false;
        uint64_t generation = 0;
        int abandonedThreads = 0;
        {
            std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
            if (!m_scanJob || m_scanJob->cursor >= m_scanJob->candidates.size())
                return processed;
            c = m_scanJob->candidates[m_scanJob->cursor++];
            deep = m_scanJob->deep;
            generation = m_scanGeneration;
            abandonedThreads = m_scanJob->abandonedThreads;
            ++processed;
            // Cache reuse under lock (zero I/O on hit).
            std::pair<uint64_t, int64_t> stamp;
            if (fileStamp(c.binaryPath, stamp)) {
                auto itS = m_scanStamps.find(c.binaryPath);
                auto itC = m_scanCache.find(c.binaryPath);
                auto itD = m_scanCacheDeep.find(c.binaryPath);
                if (itS != m_scanStamps.end() && itC != m_scanCache.end() &&
                    itS->second == stamp &&
                    itD != m_scanCacheDeep.end() && (itD->second || !deep)) {
                    for (const auto& cached : itC->second)
                        m_scannedPlugins.push_back(cached);
                    continue;
                }
            }
        }

        std::vector<PluginMetadata> metas;
        bool ok = true;
        bool remoteHandled = false;
        bool timedOutItem = false;
#ifndef AURADSP_HOST_INPROC
        if (deep) {
            const PluginBinaryArch arch = pluginBinaryArch(utf8ToWide(c.binaryPath));
            const bool crossArch = arch != PluginBinaryArch::Unknown &&
                                   arch != hostNativeArch();
            if (crossArch) {
                if (auto client = remoteScanClientFor(c.binaryPath)) {
                    std::vector<ipc::RemotePluginInfo> infos;
                    if (client->queryMetadata(c.path, infos, kScanItemTimeoutMs)) {
                        for (const auto& info : infos) {
                            metas.push_back(fromRemoteInfo(info, c.path));
                        }
                    }
                    remoteHandled = true;
                    if (metas.empty()) {
                        metas.push_back(makeQuickMeta(c.path, c.binaryPath,
                                                      c.displayName, c.format));
                    }
                }
                if (!remoteHandled) {
                    if (!PluginScanner::archHostAvailable(hostArchForPluginArch(arch))) {
                        PluginMetadata meta;
                        fillArchIncompatible(meta, c.path, c.format,
                                             utf8ToWide(c.binaryPath), arch);
                        metas.push_back(meta);
                    } else {
                        metas.push_back(makeQuickMeta(c.path, c.binaryPath,
                                                      c.displayName, c.format));
                    }
                    remoteHandled = true;
                }
            } else if (auto client = remoteScanClientFor(c.binaryPath)) {
                std::vector<ipc::RemotePluginInfo> infos;
                if (client->queryMetadata(c.path, infos, kScanItemTimeoutMs)) {
                    for (const auto& info : infos) {
                        metas.push_back(fromRemoteInfo(info, c.path));
                    }
                }
                remoteHandled = true;
                if (metas.empty()) {
                    metas.push_back(makeQuickMeta(c.path, c.binaryPath,
                                                  c.displayName, c.format));
                }
            }
        }
#endif
        if (!remoteHandled) {
            if (deep) {
#ifndef AURADSP_HOST_INPROC
                if (c.format == PluginFormat::VST2) {
                    metas.push_back(makeQuickMeta(c.path, c.binaryPath,
                                                  c.displayName, c.format));
                    remoteHandled = true;
                }
#endif
                if (!remoteHandled) {
                    if (abandonedThreads < kScanAbandonLimit) {
                        ok = queryMetaWithTimeout(c, true, kScanItemTimeoutMs, metas);
                        if (!ok) timedOutItem = true;
                    } else {
                        ok = false;
                    }
                }
            } else {
                metas = scanCandidateMeta(c, false);
            }
        }
        if (!ok) {
            PluginMetadata q = makeQuickMeta(c.path, c.binaryPath,
                                             c.displayName, c.format);
            q.errorMessage = "深度扫描超时：插件无响应，已回退为快速信息";
            metas.push_back(std::move(q));
        }
        for (auto& m : metas) m.path = c.path;  // PLG-23 identity

        std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
        if (!m_scanJob || generation != m_scanGeneration) return processed;
        if (timedOutItem) {
            ++m_scanJob->timedOut;
            ++m_scanJob->abandonedThreads;
        }
        for (auto& m : metas) m_scannedPlugins.push_back(std::move(m));
    }
    return processed;
}

int PluginHostManager::scanProcessed() const {
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    if (!m_scanJob) return -1;
    return static_cast<int>(m_scanJob->cursor);
}

int PluginHostManager::scanTotal() const {
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    if (!m_scanJob) return -1;
    return static_cast<int>(m_scanJob->candidates.size());
}

int PluginHostManager::scanEnd() {
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    if (!m_scanJob) return static_cast<int>(m_scannedPlugins.size());
    const bool deep = m_scanJob->deep;
    auto candidates = std::move(m_scanJob->candidates);
    m_scanJob.reset();
    rebuildScanCacheFromResults(deep, candidates);
    return static_cast<int>(m_scannedPlugins.size());
}

void PluginHostManager::scanAbort() {
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    m_scanJob.reset();   // 已扫到的部分保留在 m_scannedPlugins 中
}

void PluginHostManager::rebuildScanCacheFromResults(
    bool deep, const std::vector<PluginScanner::ScanCandidate>& candidates) {
    // PLG-23: cache key is the binary path (stampable file), while
    // entries keep the identity (bundle) path. An entry set counts
    // as deep only if every entry really came from a deep query --
    // quick-scan fallbacks must not be frozen as deep results.
    m_scanCache.clear();
    m_scanStamps.clear();
    m_scanCacheDeep.clear();
    std::unordered_map<std::string, std::string> binaryByIdentity;
    for (const auto& c : candidates) binaryByIdentity[c.path] = c.binaryPath;
    for (const auto& m : m_scannedPlugins) {
        if (m.path.empty() || m.name.empty()) continue;
        auto it = binaryByIdentity.find(m.path);
        const std::string binary = (it != binaryByIdentity.end()) ? it->second : m.path;
        std::pair<uint64_t, int64_t> stamp;
        if (!fileStamp(binary, stamp)) continue;
        m_scanStamps[binary] = stamp;
        m_scanCache[binary].push_back(m);
        auto dit = m_scanCacheDeep.find(binary);
        const bool entryDeep = deep && !m.fromQuickScan;
        if (dit == m_scanCacheDeep.end()) {
            m_scanCacheDeep[binary] = entryDeep;
        } else {
            dit->second = dit->second && entryDeep;
        }
    }
}

size_t PluginHostManager::getScannedCount() const {
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    return m_scannedPlugins.size();
}

std::string PluginHostManager::getScannedItemJson(size_t index) const {
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    if (index >= m_scannedPlugins.size()) return "{}";
    return m_scannedPlugins[index].toJson();
}

std::string PluginHostManager::getAllScannedJson() const {
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    std::ostringstream ss;
    ss << "[";
    for (size_t i = 0; i < m_scannedPlugins.size(); ++i) {
        if (i > 0) ss << ",";
        ss << m_scannedPlugins[i].toJson();
    }
    ss << "]";
    return ss.str();
}

// 隔离区（放弃释放）：abandoned 实例统一收容于此。
// 关键约束——容器本身必须永不析构。挂死线程仍引用实例内部（this、编辑器
// 窗口、COM 对象），任何时刻的释放都危险；静态存储的容器会在进程 exit()
// 时触发析构并逐个销毁实例，同样撞上挂死线程（实测表现为退出阶段堆损坏
// 或挂死）。故堆分配 + 从不 delete = 进程生命周期内绝对安全的隔离区，
// 泄漏量级 = 挂死次数（罕见路径）。

} // namespace auradsp
