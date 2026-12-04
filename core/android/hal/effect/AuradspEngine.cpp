/*
 * AuradspEngine.cpp — B4/M-A1：engine/ C ABI 包装实现。
 *
 * 线程契约（registrar/Engine.h）：process() 只在 registrar 工作线程，
 * RT-safe。auradsp_set_param 在控制线程（AIDL binder → setVendorParam，
 * 有 mutex，与 RT 无共享路径——引擎内部参数用原子快照）。
 */
#include "AuradspEngine.h"

#include <android/log.h>

#include <cmath>
#include <cstring>

#define LOG_TAG "AuradspEngine"
#define ALOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define ALOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)
#define ALOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

namespace jamesdsp::registrar {

namespace {

constexpr const char* kIdBassEnable = "bass.enable";
constexpr const char* kIdBassGain = "bass.gain";
constexpr const char* kIdEqEnable = "eq.enable";
constexpr const char* kIdReverbPreset = "reverb.preset";
constexpr const char* kIdSpatialEnable = "spatial.enable";
constexpr const char* kIdSpatialMix = "spatial.mix";

/* 静音帧：attach 后尚未处理到音频时 App 的 40ms 轮询也应拿到合法帧，
 * 否则每次 GET 都会把框架/App 打成错误日志风暴（viz.frame 是 get-only
 * 遥测，不是失败路径）。电平/频谱/声道全部给诚实地板值。 */
void fill_idle_viz(auradsp_viz_frame& f) {
    std::memset(&f, 0, sizeof(f));
    constexpr float kFloor = -120.0f;
    f.level_l_dbfs = kFloor;
    f.level_r_dbfs = kFloor;
    for (int i = 0; i < AURADSP_STAGE_MAX; ++i) {
        f.stage_levels_l[i] = kFloor;
        f.stage_levels_r[i] = kFloor;
    }
    for (int c = 0; c < AURADSP_CH_MAX; ++c) f.channel_levels[c] = kFloor;
    for (int s = 0; s < AURADSP_STAGE_MAX; ++s) {
        for (int c = 0; c < AURADSP_CH_MAX; ++c) f.stage_ch_levels[s][c] = kFloor;
    }
    f.channel_count = 0;
}

}  // namespace

AuradspEngine::~AuradspEngine() { close(); }

bool AuradspEngine::open(int sampleRate, int channels, size_t framesPerBuffer) {
    std::lock_guard<std::mutex> lk(mMutex);
    if (sampleRate <= 0 || framesPerBuffer == 0) return false;
    if (channels < 1 || channels > AURADSP_CH_MAX) {
        ALOGE("open: unsupported channels=%d", channels);
        return false;
    }
    if (mHandle) close();
    mHandle = auradsp_create(static_cast<float>(sampleRate),
                             static_cast<int>(framesPerBuffer));
    if (!mHandle) {
        ALOGE("open: auradsp_create failed (%s)", auradsp_last_error(nullptr));
        return false;
    }
    mRate = sampleRate;
    mChannels = channels;
    mBlock = framesPerBuffer;
    mFramesSinceLog.store(0);
    fill_idle_viz(mIdleViz);
    mHasViz = false;
    /* 接入即"处理中"：引擎默认链为直通，宿主参数到达前不改变声音。
     * 如需听感基线，B5c 会在 attach 后经 vendor 参数下发完整会话参数。 */
    ALOGI("open: rate=%d ch=%d block=%zu handle=%p", mRate, mChannels, mBlock,
          static_cast<void*>(mHandle));
    return true;
}

void AuradspEngine::process(const float* in, float* out, size_t frames, int channels) {
    if (!mHandle) {
        if (out != in) {
            std::memcpy(out, in, frames * static_cast<size_t>(channels) * sizeof(float));
        }
        return;
    }
    /* 引擎按创建期的立体声几何解释交织缓冲；声道不符时直通（不喂错位音频）。 */
    if (channels != mChannels) {
        if (out != in) {
            std::memcpy(out, in, frames * static_cast<size_t>(channels) * sizeof(float));
        }
        return;
    }
    /* in/out 可能同址（registrar 工作线程传入同一缓冲）；auradsp_process
     * 承诺 in==out 安全。 */
    auradsp_process(mHandle, in, out, static_cast<int>(frames));

    const float g = mPostGain.load(std::memory_order_relaxed);
    if (g != 1.0f) {
        const size_t n = frames * static_cast<size_t>(channels);
        for (size_t i = 0; i < n; ++i) out[i] *= g;
    }

    /* 诊断：≈1s 一次峰值（与 App 捕获泵同口径）；RT 侧仅整数/浮点累加。 */
    float pIn = 0.0f;
    float pOut = 0.0f;
    const size_t n = frames * static_cast<size_t>(channels);
    for (size_t i = 0; i < n; ++i) {
        const float a = std::fabs(in[i]);
        if (a > pIn) pIn = a;
        const float b = std::fabs(out[i]);
        if (b > pOut) pOut = b;
    }
    if (pIn > mPeakIn.load(std::memory_order_relaxed)) mPeakIn.store(pIn);
    if (pOut > mPeakOut.load(std::memory_order_relaxed)) mPeakOut.store(pOut);
    const uint64_t acc = mFramesSinceLog.fetch_add(frames) + frames;
    if (acc >= static_cast<uint64_t>(mRate)) {
        mFramesSinceLog.store(0);
        ALOGI("engine 1s: in=%.3f out=%.3f gain=%.2f", mPeakIn.exchange(0.0f),
              mPeakOut.exchange(0.0f), g);
    }
}

void AuradspEngine::reset() {
    std::lock_guard<std::mutex> lk(mMutex);
    if (!mHandle) return;
    /* 引擎无独立 reset 入口：销毁重建（控制线程，偶发）。 */
    auradsp_handle fresh =
        auradsp_create(static_cast<float>(mRate), static_cast<int>(mBlock));
    if (fresh) {
        auradsp_destroy(mHandle);
        mHandle = fresh;
        ALOGI("reset: engine recreated");
    } else {
        ALOGW("reset: recreate failed; keeping previous instance");
    }
}

void AuradspEngine::close() {
    std::lock_guard<std::mutex> lk(mMutex);
    if (mHandle) {
        auradsp_destroy(mHandle);
        mHandle = nullptr;
        ALOGI("close");
    }
}

bool AuradspEngine::setEngineParam(const char* id, const void* value, uint32_t bytes) {
    if (!mHandle) return false;
    const auradsp_status st = auradsp_set_param(mHandle, id, value, bytes);
    if (st != AURADSP_OK) {
        ALOGW("setParam %s failed: %d", id, static_cast<int>(st));
        return false;
    }
    return true;
}

bool AuradspEngine::getEngineParam(const char* id, void* out, uint32_t bytes) const {
    if (!mHandle) return false;
    return auradsp_get_param(mHandle, id, out, bytes) == AURADSP_OK;
}

bool AuradspEngine::setVendorParam(int32_t id, const void* data, size_t bytes) {
    std::lock_guard<std::mutex> lk(mMutex);
    if (!data || bytes < 4) return false;
    switch (id) {
        case VendorParamId::kBassBoostEnable:
            return setEngineParam(kIdBassEnable, data, 4);
        case VendorParamId::kBassBoostGainDb:
            return setEngineParam(kIdBassGain, data, 4);
        case VendorParamId::kReverbPreset:
            /* -1 = 关闭（引擎语义），0..18 = SF 预设。 */
            return setEngineParam(kIdReverbPreset, data, 4);
        case VendorParamId::kStereoMix: {
            const float mix = *static_cast<const float*>(data);
            const int32_t on = mix > 0.0f ? 1 : 0;
            const bool okOn = setEngineParam(kIdSpatialEnable, &on, 4);
            const bool okMix = on ? setEngineParam(kIdSpatialMix, data, 4) : true;
            return okOn && okMix;
        }
        case VendorParamId::kEqEnable:
            return setEngineParam(kIdEqEnable, data, 4);
        case VendorParamId::kPostGainDb: {
            const float db = *static_cast<const float*>(data);
            if (!std::isfinite(db) || db < -40.0f || db > 24.0f) return false;
            mPostGain.store(std::pow(10.0f, db / 20.0f), std::memory_order_relaxed);
            ALOGI("post gain: %.1f dB", db);
            return true;
        }
        default:
            return false;
    }
}

bool AuradspEngine::getVendorParam(int32_t id, void* out, size_t bytes) const {
    std::lock_guard<std::mutex> lk(mMutex);
    if (!out || bytes < 4) return false;
    switch (id) {
        case VendorParamId::kBassBoostGainDb:
            return getEngineParam(kIdBassGain, out, 4);
        case VendorParamId::kReverbPreset:
            return getEngineParam(kIdReverbPreset, out, 4);
        default:
            return false;
    }
}

bool AuradspEngine::setNamedParam(const char* id, const void* value, size_t bytes) {
    std::lock_guard<std::mutex> lk(mMutex);
    if (!id || !value || bytes == 0) return false;
    return setEngineParam(id, value, static_cast<uint32_t>(bytes));
}

bool AuradspEngine::getNamedParam(const char* id, void* out, size_t bytes) const {
    std::lock_guard<std::mutex> lk(mMutex);
    if (!id || !out || bytes == 0) return false;
    /* Root 经典模式反向上行（2026-12-04）：DSP 跑在效果 HAL 进程，App 侧
     * 本地 isolate 没有音频——频谱/电平/GR 只能从 HAL 回读。这里把引擎
     * RT 侧已发布的 auradsp_viz_frame 原样交给 App（SPSC 读侧，不加锁、
     * 不分配）。无新帧（静音/未处理）时回最近一帧或静音帧：get-only 遥测
     * 的"暂无数据"不是错误，否则 App 40ms 轮询会把框架/两侧日志打爆。 */
    if (std::strcmp(id, "viz.frame") == 0) {
        if (bytes < sizeof(auradsp_viz_frame)) return false;
        auto* frame = static_cast<auradsp_viz_frame*>(out);
        if (mHandle && auradsp_viz_read(mHandle, frame, 1) > 0) {
            mLastViz = *frame;
            mHasViz = true;
            return true;
        }
        *frame = mHasViz ? mLastViz : mIdleViz;
        return true;
    }
    return getEngineParam(id, out, static_cast<uint32_t>(bytes));
}

}  // namespace jamesdsp::registrar
