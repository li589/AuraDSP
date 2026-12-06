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
    void process(const float* in, float* out, size_t frames, int channels) override;
    void reset() override;
    void close() override;
    const char* name() const override { return "AuraDSP"; }

    bool setVendorParam(int32_t id, const void* data, size_t bytes) override;
    bool getVendorParam(int32_t id, void* out, size_t bytes) const override;
    bool setNamedParam(const char* id, const void* value, size_t bytes) override;
    bool getNamedParam(const char* id, void* out, size_t bytes) const override;

private:
    bool setEngineParam(const char* id, const void* value, uint32_t bytes);
    bool getEngineParam(const char* id, void* out, uint32_t bytes) const;
    /* 持锁清理：open()/close()/reset() 共用。mMutex 非递归，open() 不得调用
     * close()（2026-12-05 审查 G3-4：open 失败后框架重试即在 binder 线程自锁）。 */
    void closeLocked();
    /* 请求 channels 声道（模式 0）并钉死：成功后 mPinned = {代号, 声道, 模式}。
     * 调用方持 mMutex，mHandle 必须有效。 */
    bool pinGeometryLocked(int channels);
    /* 参数影子（T6，2026-12-05 审查 G3-6）：每次成功的引擎参数写入按 id 去重、
     * 保留首次出现顺序记一份最新值；reset() 销毁重建后按同一顺序重放，
     * 满足 Engine.h「reset 保留配置」契约。超 1 MiB 的写入丢弃并告警。
     * 调用方持 mMutex。 */
    void recordParamLocked(const char* id, const void* value, uint32_t bytes);
    int replayParamsLocked();

    mutable std::mutex mMutex;            /* 控制面参数桥（非 RT 路径） */
    auradsp_handle mHandle = nullptr;
    /* 钉死几何（2026-12-05 审查 T3）：registrar 只按打开宽度备缓冲，process 经
     * auradsp_process_geometry 只处理这一代；经参数面到达的其它几何请求不会
     * 被激活。open() 与 reset()（销毁重建）之后都必须重新钉。 */
    auradsp_geometry mPinned{};
    int mRate = 0;
    int mChannels = 0;
    size_t mBlock = 0;
    std::atomic<float> mPostGain{1.0f};

    struct ParamRecord {
        std::string id;
        std::vector<uint8_t> bytes;
    };
    std::vector<ParamRecord> mParamShadow;  /* 首次出现顺序，同 id 就地更新 */
    size_t mParamShadowBytes = 0;

    /* 诊断（RT 侧只写原子计数器/峰值） */
    std::atomic<uint64_t> mFramesSinceLog{0};
    std::atomic<float> mPeakIn{0.0f};
    std::atomic<float> mPeakOut{0.0f};

    /* Root 反向上行（2026-12-04）：`viz.frame` 每 40ms 被 App 轮询。无新帧
     * （静音/未处理）时返回最近一帧或出厂静音帧，避免 GET 失败把框架/App
     * 打成错误日志风暴。mMutex 保护（控制线程）。 */
    mutable auradsp_viz_frame mLastViz{};
    mutable bool mHasViz = false;
    auradsp_viz_frame mIdleViz{};
};

}  // namespace jamesdsp::registrar
