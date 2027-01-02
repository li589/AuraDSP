/*
 * AuradspEngine.h — AuraDSP 引擎（engine/ C ABI）作为 registrar::IAudioEngine。
 *
 * B4/M-A1：把 App 内同款引擎内核以进程外效果库形态注入 audioserver。
 * DSP 全部委托给 auradsp_* C ABI（与桌面/App 唯一内核一致），本类只做：
 *   - 生命周期映射：open → auradsp_create；close → auradsp_destroy
 *   - 几何钉死：open 时按打开宽度请求并钉死引擎声道几何，数据面只按它处理
 *     （2026-12-05 审查 T3，见 mPinned）
 *   - 厂家参数桥：registrar VendorParamId → 引擎参数 id（控制线程）
 *   - post gain：引擎无全局输出增益参数，由本层 RT-safe 乘入
 *   - 诊断：≈1s 一次 in/out 峰值日志（与 App 捕获泵同口径）
 */
#pragma once

#include <registrar/Engine.h>

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

extern "C" {
#include "auradsp_engine.h"
}

namespace jamesdsp::registrar {

class AuradspEngine final : public IAudioEngine {
public:
    AuradspEngine();
    ~AuradspEngine() override;

    /* IAudioEngine */
    bool open(int sampleRate, int channels, size_t framesPerBuffer) override;
    void setChannelLayout(uint32_t inputMask, uint32_t outputMask) override;
    void process(const float* in, float* out, size_t frames, int channels) override;
    void reset() override;
    void close() override;
    const char* name() const override { return "AuraDSP"; }

    bool setVendorParam(int32_t id, const void* data, size_t bytes) override;
    bool getVendorParam(int32_t id, void* out, size_t bytes) const override;
    bool setNamedParam(const char* id, const void* value, size_t bytes) override;
    bool getNamedParam(const char* id, void* out, size_t bytes) const override;
    bool setGeometryMode(int mode) override;
    bool getPinnedGeometry(uint64_t* generation, int* channels, int* mode) const override;

    /* 换率重建（计划书 §4.4，2026-12-06 P2）：销毁旧句柄 → 按新 rate 建句柄 →
     * 按现有 mChannels/mPinned.mode 重钉几何 → 重放参数影子。**前置条件**：调用方
     * （AidlEffectBase 的重建线程）已持数据面块锁，与 process() 互斥——因此这里
     * 不加数据面锁，只取控制面 mMutex（与参数桥互斥）。reset() 是本函数的薄封装
     * （reconfigure(mRate)），行为不变。 */
    bool reconfigure(int sampleRate) override;
    int replayTotalCount() const override;
    int replayReplayedCount() const override;
    int replayFailedCount() const override;
    /* R5：旁通/重建失败后让缓存帧失效（见 Engine.h 契约）。 */
    void invalidateViz() override;

    /* 模式重钉（几何代，不重建；2026-12-06 计划书 §4.6）：按 open 宽度请求
     * {channels, mode} → 更新 mPinned，下一块由 auradsp_process_geometry 激活。
     * **前置条件**：调用方（AidlEffectBase）已持数据面块锁，与 process() 互斥；
     * 因此这里不加数据面锁——mPinned 的 RT 读取走 seqlock 原子快照，setMode 与
     * process 由那块锁串行化。也绝不在这里调 auradsp_create/destroy。 */
    bool setMode(int mode);

private:
    bool setEngineParam(const char* id, const void* value, uint32_t bytes);
    bool getEngineParam(const char* id, void* out, uint32_t bytes) const;
    /* A-04/A-05：Root 模式 HRIR profile 二进制载荷（0 字节 = 清除）。 */
    bool applyHrtfProfileLocked(const void* value, size_t bytes);
    void eraseParamLocked(const char* id);
    /* 持锁清理：open()/close()/reset() 共用。mMutex 非递归，open() 不得调用
     * close()（2026-12-05 审查 G3-4：open 失败后框架重试即在 binder 线程自锁）。 */
    void closeLocked();
    /* reconfigure()/reset() 的共用实现（调用方持 mMutex）。 */
    bool reconfigureLocked(int sampleRate);
    /* 请求 channels 声道 + mode 模式并钉死：成功后 mPinned = {代号, 声道, 模式}。
     * 调用方持 mMutex，mHandle 必须有效。 */
    bool pinGeometryLocked(int channels, int mode);
    /* 发布钉死几何快照。控制面写 mPinned 与原子快照；RT 在 process 内用
     * seqlock 读取，避免 setNamedParam 重钉与 process 并发时读到撕裂的几何。 */
    void storePinnedLocked(const auradsp_geometry& g);
    /* 参数影子（T6，2026-12-05 审查 G3-6）：每次成功的引擎参数写入按 id 去重、
     * 保留首次出现顺序记一份最新值；reset() 销毁重建后按同一顺序重放，
     * 满足 Engine.h「reset 保留配置」契约。超 1 MiB 的写入丢弃并告警。
     * 调用方持 mMutex。 */
    void recordParamLocked(const char* id, const void* value, uint32_t bytes);
    /* A-07：被引擎以 E_PARAM 拒绝的内容型参数（arbmag.string / eq.curve /
     * liveprog.code / liveprogmc.code / graph.order / 文件路径等）单独记账。
     * 它们从未生效，绝不进入参数影子；但 reset/换率重放时如实计入
     * replayFailed，让「预设里有无效参数」在重放降级状态里可见。后续同一
     * id 的成功写入会清除这条记录。 */
    void recordRejectedLocked(const char* id, const void* value, uint32_t bytes);
    void eraseRejectedLocked(const char* id);
    int replayParamsLocked();

    mutable std::mutex mMutex;            /* 控制面参数桥（非 RT 路径） */
    auradsp_handle mHandle = nullptr;
    /* 钉死几何（2026-12-05 审查 T3）：registrar 只按打开宽度备缓冲，process 经
     * auradsp_process_geometry 只处理这一代；channels.count/mode 经参数面到达
     * 不会改变钉死宽度，spatial.output/channels.layout 成功后则重钉到新代号。
     * open()、reset()、setMode() 与几何 payload 参数之后都必须重新钉。 */
    auradsp_geometry mPinned{};
    std::atomic<uint32_t> mPinnedSeq{0};
    std::atomic<uint64_t> mPinnedGeneration{0};
    std::atomic<int32_t> mPinnedChannels{0};
    std::atomic<int32_t> mPinnedMode{0};
    int mRate = 0;
    int mChannels = 0;
    size_t mBlock = 0;
    /* 流序（Android layoutMask/Windows 位序）↔引擎规范序映射。
     * 仅在 open 成功后由 setChannelLayout 在控制面配置一次；RT 只读。 */
    int mInMap[8] = {0, 1, 2, 3, 4, 5, 6, 7};
    int mOutMap[8] = {0, 1, 2, 3, 4, 5, 6, 7};
    bool mInPermute = false;
    bool mOutPermute = false;
    std::vector<float> mPermIn;
    std::vector<float> mPermOut;
    std::atomic<float> mPostGain{1.0f};

    struct ParamRecord {
        std::string id;
        std::vector<uint8_t> bytes;
    };
    std::vector<ParamRecord> mParamShadow;  /* 首次出现顺序，同 id 就地更新 */
    size_t mParamShadowBytes = 0;
    std::vector<ParamRecord> mParamRejected;  /* A-07：设置期 E_PARAM 拒绝，仅计重放失败 */
    size_t mParamRejectedBytes = 0;
    /* 最近一次重建的重放结果（P2 §4.8 的 replay_failed）。受 mMutex 保护。 */
    int mLastReplayTotal = 0;
    int mLastReplayReplayed = 0;
    int mLastReplayFailed = 0;

    /* 诊断（RT 侧只写原子计数器/峰值） */
    std::atomic<uint64_t> mFramesSinceLog{0};
    std::atomic<float> mPeakIn{0.0f};
    std::atomic<float> mPeakOut{0.0f};

    /* Root 反向上行（2026-12-04）：`viz.frame` 每 40ms 被 App 轮询。无新帧
     * （静音/未处理）时返回最近一帧或出厂静音帧，避免 GET 失败把框架/App
     * 打成错误日志风暴。mMutex 保护（控制线程）。 */
    mutable auradsp_viz_frame mLastViz{};
    mutable bool mHasViz = false;
    /* 失效闸门：只接受严格大于该 seq 的帧。invalidateViz() 在 mMutex 内排空
     * 当前 SPSC 队列并把最大值记到这里，旧积压帧不能再次发布。open/成功
     * reconfigure 会换句柄（viz_seq 从 1 重新计数），此时必须归零。 */
    mutable uint64_t mVizFloorSeq = 0;
    auradsp_viz_frame mIdleViz{};
};

}  // namespace jamesdsp::registrar
