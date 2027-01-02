// VaioBridge.cpp — AuraVAIO 虚拟声卡模式持久桥实现。
//
// 架构遵循 SPEC-WIN-DRIVER-001：
// - 驱动仅搬运字节与管理时间戳，零 DSP 滤波；所有 21 项 DSP 音效完全由 auradsp_engine.dll 承担。
// - 本桥为用户态桥梁，从内核共享环形缓冲（\\.\AuraVaioControl）映射读出第三方应用发给虚拟声卡的音频流，
//   经 auradsp_process 处理后，输出到 WASAPI 物理音频设备（扬声器/耳机），同时可写回采集流。
// - RT 铁律：音频泵循环内严格零动态内存分配、零内核锁、零文件 I/O。
// - 控制面（detect/start/stop/set_param/status/viz）在 Dart isolate 或控制线程执行。
#include "VaioBridge.h"
#include "VaioSampleConvert.h"
#include "VaioChannelMap.h"

#include <windows.h>
#include <winioctl.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <propsys.h>
#include <propkey.h>
#include <functiondiscoverykeys_devpkey.h>
#include <avrt.h>
#include <setupapi.h>
#include <cfgmgr32.h>

#include <atomic>
#include <cmath>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#include "PluginBridge.h"
#include "VizSilence.h"
#include "JsonEscape.h"
#include "../../common/AuraVaioIpc.h"
#include "../../common/HostGeometry.h"
#include "../common/SehEngineGuard.h"
#include "../common/BridgeHrtfStore.h"
#include "../../02_voicemeeter_client/VmPumpCore.h"
#include "vaio_pump_wait.h"

#include "../../common/TextConvert.h"
namespace {

// JSON 路径转义
void PathForJson(const std::wstring& in, char* out, size_t cap) {
    size_t j = 0;
    for (size_t i = 0; i < in.size() && j + 1 < cap; ++i) {
        const wchar_t c = in[i];
        out[j++] = (c == L'\\') ? '/' : (char)c;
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

using auratext::WideToUtf8;  // single impl: windows-drivers/common/TextConvert.h (D3)

bool ContainsCI(const std::string& hay, const std::string& needle) {
    if (needle.empty()) return true;
    for (size_t i = 0; i + needle.size() <= hay.size(); ++i) {
        size_t j = 0;
        for (; j < needle.size(); ++j) {
            char a = hay[i + j], b = needle[j];
            if (a >= 'A' && a <= 'Z') a += 32;
            if (b >= 'A' && b <= 'Z') b += 32;
            if (a != b) break;
        }
        if (j == needle.size()) return true;
    }
    return false;
}

using vmcore::FnEngCreate;
using vmcore::FnEngAbi;
using vmcore::FnEngDestroy;
using vmcore::FnEngGetParam;
using vmcore::FnEngProcessGeometry;
using vmcore::FnEngSetParam;
using vmcore::FnEngVizRead;
using vmcore::FnEngStreamBoundary;
using vmcore::FnEngHrtfLoad;
using vmcore::FnEngHrtfClear;
using vmcore::PumpCtx;

// 参数镜像（应对采样率变化或设备切换后重放）
constexpr int kMirrorMax = 512;
struct MirrorEnt {
    char id[64];
    bool isFloat;
    float f;
    int32_t i;
};

struct MirrorStrEnt {
    char id[64];
    std::string val;
};

MirrorEnt g_mirror[kMirrorMax];
int g_mirrorN = 0;
std::vector<MirrorStrEnt> g_strMirror;
CRITICAL_SECTION g_mirrorCs;
std::once_flag g_mirrorCsOnce;  // WIN-87：懒初始化竞态消除
// 非 RT 控制侧专用：worker 与 Dart 控制调用串行化 engine 请求及发布。
std::mutex g_geometryMutex;
// L18：start/stop 生命周期串行化；status 取证回读用 try_lock 降级，不阻塞。
std::recursive_mutex g_vaioLifecycleMutex;
std::atomic<bool> g_vaioEngineOk{false};
// APP1-70：插件 load/unload 与 stop 互斥；stop try_lock 失败即 quarantine。
std::mutex g_pluginControlMutex;
std::atomic<bool> g_vaioPluginQuarantine{false};

void InitMirrorCs() {
    std::call_once(g_mirrorCsOnce,
                   [] { InitializeCriticalSection(&g_mirrorCs); });
}

void MirrorSet(const char* id, bool isFloat, const void* v4) {
    if (!id || !v4 || strlen(id) >= sizeof(MirrorEnt::id)) return;
    InitMirrorCs();
    EnterCriticalSection(&g_mirrorCs);
    for (int i = 0; i < g_mirrorN; ++i) {
        if (strcmp(g_mirror[i].id, id) == 0) {
            g_mirror[i].isFloat = isFloat;
            if (isFloat) g_mirror[i].f = *(const float*)v4;
            else g_mirror[i].i = *(const int32_t*)v4;
            LeaveCriticalSection(&g_mirrorCs);
            return;
        }
    }
    if (g_mirrorN < kMirrorMax) {
        MirrorEnt* e = &g_mirror[g_mirrorN++];
        strncpy_s(e->id, id, sizeof(e->id) - 1);
        e->isFloat = isFloat;
        if (isFloat) e->f = *(const float*)v4;
        else e->i = *(const int32_t*)v4;
    }
    LeaveCriticalSection(&g_mirrorCs);
}

void MirrorSetStr(const char* id, const char* utf8, int bytes) {
    if (!id || !utf8 || bytes < 0 || strlen(id) >= sizeof(MirrorStrEnt::id))
        return;
    InitMirrorCs();
    EnterCriticalSection(&g_mirrorCs);
    for (auto& e : g_strMirror) {
        if (strcmp(e.id, id) == 0) {
            e.val.assign(utf8, (size_t)bytes);
            LeaveCriticalSection(&g_mirrorCs);
            return;
        }
    }
    if (g_strMirror.size() >= 64) {  // WIN-87 字符串镜像上限
        LeaveCriticalSection(&g_mirrorCs);
        return;
    }
    MirrorStrEnt ent;
    strncpy_s(ent.id, id, sizeof(ent.id) - 1);
    ent.val.assign(utf8, (size_t)bytes);
    g_strMirror.push_back(std::move(ent));
    LeaveCriticalSection(&g_mirrorCs);
}

// 桥控制器单例结构
struct VaioBridgeCtl {
    // 驱动控制设备与共享环
    HANDLE hControlDev = INVALID_HANDLE_VALUE;
    PVOID pMappedRing = nullptr;
    volatile PAURA_VAIO_SHARED_HEADER pRingHeader = nullptr;
    BYTE* pRingPayload = nullptr;
    ULONG ringDataSize = 0;
    /* [五域 T16] 环宽在泵线程写、控制面/状态读：改原子消除跨线程非原子读
       （x86 上不会撕裂，属形式修正；与 chanMode 同批）。 */
    std::atomic<ULONG> ringChannels{2};
    std::atomic<ULONG> ringSampleRate{48000};  // RV27-B-08 泵写/status 读
    ULONG ringBlockAlign = 8;
    std::atomic<ULONG> ringBits{32};  // RV27-B-08
    // 格式升级一期：格式类别与有效位深（0 = 旧驱动未给，转换层推断）。
    ULONG ringFmtKind = 0;
    ULONG ringValidBits = 0;
    // WIN-20（2026-12-28）：环数据 Windows dwChannelMask（规范化后；
    // 0 = 旧驱动未给，按宽度取规范掩码）。泵据此把 Windows 位序环
    // 输入转成引擎规范序，status 输出供取证。
    std::atomic<ULONG> ringChannelMask{0};
    // 共享头几何旁观值（第四轮项 3 取证）：工作几何改以 MAP 应答
    // 的内核真值为准（DRV-03 口径），头字段仅留档对照——status
    // 同时输出两份，噪声复现时一招分辨几何来源分歧。
    std::atomic<ULONG> hdrChannels{0};  // RV27-B-08
    std::atomic<ULONG> hdrSampleRate{0};  // RV27-B-08
    std::atomic<ULONG> hdrBits{0};  // RV27-B-08
    ULONG hdrFmtKind = 0;
    ULONG hdrValidBits = 0;
    std::atomic<ULONG> hdrChannelMask{0};

    // 第五轮 S4 白噪取证：每次 start 采集一次——起始写计数/消费
    // 指针/环几何 + 首个真实数据块的原始字节与双口径统计（正位
    // 转换 vs 错位一字节重释）。status 以 forensics 对象输出，
    // isolate 首见即落日志：正位统计干净而错位统计呈音乐形态 =
    // 读游标错位定罪；两口径皆噪 = 环内容本身已噪（源侧）。
    // RV27-B-08 残余：泵写/status 读的 forensics 字段全部原子化；
    // fxDone 用 release/acquire 发布首块快照，status 只读原子快照。
    std::atomic<ULONGLONG> fxTw0{0};       // start 时 TotalBytesWritten
    std::atomic<ULONGLONG> fxCur0{0};      // 泵初始消费指针
    std::atomic<ULONG> fxDataSize{0};
    std::atomic<ULONG> fxBlockAlign{0};
    std::atomic<ULONG> fxBits{0};
    std::atomic<ULONG> fxRate{0};
    std::atomic<ULONG> fxCh{0};            // 首块采样到的几何
    std::atomic<char> fxRawHex[33];        // 首块前 16 原始字节（hex）
    std::atomic<double> fxPeak{0};
    std::atomic<double> fxMeanAbs{0};      // 正位转换统计
    std::atomic<double> fxPeakShift{-1};
    std::atomic<double> fxMeanAbsShift{-1}; // 错位统计（仅 PCM16）
    std::atomic<LONG> fxDone{0};           // 0 未采集 1 已采集（泵写、status 读）

    // 第三十九轮取证：引擎入/出逐声道峰值保持（start 清零，泵在
    // 引擎路径逐块累积，status 读）。与 status 侧 fnGetParam 回读
    // 的 engFill/engMode/engCount 同行输出，一次判清「喂给引擎的
    // 数据已填」与「引擎在填」——矩阵下混填充门控差异定位用。
    std::atomic<double> fxChInPk[8]{};
    std::atomic<double> fxChOutPk[8]{};

    // 第七轮 S3：格式切换重同步计数（帧长相关几何变化时泵把消费
    // 游标重对齐到最新写入位置、弃旧格式尾巴；status 恒输出，
    // 切歌白噪声复现时凭它判「重同步是否发生过」）。
    volatile LONG fmtResyncs = 0;

    // C2 驱动审计（2026-11-18）：消费游标的两处静默钳制改可观测。
    //   cursorResets  —— TotalBytesWritten 回退（内核重置/驱动重启）
    //                    时把游标跟进到当前写入位置；
    //   overrunDrops  —— 落后超过一整圈时强制跟进到最新一圈头部
    //                    （丢弃一整圈旧数据）。
    // 两者都会丢音频字节，旧实现无任何痕迹；status 恒输出，出现
    // 跳音/丢音时可判「是否发生过跟进、发生了几次」。
    volatile LONG cursorResets = 0;
    volatile LONG overrunDrops = 0;

    // 第八轮项 3：相位锚校正计数与最近观测相位偏差（字节）。泵
    // 读环的物理偏移改以驱动自报 WriteOffset 为锚（见泵内注）；
    // 每当一致对算出的 skew 变化且非零，phaseResyncs++ 并更新
    // phaseSkew——开关随缘白噪声复现时凭它判「相位偏差是否存在
    // 且已被锚定校正」。
    volatile LONG phaseResyncs = 0;
    volatile LONG phaseSkew = 0;

    // 白噪声专项 S3b（2026-11-12）：PCM16 环帧相位自愈。驱动侧
    // 帧量化（S3a）是根治；此处为桥侧防御纵深，覆盖旧驱动：环
    // 字节流被旋转出帧格奇数个字节时，每块按双候选成帧的平滑
    // 度投票，连续 3 块决定性胜出即把读偏移 +1 字节换相位，使
    // 毒性字节序错位在约 30 ms 内自愈。ringPhaseShift/phaseVote
    // 仅泵线程读写；phaseFlips 经 Interlocked 递增供 status 读。
    int ringPhaseShift = 0;  // 0/1：当前附加的读相位（字节）
    int phaseVote = 0;       // 换相位连续投票计数
    volatile LONG phaseFlips = 0;  // 已执行换相位次数（status 输出）

    // 驱动版本缓存（start 时经同一控制句柄查一次）：detect 在桥
    // 运行期不得再开控制设备（第六轮项 1 定罪，见 vaio_detect），
    // 其版本/状态输出改由本缓存与环几何合成。
    ULONG drvVerMajor = 0, drvVerMinor = 0, drvVerBuild = 0;
    ULONG drvKmdfMajor = 0, drvKmdfMinor = 0, drvTrack = 0;

    // 引擎 (auradsp_engine.dll)
    HMODULE hEngineMod = nullptr;
    FnEngCreate fnCreate = nullptr;
    FnEngProcessGeometry fnProcessGeometry = nullptr;
    auradsp_status (*fnRequestGeometry)(void*, int32_t, int32_t,
                                        uint64_t*) = nullptr;
    auradsp_status (*fnGetActiveGeometry)(void*, auradsp_geometry*) = nullptr;
    FnEngDestroy fnDestroy = nullptr;
    FnEngSetParam fnSetParam = nullptr;
    FnEngGetParam fnGetParam = nullptr;
    FnEngVizRead fnVizRead = nullptr;
    FnEngStreamBoundary fnStreamBoundary = nullptr;  // ENG-03 可选导出
    FnEngHrtfLoad fnHrtfLoad = nullptr;  // W-07 可选导出
    FnEngHrtfClear fnHrtfClear = nullptr;
    void* pEngine = nullptr;
    std::wstring enginePath;

    // WASAPI 物理输出
    IMMDeviceEnumerator* pEnum = nullptr;
    IMMDevice* pOutDevice = nullptr;
    IAudioClient* pAudioClient = nullptr;
    IAudioRenderClient* pRenderClient = nullptr;
    /* D3：WASAPI 周期事件（EVENTCALLBACK）。播放引擎每消费完一个周期置位，
     * 泵线程按事件唤醒——不再靠 Sleep 猜节拍。 */
    HANDLE hAudioEvent = nullptr;
    WAVEFORMATEX* pMixFormat = nullptr;
    std::string outEndpointName;
    // WIN-41（2026-12-28）：请求的端点子串、是否发生回落与原因。
    std::string requestedEndpoint;
    std::string fallbackReason;
    bool endpointFallback = false;
    UINT32 wasapiBufferFrames = 0;
    std::atomic<UINT32> wasapiChannels{2};  // RV27-B-08
    // WIN-42：COM 初始化结果配平——DestroyWasapi 只在本次 start 的
    // CoInitializeEx 成功时 CoUninitialize，失败（RPC_E_CHANGED_MODE
    // 等）不得乱减宿主计数。E_FAIL = 本轮未初始化。
    HRESULT comInitHr = E_FAIL;
    std::atomic<UINT32> wasapiSampleRate{48000};  // RV27-B-08

    // 预分配 RT 临时缓冲 (最大 4096 帧 * 8 声道 float32)
    static constexpr int kMaxFrames = 4096;
    float* scratchIn = nullptr;       // 驱动环直接读入 (frames * ringChannels)
    float* scratchOut = nullptr;      // 写入 WASAPI (frames * wasapiChannels，规范序)
    float* scratchOutDev = nullptr;   // 物理端点掩码序写出暂存（同 scratchOut 容量）
    float* scratchProcIn = nullptr;   // 喂入 auradsp_process (frames * engineChannels)
    float* scratchProcOut = nullptr;  // 从 auradsp_process 产出 (frames * engineChannels)
    float* scratchRing = nullptr;     // 环字节归一后的 float 帧 (重采样源)
    BYTE* scratchRaw = nullptr;       // 环原始字节暂存 (frames * ringBlockAlign)

    // WASAPI 混音格式分类（start 时按 GetMixFormat 定稿，泵写侧据此转换）
    bool wasapiIsFloat = true;        // true = IEEE float32 直通
    ULONG wasapiBits = 32;            // PCM 时为 16/32

    // 本地监听（2026-11-23 B 案；r65 2×2 §五口径收敛）：start
    // 配置 monitor_mirror 决定。2×2 起语义收敛为「VAIO 输出时的
    // WASAPI 镜像开关」——VAIO 进 + WASAPI 出格主路恒发声（本桥
    // 内的主路静音门控退役）；VAIO 出格决定镜像客户端是否存在。
    bool monitorEnabled = true;            // start 配置：镜像开/关

    // 2×2 输出轴（r65 S2）：outputVaio 时处理后音频写驱动处理
    // 后环（S1）供 VAIO 麦克风端点交付，共享头 CaptureSource=2；
    // WASAPI 客户端仅作镜像（monitorEnabled 决定其存在），关镜
    // 像时不建物理端点、泵按环时钟自驱。
    bool outputVaio = false;               // start 配置：输出轴 = VAIO
    void* pProcMapped = nullptr;           // 处理后环用户映射
    PAURA_VAIO_SHARED_HEADER pProcHeader = nullptr;
    BYTE* pProcPayload = nullptr;
    ULONG procDataSize = 0;
    ULONG procBlockAlign = 0;
    ULONGLONG procBytesWritten = 0;        // 泵内生产计数（字节）
    double procPhase = 0.0;                // 处理后环重采样跨块相位
    float* scratchProcRate = nullptr;      // 处理后环重采样暂存（引擎宽）
    float* scratchProcRing = nullptr;      // 处理后环交织暂存（环宽）
    BYTE* scratchProcRaw = nullptr;        // 处理后环原始字节暂存

    // 声道协商与多声道重映射状态
    int32_t engineChannels = 2;   // 引擎当前实际运行声道数 (2, 4, 6, 8)
    std::atomic<int32_t> countMode{0};  // 0=自动跟随环，1=手动锁定
    int32_t manualChannels = 2;   // 手动模式下用户指定的声道数 (2, 4, 6, 8)
    std::atomic<int32_t> chanMode{0};   // active 块几何模式；RT 只在代匹配后发布
    aurahost::GeometryState requestedGeometry;
    aurahost::GeometryIntentQueue geometryIntents;

    // 运行态与 RT 统计
    HANDLE hPumpThread = nullptr;
    HANDLE hGeometryThread = nullptr;
    HANDLE hGeometryStop = nullptr;
    volatile LONG running = 0;
    /* [五域 T16] 启动窗口占位：running=1 之前并发的第二次 start / 参数
       下发都要能看见「正在启动」，不能按停止态处理。 */
    volatile LONG starting = 0;
    volatile LONG stopEvent = 0;
    volatile LONG userBypass = 0;
    // WIN-04：引擎调用 SEH 异常闩锁；置位后泵转直通、控制面不再进引擎。
    volatile LONG engineFault = 0;

    // P3 静音门控（单组语义：整个环块一组）。start 时按物理输出采样率配置。
    aurabridge::SilenceGate gate;

    std::atomic<uint64_t> totalPumpedFrames{0};  // RV27-B-08 泵累加/status 读
    std::atomic<double> peakIn{0.0};  // RV27-B-08
    std::atomic<double> peakOut{0.0};  // RV27-B-08
    std::atomic<double> maxPumpUs{0.0};  // RV27-B-08
    int startRc = -99;
    char note[128] = {};
    int paramsApplied = 0;
    int paramsFailed = 0;

    // 测试注入
    PumpCtx tc;
};

VaioBridgeCtl g_vaio;

// GATED 后引擎不再产 viz 帧；单组静音时补合法静音帧（仅控制线程）。
static aurabridge::SilentVizEmitter g_silentViz;

// 插件槽转发：单引擎（g_vaio.pEngine），Dart 在 start 成功后按会话镜像重放。
auraplugin::Fns g_pluginFns;
auraplugin::Mirror g_pluginMirror;

// RV27-B-08：note 由 start/stop（生命周期锁）与泵线程（错误/重试
// 路径，非逐块热路径）共同写、status 读。此前 status 裸读 char[]
// 与 snprintf 写竞态。统一经 SetVaioNote 持专用 mutex 写，status
// 在同一 mutex 下拷贝。
std::mutex g_vaioNoteMutex;
void SetVaioNote(const char* fmt, ...) {
    std::lock_guard<std::mutex> lock(g_vaioNoteMutex);
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(g_vaio.note, sizeof(g_vaio.note), fmt, ap);
    va_end(ap);
}

// RV27-B-08：L18 快照扩覆盖。生命周期字段（enginePath/
// outEndpointName/startRc/params 计数/wasapiBits）只在 start/stop
// 持 g_vaioLifecycleMutex 时写；status 此前锁外裸读（string 裸读
// 为 UB 级竞态）。现 status try_lock 成功时锁内整表读入并更新
// 缓存，拿不到锁复制缓存，JSON 只读本地快照。泵写字段另行
// 原子化（totalPumpedFrames/peak*/maxPumpUs/ring*/hdr*/wasapi*）。
struct VaioStatusSnap {
    std::wstring enginePath;
    std::string outEndpointName;
    std::string requestedEndpoint;
    std::string fallbackReason;
    bool endpointFallback = false;
    int startRc = -99;
    int paramsApplied = 0;
    int paramsFailed = 0;
    ULONG wasapiBits = 32;
};
std::mutex g_vaioStatusSnapMutex;
VaioStatusSnap g_vaioStatusSnap;

void FreeTestFile() {
    // D2：清 kind 后**确定性**等在途块退出，替代原来的 Sleep(50) 猜测。
    InterlockedExchange(&g_vaio.tc.testKind, 0);
    if (!vmcore::WaitRtDrained(&g_vaio.tc.rtInBlock)) {
        // 极端：3s 内泵线程没退出当前块。此时 free 会踩在途读，整块保留不释放
        // ——与 B3 quarantine 同一哲学：可控泄漏换不可控崩溃。
        return;
    }
    if (g_vaio.tc.testFile) {
        free((void*)g_vaio.tc.testFile);
        g_vaio.tc.testFile = nullptr;
    }
    g_vaio.tc.testFrames = 0;
    g_vaio.tc.testPos = 0;
}

// W-07：用户 HRIR profile 缓存（桥 DLL 进程级）；新引擎创建后自动重放。
static aurabridge::HrtfStore g_hrtfStore;

static void ApplyHrtfToEngine(void* e) {
    if (!e || !g_vaio.fnHrtfLoad) return;
    (void)g_hrtfStore.ApplyToEngine(e, g_vaio.fnHrtfLoad, g_vaio.fnHrtfClear);
}

void DestroyEngine() {
    if (g_vaio.pEngine && g_vaio.fnDestroy &&
        InterlockedCompareExchange(&g_vaio.engineFault, 0, 0) == 0) {
        if (aura_seh::Destroy(g_vaio.fnDestroy, g_vaio.pEngine) < 0) {
            InterlockedExchange(&g_vaio.engineFault, 1);
        }
    }
    g_vaio.pEngine = nullptr;
    InterlockedExchange(&g_vaio.engineFault, 0);
    g_vaioEngineOk.store(false, std::memory_order_release);
    if (g_vaio.hEngineMod) {
        FreeLibrary(g_vaio.hEngineMod);
        g_vaio.hEngineMod = nullptr;
    }
    g_vaio.fnCreate = nullptr;
    g_vaio.fnProcessGeometry = nullptr;
    g_vaio.fnRequestGeometry = nullptr;
    g_vaio.fnGetActiveGeometry = nullptr;
    g_vaio.fnDestroy = nullptr;
    g_vaio.fnSetParam = nullptr;
    g_vaio.fnGetParam = nullptr;
    g_vaio.fnVizRead = nullptr;
    g_vaio.fnStreamBoundary = nullptr;
    g_vaio.fnHrtfLoad = nullptr;
    g_vaio.fnHrtfClear = nullptr;
    g_pluginFns.Resolve(nullptr);
    g_vaio.enginePath.clear();
    g_vaio.requestedGeometry.Reset();
    g_vaio.geometryIntents.Clear();
    // P3：引擎没了门控一并作废（下次 start 会重新 Configure）。
    g_vaio.gate.Reset();
    g_vaio.gate.enabled = false;
}

DWORD WINAPI VaioGeometryWorkerThreadProc(LPVOID);

bool StartGeometryWorker() {
    g_vaio.hGeometryStop = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (!g_vaio.hGeometryStop) {
        SetVaioNote(
                 "create-geometry-stop-failed: %lu", GetLastError());
        return false;
    }
    g_vaio.hGeometryThread = CreateThread(
        nullptr, 0, VaioGeometryWorkerThreadProc, nullptr, 0, nullptr);
    if (!g_vaio.hGeometryThread) {
        SetVaioNote(
                 "create-geometry-worker-failed: %lu", GetLastError());
        CloseHandle(g_vaio.hGeometryStop);
        g_vaio.hGeometryStop = nullptr;
        return false;
    }
    return true;
}

bool StopGeometryWorker() {
    if (g_vaio.hGeometryStop) SetEvent(g_vaio.hGeometryStop);
    if (g_vaio.hGeometryThread) {
        const DWORD waitRc = WaitForSingleObject(g_vaio.hGeometryThread, 2000);
        if (waitRc != WAIT_OBJECT_0) {
            SetVaioNote(
                     "geometry-worker-stop-timeout: teardown deferred");
            return false;
        }
        CloseHandle(g_vaio.hGeometryThread);
        g_vaio.hGeometryThread = nullptr;
    }
    if (g_vaio.hGeometryStop) {
        CloseHandle(g_vaio.hGeometryStop);
        g_vaio.hGeometryStop = nullptr;
    }
    g_vaio.geometryIntents.Clear();
    return true;
}

// WIN-11：声道合法域 1..8（scratch 按 8 声道固定分配）。环/端点
// 声明超界不得采纳为步进——动态快照忽略、启动期诚实失败。
static bool ValidChannelCount(ULONG ch) { return ch >= 1 && ch <= 8; }

void DestroyWasapi() {
    if (g_vaio.pAudioClient) {
        g_vaio.pAudioClient->Stop();
    }
    /* D3：事件句柄随 client 生命周期。调用点都在泵线程 join 之后
     * （vaio_stop → WaitForSingleObject(hPumpThread) → DestroyWasapi），
     * 不存在"关掉别人正在等的句柄"。 */
    if (g_vaio.hAudioEvent) {
        CloseHandle(g_vaio.hAudioEvent);
        g_vaio.hAudioEvent = nullptr;
    }
    if (g_vaio.pRenderClient) {
        g_vaio.pRenderClient->Release();
        g_vaio.pRenderClient = nullptr;
    }
    if (g_vaio.pAudioClient) {
        g_vaio.pAudioClient->Release();
        g_vaio.pAudioClient = nullptr;
    }
    if (g_vaio.pMixFormat) {
        CoTaskMemFree(g_vaio.pMixFormat);
        g_vaio.pMixFormat = nullptr;
    }
    if (g_vaio.pOutDevice) {
        g_vaio.pOutDevice->Release();
        g_vaio.pOutDevice = nullptr;
    }
    if (g_vaio.pEnum) {
        g_vaio.pEnum->Release();
        g_vaio.pEnum = nullptr;
    }
    if (SUCCEEDED(g_vaio.comInitHr)) CoUninitialize();
    g_vaio.comInitHr = E_FAIL;
}

void UnmapAndCloseRing() {
    if (g_vaio.hControlDev != INVALID_HANDLE_VALUE) {
        // 先清录制源/静音标记再拆映射（见 vaio_start 置位处）：
        // CaptureSource 清 0 后驱动录制读端回渲染环回环，桥进程
        // 崩溃由驱动 Cleanup 兜底同清（S1 口径）。
        if (g_vaio.pRingHeader) g_vaio.pRingHeader->CaptureSource = 0;
        if (g_vaio.pRingHeader) g_vaio.pRingHeader->CaptureMuted = 0;
        if (g_vaio.pProcMapped != nullptr) {
            AURA_VAIO_UNMAP_REQUEST unmapReq = {0};
            unmapReq.UserAddress = g_vaio.pProcMapped;
            DWORD bytesRet = 0;
            DeviceIoControl(
                g_vaio.hControlDev,
                IOCTL_AURAVAIO_UNMAP_PROCESSED_RING,
                &unmapReq, sizeof(unmapReq),
                nullptr, 0,
                &bytesRet,
                nullptr
            );
            g_vaio.pProcMapped = nullptr;
            g_vaio.pProcHeader = nullptr;
            g_vaio.pProcPayload = nullptr;
            g_vaio.procDataSize = 0;
            g_vaio.procBlockAlign = 0;
        }
        if (g_vaio.pMappedRing != nullptr) {
            AURA_VAIO_UNMAP_REQUEST unmapReq = {0};
            unmapReq.UserAddress = g_vaio.pMappedRing;
            DWORD bytesRet = 0;
            DeviceIoControl(
                g_vaio.hControlDev,
                IOCTL_AURAVAIO_UNMAP_SHARED_RING,
                &unmapReq, sizeof(unmapReq),
                nullptr, 0,
                &bytesRet,
                nullptr
            );
            g_vaio.pMappedRing = nullptr;
            g_vaio.pRingHeader = nullptr;
            g_vaio.pRingPayload = nullptr;
        }
        CloseHandle(g_vaio.hControlDev);
        g_vaio.hControlDev = INVALID_HANDLE_VALUE;
    }
}

void FreeScratchBuffers() {
    if (g_vaio.scratchIn) {
        free(g_vaio.scratchIn);
        g_vaio.scratchIn = nullptr;
    }
    if (g_vaio.scratchOut) {
        free(g_vaio.scratchOut);
        g_vaio.scratchOut = nullptr;
    }
    if (g_vaio.scratchOutDev) {
        free(g_vaio.scratchOutDev);
        g_vaio.scratchOutDev = nullptr;
    }
    if (g_vaio.scratchProcIn) {
        free(g_vaio.scratchProcIn);
        g_vaio.scratchProcIn = nullptr;
    }
    if (g_vaio.scratchProcOut) {
        free(g_vaio.scratchProcOut);
        g_vaio.scratchProcOut = nullptr;
    }
    if (g_vaio.scratchRing) {
        free(g_vaio.scratchRing);
        g_vaio.scratchRing = nullptr;
    }
    if (g_vaio.scratchRaw) {
        free(g_vaio.scratchRaw);
        g_vaio.scratchRaw = nullptr;
    }
    if (g_vaio.scratchProcRate) {
        free(g_vaio.scratchProcRate);
        g_vaio.scratchProcRate = nullptr;
    }
    if (g_vaio.scratchProcRing) {
        free(g_vaio.scratchProcRing);
        g_vaio.scratchProcRing = nullptr;
    }
    if (g_vaio.scratchProcRaw) {
        free(g_vaio.scratchProcRaw);
        g_vaio.scratchProcRaw = nullptr;
    }
}

bool SetEngineGeometryLocked(int32_t count, int32_t mode) {
    if ((count != 2 && count != 4 && count != 6 && count != 8) ||
        (mode != 0 && mode != 1)) return false;
    aurahost::GeometrySnapshot current{};
    const bool haveCurrent = g_vaio.requestedGeometry.Load(&current);
    if (!g_vaio.pEngine || !g_vaio.fnRequestGeometry) return false;
    uint64_t generation = 0;
    if (g_vaio.fnRequestGeometry(g_vaio.pEngine, count, mode, &generation) !=
            AURADSP_OK ||
        generation == 0) return false;
    if (haveCurrent && current.generation == generation &&
        current.channels == count && current.mode == mode)
        return true;
    return g_vaio.requestedGeometry.Publish({generation, count, mode});
}

// [五域 T16] running 或 starting 任一为真即视为「活跃」：启动窗口内
// 参数必须转发/记录到引擎，不能因 running 尚未置 1 就当作停止态。
bool EngineRunningOrStarting() {
    return InterlockedCompareExchange(&g_vaio.running, 0, 0) != 0 ||
           InterlockedCompareExchange(&g_vaio.starting, 0, 0) != 0;
}

// 停止态（无引擎/无几何请求函数）判定：此时没有 active 几何，可安全把
// 请求值直接写进可读影子；start 会以引擎 active 重新发布并覆盖，不会把
// 停止态值带进运行态。
bool EngineGeometryPathStopped() {
    return !EngineRunningOrStarting() ||
           !g_vaio.pEngine || !g_vaio.fnRequestGeometry;
}

int32_t StoppedAutoTier() {
    return g_vaio.ringChannels.load() > 0 ? (int32_t)g_vaio.ringChannels.load() : 2;
}

bool SetEngineGeometry(int32_t count, int32_t mode) {
    std::lock_guard<std::mutex> lock(g_geometryMutex);
    return SetEngineGeometryLocked(count, mode);
}

bool SetEngineChannels(int32_t count) {
    std::lock_guard<std::mutex> lock(g_geometryMutex);
    aurahost::GeometrySnapshot current{};
    if (!g_vaio.requestedGeometry.Load(&current)) return false;
    return SetEngineGeometryLocked(count, current.mode);
}

bool SetEngineMode(int32_t mode) {
    std::lock_guard<std::mutex> lock(g_geometryMutex);
    aurahost::GeometrySnapshot current{};
    if (!g_vaio.requestedGeometry.Load(&current)) return false;
    return SetEngineGeometryLocked(current.channels, mode);
}

// 参数面可能发布新几何代（spatial.output / channels.layout）；重新向引擎
// 确认当前 pending 代号并发布，下一块才能按新代激活。
bool RefreshEngineGeometry() {
    std::lock_guard<std::mutex> lock(g_geometryMutex);
    if (!g_vaio.pEngine || !g_vaio.fnRequestGeometry) return true;
    aurahost::GeometrySnapshot current{};
    if (!g_vaio.requestedGeometry.Load(&current)) return true;
    return SetEngineGeometryLocked(current.channels, current.mode);
}

// RT pump only records the latest auto-follow intent. The non-RT worker
// performs the potentially locking/allocating engine request.
bool PostEngineGeometryIntent(int32_t count) {
    return g_vaio.geometryIntents.Post(count);
}

bool ServiceEngineGeometryIntent() {
    const int32_t count = g_vaio.geometryIntents.Take();
    if (count == 0) return false;
    std::lock_guard<std::mutex> lock(g_geometryMutex);
    if (g_vaio.countMode.load(std::memory_order_acquire) != 0) return true;
    aurahost::GeometrySnapshot current{};
    if (!g_vaio.requestedGeometry.Load(&current)) return true;
    (void)SetEngineGeometryLocked(count, current.mode);
    return true;
}

DWORD WINAPI VaioGeometryWorkerThreadProc(LPVOID) {
    while (WaitForSingleObject(g_vaio.hGeometryStop, 1) != WAIT_OBJECT_0) {
        (void)ServiceEngineGeometryIntent();
    }
    return 0;
}

// 零分配交织音频重映射：安全适配驱动共享环、DSP处理链与WASAPI输出三者之间的声道拓扑差异
// 矩阵模式宽适配（流↔引擎/设备）：折叠与放置的表已收编至
// engine/chain/channel_map.h（第五十五轮，全宿主单一真相），
// 本函数只按宽对分发：同宽直通、下混走 chmap_fold、上扩走
// chmap_scatter_discrete（布局放置 + 其余清零）。历史注记：
// 本函数原为全量手写表，其中 8→4 的主次是 r47 修正前旧表
// （SL/SR 为主），与 APO/VB 的定案（BL/BR 为主）漂移，第五
// 十五轮随收编一并纠正；数值由 channel_map_test 守。
void RemapInterleavedAudio(const float* src, int srcCh, float* dst, int dstCh, int frames) {
    if (srcCh == dstCh) {
        memcpy(dst, src, (size_t)frames * dstCh * sizeof(float));
        return;
    }
    if (srcCh > dstCh) {
        chmap_fold(src, srcCh, dst, dstCh, frames);
        return;
    }
    chmap_scatter_discrete(src, srcCh, dst, dstCh, frames);
}

// 离散逐声道专用适配在 VaioChannelMap.h：按声道布局位置
// 映射截断/补零，绝不折叠——多出的声道丢弃（r46 user 裁
// 定）。其表体已于第五十五轮收编至 engine/chain/
// channel_map.h（VaioChannelMap.h 现为委托垫片），数值单测
// channel_map_test 守回归。

// 环数据格式归一：实现已抽到 VaioSampleConvert.h（格式升级一期，
// 2026-11-12），按（格式类别， 容器位深， 有效位深）分发，宿主门禁
// 与泵共用同一实现。历史背景（2026-11-09 真机报告 §1.2）：泵曾把环
// 字节无条件当 float32 消费，端点协商出 PCM16 时 int16 样本对被拼
// 成 float 位型——电平全红、输出破碎、旁路近静音；一期之前靠引脚
// 表「32 位恒 float、16 位恒 PCM」的隐含契约按位深分发，24 位起该
// 契约由共享头 FormatKind/ValidBitsPerSample 显式承载。

// 混音格式分类（§1.2 写侧）：共享模式常见 float32 或 PCM16/32；
// EXTENSIBLE 时真子格式在 SubFormat GUID——其 Data1 即 WAVE 格
// 式标签（1=PCM、3=IEEE float），尾部为固定 WAVE 子格式后缀。
// 主路与监听镜像共用本分类；不支持的组合返回 false，调用方走
// 诚实失败/降级路径，不带病灌字节。tagOut/bitsOut 供失败注记。
bool ClassifyMixFormat(const WAVEFORMATEX* fmt, bool* isFloat,
                       ULONG* bits, DWORD* tagOut, WORD* bitsOut) {
    DWORD subTag = 0;
    if (fmt->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
        fmt->cbSize >=
            (WORD)(sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX))) {
        const WAVEFORMATEXTENSIBLE* ext =
            reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(fmt);
        static const BYTE kWaveTail[8] = {0x80, 0x00, 0x00, 0xAA,
                                          0x00, 0x38, 0x9B, 0x71};
        if (ext->SubFormat.Data2 == 0 && ext->SubFormat.Data3 == 0x0010 &&
            memcmp(ext->SubFormat.Data4, kWaveTail, 8) == 0) {
            subTag = ext->SubFormat.Data1;
        }
    }
    const DWORD tag = subTag ? subTag : (DWORD)fmt->wFormatTag;
    const WORD b = fmt->wBitsPerSample;
    if (tagOut) *tagOut = tag;
    if (bitsOut) *bitsOut = b;
    if (tag == WAVE_FORMAT_IEEE_FLOAT && b == 32) {
        *isFloat = true;
        *bits = 32;
        return true;
    }
    if (tag == WAVE_FORMAT_PCM && (b == 16 || b == 32)) {
        *isFloat = false;
        *bits = b;
        return true;
    }
    return false;
}

// float32 交织帧 → WASAPI 渲染缓冲的格式转换写（与读侧归一对
// 称，§1.2）：float 直通、PCM16/32 钳位量化。主路与镜像共用。
void WriteFramesConverted(BYTE* pDst, const float* src, int samples,
                          bool isFloat, ULONG bits) {
    if (isFloat) {
        memcpy(pDst, src, (size_t)samples * sizeof(float));
    } else if (bits == 16) {
        int16_t* d = reinterpret_cast<int16_t*>(pDst);
        for (int s = 0; s < samples; ++s) {
            float v = src[s];
            if (v > 1.0f) v = 1.0f;
            else if (v < -1.0f) v = -1.0f;
            d[s] = (int16_t)(v * 32767.0f);
        }
    } else {  // PCM 32
        int32_t* d = reinterpret_cast<int32_t*>(pDst);
        for (int s = 0; s < samples; ++s) {
            double v = (double)src[s];
            if (v > 1.0) v = 1.0;
            else if (v < -1.0) v = -1.0;
            d[s] = (int32_t)(v * 2147483647.0);
        }
    }
}

// 线性插值重采样（环速率 → 输出速率，同 §1.2）：两端格式各自
// 独立协商（引脚表 44100–192000），泵历史上 1:1 逐帧消费、无重
// 采样，速率失配必然变调 + 周期跳读撕裂。phase 为本块首个输出
// 帧在源帧坐标中的分数位置，ratio = 环率/输出率（调用方跨块
// 携带分数相位）。源尾不足时钳到末帧（前视帧缺失的优雅降级）。
void ResampleLinear(const float* src, int srcFrames, float* dst, int dstFrames,
                    int channels, double phase, double ratio) {
    if (srcFrames <= 0) {
        memset(dst, 0, (size_t)dstFrames * channels * sizeof(float));
        return;
    }
    for (int i = 0; i < dstFrames; ++i) {
        const double pos = phase + (double)i * ratio;
        const int idx = (int)pos;
        float* d = dst + (size_t)i * channels;
        if (idx >= srcFrames - 1) {
            const float* s = src + (size_t)(srcFrames - 1) * channels;
            for (int c = 0; c < channels; ++c) d[c] = s[c];
        } else {
            const float frac = (float)(pos - (double)idx);
            const float* s0 = src + (size_t)idx * channels;
            const float* s1 = s0 + channels;
            for (int c = 0; c < channels; ++c) d[c] = s0[c] + (s1[c] - s0[c]) * frac;
        }
    }
}

void ReplayMirroredParams() {
    if (!g_vaio.pEngine || !g_vaio.fnSetParam) return;
    InitMirrorCs();
    EnterCriticalSection(&g_mirrorCs);
    for (int i = 0; i < g_mirrorN; ++i) {
        const MirrorEnt& e = g_mirror[i];
        if (strcmp(e.id, "channels.countMode") == 0) {
            const int32_t m = e.isFloat ? (int32_t)e.f : e.i;
            g_vaio.countMode.store((m != 0) ? 1 : 0, std::memory_order_release);
            continue;
        }
        if (strcmp(e.id, "channels.count") == 0) {
            const int32_t c = e.isFloat ? (int32_t)e.f : e.i;
            if (c == 2 || c == 4 || c == 6 || c == 8) g_vaio.manualChannels = c;
            continue;
        }
        if (strcmp(e.id, "channels.mode") == 0) {
            const int32_t mode = (e.isFloat ? (int32_t)e.f : e.i) != 0 ? 1 : 0;
            (void)SetEngineMode(mode);
            continue;
        }
        const void* v = e.isFloat ? (const void*)&e.f : (const void*)&e.i;
        if (aura_seh::SetParam(g_vaio.fnSetParam, g_vaio.pEngine, e.id, v, 4) < 0) {
            InterlockedExchange(&g_vaio.engineFault, 1);
            LeaveCriticalSection(&g_mirrorCs);
            return;
        }
    }
    for (const auto& s : g_strMirror) {
        if (aura_seh::SetParam(g_vaio.fnSetParam, g_vaio.pEngine, s.id,
                               s.val.data(), (unsigned int)s.val.size()) < 0) {
            InterlockedExchange(&g_vaio.engineFault, 1);
            LeaveCriticalSection(&g_mirrorCs);
            return;
        }
    }
    LeaveCriticalSection(&g_mirrorCs);
    (void)RefreshEngineGeometry();
}

void ApplyParamsString(const char* s) {
    if (!s || !*s || !g_vaio.pEngine || !g_vaio.fnSetParam) return;
    /* [审查 L1 2026-11-25] 参数串缓冲按载荷实长动态分配：旧固定
     * 4096 字节在参数表增长后会静默截断尾部参数（现全量约 2.7KB）。
     * 防御顶 64KB（远超契约规模），超顶记 paramsFailed 并整串拒收，
     * 不再出现「截断后半截生效」的静默错误。 */
    const size_t len = strlen(s);
    if (len > 64u * 1024u) {
        ++g_vaio.paramsFailed;
        return;
    }
    std::vector<char> bufStorage(len + 1);
    char* buf = bufStorage.data();
    memcpy(buf, s, len + 1);
    for (char* tok = strtok(buf, ";"); tok != nullptr; tok = strtok(nullptr, ";")) {
        char* eq = strchr(tok, '=');
        if (!eq || eq == tok) {
            ++g_vaio.paramsFailed;
            continue;
        }
        *eq = '\0';
        const char* id = tok;
        const char* vs = eq + 1;
        if (strchr(vs, '.') || strchr(vs, 'e') || strchr(vs, 'E')) {
            const float f = (float)atof(vs);
            MirrorSet(id, true, &f);
            if (strcmp(id, "channels.mode") == 0) {
                if (SetEngineMode(((int)f != 0) ? 1 : 0))
                    ++g_vaio.paramsApplied;
                else
                    ++g_vaio.paramsFailed;
            }
            if (strcmp(id, "channels.countMode") == 0) {
                g_vaio.countMode.store(((int)f != 0) ? 1 : 0,
                                       std::memory_order_release);
            } else if (strcmp(id, "channels.count") == 0) {
                const int32_t cnt = (int32_t)f;
                if (cnt == 2 || cnt == 4 || cnt == 6 || cnt == 8) g_vaio.manualChannels = cnt;
            } else if (strcmp(id, "channels.mode") != 0) {
                const int rc = aura_seh::SetParam(g_vaio.fnSetParam,
                                                  g_vaio.pEngine, id, &f, 4);
                if (rc < 0) {
                    InterlockedExchange(&g_vaio.engineFault, 1);
                    ++g_vaio.paramsFailed;
                    return;
                }
                if (rc == 0) {
                    ++g_vaio.paramsFailed;
                } else {
                    ++g_vaio.paramsApplied;
                }
            }
        } else {
            const int32_t iv = (int32_t)atoi(vs);
            MirrorSet(id, false, &iv);
            if (strcmp(id, "channels.mode") == 0) {
                if (SetEngineMode((iv != 0) ? 1 : 0))
                    ++g_vaio.paramsApplied;
                else
                    ++g_vaio.paramsFailed;
            }
            if (strcmp(id, "channels.countMode") == 0) {
                g_vaio.countMode.store((iv != 0) ? 1 : 0,
                                       std::memory_order_release);
            } else if (strcmp(id, "channels.count") == 0) {
                if (iv == 2 || iv == 4 || iv == 6 || iv == 8) g_vaio.manualChannels = iv;
            } else if (strcmp(id, "channels.mode") != 0) {
                const int rc = aura_seh::SetParam(g_vaio.fnSetParam,
                                                  g_vaio.pEngine, id, &iv, 4);
                if (rc < 0) {
                    InterlockedExchange(&g_vaio.engineFault, 1);
                    ++g_vaio.paramsFailed;
                    return;
                }
                if (rc == 0) {
                    ++g_vaio.paramsFailed;
                } else {
                    ++g_vaio.paramsApplied;
                }
            }
        }
    }
    if (!RefreshEngineGeometry()) ++g_vaio.paramsFailed;
}

// 处理后环生产（r65 S2，泵线程内调用）：引擎输出（scratchProcOut，
// 输出率）→ 重采样到环率 → 按声道模式适配到环宽 → 按环格式量化
// → 写处理后环载荷并推进生产计数（数据先行、计数后行，与内核
// 写渲染环同序）。消费者（驱动录制读端）落后超一圈时按既有
// snap 纪律丢旧，不阻塞生产者。格式组合不支持时整块写静音
// （时序维持、内容诚实），与环读侧的格式契约外口径一致。
static void WriteProcessedRingBlock(UINT32 framesToProcess, int safeEngineCh,
                                    ULONG outRate, ULONG ringRate,
                                    ULONG ringFmtKind, ULONG ringBits,
                                    ULONG ringValidBits, ULONG blockAlign) {
    /* [审查 L5 2026-11-25] 写处理后环用它自己的 procBlockAlign
     * （MAP 应答回填），不再借渲染环的 blockAlign——旧写法是隐性
     * 耦合（当前内核两侧恒相等才没出事）。未映射时回退入参。 */
    const ULONG effBlockAlign =
        g_vaio.procBlockAlign ? g_vaio.procBlockAlign : blockAlign;
    if (!g_vaio.pProcHeader || !g_vaio.pProcPayload ||
        g_vaio.procDataSize == 0 || effBlockAlign == 0) {
        return;
    }
    const int ringCh = (int)(g_vaio.ringChannels.load() ? g_vaio.ringChannels.load() : 2);
    // 1) 速率适配（引擎宽）：ratio = 源率/目标率，与环读侧同式。
    const double ratio = (double)outRate / (double)ringRate;
    int dstFrames = (int)(((double)framesToProcess - g_vaio.procPhase) / ratio);
    if (dstFrames < 0) dstFrames = 0;
    if (dstFrames > VaioBridgeCtl::kMaxFrames) dstFrames = VaioBridgeCtl::kMaxFrames;
    if (dstFrames > 0) {
        ResampleLinear(g_vaio.scratchProcOut, (int)framesToProcess,
                       g_vaio.scratchProcRate, dstFrames, safeEngineCh,
                       g_vaio.procPhase, ratio);
    }
    g_vaio.procPhase =
        g_vaio.procPhase + (double)dstFrames * ratio - (double)framesToProcess;
    if (dstFrames == 0) return;
    // 2) 声道适配到环宽（离散截断 / 矩阵重映射，与主路同口径）。
    if (g_vaio.chanMode == 1) {
        VaioTruncateScatter(g_vaio.scratchProcRate, safeEngineCh,
                            g_vaio.scratchProcRing, ringCh, dstFrames);
    } else {
        RemapInterleavedAudio(g_vaio.scratchProcRate, safeEngineCh,
                              g_vaio.scratchProcRing, ringCh, dstFrames);
    }
    // 2b) WIN-20（2026-12-28）：处理后环按捕获流 Windows
    // dwChannelMask 位序写出（引擎/流序为规范序；6/8 宽 BL/BR 与
    // SL/SR 位序不同）。掩码非法/宽度不符时按环宽取规范掩码。
    unsigned procMask = chmap_mask_normalize(
        ringCh, g_vaio.pProcHeader->ChannelMask);
    if (procMask == 0) procMask = chmap_mask_canonical(ringCh);
    const float* procOut = g_vaio.scratchProcRing;
    if (procMask != 0) {
        chmap_mask_remap(g_vaio.scratchProcRing, ringCh,
                         g_vaio.scratchProcRate, ringCh, procMask, dstFrames);
        procOut = g_vaio.scratchProcRate;
    }
    // 3) 量化到环格式并写入载荷（环绕两段拷贝），最后推进计数。
    const ULONG bytes = (ULONG)dstFrames * effBlockAlign;
    if (!VaioRingFormatSupported(ringFmtKind, ringBits, ringValidBits)) {
        memset(g_vaio.scratchProcRaw, 0, bytes);
    } else {
        VaioConvertFloatToRing(procOut, g_vaio.scratchProcRaw,
                               dstFrames, ringCh, ringFmtKind, ringBits,
                               ringValidBits);
    }
    const ULONG dataSize = g_vaio.procDataSize;
    ULONG writeOffset = (ULONG)(g_vaio.procBytesWritten % dataSize);
    ULONG chunk1 = dataSize - writeOffset;
    if (chunk1 >= bytes) {
        memcpy(g_vaio.pProcPayload + writeOffset, g_vaio.scratchProcRaw, bytes);
    } else {
        memcpy(g_vaio.pProcPayload + writeOffset, g_vaio.scratchProcRaw, chunk1);
        memcpy(g_vaio.pProcPayload, g_vaio.scratchProcRaw + chunk1,
               bytes - chunk1);
    }
    g_vaio.procBytesWritten += bytes;
    g_vaio.pProcHeader->WriteOffset =
        (ULONG)(g_vaio.procBytesWritten % dataSize);
    g_vaio.pProcHeader->TotalBytesWritten = g_vaio.procBytesWritten;
}

// RT 专用线程：零锁零分配音频泵

DWORD WINAPI VaioPumpThreadProc(LPVOID) {
    // 注册 MMCSS Pro Audio 优先级调度
    DWORD taskIndex = 0;
    HANDLE hMmcss = AvSetMmThreadCharacteristicsW(L"Pro Audio", &taskIndex);
#if defined(_M_X64) || defined(__x86_64__)
    _mm_setcsr(_mm_getcsr() | 0x8040); // 永久开启 FTZ | DAZ，防止次正规数 microcode trap 拖垮 RT 线程
#endif

    LARGE_INTEGER qpcFreq;
    QueryPerformanceFrequency(&qpcFreq);
    const double qpcToUs = 1000000.0 / (double)qpcFreq.QuadPart;

    volatile PAURA_VAIO_SHARED_HEADER pHeader = g_vaio.pRingHeader;
    const ULONG dataSize = g_vaio.ringDataSize;
    ULONG blockAlign = g_vaio.ringBlockAlign > 0 ? g_vaio.ringBlockAlign : 8;
    ULONG ringChannels = g_vaio.ringChannels.load() > 0 ? g_vaio.ringChannels.load() : 2;
    const ULONG wasapiChannels = g_vaio.wasapiChannels.load() > 0 ? g_vaio.wasapiChannels.load() : 2;
    BYTE* const pPayload = g_vaio.pRingPayload;

    // 格式归一状态（§1.2）：位深/环速率随共享头动态跟随，输出侧
    // 格式在 start 时已定稿。inRatio = 环率/输出率（每输出帧消耗
    // 的环帧数），fracPhase 为重采样的跨块分数相位。
    ULONG ringBits = g_vaio.ringBits.load() > 0 ? g_vaio.ringBits.load() : 32;
    ULONG ringFmtKind = g_vaio.ringFmtKind;      // 0 = 旧驱动，转换层推断
    ULONG ringValidBits = g_vaio.ringValidBits;  // 0 = 与容器位深相同
    ULONG ringChannelMask = g_vaio.ringChannelMask.load();
    ULONG ringRate = g_vaio.ringSampleRate.load() > 0 ? g_vaio.ringSampleRate.load() : 48000;
    const ULONG outRate = g_vaio.wasapiSampleRate.load() > 0 ? g_vaio.wasapiSampleRate.load() : 48000;
    const bool outIsFloat = g_vaio.wasapiIsFloat;
    const ULONG outBits = g_vaio.wasapiBits;
    double inRatio = (double)ringRate / (double)outRate;
    double fracPhase = 0.0;

    // 初始消费指针与内核当前写入位置对齐（避免刚开机把陈旧噪底播出来）
    ULONGLONG userBytesRead = pHeader ? pHeader->TotalBytesWritten : 0;

    // S4 取证锚点（首块统计在真实数据分支内补齐后置 fxDone）。
    g_vaio.fxTw0.store(userBytesRead, std::memory_order_relaxed);
    g_vaio.fxCur0.store(userBytesRead, std::memory_order_relaxed);
    g_vaio.fxDataSize.store(dataSize, std::memory_order_relaxed);
    g_vaio.fxBlockAlign.store(blockAlign, std::memory_order_relaxed);

    // 相位锚（第八轮项 3 定罪）：逻辑字节 T 的物理环偏移不得再
    // 假设 WriteOffset ≡ TotalBytesWritten (mod dataSize)——
    // vm-win10 实证：某些 start 后两者恒差 1 字节，泵按
    // T % dataSize 读环即帧内错位一字节，PCM16 被整体错位
    // 重释、呈持续满幅白噪声且永不自愈（S4 取证 shifted 口径
    // 反呈结构化低峰，为本定罪的判读依据）；开关「随缘」即
    // 偏差是否出现的随机性。改以驱动自报的一致对
    // (TotalBytesWritten, WriteOffset) 为锚：物理偏移 =
    // (anchorWo + (T - anchorTw)) mod dataSize，锚每轮以
    // 「TW/WO 各连读两遍不变」的一致对刷新（写入中途读到的
    // 混合对直接弃用、下轮再试；残余的纳秒级竞窗至多令一
    // 周期读偏，下轮锚刷新即自愈，与旧实现的永久错位有本质
    // 区别）。偏差观测经 status 的 phaseSkew/phaseResyncs
    // 输出：恒等成立时 skew 恒 0、行为与旧实现逐字节一致。
    ULONGLONG anchorTw = userBytesRead;
    ULONG anchorWo =
        dataSize ? (ULONG)(userBytesRead % dataSize) : 0;
    auto refreshAnchor = [&]() {
        if (!pHeader || dataSize == 0) return;
        const ULONGLONG tw1 = pHeader->TotalBytesWritten;
        const ULONG wo1 = pHeader->WriteOffset;
        const ULONGLONG tw2 = pHeader->TotalBytesWritten;
        const ULONG wo2 = pHeader->WriteOffset;
        if (tw1 != tw2 || wo1 != wo2) return;
        if (tw1 == anchorTw && wo1 == anchorWo) return;
        anchorTw = tw1;
        anchorWo = wo1;
        const ULONG expect = (ULONG)(tw1 % dataSize);
        const ULONG skew = (wo1 + dataSize - expect) % dataSize;
        if ((LONG)skew !=
            InterlockedCompareExchange(&g_vaio.phaseSkew, 0, 0)) {
            InterlockedExchange(&g_vaio.phaseSkew, (LONG)skew);
            if (skew != 0)
                InterlockedIncrement(&g_vaio.phaseResyncs);
        }
    };
    refreshAnchor();

    // 启动 WASAPI 播放：HRESULT 必须查——失败时泵会在
    // GetCurrentPadding 上永久空转而 status 仍报 running，
    // 呈「无声无 viz」假象（取证 2026-11-09 候选 5）；把失败
    // 写进 note 让 status 可见。
    //
    // 端点死亡核算（细审 R-B 1/3）：渲染侧连续失败轮次计数，
    // 健康轮（GetBuffer 成功）清零。Start 失败按周期重试
    // （瞬时 busy 可自愈）；连续 400 轮失败判端点死亡——写
    // wasapi-output-lost note、清 running 并退出泵，不再对
    // 死端点永久空转假报在跑（与 Dart 本地泵 400 轮 latch
    // 同口径；WASAPI 对象由 vaio_stop 统一销毁，其对已退出
    // 的泵线程 Wait 立即返回，兼容本路径）。
    bool renderStarted = false;
    int renderFailRounds = 0;
    HRESULT lastRenderHr = S_OK;
    bool bitsNoteWritten = false;
    if (g_vaio.pAudioClient) {
        const HRESULT hrStart = g_vaio.pAudioClient->Start();
        if (FAILED(hrStart)) {
            lastRenderHr = hrStart;
            SetVaioNote(
                     "wasapi-render-start-failed: 0x%08lX", hrStart);
        } else {
            renderStarted = true;
        }
    } else {
        // VAIO 出无镜像：无渲染客户端，泵环时钟自驱（见循环内
        // 无客户端节拍分支），不存在 Start 失败态。
        renderStarted = true;
    }

    while (!InterlockedCompareExchange(&g_vaio.stopEvent, 0, 0)) {
        // Start 未成功：按失败轮核算，每 50 轮重试一次 Start。
        if (!renderStarted) {
            renderFailRounds++;
            if (renderFailRounds >= 400) {
                SetVaioNote(
                         "wasapi-output-lost: 0x%08lX", lastRenderHr);
                InterlockedExchange(&g_vaio.running, 0);
                break;
            }
            if (renderFailRounds % 50 == 0) {
                const HRESULT hrRetry = g_vaio.pAudioClient->Start();
                if (SUCCEEDED(hrRetry)) {
                    renderStarted = true;
                    renderFailRounds = 0;
                    SetVaioNote("");
                } else {
                    lastRenderHr = hrRetry;
                }
            }
            vmcore::WaitAudioPeriod(g_vaio.hAudioEvent);
            continue;
        }

        // 动态跟随驱动共享环的格式变更（切歌换流时内核在新流 Init
        // 即覆盖共享头）。第七轮 S3（项 6 定罪）：旧实现分三次直读
        // 头字段、只更新本地几何变量，消费游标 userBytesRead 不做
        // 任何重对齐——帧长（声道×位深）一变，游标相对新帧长的模
        // 偏移永久存在（消费增量恒为新帧长整数倍、永不自愈），旧
        // 格式尾巴还会被新格式误读，呈持续白噪声、只能重启桥恢复。
        // 现口径：几何元组先做一致性快照（连读两遍比对，防读到内
        // 核写一半的混合元组；TotalBytesWritten 恒在变、不入比对）；
        // 帧长相关变化（声道/位深）→ 游标重对齐到最新写入位置、
        // 弃旧格式尾巴并计数；纯采样率变化维持逐轮跟随。
        if (pHeader) {
            const ULONG snapCh = pHeader->Channels;
            const ULONG snapBits = pHeader->BitsPerSample;
            const ULONG snapRate = pHeader->SampleRate;
            const ULONG snapAlign = pHeader->BlockAlign;
            // 格式升级一期：类别/有效位深入元组——float32 与 int32-PCM
            // 率/声道/位深/帧宽全同，不入元组则同形切换无人察觉、转换
            // 会静默用错口径。snapKind==0 是旧驱动（恒 0），不采纳、
            // 不触发重同步。
            const ULONG snapKind = pHeader->FormatKind;
            const ULONG snapValid = pHeader->ValidBitsPerSample;
            const ULONG snapMaskRaw = pHeader->ChannelMask;
            const bool snapConsistent =
                snapCh == pHeader->Channels &&
                snapBits == pHeader->BitsPerSample &&
                snapRate == pHeader->SampleRate &&
                snapAlign == pHeader->BlockAlign &&
                snapKind == pHeader->FormatKind &&
                snapValid == pHeader->ValidBitsPerSample &&
                snapMaskRaw == pHeader->ChannelMask;
            if (snapConsistent) {
                // C2 驱动审计（2026-11-18）：帧形判定补入 BlockAlign 本身。
                // 旧口径只认声道/位深/kind/valid——若某格式的 BlockAlign
                // 单独漂移（非常规/畸形格式，或驱动换格式路径只改了
                // BlockAlign），桥会继续按旧块宽读环，帧内永久错位。
                // snapAlign==0 是旧驱动的空值，不采纳、不触发。
                const ULONG snapMask =
                    chmap_mask_normalize((int)snapCh, snapMaskRaw);
                const bool frameShapeChanged =
                    (ValidChannelCount(snapCh) && snapCh != ringChannels) ||
                    (snapBits > 0 && snapBits != ringBits) ||
                    (snapKind != 0 && snapKind != ringFmtKind) ||
                    (snapKind != 0 && snapValid != ringValidBits) ||
                    (snapAlign > 0 && snapAlign != g_vaio.ringBlockAlign) ||
                    (ValidChannelCount(snapCh) && snapMask != ringChannelMask);
                if (ValidChannelCount(snapCh) && snapCh != ringChannels) {
                    ringChannels = snapCh;
                    g_vaio.ringChannels = ringChannels;
                    if (g_vaio.countMode.load(std::memory_order_acquire) == 0) {
                        PostEngineGeometryIntent((int32_t)ringChannels);
                    }
                }
                if (snapBits > 0 && snapBits != ringBits) {
                    ringBits = snapBits;
                    g_vaio.ringBits = ringBits;
                }
                if (snapKind != 0 && snapKind != ringFmtKind) {
                    ringFmtKind = snapKind;
                    g_vaio.ringFmtKind = ringFmtKind;
                }
                if (snapKind != 0 && snapValid != ringValidBits) {
                    ringValidBits = snapValid;
                    g_vaio.ringValidBits = ringValidBits;
                }
                if (ValidChannelCount(snapCh) && snapMask != ringChannelMask) {
                    ringChannelMask = snapMask;
                    g_vaio.ringChannelMask.store(ringChannelMask);
                }
                if (frameShapeChanged) {
                    blockAlign = snapAlign > 0
                        ? snapAlign
                        : (ringChannels * (ringBits / 8));
                    g_vaio.ringBlockAlign = blockAlign;
                    // 弃旧格式尾巴：游标对齐到此刻的写入位置，模
                    // 偏移与旧尾巴一并清零；重采样相位同步清零。
                    userBytesRead = pHeader->TotalBytesWritten;
                    fracPhase = 0.0;
                    // 第 9 轮：处理后环也随渲染流换几何。旧格式字节与
                    // 未按新帧宽对齐的写偏移必须一起归零，否则录制读端
                    // 按新几何解释旧偏移，虚拟麦克风无声/错位（非 7.1
                    // 系统配置切换场景）。驱动读端同步从 0 重新对齐。
                    if (g_vaio.pProcHeader) {
                        g_vaio.pProcHeader->ReadOffset = 0;
                        g_vaio.pProcHeader->WriteOffset = 0;
                        g_vaio.pProcHeader->TotalBytesRead = 0;
                        g_vaio.pProcHeader->TotalBytesWritten = 0;
                        g_vaio.procBytesWritten = 0;
                        g_vaio.procPhase = 0.0;
                    }
                    InterlockedIncrement(&g_vaio.fmtResyncs);
                }
                if (snapRate > 0 && snapRate != ringRate) {
                    ringRate = snapRate;
                    g_vaio.ringSampleRate = ringRate;
                    inRatio = (double)ringRate / (double)outRate;
                    fracPhase = 0.0;
                }
            }
        }

        UINT32 framesToProcess = 0;
        if (!g_vaio.pAudioClient) {
            // VAIO 出无镜像：环时钟自驱——按环内可读帧数推进，
            // 无数据短睡等下一轮（stopEvent 在循环头复查）。
            const ULONGLONG twNow = pHeader ? pHeader->TotalBytesWritten : 0;
            ULONGLONG availNow =
                twNow > userBytesRead ? twNow - userBytesRead : 0;
            if (availNow > (ULONGLONG)dataSize) availNow = dataSize;
            const ULONG availFr =
                blockAlign > 0 ? (ULONG)(availNow / blockAlign) : 0;
            framesToProcess = availFr > 512 ? 512 : availFr;
            if (framesToProcess == 0) {
                // 无数据：带上界事件等待后回循环头复查 stopEvent
                // （D3 纪律：泵内零 Sleep；事件永不置位、上界即节拍）。
                vmcore::WaitAudioPeriod(g_vaio.hAudioEvent, 2);
                continue;
            }
        } else {
        UINT32 padFrames = 0;
        HRESULT hr = g_vaio.pAudioClient->GetCurrentPadding(&padFrames);
        if (FAILED(hr)) {
            // 端点死亡核算：连续失败达闩值即判失联退出（见
            // Start 处注释），不再永久空转。
            renderFailRounds++;
            lastRenderHr = hr;
            if (renderFailRounds >= 400) {
                SetVaioNote(
                         "wasapi-output-lost: 0x%08lX", lastRenderHr);
                InterlockedExchange(&g_vaio.running, 0);
                break;
            }
            /* D3：原来 Sleep(2)（实际 1~15.6ms，且是忙轮询）。改为等一个周期
             * 信号，带上界只为定期回看 stopEvent。 */
            vmcore::WaitAudioPeriod(g_vaio.hAudioEvent);
            continue;
        }

        UINT32 framesNeeded = g_vaio.wasapiBufferFrames > padFrames
                                  ? (g_vaio.wasapiBufferFrames - padFrames)
                                  : 0;

        if (framesNeeded == 0) {
            /* 缓冲已满：等播放引擎消费掉一个周期（事件唤醒），而不是 Sleep(1)
             * 猜时间。醒来后重新取 padding —— 消费量由引擎决定，睡多久都不对。 */
            vmcore::WaitAudioPeriod(g_vaio.hAudioEvent);
            continue;
        }

        // 单次处理块上限钳制在 512 帧，防止突发大块拉高瞬时延迟
        framesToProcess = (framesNeeded > 512) ? 512 : framesNeeded;
        if (framesToProcess > (UINT32)VaioBridgeCtl::kMaxFrames) {
            framesToProcess = (UINT32)VaioBridgeCtl::kMaxFrames;
        }
        }  // else (pAudioClient 在场：WASAPI 节拍)

        // 本块的环帧消费量（速率归一）：输出 framesToProcess 帧
        // 消耗 framesToProcess × inRatio 个环帧，分数部分以
        // fracPhase 跨块携带。inRatio == 1 时 wholeInFrames 恒等
        // 于 framesToProcess，与历史行为逐帧一致。
        const double wantInFrames = fracPhase + (double)framesToProcess * inRatio;
        ULONG wholeInFrames = (ULONG)wantInFrames;
        const double nextPhase = wantInFrames - (double)wholeInFrames;
        if (wholeInFrames > (ULONG)VaioBridgeCtl::kMaxFrames - 1) {
            wholeInFrames = (ULONG)VaioBridgeCtl::kMaxFrames - 1;
        }

        // D2：本块在途计数。FreeTestFile 的排空等待以此为准（原为 Sleep(50)
        // 猜毫秒数）。作用域到本轮 while 体末尾——本段内无 continue/break。
        vmcore::RtInBlockGuard inBlock(&g_vaio.tc.rtInBlock);

        // 相位锚刷新（第八轮项 3）：一致对才采纳，见泵首注。
        refreshAnchor();

        // 检查共享环是否有有效数据
        ULONGLONG totalWritten = pHeader ? pHeader->TotalBytesWritten : 0;
        ULONGLONG availBytes = 0;
        if (totalWritten < userBytesRead) {
            // 内核重置或驱动重启：跟进对齐到当前写入位置，防止死锁滞后
            // （C2：计入 cursorResets，status 可见）
            InterlockedIncrement(&g_vaio.cursorResets);
            userBytesRead = totalWritten;
        } else if (totalWritten > userBytesRead) {
            availBytes = totalWritten - userBytesRead;
            // 环形缓冲覆写超载处理：若落后超过一整圈，强制跟进到最新一圈头部
            // （C2：计入 overrunDrops，status 可见）
            if (availBytes > (ULONGLONG)dataSize) {
                InterlockedIncrement(&g_vaio.overrunDrops);
                availBytes = (ULONGLONG)dataSize;
                userBytesRead = totalWritten - availBytes;
            }
        }

        const ULONG availFrames = blockAlign > 0 ? (ULONG)(availBytes / blockAlign) : 0;
        const ULONG minAvail = wholeInFrames > 0 ? wholeInFrames : 1;

        // 本块 scratchIn 的交织宽度：真实输入恒 ringChannels；
        // kind3 测试注入按引擎宽度填（见下），下游峰值/重映射
        // 一律按 inCh 解释。
        int inCh = (int)ringChannels;
        // 测试信号注入面（优先覆盖真实输入）
        if (g_vaio.tc.testKind != 0) {
            int injCh = (int)ringChannels;
            if (g_vaio.tc.testKind == 3) {
                // 第 9 轮 owner：测试文件按完整文件声道宽填入 scratchIn
                // （预分配恒 8 宽，安全），下游按引擎模式统一适配——
                // 矩阵走 chmap_fold（7.1→2ch 含 C/SL/SR/BL/BR 折叠、
                // LFE 丢弃），离散走 chmap_gather_discrete（只取布局
                // 位置声道，不折叠）。旧实现把注入宽钳到引擎宽只拷
                // 前 N 声道，7.1 文件在 2/4/6ch 引擎下丢 C/LFE/环绕。
                const int fileCh = g_vaio.tc.testFileCh;
                injCh = fileCh < 1 ? 1 : (fileCh > 8 ? 8 : fileCh);
                inCh = injCh;
            }
            vmcore::FillTestSignalN(&g_vaio.tc, g_vaio.scratchIn, (long)framesToProcess, injCh);
            // 测试注入时，虚拟声卡输入的音频同步步进丢弃，保持时序不滞后
            if (availFrames >= wholeInFrames) {
                userBytesRead += wholeInFrames * blockAlign;
            }
            fracPhase = nextPhase;
        } else if (availFrames >= minAvail && pPayload && dataSize > 0 &&
                   blockAlign <= 32 && ringChannels <= 8) {
            // 从共享内存循环队列读取渲染样本原始字节（多读 1 帧
            // 作插值前视，不推进消费指针），再按协商位深归一。
            ULONG readInFrames = wholeInFrames + 1;
            if (readInFrames > availFrames) readInFrames = availFrames;
            const ULONG rawBytes = readInFrames * blockAlign;
            // 物理偏移经相位锚换算（第八轮项 3），不再裸用
            // userBytesRead % dataSize（恒等假设被实证推翻）。
            LONGLONG phys = (LONGLONG)anchorWo +
                ((LONGLONG)userBytesRead - (LONGLONG)anchorTw);
            phys %= (LONGLONG)dataSize;
            if (phys < 0) phys += dataSize;
            ULONG readOffset = (ULONG)phys;
            // S3b：帧相位自愈的读偏移附加（检测段在转换后）。消费
            // 字节计数不受影响——读的字节数不变，仅起始相位移
            // 1 字节，尾部由既有 +1 帧前视兜底，环读恒在界内。
            if (ringBits == 16 && ringFmtKind != AURA_VAIO_FMT_FLOAT &&
                g_vaio.ringPhaseShift != 0) {
                readOffset += 1;
                if (readOffset >= dataSize) readOffset -= dataSize;
            }
            ULONG chunk1 = dataSize - readOffset;
            if (chunk1 >= rawBytes) {
                memcpy(g_vaio.scratchRaw, pPayload + readOffset, rawBytes);
            } else {
                ULONG chunk2 = rawBytes - chunk1;
                memcpy(g_vaio.scratchRaw, pPayload + readOffset, chunk1);
                memcpy(g_vaio.scratchRaw + chunk1, pPayload, chunk2);
            }
            if (VaioRingFormatSupported(ringFmtKind, ringBits, ringValidBits)) {
                VaioConvertRingToFloat(g_vaio.scratchRaw, g_vaio.scratchRing,
                                       (int)readInFrames, (int)ringChannels,
                                       ringFmtKind, ringBits, ringValidBits);
                // S3b 帧相位检测（仅 PCM16）：scratchRaw 已按当前
                // 相位读出，本地偏移 0 成帧 = 当前成帧，偏移 1 =
                // 另一成帧。逐帧取等距 int16 样本比较一阶差分均
                // 值——正确成帧的音频平滑（差分小），字节序错位
                // 成帧呈低字节锯齿（差分大）。另一成帧以 <0.45 倍
                // 决定性胜出、且当前成帧非近静音（均值 >0.02）
                // 时投票，连续 3 块翻转 ringPhaseShift（下一块
                // 起生效）；任一不满足即清票，噪声类素材两成帧
                // 同样粗糙、比值近 1，不会误触发。
                if (ringBits == 16 && ringFmtKind != AURA_VAIO_FMT_FLOAT &&
                    readInFrames >= 64 && blockAlign >= 2) {
                    const int probeFrames =
                        readInFrames < 256 ? (int)readInFrames : 256;
                    double diffSum[2] = {0.0, 0.0};
                    for (int s = 0; s < 2; ++s) {
                        int prev = 0;
                        for (int j = 0; j < probeFrames; ++j) {
                            const BYTE* p = g_vaio.scratchRaw +
                                            (size_t)j * blockAlign + s;
                            const int v = (int)(int16_t)(p[0] | (p[1] << 8));
                            if (j > 0) {
                                diffSum[s] += v >= prev
                                                  ? (double)(v - prev)
                                                  : (double)(prev - v);
                            }
                            prev = v;
                        }
                    }
                    const double cur =
                        diffSum[0] / (probeFrames - 1) / 32768.0;
                    const double alt =
                        diffSum[1] / (probeFrames - 1) / 32768.0;
                    if (cur > 0.02 && alt < cur * 0.45) {
                        if (++g_vaio.phaseVote >= 3) {
                            g_vaio.ringPhaseShift ^= 1;
                            g_vaio.phaseVote = 0;
                            InterlockedIncrement(&g_vaio.phaseFlips);
                        }
                    } else {
                        g_vaio.phaseVote = 0;
                    }
                }
                // S4 取证：首个真实数据块采集一次（每 start 一次，
                // 不在持续热路径上）。错位统计把同一批字节按 +1
                // 字节重释为 int16——若错位口径反而呈低峰/结构化，
                // 即读游标错位一字节的定罪证据。
                if (g_vaio.fxDone.load(std::memory_order_acquire) == 0) {
                    static const char kHex[] = "0123456789abcdef";
                    g_vaio.fxBits.store(ringBits, std::memory_order_relaxed);
                    g_vaio.fxRate.store(ringRate, std::memory_order_relaxed);
                    g_vaio.fxCh.store(ringChannels, std::memory_order_relaxed);
                    const ULONG hn = rawBytes < 16 ? rawBytes : 16;
                    for (ULONG i = 0; i < hn; i++) {
                        g_vaio.fxRawHex[i * 2].store(
                            kHex[(g_vaio.scratchRaw[i] >> 4) & 0xF],
                            std::memory_order_relaxed);
                        g_vaio.fxRawHex[i * 2 + 1].store(
                            kHex[g_vaio.scratchRaw[i] & 0xF],
                            std::memory_order_relaxed);
                    }
                    g_vaio.fxRawHex[hn * 2].store(0, std::memory_order_relaxed);
                    const int sn = (int)readInFrames * (int)ringChannels;
                    double pk = 0, sum = 0;
                    for (int i = 0; i < sn; i++) {
                        const double a = fabs((double)g_vaio.scratchRing[i]);
                        if (a > pk) pk = a;
                        sum += a;
                    }
                    g_vaio.fxPeak.store(pk, std::memory_order_relaxed);
                    g_vaio.fxMeanAbs.store(sn > 0 ? sum / sn : 0,
                                           std::memory_order_relaxed);
                    if (ringBits == 16 && rawBytes >= 4) {
                        const ULONG cnt = (rawBytes - 1) / 2;
                        double pk2 = 0, sum2 = 0;
                        for (ULONG i = 0; i < cnt; i++) {
                            const int16_t v = (int16_t)(
                                (uint16_t)g_vaio.scratchRaw[1 + i * 2] |
                                ((uint16_t)g_vaio.scratchRaw[2 + i * 2] << 8));
                            const double a = fabs((double)v / 32768.0);
                            if (a > pk2) pk2 = a;
                            sum2 += a;
                        }
                        g_vaio.fxPeakShift.store(pk2, std::memory_order_relaxed);
                        g_vaio.fxMeanAbsShift.store(
                            cnt > 0 ? sum2 / (double)cnt : 0,
                            std::memory_order_relaxed);
                    }
                    g_vaio.fxDone.store(1, std::memory_order_release);
                }
                if (inRatio == 1.0) {
                    memcpy(g_vaio.scratchIn, g_vaio.scratchRing,
                           (size_t)framesToProcess * ringChannels * sizeof(float));
                } else {
                    ResampleLinear(g_vaio.scratchRing, (int)readInFrames,
                                   g_vaio.scratchIn, (int)framesToProcess,
                                   (int)ringChannels, fracPhase, inRatio);
                }
                // WIN-20（2026-12-28）：环数据按 Windows dwChannelMask
                // 位序写入，下游引擎/流序按 channel_map.h 规范序解释。
                // 6/8 宽的 BL/BR 与 SL/SR 位序不同，必须在此显式置换；
                // mask 0（旧驱动）按宽度取规范掩码，同样覆盖旧驱动
                // 7.1 Surround 的位序错位。
                chmap_mask_permute_to_engine(g_vaio.scratchIn,
                                             (int)ringChannels,
                                             ringChannelMask,
                                             (int)framesToProcess);
            } else {
                // 格式契约外（细审 R-B 6；格式升级一期改按格式模型
                // 判定）：VaioRingFormatSupported 之外的组合绝不猜
                // 测转换（§1.2 同型事故），整块静音、一次性落
                // note，环消费照常推进（数据格式不可用但时序要维持）。
                if (!bitsNoteWritten) {
                    bitsNoteWritten = true;
                    SetVaioNote(
                             "ring-format-unsupported: kind=%lu bits=%lu valid=%lu",
                             ringFmtKind, ringBits, ringValidBits);
                }
                memset(g_vaio.scratchIn, 0,
                       (size_t)framesToProcess * ringChannels * sizeof(float));
            }
            userBytesRead += wholeInFrames * blockAlign;
            fracPhase = nextPhase;
        } else {
            // 无新音频或欠载：静音填充以维持 WASAPI 时钟平滑走动
            memset(g_vaio.scratchIn, 0,
                   (size_t)framesToProcess * ringChannels * sizeof(float));
        }

        // DSP 音频处理与峰值计量
        LARGE_INTEGER t0, t1;
        QueryPerformanceCounter(&t0);

        // 计算输入峰值
        float curPeakIn = 0.0f;
        const int inSampleCount = (int)(framesToProcess * (UINT32)inCh);
        for (int s = 0; s < inSampleCount; ++s) {
            float val = fabsf(g_vaio.scratchIn[s]);
            if (val > curPeakIn) curPeakIn = val;
        }
        g_vaio.peakIn = (double)curPeakIn;

        auradsp_geometry activeGeometry{0, 0, 0};
        int activeRc = 0;
        if (g_vaio.fnGetActiveGeometry) {
            activeRc = aura_seh::GetActiveGeometry(g_vaio.fnGetActiveGeometry,
                                                   g_vaio.pEngine,
                                                   &activeGeometry);
            if (activeRc < 0) {
                InterlockedExchange(&g_vaio.engineFault, 1);
            }
        }
        const bool haveActive = activeRc == 1;
        aurahost::GeometrySnapshot requestedSnapshot{};
        const bool haveRequested = g_vaio.requestedGeometry.Load(&requestedSnapshot);
        auradsp_geometry expectedGeometry = activeGeometry;
        if (haveRequested) {
            expectedGeometry = auradsp_geometry{requestedSnapshot.generation,
                                                requestedSnapshot.channels,
                                                requestedSnapshot.mode};
        }
        const bool geometryReady = haveActive && haveRequested &&
            activeGeometry.generation == requestedSnapshot.generation &&
            activeGeometry.channels == requestedSnapshot.channels &&
            activeGeometry.mode == requestedSnapshot.mode;
        if (geometryReady) {
            expectedGeometry = activeGeometry;
            InterlockedExchange((volatile LONG*)&g_vaio.engineChannels,
                                activeGeometry.channels);
            g_vaio.chanMode.store(activeGeometry.mode, std::memory_order_release);
        }
        const int engineCh = (int)InterlockedCompareExchange((volatile LONG*)&g_vaio.engineChannels, 0, 0);
        const int safeEngineCh = (engineCh == 4 || engineCh == 6 || engineCh == 8) ? engineCh : 2;

        bool enginePathRan = false;
        if (g_vaio.userBypass ||
            InterlockedCompareExchange(&g_vaio.engineFault, 0, 0) != 0) {
            // 用户旁路：直通，不跑 DSP
            RemapInterleavedAudio(g_vaio.scratchIn, inCh, g_vaio.scratchOut, (int)wasapiChannels, (int)framesToProcess);
            // VAIO 出时处理后环的源恒为 scratchProcOut：旁路的
            // 「处理结果」即输入重映射，同填一份引擎宽。
            if (g_vaio.outputVaio) {
                RemapInterleavedAudio(g_vaio.scratchIn, inCh, g_vaio.scratchProcOut, safeEngineCh, (int)framesToProcess);
            }
        } else if (g_vaio.pEngine && g_vaio.fnProcessGeometry) {
            enginePathRan = true;
            // P3 静音门控（单组）：GATED 时整块写零、跳过 DSP；测试注入是
            // 信号、用户旁路已提前返回，两者都不门控。
            const bool gateOn = g_vaio.gate.enabled && g_vaio.tc.testKind == 0;
            if (!geometryReady) {
                // 保留旧 engineChannels/chanMode 给输出环；用 active 宽私有
                // scratch 推进一代，过渡输出静音，不跨代解释真实样本。
                if (haveActive) {
                    float transitionIn[256 * 8];
                    float transitionOut[256 * 8];
                    UINT32 left = framesToProcess;
                    while (left > 0) {
                        const UINT32 chunk = left > 256 ? 256 : left;
                        memset(transitionIn, 0, sizeof(transitionIn));
                        const int trc = aura_seh::ProcessGeometry(
                            g_vaio.fnProcessGeometry, g_vaio.pEngine,
                            transitionIn, transitionOut, (int)chunk,
                            &expectedGeometry);
                        if (trc < 0) {
                            InterlockedExchange(&g_vaio.engineFault, 1);
                        }
                        left -= chunk;
                    }
                }
                memset(g_vaio.scratchOut, 0,
                       (size_t)framesToProcess * wasapiChannels * sizeof(float));
                memset(g_vaio.scratchProcOut, 0,
                       (size_t)framesToProcess * safeEngineCh * sizeof(float));
                g_vaio.peakOut = 0.0;
                if (g_vaio.gate.enabled) g_vaio.gate.NoteOutput(0.0f);
            } else if (gateOn && g_vaio.gate.Tick((float)curPeakIn, (long long)framesToProcess)) {
                memset(g_vaio.scratchOut, 0, (size_t)framesToProcess * wasapiChannels * sizeof(float));
                memset(g_vaio.scratchProcOut, 0, (size_t)framesToProcess * safeEngineCh * sizeof(float));
                if (g_vaio.gate.enabled) g_vaio.gate.NoteOutput(0.0f);
                g_vaio.peakOut = 0.0;
            } else {
                // 1. 将驱动环输入重映射至引擎工作声道数（消除声道步进错位）
                // 离散模式走截断（不折叠，第四十六轮 S2）。
                if (g_vaio.chanMode == 1) {
                    VaioTruncateGather(g_vaio.scratchIn, inCh, g_vaio.scratchProcIn, safeEngineCh, (int)framesToProcess);
                } else {
                    RemapInterleavedAudio(g_vaio.scratchIn, inCh, g_vaio.scratchProcIn, safeEngineCh, (int)framesToProcess);
                }

                // 第三十九轮取证：引擎输入逐声道峰值保持（start 起算）。
                for (int f = 0; f < (int)framesToProcess; ++f) {
                    const float* spk = g_vaio.scratchProcIn + (size_t)f * safeEngineCh;
                    for (int c = 0; c < safeEngineCh && c < 8; ++c) {
                        const double a = fabs((double)spk[c]);
                        if (a > g_vaio.fxChInPk[c].load(std::memory_order_relaxed))
                            g_vaio.fxChInPk[c].store(a, std::memory_order_relaxed);
                    }
                }

                // 2. 21 项音效链处理（交织 float32，严格按 safeEngineCh 步进）
                const int prc = aura_seh::ProcessGeometry(
                    g_vaio.fnProcessGeometry, g_vaio.pEngine,
                    g_vaio.scratchProcIn, g_vaio.scratchProcOut,
                    (int)framesToProcess, &expectedGeometry);
                if (prc < 0) {
                    InterlockedExchange(&g_vaio.engineFault, 1);
                    memset(g_vaio.scratchProcOut, 0,
                           (size_t)framesToProcess * safeEngineCh *
                               sizeof(float));
                }

                // 3. 计算引擎真实输出峰值
                float curPeakOut = 0.0f;
                const int outSampleCount = (int)(framesToProcess * safeEngineCh);
                for (int s = 0; s < outSampleCount; ++s) {
                    float val = fabsf(g_vaio.scratchProcOut[s]);
                    if (val > curPeakOut) curPeakOut = val;
                }
                g_vaio.peakOut = (double)curPeakOut;
                // P3：记录引擎实际输出峰值，供下一块「尾音已衰完」判据（gated 时 0）。
                if (g_vaio.gate.enabled) g_vaio.gate.NoteOutput(curPeakOut);

                // 第三十九轮取证：引擎输出逐声道峰值保持（start 起算）。
                for (int f = 0; f < (int)framesToProcess; ++f) {
                    const float* spk = g_vaio.scratchProcOut + (size_t)f * safeEngineCh;
                    for (int c = 0; c < safeEngineCh && c < 8; ++c) {
                        const double a = fabs((double)spk[c]);
                        if (a > g_vaio.fxChOutPk[c].load(std::memory_order_relaxed))
                            g_vaio.fxChOutPk[c].store(a, std::memory_order_relaxed);
                    }
                }

                // 4. 将引擎输出重映射至 WASAPI 物理设备声道数
                // 离散模式走截断（引擎宽大于设备宽时多余声道丢弃）。
                if (g_vaio.chanMode == 1) {
                    VaioTruncateScatter(g_vaio.scratchProcOut, safeEngineCh, g_vaio.scratchOut, (int)wasapiChannels, (int)framesToProcess);
                } else {
                    RemapInterleavedAudio(g_vaio.scratchProcOut, safeEngineCh, g_vaio.scratchOut, (int)wasapiChannels, (int)framesToProcess);
                }
            }
        } else {
            RemapInterleavedAudio(g_vaio.scratchIn, inCh, g_vaio.scratchOut, (int)wasapiChannels, (int)framesToProcess);
            if (g_vaio.outputVaio) {
                RemapInterleavedAudio(g_vaio.scratchIn, inCh, g_vaio.scratchProcOut, safeEngineCh, (int)framesToProcess);
            }
        }

        // 旁路/无引擎路径只做了重映射：峰值与门控尾音仍须按最终输出更新，
        // 否则电平表会停在上一块的值、门控「尾音已衰完」判据也会失真。
        if (!enginePathRan) {
            float curPeakOut = 0.0f;
            const int outSampleCount = (int)(framesToProcess * wasapiChannels);
            for (int s = 0; s < outSampleCount; ++s) {
                const float val = fabsf(g_vaio.scratchOut[s]);
                if (val > curPeakOut) curPeakOut = val;
            }
            g_vaio.peakOut = (double)curPeakOut;
            if (g_vaio.gate.enabled) g_vaio.gate.NoteOutput(curPeakOut);
        }

        QueryPerformanceCounter(&t1);
        double pumpUs = (double)(t1.QuadPart - t0.QuadPart) * qpcToUs;
        if (pumpUs > g_vaio.maxPumpUs) g_vaio.maxPumpUs = pumpUs;

        // WIN-20：物理端点写出前按混音格式 dwChannelMask 把规范序
        // 转成 Windows 位序（8 宽 7.1 Surround 的 BL/BR 与 SL/SR
        // 对调；6 宽 5.1 back 同理；非 EXTENSIBLE 按宽度取规范掩码）。
        const float* physOut = g_vaio.scratchOut;
        {
            const int outCh = (int)wasapiChannels;
            if (outCh >= 1 && outCh <= 8 && g_vaio.scratchOutDev &&
                g_vaio.pMixFormat) {
                unsigned outMask = 0;
                if (g_vaio.pMixFormat->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
                    g_vaio.pMixFormat->cbSize >= 22) {
                    outMask = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(
                        g_vaio.pMixFormat)->dwChannelMask;
                }
                unsigned norm = chmap_mask_normalize(outCh, outMask);
                if (norm == 0) norm = chmap_mask_canonical(outCh);
                if (norm != 0) {
                    chmap_mask_remap(g_vaio.scratchOut, outCh,
                                     g_vaio.scratchOutDev, outCh, norm,
                                     (int)framesToProcess);
                    physOut = g_vaio.scratchOutDev;
                }
            }
        }
        // 写入输出（2×2 分流，r65 S2）：VAIO 出 = 处理后环为
        // 主路、物理端点仅镜像；WASAPI 出 = 物理端点主路——
        // r64 的主路静音门控退役，本格恒发声（§五对齐）。
        if (g_vaio.outputVaio) {
            WriteProcessedRingBlock(framesToProcess, safeEngineCh, outRate,
                                    ringRate, ringFmtKind, ringBits,
                                    ringValidBits, blockAlign);
            g_vaio.totalPumpedFrames += framesToProcess;
            renderFailRounds = 0;
            if (g_vaio.pRenderClient) {
                // 镜像渲染：同一处理后块（scratchOut 已按镜像宽
                // 适配）写物理端点；镜像失败不入主路死亡核算。
                BYTE* pDst = nullptr;
                const HRESULT hrw =
                    g_vaio.pRenderClient->GetBuffer(framesToProcess, &pDst);
                if (SUCCEEDED(hrw) && pDst) {
                    const int outSamples =
                        (int)(framesToProcess * wasapiChannels);
                    WriteFramesConverted(pDst, physOut, outSamples,
                                         outIsFloat, outBits);
                    g_vaio.pRenderClient->ReleaseBuffer(framesToProcess, 0);
                }
            }
            continue;
        }
        // 写入 WASAPI 物理输出缓冲区
        BYTE* pDst = nullptr;
        HRESULT hr = g_vaio.pRenderClient->GetBuffer(framesToProcess, &pDst);
        if (SUCCEEDED(hr) && pDst) {
            // 写侧与读侧对称（§1.2）：物理端点混音格式为 PCM 时
            // 必须转换，直接灌 float 字节是同一类格式误读。
            const int outSamples = (int)(framesToProcess * wasapiChannels);
            WriteFramesConverted(pDst, physOut, outSamples,
                                 outIsFloat, outBits);
            g_vaio.pRenderClient->ReleaseBuffer(framesToProcess, 0);
            // 帧数只计成功写出（细审 R-B 8）：旧实现在
            // GetBuffer 失败轮照常累加，frames 增长会掩盖
            // 端点半死状态、削弱 status 取证。
            g_vaio.totalPumpedFrames += framesToProcess;
            renderFailRounds = 0; // 健康轮：死亡核算清零
        } else {
            // GetBuffer 失败计入死亡核算：端点半死时 padding
            // 可读而写路全灭，正是要判出的形态（细审 R-B 1）。
            renderFailRounds++;
            if (FAILED(hr)) lastRenderHr = hr;
            if (renderFailRounds >= 400) {
                SetVaioNote(
                         "wasapi-output-lost: 0x%08lX", lastRenderHr);
                InterlockedExchange(&g_vaio.running, 0);
                break;
            }
        }
    }

    if (hMmcss) {
        AvRevertMmThreadCharacteristics(hMmcss);
    }
    return 0;
}

}  // namespace

int vaio_detect(char* out, int cap) {
    if (!out || cap <= 0) return -1;

    // 1. 驱动在场判定与版本/状态。
    // 第六轮项 1 定罪（WinDbg 实证）：桥运行期【禁止】打开/关闭
    // 控制设备——旧版驱动的 IRP_MJ_CLEANUP 只按进程判定便解映
    // 射，本函数的 CloseHandle 会拆掉泵线程正在读的环映射，泵
    // 下一次读共享头 Channels 即访问违例（auravaio_bridge
    // +0x6d51），整进程死亡；历轮「刷新设备闪退/开机闪退」同
    // 源。桥运行即驱动在场的活证：版本用 start 缓存、状态用
    // 环几何合成，不碰控制设备。驱动侧已按 FILE_OBJECT 归属
    // 修正 CLEANUP（ControlDevice.cpp），本口径为存量驱动的
    // 兜底防线，两侧任一生效即断链。
    AURA_VAIO_VERSION_INFO ver = {0};
    AURA_VAIO_STATUS_INFO st = {0};
    bool driverFound = false;
    if (InterlockedCompareExchange(&g_vaio.running, 0, 0) == 1) {
        driverFound = true;
        ver.DriverVersionMajor = g_vaio.drvVerMajor;
        ver.DriverVersionMinor = g_vaio.drvVerMinor;
        ver.DriverBuildNumber = g_vaio.drvVerBuild;
        ver.KmdfMajor = g_vaio.drvKmdfMajor;
        ver.KmdfMinor = g_vaio.drvKmdfMinor;
        ver.Track = (DWORD)g_vaio.drvTrack;
        st.SampleRate = g_vaio.ringSampleRate.load();
        st.Channels = g_vaio.ringChannels.load();
        st.BitsPerSample = g_vaio.ringBits.load();
    } else {
        HANDLE hDev = CreateFileW(
            AURA_VAIO_USER_DEVICE_PATH,
            GENERIC_READ | GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            nullptr,
            OPEN_EXISTING,
            FILE_ATTRIBUTE_NORMAL,
            nullptr
        );

        driverFound = (hDev != INVALID_HANDLE_VALUE);
        if (driverFound) {
            DWORD bytesRet = 0;
            DeviceIoControl(hDev, IOCTL_AURAVAIO_GET_VERSION, nullptr, 0, &ver, sizeof(ver), &bytesRet, nullptr);
            DeviceIoControl(hDev, IOCTL_AURAVAIO_GET_STATUS, nullptr, 0, &st, sizeof(st), &bytesRet, nullptr);
            CloseHandle(hDev);
        }
    }

    // 2. 枚举 WASAPI 物理渲染端点
    const HRESULT hrCoDetect =
        CoInitializeEx(nullptr, COINIT_MULTITHREADED);  // WIN-42 配平
    IMMDeviceEnumerator* pEnum = nullptr;
    HRESULT hr = CoCreateInstance(
        __uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
        __uuidof(IMMDeviceEnumerator), (void**)&pEnum
    );

    std::vector<std::pair<std::string, std::string>> endpoints;
    if (SUCCEEDED(hr) && pEnum) {
        IMMDeviceCollection* pCol = nullptr;
        if (SUCCEEDED(pEnum->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &pCol)) && pCol) {
            UINT count = 0;
            pCol->GetCount(&count);
            for (UINT i = 0; i < count; ++i) {
                IMMDevice* pDev = nullptr;
                if (FAILED(pCol->Item(i, &pDev)) || !pDev) continue;

                std::string devName;
                std::string devId;
                LPWSTR pStrId = nullptr;
                if (SUCCEEDED(pDev->GetId(&pStrId)) && pStrId) {
                    devId = WideToUtf8(pStrId);
                    CoTaskMemFree(pStrId);
                }

                IPropertyStore* pProp = nullptr;
                if (SUCCEEDED(pDev->OpenPropertyStore(STGM_READ, &pProp)) && pProp) {
                    PROPVARIANT var;
                    PropVariantInit(&var);
                    if (SUCCEEDED(pProp->GetValue(PKEY_Device_FriendlyName, &var)) && var.pwszVal) {
                        devName = WideToUtf8(var.pwszVal);
                    }
                    PropVariantClear(&var);
                    pProp->Release();
                }

                pDev->Release();

                // 排除驱动自身的虚拟输出端点（避免环回自激）
                if (!devName.empty() && !ContainsCI(devName, "AuraVAIO")) {
                    endpoints.push_back({devName, devId});
                }
            }
            pCol->Release();
        }
        pEnum->Release();
    }
    if (SUCCEEDED(hrCoDetect)) CoUninitialize();

    // 2b. 加载状态三态（2026-11-23）：控制设备可开（或桥在跑）
    // = ready；打不开时区分「装了但加载失败」与「未安装」——查
    // Root 枚举下自家硬件 ID（INF 的 Root\AuraVAIO /
    // Root\AuraVaioDriver，只匹配自家产品）的设备节点与 CM
    // 问题码，再以 AuraVAIO 端点在场（任意状态）兜底。
    const char* loadState = driverFound ? "ready" : "absent";
    ULONG loadProblem = 0;
    if (!driverFound) {
        bool nodePresent = false;
        HDEVINFO devs = SetupDiGetClassDevsW(
            nullptr, L"Root", nullptr, DIGCF_ALLCLASSES | DIGCF_PRESENT);
        if (devs != INVALID_HANDLE_VALUE) {
            SP_DEVINFO_DATA info = {};
            info.cbSize = sizeof(SP_DEVINFO_DATA);
            for (DWORD i = 0; SetupDiEnumDeviceInfo(devs, i, &info); ++i) {
                wchar_t hwids[512] = {};
                if (!SetupDiGetDeviceRegistryPropertyW(
                        devs, &info, SPDRP_HARDWAREID, nullptr,
                        reinterpret_cast<PBYTE>(hwids),
                        sizeof(hwids) - sizeof(wchar_t), nullptr)) {
                    continue;
                }
                bool ours = false;
                for (const wchar_t* hp = hwids; *hp;
                     hp += wcslen(hp) + 1) {
                    if (_wcsicmp(hp, L"Root\\AuraVAIO") == 0 ||
                        _wcsicmp(hp, L"Root\\AuraVaioDriver") == 0) {
                        ours = true;
                        break;
                    }
                }
                if (!ours) continue;
                nodePresent = true;
                ULONG cmStatus = 0, cmProblem = 0;
                if (CM_Get_DevNode_Status(&cmStatus, &cmProblem,
                                          info.DevInst, 0) == CR_SUCCESS) {
                    loadProblem = cmProblem;
                }
                break;
            }
            SetupDiDestroyDeviceInfoList(devs);
        }
        bool endpointPresent = false;
        if (!nodePresent) {
            // 本节在 detect 的 CoUninitialize 之后，COM 需自理。
            const HRESULT hrCo2 = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            IMMDeviceEnumerator* pEnum2 = nullptr;
            if (SUCCEEDED(CoCreateInstance(
                    __uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                    __uuidof(IMMDeviceEnumerator), (void**)&pEnum2)) &&
                pEnum2) {
                for (EDataFlow flow : {eRender, eCapture}) {
                    IMMDeviceCollection* pCol2 = nullptr;
                    if (SUCCEEDED(pEnum2->EnumAudioEndpoints(
                            flow, DEVICE_STATEMASK_ALL, &pCol2)) &&
                        pCol2) {
                        UINT cnt2 = 0;
                        pCol2->GetCount(&cnt2);
                        for (UINT i = 0; i < cnt2 && !endpointPresent;
                             ++i) {
                            IMMDevice* pDev2 = nullptr;
                            if (FAILED(pCol2->Item(i, &pDev2)) || !pDev2)
                                continue;
                            IPropertyStore* pProp2 = nullptr;
                            if (SUCCEEDED(pDev2->OpenPropertyStore(
                                    STGM_READ, &pProp2)) &&
                                pProp2) {
                                PROPVARIANT var2;
                                PropVariantInit(&var2);
                                if (SUCCEEDED(pProp2->GetValue(
                                        PKEY_Device_FriendlyName,
                                        &var2)) &&
                                    var2.pwszVal &&
                                    ContainsCI(WideToUtf8(var2.pwszVal),
                                               "AuraVAIO")) {
                                    endpointPresent = true;
                                }
                                PropVariantClear(&var2);
                                pProp2->Release();
                            }
                            pDev2->Release();
                        }
                        pCol2->Release();
                    }
                }
                pEnum2->Release();
            }
            if (SUCCEEDED(hrCo2)) CoUninitialize();
        }
        if (nodePresent || endpointPresent) loadState = "failed";
    }

    // 卸载后驱动镜像仍驻留内存时，SCM 里 AuraVaioDriver 服务会留到
    // 重启才删除；设备节点/端点已消失（loadState=absent）而服务仍在
    // = 卸载已落盘、等待重启。加载失败（节点仍在）不能误判成需重启。
    bool servicePresent = false;
    if (!driverFound && strcmp(loadState, "absent") == 0) {
        SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
        if (scm) {
            SC_HANDLE svc =
                OpenServiceW(scm, L"AuraVaioDriver", SERVICE_QUERY_STATUS);
            if (svc) {
                servicePresent = true;
                CloseServiceHandle(svc);
            }
            CloseServiceHandle(scm);
        }
    }
    const bool rebootPending = !driverFound && servicePresent;
    const unsigned long long uptimeMs = GetTickCount64();

    // 3. 构建输出 JSON
    // 全面复审 S5（VAIO-9)：运行支的 st 是合成值（不碰控制设备）、
    // ActiveRender/Capture 恒 0——与「真无活跃流」不可分辨。此前
    // 照常输出两键误导判读；运行支改为整键省略，消费端缺键即知
    // 「运行中未探测」，非运行支仍输出驱动真值。
    const bool bridgeRunning =
        InterlockedCompareExchange(&g_vaio.running, 0, 0) == 1;
    int n = _snprintf_s(
        out, (size_t)cap, _TRUNCATE,
        "{\"found\":%s,\"driverVersion\":\"%lu.%lu.%lu\",\"track\":\"%s\",\"kmdf\":\"%lu.%lu\","
        "\"sampleRate\":%lu,\"channels\":%lu,\"bits\":%lu,\"loadState\":\"%s\",\"loadProblem\":%lu,"
        "\"rebootPending\":%s,\"uptimeMs\":%llu",
        driverFound ? "true" : "false",
        ver.DriverVersionMajor, ver.DriverVersionMinor, ver.DriverBuildNumber,
        (ver.Track == 1) ? "modern" : "legacy",
        ver.KmdfMajor, ver.KmdfMinor,
        st.SampleRate ? st.SampleRate : 48000,
        st.Channels ? st.Channels : 2,
        st.BitsPerSample ? st.BitsPerSample : 32,
        loadState,
        loadProblem,
        rebootPending ? "true" : "false",
        uptimeMs
    );
    if (n < 0) return -1;
    if (!bridgeRunning) {
        const int w = _snprintf_s(
            out + n, (size_t)(cap - n), _TRUNCATE,
            ",\"activeRender\":%lu,\"activeCapture\":%lu",
            st.ActiveRenderStreams, st.ActiveCaptureStreams);
        if (w < 0 || w >= cap - n) return -1;
        n += w;
    }
    {
        const int w = _snprintf_s(out + n, (size_t)(cap - n), _TRUNCATE,
                                  ",\"endpoints\":[");
        if (w < 0 || w >= cap - n) return -1;
        n += w;
    }

    for (size_t i = 0; i < endpoints.size(); ++i) {
        char epNameEsc[1024] = {0};
        EscapeJsonA(endpoints[i].first, epNameEsc, sizeof(epNameEsc));
        const int w = _snprintf_s(
            out + n, (size_t)(cap - n), _TRUNCATE,
            "%s{\"name\":\"%s\",\"id\":\"%s\"}",
            (i ? "," : ""), epNameEsc, endpoints[i].second.c_str()
        );
        if (w < 0 || w >= cap - n) return -1;
        n += w;
    }

    const int w = _snprintf_s(out + n, (size_t)(cap - n), _TRUNCATE, "]}");
    if (w < 0 || w >= cap - n) return -1;
    n += w;

    return n;
}

int vaio_stop();

int vaio_start(const char* engine_dll, const char* params_json, const char* output_endpoint_substr,
               int monitor_mirror, int output_vaio) {
    /* [五域 T16] 启动占位用 CAS：原实现两次并发 start 都能通过 running==0。
       占位后任何失败出口由 RAII 守卫释放；成功路径 running=1 后再清。 */
    if (InterlockedCompareExchange(&g_vaio.starting, 1, 0) != 0) return -2;
    struct StartingRelease {
        ~StartingRelease() { InterlockedExchange(&g_vaio.starting, 0); }
    } startingRelease;
    std::lock_guard<std::recursive_mutex> lifeLock(g_vaioLifecycleMutex);
    if (g_vaioPluginQuarantine.load(std::memory_order_acquire)) {
        // H4：上次 stop 因插件控制锁忙而 quarantine；先重试 stop 回收
        // 引擎/环并清 flag，成功后再继续启动（失败保持 quarantine）。
        const int stopRc = vaio_stop();
        if (stopRc != 0 ||
            g_vaioPluginQuarantine.load(std::memory_order_acquire)) {
            SetVaioNote(
                     "bridge-quarantined: stop rc=%d", stopRc);
            return -7;
        }
    }
    if (InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;  // 幂等成功

    // 复位状态
    memset(&g_vaio.tc, 0, sizeof(g_vaio.tc));
    g_vaio.userBypass = 0;
    InterlockedExchange(&g_vaio.engineFault, 0);
    // 本地监听门（2026-11-23 B 案）：start 配置即决议，无运行期状态。
    g_vaio.monitorEnabled = (monitor_mirror != 0);
    // 2×2 输出轴（r65 S2）：start 配置即决议。
    g_vaio.outputVaio = (output_vaio != 0);
    g_vaio.totalPumpedFrames = 0;
    g_vaio.peakIn = 0.0;
    g_vaio.peakOut = 0.0;
    g_vaio.maxPumpUs = 0.0;
    g_vaio.startRc = -99;
    SetVaioNote("");
    g_vaio.requestedEndpoint =
        (output_endpoint_substr && *output_endpoint_substr)
            ? output_endpoint_substr
            : "";
    g_vaio.fallbackReason.clear();
    g_vaio.endpointFallback = false;
    g_vaio.paramsApplied = 0;
    g_vaio.paramsFailed = 0;
    /* [五域 T17] countMode/manualChannels/engineChannels 的复位已移到
       ApplyParamsString 之前（见 §7 处）：在校验失败的出口不再改动
       可回读状态，失败重试时所见即上次稳定值。 */
    g_vaio.geometryIntents.Clear();
    // S4 取证复位（泵线程启动后重新采集本会话的首块证据）。
    g_vaio.fxDone.store(0, std::memory_order_release);
    InterlockedExchange(&g_vaio.fmtResyncs, 0);
    InterlockedExchange(&g_vaio.cursorResets, 0);
    InterlockedExchange(&g_vaio.overrunDrops, 0);
    InterlockedExchange(&g_vaio.phaseResyncs, 0);
    InterlockedExchange(&g_vaio.phaseSkew, 0);
    // S3b 帧相位自愈复位（每 start 从未换相位状态开始）。
    InterlockedExchange(&g_vaio.phaseFlips, 0);
    g_vaio.ringPhaseShift = 0;
    g_vaio.phaseVote = 0;
    g_vaio.fxPeak.store(0, std::memory_order_relaxed);
    g_vaio.fxMeanAbs.store(0, std::memory_order_relaxed);
    g_vaio.fxPeakShift.store(-1, std::memory_order_relaxed);
    g_vaio.fxMeanAbsShift.store(-1, std::memory_order_relaxed);
    g_vaio.fxRawHex[0].store(0, std::memory_order_relaxed);
    g_pluginMirror.Reset();  // 新会话：等 App 侧 start 后按当前会话重放

    // 1. 打开内核驱动控制设备
    g_vaio.hControlDev = CreateFileW(
        AURA_VAIO_USER_DEVICE_PATH,
        GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE,
        nullptr,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        nullptr
    );

    if (g_vaio.hControlDev == INVALID_HANDLE_VALUE) {
        SetVaioNote( "open-control-dev-failed: %lu", GetLastError());
        g_vaio.startRc = -1;
        return -1;
    }

    // 1b. 驱动版本在 start 的同一句柄上查一次并缓存（detect
    // 运行期免开控制设备的配套，第六轮项 1）。
    {
        AURA_VAIO_VERSION_INFO ver = {0};
        DWORD vret = 0;
        if (DeviceIoControl(g_vaio.hControlDev, IOCTL_AURAVAIO_GET_VERSION,
                             nullptr, 0, &ver, sizeof(ver), &vret, nullptr)) {
            g_vaio.drvVerMajor = ver.DriverVersionMajor;
            g_vaio.drvVerMinor = ver.DriverVersionMinor;
            g_vaio.drvVerBuild = ver.DriverBuildNumber;
            g_vaio.drvKmdfMajor = ver.KmdfMajor;
            g_vaio.drvKmdfMinor = ver.KmdfMinor;
            g_vaio.drvTrack = ver.Track;
        }
    }

    // 2. 映射共享环形缓冲区
    AURA_VAIO_MAP_REQUEST mapReq = {0};
    AURA_VAIO_MAP_RESPONSE mapResp = {0};
    DWORD bytesRet = 0;
    BOOL ok = DeviceIoControl(
        g_vaio.hControlDev,
        IOCTL_AURAVAIO_MAP_SHARED_RING,
        &mapReq, sizeof(mapReq),
        &mapResp, sizeof(mapResp),
        &bytesRet,
        nullptr
    );

    if (!ok || mapResp.UserAddress == nullptr) {
        SetVaioNote( "map-shared-ring-failed: %lu", GetLastError());
        UnmapAndCloseRing();
        g_vaio.startRc = -2;
        return -2;
    }

    g_vaio.pMappedRing = mapResp.UserAddress;
    g_vaio.pRingHeader = reinterpret_cast<PAURA_VAIO_SHARED_HEADER>(mapResp.UserAddress);
    // 录制端点静音（2026-11-23 A 案）：桥在场期间驱动录制读端
    // 喂静音——VAIO 麦克风端点不再回放处理前的原始渲染流。
    // 拆映射前由 UnmapAndCloseRing 清 0，桥进程崩溃由驱动
    // Cleanup 兜底清 0；旧驱动不读此字段（原 Reserved），无感。
    g_vaio.pRingHeader->CaptureMuted = 1;
    if (g_vaio.outputVaio) {
        // 2×2 S2：映射处理后环并把录制源切到处理后环。旧驱动无
        // 此 IOCTL → 明确失败（App 侧回落口径见 S4），不带病运行。
        AURA_VAIO_MAP_REQUEST procReq = {0};
        AURA_VAIO_MAP_RESPONSE procResp = {0};
        DWORD procRet = 0;
        const BOOL pok = DeviceIoControl(
            g_vaio.hControlDev,
            IOCTL_AURAVAIO_MAP_PROCESSED_RING,
            &procReq, sizeof(procReq),
            &procResp, sizeof(procResp),
            &procRet,
            nullptr
        );
        if (!pok || procResp.UserAddress == nullptr) {
            SetVaioNote(
                     "map-processed-ring-failed: %lu", GetLastError());
            UnmapAndCloseRing();
            g_vaio.startRc = -14;
            return -14;
        }
        g_vaio.pProcMapped = procResp.UserAddress;
        g_vaio.pProcHeader =
            reinterpret_cast<PAURA_VAIO_SHARED_HEADER>(procResp.UserAddress);
        g_vaio.pProcPayload = (BYTE*)procResp.UserAddress +
            (procResp.HeaderSizeBytes ? procResp.HeaderSizeBytes
                                      : g_vaio.pProcHeader->DataOffsetBytes);
        g_vaio.procDataSize = procResp.DataSizeBytes
                                  ? procResp.DataSizeBytes
                                  : g_vaio.pProcHeader->DataSizeBytes;
        g_vaio.procBlockAlign = procResp.BlockAlign
                                    ? procResp.BlockAlign
                                    : g_vaio.pProcHeader->BlockAlign;
        g_vaio.procBytesWritten = g_vaio.pProcHeader->TotalBytesWritten;
        g_vaio.procPhase = 0.0;
        g_vaio.pRingHeader->CaptureSource = AURA_VAIO_CAPTURE_PROCESSED;
        g_vaio.pRingHeader->CaptureMuted = 0;
    } else {
        // WASAPI 输出时：VAIO 麦克风端点必须静音（只有 VAIO 输入 + VAIO 输出时，麦克风才输出处理后的音频）
        g_vaio.pRingHeader->CaptureSource = AURA_VAIO_CAPTURE_MUTED;
        g_vaio.pRingHeader->CaptureMuted = 1;
    }
    g_vaio.pRingPayload = (BYTE*)mapResp.UserAddress +
        (mapResp.HeaderSizeBytes ? mapResp.HeaderSizeBytes
                                 : g_vaio.pRingHeader->DataOffsetBytes);
    // 工作几何以 MAP 应答的内核真值为准（第四轮项 3 / DRV-03 口径）：
    // 此前读共享头副本——头由内核在格式变更时同锁同写、实践中不
    // 分歧，但应答是 IOCTL 当场从内核全局读出的权威值；头字段留
    // 档进 hdr* 供 status 对照，应答缺字段时仍回落头值/常数。
    g_vaio.hdrChannels = g_vaio.pRingHeader->Channels;
    g_vaio.hdrSampleRate = g_vaio.pRingHeader->SampleRate;
    g_vaio.hdrBits = g_vaio.pRingHeader->BitsPerSample;
    g_vaio.hdrFmtKind = g_vaio.pRingHeader->FormatKind;
    g_vaio.hdrValidBits = g_vaio.pRingHeader->ValidBitsPerSample;
    g_vaio.hdrChannelMask = g_vaio.pRingHeader->ChannelMask;
    g_vaio.ringDataSize = mapResp.DataSizeBytes ? mapResp.DataSizeBytes
                                                 : g_vaio.pRingHeader->DataSizeBytes;
    g_vaio.ringChannels = mapResp.Channels ? mapResp.Channels
                                           : (g_vaio.hdrChannels.load() ? g_vaio.hdrChannels.load() : 2);
    if (!ValidChannelCount(g_vaio.ringChannels.load())) {
        SetVaioNote(
                 "ring-channels-out-of-range: %lu",
                 g_vaio.ringChannels.load());
        UnmapAndCloseRing();
        g_vaio.startRc = -13;
        return -13;
    }
    g_vaio.ringSampleRate = mapResp.SampleRate
                                ? mapResp.SampleRate
                                : (g_vaio.hdrSampleRate.load() ? g_vaio.hdrSampleRate.load() : 48000);
    g_vaio.ringBits = mapResp.BitsPerSample
                          ? mapResp.BitsPerSample
                          : (g_vaio.hdrBits.load() ? g_vaio.hdrBits.load() : 32);
    g_vaio.ringChannelMask = chmap_mask_normalize(
        (int)g_vaio.ringChannels.load(), g_vaio.hdrChannelMask.load());
    // 格式升级一期：MAP 应答尾部追加的类别/有效位深仅当返回字节数
    // 覆盖新结构时才采信（旧驱动回短应答）；缺失则回落共享头字段，
    // 再缺（旧驱动）为 0 = 转换层按位深推断。
    const bool mapHasFmt = bytesRet >= sizeof(AURA_VAIO_MAP_RESPONSE);
    g_vaio.ringFmtKind = (mapHasFmt && mapResp.FormatKind != 0)
                             ? mapResp.FormatKind
                             : g_vaio.hdrFmtKind;
    g_vaio.ringValidBits = mapHasFmt ? mapResp.ValidBitsPerSample
                                     : g_vaio.hdrValidBits;
    g_vaio.ringBlockAlign = mapResp.BlockAlign
                                ? mapResp.BlockAlign
                                : (g_vaio.pRingHeader->BlockAlign
                                       ? g_vaio.pRingHeader->BlockAlign
                                       : (g_vaio.ringChannels.load() * (g_vaio.ringBits.load() >= 8 ? g_vaio.ringBits.load() / 8 : sizeof(float))));

    // 3. 动态加载 auradsp_engine.dll
    std::wstring used;
    const std::string hint = (engine_dll && *engine_dll) ? engine_dll : "";
    g_vaio.hEngineMod = vmcore::TryLoadEngine(hint, used);
    if (!used.empty()) g_vaio.enginePath = used;

    FnEngAbi engAbiFn = nullptr;
    unsigned engAbi = 0;
    if (g_vaio.hEngineMod) {
        g_vaio.fnCreate = (FnEngCreate)GetProcAddress(g_vaio.hEngineMod, "auradsp_create");
        g_vaio.fnProcessGeometry = (FnEngProcessGeometry)GetProcAddress(
            g_vaio.hEngineMod, "auradsp_process_geometry");
        g_vaio.fnRequestGeometry = (decltype(g_vaio.fnRequestGeometry))GetProcAddress(
            g_vaio.hEngineMod, "auradsp_request_geometry");
        g_vaio.fnGetActiveGeometry = (decltype(g_vaio.fnGetActiveGeometry))GetProcAddress(
            g_vaio.hEngineMod, "auradsp_get_active_geometry");
        g_vaio.fnDestroy = (FnEngDestroy)GetProcAddress(g_vaio.hEngineMod, "auradsp_destroy");
        g_vaio.fnSetParam = (FnEngSetParam)GetProcAddress(g_vaio.hEngineMod, "auradsp_set_param");
        g_vaio.fnGetParam = (FnEngGetParam)GetProcAddress(g_vaio.hEngineMod, "auradsp_get_param");
        g_vaio.fnVizRead = (FnEngVizRead)GetProcAddress(g_vaio.hEngineMod, "auradsp_viz_read");
        // ENG-03 可选导出：旧引擎缺失时 fnStreamBoundary 保持 nullptr，
        // test_start 跳过流边界通知，不入下方必备门。
        g_vaio.fnStreamBoundary = (FnEngStreamBoundary)GetProcAddress(
            g_vaio.hEngineMod, "auradsp_stream_boundary");
        g_vaio.fnHrtfLoad = (FnEngHrtfLoad)GetProcAddress(
            g_vaio.hEngineMod, "auradsp_hrtf_load");
        g_vaio.fnHrtfClear = (FnEngHrtfClear)GetProcAddress(
            g_vaio.hEngineMod, "auradsp_hrtf_clear");
        // [PATCHED-AuraDSP P-028 §7-2] 加载后强校验引擎 ABI（auradsp_abi 缺失也算不兼容）
        engAbiFn = (FnEngAbi)GetProcAddress(g_vaio.hEngineMod, "auradsp_abi");
        engAbi = engAbiFn ? engAbiFn() : 0;
        if (engAbiFn && engAbi != vmcore::kEngineAbiExpected)
            SetVaioNote(
                     "engine-abi-mismatch: bridge=%u engine=%u",
                     vmcore::kEngineAbiExpected, engAbi);
        g_pluginFns.Resolve(g_vaio.hEngineMod);
    }

    if (!g_vaio.hEngineMod || !g_vaio.fnCreate || !g_vaio.fnProcessGeometry ||
        !g_vaio.fnDestroy || !g_vaio.fnRequestGeometry ||
        !g_vaio.fnGetActiveGeometry || !engAbiFn ||
        engAbi != vmcore::kEngineAbiExpected) {
        if (!engAbiFn || engAbi == vmcore::kEngineAbiExpected)
            SetVaioNote( "engine-load-failed");
        UnmapAndCloseRing();
        DestroyEngine();
        g_vaio.startRc = -3;
        return -3;
    }

    // 4. 初始化 WASAPI 物理音频播放端点
    // 2×2 S2：VAIO 出且镜像关时无物理端点（else 分支定输出几何）；
    // VAIO 出 + 镜像开时本块照常打开镜像目标设备。
    const bool needWasapi = !g_vaio.outputVaio || g_vaio.monitorEnabled;
    if (needWasapi) {
    g_vaio.comInitHr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    HRESULT hr = CoCreateInstance(
        __uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
        __uuidof(IMMDeviceEnumerator), (void**)&g_vaio.pEnum
    );

    if (FAILED(hr) || !g_vaio.pEnum) {
        SetVaioNote( "wasapi-co-create-failed: 0x%08lX", hr);
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();  // WIN-42：配平本轮 CoInitializeEx
        g_vaio.startRc = -4;
        return -4;
    }

    // 匹配物理音频端点
    IMMDevice* pFoundDev = nullptr;
    std::string matchedName;
    const bool hasRequestedEndpoint =
        output_endpoint_substr && *output_endpoint_substr;
    bool requestedEndpointMatched = false;

    if (hasRequestedEndpoint) {
        IMMDeviceCollection* pCol = nullptr;
        if (SUCCEEDED(g_vaio.pEnum->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &pCol)) && pCol) {
            UINT count = 0;
            pCol->GetCount(&count);
            for (UINT i = 0; i < count; ++i) {
                IMMDevice* pDev = nullptr;
                if (FAILED(pCol->Item(i, &pDev)) || !pDev) continue;

                IPropertyStore* pProp = nullptr;
                std::string nm;
                if (SUCCEEDED(pDev->OpenPropertyStore(STGM_READ, &pProp)) && pProp) {
                    PROPVARIANT var;
                    PropVariantInit(&var);
                    if (SUCCEEDED(pProp->GetValue(PKEY_Device_FriendlyName, &var)) && var.pwszVal) {
                        nm = WideToUtf8(var.pwszVal);
                    }
                    PropVariantClear(&var);
                    pProp->Release();
                }

                if (!nm.empty() && ContainsCI(nm, output_endpoint_substr) && !ContainsCI(nm, "AuraVAIO")) {
                    pFoundDev = pDev;
                    matchedName = nm;
                    requestedEndpointMatched = true;
                    break;
                }
                pDev->Release();
            }
            pCol->Release();
        }
    }

    if (!pFoundDev) {
        // 使用系统默认控制台渲染端点
        hr = g_vaio.pEnum->GetDefaultAudioEndpoint(eRender, eConsole, &pFoundDev);
        if (SUCCEEDED(hr) && pFoundDev) {
            IPropertyStore* pProp = nullptr;
            if (SUCCEEDED(pFoundDev->OpenPropertyStore(STGM_READ, &pProp)) && pProp) {
                PROPVARIANT var;
                PropVariantInit(&var);
                if (SUCCEEDED(pProp->GetValue(PKEY_Device_FriendlyName, &var)) && var.pwszVal) {
                    matchedName = WideToUtf8(var.pwszVal);
                }
                PropVariantClear(&var);
                pProp->Release();
            }
            // 若默认端点已被设成了 AuraVAIO 自己，寻找第一个非 AuraVAIO 的物理端点
            if (ContainsCI(matchedName, "AuraVAIO")) {
                pFoundDev->Release();
                pFoundDev = nullptr;
                IMMDeviceCollection* pCol = nullptr;
                if (SUCCEEDED(g_vaio.pEnum->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &pCol)) && pCol) {
                    UINT count = 0;
                    pCol->GetCount(&count);
                    for (UINT i = 0; i < count; ++i) {
                        IMMDevice* pDev = nullptr;
                        if (FAILED(pCol->Item(i, &pDev)) || !pDev) continue;
                        IPropertyStore* pProp2 = nullptr;
                        std::string nm;
                        if (SUCCEEDED(pDev->OpenPropertyStore(STGM_READ, &pProp2)) && pProp2) {
                            PROPVARIANT var;
                            PropVariantInit(&var);
                            if (SUCCEEDED(pProp2->GetValue(PKEY_Device_FriendlyName, &var)) && var.pwszVal) {
                                nm = WideToUtf8(var.pwszVal);
                            }
                            PropVariantClear(&var);
                            pProp2->Release();
                        }
                        if (!nm.empty() && !ContainsCI(nm, "AuraVAIO")) {
                            pFoundDev = pDev;
                            matchedName = nm;
                            break;
                        }
                        pDev->Release();
                    }
                    pCol->Release();
                }
            }
        }
    }

    if (pFoundDev && hasRequestedEndpoint && !requestedEndpointMatched) {
        // WIN-41（2026-12-28）：请求的端点未匹配，已回落到默认/首个
        // 非 AuraVAIO 物理端点；状态 JSON 与界面提示据此告知用户。
        g_vaio.endpointFallback = true;
        g_vaio.fallbackReason = "requested-endpoint-not-found";
    }

    if (!pFoundDev) {
        SetVaioNote( "no-physical-render-endpoint-found");
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -5;
        return -5;
    }

    g_vaio.pOutDevice = pFoundDev;
    g_vaio.outEndpointName = matchedName;

    // 激活 IAudioClient
    hr = g_vaio.pOutDevice->Activate(
        __uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void**)&g_vaio.pAudioClient
    );

    if (FAILED(hr) || !g_vaio.pAudioClient) {
        SetVaioNote( "activate-audioclient-failed: 0x%08lX", hr);
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -6;
        return -6;
    }

    hr = g_vaio.pAudioClient->GetMixFormat(&g_vaio.pMixFormat);
    if (FAILED(hr) || !g_vaio.pMixFormat) {
        SetVaioNote( "get-mix-format-failed: 0x%08lX", hr);
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -7;
        return -7;
    }

    g_vaio.wasapiSampleRate = g_vaio.pMixFormat->nSamplesPerSec > 0 ? g_vaio.pMixFormat->nSamplesPerSec : 48000;
    g_vaio.wasapiChannels = g_vaio.pMixFormat->nChannels > 0 ? g_vaio.pMixFormat->nChannels : 2;
    if (!ValidChannelCount(g_vaio.wasapiChannels.load())) {
        SetVaioNote(
                 "wasapi-channels-out-of-range: %u",
                 (unsigned)g_vaio.wasapiChannels.load());
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -14;
        return -14;
    }

    // 混音格式分类（§1.2 写侧，口径见 ClassifyMixFormat）：不
    // 支持的格式在启动期明确失败，不再带病灌字节。
    {
        DWORD tag = 0;
        WORD fmtBits = 0;
        if (!ClassifyMixFormat(g_vaio.pMixFormat, &g_vaio.wasapiIsFloat,
                               &g_vaio.wasapiBits, &tag, &fmtBits)) {
            SetVaioNote(
                     "wasapi-mix-format-unsupported: tag=0x%04lX bits=%u",
                     (unsigned long)tag, (unsigned)fmtBits);
            UnmapAndCloseRing();
            DestroyEngine();
            DestroyWasapi();
            g_vaio.startRc = -13;
            return -13;
        }
    }

    REFERENCE_TIME bufferDuration = 200000; // 20ms
    /* D3：事件驱动。缓冲只有 20ms，而 Sleep(1)/Sleep(2) 的实际唤醒粒度是
     * 1~15.6ms —— 睡过头即欠载，且代码里看不出来。改为让 WASAPI 在每周期
     * 消费完时置位事件，唤醒延迟由音频引擎保证（见 vaio_pump_wait.h 的说明）。 */
    hr = g_vaio.pAudioClient->Initialize(
        AUDCLNT_SHAREMODE_SHARED,
        AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
        bufferDuration,
        0,
        g_vaio.pMixFormat,
        nullptr
    );

    if (FAILED(hr)) {
        SetVaioNote( "init-audioclient-failed: 0x%08lX", hr);
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -8;
        return -8;
    }

    /* 事件必须在 Start 之前挂上，否则 EVENTCALLBACK 模式 Initialize 后
     * 直接 Start 会失败（AUDCLNT_E_EVENTHANDLE_NOT_SET）。 */
    g_vaio.hAudioEvent = CreateEventW(nullptr, FALSE /*auto-reset*/, FALSE, nullptr);
    if (!g_vaio.hAudioEvent) {
        SetVaioNote( "create-audio-event-failed: %lu", GetLastError());
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -9;
        return -9;
    }
    hr = g_vaio.pAudioClient->SetEventHandle(g_vaio.hAudioEvent);
    if (FAILED(hr)) {
        SetVaioNote( "set-event-handle-failed: 0x%08lX", hr);
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();  // 内含 CloseHandle(hAudioEvent)
        g_vaio.startRc = -10;
        return -10;
    }

    hr = g_vaio.pAudioClient->GetBufferSize(&g_vaio.wasapiBufferFrames);
    if (FAILED(hr) || g_vaio.wasapiBufferFrames == 0) {
        g_vaio.wasapiBufferFrames = (UINT32)(g_vaio.wasapiSampleRate * 0.02);
    }

    hr = g_vaio.pAudioClient->GetService(
        __uuidof(IAudioRenderClient), (void**)&g_vaio.pRenderClient
    );

    if (FAILED(hr) || !g_vaio.pRenderClient) {
        SetVaioNote( "get-render-client-failed: 0x%08lX", hr);
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        // 全面复审 S5（VAIO-10)：startRc -9/-10 此前与上方事件句柄
        // 两步同号、按码无法定位失败步——本步起改 -11/-12 唯一化。
        g_vaio.startRc = -11;
        return -11;
    }
    } else {
        // VAIO 出且镜像关：输出几何跟随驱动环——引擎按环率创建、
        // 泵环时钟自驱、处理后环即主路（见泵无客户端分支）。
        g_vaio.wasapiSampleRate =
            g_vaio.ringSampleRate.load() ? g_vaio.ringSampleRate.load() : 48000;
        g_vaio.wasapiChannels = g_vaio.ringChannels.load() ? g_vaio.ringChannels.load() : 2;
        g_vaio.wasapiBufferFrames = 512;
        // 泵的无数据等待走 WaitAudioPeriod（D3：泵内零 Sleep）——
        // 无 WASAPI 周期信号可等，建一个永不置位的事件仅作带上界
        // 的等待句柄（DestroyWasapi 统一回收 hAudioEvent）。
        g_vaio.hAudioEvent = CreateEventW(nullptr, FALSE, FALSE, nullptr);
        if (!g_vaio.hAudioEvent) {
            SetVaioNote(
                     "create-audio-event-failed: %lu", GetLastError());
            UnmapAndCloseRing();
            g_vaio.startRc = -9;
            return -9;
        }
    }

    // 5. 创建 DSP 引擎 handle (采样率按物理输出采样率或 VAIO 采样率对齐)
    const float engineSr = (float)g_vaio.wasapiSampleRate.load();
    g_vaio.pEngine = g_vaio.fnCreate(engineSr, 2048);
    if (!g_vaio.pEngine) {
        SetVaioNote( "engine-create-failed");
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -12;  // VAIO-10：与 SetEventHandle 的 -10 分号
        return -12;
    }
    g_vaioEngineOk.store(true, std::memory_order_release);
    ApplyHrtfToEngine(g_vaio.pEngine);

    auradsp_geometry initialActive{0, 0, 0};
    if (!g_vaio.fnGetActiveGeometry ||
        aura_seh::GetActiveGeometry(g_vaio.fnGetActiveGeometry, g_vaio.pEngine,
                                    &initialActive) != 1 ||
        !aurahost::ValidGeometry({initialActive.generation, initialActive.channels,
                                  initialActive.mode})) {
        SetVaioNote( "engine-geometry-query-failed");
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -12;
        return -12;
    }
    g_vaio.requestedGeometry.Reset();
    if (!g_vaio.requestedGeometry.Publish({initialActive.generation,
                                           initialActive.channels,
                                           initialActive.mode})) {
        SetVaioNote( "engine-geometry-publish-failed");
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -12;
        return -12;
    }
    g_vaio.engineChannels = initialActive.channels;
    g_vaio.chanMode = initialActive.mode;
    // 手动档位由 §7.1 依 countMode 决议（此处不再重复请求）。
    const int32_t initCh = (int32_t)(g_vaio.ringChannels.load() > 0 ? g_vaio.ringChannels.load() : 2);
    SetEngineChannels(initCh);

    // 6. 预分配 RT 临时缓冲 (4096 帧 * 8 声道 float32)
    const size_t scratchBytes = (size_t)VaioBridgeCtl::kMaxFrames * 8 * sizeof(float);
    g_vaio.scratchIn = (float*)malloc(scratchBytes);
    g_vaio.scratchOut = (float*)malloc(scratchBytes);
    g_vaio.scratchOutDev = (float*)malloc(scratchBytes);
    g_vaio.scratchProcIn = (float*)malloc(scratchBytes);
    g_vaio.scratchProcOut = (float*)malloc(scratchBytes);
    g_vaio.scratchRing = (float*)malloc(scratchBytes);
    g_vaio.scratchRaw = (BYTE*)malloc(scratchBytes);
    if (!g_vaio.scratchIn || !g_vaio.scratchOut || !g_vaio.scratchOutDev ||
        !g_vaio.scratchProcIn || !g_vaio.scratchProcOut ||
        !g_vaio.scratchRing || !g_vaio.scratchRaw) {
        SetVaioNote( "malloc-scratch-failed");
        FreeScratchBuffers();
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -11;
        return -11;
    }
    memset(g_vaio.scratchIn, 0, scratchBytes);
    memset(g_vaio.scratchOut, 0, scratchBytes);
    memset(g_vaio.scratchOutDev, 0, scratchBytes);
    memset(g_vaio.scratchProcIn, 0, scratchBytes);
    memset(g_vaio.scratchProcOut, 0, scratchBytes);
    memset(g_vaio.scratchRing, 0, scratchBytes);
    memset(g_vaio.scratchRaw, 0, scratchBytes);
    if (g_vaio.outputVaio) {
        // 处理后环生产暂存（同 scratch 口径：4096 帧 × 8 声道）。
        g_vaio.scratchProcRate = (float*)malloc(scratchBytes);
        g_vaio.scratchProcRing = (float*)malloc(scratchBytes);
        g_vaio.scratchProcRaw = (BYTE*)malloc(scratchBytes);
        if (!g_vaio.scratchProcRate || !g_vaio.scratchProcRing ||
            !g_vaio.scratchProcRaw) {
            SetVaioNote( "malloc-scratch-failed");
            FreeScratchBuffers();
            UnmapAndCloseRing();
            DestroyEngine();
            DestroyWasapi();
            g_vaio.startRc = -11;
            return -11;
        }
        memset(g_vaio.scratchProcRate, 0, scratchBytes);
        memset(g_vaio.scratchProcRing, 0, scratchBytes);
        memset(g_vaio.scratchProcRaw, 0, scratchBytes);
    }
    // 第三十九轮取证：逐声道峰值保持随 start 清零（单次起桥一轮观测）。
    for (int c = 0; c < 8; ++c) {
        g_vaio.fxChInPk[c].store(0, std::memory_order_relaxed);
        g_vaio.fxChOutPk[c].store(0, std::memory_order_relaxed);
    }

    // 7. 应用初始参数
    /* [五域 T17] 声道协商的三项状态在此复位：此前放在 start 入口，
       任何校验失败都会把用户上次的选择抹成 auto/2。移到所有校验之后、
       ApplyParamsString 之前——初始参数仍从干净状态开始应用。 */
    g_vaio.countMode.store(0, std::memory_order_release);
    g_vaio.manualChannels = 2;
    g_vaio.engineChannels = 2;
    ApplyParamsString(params_json);

    // 7.1 声道模式决议与同步：根据 countMode 决定实际生效的工作声道数
    if (g_vaio.countMode.load(std::memory_order_acquire) == 1) {
        const int32_t manCh = (g_vaio.manualChannels == 4 || g_vaio.manualChannels == 6 || g_vaio.manualChannels == 8)
                                  ? g_vaio.manualChannels : 2;
        SetEngineChannels(manCh);
    } else {
        const int32_t ringCh = (g_vaio.ringChannels.load() > 0 ? (int32_t)g_vaio.ringChannels.load() : 2);
        SetEngineChannels(ringCh);
    }

    // 7.2 镜像回放（第四轮项 3 取证修正）：原先紧跟 §7、在声道决议
    // 之前回放——多声道相关参数落在一个尚未定型的引擎上，与 Dart
    // 侧随后按会话顺序的有序重放叠加成「重启独有的三段式应用」，
    // 首次启动（镜像空）则没有这段。移到决议之后：声道先定型，
    // 镜像再应用；回放顺序与首启的差异面收敛到最窄。
    ReplayMirroredParams();

    // 7.3 镜像回放可能把 countMode / manualChannels 恢复成用户上次的
    // 手动选择（start 复位 §"复位状态" 为 auto/2）。7.1 的决议发生在
    // 回放之前，此处必须按回放后的真值重新落地，否则引擎停在环宽：
    // channels.count 回读 ≠ 用户选择，"停止态配置"只在回读里成立而
    // 从未进入 active（review-83caf966 finding-3 活体段定罪）。
    if (g_vaio.countMode.load(std::memory_order_acquire) == 1) {
        const int32_t manCh = (g_vaio.manualChannels == 4 || g_vaio.manualChannels == 6 || g_vaio.manualChannels == 8)
                                  ? g_vaio.manualChannels : 2;
        SetEngineChannels(manCh);
    }

    // 8. 启动 RT 音频泵线程
    // P3：采样率已定稿，配置静音门控（AURADSP_GATE=0 时禁用）。
    g_vaio.gate.Configure(
        (long long)(g_vaio.wasapiSampleRate.load() ? g_vaio.wasapiSampleRate.load()
                                            : g_vaio.ringSampleRate.load()));
    InterlockedExchange(&g_vaio.stopEvent, 0);
    if (!StartGeometryWorker()) {
        FreeScratchBuffers();
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -12;
        return -12;
    }
    g_vaio.hPumpThread = CreateThread(nullptr, 0, VaioPumpThreadProc, nullptr, 0, nullptr);
    if (!g_vaio.hPumpThread) {
        SetVaioNote( "create-pump-thread-failed: %lu", GetLastError());
        if (!StopGeometryWorker()) {
            g_vaio.startRc = -12;
            return -12;
        }
        FreeScratchBuffers();
        UnmapAndCloseRing();
        DestroyEngine();
        DestroyWasapi();
        g_vaio.startRc = -12;
        return -12;
    }

    g_vaio.startRc = 0;
    InterlockedExchange(&g_vaio.running, 1);
    return 0;
}

int vaio_stop() {
    std::lock_guard<std::recursive_mutex> lifeLock(g_vaioLifecycleMutex);
    // 幂等退出仅当确无待拆对象（第四轮项 3 取证）：泵自判死时是
    // 它自己清的 running——此时 hPumpThread/pEngine/pAudioClient/
    // 环映射都还活着，旧逻辑在此早退会跳过全部拆解，下一次
    // vaio_start 在未释放的 WASAPI client 与引擎之上带病重建。
    // 线程已自退出时 WaitForSingleObject 立即返回，拆解安全。
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0) &&
        !g_vaio.hPumpThread && !g_vaio.hGeometryThread &&
        !g_vaio.hGeometryStop && !g_vaio.pEngine && !g_vaio.pAudioClient &&
        !g_vaio.pMappedRing) {
        g_vaioPluginQuarantine.store(false, std::memory_order_release);
        return 0;
    }

    InterlockedExchange(&g_vaio.stopEvent, 1);
    if (g_vaio.hPumpThread) {
        const DWORD waitRc = WaitForSingleObject(g_vaio.hPumpThread, 2000);
        if (waitRc == WAIT_TIMEOUT) {
            // 泵 2s 内未退出（卡在 WASAPI 等待等）：禁止继续拆解
            // ——在活泵脚下解映射/毁引擎正是第六轮项 1 的死亡形
            // 态。中止本次 stop（stopEvent 已置位，泵迟早自退；
            // 句柄与映射原样保留），由后续 stop 调用收尾。
            SetVaioNote(
                     "pump-stop-timeout: teardown deferred");
            return -6;
        }
        CloseHandle(g_vaio.hPumpThread);
        g_vaio.hPumpThread = nullptr;
    }
    if (!StopGeometryWorker()) return -6;

    FreeTestFile();
    DestroyWasapi();
    {
        // APP1-70：插件卸载 teardown 可能长期持锁；音频已停，锁被占即
        // quarantine（不销毁引擎/不拆环，避免与在途卸载竞态），返回失败。
        std::unique_lock<std::mutex> pluginLock(g_pluginControlMutex,
                                                std::try_to_lock);
        if (!pluginLock.owns_lock()) {
            g_vaioPluginQuarantine.store(true, std::memory_order_release);
            InterlockedExchange(&g_vaio.running, 0);
            SetVaioNote(
                     "stop quarantined: plugin control busy");
            return -7;
        }
        // 控制请求与销毁共用同一序列化边界，避免 stop 与在途请求并发。
        std::lock_guard<std::mutex> lock(g_geometryMutex);
        DestroyEngine();
    }
    UnmapAndCloseRing();
    FreeScratchBuffers();

    InterlockedExchange(&g_vaio.running, 0);
    g_vaioPluginQuarantine.store(false, std::memory_order_release);
    return 0;
}

int vaio_status(char* out, int cap) {
    if (!out || cap <= 0) return -1;

    // RV27-B-08：生命周期字段快照（见 VaioStatusSnap 注释）。
    VaioStatusSnap snap;
    {
        std::unique_lock<std::recursive_mutex> lifeLock(
            g_vaioLifecycleMutex, std::try_to_lock);
        if (lifeLock.owns_lock()) {
            snap.enginePath = g_vaio.enginePath;
            snap.outEndpointName = g_vaio.outEndpointName;
            snap.requestedEndpoint = g_vaio.requestedEndpoint;
            snap.fallbackReason = g_vaio.fallbackReason;
            snap.endpointFallback = g_vaio.endpointFallback;
            snap.startRc = g_vaio.startRc;
            snap.paramsApplied = g_vaio.paramsApplied;
            snap.paramsFailed = g_vaio.paramsFailed;
            snap.wasapiBits = g_vaio.wasapiBits;
            std::lock_guard<std::mutex> snapLock(g_vaioStatusSnapMutex);
            g_vaioStatusSnap = snap;
        } else {
            std::lock_guard<std::mutex> snapLock(g_vaioStatusSnapMutex);
            snap = g_vaioStatusSnap;
        }
    }
    std::string noteCopy;
    {
        std::lock_guard<std::mutex> noteLock(g_vaioNoteMutex);
        noteCopy = g_vaio.note;
    }

    char engPathEsc[MAX_PATH * 2] = {0};
    PathForJson(snap.enginePath, engPathEsc, sizeof(engPathEsc));
    char outEpEsc[1024] = {0};
    EscapeJsonA(snap.outEndpointName, outEpEsc, sizeof(outEpEsc));
    char reqEpEsc[1024] = {0};
    EscapeJsonA(snap.requestedEndpoint, reqEpEsc, sizeof(reqEpEsc));
    char fbReasonEsc[256] = {0};
    EscapeJsonA(snap.fallbackReason, fbReasonEsc, sizeof(fbReasonEsc));
    char noteEsc[512] = {0};
    EscapeJsonA(noteCopy, noteEsc, sizeof(noteEsc));

    const bool isRunning = (InterlockedCompareExchange(&g_vaio.running, 0, 0) == 1);
    const LONG effEngCh = InterlockedCompareExchange((volatile LONG*)&g_vaio.engineChannels, 0, 0);
    const ULONG reportedCh = (effEngCh > 0 ? (ULONG)effEngCh : (ULONG)g_vaio.ringChannels.load());

    const int n = _snprintf_s(
        out, (size_t)cap, _TRUNCATE,
        "{\"running\":%s,\"frames\":%llu,\"sr\":%lu,\"channels\":%lu,\"bits\":%lu,\"ringSr\":%lu,\"ringCh\":%lu,\"ringMask\":%lu,\"hdrSr\":%lu,\"hdrCh\":%lu,\"hdrBits\":%lu,\"hdrMask\":%lu,\"outCh\":%lu,\"outBits\":%lu,"
        "\"peakIn\":%.4f,\"peakOut\":%.4f,\"maxPumpUs\":%.2f,\"startRc\":%d,\"note\":\"%s\","
        "\"outputEndpoint\":\"%s\",\"requestedEndpoint\":\"%s\",\"fallback\":%s,\"fallbackReason\":\"%s\",\"engineOk\":%s,\"enginePath\":\"%s\","
        "\"paramsApplied\":%d,\"paramsFailed\":%d,\"bypass\":%ld,\"testKind\":%ld,"
        "\"gated\":%d,\"idleMs\":%lld,\"chanMode\":%ld",
        isRunning ? "true" : "false",
        (unsigned long long)g_vaio.totalPumpedFrames.load(),
        (unsigned long)(g_vaio.wasapiSampleRate.load()
                           ? g_vaio.wasapiSampleRate.load()
                           : g_vaio.ringSampleRate.load()),
        reportedCh,
        (unsigned long)g_vaio.ringBits.load(),
        (unsigned long)g_vaio.ringSampleRate.load(),
        (unsigned long)g_vaio.ringChannels.load(),
        (unsigned long)g_vaio.ringChannelMask.load(),
        (unsigned long)g_vaio.hdrSampleRate.load(),
        (unsigned long)g_vaio.hdrChannels.load(),
        (unsigned long)g_vaio.hdrBits.load(),
        (unsigned long)g_vaio.hdrChannelMask.load(),
        (unsigned long)g_vaio.wasapiChannels.load(),
        (unsigned long)snap.wasapiBits,
        g_vaio.peakIn.load(),
        g_vaio.peakOut.load(),
        g_vaio.maxPumpUs.load(),
        snap.startRc,
        noteEsc,
        outEpEsc,
        reqEpEsc,
        snap.endpointFallback ? "true" : "false",
        fbReasonEsc,
        g_vaioEngineOk.load(std::memory_order_acquire) ? "true" : "false",
        engPathEsc,
        snap.paramsApplied,
        snap.paramsFailed,
        InterlockedCompareExchange(&g_vaio.userBypass, 0, 0),
        InterlockedCompareExchange(&g_vaio.tc.testKind, 0, 0),
        (isRunning &&
         g_vaio.gate.enabled.load(std::memory_order_relaxed) &&
         g_vaio.gate.gated.load(std::memory_order_relaxed))
            ? 1
            : 0,
        g_vaio.gate.IdleMs(),
        (long)g_vaio.chanMode.load()
    );

    if (n < 0 || n >= cap) return -1;
    int total = n;
    // S4 取证对象（采集完成后才出现；键缺席即未采集，消费者勿猜）。
    if (g_vaio.fxDone.load(std::memory_order_acquire) == 1) {
        // RV27-B-08 残余：先原子快照，再拼 JSON；泵线程可继续更新
        // fxChInPk/fxChOutPk，但本对象内部自洽且无数据竞争。
        const unsigned long long fxTw0 =
            g_vaio.fxTw0.load(std::memory_order_relaxed);
        const unsigned long long fxCur0 =
            g_vaio.fxCur0.load(std::memory_order_relaxed);
        const unsigned long fxDataSize =
            g_vaio.fxDataSize.load(std::memory_order_relaxed);
        const unsigned long fxBlockAlign =
            g_vaio.fxBlockAlign.load(std::memory_order_relaxed);
        const unsigned long fxBits =
            g_vaio.fxBits.load(std::memory_order_relaxed);
        const unsigned long fxRate =
            g_vaio.fxRate.load(std::memory_order_relaxed);
        const unsigned long fxCh =
            g_vaio.fxCh.load(std::memory_order_relaxed);
        char fxRawHex[33] = {0};
        for (int i = 0; i < 32; ++i) {
            const char ch =
                g_vaio.fxRawHex[i].load(std::memory_order_relaxed);
            fxRawHex[i] = ch;
            if (ch == '\0') break;
        }
        const double fxPeak =
            g_vaio.fxPeak.load(std::memory_order_relaxed);
        const double fxMeanAbs =
            g_vaio.fxMeanAbs.load(std::memory_order_relaxed);
        const double fxPeakShift =
            g_vaio.fxPeakShift.load(std::memory_order_relaxed);
        const double fxMeanAbsShift =
            g_vaio.fxMeanAbsShift.load(std::memory_order_relaxed);
        double chInPk[8], chOutPk[8];
        for (int i = 0; i < 8; ++i) {
            chInPk[i] = g_vaio.fxChInPk[i].load(std::memory_order_relaxed);
            chOutPk[i] = g_vaio.fxChOutPk[i].load(std::memory_order_relaxed);
        }
        // 第三十九轮取证：status 侧回读引擎三值（与泵侧峰值保持同行）。
        // L18：start/stop 持生命周期锁；status 只 try_lock，拿不到锁就跳过
        // 回读（eng* 保持 -1），不阻塞状态查询也不碰正在销毁的引擎。
        int32_t engFill = -1, engMode = -1, engCount = -1;
        {
            std::unique_lock<std::recursive_mutex> lifeLock(
                g_vaioLifecycleMutex, std::try_to_lock);
            if (lifeLock.owns_lock() && g_vaio.pEngine && g_vaio.fnGetParam) {
                int32_t v = 0;
                if (aura_seh::GetParam(g_vaio.fnGetParam, g_vaio.pEngine,
                                       "channels.upmix_fill", &v, 4) == 1) engFill = v;
                if (aura_seh::GetParam(g_vaio.fnGetParam, g_vaio.pEngine,
                                       "channels.mode", &v, 4) == 1) engMode = v;
                if (aura_seh::GetParam(g_vaio.fnGetParam, g_vaio.pEngine,
                                       "channels.count", &v, 4) == 1) engCount = v;
            }
        }
        const int m = _snprintf_s(
            out + total, (size_t)(cap - total), _TRUNCATE,
            ",\"forensics\":{\"tw0\":%llu,\"cur0\":%llu,\"dataSize\":%lu,"
            "\"align\":%lu,\"bits\":%lu,\"rate\":%lu,\"ch\":%lu,"
            "\"raw\":\"%s\",\"peak\":%.4f,\"meanAbs\":%.4f,"
            "\"peakShift\":%.4f,\"meanAbsShift\":%.4f,"
            "\"chInPk\":\"%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f\","
            "\"chOutPk\":\"%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f\","
            "\"engFill\":%ld,\"engMode\":%ld,\"engCount\":%ld}",
            fxTw0, fxCur0, fxDataSize, fxBlockAlign,
            fxBits, fxRate, fxCh, fxRawHex,
            fxPeak, fxMeanAbs, fxPeakShift, fxMeanAbsShift,
            chInPk[0], chInPk[1], chInPk[2], chInPk[3],
            chInPk[4], chInPk[5], chInPk[6], chInPk[7],
            chOutPk[0], chOutPk[1], chOutPk[2], chOutPk[3],
            chOutPk[4], chOutPk[5], chOutPk[6], chOutPk[7],
            (long)engFill, (long)engMode, (long)engCount);
        if (m < 0) return -1;
        total += m;
    }
    // 第七轮 S3：格式重同步计数（恒输出，与 forensics 采集与否无关）。
    {
        const int m = _snprintf_s(
            out + total, (size_t)(cap - total), _TRUNCATE,
            ",\"fmtResyncs\":%ld",
            InterlockedCompareExchange(&g_vaio.fmtResyncs, 0, 0));
        if (m < 0) return -1;
        total += m;
    }
    // C2（2026-11-18）：游标静默钳制改可观测（见 g_vaio 字段注释）。
    {
        const int m = _snprintf_s(
            out + total, (size_t)(cap - total), _TRUNCATE,
            ",\"cursorResets\":%ld,\"overrunDrops\":%ld",
            InterlockedCompareExchange(&g_vaio.cursorResets, 0, 0),
            InterlockedCompareExchange(&g_vaio.overrunDrops, 0, 0));
        if (m < 0) return -1;
        total += m;
    }
    // 第八轮项 3：相位锚校正计数与当前偏差（恒输出；skew 恒 0
    // 且计数不涨 = 恒等成立、锚未介入）。
    {
        const int m = _snprintf_s(
            out + total, (size_t)(cap - total), _TRUNCATE,
            ",\"phaseResyncs\":%ld,\"phaseSkew\":%ld,\"phaseFlips\":%ld",
            InterlockedCompareExchange(&g_vaio.phaseResyncs, 0, 0),
            InterlockedCompareExchange(&g_vaio.phaseSkew, 0, 0),
            InterlockedCompareExchange(&g_vaio.phaseFlips, 0, 0));
        if (m < 0) return -1;
        total += m;
    }
    // 格式升级一期：环格式类别与有效位深（恒输出，供格式矩阵取证；
    // ringFmtKind 0 = 旧驱动未给、转换层按位深推断）。
    {
        const int m = _snprintf_s(
            out + total, (size_t)(cap - total), _TRUNCATE,
            ",\"ringFmtKind\":%lu,\"ringValidBits\":%lu,\"hdrFmtKind\":%lu,\"hdrValidBits\":%lu",
            g_vaio.ringFmtKind, g_vaio.ringValidBits,
            g_vaio.hdrFmtKind, g_vaio.hdrValidBits);
        if (m < 0) return -1;
        total += m;
    }
    // 本地监听门（2026-11-23 B 案，恒输出）：1 = 本地出声中。
    // 2×2 S2 追加：outVaio = 输出轴为 VAIO；procRing = 处理后环
    // 已映射（CaptureSource 已置处理后环）。
    {
        const int m = _snprintf_s(
            out + total, (size_t)(cap - total), _TRUNCATE,
            ",\"monitor\":%d,\"outVaio\":%d,\"procRing\":%d",
            g_vaio.monitorEnabled ? 1 : 0,
            g_vaio.outputVaio ? 1 : 0,
            g_vaio.pProcMapped != nullptr ? 1 : 0);
        if (m < 0) return -1;
        total += m;
    }
    if (total + 1 >= cap) return -1;
    out[total++] = '}';
    out[total] = 0;
    return total;
}

int vaio_set_param(const char* id, int isFloat, const void* v4) {
    if (!id || !v4) return -1;
    MirrorSet(id, isFloat != 0, v4);

    if (strcmp(id, "channels.mode") == 0) {
        const int32_t mode = ((isFloat ? (int32_t)*(const float*)v4
                                       : *(const int32_t*)v4) != 0) ? 1 : 0;
        if (EngineGeometryPathStopped()) {
            // 停止态没有 active 几何：泵影子直接跟随请求值，否则
            // status.chanMode 停在旧值（App 与冒烟均读这个影子），
            // 运行中切离散的第五十三轮缺陷会在停止态重演。
            g_vaio.chanMode.store(mode, std::memory_order_release);
            return 0;
        }
        return SetEngineMode(mode) ? 0 : -1;
    }

    if (strcmp(id, "channels.countMode") == 0) {
        const int32_t mode = (isFloat ? (int)*(const float*)v4 : *(const int32_t*)v4) ? 1 : 0;
        g_vaio.countMode.store(mode, std::memory_order_release);
        const int32_t manCh = (g_vaio.manualChannels == 4 || g_vaio.manualChannels == 6 || g_vaio.manualChannels == 8)
                                  ? g_vaio.manualChannels : 2;
        if (EngineGeometryPathStopped()) {
            // 停止态：有效档位影子落成"待生效值"——手动=手动手影、
            // 自动=驱动环宽。start 时引擎 active 会重新发布覆盖。
            InterlockedExchange((volatile LONG*)&g_vaio.engineChannels,
                                mode == 0 ? StoppedAutoTier() : manCh);
            return 0;
        }
        /* [五域 T17] 几何请求失败必须让调用方看见（同函数 channels.mode
           分支与 SetEngineMode 的既有口径）。 */
        if (!SetEngineChannels(mode == 0 ? StoppedAutoTier() : manCh)) return -2;
        return 0;
    }

    if (strcmp(id, "channels.count") == 0) {
        const int32_t cnt = isFloat ? (int32_t)*(const float*)v4 : *(const int32_t*)v4;
        if (cnt == 2 || cnt == 4 || cnt == 6 || cnt == 8) {
            g_vaio.manualChannels = cnt;
            if (g_vaio.countMode.load(std::memory_order_acquire) == 1) {
                if (EngineGeometryPathStopped()) {
                    InterlockedExchange((volatile LONG*)&g_vaio.engineChannels,
                                        cnt);
                } else {
                    /* [五域 T17] 失败回执不再被吞。 */
                    if (!SetEngineChannels(cnt)) return -2;
                }
            }
            // 自动档：有效档位保持驱动环宽，手动写只更新手动手影。
            return 0;
        }
        return -1;
    }

    /* [五域 T16] 启动窗口（starting=1）内的参数不按停止态丢弃：
     EngineRunningOrStarting 为真即尝试转发，失败只回镜像成功。 */
    if (!EngineRunningOrStarting() || !g_vaio.pEngine || !g_vaio.fnSetParam) {
        return 0; // 记录镜像成功，待启动时回放
    }
    const int rc = aura_seh::SetParam(g_vaio.fnSetParam, g_vaio.pEngine, id, v4, 4);
    if (rc < 0) {
        InterlockedExchange(&g_vaio.engineFault, 1);
        return -2;
    }
    if (rc == 0) return -2;
    // L15：几何刷新失败不得把已成功写入引擎的参数判失败。
    (void)RefreshEngineGeometry();
    return 0;
}

int vaio_set_param_str(const char* id, const char* utf8, int bytes) {
    if (!id || !utf8 || bytes < 0) return -1;
    MirrorSetStr(id, utf8, bytes);
    if (!EngineRunningOrStarting() || !g_vaio.pEngine || !g_vaio.fnSetParam) {
        return 0;
    }
    const int rc = aura_seh::SetParam(g_vaio.fnSetParam, g_vaio.pEngine, id,
                                      utf8, (unsigned int)bytes);
    if (rc < 0) {
        InterlockedExchange(&g_vaio.engineFault, 1);
        return -2;
    }
    return rc == 1 ? 0 : -2;
}

int vaio_get_param(const char* id, int isFloat, void* out4) {
    if (!id || !out4) return -1;
    if (strcmp(id, "channels.countMode") == 0) {
        const int32_t mode = g_vaio.countMode.load(std::memory_order_acquire);
        if (isFloat) *(float*)out4 = (float)mode;
        else *(int32_t*)out4 = mode;
        return 0;
    }
    if (strcmp(id, "channels.count") == 0) {
        int32_t c = (int32_t)InterlockedCompareExchange((volatile LONG*)&g_vaio.engineChannels, 0, 0);
        /* [五域 T17] VAIO 输出且关镜像时，音频到来前环内无数据、引擎尚未
           跑过一块，engineChannels 会回显 start 初值的 2。读数侧优先报告
           已请求几何，避免 App 显示与用户选择不一致。 */
        if (g_vaio.outputVaio && !g_vaio.pAudioClient) {
            aurahost::GeometrySnapshot snap{};
            if (g_vaio.requestedGeometry.Load(&snap) &&
                (snap.channels == 2 || snap.channels == 4 || snap.channels == 6 ||
                 snap.channels == 8)) {
                c = snap.channels;
            }
        }
        if (isFloat) *(float*)out4 = (float)c;
        else *(int32_t*)out4 = c;
        return 0;
    }
    if (!g_vaio.pEngine || !g_vaio.fnGetParam) return -1;
    const int rc = aura_seh::GetParam(g_vaio.fnGetParam, g_vaio.pEngine, id, out4, 4);
    if (rc < 0) {
        InterlockedExchange(&g_vaio.engineFault, 1);
        return -2;
    }
    return rc == 1 ? 0 : -2;
}

int vaio_get_param_str(const char* id, char* out, int cap) {
    /* 契约与 asio/vb 两桥一致：引擎 get 返回的是状态码（0=成功），
     * 本函数须回字节数——旧实现直传状态码，成功也恒回 0，Dart 侧
     * 按 n<=0 判失败，VAIO 模式一切字符串读回静默失效（第四十一轮
     * smoke_vaio_bridge 坐实）。 */
    if (!id || !out || cap <= 1 || !g_vaio.pEngine || !g_vaio.fnGetParam) return -1;
    out[0] = 0;
    const int rc = aura_seh::GetParam(g_vaio.fnGetParam, g_vaio.pEngine, id, out,
                                      (unsigned int)cap);
    if (rc < 0) {
        InterlockedExchange(&g_vaio.engineFault, 1);
        return -2;
    }
    if (rc == 0) return -2;
    out[cap - 1] = 0;  // 引擎保证 NUL 结尾，这里再兜一层
    return (int)strlen(out);
}

// 处理后 PCM 抽头（ab_pcm_read）：VAIO 形态同 VM——引擎在 App 自身
// 进程内，由 isolate 直读；桥侧恒 0（无桥内 PCM 源）。
int vaio_pcm_read(void* out, int frames) {
    (void)out;
    (void)frames;
    return 0;
}

int vaio_viz_read(void* out1600, int count) {
    if (!out1600 || count <= 0 || !g_vaio.pEngine || !g_vaio.fnVizRead) return 0;
    const int n = aura_seh::VizRead(g_vaio.fnVizRead, g_vaio.pEngine, out1600, count);
    if (n < 0) {
        InterlockedExchange(&g_vaio.engineFault, 1);
        return 0;
    }
    if (n > 0) return n;
    // P3 收口：GATED 时不跑 process，引擎 ring 无新帧；补一帧合法静音帧。
    // 旁路/测试注入期间门控不 Tick（gated 可能是旧值），一律不补。
    if (!g_vaio.gate.enabled || !g_vaio.gate.gated) return 0;
    if (InterlockedCompareExchange(&g_vaio.userBypass, 0, 0)) return 0;
    if (InterlockedCompareExchange(&g_vaio.tc.testKind, 0, 0) != 0) return 0;
    const int effCh = (int)InterlockedCompareExchange((volatile LONG*)&g_vaio.engineChannels, 0, 0);
    return g_silentViz.Emit(out1600, 0,
                            effCh > 0 ? effCh : (int)g_vaio.ringChannels.load());
}

// §7-2（P-028）桥 ABI 协商：返回桥编译所依据的引擎 ABI 版本（viz 帧布局代际）。
unsigned vaio_abi(void) { return vmcore::kEngineAbiExpected; }

int vaio_bypass(int on) {
    InterlockedExchange(&g_vaio.userBypass, on ? 1 : 0);
    return 0;
}

int vaio_test_start(int kind, const float* pcm, int frames, int ch, int rate) {
    if (kind <= 0 || kind > 3) return -1;
    if (kind == 3) {
        // 与 VB/ASIO 桥同语义：支持 1..8 声道源（单声道铺双声道，多声道
        // 按 ch 原样存储并写 testFileCh；泵侧 FillTestSignalN 按注入宽取用）。
        if (!pcm || frames <= 0 || rate <= 0) return -2;
        if (ch < 1 || ch > 8) return -2;
        const int storeCh = (ch <= 1) ? 2 : ch;
        const size_t bytes = (size_t)frames * (size_t)storeCh * sizeof(float);
        float* copy = (float*)malloc(bytes);
        if (!copy) return -3;
        if (ch <= 1) {
            for (int i = 0; i < frames; ++i) copy[i * 2] = copy[i * 2 + 1] = pcm[i];
        } else {
            memcpy(copy, pcm, bytes);
        }

        FreeTestFile();
        g_vaio.tc.testFile = copy;
        g_vaio.tc.testFrames = (uint64_t)frames;
        g_vaio.tc.testRate = rate;
        g_vaio.tc.testFileCh = storeCh;
        g_vaio.tc.testPos = 0.0;
    } else {
        FreeTestFile();
    }

    g_vaio.tc.testPhase = 0.0;
    g_vaio.tc.testRng = 0x12345678u;
    memset(g_vaio.tc.testPink, 0, sizeof(g_vaio.tc.testPink));
    InterlockedExchange(&g_vaio.tc.testKind, kind);
    // ENG-03：测试源是新流，通知引擎清流级粘滞判定（旧引擎无符号
    // 或无句柄时跳过降级）。
    if (g_vaio.fnStreamBoundary && g_vaio.pEngine)
        g_vaio.fnStreamBoundary(g_vaio.pEngine);
    return 0;
}

int vaio_test_stop() {
    FreeTestFile();
    return 0;
}

// ---- 插件槽（单引擎）----
int vaio_plugin_slot_load(int slot, const char* path, const char* plugin_id) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    return auraplugin::SlotLoad(g_vaio.pEngine, g_pluginFns, g_pluginMirror,
                                slot, path, plugin_id);
}

int vaio_plugin_slot_unload(int slot) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    return auraplugin::SlotUnload(g_vaio.pEngine, g_pluginFns, g_pluginMirror,
                                  slot);
}

int vaio_plugin_slot_set_bypass(int slot, int bypass) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    return auraplugin::SlotSetBypass(g_vaio.pEngine, g_pluginFns,
                                     g_pluginMirror, slot, bypass);
}

int vaio_plugin_slot_get_bypass(int slot) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    if (!g_vaio.pEngine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.getBypass(g_vaio.pEngine, slot);
}

unsigned vaio_plugin_slot_get_latency(int slot) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    if (!g_vaio.pEngine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.getLatency(g_vaio.pEngine, slot);
}

int vaio_plugin_slot_get_status(int slot, char* out, int cap) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) {
        if (out && cap > 0) out[0] = 0;
        return 0;
    }
    return auraplugin::SlotGetStatus(g_vaio.pEngine, g_pluginFns, slot, out,
                                     cap);
}

int vaio_plugin_slot_show_editor(int slot, const char* title) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    if (!g_vaio.pEngine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.showEditor(g_vaio.pEngine, slot, title);
}

int vaio_plugin_slot_close_editor(int slot) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    if (!g_vaio.pEngine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.closeEditor(g_vaio.pEngine, slot);
}

int vaio_plugin_slot_is_editor_open(int slot) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    if (!g_vaio.pEngine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.isEditorOpen(g_vaio.pEngine, slot);
}

int vaio_plugin_slot_save_preset(int slot, const char* path) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    if (!g_vaio.pEngine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.savePreset(g_vaio.pEngine, slot, path);
}

int vaio_plugin_slot_load_preset(int slot, const char* path) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    if (!g_vaio.pEngine || !g_pluginFns.Ready()) return 0;
    return g_pluginFns.loadPreset(g_vaio.pEngine, slot, path);
}

int vaio_plugin_slot_set_insert_stage(int slot, int stage) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    return auraplugin::SlotSetStage(g_vaio.pEngine, g_pluginFns,
                                    g_pluginMirror, slot, stage);
}

int vaio_plugin_slot_get_insert_stage(int slot) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 3;
    if (!g_vaio.pEngine || !g_pluginFns.Ready()) return 3;
    return g_pluginFns.getStage(g_vaio.pEngine, slot);
}

int vaio_plugin_slot_set_channels(int slot, int channels) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0;
    return auraplugin::SlotSetChannels(g_vaio.pEngine, g_pluginFns,
                                       g_pluginMirror, slot, channels);
}

int vaio_plugin_slot_get_channels(int slot) {
    std::lock_guard<std::mutex> lock(g_pluginControlMutex);
    if (!InterlockedCompareExchange(&g_vaio.running, 0, 0)) return 0xFF;
    if (!g_vaio.pEngine || !g_pluginFns.Ready()) return 0xFF;
    return g_pluginFns.getChannels(g_vaio.pEngine, slot);
}

// W-07：桥 HRIR profile 下发/清除（返回生效引擎数 >=0；0=已保存待引擎）。
int vaio_hrtf_load(const float* dirs, const float* left, const float* right,
                   int count, int taps, int sample_rate) {
    const int src = g_hrtfStore.Load(dirs, left, right, count, taps, sample_rate);
    if (src < 0) return src;
    if (!g_vaio.pEngine || !g_vaio.fnHrtfLoad) return 0;
    const int rc = g_hrtfStore.ApplyToEngine(g_vaio.pEngine, g_vaio.fnHrtfLoad,
                                             g_vaio.fnHrtfClear);
    return rc < 0 ? -4 : rc;
}

int vaio_hrtf_clear(void) {
    g_hrtfStore.Clear();
    if (!g_vaio.pEngine || !g_vaio.fnHrtfClear) return 0;
    return g_vaio.fnHrtfClear(g_vaio.pEngine) == 0 ? 0 : -4;
}

// ---- P5 统一桥契约（ab_*）：旧前缀过渡转发，见 bridge/common/aurabridge.h ----
// VAIO 的物理输出端点子串经 config_json 归一（旧 App 仍走 vaio_start）。
#include "aurabridge.h"

static int AbStartAdapt(const char* engine_dll, const char* params_json,
                        const char* config_json) {
    char ep[512];
    abcfg::StrInto(config_json, "endpoint", ep, (int)sizeof(ep), "");
    // 本地监听门（2026-11-23 B 案）：{"mirror":1} = 本地出声
    // （键名沿用协议历史）；App 侧仅在开启时写出该键，缺键即
    // 关，与 App config 默认 true 的出厂行为不冲突（默认流程
    // 必然带键）。
    const long mirror = abcfg::Long(config_json, "mirror", 0);
    // 2×2 输出轴（r65 S2）：{"outvaio":1} = 处理后音频交付
    // VAIO 麦克风（处理后环）；缺键即 WASAPI 输出（现行行为）。
    const long outvaio = abcfg::Long(config_json, "outvaio", 0);
    return vaio_start(engine_dll, params_json, ep, mirror != 0 ? 1 : 0,
                      outvaio != 0 ? 1 : 0);
}
#define AB_LEGACY vaio
#define AB_CAPS_JSON                        \
    "{\"bridge\":\"vaio\",\"busGroups\":1," \
    "\"pluginGroups\":1,\"autoProtect\":false,\"gating\":true," \
    "\"endpoints\":true}"
#include "aurabridge_impl.h"
