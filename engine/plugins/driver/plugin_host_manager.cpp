#include "plugin_host.h"
#include "debug_log.h"  // B-1 统一调试日志宏

#include "inflight_guard.h"
#include "plugin_format_driver.h"
#include "plugins/plugin_limits.h"
#include "win32_util.h"

#ifndef AURADSP_HOST_INPROC
#include "process_plugin_proxy.h"
#include "plugin_host_client.h"
#endif

#if defined(_MSC_VER)
// SEH 常量（EXCEPTION_EXECUTE_HANDLER）；非 MSVC 走标准 try/catch，无需该头。
#include <excpt.h>
#endif

#include "platform/port/module.h"
#include "platform/port/time.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#if !defined(_WIN32)
#include <unistd.h>
#endif

namespace auradsp {

#ifndef AURADSP_HOST_INPROC
namespace {
PluginBinaryArch resolvePluginBinaryArch(const std::string& path) {
    std::string bin = path;
    if (auto* driver = PluginDriverRegistry::instance().findForPath(path)) {
        const std::string resolved = driver->resolveBinary(path);
        if (!resolved.empty()) bin = resolved;
    }
    return pluginBinaryArch(utf8ToWide(bin));
}
} // namespace
#endif

static std::vector<std::string> g_quarantinePatterns;
static std::mutex g_quarantineMutex;

/* 名单 CSV 解析（quarantine 与 isolation 两名单共用，语义一致：
 * 逗号分隔、去空白、小写化）。 */
static void parsePatternCsv(const char* patterns,
                            std::vector<std::string>& out) {
    out.clear();
    if (!patterns || !*patterns) return;
    std::string s = patterns;
    size_t start = 0;
    for (;;) {
        const size_t comma = s.find(',', start);
        std::string tok = s.substr(
            start, comma == std::string::npos ? std::string::npos : comma - start);
        auto notSpace = [](char c) { return !std::isspace((unsigned char)c); };
        const auto b = std::find_if(tok.begin(), tok.end(), notSpace);
        const auto e = std::find_if(tok.rbegin(), tok.rend(), notSpace).base();
        if (b < e) {
            std::string pat(b, e);
            for (auto& c : pat) c = (char)std::tolower((unsigned char)c);
            out.push_back(pat);
        }
        if (comma == std::string::npos) break;
        start = comma + 1;
    }
}

static bool matchAnyPattern(const std::vector<std::string>& patterns,
                            const std::string& name, const std::string& path) {
    if (patterns.empty()) return false;
    std::string ln = name, lp = path;
    for (auto& c : ln) c = (char)std::tolower((unsigned char)c);
    for (auto& c : lp) c = (char)std::tolower((unsigned char)c);
    for (const auto& p : patterns) {
        if (ln.find(p) != std::string::npos) return true;
        if (lp.find(p) != std::string::npos) return true;
    }
    return false;
}

void pluginSetEditorQuarantineList(const char* patterns) {
    std::lock_guard<std::mutex> lk(g_quarantineMutex);
    parsePatternCsv(patterns, g_quarantinePatterns);
}

bool editorQuarantineMatch(const std::string& name, const std::string& path) {
    std::lock_guard<std::mutex> lk(g_quarantineMutex);
    return matchAnyPattern(g_quarantinePatterns, name, path);
}

std::string editorQuarantinePatternsCsv() {
    std::lock_guard<std::mutex> lk(g_quarantineMutex);
    std::string out;
    for (size_t i = 0; i < g_quarantinePatterns.size(); ++i) {
        if (i) out += ',';
        out += g_quarantinePatterns[i];
    }
    return out;
}

extern "C" int auradsp_plugin_set_editor_quarantine_list(const char* patterns) {
    pluginSetEditorQuarantineList(patterns);
    return 1;
}

/* PLUG-ISO-1 编辑器隔离名单（与 quarantine 同构的第二份名单：
 * 命中 → 编辑器走子宿主隔离会话，见 PluginHostManager 的
 * openIsolatedEditorLocked 一带）。 */
static std::vector<std::string> g_isolationPatterns;
static std::mutex g_isolationMutex;

void pluginSetEditorIsolationList(const char* patterns) {
    std::lock_guard<std::mutex> lk(g_isolationMutex);
    parsePatternCsv(patterns, g_isolationPatterns);
}

bool editorIsolationMatch(const std::string& name, const std::string& path) {
    std::lock_guard<std::mutex> lk(g_isolationMutex);
    return matchAnyPattern(g_isolationPatterns, name, path);
}

std::string editorIsolationPatternsCsv() {
    std::lock_guard<std::mutex> lk(g_isolationMutex);
    std::string out;
    for (size_t i = 0; i < g_isolationPatterns.size(); ++i) {
        if (i) out += ',';
        out += g_isolationPatterns[i];
    }
    return out;
}

extern "C" int auradsp_plugin_set_editor_isolation_list(const char* patterns) {
    pluginSetEditorIsolationList(patterns);
    return 1;
}

/* 跨实例参数联动注册表（同进程同引擎 DLL 的多个 handle = VB 多组引擎）。
 * 键 = (slot, 规范化 path, pluginId)；只转发到同键的其他实例。
 * 回调在持表锁下调用 applyExternalParamEdit——实现只做原子入队/投递
 * 非阻塞任务，绝不回调注册表或同步调用插件，避免锁重入/阻塞 GUI。 */
namespace {
struct ParamSyncEntry {
    IPluginInstance* inst = nullptr;
    int slot = -1;
    std::string path;
    std::string id;
};
std::mutex g_paramSyncMutex;
std::vector<ParamSyncEntry> g_paramSyncEntries;

std::string normalizeParamSyncPath(const std::string& p) {
    std::string out = p;
    for (auto& c : out) {
        if (c == '/') c = '\\';
        c = (char)std::tolower((unsigned char)c);
    }
    return out;
}
} // namespace

void pluginParamSyncRegister(IPluginInstance* inst, int slot,
                             const std::string& path, const std::string& id) {
    if (!inst) return;
    const std::string keyPath = normalizeParamSyncPath(path);
    std::lock_guard<std::mutex> lk(g_paramSyncMutex);
    for (auto& e : g_paramSyncEntries) {
        if (e.inst == inst) {
            e.slot = slot;
            e.path = keyPath;
            e.id = id;
            return;
        }
    }
    g_paramSyncEntries.push_back(ParamSyncEntry{inst, slot, keyPath, id});
}

void pluginParamSyncUnregister(IPluginInstance* inst) {
    if (!inst) return;
    std::lock_guard<std::mutex> lk(g_paramSyncMutex);
    g_paramSyncEntries.erase(
        std::remove_if(g_paramSyncEntries.begin(), g_paramSyncEntries.end(),
                       [inst](const ParamSyncEntry& e) { return e.inst == inst; }),
        g_paramSyncEntries.end());
}

void pluginParamSyncBroadcast(IPluginInstance* source, uint32_t paramId,
                              double value) {
    if (!source) return;
    std::lock_guard<std::mutex> lk(g_paramSyncMutex);
    const ParamSyncEntry* src = nullptr;
    for (const auto& e : g_paramSyncEntries) {
        if (e.inst == source) {
            src = &e;
            break;
        }
    }
    if (!src) return;
    const int slot = src->slot;
    const std::string path = src->path;
    const std::string id = src->id;
    for (const auto& e : g_paramSyncEntries) {
        if (e.inst == source) continue;
        if (e.slot != slot || e.path != path || e.id != id) continue;
        e.inst->applyExternalParamEdit(paramId, value);
    }
}

/* F-8a：遥测测量抽取周期（音频块）。8 块 @ 48kHz/256 帧 ≈ 43ms → ~23Hz
 * 刷新，仍高于 UI 轮询与肉眼 meter 需求；块率更高时（低延迟小块）刷新
 * 同步加快，块率更低时（大块/高采样率）最坏 ~43ms 陈旧，meter 不可感知。
 * 仅门控 RMS/diff 测量，插件 process 音频路径不受任何影响。 */
constexpr uint32_t kTelemetryDecimation = 8;

static inline uint32_t packFloat(float v) {
    uint32_t u = 0;
    std::memcpy(&u, &v, sizeof(u));
    return u;
}

static inline float finiteOrZero(float v) {
    return std::isfinite(v) ? v : 0.0f;  // PLG-63: JSON has no NaN/Inf
}

static inline float unpackFloat(uint32_t u) {
    float v = 0.0f;
    std::memcpy(&v, &u, sizeof(v));
    return v;
}
/* SEH 崩溃隔离。
 * MSVC 限制：__try 不能出现在需要 C++ 对象展开（ unwind）的函数中（C2712），
 * 而 processSlot 内有 InFlightGuard 析构，故把 SEH 段隔离到这个无对象函数。
 * 返回 0 = 正常，1 = 捕获到插件异常（调用方据此自动旁路该槽）。 */
int processSlotGuarded(PluginHostManager::PluginSlot& s,
                              float* const* inChannels, float* const* outChannels,
                              uint32_t numFrames) {
#if defined(_MSC_VER)
    __try {
        if (s.instance) s.instance->process(inChannels, outChannels, numFrames);
        return 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return 1;
    }
#else
    try {
        if (s.instance) s.instance->process(inChannels, outChannels, numFrames);
        return 0;
    } catch (...) {
        return 1;
    }
#endif
}

/* F-8a（续）：processInterleaved 的 SEH/C++ 异常隔离，镜像 processSlotGuarded。
 * MSVC C2712 限制（__try 不能在含析构对象的函数中）同样适用：processSlotInterleaved
 * 拥有 InFlightGuard 与 accumulate lambda，直接放 __try 会编译错误，故独立
 * 函数体。返回值 0 = 正常，1 = 捕获到插件异常（调用方据此自动旁观该槽）。
 *
 * 交错传输路径（remote 代理分支）此前直接调用 processInterleaved 且无任何
 * 崩溃隔离：一次插件抛出即直杀音频线程。此处补齐与 processSlot 同构的
 * 崩溃恢复（Q1 起为故障闩锁 latchSlotFault，闩锁内置遥测门复位）。 */
int processInterleavedGuarded(PluginHostManager::PluginSlot& s,
                               float* interleaved, uint32_t numFrames,
                               uint32_t channels, uint32_t mask) {
#if defined(_MSC_VER)
    __try {
        if (s.instance) s.instance->processInterleaved(interleaved, numFrames, channels, mask);
        return 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return 1;
    }
#else
    try {
        if (s.instance) s.instance->processInterleaved(interleaved, numFrames, channels, mask);
        return 0;
    } catch (...) {
        return 1;
    }
#endif
}

/* Q1（Part I D4）：加载/激活的异常隔离，镜像 processSlotGuarded。
 * 参数全为指针/POD（MSVC C2712：本函数不得有需展开的局部对象，
 * std::string 由调用方构造后以指针传入）。返回 0=成功，
 * 1=load 返回 false，2=activate 返回 false，3=捕获到异常。 */
int loadActivateGuarded(IPluginInstance* inst, const std::string* path,
                        const std::string* pluginId,
                        const PluginMetadata* seed, double sampleRate,
                        uint32_t maxBlockSize) {
#if defined(_MSC_VER)
    __try {
        if (!inst->load(*path, *pluginId, seed)) return 1;
        if (!inst->activate(sampleRate, maxBlockSize)) return 2;
        return 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return 3;
    }
#else
    try {
        if (!inst->load(*path, *pluginId, seed)) return 1;
        if (!inst->activate(sampleRate, maxBlockSize)) return 2;
        return 0;
    } catch (...) {
        return 3;
    }
#endif
}

/* PLG-05: reactivate 的 activate 同样需要 SEH 守卫（镜像
 * loadActivateGuarded）。参数全 POD/指针，满足 MSVC C2712。
 * 返回 0=成功 1=activate 返回 false 2=捕获异常。 */
int reactivateGuarded(IPluginInstance* inst, int channelHint,
                      double sampleRate, uint32_t maxBlockSize,
                      uint32_t* latencyOut, bool* transportFailedOut,
                      PluginBusInfo* busOut) {
#if defined(_MSC_VER)
    __try {
        inst->setChannelHint(channelHint);
        if (!inst->activate(sampleRate, maxBlockSize)) return 1;
        *latencyOut = inst->getLatency();
        *transportFailedOut = inst->hostTransportFailed();
        *busOut = inst->busInfo();
        return 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return 2;
    }
#else
    try {
        inst->setChannelHint(channelHint);
        if (!inst->activate(sampleRate, maxBlockSize)) return 1;
        *latencyOut = inst->getLatency();
        *transportFailedOut = inst->hostTransportFailed();
        *busOut = inst->busInfo();
        return 0;
    } catch (...) {
        return 2;
    }
#endif
}

/* Q0-1 加载分类：实例 load 返回 false 后，在同一控制线程就地读
 * 平台模块端口的最近错误并映射到 PluginFaultCategory。Windows
 * 用数值码；POSIX 的 dlopen errno 不可靠，按 port 头契约改读
 * dlerror 快照文本判读。判不出的一律 LoadFailed，不臆测；
 * 本映射是尽力而为（load 内部若在模块打开后又做过其他系统
 * 调用，错误码可能已被覆盖），类别缺失不影响闩锁本身成立。 */
int classifyLoadFailure() {
#if defined(_WIN32)
    switch (auradsp::platform::module_last_error()) {
        case 193: return static_cast<int>(PluginFaultCategory::ArchMismatch); // ERROR_BAD_EXE_FORMAT
        case 5:   return static_cast<int>(PluginFaultCategory::Unreadable);   // ERROR_ACCESS_DENIED
        case 2:   // ERROR_FILE_NOT_FOUND
        case 3:   // ERROR_PATH_NOT_FOUND
            return static_cast<int>(PluginFaultCategory::NotFound);
        default:  return static_cast<int>(PluginFaultCategory::LoadFailed);
    }
#else
    const char* text = auradsp::platform::module_last_error_text();
    std::string t = text ? text : "";
    for (char& c : t) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    if (t.find("wrong elf class") != std::string::npos)
        return static_cast<int>(PluginFaultCategory::ArchMismatch);
    if (t.find("permission denied") != std::string::npos)
        return static_cast<int>(PluginFaultCategory::Unreadable);
    if (t.find("no such file") != std::string::npos)
        return static_cast<int>(PluginFaultCategory::NotFound);
    return static_cast<int>(PluginFaultCategory::LoadFailed);
#endif
}

void quarantineAbandonedInstance(std::unique_ptr<IPluginInstance> inst) {
    static auto* s_leak = new std::vector<std::unique_ptr<IPluginInstance>>();
    static std::mutex s_leakMutex;
    std::lock_guard<std::mutex> lock(s_leakMutex);
    s_leak->push_back(std::move(inst));
}

/* B3（2026-10-24）：等 RT 退出临界区的有界等待。
 * 原实现「spins < kQuiesceSpinLimit 且 inFlight.wait(0)」是立即返回的空转：
 * atomic::wait(old) 只在「当前值 == old」时阻塞，而这里值恒非零——所谓
 * 4096 转上限实为几十 µs，正常在途块（2.67~93ms）必然超限，于是几乎每次
 * 卸载都走「强制排空」分支：硬清零计数后照常销毁，而 RT 可能正拿着实例跑
 * process()（use-after-free），与 inflight_guard.h 的契约正好相反。
 * 现改为：无系统调用快自旋 → sleep_ms(1) 墙钟轮询到 kQuiesceWaitMs。
 * 返回 false = RT 异常滞留，调用方必须保留实例（移入隔离区），绝不释放。 */
static bool waitQuiesce(std::atomic<uint32_t>& inFlight) {
    uint32_t spins = 0;
    const uint64_t deadline = platform::now_ms() + kQuiesceWaitMs;
    for (;;) {
        if (inFlight.load(std::memory_order_relaxed) == 0) return true;
        if (++spins <= kQuiesceSpinLimit) {
            platform::cpu_relax();
            continue;
        }
        if (platform::now_ms() >= deadline) return false;
        platform::sleep_ms(1);
    }
}

void PluginHostManager::latchSlotFault(size_t slot, int stage, int category) {
    if (slot >= kMaxPluginSlots) return;
    PluginSlot& s = m_slots[slot];
    s.faultStage.store(stage, std::memory_order_relaxed);
    s.faultCategory.store(category, std::memory_order_relaxed);
    s.fault.store(true, std::memory_order_release);
    s.bypassReadyCv.notify_all();
    // 与旁路切换同口径：状态翻转后首个音频块必然刷新遥测，
    // 不让 UI/回传读到故障前的陈旧值。
    resetTelemetryGateSlot(slot);
}

void PluginHostManager::clearSlotFault(size_t slot) {
    if (slot >= kMaxPluginSlots) return;
    PluginSlot& s = m_slots[slot];
    s.fault.store(false, std::memory_order_release);
    s.faultStage.store(0, std::memory_order_relaxed);
    s.faultCategory.store(0, std::memory_order_relaxed);
    s.lastLoadCategory.store(0, std::memory_order_relaxed);
}

std::unique_ptr<IPluginInstance> PluginHostManager::unloadPluginSlotLocked(size_t slot) {
    if (slot >= kMaxPluginSlots) return nullptr;
    PluginSlot& s = m_slots[slot];
    clearSlotFault(slot);
    /* [审查 M7 补漏二 2026-11-25] 快照随实例生命周期复位：旧实例的
     * 传输失联快照若留到新实例落座，链组件在首块前以 isBypassedSlot
     * 判旁路、永不调用 process，快照便永无刷新机会——重载后恒直通
     * （smoke_plugin_host_process [7] 定罪）。卸载 choke point 在此
     * 清零，落座点（loadSlot/reactivateSlot）以新实例活读回填。 */
    s.transportFailed.store(false, std::memory_order_relaxed);
    s.instanceBypassed.store(false, std::memory_order_relaxed);
    s.remoteClientKind.store(0, std::memory_order_relaxed);
    s.latency.store(0, std::memory_order_relaxed);
    s.editorOpen.store(false, std::memory_order_relaxed);
    s.bypassReady.store(false, std::memory_order_release);
    std::atomic_store(&s.statusCache, std::shared_ptr<const std::string>{});
    s.hasActive.store(false, std::memory_order_release);
    s.destroyPending.store(true, std::memory_order_release);
    std::atomic_thread_fence(std::memory_order_acquire);

    const bool quiesced = waitQuiesce(s.inFlight);
    s.destroyPending.store(false, std::memory_order_relaxed);
    s.bypassReadyCv.notify_all();

    s.latency.store(0, std::memory_order_relaxed);
    s.mainInChannels.store(2, std::memory_order_relaxed);
    s.mainOutChannels.store(2, std::memory_order_relaxed);
    s.processCalls.store(0, std::memory_order_relaxed);
    s.inRmsBits.store(0, std::memory_order_relaxed);
    s.outRmsBits.store(0, std::memory_order_relaxed);
    s.maxDiffBits.store(0, std::memory_order_relaxed);
    s.lastFrames.store(0, std::memory_order_relaxed);
    resetTelemetryGateSlot(slot);

    std::unique_ptr<IPluginInstance> instance = std::move(s.instance);
    if (!instance) return nullptr;
    pluginParamSyncUnregister(instance.get());
    if (!quiesced) {
        s.inFlight.store(0, std::memory_order_relaxed);
        quarantineAbandonedInstance(std::move(instance));
        AURADSP_WARN_S("[DBG Slot] unloadLocked[" << slot
                        << "] quarantined (RT still in-flight after "
                        << kQuiesceWaitMs << "ms)");
        return nullptr;
    }
    return instance;
}

void PluginHostManager::unloadPluginSlot(size_t slot) {
    if (slot >= kMaxPluginSlots) return;
#ifndef AURADSP_HOST_INPROC
    /* PLUG-ISO-1：影子会话随主实例卸载一并收尾（先拉回最终状态
     * 再关——closeIsolatedEditorLocked 内含最终拉取）。 */
    if (m_editorIso[slot].active.load(std::memory_order_acquire)) {
        // PLG-30: close without m_hostMutex -- the final pull waits
        // for the sync step, which itself needs m_hostMutex.
        closeIsolatedEditorLocked(slot);
    }
#endif
    std::lock_guard<std::mutex> lifecycleLock(m_slotLifecycleMutex[slot]);
    std::unique_ptr<IPluginInstance> instance;
    {
        std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
        instance = unloadPluginSlotLocked(slot);
    }
    destroyInstance(slot, std::move(instance));
}

bool PluginHostManager::loadPluginSlot(size_t slot, const std::string& path, const std::string& pluginId, double sampleRate, uint32_t maxBlockSize,
                                      const platform::ModuleTrustedIdentity* trusted) {
    if (slot >= kMaxPluginSlots) return false;
#ifndef AURADSP_HOST_INPROC
    /* PLUG-ISO-1：同 submitSlotLoadAsync，换载前先收隔离会话。 */
    if (m_editorIso[slot].active.load(std::memory_order_acquire)) {
        // PLG-30: close without m_hostMutex -- the final pull waits
        // for the sync step, which itself needs m_hostMutex.
        closeIsolatedEditorLocked(slot);
    }
#endif
    std::lock_guard<std::mutex> lifecycleLock(m_slotLifecycleMutex[slot]);

#ifndef AURADSP_HOST_INPROC
    const PluginBinaryArch loadArch = resolvePluginBinaryArch(path);
    if (loadArch != PluginBinaryArch::Unknown && loadArch != hostNativeArch() &&
        !PluginScanner::archHostAvailable(hostArchForPluginArch(loadArch))) {
        m_slots[slot].lastLoadCategory.store(
            static_cast<int>(PluginFaultCategory::ArchMismatch),
            std::memory_order_relaxed);
        latchSlotFault(slot, static_cast<int>(PluginFaultStage::Load),
                       static_cast<int>(PluginFaultCategory::ArchMismatch));
        return false;
    }
    auto client = remoteClientFor(path);
    // 远程宿主加载分支：
    // ① 全局进程外模式（m_remoteMode 为真且 client 有效）；
    // ② 或者是跨架构插件命中对应宿主（x86 位桥 / ARM64 上的 x64 宿主等），
    //    即使本机架构走进程内，跨架构插件也必须且可以走对应宿主。
    if (client && (m_remoteMode || client->arch() != hostNativeHostArch())) {
        std::unique_ptr<IPluginInstance> oldInstance;
        {
            std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
            m_sampleRate = sampleRate;
            m_maxBlockSize = maxBlockSize;
            oldInstance = detachInstanceLocked(slot);
        }
        if (oldInstance) destroyInstance(slot, std::move(oldInstance));

        ensureChannelScratch(maxBlockSize);
        client->setChannelHint(
            static_cast<uint32_t>(m_channelHint.load(std::memory_order_relaxed)));
        auto instance = std::make_unique<ProcessPluginProxy>(
            client, slot, sampleRate, maxBlockSize);
        if (!instance->loadTrusted(path, pluginId, trusted)) {
            // Q1：远端加载失败同样闩锁（类别粒度到 load_failed：
            // 宿主内的细分类在其自身状态里，本侧只表「加载失败」）。
            m_slots[slot].lastLoadCategory.store(
                static_cast<int>(PluginFaultCategory::LoadFailed),
                std::memory_order_relaxed);
            latchSlotFault(slot, static_cast<int>(PluginFaultStage::Load),
                           static_cast<int>(PluginFaultCategory::LoadFailed));
            return false;
        }

        /* R-1：宿主进程懒启动于本分支的首个请求（setChannelHint/load），
         * 而 create 期 updateFormat 的转发被 alive() 守卫跳过、此后不再补发，
         * 宿主侧格式与通道 scratch 可能从未初始化（processSlotInterleaved
         * 静默直通）。Op::Load 消息虽已携带格式，此处再补发一次 updateFormat
         * 作为兜底：保证宿主侧格式/scratch 与引擎当前格式一致，且覆盖
         * create 之后、load 之前发生过格式变更的场景。 */
        client->updateFormat(sampleRate, maxBlockSize);

        {
            std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
            commitInstanceLocked(slot, std::move(instance));
        }
        return true;
    }
#endif

    // PLG-27: heavy load/activate outside m_hostMutex via the same
    // prepare/commit split as the async path; only detach/commit
    // take the lock briefly.
    std::unique_ptr<IPluginInstance> oldInstance;
    {
        std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
        m_sampleRate = sampleRate;
        m_maxBlockSize = maxBlockSize;
        oldInstance = unloadPluginSlotLocked(slot);
    }
    destroyInstance(slot, std::move(oldInstance));
    std::unique_ptr<IPluginInstance> instance;
    try {
        instance = prepareInstance(slot, path, pluginId, sampleRate, maxBlockSize, trusted);
    } catch (...) {
        instance.reset();
    }
    if (!instance) {
        int category = m_slots[slot].lastLoadCategory.load(
            std::memory_order_relaxed);
        if (category == 0)
            category = static_cast<int>(PluginFaultCategory::LoadFailed);
        latchSlotFault(slot, static_cast<int>(PluginFaultStage::Load), category);
        return false;
    }
    double currentRate;
    uint32_t currentBlock;
    {
        std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
        commitInstanceLocked(slot, std::move(instance));
        currentRate = m_sampleRate;
        currentBlock = m_maxBlockSize;
    }
    // PLG-31: format changed during prepare -- reactivate to current.
    if (currentRate != sampleRate || currentBlock != maxBlockSize) {
        reactivateSlot(slot, m_channelHint.load(), currentRate, currentBlock);
    }
    return true;
}

void PluginHostManager::setBypassSlot(size_t slot, bool bypass) {
    if (slot >= kMaxPluginSlots) return;
    PluginSlot& s = m_slots[slot];
    {
        std::lock_guard<std::mutex> lock(s.bypassStateMutex);
        s.bypassGeneration.fetch_add(1, std::memory_order_relaxed);
        s.bypassReady.store(false, std::memory_order_release);
        s.bypassed.store(bypass, std::memory_order_release);
        s.bypassSyncPending.store(true, std::memory_order_release);
    }
    resetTelemetryGateSlot(slot);
    notifyControlWorker();
}

bool PluginHostManager::isBypassedSlot(size_t slot) const {
    if (slot >= kMaxPluginSlots) return true;
    // 有效旁路 = 手动旁路 || 故障闩锁（Q1）|| 传输层失联（既有）。
    // 状态 JSON 与链组件都只问本函数，故故障槽在所有消费者眼里
    // 与手动旁路同形（文案恒「旁路」），成因只经 fault 字段区分。
    if (m_slots[slot].fault.load(std::memory_order_acquire)) return true;
    if (m_slots[slot].bypassed.load(std::memory_order_acquire)) return true;
    if (m_slots[slot].instanceBypassed.load(std::memory_order_acquire)) return true;
    if (!m_slots[slot].bypassReady.load(std::memory_order_acquire)) return true;
    if (m_channelHintApplying.load(std::memory_order_seq_cst)) return true;
    /* [审查 M7 2026-11-24] 传输失联读原子快照（process 路径每块在
     * 在途守卫内发布）：本函数在 RT 每块被调，裸解引用 instance 与
     * 控制线程销毁存在 UAF 窗口，不再直读实例。 */
    return m_slots[slot].transportFailed.load(std::memory_order_acquire);
}

uint32_t PluginHostManager::getLatencySlot(size_t slot) const {
    if (slot >= kMaxPluginSlots) return 0;
    // E15 v2：进程外代理的传输延迟 = 插件延迟 + (每次回调块数)×128——随回调
    // 块大小自适应（实测 128→+128、256→+256、512→+512、1024→+1024，延迟恒
    // 为 1 个回调）。故这里返回实例的**实时值**而非加载快照：快照是首块前的
    // 128 口径，用它做 PDC 会在 512 帧设备上欠补 384 帧（8ms）。
    /* [审查 M7 2026-11-24] 实时延迟读原子值：进程外代理的延迟随回调
     * 块大小变化，由 process 路径每块在在途守卫内把实例实时值发布到
     * latency 原子（见 processSlot），本函数不再裸解引用 instance
     * （RT 每块调用，与销毁并发即 UAF 窗口）。 */
    return m_slots[slot].latency.load(std::memory_order_relaxed);
}

bool PluginHostManager::hasActivePluginSlot(size_t slot) const {
    if (slot >= kMaxPluginSlots) return false;
    return m_slots[slot].hasActive.load(std::memory_order_acquire);
}

std::string PluginHostManager::getStatusJsonSlot(size_t slot) const {
    if (slot >= kMaxPluginSlots) return "{}";
    /* PLUG-ISO-1：隔离会话状态先取快照；editorCrash 是一次性标志，
     * 本次状态读取消费它（任一分支读到即算送达）。 */
    bool isoActive = false, isoOpen = false, isoCrash = false;
    bool isoPushFailed = false;
#ifndef AURADSP_HOST_INPROC
    isoActive = m_editorIso[slot].active.load(std::memory_order_acquire);
    isoOpen = m_editorIso[slot].open.load(std::memory_order_acquire);
    isoCrash = m_editorIso[slot].crashPending.exchange(
        false, std::memory_order_acq_rel);
    isoPushFailed = m_editorIso[slot].pushFailed.exchange(
        false, std::memory_order_acq_rel);
#endif
    auto cached = std::atomic_load(&m_slots[slot].statusCache);
    std::unique_lock<std::recursive_mutex> lock(m_hostMutex, std::try_to_lock);
    if (!lock.owns_lock()) {
        if (cached && !isoCrash && !isoPushFailed) return *cached;
        std::ostringstream fallback;
        fallback << "{\"slot\":" << slot
                 << ",\"hasActive\":" << (m_slots[slot].hasActive.load() ? "true" : "false")
                 << ",\"bypassed\":" << (isBypassedSlot(slot) ? "true" : "false")
                 << ",\"fault\":" << (m_slots[slot].fault.load() ? "true" : "false")
                 << ",\"faultStage\":\"" << pluginFaultStageName(m_slots[slot].faultStage.load()) << "\""
                 << ",\"faultCategory\":\"" << pluginFaultCategoryName(m_slots[slot].faultCategory.load()) << "\""
                 << ",\"latency\":" << getLatencySlot(slot)
                 << ",\"editorIsolated\":" << (isoActive ? "true" : "false")
                 << ",\"editorCrash\":" << (isoCrash ? "true" : "false")
                 << ",\"editorPushFailed\":" << (isoPushFailed ? "true" : "false")
                 << ",\"plugin\":null}";
        return fallback.str();
    }
    const bool editorOpen = isoActive
                                ? isoOpen
                                : (m_slots[slot].instance
                                       ? m_slots[slot].instance->isEditorOpen()
                                       : false);
    m_slots[slot].editorOpen.store(editorOpen, std::memory_order_relaxed);
    std::ostringstream ss;
    ss << "{"
       << "\"slot\":" << slot << ","
       << "\"hasActive\":" << (m_slots[slot].hasActive.load() ? "true" : "false") << ","
       << "\"bypassed\":" << (isBypassedSlot(slot) ? "true" : "false") << ","
       << "\"fault\":" << (m_slots[slot].fault.load(std::memory_order_acquire) ? "true" : "false") << ","
       << "\"faultStage\":\"" << pluginFaultStageName(m_slots[slot].faultStage.load(std::memory_order_relaxed)) << "\","
       << "\"faultCategory\":\"" << pluginFaultCategoryName(m_slots[slot].faultCategory.load(std::memory_order_relaxed)) << "\","
       << "\"latency\":" << getLatencySlot(slot) << ","
       << "\"insertStage\":" << m_slots[slot].insertStage.load() << ","
       << "\"channels\":" << m_slots[slot].channelMask.load() << ","
       << "\"processCalls\":" << m_slots[slot].processCalls.load(std::memory_order_relaxed) << ","
       << "\"inRms\":" << finiteOrZero(unpackFloat(m_slots[slot].inRmsBits.load(std::memory_order_relaxed))) << ","
       << "\"outRms\":" << finiteOrZero(unpackFloat(m_slots[slot].outRmsBits.load(std::memory_order_relaxed))) << ","
       << "\"maxDiff\":" << finiteOrZero(unpackFloat(m_slots[slot].maxDiffBits.load(std::memory_order_relaxed))) << ","
       << "\"lastFrames\":" << m_slots[slot].lastFrames.load(std::memory_order_relaxed) << ","
       << "\"isEditorOpen\":" << (editorOpen ? "true" : "false") << ","
       << "\"editorIsolated\":" << (isoActive ? "true" : "false") << ","
       << "\"editorCrash\":" << (isoCrash ? "true" : "false") << ","
       << "\"editorPushFailed\":" << (isoPushFailed ? "true" : "false") << ",";
    const PluginBusInfo bus = m_slots[slot].instance ? m_slots[slot].instance->busInfo()
                                                      : PluginBusInfo{};
    ss << "\"busInfo\":{"
       << "\"inputs\":" << bus.inputBuses << ","
       << "\"outputs\":" << bus.outputBuses << ","
       << "\"auxInputs\":" << bus.auxInputBuses << ","
       << "\"auxOutputs\":" << bus.auxOutputBuses << ","
       << "\"mainInChannels\":" << bus.mainInChannels << ","
       << "\"mainOutChannels\":" << bus.mainOutChannels
       << "},";
#ifndef AURADSP_HOST_INPROC
    if (m_remoteMode || dynamic_cast<ProcessPluginProxy*>(m_slots[slot].instance.get())) {
        bool remoteFailed = false;
        uint32_t transportLatency = 0;
        uint64_t inputOverflows = 0;
        uint64_t outputOverflows = 0;
        uint64_t seqGaps = 0;
        uint32_t inFlight = 0;
        uint32_t maxInFlight = 0;
        uint32_t depthViolations = 0;
        uint32_t depthDrops = 0;
        uint32_t depthTarget = 0;
        if (auto* proxy = dynamic_cast<ProcessPluginProxy*>(m_slots[slot].instance.get())) {
            remoteFailed = proxy->remoteFailed();
            transportLatency = proxy->transportLatency();
            inputOverflows = proxy->inputOverflows();
            outputOverflows = proxy->outputOverflows();
            seqGaps = proxy->seqGaps();
            // E15：流水深不变量观测（inFlight 恒 0/1；maxInFlight 应恒 1；
            // depthViolations 恒 0——非 0 即 latency 上报失真）。
            inFlight = proxy->inFlight();
            maxInFlight = proxy->maxInFlight();
            depthViolations = proxy->depthViolations();
            depthDrops = proxy->depthDrops();
            depthTarget = proxy->depthTarget();
        }
        ss << "\"remoteMode\":true,"
           << "\"remoteFailed\":" << (remoteFailed ? "true" : "false") << ","
           << "\"transportLatency\":" << transportLatency << ","
           << "\"inputOverflows\":" << inputOverflows << ","
           << "\"outputOverflows\":" << outputOverflows << ","
           << "\"seqGaps\":" << seqGaps << ","
           << "\"inFlight\":" << inFlight << ","
           << "\"maxInFlight\":" << maxInFlight << ","
           << "\"depthViolations\":" << depthViolations << ","
           << "\"depthDrops\":" << depthDrops << ","
           << "\"depthTarget\":" << depthTarget << ",";
    }
#endif
    if (m_slots[slot].instance) {
        const auto& meta = m_slots[slot].instance->getMetadata();
        ss << "\"plugin\":" << meta.toJson();
    } else {
        ss << "\"plugin\":null";
    }
    ss << "}";
    auto result = std::make_shared<const std::string>(ss.str());
    std::atomic_store(&m_slots[slot].statusCache, result);
    return *result;
}

bool PluginHostManager::savePresetSlot(size_t slot, const std::string& filePath) {
    if (slot >= kMaxPluginSlots) return false;
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    if (m_slots[slot].instance && m_slots[slot].hasActive.load()) {
        return m_slots[slot].instance->savePreset(filePath);
    }
    return false;
}

bool PluginHostManager::loadPresetSlot(size_t slot, const std::string& filePath) {
    if (slot >= kMaxPluginSlots) return false;
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    if (m_slots[slot].instance && m_slots[slot].hasActive.load()) {
        const bool ok = m_slots[slot].instance->loadPreset(filePath);
#ifndef AURADSP_HOST_INPROC
        /* PLUG-ISO-1：隔离会话期间的外部换预设（用户在 App 里应用
         * 预设）必须同步推给影子实例，否则影子里的旧状态会在下个
         * 拉取周期把新预设盖回去。同步线程自己的应用不回推（其
         * 内容本就来自影子）。 */
        if (ok && m_editorIso[slot].active.load(std::memory_order_acquire) &&
            !m_editorIso[slot].applyingSync.load(std::memory_order_acquire) &&
            m_editorClient) {
            if (m_editorClient->loadPreset(static_cast<uint32_t>(slot),
                                           filePath)) {
                std::ifstream in(filePath, std::ios::binary);
                std::string bytes((std::istreambuf_iterator<char>(in)),
                                  std::istreambuf_iterator<char>());
                if (!bytes.empty()) {
                    std::lock_guard<std::mutex> lk(m_editorIsoMutex);
                    m_editorIso[slot].lastAppliedState = std::move(bytes);
                }
            }
        }
#endif
        if (ok) {
            // A preset can change the plugin's latency; refresh the
            // snapshot like load/updateFormat/setChannelHint do, or
            // PDC and reported latency stay stale (in-proc AUD-01).
            m_slots[slot].latency.store(m_slots[slot].instance->getLatency(),
                                        std::memory_order_relaxed);
        }
        return ok;
    }
    return false;
}

void PluginHostManager::setInsertStageSlot(size_t slot, int stage) {
    if (slot >= kMaxPluginSlots) return;
    if (stage < 0) stage = 0;
    if (stage > 4) stage = 4;
    m_slots[slot].insertStage.store(stage, std::memory_order_release);
    // F-8a：阶段迁移后首个音频块刷新遥测（新阶段的测量不滞后到下一抽取点）
    resetTelemetryGateSlot(slot);
}

int PluginHostManager::getInsertStageSlot(size_t slot) const {
    if (slot >= kMaxPluginSlots) return 3;
    return m_slots[slot].insertStage.load(std::memory_order_acquire);
}

void PluginHostManager::setChannelMaskSlot(size_t slot, uint32_t mask) {
    if (slot >= kMaxPluginSlots) return;
    m_slots[slot].channelMask.store(mask & 0xFFu, std::memory_order_release);
}

uint32_t PluginHostManager::getChannelMaskSlot(size_t slot) const {
    if (slot >= kMaxPluginSlots) return 0;
    return m_slots[slot].channelMask.load(std::memory_order_acquire);
}

void PluginHostManager::getMainChannelsSlot(size_t slot, int* inChannels,
                                            int* outChannels) const {
    if (inChannels) *inChannels = 2;
    if (outChannels) *outChannels = 2;
    if (slot >= kMaxPluginSlots) return;
    if (inChannels) *inChannels = m_slots[slot].mainInChannels.load(std::memory_order_relaxed);
    if (outChannels) *outChannels = m_slots[slot].mainOutChannels.load(std::memory_order_relaxed);
}

void PluginHostManager::setChannelHint(int channels) {
    if (channels < 1) channels = 1;
    if (channels > auradsp::limits::kBusChannelsInt) {
        channels = auradsp::limits::kBusChannelsInt;
    }
    bool changed = false;
    {
        std::lock_guard<std::mutex> lock(m_channelHintMutex);
        const int previous = m_channelHint.load(std::memory_order_seq_cst);
        if (previous != channels) {
            m_channelHintGeneration.fetch_add(1, std::memory_order_relaxed);
            m_channelHintApplying.store(true, std::memory_order_seq_cst);
            m_channelHintSyncPending.store(channels, std::memory_order_release);
            m_channelHint.store(channels, std::memory_order_seq_cst);
            changed = true;
        }
    }
    if (changed) notifyControlWorker();
}

int PluginHostManager::getChannelHint() const {
    return m_channelHint.load(std::memory_order_acquire);
}

void PluginHostManager::processSlot(size_t slot, float* const* inChannels, float* const* outChannels,
                                    uint32_t numFrames, int inChannelCount, int outChannelCount) {
    if (slot >= kMaxPluginSlots) return;
    PluginSlot& s = m_slots[slot];
    /* 先计入 RT 临界区，再读 hasActive。控制线程的卸载顺序是
     * 「hasActive=false → 等 inFlight==0 → 销毁」，两者构成无竞态握手：
     * 若本线程的 fetch_add 晚于控制线程的检查，本线程随后读到的
     * hasActive 必为 false（acq_rel 与 release store 建立了 happens-before），
     * 于是不会触碰已释放的实例。 */
    s.inFlight.fetch_add(1, std::memory_order_acq_rel);
    InFlightGuard guard(s.inFlight, s.destroyPending);

    // PLG-26: bound every array walk by the caller's actual widths.
    const int copyChannels = (std::max)(0, (std::min)(inChannelCount, outChannelCount));
    const int outCount = (std::max)(0, outChannelCount);
    if (!s.hasActive.load(std::memory_order_acquire) || s.bypassed.load(std::memory_order_acquire) ||
        s.instanceBypassed.load(std::memory_order_acquire) ||
        !s.bypassReady.load(std::memory_order_acquire) ||
        m_channelHintApplying.load(std::memory_order_seq_cst) ||
        s.fault.load(std::memory_order_acquire)) {
        if (inChannels != outChannels && inChannels && outChannels) {
            for (int ch = 0; ch < copyChannels; ++ch) {
                if (inChannels[ch] && outChannels[ch]) {
                    std::memcpy(outChannels[ch], inChannels[ch], numFrames * sizeof(float));
                }
            }
        }
        return;
    }

    /* SEH/异常段已隔离到 processSlotGuarded（MSVC C2712：无析构函数才能用 __try） */
    s.processCalls.fetch_add(1, std::memory_order_relaxed);
    const int guardedRc = processSlotGuarded(s, inChannels, outChannels, numFrames);
    /* [审查 M7 2026-11-24] 在途守卫内发布实例快照：传输失联与实时
     * 延迟（代理延迟随块大小变）写入原子，供 RT 侧 getter 无锁读，
     * 不再在 getter 里裸解引用 instance。 */
    if (s.instance) {
        s.transportFailed.store(s.instance->hostTransportFailed(),
                                std::memory_order_relaxed);
        s.instanceBypassed.store(s.instance->isBypassed(),
                                 std::memory_order_relaxed);
        s.latency.store(s.instance->getLatency(), std::memory_order_relaxed);
    }
    if (guardedRc != 0) {
        // Q1（Part I D4）：故障闩锁取代 F-8a 的静默自动旁路。置
        // fault（处理级 / process_crash）后有效旁路经 isBypassedSlot
        // 成立，手动 bypass 标志保持不动——用户解除旁路不会误启
        // 肇事插件，恢复的唯一路径是重新加载（unload/commit 清
        // 闩锁）。闩锁内置遥测门复位（与 F-8a 既有口径一致）。
        latchSlotFault(slot, static_cast<int>(PluginFaultStage::Process),
                       static_cast<int>(PluginFaultCategory::ProcessCrash));
        if (inChannels != outChannels && inChannels && outChannels) {
            for (int ch = 0; ch < copyChannels; ++ch) {
                if (inChannels[ch] && outChannels[ch]) {
                    std::memcpy(outChannels[ch], inChannels[ch], numFrames * sizeof(float));
                }
            }
        }
        return;
    }

    // 清洗 NaN / Inf 并钳位极限值，彻底阻止毒化传播到下游 JamesDSP 滤波器
    if (outChannels) {
        for (int ch = 0; ch < outCount; ++ch) {
            if (!outChannels[ch]) continue;
            float* dst = outChannels[ch];
            for (uint32_t i = 0; i < numFrames; ++i) {
                const float v = dst[i];
                if (!std::isfinite(v)) {
                    dst[i] = 0.0f;
                } else if (v > 10.0f) {
                    dst[i] = 10.0f;
                } else if (v < -10.0f) {
                    dst[i] = -10.0f;
                }
            }
        }
    }
}

void PluginHostManager::processSlotInterleaved(size_t slot, float* interleaved,
                                                uint32_t numFrames, uint32_t channels,
                                                uint32_t mask) {
    if (slot >= kMaxPluginSlots || !interleaved || numFrames == 0 || channels == 0) return;
    // Wider than the bus: pass through untouched rather than
    // clamping the stride and corrupting every channel offset.
    if (channels > auradsp::limits::kBusChannels) return;
    mask &= (1u << channels) - 1u;
    if (mask == 0) return;
    /* [审查 M6 2026-11-24] 本块只取一次当前代 scratch 并整块使用：
     * 控制侧扩容只换原子指针、旧代不释放，故整块内指针恒有效。 */
    ChannelScratch* sc = m_scratchCurrent.load(std::memory_order_acquire);
    if (!sc || numFrames > sc->block || !sc->in[0] || !sc->out[0] || !sc->zero) {
        // PLG-25: do not silently pass through an active slot.
        PluginSlot& fs = m_slots[slot];
        if (fs.hasActive.load(std::memory_order_acquire) &&
            !fs.fault.load(std::memory_order_acquire)) {
            latchSlotFault(slot, static_cast<int>(PluginFaultStage::Process),
                           static_cast<int>(PluginFaultCategory::ProcessCrash));
        }
        return;
    }
    auto& scIn = sc->in;
    auto& scOut = sc->out;
    auto& scZero = sc->zero;

    PluginSlot& s = m_slots[slot];
    s.inFlight.fetch_add(1, std::memory_order_acq_rel);
    InFlightGuard guard(s.inFlight, s.destroyPending);
    if (!s.hasActive.load(std::memory_order_acquire) ||
        s.bypassed.load(std::memory_order_acquire) ||
        s.instanceBypassed.load(std::memory_order_acquire) ||
        !s.bypassReady.load(std::memory_order_acquire) ||
        m_channelHintApplying.load(std::memory_order_seq_cst) ||
        s.fault.load(std::memory_order_acquire)) {
        return;
    }

    /* F-8a：遥测测量按块抽取。音频路径（解交织/插件 process/分组 scatter）
     * 完全不受影响；未命中抽取点时跳过 RMS/diff 累加，sampleCount 保持 0，
     * 末尾既有 `if (sampleCount > 0)` 守卫自然不会触发 recordTelemetry。 */
    const bool sampleTelemetry = claimTelemetrySample(slot);

    for (uint32_t i = 0; i < numFrames; ++i) {
        for (uint32_t ch = 0; ch < channels; ++ch) {
            scIn[ch][i] = interleaved[i * channels + ch];
        }
    }

    double inSum = 0.0;
    double outSum = 0.0;
    float maxDiff = 0.0f;
    uint32_t sampleCount = 0;

    auto accumulate = [&](const float* in, const float* out) {
        if (!sampleTelemetry) return;
        for (uint32_t i = 0; i < numFrames; ++i) {
            const float a = in[i];
            const float b = out[i];
            inSum += static_cast<double>(a) * a;
            outSum += static_cast<double>(b) * b;
            const float diff = std::fabs(b - a);
            if (diff > maxDiff) maxDiff = diff;
        }
        sampleCount += numFrames;
    };

    if (s.instance && s.instance->interleavedTransport()) {
        /* E13: 交错传输路径（remote 代理分支）此前从不递增 processCalls——
         * 该计数只存在于平面 processSlot，进程内链组件经 else 分支的交错→
         * 平面转换间接计数，remote 路径则全程为 0（遥测盲区，R-1 遗留①）。
         * 仅在此分支递增：else 分支由其内部 processSlot 计数，避免双计。 */
        s.processCalls.fetch_add(1, std::memory_order_relaxed);
        if (s.hasActive.load(std::memory_order_acquire) &&
            !s.bypassed.load(std::memory_order_acquire) &&
            !s.instanceBypassed.load(std::memory_order_acquire) &&
            s.bypassReady.load(std::memory_order_acquire) &&
            !m_channelHintApplying.load(std::memory_order_seq_cst) &&
            !s.fault.load(std::memory_order_acquire)) {
            /* F-8a（续）+ Q1：processInterleaved 崩溃 → 故障闩锁，
             * 镜像 processSlot 的崩溃恢复路径（闩锁内置遥测门复位）。 */
            if (processInterleavedGuarded(s, interleaved, numFrames, channels, mask) != 0) {
                latchSlotFault(slot, static_cast<int>(PluginFaultStage::Process),
                               static_cast<int>(PluginFaultCategory::ProcessCrash));
            }
            /* [审查 M7 补漏 2026-11-24] 交错/remote 路径同 processSlot
             * 口径发布快照：代理延迟随块大小逐块变，此前只有平面路径
             * 发布，getLatencySlot 在本路径恒读激活期旧值（AUD-01 复现
             * 与宿主进程烟测各挂一处：数值恒慢一个块大小相位）。 */
            if (s.instance) {
                s.transportFailed.store(s.instance->hostTransportFailed(),
                                        std::memory_order_relaxed);
                s.instanceBypassed.store(s.instance->isBypassed(),
                                         std::memory_order_relaxed);
                s.latency.store(s.instance->getLatency(),
                                std::memory_order_relaxed);
            }
            /* [审查 L6 2026-11-25] 交错/remote 路径补与平面路径同口径的
             * NaN/Inf 清洗：guarded 调用直写 interleaved，此前毒化样本
             * 可穿过本路径传播到下游（现行宿主虽在宿主侧清洗，引擎侧
             * 不得依赖对端实现）。 */
            for (uint32_t ch = 0; ch < channels; ++ch) {
                if (!(mask & (1u << ch))) continue;
                for (uint32_t i = 0; i < numFrames; ++i) {
                    float& v = interleaved[i * channels + ch];
                    if (!std::isfinite(v)) v = 0.0f;
                    else if (v > 10.0f) v = 10.0f;
                    else if (v < -10.0f) v = -10.0f;
                }
            }
        }
        if (sampleTelemetry) {
            for (uint32_t ch = 0; ch < channels; ++ch) {
                if (!(mask & (1u << ch))) continue;
                for (uint32_t i = 0; i < numFrames; ++i) {
                    const float a = scIn[ch][i];
                    const float b = interleaved[i * channels + ch];
                    inSum += static_cast<double>(a) * a;
                    outSum += static_cast<double>(b) * b;
                    const float diff = std::fabs(b - a);
                    if (diff > maxDiff) maxDiff = diff;
                }
                sampleCount += numFrames;
            }
        }
    } else {
        int inChannels = 2;
        int outChannels = 2;
        getMainChannelsSlot(slot, &inChannels, &outChannels);
        if (inChannels <= 0) inChannels = 2;
        if (outChannels <= 0) outChannels = inChannels;
        if (inChannels > auradsp::limits::kBusChannelsInt) {
            inChannels = auradsp::limits::kBusChannelsInt;
        }
        if (outChannels > auradsp::limits::kBusChannelsInt) {
            outChannels = auradsp::limits::kBusChannelsInt;
        }

        auto fillOutput = [&](int count, const float* first) {
            for (int ch = 0; ch < count; ++ch) {
                if (ch < 2 && first && ch == 0) {
                    std::memcpy(scOut[ch].get(), first,
                                static_cast<size_t>(numFrames) * sizeof(float));
                } else if (first) {
                    std::memcpy(scOut[ch].get(), first,
                                static_cast<size_t>(numFrames) * sizeof(float));
                } else {
                    std::memset(scOut[ch].get(), 0,
                                static_cast<size_t>(numFrames) * sizeof(float));
                }
            }
        };

        if (inChannels == 1) {
            for (uint32_t ch = 0; ch < channels; ++ch) {
                if (!(mask & (1u << ch))) continue;
                fillOutput(outChannels, scIn[ch].get());
                float* inPtrs[1] = {scIn[ch].get()};
                float* outPtrs[8] = {};
                for (int oc = 0; oc < outChannels; ++oc) outPtrs[oc] = scOut[oc].get();
                processSlot(slot, inPtrs, outPtrs, numFrames,
                            inChannels == 1 ? 1 : (inChannels == 2 ? 2 : inChannels),
                            outChannels);
                for (uint32_t i = 0; i < numFrames; ++i) {
                    interleaved[i * channels + ch] = scOut[0][i];
                }
                accumulate(scIn[ch].get(), scOut[0].get());
            }
        } else if (inChannels == 2) {
            for (uint32_t base = 0; base + 1 < channels; base += 2) {
                const uint32_t group = mask & (3u << base);
                if (group == 0) continue;
                const uint32_t srcL = (group & 1u) ? base : base + 1;
                const uint32_t srcR = (group & 2u) ? base + 1 : srcL;
                std::memcpy(scOut[0].get(), scIn[srcL].get(),
                            static_cast<size_t>(numFrames) * sizeof(float));
                std::memcpy(scOut[1].get(), scIn[srcR].get(),
                            static_cast<size_t>(numFrames) * sizeof(float));
                for (int oc = 2; oc < outChannels; ++oc) {
                    std::memcpy(scOut[oc].get(), scIn[srcL].get(),
                                static_cast<size_t>(numFrames) * sizeof(float));
                }
                float* inPtrs[2] = {scIn[srcL].get(), scIn[srcR].get()};
                float* outPtrs[8] = {};
                for (int oc = 0; oc < outChannels; ++oc) outPtrs[oc] = scOut[oc].get();
                processSlot(slot, inPtrs, outPtrs, numFrames,
                            inChannels == 1 ? 1 : (inChannels == 2 ? 2 : inChannels),
                            outChannels);
                for (uint32_t i = 0; i < numFrames; ++i) {
                    if (group & 1u) interleaved[i * channels + base] = scOut[0][i];
                    if (group & 2u) interleaved[i * channels + base + 1] = scOut[1][i];
                }
                accumulate(scIn[srcL].get(), scOut[0].get());
                accumulate(scIn[srcR].get(), scOut[1].get());
            }
        } else {
            int selected[8] = {};
            int selectedCount = 0;
            for (uint32_t ch = 0; ch < channels && selectedCount < 8; ++ch) {
                if (mask & (1u << ch)) selected[selectedCount++] = static_cast<int>(ch);
            }
            for (int start = 0; start < selectedCount; start += inChannels) {
                const int groupCount =
                    (std::min)(inChannels, selectedCount - start);
                float* inPtrs[8] = {};
                float* outPtrs[8] = {};
                for (int j = 0; j < inChannels; ++j) {
                    inPtrs[j] = (j < groupCount)
                                    ? scIn[selected[start + j]].get()
                                    : scZero.get();
                }
                for (int j = 0; j < outChannels; ++j) {
                    outPtrs[j] = scOut[j].get();
                    if (j < groupCount) {
                        std::memcpy(scOut[j].get(), inPtrs[j],
                                    static_cast<size_t>(numFrames) * sizeof(float));
                    } else {
                        std::memset(scOut[j].get(), 0,
                                    static_cast<size_t>(numFrames) * sizeof(float));
                    }
                }
                processSlot(slot, inPtrs, outPtrs, numFrames,
                            inChannels == 1 ? 1 : (inChannels == 2 ? 2 : inChannels),
                            outChannels);
                for (int j = 0; j < groupCount; ++j) {
                    const int oc = (std::min)(j, outChannels - 1);
                    for (uint32_t i = 0; i < numFrames; ++i) {
                        interleaved[i * channels + selected[start + j]] =
                            scOut[oc][i];
                    }
                    accumulate(inPtrs[j], scOut[oc].get());
                }
            }
        }
    }

    if (sampleCount > 0) {
        const double denom = static_cast<double>(sampleCount);
        recordTelemetry(slot,
                        static_cast<float>(std::sqrt(inSum / denom)),
                        static_cast<float>(std::sqrt(outSum / denom)),
                        maxDiff,
                        numFrames);
    }
}

void PluginHostManager::recordTelemetry(size_t slot, float inRms, float outRms,
                                        float maxDiff, uint32_t frames) {
    if (slot >= kMaxPluginSlots) return;
    PluginSlot& s = m_slots[slot];
    s.inRmsBits.store(packFloat(inRms), std::memory_order_relaxed);
    s.outRmsBits.store(packFloat(outRms), std::memory_order_relaxed);
    s.maxDiffBits.store(packFloat(maxDiff), std::memory_order_relaxed);
    s.lastFrames.store(frames, std::memory_order_relaxed);
}

bool PluginHostManager::claimTelemetrySample(size_t slot) noexcept {
    if (slot >= kMaxPluginSlots) return false;
    PluginSlot& s = m_slots[slot];
    const uint32_t cur = s.telemetryCountdown.load(std::memory_order_relaxed);
    if (cur == 0) {
        s.telemetryCountdown.store(kTelemetryDecimation - 1, std::memory_order_relaxed);
        return true;
    }
    s.telemetryCountdown.store(cur - 1, std::memory_order_relaxed);
    return false;
}

void PluginHostManager::resetTelemetryGateSlot(size_t slot) noexcept {
    if (slot >= kMaxPluginSlots) return;
    m_slots[slot].telemetryCountdown.store(0, std::memory_order_relaxed);
}

// Legacy single-slot forward (slot 0).
// Only loadPlugin survives: it is the one still referenced by
// engine/plugins/tests/plugin_host_direct.cpp. The other six (unloadPlugin, setBypass,
// isBypassed, getLatency, hasActivePlugin, getStatusJson, process) had no
// callers anywhere in the repo -- the C ABI's own single-slot compatibility
// symbols forward straight to the *Slot functions and never used them.
bool PluginHostManager::loadPlugin(const std::string& path, const std::string& pluginId, double sampleRate, uint32_t maxBlockSize) {
    return loadPluginSlot(0, path, pluginId, sampleRate, maxBlockSize);
}

bool PluginHostManager::ensureChannelScratch(uint32_t maxBlockSize) {
    if (maxBlockSize == 0) return false;
    /* [审查 M6 2026-11-24] 代际发布：当前代够用直接返回；扩容建新代
     * 后原子换指针，旧代留置 m_scratchGenerations 不释放——RT 可能
     * 正读旧代，释放即 UAF（旧实现 reset 与 RT 无同步）。本函数只在
     * 控制线程（装载/格式路径）调用，代际表无需加锁。 */
    std::lock_guard<std::mutex> scratchLock(m_scratchMutex);
    ChannelScratch* cur = m_scratchCurrent.load(std::memory_order_acquire);
    if (cur && cur->block >= maxBlockSize) return true;
    auto gen = std::make_unique<ChannelScratch>();
    for (size_t ch = 0; ch < gen->in.size(); ++ch) {
        gen->in[ch].reset(new (std::nothrow) float[maxBlockSize]());
        gen->out[ch].reset(new (std::nothrow) float[maxBlockSize]());
        if (!gen->in[ch] || !gen->out[ch]) return false;
    }
    gen->zero.reset(new (std::nothrow) float[maxBlockSize]());
    if (!gen->zero) return false;
    gen->block = maxBlockSize;
    ChannelScratch* raw = gen.get();
    m_scratchGenerations.push_back(std::move(gen));
    m_scratchCurrent.store(raw, std::memory_order_release);
    return true;
}

/* [审查 M5 2026-11-24] 活动槽再激活协议：先摘活并排空 RT，再在
 * 宿主锁外串行执行插件控制调用；激活失败或排空超时必须保持 inactive。 */
void PluginHostManager::reactivateSlot(size_t slot, int channelHint,
                                       double sampleRate, uint32_t maxBlockSize) {
    if (slot >= kMaxPluginSlots) return;
    std::lock_guard<std::mutex> lifecycleLock(m_slotLifecycleMutex[slot]);
    PluginSlot& s = m_slots[slot];
    IPluginInstance* instance = nullptr;
    {
        std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
        if (!s.instance || !s.hasActive.load(std::memory_order_acquire)) return;
        s.hasActive.store(false, std::memory_order_release);
        if (!waitQuiesce(s.inFlight)) {
            latchSlotFault(slot, static_cast<int>(PluginFaultStage::Process),
                           static_cast<int>(PluginFaultCategory::ProcessCrash));
            return;
        }
        if (!s.instance) return;
        s.execInFlight.fetch_add(1, std::memory_order_acq_rel);
        instance = s.instance.get();
    }
    InFlightGuard execGuard(s.execInFlight, s.destroyPending);
    std::lock_guard<std::mutex> execLock(s.controlExecMutex);
    uint32_t latency = 0;
    bool transportFailed = false;
    PluginBusInfo bus{};
    const int rc = reactivateGuarded(instance, channelHint, sampleRate,
                                     maxBlockSize, &latency,
                                     &transportFailed, &bus);
    if (rc != 0) {
        latchSlotFault(slot, static_cast<int>(PluginFaultStage::Process),
                       static_cast<int>(PluginFaultCategory::ProcessCrash));
        return;
    }
    s.latency.store(latency, std::memory_order_relaxed);
    s.transportFailed.store(transportFailed, std::memory_order_relaxed);
    s.mainInChannels.store(bus.mainInChannels > 0 ? bus.mainInChannels : 2,
                           std::memory_order_relaxed);
    s.mainOutChannels.store(
        bus.mainOutChannels > 0 ? bus.mainOutChannels
                                : (bus.mainInChannels > 0 ? bus.mainInChannels : 2),
        std::memory_order_relaxed);
    {
        std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
        if (s.instance.get() == instance) {
            s.instanceBypassed.store(instance->isBypassed(),
                                     std::memory_order_relaxed);
            s.hasActive.store(true, std::memory_order_release);
        }
    }
    // PLG-21: a bypass sync deferred during the inactive window
    // must be retried now that the slot is active again.
    notifyControlWorker();
}

void PluginHostManager::updateFormat(double sampleRate, uint32_t maxBlockSize) {
    {
        std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
        m_sampleRate = sampleRate;
        m_maxBlockSize = maxBlockSize;
        if (!ensureChannelScratch(maxBlockSize)) {
            // PLG-25: scratch allocation failure must not leave
            // slots silently passing through while showing active.
            for (size_t slot = 0; slot < kMaxPluginSlots; ++slot) {
                if (m_slots[slot].hasActive.load(std::memory_order_acquire)) {
                    latchSlotFault(slot,
                                   static_cast<int>(PluginFaultStage::Process),
                                   static_cast<int>(PluginFaultCategory::ProcessCrash));
                }
            }
        }
    }
#ifndef AURADSP_HOST_INPROC
    for (auto& client : m_remoteClients) {
        if (client && client->alive()) {
            client->updateFormat(sampleRate, maxBlockSize);
            client->setChannelHint(static_cast<uint32_t>(m_channelHint.load()));
        }
    }
    if (m_remoteMode) {
        auto& native = m_remoteClients[static_cast<size_t>(hostNativeHostArch())];
        if (native && native->alive()) {
            std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
            for (size_t slot = 0; slot < kMaxPluginSlots; ++slot) {
                if (m_slots[slot].instance && m_slots[slot].hasActive.load()) {
                    m_slots[slot].latency.store(m_slots[slot].instance->getLatency(),
                                                std::memory_order_relaxed);
                }
            }
        }
        return;
    }
#endif
    for (size_t slot = 0; slot < kMaxPluginSlots; ++slot) {
#ifndef AURADSP_HOST_INPROC
        if (m_slots[slot].remoteClientKind.load(std::memory_order_relaxed) != 0)
            continue;
#endif
        reactivateSlot(slot, m_channelHint.load(), sampleRate, maxBlockSize);
    }
}

//------------------------------------------------------------------------------

// C3 两段式拆分：prepare（重活，锁外） / commit（微秒级，锁内）

std::unique_ptr<IPluginInstance> PluginHostManager::prepareInstance(size_t slot, const std::string& path, const std::string& pluginId,
                                                                     double sampleRate, uint32_t maxBlockSize,
                                                                     const platform::ModuleTrustedIdentity* trusted) {
#ifndef AURADSP_HOST_INPROC
    if (slot >= kMaxPluginSlots) return nullptr;
    const PluginBinaryArch loadArch = resolvePluginBinaryArch(path);
    if (loadArch != PluginBinaryArch::Unknown && loadArch != hostNativeArch() &&
        !PluginScanner::archHostAvailable(hostArchForPluginArch(loadArch))) {
        m_slots[slot].lastLoadCategory.store(
            static_cast<int>(PluginFaultCategory::ArchMismatch),
            std::memory_order_relaxed);
        return nullptr;
    }
    auto client = remoteClientFor(path);
    if (client && (m_remoteMode || client->arch() != hostNativeHostArch())) {
        std::unique_ptr<IPluginInstance> oldInstance;
        {
            std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
            oldInstance = detachInstanceLocked(slot);
        }
        if (oldInstance) destroyInstance(slot, std::move(oldInstance));

        if (!ensureChannelScratch(maxBlockSize)) {
            m_slots[slot].lastLoadCategory.store(
                static_cast<int>(PluginFaultCategory::LoadFailed),
                std::memory_order_relaxed);
            return nullptr;
        }
        client->setChannelHint(
            static_cast<uint32_t>(m_channelHint.load(std::memory_order_relaxed)));
        auto instance = std::make_unique<ProcessPluginProxy>(
            client, slot, sampleRate, maxBlockSize);
        if (!instance->loadTrusted(path, pluginId, trusted)) {
            m_slots[slot].lastLoadCategory.store(
                static_cast<int>(PluginFaultCategory::LoadFailed),
                std::memory_order_relaxed);
            return nullptr;
        }
        client->updateFormat(sampleRate, maxBlockSize);
        return instance;
    }
#else
    (void)slot;
#endif

    platform::ScopedModuleTrust trustGuard(trusted);
    auto* driver = PluginDriverRegistry::instance().findForPath(path);
    if (!driver) {
        m_slots[slot].lastLoadCategory.store(
            static_cast<int>(PluginFaultCategory::NotFound),
            std::memory_order_relaxed);
        return nullptr;
    }
    if (driver->resolveBinary(path).empty()) {
        m_slots[slot].lastLoadCategory.store(
            static_cast<int>(PluginFaultCategory::NotFound),
            std::memory_order_relaxed);
        return nullptr;
    }

    auto instance = driver->createInstance();
    if (!instance) {
        m_slots[slot].lastLoadCategory.store(
            static_cast<int>(PluginFaultCategory::LoadFailed),
            std::memory_order_relaxed);
        return nullptr;
    }

    // 查找扫描期种子（匹配 path + pluginId）——值拷贝到局部变量，避免持有裸指针跨越锁外耗时 I/O 导致 UAF
    PluginMetadata seedCopy;
    bool hasSeed = false;
    {
        std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
        for (const auto& p : m_scannedPlugins) {
            if (p.path != path) continue;
            if (!pluginId.empty() && !p.id.empty() && p.id != pluginId) continue;
            seedCopy = p;
            hasSeed = true;
            break;
        }
    }

    // PLG-19/25: channel hint + scratch before activate, same as
    // the synchronous path (hint default 2 otherwise sticks).
    if (!ensureChannelScratch(maxBlockSize)) {
        m_slots[slot].lastLoadCategory.store(
            static_cast<int>(PluginFaultCategory::LoadFailed),
            std::memory_order_relaxed);
        return nullptr;
    }
    instance->setChannelHint(m_channelHint.load());
    // Q1：与同步路径同一守卫与分类（类别写入 lastLoadCategory，
    // 闩锁由 runControlTask 在任务失败点统一落）。
    const int lr = loadActivateGuarded(instance.get(), &path, &pluginId,
                                       hasSeed ? &seedCopy : nullptr,
                                       sampleRate, maxBlockSize);
    if (lr != 0) {
        int category;
        if (lr == 3) {
            category = static_cast<int>(PluginFaultCategory::InitCrash);
            quarantineAbandonedInstance(std::move(instance));
        } else if (lr == 1) {
            category = classifyLoadFailure();
            if (instance->abandoned()) {
                quarantineAbandonedInstance(std::move(instance));
            }
        } else {
            category = static_cast<int>(PluginFaultCategory::LoadFailed);
            instance->unload();
            if (instance->abandoned()) {
                quarantineAbandonedInstance(std::move(instance));
            }
        }
        m_slots[slot].lastLoadCategory.store(category, std::memory_order_relaxed);
        return nullptr;
    }

    return instance;
}

void PluginHostManager::commitInstanceLocked(size_t slot, std::unique_ptr<IPluginInstance> instance) {
    // 注意：调用方已持有 m_hostMutex
    if (slot >= kMaxPluginSlots || !instance) return;
    PluginSlot& s = m_slots[slot];
    // 挂入新实例（若槽上有未事先摘除的旧实例，做防御性替换）
    std::unique_ptr<IPluginInstance> old = std::move(s.instance);
    if (old) pluginParamSyncUnregister(old.get());
    s.instance = std::move(instance);
    {
        const PluginMetadata& meta = s.instance->getMetadata();
        pluginParamSyncRegister(s.instance.get(), static_cast<int>(slot),
                                meta.path, meta.id);
    }
#ifndef AURADSP_HOST_INPROC
    if (auto* proxy = dynamic_cast<ProcessPluginProxy*>(s.instance.get())) {
        const auto& client = proxy->client();
        s.remoteClientKind.store(
            client ? hostArchClientKind(client->arch()) : 0,
            std::memory_order_relaxed);
    } else
#endif
    {
        s.remoteClientKind.store(0, std::memory_order_relaxed);
    }
    s.latency.store(s.instance->getLatency(), std::memory_order_relaxed);
    /* M7 补漏二：落座点以新实例活读回填传输快照（与 latency 同点），
     * 同步/异步两条挂载路都经本函数，一处覆盖。 */
    s.transportFailed.store(s.instance->hostTransportFailed(),
                            std::memory_order_relaxed);
    s.instanceBypassed.store(s.instance->isBypassed(),
                             std::memory_order_relaxed);
    const PluginBusInfo bus = s.instance->busInfo();
    s.mainInChannels.store(bus.mainInChannels > 0 ? bus.mainInChannels : 2,
                           std::memory_order_relaxed);
    s.mainOutChannels.store(bus.mainOutChannels > 0 ? bus.mainOutChannels
                                                    : (bus.mainInChannels > 0 ? bus.mainInChannels : 2),
                            std::memory_order_relaxed);
    /* P-041 挂载即旁路（2026-10-28）：新实例落座时槽强制进入旁路态。
     * 旧实现 store(false)（出厂激活）与 UI 的「挂载即旁路」策略脱节：
     * VB 多总线下后台补挂组在 SlotLoad 回写镜像时会把用户已下发的
     * bypass=1 覆盖成引擎出厂的 0 → 组 1..N-1 实际激活而 UI 显示旁路
     * （假旁路）；异步加载竞态下先到的 setBypass(true) 也会被本处的
     * false 抹掉。改为挂载恒旁路后：三条路（同步挂载 / 后台补挂 /
     * 会话回放）全部以「旁路 → 用户显式取消旁路」单一路径生效；
     * 旁路期间实例不进音频路径（processInterleavedN 早退），编辑器
     * 打开也无表针（预期行为），用户启用后恢复。会话回放恢复用户
     * 保存的旁路值由 Dart 侧在 load 完成后显式下发（恒发，见
     * state_session.dart）。 */
    clearSlotFault(slot);
    {
        std::lock_guard<std::mutex> lock(s.bypassStateMutex);
        s.bypassGeneration.fetch_add(1, std::memory_order_relaxed);
        s.bypassed.store(true, std::memory_order_release);
        s.bypassReady.store(false, std::memory_order_release);
        s.bypassSyncPending.store(true, std::memory_order_release);
    }
    s.editorOpen.store(false, std::memory_order_relaxed);
    std::atomic_store(&s.statusCache, std::shared_ptr<const std::string>{});
    s.hasActive.store(true, std::memory_order_release);
    s.processCalls.store(0, std::memory_order_relaxed);
    s.inRmsBits.store(0, std::memory_order_relaxed);
    s.outRmsBits.store(0, std::memory_order_relaxed);
    s.maxDiffBits.store(0, std::memory_order_relaxed);
    s.lastFrames.store(0, std::memory_order_relaxed);
    resetTelemetryGateSlot(slot);
    notifyControlWorker();
    (void)getStatusJsonSlot(slot);

    if (old) {
        // 正常流程由 runControlTask 预先调用 detachInstanceLocked 摘除并在锁外销毁；
        // 若直接调用本函数导致有残留旧实例，放入隔离区防止锁内耗时阻塞与 RT 冲突
        quarantineAbandonedInstance(std::move(old));
    }
}

//------------------------------------------------------------------------------

// C3 两段式拆分：detach（摘出+等RT退出，锁内） / destroy（重活，锁外）

std::unique_ptr<IPluginInstance> PluginHostManager::detachInstanceLocked(size_t slot) {
    // 注意：调用方已持有 m_hostMutex
    if (slot >= kMaxPluginSlots) return nullptr;
    PluginSlot& s = m_slots[slot];
    clearSlotFault(slot);
    s.editorOpen.store(false, std::memory_order_relaxed);
    s.bypassReady.store(false, std::memory_order_release);
    std::atomic_store(&s.statusCache, std::shared_ptr<const std::string>{});
    s.hasActive.store(false, std::memory_order_release);
    s.destroyPending.store(true, std::memory_order_release);
    std::atomic_thread_fence(std::memory_order_acquire);

    const bool quiesced = waitQuiesce(s.inFlight);
    s.destroyPending.store(false, std::memory_order_relaxed);
    s.bypassReadyCv.notify_all();
    s.latency.store(0, std::memory_order_relaxed);
    /* M7 补漏二（同 unloadPluginSlotLocked 口径）：拆卸路径清
     * 传输失联快照，防新实例被旧快照判旁路恒直通。 */
    s.transportFailed.store(false, std::memory_order_relaxed);
    s.instanceBypassed.store(false, std::memory_order_relaxed);
    s.remoteClientKind.store(0, std::memory_order_relaxed);

    std::unique_ptr<IPluginInstance> instance = std::move(s.instance);
    if (instance) pluginParamSyncUnregister(instance.get());
    if (!quiesced) {
        // B3：未能排空 = RT 异常滞留。不能交给调用方——destroyInstance 会
        // closeEditor/deactivate/unload 并析构，而对在途实例那样做就是
        // use-after-free。就地隔离（可控泄漏换不可控崩溃）+ 计数清零
        // （滞留线程晚些退出时饱和递减不会下溢），返回 nullptr：所有调用点
        // 都是 if (old) destroyInstance(...) 或空指针安全的 destroyInstance，
        // 语义天然兼容。隔离区锁只在 quarantine 内单向获取，与 m_hostMutex
        // 无反向序。
        s.inFlight.store(0, std::memory_order_relaxed);
        if (instance) {
            quarantineAbandonedInstance(std::move(instance));
            AURADSP_WARN_S("[DBG Slot] detachLocked[" << slot
                            << "] quarantined (RT still in-flight after "
                            << kQuiesceWaitMs << "ms)");
        }
        return nullptr;
    }
    return instance;  // 调用方在锁外销毁
}

void PluginHostManager::destroyInstance(size_t slot, std::unique_ptr<IPluginInstance> instance) {
    if (!instance) return;
    pluginParamSyncUnregister(instance.get());
    // PLG-03: the abandon-list check applies in the editor
    // sub-host too (HOST_INPROC) -- that is exactly where shadow
    // instances of listed plugins are destroyed. Only the remote
    // proxy exemption is engine-side.
    /* 特调名单插件的弃置卸载（2026-12-09，Carla 卸载闪退定罪后补）：
     * 命中编辑器隔离名单（open∪close 并集）或关闭隔离名单的插件，其
     * teardown 已被实证不可信（编辑器打开/关闭崩溃史）——卸载时不再跑
     * deactivate/unload/析构：先按关闭策略关编辑器（名单内实例的
     * closeEditor 本就跳过插件 teardown、只销毁宿主窗口），随后整实例
     * 移入静态隔离区泄漏。实例已由 detachInstanceLocked 摘出槽位，
     * 音频链不再触达；其代码与内部线程随进程存活但永不被再调用，
     * 以可控泄漏换不可控崩溃（与 abandoned 隔离同哲学）。
     * 远端代理实例除外：其 teardown 在宿主进程内执行，崩溃不伤本
     * 进程，照常销毁以免宿主侧槽位泄漏。 */
    {
#ifndef AURADSP_HOST_INPROC
        const bool isProxy =
            dynamic_cast<ProcessPluginProxy*>(instance.get()) != nullptr;
#else
        const bool isProxy = false;
#endif
        if (!isProxy) {
            const PluginMetadata& dm = instance->getMetadata();
            if (editorIsolationMatch(dm.name, dm.path) ||
                editorQuarantineMatch(dm.name, dm.path)) {
                instance->closeEditor();
                quarantineAbandonedInstance(std::move(instance));
                AURADSP_WARN_S("[DBG Slot] destroy[" << slot
                                << "] listed plugin: teardown skipped (quarantined)");
                return;
            }
        }
    }
    if (slot < kMaxPluginSlots && !waitQuiesce(m_slots[slot].execInFlight)) {
        quarantineAbandonedInstance(std::move(instance));
        AURADSP_WARN_S("[DBG Slot] destroy[" << slot
                        << "] quarantined (control RPC still in-flight after "
                        << kQuiesceWaitMs << "ms)");
        return;
    }
    instance->closeEditor();
    instance->deactivate();
    instance->unload();
    if (instance->abandoned()) {
        quarantineAbandonedInstance(std::move(instance));
    }
    // 否则 unique_ptr 析构
}

//------------------------------------------------------------------------------

// C3 控制线程：异步执行 load/unload 任务

void PluginHostManager::notifyControlWorker() {
    {
        std::lock_guard<std::mutex> lock(m_controlMutex);
        m_controlWakeup = true;
    }
    m_controlCv.notify_all();
}

bool PluginHostManager::enqueueControlTask(ControlTask task) {
    {
        std::lock_guard<std::mutex> ql(m_controlMutex);
        m_controlQueue.push_back(std::move(task));
        m_controlWakeup = true;
    }
    m_controlCv.notify_all();
    return true;
}

bool PluginHostManager::submitTaskLocked(ControlTask task) {
    if (!m_controlRunning.load(std::memory_order_acquire)) {
        // PLG-71: stopped manager must not accept tasks that would
        // sit in taskState=1 forever.
        m_slots[task.slot].taskState.store(3, std::memory_order_release);
        return false;
    }
    int expected = m_slots[task.slot].taskState.load(std::memory_order_acquire);
    do {
        if (expected == 1) return false;
    } while (!m_slots[task.slot].taskState.compare_exchange_weak(
        expected, 1, std::memory_order_acq_rel));
    try {
        return enqueueControlTask(std::move(task));
    } catch (...) {
        m_slots[task.slot].taskState.store(0, std::memory_order_release);
        return false;
    }
}

bool PluginHostManager::processPendingBypass() {
    bool processed = false;
    for (size_t slot = 0; slot < kMaxPluginSlots; ++slot) {
        PluginSlot& s = m_slots[slot];
        if (!s.bypassSyncPending.load(std::memory_order_acquire)) continue;
        processed = true;
        try {
            uint32_t generation = 0;
            bool desired = true;
            bool syncNeeded = false;
            {
                std::lock_guard<std::mutex> stateLock(s.bypassStateMutex);
                if (s.bypassSyncPending.exchange(false, std::memory_order_acq_rel)) {
                    generation = s.bypassGeneration.load(std::memory_order_relaxed);
                    desired = s.bypassed.load(std::memory_order_relaxed);
                    syncNeeded = true;
                }
            }
            if (!syncNeeded) continue;
            IPluginInstance* instance = nullptr;
            {
                std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
                if (s.instance && s.hasActive.load(std::memory_order_acquire)) {
                    s.execInFlight.fetch_add(1, std::memory_order_acq_rel);
                    instance = s.instance.get();
                }
            }
            if (instance) {
                InFlightGuard execGuard(s.execInFlight, s.destroyPending);
                std::lock_guard<std::mutex> execLock(s.controlExecMutex);
                instance->setBypass(desired);
                s.instanceBypassed.store(instance->isBypassed(),
                                         std::memory_order_relaxed);
                const bool applied = instance->bypassApplied();
                {
                    std::lock_guard<std::mutex> stateLock(s.bypassStateMutex);
                    if (s.bypassGeneration.load(std::memory_order_relaxed) == generation)
                        s.bypassReady.store(applied, std::memory_order_release);
                }
                s.bypassReadyCv.notify_all();
                /* T6（2026-12-17，owner 裁定 B）：applied=false 时保持
                 * bypassReady=false（槽直通、状态 JSON 如实显示旁路），
                 * 不再无条件谎报 ready。这里**不**立即重挂
                 * bypassSyncPending：泵任务可能刚超时（10s），立刻重试会
                 * 让控制 worker 再阻塞一轮；下一次 toggle/reactivate 会
                 * 重新置 pending 并重试。 */
            } else {
                // PLG-21: no instance / reactivate window -- keep the
                // sync pending (same generation) instead of dropping
                // it with bypassReady stuck false forever. Commit /
                // reactivate notify the control worker to retry.
                std::lock_guard<std::mutex> stateLock(s.bypassStateMutex);
                if (s.bypassGeneration.load(std::memory_order_relaxed) == generation)
                    s.bypassSyncPending.store(true, std::memory_order_release);
                s.bypassReadyCv.notify_all();
            }
        } catch (...) {
            latchSlotFault(slot, static_cast<int>(PluginFaultStage::Process),
                           static_cast<int>(PluginFaultCategory::ProcessCrash));
        }
    }
    return processed;
}

bool PluginHostManager::processPendingChannelHint() {
    int channels = 0;
    uint32_t generation = 0;
    {
        std::lock_guard<std::mutex> lock(m_channelHintMutex);
        channels = m_channelHintSyncPending.exchange(0, std::memory_order_relaxed);
        generation = m_channelHintGeneration.load(std::memory_order_relaxed);
    }
    if (channels == 0) return false;
#ifndef AURADSP_HOST_INPROC
    auto faultClientSlots = [&](int clientKind) {
        for (size_t slot = 0; slot < kMaxPluginSlots; ++slot) {
            if (m_slots[slot].hasActive.load(std::memory_order_acquire) &&
                m_slots[slot].remoteClientKind.load(std::memory_order_relaxed) == clientKind)
                latchSlotFault(slot, static_cast<int>(PluginFaultStage::Process),
                               static_cast<int>(PluginFaultCategory::ProcessCrash));
        }
    };
    for (size_t i = 0; i < m_remoteClients.size(); ++i) {
        auto& client = m_remoteClients[i];
        if (!client) continue;
        const HostArch arch = static_cast<HostArch>(i);
        if (arch == hostNativeHostArch() && !m_remoteMode) continue;
        const int kind = hostArchClientKind(arch);
        try {
            if (!client->alive() ||
                !client->setChannelHint(static_cast<uint32_t>(channels)))
                faultClientSlots(kind);
        } catch (...) {
            faultClientSlots(kind);
        }
    }
    if (m_remoteMode) {
        std::lock_guard<std::mutex> lock(m_channelHintMutex);
        if (m_channelHintGeneration.load(std::memory_order_relaxed) == generation)
            m_channelHintApplying.store(false, std::memory_order_release);
        return true;
    }
#endif
    double sampleRate;
    uint32_t maxBlockSize;
    {
        std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
        sampleRate = m_sampleRate;
        maxBlockSize = m_maxBlockSize;
    }
    for (size_t slot = 0; slot < kMaxPluginSlots; ++slot) {
#ifndef AURADSP_HOST_INPROC
        if (m_slots[slot].remoteClientKind.load(std::memory_order_relaxed) != 0)
            continue;
#endif
        try {
            reactivateSlot(slot, channels, sampleRate, maxBlockSize);
        } catch (...) {
            latchSlotFault(slot, static_cast<int>(PluginFaultStage::Process),
                           static_cast<int>(PluginFaultCategory::ProcessCrash));
        }
    }
    {
        std::lock_guard<std::mutex> lock(m_channelHintMutex);
        if (m_channelHintGeneration.load(std::memory_order_relaxed) == generation)
            m_channelHintApplying.store(false, std::memory_order_release);
    }
    return true;
}

void PluginHostManager::controlLoop() {
    for (;;) {
        {
            std::unique_lock<std::mutex> lock(m_controlMutex);
            m_controlCv.wait(lock, [this]() {
                return !m_controlRunning.load(std::memory_order_acquire) ||
                       m_controlWakeup ||
                       !m_controlQueue.empty();
            });
            if (!m_controlRunning.load(std::memory_order_acquire) &&
                !m_controlWakeup && m_controlQueue.empty()) {
                break;
            }
            m_controlWakeup = false;
        }
        bool processed = false;
        for (;;) {
            ControlTask task;
            {
                std::lock_guard<std::mutex> lock(m_controlMutex);
                if (m_controlQueue.empty()) break;
                task = std::move(m_controlQueue.front());
                m_controlQueue.pop_front();
            }
            runControlTask(task);
            processed = true;
        }
        processed = processPendingBypass() || processed;
        processed = processPendingChannelHint() || processed;
        if (!m_controlRunning.load(std::memory_order_acquire) && !processed) break;
    }
}

void PluginHostManager::runControlTask(const ControlTask& t) {
    if (t.slot >= kMaxPluginSlots) return;
    std::lock_guard<std::mutex> lifecycleLock(m_slotLifecycleMutex[t.slot]);

    bool committed = false;
    try {
        if (t.type == ControlTask::Type::Load) {
            // PLG-31: manager format is authoritative; the task's
            // format is the submit-time snapshot. Prepare with the
            // current format and never overwrite a newer
            // updateFormat with the stale task values.
            double rate;
            uint32_t block;
            {
                std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
                rate = m_sampleRate;
                block = m_maxBlockSize;
            }
            auto instance = prepareInstance(t.slot, t.path, t.pluginId, rate, block,
                                            t.hasTrusted ? &t.trusted : nullptr);
            std::unique_ptr<IPluginInstance> oldInstance;
            double currentRate;
            uint32_t currentBlock;
            {
                std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
                currentRate = m_sampleRate;
                currentBlock = m_maxBlockSize;
                if (instance) {
                    oldInstance = detachInstanceLocked(t.slot);
                    commitInstanceLocked(t.slot, std::move(instance));
                    committed = true;
                    m_slots[t.slot].taskState.store(2, std::memory_order_release);
                } else {
                    m_slots[t.slot].taskState.store(3, std::memory_order_release);
                    const int cat = m_slots[t.slot].lastLoadCategory.load(
                        std::memory_order_relaxed);
                    latchSlotFault(t.slot,
                                   static_cast<int>(PluginFaultStage::Load),
                                   cat != 0 ? cat
                                            : static_cast<int>(PluginFaultCategory::LoadFailed));
                }
            }
            if (oldInstance) destroyInstance(t.slot, std::move(oldInstance));
            if (committed && (currentRate != rate || currentBlock != block)) {
                reactivateSlot(t.slot, m_channelHint.load(), currentRate,
                               currentBlock);
            }
        } else if (t.type == ControlTask::Type::Unload) {
#ifndef AURADSP_HOST_INPROC
            // PLG-22: async unload closes the isolated editor too.
            if (m_editorIso[t.slot].active.load(std::memory_order_acquire))
                closeIsolatedEditorLocked(t.slot);
#endif
            std::unique_ptr<IPluginInstance> instance;
            {
                std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
                instance = detachInstanceLocked(t.slot);
                m_slots[t.slot].taskState.store(2, std::memory_order_release);
            }
            destroyInstance(t.slot, std::move(instance));
        }
    } catch (...) {
        if (!committed) {
            m_slots[t.slot].taskState.store(3, std::memory_order_release);
            latchSlotFault(t.slot, static_cast<int>(PluginFaultStage::Load),
                           static_cast<int>(PluginFaultCategory::LoadFailed));
        }
    }
}

//------------------------------------------------------------------------------

// C3 公开 API

bool PluginHostManager::submitSlotLoadAsync(size_t slot, const std::string& path, const std::string& pluginId,
                                             double sampleRate, uint32_t maxBlockSize,
                                             const platform::ModuleTrustedIdentity* trusted) {
    if (slot >= kMaxPluginSlots) return false;
#ifndef AURADSP_HOST_INPROC
    /* PLUG-ISO-1：换载前先收隔离会话（影子属于旧插件）。同步卸载
     * 路径 loadPluginSlot/unloadPluginSlot 同口径各自处理。 */
    if (m_editorIso[slot].active.load(std::memory_order_acquire)) {
        // PLG-30: close without m_hostMutex -- the final pull waits
        // for the sync step, which itself needs m_hostMutex.
        closeIsolatedEditorLocked(slot);
    }
#endif
    ControlTask task;
    task.slot = slot;
    task.type = ControlTask::Type::Load;
    task.path = path;
    task.pluginId = pluginId;
    task.sampleRate = sampleRate;
    task.maxBlockSize = maxBlockSize;
    if (trusted) {
        task.trusted = *trusted;
        task.hasTrusted = true;
    }
    return submitTaskLocked(std::move(task));
}

bool PluginHostManager::submitSlotUnloadAsync(size_t slot) {
    if (slot >= kMaxPluginSlots) return false;
#ifndef AURADSP_HOST_INPROC
    if (m_editorIso[slot].active.load(std::memory_order_acquire))
        closeIsolatedEditorLocked(slot);
#endif
    ControlTask task;
    task.slot = slot;
    task.type = ControlTask::Type::Unload;
    return submitTaskLocked(std::move(task));
}

int PluginHostManager::slotTaskState(size_t slot) const {
    if (slot >= kMaxPluginSlots) return 0;
    return m_slots[slot].taskState.load(std::memory_order_acquire);
}

bool PluginHostManager::slotTaskPending(size_t slot) const {
    if (slot >= kMaxPluginSlots) return false;
    return m_slots[slot].taskState.load(std::memory_order_acquire) == 1;
}
// ---------------------------------------------------------------------------
// 编辑器槽委派（二期阶段一，2026-11-02，自 platform/win32/plugin_gui_
// win32.cpp 移入）：三方法只向实例 showEditor/closeEditor/isEditorOpen
// 委派，不触碰任何窗口 API，本就与平台无关；此前置于 GUI 文件导致
// 非 Windows 构建链接缺符号。GUI 本体仍归各平台 GUI 文件。
bool PluginHostManager::showEditorSlot(size_t slot, const std::string& title) {
    if (slot >= kMaxPluginSlots) return false;
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    if (m_slots[slot].instance && m_slots[slot].hasActive.load()) {
#ifndef AURADSP_HOST_INPROC
        /* PLUG-ISO-1：名单命中且为进程内实例 → 走子宿主隔离会话。
         * 远程（桥）实例的编辑器本就在宿主进程里，不重复隔离。
         * 隔离失败不回落进程内——回落等于把名单要防的崩溃请回来。 */
        if (!dynamic_cast<ProcessPluginProxy*>(m_slots[slot].instance.get())) {
            const PluginMetadata& meta = m_slots[slot].instance->getMetadata();
            if (editorIsolationMatch(meta.name, meta.path)) {
                return openIsolatedEditorLocked(slot, title);
            }
        }
#endif
        const bool open = m_slots[slot].instance->showEditor(title);
        m_slots[slot].editorOpen.store(open, std::memory_order_relaxed);
        return open;
    }
    return false;
}

void PluginHostManager::closeEditorSlot(size_t slot) {
    if (slot >= kMaxPluginSlots) return;
#ifndef AURADSP_HOST_INPROC
    if (m_editorIso[slot].active.load(std::memory_order_acquire)) {
        closeIsolatedEditorLocked(slot);  // PLG-30: no hostMutex held
        return;
    }
#endif
    std::lock_guard<std::recursive_mutex> lock(m_hostMutex);
    if (m_slots[slot].instance) {
        m_slots[slot].instance->closeEditor();
        m_slots[slot].editorOpen.store(false, std::memory_order_relaxed);
    }
}

bool PluginHostManager::isEditorOpenSlot(size_t slot) const {
    if (slot >= kMaxPluginSlots) return false;
#ifndef AURADSP_HOST_INPROC
    if (m_editorIso[slot].active.load(std::memory_order_acquire)) {
        return m_editorIso[slot].open.load(std::memory_order_acquire);
    }
#endif
    std::unique_lock<std::recursive_mutex> lock(m_hostMutex, std::try_to_lock);
    if (!lock.owns_lock())
        return m_slots[slot].editorOpen.load(std::memory_order_acquire);
    if (m_slots[slot].instance && m_slots[slot].hasActive.load()) {
        const bool open = m_slots[slot].instance->isEditorOpen();
        m_slots[slot].editorOpen.store(open, std::memory_order_relaxed);
        return open;
    }
    return false;
}

bool PluginHostManager::editorIsolatedSlot(size_t slot) const {
    if (slot >= kMaxPluginSlots) return false;
#ifndef AURADSP_HOST_INPROC
    return m_editorIso[slot].active.load(std::memory_order_acquire);
#else
    return false;
#endif
}

#ifndef AURADSP_HOST_INPROC
/* ================= PLUG-ISO-1 隔离编辑器会话 =================
 * 影子实例在专用子宿主里，不处理音频；状态经预设文件双向同步
 * （开时推、活动期 400ms 拉取变更、关时最终拉取）。子宿主内
 * 的实例关闭编辑器时，特殊卸载（跳过 teardown）靠会话开始时
 * 送入的 close 名单落其实自身全局，与进程内同口径。 */

std::string PluginHostManager::editorIsoTempPath(const char* kind,
                                                 size_t slot) const {
    std::error_code ec;
    std::filesystem::path dir = std::filesystem::temp_directory_path(ec);
    if (ec) dir = ".";
#if defined(_WIN32)
    const unsigned long pid = (unsigned long)GetCurrentProcessId();
#else
    const unsigned long pid = (unsigned long)getpid();
#endif
    const std::string name = "auradsp_iso_" + std::string(kind) + "_" +
                             std::to_string(pid) + "_" + m_isoTempToken +
                             "_" + std::to_string(slot) + ".preset";
    return (dir / name).string();
}

std::shared_ptr<PluginHostClient> PluginHostManager::ensureEditorClient() {
    std::lock_guard<std::mutex> lk(m_editorIsoMutex);
    if (m_editorClient) return m_editorClient;
    auto client = std::make_shared<PluginHostClient>(hostNativeHostArch());
    /* start(true)：非桥模式下也允许拉起（仅借宿主进程做隔离，
     * 不改变本管理器任何槽位的加载语义）。 */
    if (!client->start(true)) return nullptr;
    m_editorClient = std::move(client);
    return m_editorClient;
}

bool PluginHostManager::openIsolatedEditorLocked(size_t slot,
                                                 const std::string& title) {
    auto& session = m_editorIso[slot];
    auto client = ensureEditorClient();
    if (!client) return false;
    if (session.active.load(std::memory_order_acquire)) {
        if (client->alive()) {
            /* 窗口被 X 关掉后的重开：影子实例还在，只需重新显示。
             * 状态由同步线程持续拉取，无需重推。 */
            const bool open = client->showEditor(
                static_cast<uint32_t>(slot), title);
            session.open.store(open, std::memory_order_release);
            m_slots[slot].editorOpen.store(open, std::memory_order_relaxed);
            return open;
        }
        /* 子进程已死：清掉残会话，按新会话重建（crashPending 已由
         * 同步线程登记则保留，待状态读取消费）。 */
        session.active.store(false, std::memory_order_release);
        session.open.store(false, std::memory_order_release);
    }
    /* 特殊卸载进隔离：把 close∪isolation 名单并集送进子宿主落其
     * 自身全局（PLG-03）；转发失败则拒绝打开（隔离失败不回落）。 */
    {
        std::string csv = editorQuarantinePatternsCsv();
        const std::string iso = editorIsolationPatternsCsv();
        if (!iso.empty()) {
            if (!csv.empty()) csv += ',';
            csv += iso;
        }
        if (!client->setEditorQuarantine(csv)) return false;
    }
    const PluginMetadata& meta = m_slots[slot].instance->getMetadata();
    ipc::RemotePluginInfo info{};
    std::string err;
    if (!client->load(static_cast<uint32_t>(slot), meta.path, meta.id,
                      m_sampleRate, m_maxBlockSize, info, err)) {
        return false;
    }
    /* 推当前状态：主实例存预设 → 子实例载入。
     * PLG-04：旧实现推送失败只降级（子实例以默认状态开窗），随后
     * editorSyncStep 用空 lastAppliedState 把影子默认状态拉回并覆盖
     * 主实例——用户已调好的参数被静默重置。现改为：推送重试 2 次，
     * 仍失败则拒绝打开（符合「隔离失败不回落」）。只有成功推送后才
     * 记录 lastAppliedState，保证 sync step 不会拿空快照回拉。 */
    const std::string pushPath = editorIsoTempPath("push", slot);
    {
        std::lock_guard<std::mutex> lk(m_editorIsoMutex);
        session.lastAppliedState.clear();
    }
    bool pushed = false;
    std::string pushedBytes;
    if (savePresetSlot(slot, pushPath)) {
        std::ifstream in(pushPath, std::ios::binary);
        pushedBytes.assign((std::istreambuf_iterator<char>(in)),
                           std::istreambuf_iterator<char>());
        if (!pushedBytes.empty()) {
            for (int attempt = 0; attempt < 3 && !pushed; ++attempt) {
                if (attempt > 0) {
                    std::this_thread::sleep_for(std::chrono::milliseconds(120));
                }
                pushed = client->loadPreset(static_cast<uint32_t>(slot),
                                            pushPath);
            }
        }
    }
    if (!pushed) {
        /* 推送失败：拒绝打开，不给影子默认状态回拉覆盖主实例的机会。
         * 置一次性 pushFailed 供 UI 底栏 notice 告知（PLG-04）。 */
        session.pushFailed.store(true, std::memory_order_release);
        client->unload(static_cast<uint32_t>(slot));
        std::error_code ec;
        std::filesystem::remove(pushPath, ec);
        return false;
    }
    {
        std::lock_guard<std::mutex> lk(m_editorIsoMutex);
        session.lastAppliedState = std::move(pushedBytes);
    }
    if (!client->showEditor(static_cast<uint32_t>(slot), title)) {
        client->unload(static_cast<uint32_t>(slot));
        std::error_code ec;
        std::filesystem::remove(pushPath, ec);
        return false;
    }
    session.active.store(true, std::memory_order_release);
    session.open.store(true, std::memory_order_release);
    m_slots[slot].editorOpen.store(true, std::memory_order_relaxed);
    if (!m_editorSyncThread.joinable()) {
        m_editorSyncStop.store(false, std::memory_order_release);
        m_editorSyncThread =
            std::thread(&PluginHostManager::editorSyncLoop, this);
    }
    return true;
}

void PluginHostManager::closeIsolatedEditorLocked(size_t slot) {
    // NOTE: despite the historical name, callers must NOT hold
    // m_hostMutex (PLG-30): the final pull waits for the sync
    // step, which needs m_hostMutex to apply.
    auto& session = m_editorIso[slot];
    if (!session.active.exchange(false, std::memory_order_acq_rel)) return;
    std::shared_ptr<PluginHostClient> client;
    {
        std::lock_guard<std::mutex> lk(m_editorIsoMutex);
        client = m_editorClient;
    }
    session.open.store(false, std::memory_order_release);
    m_slots[slot].editorOpen.store(false, std::memory_order_relaxed);
    if (!client) return;
    if (client->alive()) {
        /* 最终拉取：把影子实例的最新状态应用回主实例再关窗。
         * PLG-30: wait for an in-flight step instead of skipping. */
        editorSyncStep(slot, /*waitForStep=*/true);
        if (!client->closeEditor(static_cast<uint32_t>(slot)) ||
            !client->unload(static_cast<uint32_t>(slot))) {
            /* 关闭/卸载失联：直接停掉子进程（进程死亡即最终卸载），
             * 下次会话由 ensureHost 懒重启一个干净子宿主。 */
            client->shutdown();
        }
    }
    std::error_code ec;
    std::filesystem::remove(editorIsoTempPath("push", slot), ec);
    std::filesystem::remove(editorIsoTempPath("pull", slot), ec);
}

void PluginHostManager::editorSyncLoop() {
    while (!m_editorSyncStop.load(std::memory_order_acquire)) {
        for (int i = 0; i < 8 && !m_editorSyncStop.load(std::memory_order_acquire); ++i) {
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
        }
        if (m_editorSyncStop.load(std::memory_order_acquire)) break;
        for (size_t s = 0; s < kMaxPluginSlots; ++s) {
            if (m_editorIso[s].active.load(std::memory_order_acquire)) {
                editorSyncStep(s);
            }
        }
    }
}

void PluginHostManager::editorSyncStep(size_t slot, bool waitForStep) {
    /* 步骤串行化：同步线程与关窗最终拉取可能并发同槽，两路拉取
     * 共用同一临时文件，并发会读到撕裂状态。周期步抢不到跳过；
     * 关窗最终拉取必须等（PLG-30）。 */
    std::unique_lock<std::mutex> stepLock(m_editorStepMutex, std::defer_lock);
    if (waitForStep) {
        stepLock.lock();
    } else if (!stepLock.try_lock()) {
        return;
    }
    auto& session = m_editorIso[slot];
    std::shared_ptr<PluginHostClient> client;
    {
        std::lock_guard<std::mutex> lk(m_editorIsoMutex);
        client = m_editorClient;
    }
    if (!client) return;
    if (!client->alive()) {
        /* 子进程崩溃/被杀：会话作废，一次性 editorCrash 标志等状态
         * 读取消费（Dart 据此登记名单并提示）。音频侧主实例不受
         * 任何影响。 */
        if (session.active.load(std::memory_order_acquire)) {
            session.active.store(false, std::memory_order_release);
            session.open.store(false, std::memory_order_release);
            session.crashPending.store(true, std::memory_order_release);
            m_slots[slot].editorOpen.store(false, std::memory_order_relaxed);
            AURADSP_WARN_S("[PluginISO] editor host died, slot " << slot
                           << " session dropped");
        }
        return;
    }
    session.open.store(client->isEditorOpen(static_cast<uint32_t>(slot)),
                       std::memory_order_release);
    m_slots[slot].editorOpen.store(
        session.open.load(std::memory_order_acquire),
        std::memory_order_relaxed);
    /* 拉取变更：子实例存预设 → 字节与上次应用值不同才应用回主
     * 实例。savePreset 在子进程内执行，慢也不冻本进程。 */
    const std::string pullPath = editorIsoTempPath("pull", slot);
    if (!client->savePreset(static_cast<uint32_t>(slot), pullPath)) return;
    std::ifstream in(pullPath, std::ios::binary);
    std::string bytes((std::istreambuf_iterator<char>(in)),
                      std::istreambuf_iterator<char>());
    if (bytes.empty()) return;
    {
        std::lock_guard<std::mutex> lk(m_editorIsoMutex);
        if (bytes == session.lastAppliedState) return;
    }
    session.applyingSync.store(true, std::memory_order_release);
    const bool applied = loadPresetSlot(slot, pullPath);
    session.applyingSync.store(false, std::memory_order_release);
    if (applied) {
        std::lock_guard<std::mutex> lk(m_editorIsoMutex);
        session.lastAppliedState = std::move(bytes);
    }
}
#endif // AURADSP_HOST_INPROC
} // namespace auradsp
