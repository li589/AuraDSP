/*
 * plugin_host.h — AuraDSP M1 Plugin Host Engine (VST3 / CLAP 64-bit)
 *
 * Implements in-process plugin hosting for:
 *   - CLAP (Clever Audio Plugin) via pure C ABI (clap/clap.h)
 *   - VST3 via Steinberg C++ SDK (steinberg/vst3.h)
 *
 * Provides:
 *   - Plugin directory scanner (quick scan / deep scan)
 *   - Host lifecycle management (load, activate, process, deactivate, unload)
 *   - RT-safe audio processing with bypass and crash protection
 *   - JSON serialization for Dart FFI / UI integration
 */

#ifndef AURADSP_PLUGIN_HOST_H
#define AURADSP_PLUGIN_HOST_H

#include <string>
#include <vector>
#include <memory>
#include <cstdint>
#include <mutex>
#include <atomic>
#include <array>
#include <unordered_map>
#include <utility>
#include <deque>
#include <thread>
#include <condition_variable>

#include "platform/port/module.h"
#include "plugins/plugin_limits.h"
#include "plugin_host_arch.h"

namespace auradsp {

#ifndef AURADSP_HOST_INPROC
class PluginHostClient;
#endif

enum class PluginFormat {
    Unknown = 0,
    VST3,
    CLAP,
    /* 2026-11-03：追加在末尾，保持既有数值稳定（IPC RemotePluginInfo
     * 的 format 字段跨进程传输，不得重排）。 */
    VST2
};

struct PluginMetadata {
    std::string path;         // Absolute file/bundle path
    std::string id;           // Unique ID (URI for CLAP, CID hex for VST3)
    std::string name;         // Plugin self-reported name (CLAP descriptor->name / VST3 classInfo.name)
    std::string bundleName;   // Bundle/file stem — what the user actually picked ("KV-Element-FX")
    std::string vendor;       // Vendor name
    std::string version;      // Version string
    std::string category;     // Real category (CLAP features / VST3 subCategories). NOT a free-text description.
    std::string description;  // Free-text description (CLAP descriptor->description). Display only.
    PluginFormat format = PluginFormat::Unknown;
    bool is64Bit = true;
    uint32_t latency = 0;
    bool isCompatible = true;
    std::string errorMessage;
    /* 二进制目标平台（2026-12-07）："windows" / "linux" / "macos"；空 = 未探测
     * （例如经 IPC 深扫返回的条目——能加载的条目必然与本机同平台）。
     * UI 据此把「外来平台」与「32 位」「文件损坏」显示成三种不同原因，
     * 而不是一律说成 32 位不兼容。 */
    std::string binaryPlatform;
    /* 二进制架构（PLG-57，2026-12-28）："x86" / "x64" / "arm64"；空 = 未探测。
     * 与 is64Bit 正交：ARM64 与 x64 同为 64 位，但宿主路由与兼容提示不同。 */
    std::string binaryArch;
    bool hasEditor = true;
    /* 2026-11-04：该条目元数据是否来自快扫（纯文件头启发式：文件名/目录/PE
     * 版本资源）。快扫值是猜测值，加载路不得让它压过格式原生真值——
     * 实例 load 遇到快扫种子时直接跳过 seedMetadataFromScan（走纯描述符
     * 路径）；深扫种子（driver->queryMetadata 直出）保持 B1「种子为准」。 */
    bool fromQuickScan = false;

    /* 只序列化。反序列化在 Dart 侧（PluginMetadata.fromJson），C++ 侧曾有
     * 一个从未实现的 fromJson 声明，加字段后必然失真，故直接删除而非留死代码。 */
    std::string toJson() const;
};

struct PluginBusInfo {
    int inputBuses = 0;
    int outputBuses = 0;
    int auxInputBuses = 0;
    int auxOutputBuses = 0;
    int mainInChannels = 0;
    int mainOutChannels = 0;
};

class IPluginInstance {
public:
    virtual ~IPluginInstance() = default;
    /* scanSeed: 扫描期已确认的元数据（PluginHostManager 的 m_scannedPlugins 命中项）。
     * 传入后以扫描值为基准，descriptor 只补空字段、绝不覆盖 —— 这是
     * 「扫描值 == 加载值」的结构性保证；无种子（如从会话恢复直接加载）时
     * 完全依赖描述符路径，且两条路径共用同一填充函数，优先级一致。 */
    virtual bool load(const std::string& path, const std::string& pluginId,
                      const PluginMetadata* scanSeed = nullptr) = 0;
    virtual void unload() = 0;
    virtual bool activate(double sampleRate, uint32_t maxBlockSize) = 0;
    virtual void deactivate() = 0;
    virtual void process(float* const* inChannels, float* const* outChannels, uint32_t numFrames) = 0;
    virtual bool isLoaded() const = 0;
    virtual bool isBypassed() const = 0;
    virtual void setBypass(bool bypass) = 0;
    /* T6（2026-12-17，owner 裁定 B）：请求态是否已真正落到实例。
     * VST3/CLAP 比对生命周期 applied 与请求态；VST2 同步写即 applied。
     * manager 只有 applied 才发布 bypassReady，未应用时槽保持旁路/直通。 */
    virtual bool bypassApplied() const = 0;
    virtual uint32_t getLatency() const = 0;
    virtual const PluginMetadata& getMetadata() const = 0;
    virtual PluginBusInfo busInfo() const { return {}; }
    virtual void setChannelHint(int channels) { (void)channels; }
    /* 跨实例参数联动（VB 多组引擎）：同槽同插件的其他实例 GUI 改参时，
     * 由 PluginParamSync 注册表转发到本实例。实现只允许做无锁/原子入队，
     * 绝不可在回调里同步调用插件或回广播。 */
    virtual void applyExternalParamEdit(uint32_t paramId, double value) {
        (void)paramId;
        (void)value;
    }
    virtual bool interleavedTransport() const { return false; }
    virtual void processInterleaved(float* interleaved, uint32_t numFrames,
                                    uint32_t channels, uint32_t mask) {
        (void)interleaved;
        (void)numFrames;
        (void)channels;
        (void)mask;
    }

    // GUI Editor Window (Win32)
    /* title: 窗口标题，由调用方（Dart）决定；为空时退化为插件自报名。
     * 历史上此处是从未使用的 void* parentHwnd 死参数（E1），Dart FFI 的
     * 第三个参数一直是 title 但被 C ABI 丢弃——本次一并接通。 */
    virtual bool showEditor(const std::string& title = "") = 0;
    virtual void closeEditor() = 0;
    virtual bool isEditorOpen() const = 0;

    // Presets (State serialization)
    virtual bool savePreset(const std::string& filePath) = 0;
    virtual bool loadPreset(const std::string& filePath) = 0;

    /* B3（2026-10-12）：实例内部线程挂死时置位。挂死线程仍引用实例，
     * 析构 = use-after-free；manager 据此把整个实例移入静态隔离区
     * （可控泄漏换不可控崩溃），绝不释放。 */
    virtual bool abandoned() const { return false; }

    /* 跨进程传输层失败（host 崩溃 / 超时无输出）。进程内实例恒 false；
     * ProcessPluginProxy 在连续多个传输块收不到结果后置位，管理器和 UI
     * 据此显示"远程旁路"，而音频线程本身已自动 copy-through。 */
    virtual bool hostTransportFailed() const { return false; }

    /* C1（2026-10-12）：编辑器容器窗口收到 WM_CLOSE（用户点 X）时，由容器
     * WndProc 经 GWLP_USERDATA 在 plugin main 线程上回调。默认空实现——
     * 两个具体类必须覆写为「已在泵线程，直接执行收尾」的版本；绝不可
     * 默认转发 closeEditor()（那会 postTaskAndWait 到当前线程 → 死锁）。 */
    virtual void onEditorWmClose() {}

    /* C4（2026-10-12）：编辑器尺寸稳定化轮询。容器 WndProc 收到
     * WM_SIZE 时会把子窗口铺满客户区（根治"子窗口不随容器长大"）；但
     * 部分插件（iZotope RX 系列为代表）在 attached / set_parent 之后仍
     * 会**异步**布局，真实尺寸在几十到几百毫秒后才稳定。宿主用一个短命
     * 定时器（100ms 一次，最多 6 次）反复调用本方法重新取插件自报尺寸，
     * 尺寸变化即同步容器与子窗口。默认空实现。
     * 线程契约：在 plugin main 线程（泵线程）上被调用。 */
    virtual void pollEditorSize() {}

    /* C4（2026-10-12）：容器窗口收到 WM_SIZE 时回调。
     * 规格差异：VST3 规范要求宿主调 `view->onSize(newSize)`，由插件自己
     * 改它的子窗口；CLAP 规范要求宿主直接把子窗口 resize 到客户区。
     * 无参——两个实现都用 GetClientRect 取新尺寸（不依赖 WM_SIZE 的
     * MAKELPARAM，那在 DPI 感知窗口的缩放通知里可能带 -1）。
     * 默认空实现。线程契约：在 plugin main 线程（泵线程）上被调用。 */
    virtual void onEditorResize() {}

    /* VST2（2026-11-03）：编辑器需要宿主周期调用 `effEditIdle` 才能刷新
     * 表针/波形（VST2 没有 CLAP 的 timer 扩展）。容器窗口用 30ms WM_TIMER
     * 驱动本回调。默认空实现——VST3/CLAP 不依赖它。
     * 线程契约：在 plugin main 线程（泵线程）上被调用。 */
    virtual void onEditorIdle() {}
    virtual void onTimer(uint32_t timerId) { (void)timerId; }

    int getSettleTicks() const { return m_sizeSettleTicks; }
    void incSettleTicks() { ++m_sizeSettleTicks; }
    void resetSettleTicks() { m_sizeSettleTicks = 0; }

protected:
    int m_sizeSettleTicks = 0;
};

class PluginScanner {
public:
    /* C2（2026-10-12）：扫描拆成"枚举"与"取元数据"两阶段。
     * 枚举只遍历目录（无 PE 读取、无 LoadLibrary），成本低且可在 UI 线程
     * 之外一次性做完；取元数据才是耗时部分（深扫每个 DLL 都要 LoadLibrary，
     * 实测 76 个插件 3.6s），必须能被切成小步、由调用方在步间让出线程。 */
    struct ScanCandidate {
        std::string path;         // 对外标识（bundle 根路径）
        std::string binaryPath;   // 真实二进制（bundle 内解析结果）
        std::string displayName;  // stem（快扫拿不到自报名时用）
        PluginFormat format = PluginFormat::Unknown;
    };

    static std::vector<std::string> getDefaultSearchPaths();
    /* 只做目录枚举：返回候选列表，不做任何元数据 I/O。 */
    static std::vector<ScanCandidate> enumerate(const std::vector<std::string>& searchPaths);
    static std::vector<PluginMetadata> scan(const std::vector<std::string>& searchPaths, bool deepScan);
    static bool queryMetadata(const std::string& filePath, PluginFormat format, std::vector<PluginMetadata>& outPlugins);
    /* 解析 bundle 内的真实二进制。探测顺序按宿主架构：x64 宿主优先
     * x86_64-win → x86-win → arm64-win；ARM64 宿主优先 arm64-win →
     * x86_64-win → x86-win。outArch 非空时写入命中目录名，未命中留空——
     * D1 的根因就是旧实现只探测 x86_64-win，缺失即 return ""，32 位 bundle
     * 被静默丢弃；PLG-57 追加 arm64-win 让 ARM64 bundle 可发现。 */
    static std::string resolveBundleBinary(const std::string& bundlePath, PluginFormat format,
                                           std::string* outArch = nullptr);

    /* 位桥可用性（2026-11-04）：`plugin_host_x86` 是否就绪，由 PluginHostManager
     * 构造时写入一次。快扫用它决定 32 位条目的 isCompatible 与文案——
     * 旧实现写死「32 位无法加载，请安装 64 位版本」，在位桥就绪时是与事实相反的
     * 假信息（见 docs/20-执行/插件扫描归属重构与崩溃隔离-2026-11-04.md D-5）。 */
    static void setArchBridgeAvailable(bool available);
    static bool archBridgeAvailable();
    /* 架构宿主可用性（PLG-57）：本机架构恒可用（可进程内加载）；跨架构
     * 仅在对应宿主客户端成功启动后可用。快扫/深扫据此产出精确不兼容条目。 */
    static void setArchHostAvailable(HostArch arch, bool available);
    static bool archHostAvailable(HostArch arch);
};

/* 逐槽故障闩锁的阶段与类别（Part I D4 / Q0-1 定版，全平台、
 * 全宿主形态通用）。数值只在引擎内流转；线上口径是名字函数
 * 给出的字符串（状态 JSON）与 telemetry 的类别字节，三者与
 * 本枚举一一对应、改一处须同步 Q0 附记的类别表。 */
enum class PluginFaultStage : int { None = 0, Load = 1, Process = 2 };
enum class PluginFaultCategory : int {
    None = 0,
    NotFound = 1,     // 无驱动认领 / 二进制解析为空 / 文件不存在
    Unreadable = 2,   // 文件在位但加载器拒绝（权限 / OS 加载错误）
    LoadFailed = 3,   // 实例创建失败或 load/activate 泛化失败
    EntryMissing = 4, // 格式入口缺失（驱动可判时给值，判不出归 LoadFailed）
    ArchMismatch = 5, // 加载器映像格式错误（位数/架构不符）
    InitCrash = 6,    // 加载期守卫捕获到异常
    ProcessCrash = 7, // 处理期守卫捕获到异常
};
inline const char* pluginFaultStageName(int stage) {
    switch (stage) {
        case 1: return "load";
        case 2: return "process";
        default: return "none";
    }
}
inline const char* pluginFaultCategoryName(int category) {
    switch (category) {
        case 1: return "not_found";
        case 2: return "unreadable";
        case 3: return "load_failed";
        case 4: return "entry_missing";
        case 5: return "arch_mismatch";
        case 6: return "init_crash";
        case 7: return "process_crash";
        default: return "none";
    }
}

class PluginHostManager {
public:
    static constexpr size_t kMaxPluginSlots = auradsp::limits::kMaxSlots;

    struct PluginSlot {
        std::unique_ptr<IPluginInstance> instance;
        std::atomic<bool> hasActive{false};
        std::atomic<bool> bypassed{false};
        std::atomic<uint32_t> latency{0};
        /* [审查 M7 2026-11-24] 传输失联的原子快照：由 process 路径在
         * 在途守卫内每块发布，isBypassedSlot 只读快照不再解引用实例。 */
        std::atomic<bool> transportFailed{false};
        /* PLG-50（2026-12-28）：实例自报旁路（CLAP/VST3 process 出错置
         * m_bypassed）在 process 路径发布到本原子，isBypassedSlot 只读
         * 快照即可见，不再只认手动旁路/故障闩锁/传输失联。 */
        std::atomic<bool> instanceBypassed{false};
        std::atomic<int> insertStage{3}; // 0=Pre-DSP, 1=Pre-Vendor, 2=Post-Vendor, 3=Post-Reverb, 4=Post-Limiter
        std::atomic<uint32_t> channelMask{
            (1u << auradsp::limits::kBusChannels) - 1u};
        std::atomic<int> mainInChannels{2};
        std::atomic<int> mainOutChannels{2};
        /* RT 临界区握手计数器（修复 use-after-free）。
         * 契约：RT 侧进入 processSlot 时先 fetch_add(acq_rel) 再读 hasActive；
         * 控制侧卸载时先 hasActive=false(release) + destroyPending=true，
         * 加 acquire 栅栏后等 inFlight 归零才允许销毁 instance。
         * 二者构成 Dekker 式握手，杜绝「RT 已通过检查但实例被 reset」的竞争。 */
        std::atomic<uint32_t> inFlight{0};
        std::atomic<bool> destroyPending{false};
        /* C3 异步挂载/卸载任务状态（原子，供 Dart 无锁轮询）：
         * 0=无任务 1=进行中 2=成功 3=失败。终态（2/3）在下一次提交时被清零。 */
        std::atomic<int> taskState{0};
        std::atomic<bool> bypassSyncPending{false};
        std::atomic<bool> bypassReady{false};
        std::atomic<uint32_t> bypassGeneration{0};
        std::mutex bypassStateMutex;
        std::condition_variable bypassReadyCv;
        std::mutex controlExecMutex;
        mutable std::atomic<bool> editorOpen{false};
        mutable std::atomic<std::shared_ptr<const std::string>> statusCache;
        /* Phase 0 可观测性：RT 侧写、控制侧读；只用于诊断，不参与音频决策。 */
        std::atomic<uint64_t> processCalls{0};
        std::atomic<uint32_t> inRmsBits{0};
        std::atomic<uint32_t> outRmsBits{0};
        std::atomic<uint32_t> maxDiffBits{0};
        std::atomic<uint32_t> lastFrames{0};
        /* F-8a 遥测测量抽取门控：RT 侧每个音频块经 claimTelemetrySample()
         * 递减，归零块才执行 RMS/diff 测量并 recordTelemetry——UI 轮询速率
         * （~10-30Hz）远低于音频块率（~187 块/s @ 48kHz/256 帧），逐块测量
         * 是无人观看时的纯 CPU 浪费。控制侧在挂载/卸载/阶段/旁通切换时归零，
         * 保证状态切换后首个音频块遥测必然刷新（冒烟 3 块短窗不读陈旧值）。 */
        std::atomic<uint32_t> telemetryCountdown{0};
        /* Part I Q1 故障闩锁（D4 通用机制）：守卫捕获（process/
         * load）或加载分类失败时置位。有效旁路 = bypassed ||
         * fault，单点收敛于 isBypassedSlot；仅 unload 与加载
         * 成功（commit）清除，旁路开关不清除——故障槽恢复的
         * 唯一路径是重新加载。faultStage/faultCategory 取
         * PluginFaultStage / PluginFaultCategory 的 int 值。 */
        std::atomic<bool> fault{false};
        std::atomic<int> faultStage{0};
        std::atomic<int> faultCategory{0};
        /* 最近一次加载失败的类别（PluginFaultCategory）：异步
         * prepare 在锁外算出、runControlTask 据此闩锁。 */
        std::atomic<int> lastLoadCategory{0};
        std::atomic<uint32_t> execInFlight{0};
        std::atomic<int> remoteClientKind{0}; // 0=local, 1=x64, 2=x86, 3=arm64
    };

    PluginHostManager();
    ~PluginHostManager();

    // Scanning & Cache
    int scanPlugins(const std::string& extraDirsJson, bool deepScan);

    /* ---- C2 分块扫描（2026-10-12）----
     * 背景：一次性 scanPlugins 是单个长 FFI 调用——快扫 ~120ms（76 个）尚可，
     * 深扫要 LoadLibrary 每个 DLL（3.6s），期间调用方线程（音频 isolate）
     * 完全无法让出，音频泵停摆、进度无从上报。分块后：
     *   scanBegin 枚举候选（便宜）→ scanStep 每次只处理少量候选 →
     *   调用方在步间让出事件循环 → scanEnd 收尾并提交缓存。
     * 结果同时渐进写入 m_scannedPlugins，因此扫描过程中 get_all 即返回
     * 已扫到的部分（列表边扫边长）。 */
    int scanBegin(const std::string& extraDirsJson, bool deepScan);  // 返回候选总数
    int scanStep(int maxItems);                                      // 返回本步处理数（<=0 = 结束）
    int scanProcessed() const;                                       // 已处理候选数（无任务返回 -1）
    int scanTotal() const;                                           // 候选总数（无任务返回 -1）
    int scanEnd();                                                   // 收尾，返回最终插件数
    void scanAbort();                                                // 丢弃任务（保留已扫到的部分）

private:
    // 分块扫描内部辅助：解析搜索目录；扫描结束后重建元数据缓存。
    std::vector<std::string> collectSearchPathsLocked(const std::string& extraDirsJson) const;
    void rebuildScanCacheFromResults(
        bool deep,
        const std::vector<PluginScanner::ScanCandidate>& candidates);

public:
    size_t getScannedCount() const;
    std::string getScannedItemJson(size_t index) const;
    std::string getAllScannedJson() const;

    // Slot-Aware Lifecycle & Control (slot = 0 .. kMaxPluginSlots-1)
    bool loadPluginSlot(size_t slot, const std::string& path, const std::string& pluginId, double sampleRate, uint32_t maxBlockSize,
                        const platform::ModuleTrustedIdentity* trusted = nullptr);

    /* 挂载前预检（P1，2026-12-07）：**强制**经外部宿主解析目标元数据。
     *
     * 与 PluginScanner::queryMetadata 的区别是隔离性：后者对 64 位插件走
     * 进程内加载，一旦插件在模块初始化里崩掉，会把引擎（进而整个 App）
     * 一起带走，什么信息都留不下；本函数只走宿主，崩了也只有宿主进程死，
     * 调用方能拿到 "host-crashed" 并据此登记隔离名单。
     *
     * 不建实例、不占槽、不跑 DSP —— 只调宿主的 QueryMetadata（driver
     * 直出类描述）。宿主不可用（裁剪构建 / 位数未知）时返回 false 且
     * err = "host-unavailable"，调用方应降级为「不预检、直接加载」。
     *
     * @param out 成功时为该路径展开的全部条目（VST3 一包多插件可 >1 条）
     * @param err 失败原因：host-unavailable / host-crashed / probe-timeout /
     *            probe-failed / empty-result。
     *            probe-timeout（2026-12-10）：宿主仍在但 3s 内没回查询（插件可能
     *            卡在初始化）——调用方应弹框让用户决定「仍要尝试」，**不**登记
     *            崩溃隔离名单（区别于 host-crashed：那是宿主真死了，必须隔离）。
     */
    bool probePluginViaHost(const std::string& path,
                            std::vector<PluginMetadata>& out,
                            std::string& err,
                            const platform::ModuleTrustedIdentity* trusted = nullptr);
    void unloadPluginSlot(size_t slot);
    void setBypassSlot(size_t slot, bool bypass);
    bool isBypassedSlot(size_t slot) const;
    uint32_t getLatencySlot(size_t slot) const;
    bool hasActivePluginSlot(size_t slot) const;
    std::string getStatusJsonSlot(size_t slot) const;

    // Slot GUI & Presets
    bool showEditorSlot(size_t slot, const std::string& title = "");
    void closeEditorSlot(size_t slot);
    bool isEditorOpenSlot(size_t slot) const;
    /* PLUG-ISO-1：该槽的编辑器是否正走子宿主隔离会话。 */
    bool editorIsolatedSlot(size_t slot) const;
    bool savePresetSlot(size_t slot, const std::string& filePath);
    bool loadPresetSlot(size_t slot, const std::string& filePath);

    // Slot Chain Insertion Stage (0=Pre-DSP, 1=Pre-Vendor, 2=Post-Vendor, 3=Post-Reverb, 4=Post-Limiter)
    void setInsertStageSlot(size_t slot, int stage);
    int getInsertStageSlot(size_t slot) const;

    void setChannelMaskSlot(size_t slot, uint32_t mask);
    uint32_t getChannelMaskSlot(size_t slot) const;
    void getMainChannelsSlot(size_t slot, int* inChannels, int* outChannels) const;
    void setChannelHint(int channels);
    int getChannelHint() const;

    /* ---- C3 异步挂载/卸载（2026-10-12）----
     * 背景：load/unload 是单个长 FFI 调用（实测 load p50 77ms、max 1144ms；
     *       unload p50 18ms、max 231ms），在 Dart isolate 的事件循环上同步执行
     *       会占满该循环——而音频 pump（每 5ms 一轮推 WASAPI）也在同一循环上，
     *       于是 1.1s 的 load ≈ 跳过 220 轮泵 → buffer underrun → 可听爆音/停顿。
     * 方案：重活（LoadLibrary / 工厂枚举 / createInstance / activate，
     *       以及卸载侧的 deactivate / destroy / FreeLibrary）挪到引擎侧控制线程，
     *       **且完全不持 m_hostMutex**；只有"把实例指针挂进/摘出槽位"这一
     *       微秒级操作短暂持锁。音频路径 processSlot 本就不持 m_hostMutex
     *       （靠 inFlight/hasActive 无锁握手），于是全程不阻塞。
     * 调用方：提交后立即返回，之后轮询 slotTaskState 直到终态。 */
    bool submitSlotLoadAsync(size_t slot, const std::string& path, const std::string& pluginId,
                             double sampleRate, uint32_t maxBlockSize,
                             const platform::ModuleTrustedIdentity* trusted = nullptr);
    bool submitSlotUnloadAsync(size_t slot);
    int slotTaskState(size_t slot) const;   // 0=无 1=进行中 2=成功 3=失败
    bool slotTaskPending(size_t slot) const;

    // Process single slot (RT-Safe). PLG-26: caller array widths are
    // explicit -- bypass copy / NaN scrub must never index past the
    // arrays the caller actually passed (global channelHint races).
    void processSlot(size_t slot, float* const* inChannels, float* const* outChannels,
                     uint32_t numFrames, int inChannelCount, int outChannelCount);
    void processSlotInterleaved(size_t slot, float* interleaved, uint32_t numFrames,
                                uint32_t channels, uint32_t mask);
    void recordTelemetry(size_t slot, float inRms, float outRms, float maxDiff, uint32_t frames);

    /* F-8a：遥测测量门控（RT-Safe：仅 relaxed 原子，无锁无分配无日志）。
     * 音频线程每块调用一次；返回 true 才做 RMS/diff 测量并上报遥测，
     * false 表示跳过测量（插件音频处理本身不受影响）。
     * 抽取周期见实现文件常量 kTelemetryDecimation。 */
    bool claimTelemetrySample(size_t slot) noexcept;

    // Legacy single-slot helper. Only loadPlugin() is still referenced
    // (engine/plugins/tests/plugin_host_direct.cpp); the other six forwards were removed
    // as dead code -- the C ABI keeps its own single-slot compatibility symbols
    // (auradsp_plugin_load etc.), which forward to the *Slot functions
    // directly and never went through these members.
    bool loadPlugin(const std::string& path, const std::string& pluginId, double sampleRate, uint32_t maxBlockSize);

    // Sample rate / block size update
    void updateFormat(double sampleRate, uint32_t maxBlockSize);
    bool ensureChannelScratch(uint32_t maxBlockSize);
    double getSampleRate() const { return m_sampleRate; }
    uint32_t getMaxBlockSize() const { return m_maxBlockSize; }

    /* 卸载的两段式拆分（C3）：detach 只做"摘出槽位 + 等 RT 退出临界区"，
     * 必须在 m_hostMutex 下但极短；destroy 是重活（deactivate / destroy /
     * FreeLibrary），**必须**在锁外执行，否则长耗时仍会卡住其他控制命令。 */
    std::unique_ptr<IPluginInstance> detachInstanceLocked(size_t slot);
    void destroyInstance(size_t slot, std::unique_ptr<IPluginInstance> instance);
    std::unique_ptr<IPluginInstance> unloadPluginSlotLocked(size_t slot);

    /* Q1 故障闩锁的置位/清除（控制线程或 RT 崩溃点调用；
     * 置位同时复位遥测门控，语义与旁路切换一致）。 */
    void latchSlotFault(size_t slot, int stage, int category);
    void clearSlotFault(size_t slot);

    // F-8a：控制侧重置遥测门控计数器（挂载/卸载/阶段/旁通切换时调用）。
    // 调用方须持 m_hostMutex 或位于控制线程（与 setInsertStageSlot 等同线程）。
    void resetTelemetryGateSlot(size_t slot) noexcept;

    /* 加载的两段式拆分（C3）：prepare 是重活（解析 bundle / LoadLibrary /
     * createInstance / activate），在锁外执行；commit 只把指针挂进槽位。 */
    std::unique_ptr<IPluginInstance> prepareInstance(size_t slot, const std::string& path,
                                                     const std::string& pluginId,
                                                     double sampleRate, uint32_t maxBlockSize,
                                                     const platform::ModuleTrustedIdentity* trusted = nullptr);
    void commitInstanceLocked(size_t slot, std::unique_ptr<IPluginInstance> instance);

    // ---- C3 异步挂载/卸载：控制线程 + 任务队列 ----
    struct ControlTask {
        enum class Type { Load, Unload };
        size_t slot = 0;
        Type type = Type::Load;
        std::string path;
        std::string pluginId;
        double sampleRate = 48000.0;
        uint32_t maxBlockSize = 1024;
        platform::ModuleTrustedIdentity trusted;
        bool hasTrusted = false;
    };
    bool submitTaskLocked(ControlTask task);
    bool enqueueControlTask(ControlTask task);
    void notifyControlWorker();
    bool processPendingBypass();
    bool processPendingChannelHint();
    void controlLoop();
    void runControlTask(const ControlTask& t);

    std::deque<ControlTask> m_controlQueue;
    std::mutex m_controlMutex;
    std::condition_variable m_controlCv;
    std::thread m_controlThread;
    std::atomic<bool> m_controlRunning{false};
    bool m_controlWakeup{false};
    std::atomic<int> m_channelHintSyncPending{0};
    std::atomic<uint32_t> m_channelHintGeneration{0};
    std::atomic<bool> m_channelHintApplying{false};
    std::mutex m_channelHintMutex;

    bool remoteMode() const { return m_remoteMode; }

    std::vector<PluginMetadata> m_scannedPlugins;
    std::array<PluginSlot, kMaxPluginSlots> m_slots;
    bool m_remoteMode = false;
#ifndef AURADSP_HOST_INPROC
    /* 多架构宿主客户端（PLG-57）：按 HostArch 索引（X64=0/X86=1/Arm64=2）。
     * 本机架构客户端遵循 AURA_PLUGIN_HOST_MODE=process 与仅扫描语义；
     * 跨架构客户端只要 OS 可运行且 exe 在位即恒为远程。 */
    std::array<std::shared_ptr<PluginHostClient>, 3> m_remoteClients;
    /* T8（2026-12-17，owner 裁定 A）：扫描/预检专用宿主，与槽宿主分离。
     * 扫描超时只杀这里 client 的进程，已挂槽的 m_remoteClients 不受影响。
     * 懒创建（首次深扫/预检才拉起），同架构复用；进程死亡后下次重建。 */
    std::array<std::shared_ptr<PluginHostClient>, 3> m_scanClients;
    std::mutex m_scanClientMutex;
    std::shared_ptr<PluginHostClient> ensureScanClient(HostArch arch);
    std::shared_ptr<PluginHostClient> remoteClientFor(
        const std::string& path);
    /* 深扫分派（2026-11-04，PLG-57 扩展为三架构）：按候选二进制架构选出
     * 「能加载它的那个宿主」。x86 → 桥宿主；x64 → x64 宿主；arm64 → ARM64
     * 宿主；架构未知或宿主不可用 → nullptr，调用方按格式各自回退。 */
    std::shared_ptr<PluginHostClient> remoteScanClientFor(
        const std::string& binaryPath);

    /* PLUG-ISO-1 隔离编辑器会话（docs/20-执行/PLUG-ISO-1 计划书）：
     * 名单（editorIsolationMatch）命中的插件，编辑器改在专用子
     * 宿主 m_editorClient 内打开（影子实例，不处理音频），本管理器
     * 只做状态回同步与生命周期管理；插件 GUI 崩溃只死子进程。
     * 会话状态以原子为主；lastAppliedState 由 m_editorIsoMutex
     * 保护。m_editorIso 为 mutable：状态 JSON 读取要消费一次性
     * crashPending 标志（读后清）。 */
    struct EditorIsoSession {
        std::atomic<bool> active{false};
        std::atomic<bool> open{false};
        std::atomic<bool> crashPending{false};
        // PLG-04：隔离编辑器状态推送失败而被拒开时置位（读后清）。
        // 供 UI 底栏 notice 告知用户「隔离编辑器打开失败，参数未改动」。
        std::atomic<bool> pushFailed{false};
        // PLG-30: per-slot (was one global flag cross-talking slots)
        std::atomic<bool> applyingSync{false};
        std::string lastAppliedState;
    };
    std::shared_ptr<PluginHostClient> m_editorClient;
    mutable std::array<EditorIsoSession, kMaxPluginSlots> m_editorIso;
    std::mutex m_editorIsoMutex;
    std::mutex m_editorStepMutex;
    // PLG-68: per-manager random token for iso temp paths.
    std::string m_isoTempToken;
    std::thread m_editorSyncThread;
    std::atomic<bool> m_editorSyncStop{false};
    std::shared_ptr<PluginHostClient> ensureEditorClient();
    bool openIsolatedEditorLocked(size_t slot, const std::string& title);
    void closeIsolatedEditorLocked(size_t slot);
    void editorSyncLoop();
    void editorSyncStep(size_t slot, bool waitForStep = false);
    std::string editorIsoTempPath(const char* kind, size_t slot) const;
#endif
    double m_sampleRate{48000.0};
    uint32_t m_maxBlockSize{1024};
    std::atomic<int> m_channelHint{2};
    /* [审查 M6 2026-11-24] 声道 scratch 改代际双缓冲：控制侧扩容建
     * 新代并原子发布，RT 每块只取一次当前代指针整块使用；旧代由
     * m_scratchGenerations 持有至管理器析构，绝不在 RT 可能读取时
     * 释放（旧实现 reset 旧缓冲与 RT 无同步，堆 UAF 窗口）。 */
    struct ChannelScratch {
        std::array<std::unique_ptr<float[]>, 8> in;
        std::array<std::unique_ptr<float[]>, 8> out;
        std::unique_ptr<float[]> zero;
        uint32_t block = 0;
    };
    std::atomic<ChannelScratch*> m_scratchCurrent{nullptr};
    std::vector<std::unique_ptr<ChannelScratch>> m_scratchGenerations;
    std::mutex m_scratchMutex;  // PLG-25: generations vector guard
    /* [审查 M5 2026-11-24] 活动槽再激活协议：摘活 → 等在途排空 →
     * 触碰实例（setChannelHint/activate/延迟/总线回读）→ 复活；
     * 排空超时或激活失败则保持 inactive 并闩锁故障。调用方不持宿主锁。 */
    void reactivateSlot(size_t slot, int channelHint, double sampleRate,
                        uint32_t maxBlockSize);
    mutable std::recursive_mutex m_hostMutex;

    // ---- C2 分块扫描状态与元数据缓存 ----
    struct ScanJob {
        std::vector<PluginScanner::ScanCandidate> candidates;
        size_t cursor = 0;
        bool deep = false;
        /* 2026-10-28 深扫挂死防护：单项元数据查询超时次数与被放弃的
         * worker 线程数（超时线程无法安全回收，计入诊断并设上限）。 */
        int timedOut = 0;
        int abandonedThreads = 0;
    };
    std::unique_ptr<ScanJob> m_scanJob;
    /* 上次扫描结果按二进制路径缓存（含文件大小+修改时间戳）。
     * 重扫时若文件未变且缓存的扫描深度足够（深扫结果可服务快扫，反之不可以），
     * 直接复用——彻底跳过 PE 版本资源读取与（深扫的）LoadLibrary，
     * 于是"再扫一次"接近瞬时。 */
    /* 值是**列表**而非单条：一个二进制（.vst3 bundle / CLAP bundle）可含多个
     * 插件类，深扫会枚举出 N 条同 path 的元数据。若按单条缓存，重扫命中缓存时
     * 会把 N 折叠成 1，导致"深扫冷 79 / 热 76"这种条目凭空消失的回归。 */
    std::unordered_map<std::string, std::vector<PluginMetadata>> m_scanCache;
    std::unordered_map<std::string, std::pair<uint64_t, int64_t>> m_scanStamps;
    /* 缓存条目是否是深扫产出（用于上面"深度足够"判定）。 */
    std::unordered_map<std::string, bool> m_scanCacheDeep;
    std::array<std::mutex, kMaxPluginSlots> m_slotLifecycleMutex;
    // PLG-27: scan steps serialize against each other without
    // holding m_hostMutex across per-item queries; generation
    // invalidates results when a new scan replaces the job.
    std::mutex m_scanStepMutex;
    uint64_t m_scanGeneration = 0;  // guarded by m_hostMutex
};

std::string editorIsolationPatternsCsv();

bool editorQuarantineMatch(const std::string& name, const std::string& path);
void pluginSetEditorQuarantineList(const char* patterns);
/* 当前 close 名单的 CSV 原文（PLUG-ISO-1：转发给编辑器子宿主，
 * 落其实自身全局，使特殊卸载在隔离进程内同口径生效）。 */
std::string editorQuarantinePatternsCsv();

/* PLUG-ISO-1 编辑器隔离名单：命中插件的编辑器改在子宿主进程内
 * 打开（特调名单路线，见 docs/20-执行/PLUG-ISO-1 计划书）。
 * 匹配语义与 editor quarantine 名单一致（小写子串，name/path）。 */
bool editorIsolationMatch(const std::string& name, const std::string& path);
void pluginSetEditorIsolationList(const char* patterns);

/* 跨实例参数联动（2026-12-30，VB 多组引擎插件 GUI 改参）：
 * 同一进程内（同一引擎 DLL 的多个 handle = VB 多组引擎），同 slot +
 * 同 path + 同 pluginId 的多个插件实例由本注册表互联。源实例 GUI 收到
 * performEdit/audioMasterAutomate 时调用 Broadcast，注册表把参数转发到
 * 其余实例的 applyExternalParamEdit（只入队，不直接碰插件）。
 * 注册/注销由 PluginHostManager 在实例落座/摘除时成对调用。 */
void pluginParamSyncRegister(IPluginInstance* inst, int slot,
                             const std::string& path, const std::string& id);
void pluginParamSyncUnregister(IPluginInstance* inst);
void pluginParamSyncBroadcast(IPluginInstance* source, uint32_t paramId,
                              double value);

} // namespace auradsp

#endif // AURADSP_PLUGIN_HOST_H
