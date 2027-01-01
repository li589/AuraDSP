/*
 * Engine.h — DSP engine abstraction for the JamesDSP effect registrar.
 *
 * A concrete effect library (e.g. libjamesdsp) implements this interface;
 * the registrar core (AidlEffectBase) owns everything Android-specific:
 * state machine, FMQ data plane, worker thread, binder plumbing.
 *
 * Contract:
 *  - open() is called once per effect instance, on the binder thread,
 *    before any process() call. Return false to reject the config.
 *  - process() is called on the registrar worker thread, from IDLE/
 *    PROCESSING loop only when data is available; must be real-time safe
 *    (no allocations, no locks except engine-internal RT-safe ones).
 *  - close() is called once; after close() no process() calls occur.
 *  - reset() may be called in any state to clear internal DSP state.
 *  - reset() never overlaps process() — the registrar serializes them
 *    (2026-12-05 T5) — but it may overlap parameter calls on other binder
 *    threads.
 *  - Parameter calls (vendor and named) arrive on binder threads, possibly
 *    several at once and while the worker is processing. The registrar does
 *    not serialize them: implementations keep their own control-plane lock.
 */
#pragma once

#include <cstddef>
#include <cstdint>

namespace jamesdsp::registrar {

/* Vendor parameter protocol — shared between the effect layer (which
 * translates standard AIDL effect parameters) and engine implementations.
 * Payload types are documented per id; callers pass exactly that layout. */
namespace VendorParamId {
constexpr int32_t kBassBoostEnable = 1;  /* int32: 0/1 */
constexpr int32_t kBassBoostGainDb = 2;  /* float: dB [0,15] */
constexpr int32_t kReverbPreset    = 3;  /* int32: -1 disabled, else sf_reverb_preset index */
constexpr int32_t kStereoMix       = 4;  /* float: 0..1 */
constexpr int32_t kEqEnable        = 5;  /* int32: 0/1 */
constexpr int32_t kPostGainDb      = 6;  /* float: dB [-15,15] engine output gain */
/* Named-parameter funnel (Root 经典参数通道 v1, 2026-12-04):
 * value layout = [u8 nameLen][name UTF-8][value bytes]. The name is the
 * engine's canonical param id ("bass.gain", "eq.curve", ...); the trailing
 * bytes are forwarded verbatim to auradsp_set_param. One packet per call —
 * batching is the caller's concern (libaudioclient already packs one id). */
constexpr int32_t kNamedParam      = 0x100;
}  // namespace VendorParamId

/* ---- 会话遥测（2026-12-06 计划书 §4.8） ----
 * getNamedParam("session.state") 的 ABI。定长、无指针：App 按 sizeof 整块回读，
 * UI 只许照抄，不许自行推断「在处理/在直通」。改字段必须同时改 App 侧解析与
 * 下面的 static_assert，否则 ABI 静默漂移。 */
constexpr const char* kSessionStateParam = "session.state";

namespace SessionStateCode {
constexpr int32_t kProcessing  = 0;  /* 引擎按 open 宽度处理 */
constexpr int32_t kPassThrough = 1;  /* 挂上了但原声直通（不支持的几何/越界率） */
constexpr int32_t kDegraded    = 2;  /* 引擎未完整可用（未建成，或参数重放部分失败） */
constexpr int32_t kRebuilding  = 3;  /* 换率重建窗口（P2 才会出现） */
}  // namespace SessionStateCode

namespace SessionReasonCode {
constexpr int32_t kNone             = 0;
constexpr int32_t kUnsupportedWidth = 1;  /* 1/3/5/7ch：引擎无该几何 */
constexpr int32_t kRateOutOfRange    = 2;  /* rate ∉ [8000,192000] */
constexpr int32_t kEngineReject      = 3;  /* 引擎 open 失败（含 OOM） */
constexpr int32_t kGeometryMismatch  = 4;  /* 宽度不可原地改 / 模式重钉失败 */
constexpr int32_t kReplayFailed      = 5;  /* 换率/RESET 后部分参数未回放成功（引擎仍处理） */
}  // namespace SessionReasonCode

struct SessionStateFrame {
    int32_t state;              /* SessionStateCode */
    int32_t reason;             /* SessionReasonCode */
    int32_t rate;               /* 处理采样率（open 值，不是回读值） */
    int32_t channels;           /* 数据面宽度（open 钉死） */
    int32_t mode;               /* 几何代号里的 0=矩阵 / 1=离散 */
    uint64_t pinnedGeneration;  /* 引擎钉死的几何代号；直通会话为 0 */
    int32_t clampedParamCount;  /* P2 填；本轮 0 */
    int32_t replayFailed;       /* 回放失败的参数条数（0=全部成功） */
};
static_assert(sizeof(SessionStateFrame) == 40,
              "session.state ABI：尺寸变了必须同步 App 侧结构");
static_assert(offsetof(SessionStateFrame, pinnedGeneration) == 24,
              "session.state ABI：pinned_generation 偏移（两侧必须逐字节一致）");

class IAudioEngine {
public:
    virtual ~IAudioEngine() = default;

    /* Configure the engine. Returns false on unsupported config. */
    virtual bool open(int sampleRate, int channels, size_t framesPerBuffer) = 0;

    /* Optional channel layout hook (Android AudioChannelLayout layoutMask,
     * bit order identical to Windows dwChannelMask). Called once after a
     * successful open, before any process(); mask 0 means unknown/index
     * layout and keeps identity order. Implementations map stream order to
     * the engine's canonical speaker order and back without allocation on
     * the audio path. Default no-op for engines that do not remap. */
    virtual void setChannelLayout(uint32_t inputMask, uint32_t outputMask) {
        (void)inputMask;
        (void)outputMask;
    }

    /* In-place-capable processing: 'out' may alias 'in'. */
    virtual void process(const float* in, float* out, size_t frames, int channels) = 0;

    /* Clear DSP state (coefficients history, buffers). Config kept. */
    virtual void reset() = 0;

    /* Release resources. */
    virtual void close() = 0;

    /* Engine name for logging. */
    virtual const char* name() const = 0;

    /* Optional vendor parameter plumbing (see VendorParamId). Binder-thread
     * only — engines must NOT be called from the process path. Default
     * implementation reports unsupported. */
    virtual bool setVendorParam(int32_t id, const void* data, size_t bytes) {
        (void)id; (void)data; (void)bytes;
        return false;
    }
    virtual bool getVendorParam(int32_t id, void* out, size_t bytes) const {
        (void)id; (void)out; (void)bytes;
        return false;
    }

    /* Named-parameter plumbing (Root 经典参数通道): id is the engine's
     * canonical string param name; value semantics follow the id (4-byte
     * int/float, UTF-8 string, ...). Binder-thread only, same contract as
     * setVendorParam. Default implementation reports unsupported. */
    virtual bool setNamedParam(const char* id, const void* value, size_t bytes) {
        (void)id; (void)value; (void)bytes;
        return false;
    }
    virtual bool getNamedParam(const char* id, void* out, size_t bytes) const {
        (void)id; (void)out; (void)bytes;
        return false;
    }

    /* 会话内模式重钉（几何代，不重建；计划书 §4.6）：mode 0=矩阵 / 1=离散，
     * 宽度恒等于 open 宽度。**前置条件**：调用方已持数据面块锁（与 process()
     * 互斥），实现内部不再加锁也不调 auradsp_create/destroy。
     * 默认实现报告不支持（不支持几何切换的引擎即 PASS_THROUGH 场景）。 */
    virtual bool setGeometryMode(int mode) {
        (void)mode;
        return false;
    }

    /* 遥测：当前钉死几何快照（session.state 用）。无引擎句柄返回 false。
     * 控制线程、近似读，不参与 RT 决策。默认无。 */
    virtual bool getPinnedGeometry(uint64_t* generation, int* channels, int* mode) const {
        (void)generation; (void)channels; (void)mode;
        return false;
    }

    /* 换率重建（P2 计划书 §4.4）：按新采样率销毁重建引擎句柄，按 open() 的宽度与
     * 当前几何模式重新钉死，并重放参数影子。**前置条件**：调用方已持数据面块锁
     * （与 process() 互斥，重建期间不会有块进引擎）——这正是"换率只能旁通重建、
     * 不能原地热改"的落地形态。返回 false 表示重建失败；调用方必须保持旁通、
     * **绝不能用旧率实例继续处理新率样本**（错率＝变调，比断音更难察觉）。
     * 默认实现报告不支持（不支持重建的引擎即"重建失败"分支）。 */
    virtual bool reconfigure(int sampleRate) {
        (void)sampleRate;
        return false;
    }

    /* 最近一次重建（reconfigure/reset）的参数影子重放结果，供 session.state 的
     * replay_failed 字段使用（P2 §4.8）。控制线程、定长、无分配。默认全 0。 */
    virtual int replayTotalCount() const { return 0; }
    virtual int replayReplayedCount() const { return 0; }
    virtual int replayFailedCount() const { return 0; }

    /* R5（2026-12-06 审查）：丢弃缓存的 viz 帧。旁通/重建失败/降级后，缓存帧
     * 属于上一代处理状态，继续回读会让频谱与电平在清屏之后"复活"。置失效后
     * getNamedParam("viz.frame") 返回静音帧（seq=0），App 按 seq 去重即不再采纳。
     * 默认空实现：没有帧缓存的引擎无需处理。控制线程，可持锁调用。 */
    virtual void invalidateViz() {}
};

}  // namespace jamesdsp::registrar
