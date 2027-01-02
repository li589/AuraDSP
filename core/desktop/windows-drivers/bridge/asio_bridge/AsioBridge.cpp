// AsioBridge.cpp — ASIO 常驻桥实现（04_asio_client Phase 2）。
//
// 结构镜像 bridge/vm_bridge/VmBridge.cpp（同款九件套 + 同款 RT/控制线程分离），
// 差异：传输面由 VB 回调换成 ASIO bufferSwitch（AsioHost 封装 SDK），
// 引擎加载/测试注入复用 02 的 VmPumpCore.h（TryLoadEngine / FillTestSignal），
// 保证"与 05 同源"不出现第二套搜索逻辑或第二套测试信号数学。
//
// 线程模型：
// - ASIO RT 线程：驱动 bufferSwitch → AsioHost::process_io → BridgeSink
//   （零锁零分配零 syscall；仅原子量 + scratch + engine process）。
// - Dart 线程：set_param/test/viz/status（直接调，无一进 RT）；start/stop/
//   detect 的 SDK/COM 控制面经桥内 STA 控制线程串行执行（r57 P0，见
//   asioctl 定罪注释——Dart 调用线程的 COM 套间不可控）。
// - 停止时序（防 RT 踩已释放引擎，同 05 FreeTestFile 模式）：
//   ASIOStop → 清 testKind → 等 rtInBlock 归零（墙钟 3s 上界，超限则保留
//   缓冲不 free）→ dispose/exit → 毁引擎。
#include "AsioBridge.h"
#include "AsioControlQueue.h"

#include "PluginBridge.h"
#include "VizSilence.h"
#include "JsonEscape.h"
#include "../../04_asio_client/AsioHost.h"
#include "AsioDriverShared.h"  // 虚拟 ASIO 驱动遥测契约（S3）
#include "../../common/HostGeometry.h"
#include "../common/SehEngineGuard.h"
#include "../common/BridgeHrtfStore.h"
#include "../../02_voicemeeter_client/VmPumpCore.h"  // TryLoadEngine / FillTestSignal / FnEng*

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <mutex>
#include <atomic>

// ---- ASIO 控制线程（r57 P0）----
// 【定罪 2026-11-19】IASIO 是 Apartment 模型 COM 类且无 proxy/stub，
// CoCreateInstance 只能在 STA 套间线程上成功。Dart FFI 调用线程不固定
// （isolate 重建即换线程；新线程 COM 或未初始化、或已初始化为 MTA），
// 而 SDK 单例 asioDrivers 的构造会在首个调用线程上 CoInitialize(STA)
// ——于是每进程首次 start 侥幸在那条线程上成功，stop 后换线程重开必
// 失败，且旧错误文案误导为「COM 步/注册表」问题（宾机日志全量时序 +
// harness 三态对照实证：新线程 STA 成功 / MTA、未初始化均失败）。
// 【修法】桥内专设一条 STA 控制线程：全部 SDK/COM 控制面（detect 枚举、
// start 的 open/caps/create/start、stop 的 stop/close/release）投递到
// 该线程串行执行，驱动对象在同一套间内生灭。RT 回调、引擎参数面、
// status/viz 原子读不经此线程（零新增 RT 风险）。线程随进程存活
// （与 SDK 单例同生命周期；桥 DLL 不中途卸载）。
// asioctl 控制线程与有界等待已抽到 AsioControlQueue.h（WIN-59，2026-12-28）；
// 本文件只保留桥内使用点。


namespace {

void PathForJson(const std::wstring& in, char* out, size_t cap) {
    // JSON 字符串里反斜杠是转义符：路径统一转正斜杠（仅上报用）。
    size_t j = 0;
    for (size_t i = 0; i < in.size() && j + 1 < cap; ++i) {
        const wchar_t c = in[i];
        out[j++] = (c == L'\\') ? '/' : (char)c;  // 路径均为 ASCII；非 ASCII 字符丢失可接受（仅上报）
    }
    out[j] = '\0';
}

void PathForJsonA(const std::string& in, char* out, size_t cap) {
    size_t j = 0;
    for (size_t i = 0; i < in.size() && j + 1 < cap; ++i) {
        const char c = in[i];
        out[j++] = (c == '\\') ? '/' : c;
    }
    out[j] = '\0';
}

// JSON 字符串转义（细审 R-D L6）：端点/驱动名含 " 或控制
// 字符时，旧有 PathForJsonA（只换反斜杠）拼出的 JSON 损坏，
// Dart 侧 jsonDecode 抛错被吞、detect/status 整体按缺失
// 处理（误报未检测到/状态丢失）。名称类自由文本一律走本
// 函数；路径仍用 PathForJsonA 的斜杠式（既有口径）。
using aurabridge::EscapeJsonA;  // single impl: bridge/common/JsonEscape.h (D2)

using vmcore::FnEngCreate;
using vmcore::FnEngAbi;
using vmcore::FnEngDestroy;
using vmcore::FnEngGetParam;
using vmcore::FnEngGetActiveGeometry;
using vmcore::FnEngProcessGeometry;
using vmcore::FnEngRequestGeometry;
using vmcore::FnEngSetParam;
using vmcore::FnEngVizRead;
using vmcore::FnEngStreamBoundary;
using vmcore::FnEngHrtfLoad;
using vmcore::FnEngHrtfClear;
using vmcore::PumpCtx;

// PCM tap（Client 形态）：处理后立体声 PCM（L/R 交织 float32）。
// 引擎自 2026-11-23 起导出 auradsp_pcm_read（engine/auradsp_engine.h），
// 与 auradsp_viz_read 同一 SPSC 环口径。VM/VAIO 无此需求，故类型与
// 绑定都留在本桥，不进 VmPumpCore.h 共用面。
using FnEngPcmRead = uint32_t(__cdecl*)(void* handle, float* out,
                                        uint32_t frames);

struct BridgeCtl {
    auraasio::AsioHost host;
    // 引擎（动态加载；单 handle——ASIO v1 只取一个立体声对进链）
    HMODULE engMod = nullptr;
    FnEngCreate create = nullptr;
    FnEngProcessGeometry processGeometry = nullptr;
    FnEngRequestGeometry requestGeometry = nullptr;
    FnEngGetActiveGeometry getActiveGeometry = nullptr;
    FnEngDestroy destroy = nullptr;
    FnEngSetParam setParam = nullptr;
    FnEngGetParam getParam = nullptr;
    FnEngVizRead vizRead = nullptr;
    FnEngPcmRead pcmRead = nullptr;
    FnEngStreamBoundary streamBoundary = nullptr;  // ENG-03 可选导出
    FnEngHrtfLoad hrtfLoad = nullptr;  // W-07 可选导出
    FnEngHrtfClear hrtfClear = nullptr;
    void* engine = nullptr;
    std::wstring enginePath;      // 加载到的引擎 DLL（宽字节原样）
    // 驱动信息（status 用）
    std::string driverUtf8;       // 用户传入的 UTF-8 显示名
    std::string driverRaw;        // 注册表原始名（SDK load 键；status 调试用）
    long outPair = 0;
    int ioCh = 2;                 // io 声道数（2/4/6/8；start 定稿，RT 只读）
    // 控制侧发布完整 expected geometry；RT 只读原子快照，按该宽度使用
    // 预分配 scratch，绝不把 ioCh 精确缓冲交给另一宽度的 legacy process。
    aurahost::GeometryState requestedGeometry;
    std::mutex geometryMutex;
    float* engIn = nullptr;
    float* engOut = nullptr;
    int scratchFrames = 0;
    long inCh = 0, outCh = 0, inLat = 0, outLat = 0;
    double sr = 0.0;
    long nbs = 0;
    // P3 静音门控（单组语义：整个 io 块一组）。start 时按驱动采样率配置。
    aurabridge::SilenceGate gate;
    // 运行态
    volatile LONG running = 0;
    volatile LONG userBypass = 0;
    // WIN-04：引擎调用 SEH 异常闩锁；置位后 RT 直通、控制面不再进引擎。
    volatile LONG engineFault = 0;
    // WIN-03 quarantine：stop 排空超时（RT 卡在已释放路径）时整会话隔离。
    // 置位后跳过 close/DestroyEngine（不释放 RT 仍可能踩的 scratch/代码），
    // 会话不可复用；下次 start 检测到该标志即整会话重建（丢弃旧句柄而非
    // 复用），用可控句柄泄漏换不可控崩溃。
    bool quarantined = false;
    // RV27-B-02：stop 因插件控制锁忙未完成清理（host 已停、引擎未毁）。
    // 与 RT 排空 quarantine 分开：这是瞬态，下次 start 先重试 stop
    // 清理成功才启动（对齐 VAIO/VM H4），不走 abandon 重建——旧插件
    // 线程仍持锁操作旧引擎时 abandon 会与新会话共享
    // g_pluginMirror/g_pluginFns（Resolve 先清表再填，旧线程读到
    // nullptr/写镜像污染新会话）。
    bool pluginCleanupPending = false;
    int startRc = -99;
    char note[128] = {};
    int paramsApplied = 0;
    int paramsFailed = 0;
    // Phase 4 掉线统计（仅控制线程读写——status/ResetSession 串行，无需原子）
    uint64_t lastStatusQpc = 0;        // 上次 status 的 QPC
    uint64_t lastStatusSwitches = 0;   // 上次 status 的 switch_count
    unsigned long dropouts = 0;        // 欠载次数（本次会话累计）
    // 测试注入状态（FillTestSignal 载体；复用 05 的 PumpCtx 字段子集）
    PumpCtx tc;
};

BridgeCtl g_b;

// L18：start/stop 持 host 生命周期锁；status 用 try_lock 读取 host 指标，
// 拿不到锁时回落到最近一次快照，不阻塞状态查询也不与 stop/close 竞态。
// RV27-B-02：recursive——asio_start 在持锁状态下重试 asio_stop 清理
// pluginCleanupPending（对齐 VAIO g_vaioLifecycleMutex 口径）。
std::recursive_mutex g_asioHostMutex;
std::atomic<uint64_t> g_asioSnapMaxCbTicks{0};
std::atomic<uint64_t> g_asioSnapSwitches{0};
std::atomic<float> g_asioSnapPeakIn{0.0f};
std::atomic<float> g_asioSnapPeakOut{0.0f};
std::atomic<bool> g_asioSnapResetPending{false};
std::atomic<bool> g_asioSnapLatenciesChanged{false};

// RV27-B-08：L18 快照扩覆盖。status 输出的普通字段（字符串、几何、
// startRc/note、params 计数、dropouts、engineOk）此前在 host 锁外
// 裸读，与 start/stop 在锁内的写竞态（std::string/wstring 裸读更是
// UB 级）。现 status 在 try_lock 成功时于锁内整表读入本地快照并
// 更新缓存；拿不到锁时复制缓存，JSON 只读本地快照。dropout 统计
// 同样只在拿到 host 锁时推进，避免与 ResetSession 的 lastStatus*
// 清零竞态；拿不到锁跳过本轮（下一轮窗口自然拉长，口径不变）。
struct AsioStatusSnap {
    std::wstring enginePath;
    std::string driverUtf8;
    std::string note;
    double sr = 0.0;
    long nbs = 0;
    long outPair = 0;
    int ioCh = 2;
    long inCh = 0, outCh = 0, inLat = 0, outLat = 0;
    int startRc = -99;
    int paramsApplied = 0;
    int paramsFailed = 0;
    unsigned long dropouts = 0;
    bool engineOk = false;
};
std::mutex g_asioStatusSnapMutex;
AsioStatusSnap g_asioStatusSnap;

// APP1-70：插件 load/unload 与 stop 互斥；stop 用 try_lock，锁被占即
// quarantine 返回失败，不阻塞音频 isolate。
std::mutex g_pluginControlMutex;

// GATED 后引擎不再产 viz 帧；单组静音时补合法静音帧（仅控制线程）。
static aurabridge::SilentVizEmitter g_silentViz;

// 插件槽转发：单引擎（g_b.engine），Dart 在 start 成功后按会话镜像重放。
auraplugin::Fns g_pluginFns;
auraplugin::Mirror g_pluginMirror;

// RV27-B-02：插件会话代际。stop（running 1→0）与 start 的
// ResetSession 各递增一次；插件入口在取锁前捕获代际，锁后复检——
// 上一会话排队等锁的操作即使在新会话 running=1 后才拿到锁，也被
// 拒绝，不会把旧请求作用到新引擎/新镜像上。
std::atomic<uint64_t> g_pluginSessionGen{0};

struct PluginSessionGuard {
    uint64_t gen;
    std::lock_guard<std::mutex> lock;
    PluginSessionGuard()
        : gen(g_pluginSessionGen.load(std::memory_order_acquire)),
          lock(g_pluginControlMutex) {}
    bool ok() const {
        return gen == g_pluginSessionGen.load(std::memory_order_acquire) &&
               InterlockedCompareExchange(&g_b.running, 0, 0) != 0;
    }
};

void FreeEngineScratch() {
    if (g_b.engIn) _aligned_free(g_b.engIn);
    if (g_b.engOut) _aligned_free(g_b.engOut);
    g_b.engIn = nullptr;
    g_b.engOut = nullptr;
    g_b.scratchFrames = 0;
}

bool AllocateEngineScratch(int frames) {
    FreeEngineScratch();
    if (frames <= 0) return false;
    const size_t samples = (size_t)frames * 8u;
    g_b.engIn = (float*)_aligned_malloc(samples * sizeof(float), 64);
    g_b.engOut = (float*)_aligned_malloc(samples * sizeof(float), 64);
    if (!g_b.engIn || !g_b.engOut) {
        FreeEngineScratch();
        return false;
    }
    g_b.scratchFrames = frames;
    return true;
}

bool SeedBridgeGeometry() {
    if (!g_b.engine || !g_b.getActiveGeometry) return false;
    auradsp_geometry active{};
    if (g_b.getActiveGeometry(g_b.engine, &active) != AURADSP_OK ||
        !aurahost::ValidGeometry({active.generation, active.channels, active.mode}))
        return false;
    return g_b.requestedGeometry.Publish(
        {active.generation, active.channels, active.mode});
}

bool RequestBridgeGeometryLocked(int32_t channels, int32_t mode) {
    if (!g_b.engine || !g_b.requestGeometry ||
        (channels != 2 && channels != 4 && channels != 6 && channels != 8) ||
        (mode != 0 && mode != 1))
        return false;
    aurahost::GeometrySnapshot current{};
    const bool haveCurrent = g_b.requestedGeometry.Load(&current);
    uint64_t generation = 0;
    if (g_b.requestGeometry(g_b.engine, channels, mode, &generation) !=
            AURADSP_OK ||
        generation == 0)
        return false;
    if (haveCurrent && current.generation == generation &&
        current.channels == channels && current.mode == mode)
        return true;
    return g_b.requestedGeometry.Publish({generation, channels, mode});
}

bool RequestBridgeGeometry(int32_t channels, int32_t mode) {
    std::lock_guard<std::mutex> lock(g_b.geometryMutex);
    return RequestBridgeGeometryLocked(channels, mode);
}

bool RefreshBridgeGeometry() {
    std::lock_guard<std::mutex> lock(g_b.geometryMutex);
    aurahost::GeometrySnapshot current{};
    if (!g_b.requestedGeometry.Load(&current)) return true;
    return RequestBridgeGeometryLocked(current.channels, current.mode);
}

bool RequestBridgeChannels(int32_t channels) {
    std::lock_guard<std::mutex> lock(g_b.geometryMutex);
    aurahost::GeometrySnapshot current{};
    if (!g_b.requestedGeometry.Load(&current)) return false;
    return RequestBridgeGeometryLocked(channels, current.mode);
}

bool RequestBridgeMode(int32_t mode) {
    std::lock_guard<std::mutex> lock(g_b.geometryMutex);
    aurahost::GeometrySnapshot current{};
    if (!g_b.requestedGeometry.Load(&current)) return false;
    return RequestBridgeGeometryLocked(current.channels, mode);
}

// ---- RT sink（驱动 bufferSwitch 线程调用；零锁零分配零 syscall）----
void BridgeSink(void* ctx, float* in, float* out, int frames) {
    auto* c = static_cast<BridgeCtl*>(ctx);
    if (frames <= 0) return;
    // D2：在途计数（下方有多条提前 return，用 RAII 保证成对；漏增会让
    // stop 序列的排空等待立即通过 → free 掉 RT 仍在读的缓冲）。
    vmcore::RtInBlockGuard inBlock(&c->tc.rtInBlock);
    const int ch = (c->ioCh >= 2) ? c->ioCh : 2;
    const size_t bytes = sizeof(float) * (size_t)ch * (size_t)frames;
    if (c->tc.testKind != 0) {
        // 测试注入：测试信号替换真实输入，进同一条 DSP 链（与 05 同语义；
        // B2c：桥按 io 声道数交织填充；第 9 轮起文件声道按矩阵折叠/布局
        // 放置适配到宿主缓冲宽 ch（8→2 折叠、6→8 放置等），下游再按
        // 引擎 geometry 的 matrix/discrete 映射到引擎宽。
        vmcore::FillTestSignalNMap(&c->tc, in, frames, ch, 0);
    }
    if (c->userBypass ||
        InterlockedCompareExchange(&c->engineFault, 0, 0) != 0) {
        // 用户旁路或引擎故障闩锁：跳过 process，输入直通（测试信号同样直通）。
        memcpy(out, in, bytes);
        return;
    }
    if (c->processGeometry && c->engine) {
        // P3 静音门控（单组）。测试注入是信号、旁路已提前返回，两者都不门控。
        const int testKind = InterlockedCompareExchange(&c->tc.testKind, 0, 0);
        if (c->gate.enabled && testKind == 0) {
            const float inPeak =
                aurabridge::GateScanInterleaved(in, (long long)frames * ch);
            if (c->gate.Tick(inPeak, frames)) {
                // 必须整块写零：驱动输出缓冲残留旧数据会变成嗡嗡声。
                memset(out, 0, bytes);
                c->gate.NoteOutput(0.0f);
                return;
            }
        }
        aurahost::GeometrySnapshot expected{};
        if (frames > c->scratchFrames || !c->engIn || !c->engOut ||
            !c->requestedGeometry.Load(&expected)) {
            memset(out, 0, bytes);
            c->gate.NoteOutput(0.0f);
            return;
        }
        const float* engineIn = in;
        float* engineOut = out;
        if (expected.channels != ch) {
            if (expected.mode == 1) {
                chmap_gather_discrete(in, ch, c->engIn, expected.channels,
                                      frames);
            } else if (expected.channels < ch) {
                chmap_fold(in, ch, c->engIn, expected.channels, frames);
            } else {
                chmap_scatter_discrete(in, ch, c->engIn, expected.channels,
                                       frames);
            }
            engineIn = c->engIn;
            engineOut = c->engOut;
        }
        const auradsp_geometry expectedAbi{
            expected.generation, expected.channels, expected.mode};
        const int prc = aura_seh::ProcessGeometry(
            c->processGeometry, c->engine, engineIn, engineOut, frames,
            &expectedAbi);
        if (prc < 0) {
            InterlockedExchange(&c->engineFault, 1);
        }
        if (prc != 1) {
            // 控制请求竞争中 expected 可能已不再是 active/pending；失败关闭，
            // 不猜宽度、不触碰错误 stride 的输出缓冲。
            memset(out, 0, bytes);
            c->gate.NoteOutput(0.0f);
            return;
        }
        if (expected.channels != ch) {
            if (expected.mode == 0 && expected.channels > ch) {
                chmap_fold(engineOut, expected.channels, out, ch, frames);
            } else {
                chmap_scatter_discrete(engineOut, expected.channels, out, ch,
                                       frames);
            }
        }
        if (c->gate.enabled) {
            c->gate.NoteOutput(
                aurabridge::GateScanInterleaved(out, (long long)frames * ch));
        }
    } else {
        memcpy(out, in, bytes);  // 无引擎：透传，绝不吞声
    }
}

// "id=f1.5;gain=i3" 解析并下发引擎 handle（Dart 线程，无 RT 约束）。
void ApplyParamsString(const char* s, int forcedChannels) {
    if (!g_b.setParam || !g_b.engine || !g_b.requestGeometry ||
        InterlockedCompareExchange(&g_b.engineFault, 0, 0) != 0) {
        ++g_b.paramsFailed;
        return;
    }
    int32_t desiredChannels = (int32_t)forcedChannels;
    int32_t desiredMode = 0;
    aurahost::GeometrySnapshot current{};
    if (g_b.requestedGeometry.Load(&current)) desiredMode = current.mode;
    bool geometrySeen = false;
    char buf[4096] = {0};
    if (s && *s) strncpy_s(buf, s, sizeof(buf) - 1);
    // strtok 单线程调用（启动控制路径，无 RT 重入）。
    for (char* tok = strtok(buf, ";"); tok != nullptr; tok = strtok(nullptr, ";")) {
        char* eq = strchr(tok, '=');
        if (!eq || eq == tok) {
            ++g_b.paramsFailed;
            continue;
        }
        *eq = '\0';
        const char* id = tok;
        const char* vs = eq + 1;
        if (strcmp(id, "channels.count") == 0) {
            // ASIO ioCh 是宿主缓冲事实；参数镜像中的旧 count 不得覆盖它。
            desiredChannels = (int32_t)forcedChannels;
            geometrySeen = true;
            continue;
        }
        if (strcmp(id, "channels.mode") == 0) {
            desiredMode = (atoi(vs) != 0) ? 1 : 0;
            geometrySeen = true;
            continue;
        }
        if (strchr(vs, '.') || strchr(vs, 'e') || strchr(vs, 'E')) {
            const float f = (float)atof(vs);
            const int rc = aura_seh::SetParam(g_b.setParam, g_b.engine, id, &f,
                                              sizeof(float));
            if (rc < 0) {
                InterlockedExchange(&g_b.engineFault, 1);
                ++g_b.paramsFailed;
                return;
            }
            if (rc == 0) ++g_b.paramsFailed;
            else ++g_b.paramsApplied;
        } else {
            const int32_t iv = (int32_t)atoi(vs);
            const int rc = aura_seh::SetParam(g_b.setParam, g_b.engine, id, &iv,
                                              sizeof(int32_t));
            if (rc < 0) {
                InterlockedExchange(&g_b.engineFault, 1);
                ++g_b.paramsFailed;
                return;
            }
            if (rc == 0) ++g_b.paramsFailed;
            else ++g_b.paramsApplied;
        }
    }
    if (!RequestBridgeGeometry(desiredChannels, desiredMode)) {
        ++g_b.paramsFailed;
    } else if (geometrySeen) {
        ++g_b.paramsApplied;
    }
}

// W-07：用户 HRIR profile 缓存（桥 DLL 进程级）；新引擎创建后自动重放。
static aurabridge::HrtfStore g_hrtfStore;

static void ApplyHrtfToEngine(void* e) {
    if (!e || !g_b.hrtfLoad) return;
    (void)g_hrtfStore.ApplyToEngine(e, g_b.hrtfLoad, g_b.hrtfClear);
}

void DestroyEngine() {
    if (g_b.engine && g_b.destroy) g_b.destroy(g_b.engine);
    g_b.engine = nullptr;
    InterlockedExchange(&g_b.engineFault, 0);
    if (g_b.engMod) FreeLibrary(g_b.engMod);
    g_b.engMod = nullptr;
    g_b.create = nullptr;
    g_b.processGeometry = nullptr;
    g_b.requestGeometry = nullptr;
    g_b.getActiveGeometry = nullptr;
    g_b.setParam = nullptr;
    g_b.getParam = nullptr;
    g_b.vizRead = nullptr;
    g_b.pcmRead = nullptr;
    g_b.streamBoundary = nullptr;
    g_b.hrtfLoad = nullptr;
    g_b.hrtfClear = nullptr;
    g_b.destroy = nullptr;
    g_pluginFns.Resolve(nullptr);
    g_b.enginePath.clear();
    FreeEngineScratch();
    g_b.requestedGeometry.Reset();
    // P3：引擎没了门控一并作废（下次 start 会重新 Configure）。
    g_b.gate.Reset();
    g_b.gate.enabled = false;
}

/// 清测试音源缓冲。返回是否已确定性排空（true=RT 已退出、可安全 free；
/// false=3s 内仍有回调在跑，调用方须整会话 quarantine，不得再释放任何
/// RT 可能触碰的资源）。
bool FreeTestFile() {
    // D2：清 kind 后**确定性**等在途回调退出，替代原来的 Sleep(50) 猜测。
    // 清 kind 后下一块回调不再触碰 testFile，故「rtInBlock 归零」即
    // 「testFile 无人读」，可以安全 free。
    InterlockedExchange(&g_b.tc.testKind, 0);
    if (!vmcore::WaitRtDrained(&g_b.tc.rtInBlock)) {
        // 极端：3s 内 RT 没退出（驱动卡死 / 野指针）。此时 free 会踩在途读，
        // 故整块保留不释放——与 B3 quarantine 同一哲学：可控泄漏换不可控崩溃。
        return false;
    }
    if (g_b.tc.testFile) {
        free((void*)g_b.tc.testFile);
        g_b.tc.testFile = nullptr;
    }
    g_b.tc.testFrames = 0;
    g_b.tc.testPos = 0;
    return true;
}

void ResetSession() {
    // start 入口/停止出口的会话态复位（不动 host——由 open/close 自理）。
    memset(&g_b.tc, 0, sizeof(g_b.tc));
    g_b.userBypass = 0;
    InterlockedExchange(&g_b.engineFault, 0);
    g_b.startRc = -99;
    g_b.note[0] = '\0';
    g_b.paramsApplied = 0;
    g_b.paramsFailed = 0;
    g_b.lastStatusQpc = 0;
    g_b.lastStatusSwitches = 0;
    g_b.dropouts = 0;
    g_b.driverUtf8.clear();
    g_b.driverRaw.clear();
    g_b.outPair = 0;
    g_b.ioCh = 2;
    g_b.inCh = g_b.outCh = g_b.inLat = g_b.outLat = 0;
    g_b.sr = 0.0;
    g_b.nbs = 0;
    g_pluginMirror.Reset();  // 新会话：等 App 侧 start 后按当前会话重放
    g_pluginSessionGen.fetch_add(1, std::memory_order_acq_rel);  // RV27-B-02
}

}  // namespace

int asio_detect(char* out, int cap) {
    return asioctl::Run([out, cap]() -> int {
        if (!out || cap <= 0) return -1;
        const auto drivers = auraasio::enumerate_drivers();
        int n = 0;
        // {"count":N,"drivers":[{...},...]}
        n = _snprintf_s(out, (size_t)cap, _TRUNCATE, "{\"count\":%d,\"drivers\":[",
                        (int)drivers.size());
        if (n < 0) return -1;
        for (size_t i = 0; i < drivers.size(); ++i) {
            const auto& d = drivers[i];
            char dll[512] = {0};
            PathForJsonA(d.dllPath, dll, sizeof(dll));
            char clsid[64] = {0};
            strncpy_s(clsid, d.clsid.c_str(), sizeof(clsid) - 1);
            // nameUtf8 为空时回退原始名（极端情况：ansi_to_utf8 失败）。
            char nameEsc[512] = {0};
            EscapeJsonA(d.nameUtf8.empty() ? d.name : d.nameUtf8, nameEsc,
                        sizeof(nameEsc));
            const char* name = nameEsc;
            const int w = _snprintf_s(
                out + n, (size_t)(cap - n), _TRUNCATE,
                "%s{\"name\":\"%s\",\"dll\":\"%s\",\"clsid\":\"%s\"}",
                (i ? "," : ""), name, dll, clsid);
            if (w < 0 || w >= cap - n) return -1;
            n += w;
        }
        const int w = _snprintf_s(out + n, (size_t)(cap - n), _TRUNCATE, "]}");
        if (w < 0 || w >= cap - n) return -1;
        n += w;
        return n;
    });
}

int asio_stop();

int asio_start_ex(const char* driver_name, const char* engine_dll,
                  const char* params_json, long buf_size, long out_pair,
                  long channels) {
    if (InterlockedCompareExchange(&g_b.running, 0, 0)) return 0;  // 幂等成功
    std::lock_guard<std::recursive_mutex> hostLife(g_asioHostMutex);
    if (InterlockedCompareExchange(&g_b.running, 0, 0)) return 0;  // 并发 start 二次确认
    // RV27-B-02：上次 stop 因插件锁忙留下待清理会话——先重试 stop
    // 回收 host/引擎（对齐 VAIO/VM H4），清理成功才继续启动；仍忙
    // 则拒绝启动，绝不 abandon 重建与旧插件线程共享镜像/函数表。
    if (g_b.pluginCleanupPending) {
        asio_stop();
        if (g_b.pluginCleanupPending) {
            snprintf(g_b.note, sizeof(g_b.note),
                     "engine-busy-retry: plugin control busy");
            g_b.startRc = -8;
            return -8;
        }
    }
    // RV27-B-02：整个 start 持插件控制锁（try_lock，不阻塞）：abandon
    // 摘句柄、ResetSession 清镜像、Resolve 重填函数表都不得与在途
    // 插件操作并发；锁忙说明旧会话插件线程仍在途，拒绝启动待重试。
    // 排队等锁的旧会话操作由会话代际在锁后拒绝（PluginSessionGuard）。
    std::unique_lock<std::mutex> pluginLock(g_pluginControlMutex,
                                            std::try_to_lock);
    if (!pluginLock.owns_lock()) {
        snprintf(g_b.note, sizeof(g_b.note),
                 "engine-busy-retry: plugin control busy");
        g_b.startRc = -8;
        return -8;
    }
    // WIN-03：上次 stop 排空超时已整会话 quarantine——旧 host/engine/scratch
    // 可能仍被卡住的 RT 持有，绝不复用。整会话重建：把旧句柄从桥状态里
    // 摘掉（故意不 close/destroy，交给仍存活的 RT 自然结束时由 OS 回收），
    // 然后全新 open/load。这样新会话不共享任何旧资源。
    if (g_b.quarantined) {
        g_b.host.abandon();
        g_b.engMod = nullptr;   // 旧模块句柄故意不 FreeLibrary
        g_b.engine = nullptr;
        g_b.create = nullptr;
        g_b.processGeometry = nullptr;
        g_b.requestGeometry = nullptr;
        g_b.getActiveGeometry = nullptr;
        g_b.destroy = nullptr;
        g_b.setParam = nullptr;
        g_b.getParam = nullptr;
        g_b.vizRead = nullptr;
        g_b.pcmRead = nullptr;
        g_b.streamBoundary = nullptr;
        g_b.engIn = nullptr;    // 旧 scratch 故意不 free
        g_b.engOut = nullptr;
        g_b.scratchFrames = 0;
        g_b.quarantined = false;
    }
    ResetSession();

    // 1) 驱动名映射：用户传 UTF-8 显示名（detect 的 name），内部按 SDK 语义
    //    用注册表原始名 load（Description 匹配；中文名必须走这张表）。
    const auto drivers = auraasio::enumerate_drivers();
    const auraasio::DriverEntry* chosen = nullptr;
    for (const auto& d : drivers) {
        if (driver_name && *driver_name &&
            (d.nameUtf8 == driver_name || d.name == driver_name)) {
            chosen = &d;
            break;
        }
    }
    if (!chosen && !drivers.empty() && (!driver_name || !*driver_name)) {
        chosen = &drivers.front();  // 未指定：取枚举第一个（调用方应先 detect）
    }
    if (!chosen) {
        snprintf(g_b.note, sizeof(g_b.note), "driver-not-found");
        return -1;
    }
    g_b.driverUtf8 = chosen->nameUtf8.empty() ? chosen->name : chosen->nameUtf8;
    g_b.driverRaw = chosen->name;

    // 2) 引擎 DLL 加载 + 符号解析（必须在 host.open 之前！
    //    2026-10-15 实测定罪：VM/FLStudio 驱动在 ASIOInit~ASIOCreateBuffers
    //    窗口内先后启动自有线程；此窗口内的任何 LoadLibrary 都会与其争抢
    //    loader lock——实测复现：轻则 bufferSwitch 永久静默（回调 stall），
    //    重则驱动看门狗以 ExitProcess(0) 干净杀掉宿主（WER 无转储、无段错误，
    //    曾长期被误判为"玄学崩"）。加载与 PE 重定位只发生在驱动线程存在之前
    //    即无争用（预栽赃实验：引擎先于桥加载则全程正常）。
    //    句柄创建（auradsp_create）无 LoadLibrary，可安全放在 open 之后。）
    std::wstring used;
    const std::string hint = (engine_dll && *engine_dll) ? engine_dll : "";
    g_b.engMod = vmcore::TryLoadEngine(hint, used);
    if (!used.empty()) g_b.enginePath = used;
    FnEngAbi engAbiFn = nullptr;
    unsigned engAbi = 0;
    if (g_b.engMod) {
        g_b.create = (FnEngCreate)GetProcAddress(g_b.engMod, "auradsp_create");
        g_b.processGeometry = (FnEngProcessGeometry)GetProcAddress(
            g_b.engMod, "auradsp_process_geometry");
        g_b.requestGeometry = (FnEngRequestGeometry)GetProcAddress(
            g_b.engMod, "auradsp_request_geometry");
        g_b.getActiveGeometry = (FnEngGetActiveGeometry)GetProcAddress(
            g_b.engMod, "auradsp_get_active_geometry");
        g_b.destroy = (FnEngDestroy)GetProcAddress(g_b.engMod, "auradsp_destroy");
        g_b.setParam = (FnEngSetParam)GetProcAddress(g_b.engMod, "auradsp_set_param");
        g_b.getParam = (FnEngGetParam)GetProcAddress(g_b.engMod, "auradsp_get_param");
        g_b.vizRead = (FnEngVizRead)GetProcAddress(g_b.engMod, "auradsp_viz_read");
        // 可选导出：旧引擎没有 PCM tap，缺失时 pcmRead 保持 nullptr，
        // ab_pcm_read 返回 0（调用方回落输入快照，绝不伪造 PCM）。
        g_b.pcmRead = (FnEngPcmRead)GetProcAddress(g_b.engMod, "auradsp_pcm_read");
        // ENG-03 可选导出：旧引擎缺失时 streamBoundary 保持 nullptr，
        // test_start 跳过流边界通知，不入下方必备门。
        g_b.streamBoundary = (FnEngStreamBoundary)GetProcAddress(
            g_b.engMod, "auradsp_stream_boundary");
        g_b.hrtfLoad = (FnEngHrtfLoad)GetProcAddress(
            g_b.engMod, "auradsp_hrtf_load");
        g_b.hrtfClear = (FnEngHrtfClear)GetProcAddress(
            g_b.engMod, "auradsp_hrtf_clear");
        // [PATCHED-AuraDSP P-028 §7-2] 加载后强校验引擎 ABI（auradsp_abi 缺失也算不兼容）
        engAbiFn = (FnEngAbi)GetProcAddress(g_b.engMod, "auradsp_abi");
        engAbi = engAbiFn ? engAbiFn() : 0;
        g_pluginFns.Resolve(g_b.engMod);
    }
    if (!g_b.engMod || !g_b.create || !g_b.processGeometry ||
        !g_b.requestGeometry || !g_b.getActiveGeometry || !g_b.destroy ||
        !engAbiFn || engAbi != vmcore::kEngineAbiExpected) {
        if (engAbiFn && engAbi != vmcore::kEngineAbiExpected)
            snprintf(g_b.note, sizeof(g_b.note),
                     "engine-abi-mismatch: bridge=%u engine=%u",
                     vmcore::kEngineAbiExpected, engAbi);
        else
            snprintf(g_b.note, sizeof(g_b.note), "engine-load-failed");
        DestroyEngine();
        g_b.startRc = -5;
        return -5;
    }

    // 3)-8) 在 STA 控制线程上执行（r57 P0，见 asioctl 定罪注释）。
    // 引擎 DLL 已在调用线程预加载完毕，loader lock 序不变；本 lambda
    // 同步执行（Run 有界等待，WIN-59），引用捕获的局部量在等待期间均存活。
    const int rc = asioctl::Run([&, buf_size, out_pair, channels]() -> int {
        // 3) 打开驱动（loadAsioDriver + ASIOInit）
        //    sysRef 传 GetConsoleWindow()：与 asio_tone 一致。FL Studio ASIO
        //    （ilwasapi2asio，WASAPI 包装驱动）实测对 sysRef=nullptr 敏感——
        //    会给宿主进程派发终止（2026-10-15 矩阵实验定罪；VM 驱动两种都正常）。
        //    GUI 宿主（APP isolate）无控制台窗口时退化为 nullptr，由 P3 传入
        //    主窗口句柄（AsioHost::open 已支持任意 sysRef）。
        std::string why;
        if (!g_b.host.open(chosen->name.c_str(), (void*)GetConsoleWindow(), why)) {
            snprintf(g_b.note, sizeof(g_b.note), "open-failed: %.108s", why.c_str());
            DestroyEngine();
            g_b.startRc = -2;
            return -2;
        }

        // 4) 能力查询（status 面 + 引擎创建参数）
        auraasio::DriverCaps caps;
        if (!g_b.host.query_caps(caps)) {
            snprintf(g_b.note, sizeof(g_b.note), "caps-failed");
            DestroyEngine();
            g_b.host.close();
            g_b.startRc = -3;
            return -3;
        }
        g_b.inCh = caps.inChannels;
        g_b.outCh = caps.outChannels;
        g_b.inLat = caps.inLatency;
        g_b.outLat = caps.outLatency;
        g_b.sr = caps.sampleRate;
        // io 声道数（B2c）：请求值非 {2,4,6,8} 归 2；再按驱动能力向下取档
        //（inCh/outCh/out_pair 余量）。取不到请求档即自动降级（保音频不断）。
        long nCh = (channels == 4 || channels == 6 || channels == 8) ? channels : 2;
        {
            const long ob = out_pair < 0 ? 0 : out_pair;
            long avail = 2;
            const long cand[4] = { 8, 6, 4, 2 };
            for (int i = 0; i < 4; ++i) {
                if (cand[i] <= nCh && cand[i] <= caps.inChannels &&
                    ob + cand[i] <= caps.outChannels) {
                    avail = cand[i];
                    break;
                }
            }
            if (avail != nCh) {
                snprintf(g_b.note, sizeof(g_b.note), "ioCh %ld->%ld (driver caps)", nCh, avail);
            }
            nCh = avail;
        }
        g_b.ioCh = (int)nCh;
        // 预计缓冲大小（与 create_stereo_io 同规则；创建后若驱动回值不同则重建引擎）
        g_b.nbs = (buf_size > 0) ? buf_size : caps.prefBuf;

        // 5) 创建引擎句柄（纯分配，无 LoadLibrary，可安全位于 open 之后）
        g_b.engine = g_b.create((float)g_b.sr, (int)g_b.nbs);
        if (!g_b.engine) {
            snprintf(g_b.note, sizeof(g_b.note), "engine-create-failed");
            DestroyEngine();
            g_b.host.close();
            g_b.startRc = -6;
            return -6;
        }
        ApplyHrtfToEngine(g_b.engine);

        // 6) 创建 nCh 声道输入（ch0..nCh-1）+ 输出（out_pair..out_pair+nCh-1）缓冲
        if (!g_b.host.create_io(nCh, buf_size, out_pair, why)) {
            snprintf(g_b.note, sizeof(g_b.note), "buffers-failed: %.108s", why.c_str());
            DestroyEngine();
            g_b.host.close();
            g_b.startRc = -4;
            return -4;
        }
        g_b.outPair = out_pair < 0 ? 0 : out_pair;
        // 全面复审 S4（ASIO-7）：请求缓冲尺寸被驱动范围/粒度协商钳制
        // 时在 note 如实呈现（与 ioCh 协商注同口径）。
        if (g_b.host.buf_clamped_from() > 0) {
            snprintf(g_b.note, sizeof(g_b.note), "bufSize %ld->%ld (driver granularity)",
                     g_b.host.buf_clamped_from(), g_b.host.buffer_size());
        }
        // 驱动回值缓冲大小与预估不符（granularity 取整等）：按实际值重建引擎句柄
        if (g_b.engine && g_b.host.buffer_size() != g_b.nbs) {
            if (g_b.destroy) g_b.destroy(g_b.engine);
            g_b.nbs = g_b.host.buffer_size();
            g_b.engine = g_b.create((float)g_b.sr, (int)g_b.nbs);
            if (!g_b.engine) {
                snprintf(g_b.note, sizeof(g_b.note), "engine-recreate-failed");
                DestroyEngine();
                g_b.host.close();
                g_b.startRc = -6;
                return -6;
            }
            ApplyHrtfToEngine(g_b.engine);
        }

        if (!SeedBridgeGeometry()) {
            snprintf(g_b.note, sizeof(g_b.note), "engine-geometry-snapshot-failed");
            DestroyEngine();
            g_b.host.close();
            g_b.startRc = -6;
            return -6;
        }

        // 7) 挂 sink（必须在 start 前；RT 启动后不再更改指针）
        // P3：采样率/缓冲已定稿，配置静音门控（AURADSP_GATE=0 时禁用）。
        g_b.gate.Configure((long long)(g_b.sr > 0.0 ? g_b.sr : 48000.0));
        if (!AllocateEngineScratch((int)g_b.nbs)) {
            snprintf(g_b.note, sizeof(g_b.note), "engine-scratch-failed");
            DestroyEngine();
            g_b.host.close();
            g_b.startRc = -6;
            return -6;
        }
        g_b.host.set_process_sink(&BridgeSink, &g_b);

        // 8) 预下发参数 + 启动。几何只经完整 request/expected 路径；ioCh
        // 是宿主缓冲事实，参数镜像中的旧 channels.count 不得覆盖它。
        ApplyParamsString(params_json, (int)nCh);
        if (!g_b.host.start()) {
            snprintf(g_b.note, sizeof(g_b.note), "asio-start-failed");
            DestroyEngine();
            g_b.host.close();
            g_b.startRc = -7;
            return -7;
        }
        g_b.startRc = 0;
        InterlockedExchange(&g_b.running, 1);
        return 0;
    });
    if (rc == asioctl::kJobTimeout) {
        snprintf(g_b.note, sizeof(g_b.note), "control-timeout");
        g_b.startRc = rc;
    }
    return rc;
}

int asio_start(const char* driver_name, const char* engine_dll,
               const char* params_json, long buf_size, long out_pair) {
    // 兼容入口：默认立体声（既有调用方零改动；多声道走 asio_start_ex）。
    return asio_start_ex(driver_name, engine_dll, params_json, buf_size, out_pair, 2);
}

int asio_stop() {
    std::lock_guard<std::recursive_mutex> hostLife(g_asioHostMutex);
    const int rc = asioctl::Run([]() -> int {
        const bool wasRunning =
            InterlockedCompareExchange(&g_b.running, 0, 0) != 0;
        // 幂等：未运行且无待清理会话。RV27-B-02：pluginCleanupPending
        // 时 running 已为 0，但 host/引擎仍待回收，必须继续走清理
        // （start 重试 stop 与 Dart 再次 stop 都靠这条）。
        if (!wasRunning && !g_b.pluginCleanupPending) return 0;
        if (wasRunning) {
            InterlockedExchange(&g_b.running, 0);
            // RV27-B-02：会话代际递增，排队等插件锁的旧操作锁后被拒。
            g_pluginSessionGen.fetch_add(1, std::memory_order_acq_rel);
            // 停止时序（防 RT 踩已释放引擎，同 05）：stop → 等在途回调 → dispose/exit
            g_b.host.stop();
        }
        const bool drained = FreeTestFile();
        if (!drained) {
            // WIN-03：RT 仍卡在 BridgeSink→processGeometry，此时 close()/
            // DestroyEngine() 会释放 scratch/DLL，回调返回即踩已释放内存。
            // 整会话 quarantine：不 close、不销毁引擎、不释放驱动对象，
            // 全部句柄故意保留（可控泄漏）；标记会话不可复用，下次 start
            // 据此整会话重建（丢弃旧句柄而非复用）。插件线程若同时在途，
            // start 的插件锁 try_lock 会挡住 abandon 直到其退出。
            g_b.quarantined = true;
            g_b.pluginCleanupPending = false;
            snprintf(g_b.note, sizeof(g_b.note),
                     "stop quarantined: RT drain timeout, session not reusable");
            return 0;
        }
        // APP1-70 + RV27-B-02：插件卸载 teardown 可能长期持锁；音频已
        // 停，锁被占即置 pluginCleanupPending 返回失败（瞬态，可重试
        // stop；对齐 VAIO/VM H4），不再升级为 abandon quarantine——
        // 旧插件线程与新会话共享 g_pluginMirror/g_pluginFns 会污染。
        std::unique_lock<std::mutex> pluginLock(g_pluginControlMutex,
                                                std::try_to_lock);
        if (!pluginLock.owns_lock()) {
            g_b.pluginCleanupPending = true;
            snprintf(g_b.note, sizeof(g_b.note),
                     "stop quarantined: plugin control busy");
            return -1;
        }
        g_b.pluginCleanupPending = false;
        g_b.host.close();
        // 显式释放驱动 COM 对象（SDK 单例 asioDrivers 仍在，下次 start 的
        // loadDriver 会自行 removeCurrentDriver；此处主动释放避免跨会话占着驱动）。
        auraasio::release_active_driver();
        DestroyEngine();
        return 0;
    });
    if (rc == asioctl::kJobTimeout) {
        snprintf(g_b.note, sizeof(g_b.note), "control-timeout");
    }
    return rc;
}

// ---------------------------------------------------------------------------
// S3 最小遥测转读：虚拟 ASIO 驱动（DAW 进程内实例）发布的
// Local\AuraDSP_AsioDriverTelemetry 块 → asiostatus 的 daw* 字段。
// 活跃判定：块有效且 running=1，且 heartbeat 在最近数次 status
// 轮询内推进过（status 约 1Hz；容忍 3 次未推进防抖）。块缺失/
// 无效时 dawSeen=0，App 回落旧口径。
// ---------------------------------------------------------------------------
struct DawTelemetryView {
    bool seen = false;
    bool active = false;
    uint64_t frames = 0;
    float peakIn = 0.0f;
    float peakOut = 0.0f;
    uint32_t sr = 0;
    uint32_t ch = 0;
    uint32_t sinkBits = 0;
    uint32_t sinkRate = 0;
    bool sinkConfigured = false;
    char sinkEndpointUtf8[512] = {0};
};

static const AsioDriverTelemetryBlock* DawTelemetryMap() {
    static HANDLE hMap = nullptr;
    static const AsioDriverTelemetryBlock* view = nullptr;
    if (view) {
        if (view->magic == ASIO_DRIVER_TELEMETRY_MAGIC) return view;
        // 块内容失效（写者退出后内存被回收/重建）：拆掉重开。
        UnmapViewOfFile(view);
        view = nullptr;
        CloseHandle(hMap);
        hMap = nullptr;
    }
    hMap = OpenFileMappingW(FILE_MAP_READ, FALSE, ASIO_DRIVER_TELEMETRY_NAME);
    if (!hMap) return nullptr;
    view = (const AsioDriverTelemetryBlock*)MapViewOfFile(
        hMap, FILE_MAP_READ, 0, 0, sizeof(AsioDriverTelemetryBlock));
    if (!view) {
        CloseHandle(hMap);
        hMap = nullptr;
        return nullptr;
    }
    if (view->magic != ASIO_DRIVER_TELEMETRY_MAGIC ||
        view->version < 1 || view->version > ASIO_DRIVER_TELEMETRY_VERSION) {
        UnmapViewOfFile(view);
        view = nullptr;
        CloseHandle(hMap);
        hMap = nullptr;
        return nullptr;
    }
    return view;
}

static DawTelemetryView ReadDawTelemetry() {
    DawTelemetryView v;
    static long lastHeartbeat = 0;
    static int stalePolls = 0;
    const AsioDriverTelemetryBlock* b = DawTelemetryMap();
    if (!b) {
        stalePolls = 0;
        lastHeartbeat = 0;
        return v;
    }
    v.seen = true;
    v.frames = b->processedFrames;
    // WIN-53：共享块可被抢占/陈旧——峰值非有限值不得进 status JSON。
    auto finiteOr0 = [](double x) { return (x == x && x < 1e30 && x > -1e30) ? x : 0.0; };
    v.peakIn = finiteOr0(b->peakIn);
    v.peakOut = finiteOr0(b->peakOut);
    v.sr = b->sampleRate;
    v.ch = b->channels;
    v.sinkBits = b->sinkBits;
    v.sinkRate = b->sinkRate;
    v.sinkConfigured = b->sinkUsedConfigured != 0;
    char esc[512] = {0};
    // WIN-53：端点串按定长拷贝并强制终止，不假设块内有 NUL。
    wchar_t epId[96] = {0};
    memcpy(epId, b->sinkEndpointId, sizeof(epId) - sizeof(wchar_t));
    WideCharToMultiByte(CP_UTF8, 0, epId, -1, esc, sizeof(esc),
                        nullptr, nullptr);
    EscapeJsonA(esc, v.sinkEndpointUtf8, sizeof(v.sinkEndpointUtf8));
    const long hb = b->heartbeat;
    if (b->running == 1) {
        if (hb != lastHeartbeat) {
            lastHeartbeat = hb;
            stalePolls = 0;
        } else {
            ++stalePolls;
        }
        v.active = stalePolls <= 3;
    } else {
        lastHeartbeat = hb;
        stalePolls = 0;
    }
    return v;
}

int asio_status(char* out, int cap) {
    if (!out || cap <= 0) return -1;
    uint64_t maxCbTicks = 0;
    uint64_t sw = 0;
    float peakIn = 0.0f;
    float peakOut = 0.0f;
    bool resetPending = false;
    bool latenciesChanged = false;
    AsioStatusSnap snap;
    LARGE_INTEGER qpf = {};
    LARGE_INTEGER qnow = {};
    QueryPerformanceFrequency(&qpf);
    QueryPerformanceCounter(&qnow);
    const uint64_t nowQ = (uint64_t)qnow.QuadPart;
    {
        std::unique_lock<std::recursive_mutex> hostLock(g_asioHostMutex, std::try_to_lock);
        if (hostLock.owns_lock()) {
            maxCbTicks = g_b.host.max_cb_ticks();
            sw = g_b.host.switch_count();
            peakIn = g_b.host.peak_in();
            peakOut = g_b.host.peak_out();
            resetPending = g_b.host.reset_pending();
            latenciesChanged = g_b.host.latencies_changed();
            g_asioSnapMaxCbTicks.store(maxCbTicks, std::memory_order_relaxed);
            g_asioSnapSwitches.store(sw, std::memory_order_relaxed);
            g_asioSnapPeakIn.store(peakIn, std::memory_order_relaxed);
            g_asioSnapPeakOut.store(peakOut, std::memory_order_relaxed);
            g_asioSnapResetPending.store(resetPending, std::memory_order_relaxed);
            g_asioSnapLatenciesChanged.store(latenciesChanged, std::memory_order_relaxed);
            // Phase 4 掉线检测（控制面）：两次 status 间的 switches 增量
            // 低于期望的 80%（且期望增量足够大，排除短窗口抖动）记一次
            // 欠载。RT 侧只写 QPC，判定全部在这里——误差容忍最后一次
            // status 之后的半帧。RV27-B-08：统计推进在 host 锁内，
            // 与 ResetSession 串行。
            if (InterlockedCompareExchange(&g_b.running, 0, 0) &&
                g_b.lastStatusQpc != 0 && qpf.QuadPart > 0 &&
                g_b.sr > 0.0 && g_b.nbs > 0 && sw >= g_b.lastStatusSwitches) {
                const double elapsedSec =
                    (double)(nowQ - g_b.lastStatusQpc) / (double)qpf.QuadPart;
                const double expect = elapsedSec * g_b.sr / (double)g_b.nbs;
                const double actual = (double)(sw - g_b.lastStatusSwitches);
                if (expect > 4.0 && actual < expect * 0.8) ++g_b.dropouts;
            }
            g_b.lastStatusQpc = nowQ;
            g_b.lastStatusSwitches = sw;
            snap.enginePath = g_b.enginePath;
            snap.driverUtf8 = g_b.driverUtf8;
            snap.note = g_b.note;
            snap.sr = g_b.sr;
            snap.nbs = g_b.nbs;
            snap.outPair = g_b.outPair;
            snap.ioCh = g_b.ioCh;
            snap.inCh = g_b.inCh;
            snap.outCh = g_b.outCh;
            snap.inLat = g_b.inLat;
            snap.outLat = g_b.outLat;
            snap.startRc = g_b.startRc;
            snap.paramsApplied = g_b.paramsApplied;
            snap.paramsFailed = g_b.paramsFailed;
            snap.dropouts = g_b.dropouts;
            snap.engineOk = g_b.engine && g_b.processGeometry;
            std::lock_guard<std::mutex> snapLock(g_asioStatusSnapMutex);
            g_asioStatusSnap = snap;
        } else {
            maxCbTicks = g_asioSnapMaxCbTicks.load(std::memory_order_relaxed);
            sw = g_asioSnapSwitches.load(std::memory_order_relaxed);
            peakIn = g_asioSnapPeakIn.load(std::memory_order_relaxed);
            peakOut = g_asioSnapPeakOut.load(std::memory_order_relaxed);
            resetPending = g_asioSnapResetPending.load(std::memory_order_relaxed);
            latenciesChanged = g_asioSnapLatenciesChanged.load(std::memory_order_relaxed);
            std::lock_guard<std::mutex> snapLock(g_asioStatusSnapMutex);
            snap = g_asioStatusSnap;
        }
    }
    double cbUs = 0;
    if (qpf.QuadPart > 0)
        cbUs = (double)maxCbTicks * 1000000.0 / (double)qpf.QuadPart;
    char eng[512] = {0};
    PathForJson(snap.enginePath, eng, sizeof(eng));
    char drvEsc[512] = {0};
    EscapeJsonA(snap.driverUtf8, drvEsc, sizeof(drvEsc));
    char noteEsc[512] = {0};
    EscapeJsonA(snap.note, noteEsc, sizeof(noteEsc));
    const DawTelemetryView daw = ReadDawTelemetry();
    const int n = snprintf(
        out, (size_t)cap,
        "{\"running\":%s,\"switches\":%llu,\"sr\":%.1f,\"nbs\":%ld,"
        "\"driver\":\"%s\",\"outPair\":%ld,\"ioCh\":%d,"
        "\"inCh\":%ld,\"outCh\":%ld,\"inLatency\":%ld,\"outLatency\":%ld,"
        "\"peakIn\":%.6f,\"peakOut\":%.6f,\"maxCbUs\":%.1f,"
        "\"startRc\":%d,\"note\":\"%s\",\"bypass\":%ld,\"testKind\":%ld,"
        "\"paramsApplied\":%d,\"paramsFailed\":%d,"
        "\"resetPending\":%d,\"latenciesChanged\":%d,\"dropouts\":%lu,"
        "\"gated\":%d,\"idleMs\":%lld,"
        "\"engine\":\"%s\",\"engineOk\":%s,"
        "\"dawSeen\":%d,\"dawActive\":%d,\"dawFrames\":%llu,"
        "\"dawPeakIn\":%.6f,\"dawPeakOut\":%.6f,\"dawSr\":%u,\"dawCh\":%u,"
        "\"dawSinkBits\":%u,\"dawSinkRate\":%u,\"dawSinkConfigured\":%d,"
        "\"dawSinkEndpoint\":\"%s\"}",
        InterlockedCompareExchange(&g_b.running, 0, 0) ? "true" : "false",
        (unsigned long long)sw, snap.sr, snap.nbs,
        drvEsc, snap.outPair, snap.ioCh,
        snap.inCh, snap.outCh, snap.inLat, snap.outLat,
        (double)peakIn, (double)peakOut, cbUs,
        snap.startRc, noteEsc,
        (long)InterlockedCompareExchange(&g_b.userBypass, 0, 0),
        (long)InterlockedCompareExchange(&g_b.tc.testKind, 0, 0),
        snap.paramsApplied, snap.paramsFailed,
        resetPending ? 1 : 0,
        latenciesChanged ? 1 : 0,
        snap.dropouts,
        g_b.gate.enabled.load(std::memory_order_relaxed) &&
                g_b.gate.gated.load(std::memory_order_relaxed)
            ? 1
            : 0,
        g_b.gate.IdleMs(),
        eng,
        snap.engineOk ? "true" : "false",
        daw.seen ? 1 : 0, daw.active ? 1 : 0,
        (unsigned long long)daw.frames,
        (double)daw.peakIn, (double)daw.peakOut, daw.sr, daw.ch,
        daw.sinkBits, daw.sinkRate, daw.sinkConfigured ? 1 : 0,
        daw.sinkEndpointUtf8);
    return (n >= 0 && n < cap) ? n : -1;
}

int asio_set_param(const char* id, int isFloat, const void* v4) {
    (void)isFloat;  // 引擎按 id 自身语义取 4 字节；isFloat 仅调用方提示用
    if (!InterlockedCompareExchange(&g_b.running, 0, 0)) return -1;
    if (!id || !v4 || !g_b.setParam || !g_b.engine) return -2;
    if (strcmp(id, "channels.count") == 0 || strcmp(id, "channels.mode") == 0) {
        int32_t value = 0;
        memcpy(&value, v4, sizeof(value));
        const bool ok = strcmp(id, "channels.count") == 0
                            ? RequestBridgeChannels(value)
                            : RequestBridgeMode(value != 0 ? 1 : 0);
        return ok ? 0 : -3;
    }
    const int rc = aura_seh::SetParam(g_b.setParam, g_b.engine, id, v4, 4);
    if (rc < 0) {
        InterlockedExchange(&g_b.engineFault, 1);
        return -3;
    }
    if (rc == 0) return -3;
    // 参数面可能发布新几何代（spatial.output / channels.layout）；刷新宿主
    // requested 代号，下一块才能按新代激活，而不是停在旧 active。
    // L15：几何刷新失败不得把已成功写入引擎的参数判失败。
    (void)RefreshBridgeGeometry();
    return 0;
}

int asio_set_param_str(const char* id, const char* utf8, int bytes) {
    if (!InterlockedCompareExchange(&g_b.running, 0, 0)) return -1;
    // APP1-68：bytes==0（空串）是「清除」而不是坏参数（IR / VDC / ArbMag
    // 的卸载都走空串，引擎当显式清除）。此前按 bytes<=0 回 -2，ASIO 模式
    // 下清除永不生效。负长度与空指针照旧拒绝。
    if (!id || !utf8 || bytes < 0 || bytes > 1024 * 1024) return -2;
    if (!g_b.setParam || !g_b.engine) return -3;
    // 引擎内部拷贝编译，返回后调用方缓冲可释放；失败时引擎保留旧程序。
    const int rc =
        aura_seh::SetParam(g_b.setParam, g_b.engine, id, utf8, (unsigned)bytes);
    if (rc < 0) {
        InterlockedExchange(&g_b.engineFault, 1);
        return -4;
    }
    return rc == 1 ? 0 : -4;
}

int asio_get_param(const char* id, int isFloat, void* out4) {
    (void)isFloat;
    if (!InterlockedCompareExchange(&g_b.running, 0, 0)) return -1;
    if (!id || !out4 || !g_b.getParam || !g_b.engine) return -2;
    const int rc = aura_seh::GetParam(g_b.getParam, g_b.engine, id, out4, 4);
    if (rc < 0) {
        InterlockedExchange(&g_b.engineFault, 1);
        return -3;
    }
    return rc == 1 ? 0 : -3;
}

int asio_get_param_str(const char* id, char* out, int cap) {
    if (!InterlockedCompareExchange(&g_b.running, 0, 0)) return -1;
    if (!id || !out || cap <= 1 || !g_b.getParam || !g_b.engine) return -2;
    out[0] = 0;
    const int rc =
        aura_seh::GetParam(g_b.getParam, g_b.engine, id, out, (unsigned)cap);
    if (rc < 0) {
        InterlockedExchange(&g_b.engineFault, 1);
        return -3;
    }
    if (rc == 0) return -3;
    out[cap - 1] = 0;  // 引擎保证 NUL 结尾，这里再兜一层
    return (int)strlen(out);
}

int asio_viz_read(void* out1600, int count) {
    if (!out1600 || count <= 0) return -1;
    if (!InterlockedCompareExchange(&g_b.running, 0, 0)) return 0;
    if (!g_b.vizRead || !g_b.engine) return 0;
    const int n = aura_seh::VizRead(g_b.vizRead, g_b.engine, out1600, count);
    if (n < 0) {
        InterlockedExchange(&g_b.engineFault, 1);
        return 0;
    }
    if (n > 0) return n;
    // P3 收口：GATED 时不跑 process，引擎 ring 无新帧；补一帧合法静音帧。
    // 旁路/测试注入期间门控不 Tick（gated 可能是旧值），一律不补。
    if (!g_b.gate.enabled || !g_b.gate.gated) return 0;
    if (InterlockedCompareExchange(&g_b.userBypass, 0, 0)) return 0;
    if (InterlockedCompareExchange(&g_b.tc.testKind, 0, 0) != 0) return 0;
    return g_silentViz.Emit(out1600, 0, g_b.ioCh);
}

// 处理后 PCM 读出（Client 形态）：引擎最近 frames 帧处理后立体声
// PCM（L/R 交织），返回实际帧数。线程模型与 viz_read 一致——仅 Dart
// 控制线程调用，不进 RT。GATED/旁路期间引擎无新帧，返回 0 由调用方
// 回落输入快照；绝不补零帧冒充"处理后音频"。
int asio_pcm_read(void* out, int frames) {
    if (!out || frames <= 0) return -1;
    if (!InterlockedCompareExchange(&g_b.running, 0, 0)) return 0;
    if (!g_b.pcmRead || !g_b.engine) return 0;
    const int n =
        aura_seh::PcmRead(g_b.pcmRead, g_b.engine, (float*)out, (uint32_t)frames);
    if (n < 0) {
        InterlockedExchange(&g_b.engineFault, 1);
        return 0;
    }
    return n;
}

// §7-2（P-028）桥 ABI 协商：返回桥编译所依据的引擎 ABI 版本（viz 帧布局代际）。
// Dart/冒烟加载桥后与引擎 auradsp_abi() 比对，不一致即不得解析 viz 帧。
unsigned asio_abi(void) { return vmcore::kEngineAbiExpected; }

int asio_bypass(int on) {
    if (!InterlockedCompareExchange(&g_b.running, 0, 0)) return -1;
    InterlockedExchange(&g_b.userBypass, on ? 1 : 0);
    return 0;
}

int asio_test_start(int kind, const float* pcm, int frames, int ch, int rate) {
    if (!InterlockedCompareExchange(&g_b.running, 0, 0)) return -1;
    if (kind < 1 || kind > 3) return -2;
    // WIN-03 同口径：上一个测试源排空超时（回调卡住超过 3s）时 RT 可能正在
    // 块内按缓存的旧帧数/声道数读 testFile。此时开始新的测试源 = 拿新指针
    // 配旧上界（越界读），旧缓冲也被覆盖而没人释放。不开始，报错。
    if (!FreeTestFile()) return -5;
    if (kind == 3) {
        // 文件 PCM 拷贝（交织 float32）。B2c：支持 1..8 声道源；单声道铺双声道，
        // 多声道按 ch 原样存储（FillTestSignalN 按 io 声道数取用/补零；同 05 语义）。
        if (!pcm || frames <= 0 || rate <= 0) return -3;
        if (ch < 1 || ch > 8) return -3;
        const int storeCh = (ch <= 1) ? 2 : ch;
        float* buf = (float*)malloc(sizeof(float) * (size_t)frames * (size_t)storeCh);
        if (!buf) return -4;
        if (ch <= 1) {
            for (int i = 0; i < frames; ++i) buf[i * 2] = buf[i * 2 + 1] = pcm[i];
        } else {
            memcpy(buf, pcm, sizeof(float) * (size_t)frames * (size_t)storeCh);
        }
        g_b.tc.testFile = buf;
        g_b.tc.testFrames = (uint64_t)frames;
        g_b.tc.testRate = rate;
        g_b.tc.testFileCh = storeCh;
        g_b.tc.testPos = 0;
    }
    g_b.tc.testPhase = 0;
    g_b.tc.testRng = 0x12345678u;
    for (int i = 0; i < 7; ++i) g_b.tc.testPink[i] = 0;
    g_b.tc.sr = (long)g_b.sr;  // FillTestSignal 的音高/重采样基准取驱动采样率
    InterlockedExchange(&g_b.tc.testKind, (LONG)kind);
    // ENG-03：测试源是新流，通知引擎清流级粘滞判定（旧引擎无符号
    // 或无句柄时跳过降级）。
    if (g_b.streamBoundary && g_b.engine) g_b.streamBoundary(g_b.engine);
    return 0;
}

int asio_test_stop() {
    if (!InterlockedCompareExchange(&g_b.running, 0, 0)) return 0;
    FreeTestFile();
    return 0;
}

// ---- 插件槽（单引擎）----
int asio_plugin_slot_load(int slot, const char* path, const char* plugin_id) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    return auraplugin::SlotLoad(g_b.engine, g_pluginFns, g_pluginMirror,
                                slot, path, plugin_id);
}

int asio_plugin_slot_unload(int slot) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    return auraplugin::SlotUnload(g_b.engine, g_pluginFns, g_pluginMirror,
                                  slot);
}

int asio_plugin_slot_set_bypass(int slot, int bypass) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    return auraplugin::SlotSetBypass(g_b.engine, g_pluginFns,
                                     g_pluginMirror, slot, bypass);
}

int asio_plugin_slot_get_bypass(int slot) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    if (!g_b.engine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.getBypass(g_b.engine, slot);
}

unsigned asio_plugin_slot_get_latency(int slot) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    if (!g_b.engine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.getLatency(g_b.engine, slot);
}

int asio_plugin_slot_get_status(int slot, char* out, int cap) {
    PluginSessionGuard guard;  // RV27-B-02
    if (!guard.ok()) {
        if (out && cap > 0) out[0] = 0;
        return 0;
    }
    return auraplugin::SlotGetStatus(g_b.engine, g_pluginFns, slot, out, cap);
}

int asio_plugin_slot_show_editor(int slot, const char* title) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    if (!g_b.engine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.showEditor(g_b.engine, slot, title);
}

int asio_plugin_slot_close_editor(int slot) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    if (!g_b.engine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.closeEditor(g_b.engine, slot);
}

int asio_plugin_slot_is_editor_open(int slot) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    if (!g_b.engine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.isEditorOpen(g_b.engine, slot);
}

int asio_plugin_slot_save_preset(int slot, const char* path) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    if (!g_b.engine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.savePreset(g_b.engine, slot, path);
}

int asio_plugin_slot_load_preset(int slot, const char* path) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    if (!g_b.engine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.loadPreset(g_b.engine, slot, path);
}

int asio_plugin_slot_set_insert_stage(int slot, int stage) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    return auraplugin::SlotSetStage(g_b.engine, g_pluginFns,
                                    g_pluginMirror, slot, stage);
}

int asio_plugin_slot_get_insert_stage(int slot) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 3;
    if (!g_b.engine || !g_pluginFns.Ready()) return 3;
    return g_pluginFns.getStage(g_b.engine, slot);
}

int asio_plugin_slot_set_channels(int slot, int channels) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0;
    return auraplugin::SlotSetChannels(g_b.engine, g_pluginFns,
                                       g_pluginMirror, slot, channels);
}

int asio_plugin_slot_get_channels(int slot) {
    PluginSessionGuard guard;  // RV27-B-02 代际+running 复检
    if (!guard.ok()) return 0xFF;
    return auraplugin::SlotGetChannels(g_b.engine, g_pluginFns, slot);
}

// W-07：桥 HRIR profile 下发/清除（返回生效引擎数 >=0；0=已保存待引擎）。
int asio_hrtf_load(const float* dirs, const float* left, const float* right,
                   int count, int taps, int sample_rate) {
    const int src = g_hrtfStore.Load(dirs, left, right, count, taps, sample_rate);
    if (src < 0) return src;
    if (!g_b.engine || !g_b.hrtfLoad) return 0;
    const int rc = g_hrtfStore.ApplyToEngine(g_b.engine, g_b.hrtfLoad,
                                             g_b.hrtfClear);
    return rc < 0 ? -4 : rc;
}

int asio_hrtf_clear(void) {
    g_hrtfStore.Clear();
    if (!g_b.engine || !g_b.hrtfClear) return 0;
    return g_b.hrtfClear(g_b.engine) == 0 ? 0 : -4;
}

// ---- P5 统一桥契约（ab_*）：旧前缀过渡转发，见 bridge/common/aurabridge.h ----
// ASIO 的驱动名/缓冲档/输出声道对经 config_json 归一（旧 App 仍走 asio_start_ex）。
#include "aurabridge.h"

static int AbStartAdapt(const char* engine_dll, const char* params_json,
                        const char* config_json) {
    char driver[512];
    abcfg::StrInto(config_json, "driver", driver, (int)sizeof(driver), "");
    return asio_start_ex(driver, engine_dll, params_json,
                         abcfg::Long(config_json, "bufSize", 0),
                         abcfg::Long(config_json, "outPair", 0),
                         abcfg::Long(config_json, "channels", 2));
}
#define AB_LEGACY asio
#define AB_CAPS_JSON                        \
    "{\"bridge\":\"asio\",\"busGroups\":1," \
    "\"pluginGroups\":1,\"autoProtect\":false,\"gating\":true," \
    "\"driverList\":true}"
#include "aurabridge_impl.h"
