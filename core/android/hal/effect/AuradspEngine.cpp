/*
 * AuradspEngine.cpp — B4/M-A1：engine/ C ABI 包装实现。
 *
 * 线程契约（registrar/Engine.h）：process() 只在 registrar 工作线程，
 * RT-safe。auradsp_set_param 在控制线程（AIDL binder → setVendorParam，
 * 有 mutex，与 RT 无共享路径——引擎内部参数用原子快照）。
 *
 * 几何钉死（2026-12-05 审查 T3）：registrar 按 open() 的声道数备数据面缓冲，
 * 所以引擎的处理宽度必须恒等于它。open()/reset() 用 auradsp_request_geometry
 * 请求并记下 {代号, 声道, 模式}（mPinned），process() 只走带期望几何的
 * auradsp_process_geometry：首块激活该几何，此后别的几何请求不会被激活。
 * setMode()（2026-12-06 计划书 §4.6）只换模式不换宽度、不重建引擎，
 * 也走同一个几何代号发布路径；spatial.output / channels.layout 经参数面
 * 成功后同样重钉 mPinned，让新代号在下一块激活。
 */
#include "AuradspEngine.h"

#include "chain/channel_mask.h"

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
/* A-04/A-05：Root 模式 HRIR 二进制载荷（App 序列化，绕过 HAL 读不到
 * App 私有目录的问题）。格式：3×int32 LE(count,taps,rate) +
 * float32 LE dirs[count*2] + left[count*taps] + right[count*taps]。
 * 0 字节 = 清除 profile。上限 32×128，约 33 KB，远低于 binder/参数上限。 */
constexpr const char* kIdHrtfProfile = "spatial.hrtf.profile";

/* 参数影子总字节上限（T6）：正常会话参数集合不到 10 KB（最大的
 * liveprog.code / eq.curve 也只有数百字节到数 KB）；1 MiB 足够覆盖异常
 * 超长载荷，又不会让 reset 重放变成内存/时延黑洞。 */
constexpr size_t kParamShadowMaxBytes = 1u << 20;

/* 几何 id 不经引擎的普通参数面放行：宽度由 open() 钉死（见文件头）。
 * channels.mode 由 HAL 侧拦截后走 setMode()（几何代，不重建）；直接落到这里
 * 的仍是会话回放的原始包——放行即让引擎为永不激活的宽度做一轮模块重配
 * （reset_req 绑定目标代），没有任何收益。 */
bool isPinnedGeometryId(const char* id) {
    return std::strcmp(id, "channels.count") == 0 || std::strcmp(id, "channels.mode") == 0;
}

/* layout/output 属于完整几何但可经参数面下发：成功后必须重钉 mPinned
 * 采纳新代号；不重钉时按 ENG-24 契约旧 expected 保留旧 active 继续处理
 * （不直通、不 E_STATE），只是新 layout/output 永不切换。 */
bool isGeometryPayloadId(const char* id) {
    return std::strcmp(id, "spatial.output") == 0 ||
           std::strcmp(id, "channels.layout") == 0;
}

/* A-07：设置期被 E_PARAM 拒绝的内容型参数（曲线/脚本/路由/文件路径）单独
 * 记账。它们从未生效，绝不进入参数影子；reset/换率重放时计入 replayFailed，
 * 让「预设里有无效参数」在重放降级状态里可见。几何/控制参数与瞬态资源错误
 * （E_IO/E_STATE）不算，避免正常会话误报 degraded。 */
bool isRejectedShadowId(const char* id) {
    return std::strcmp(id, "arbmag.string") == 0 ||
           std::strcmp(id, "eq.curve") == 0 ||
           std::strcmp(id, "liveprog.code") == 0 ||
           std::strcmp(id, "liveprogmc.code") == 0 ||
           std::strcmp(id, "graph.order") == 0 ||
           std::strcmp(id, "convolver.ir.path") == 0 ||
           std::strcmp(id, "ddc.load") == 0;
}

/* 清除/卸载是动作参数而非持久状态：成功后不得进影子（否则以后加载的新值
 * 会在 reset 重放时被旧 clear 动作再清一次），并删除它清除的对象。 */
bool isClearActionId(const char* id) {
    return std::strcmp(id, "convolver.clear") == 0 ||
           std::strcmp(id, "liveprog.unload") == 0 ||
           std::strcmp(id, "liveprogmc.unload") == 0;
}

const char* clearActionTarget(const char* id) {
    if (std::strcmp(id, "convolver.clear") == 0) return "convolver.ir.path";
    if (std::strcmp(id, "liveprog.unload") == 0) return "liveprog.code";
    if (std::strcmp(id, "liveprogmc.unload") == 0) return "liveprogmc.code";
    return nullptr;
}

/* 空字符串是这些可卸载参数的合法清除请求（引擎 setter 接受 1 字节 NUL）；
 * HAL 入口把 0 字节转成 "\0" 下发，并从影子里删掉旧值。 */
bool isClearableStringId(const char* id) {
    return std::strcmp(id, "convolver.ir.path") == 0 ||
           std::strcmp(id, "ddc.load") == 0 ||
           std::strcmp(id, "arbmag.string") == 0;
}

bool isEmptyStringValue(const void* value, uint32_t bytes) {
    return bytes == 0 || (bytes == 1 && value && *(const char*)value == '\0');
}

/* SPSC seq 是 uint64 单调计数。用前向差比较：等于旧 floor 拒绝，普通递增
 * 接受，uint64 回绕到小序号时也不会被误判为旧帧；跨半程的异常大倒退仍拒绝。 */
bool isNewerVizSeq(uint64_t candidate, uint64_t floor) {
    return static_cast<int64_t>(candidate - floor) > 0;
}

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

/* T8（2026-12-05 审查 G3-8）：构造函数就填好静音帧。attach 之前 App 的
 * 40ms viz 轮询也要拿到 -120 dBFS 的地板帧，而不是全 0（0 dBFS 会显示成
 * "满电平"）。 */
AuradspEngine::AuradspEngine() { fill_idle_viz(mIdleViz); }

AuradspEngine::~AuradspEngine() { close(); }

bool AuradspEngine::open(int sampleRate, int channels, size_t framesPerBuffer) {
    std::lock_guard<std::mutex> lk(mMutex);
    if (sampleRate <= 0 || framesPerBuffer == 0) return false;
    /* 引擎几何只有 2/4/6/8 四档，没有 1 声道。此前 1..8 都被接受而句柄恒按
     * 2 声道创建：单声道时引擎向只备了 frames 个采样的缓冲写 2*frames 个
     * （2026-12-05 审查 G3-3）。registrar 以同一帧数备缓冲，引擎的处理宽度
     * 必须恒等于 open() 的声道数——钉死见文件头。 */
    if (channels != 2 && channels != 4 && channels != 6 && channels != 8) {
        ALOGE("open: unsupported channels=%d (engine geometry is 2/4/6/8)", channels);
        return false;
    }
    closeLocked();
    mHandle = auradsp_create(static_cast<float>(sampleRate),
                             static_cast<int>(framesPerBuffer));
    if (!mHandle) {
        ALOGE("open: auradsp_create failed (%s)", auradsp_last_error(nullptr));
        return false;
    }
    if (!pinGeometryLocked(channels, 0)) {
        ALOGE("open: cannot pin %dch geometry", channels);
        auradsp_destroy(mHandle);
        mHandle = nullptr;
        return false;
    }
    mRate = sampleRate;
    mChannels = channels;
    mBlock = framesPerBuffer;
    mFramesSinceLog.store(0);
    fill_idle_viz(mIdleViz);
    mHasViz = false;
    mVizFloorSeq = 0;
    /* 新会话从出厂态开始：影子随 closeLocked() 已清空，这里再明确一次，
     * 之后到达的参数按首次出现顺序重新积累。 */
    mParamShadow.clear();
    mParamShadowBytes = 0;
    mParamRejected.clear();
    mParamRejectedBytes = 0;
    /* 接入即"处理中"：引擎默认链为直通，宿主参数到达前不改变声音。
     * 如需听感基线，B5c 会在 attach 后经 vendor 参数下发完整会话参数。 */
    ALOGI("open: rate=%d ch=%d block=%zu handle=%p", mRate, mChannels, mBlock,
          static_cast<void*>(mHandle));
    return true;
}

void AuradspEngine::setChannelLayout(uint32_t inputMask, uint32_t outputMask) {
    std::lock_guard<std::mutex> lk(mMutex);
    auto buildMap = [&](uint32_t mask, int* map) -> bool {
        for (int i = 0; i < 8; ++i) map[i] = i;
        if (mask == 0 || mChannels < 1 || mChannels > 8) return false;
        const unsigned norm = chmap_mask_normalize(mChannels, mask);
        if (norm == 0) return false;
        int winToEng[8] = {0, 1, 2, 3, 4, 5, 6, 7};
        if (!chmap_mask_win_to_eng(mChannels, norm, winToEng)) return false;
        bool identity = true;
        for (int i = 0; i < mChannels; ++i) {
            map[i] = winToEng[i];
            if (map[i] != i) identity = false;
        }
        return !identity;
    };
    mInPermute = buildMap(inputMask, mInMap);
    mOutPermute = buildMap(outputMask, mOutMap);
    const size_t need = mBlock * static_cast<size_t>(mChannels);
    if ((mInPermute || mOutPermute) && need > 0) {
        if (mPermIn.size() < need) mPermIn.resize(need);
        if (mPermOut.size() < need) mPermOut.resize(need);
    }
    if (mInPermute || mOutPermute) {
        ALOGI("channel layout: inMask=0x%X outMask=0x%X ch=%d inPerm=%d outPerm=%d",
              inputMask, outputMask, mChannels, mInPermute ? 1 : 0,
              mOutPermute ? 1 : 0);
    }
}

void AuradspEngine::process(const float* in, float* out, size_t frames, int channels) {
    if (!mHandle) {
        if (out != in) {
            std::memcpy(out, in, frames * static_cast<size_t>(channels) * sizeof(float));
        }
        return;
    }
    /* 调用方契约：声道数必须是 open() 的宽度（registrar 以它备缓冲）。 */
    if (channels != mChannels) {
        if (out != in) {
            std::memcpy(out, in, frames * static_cast<size_t>(channels) * sizeof(float));
        }
        return;
    }
    /* in/out 可能同址（registrar 工作线程传入同一缓冲）；auradsp_process
     * 承诺 in==out 安全。带期望几何的入口：首块激活钉死几何（打开宽度非
     * 默认 2 声道时），此后别的几何请求都不会被激活——即使有 channels.count
     * 漏进参数面，RT 宽度也不会变成超出缓冲的值。几何不符时引擎在触碰样本
     * 前返回错误，这里保持缓冲原样（同址即直通，异址则拷贝）。 */
    auradsp_geometry expected{};
    bool haveExpected = false;
    /* RV27 E-03：与引擎 geometry_snapshot.h 同口径全 seq_cst——relaxed
     * payload + release fence 形式上不保证 payload 写排在奇数 seq 之后。 */
    for (int attempt = 0; attempt < 8; ++attempt) {
        const uint32_t s1 = mPinnedSeq.load(std::memory_order_seq_cst);
        if ((s1 & 1u) != 0) continue;
        const uint64_t generation =
                mPinnedGeneration.load(std::memory_order_seq_cst);
        const int32_t pinnedChannels =
                mPinnedChannels.load(std::memory_order_seq_cst);
        const int32_t pinnedMode =
                mPinnedMode.load(std::memory_order_seq_cst);
        const uint32_t s2 = mPinnedSeq.load(std::memory_order_seq_cst);
        if (s1 != s2) continue;
        if (generation == 0) break;
        expected.generation = generation;
        expected.channels = pinnedChannels;
        expected.mode = pinnedMode;
        haveExpected = true;
        break;
    }
    const size_t samples = frames * static_cast<size_t>(channels);
    const bool canPermute = mBlock > 0 && frames <= mBlock &&
                            samples <= mPermIn.size() &&
                            samples <= mPermOut.size();
    const bool permIn = mInPermute && canPermute;
    const bool permOut = mOutPermute && canPermute;
    const float* engineIn = in;
    float* engineOut = out;
    if (permIn) {
        for (size_t f = 0; f < frames; ++f) {
            const float* src = in + f * static_cast<size_t>(channels);
            float* dst = mPermIn.data() + f * static_cast<size_t>(channels);
            for (int i = 0; i < channels; ++i) dst[mInMap[i]] = src[i];
        }
        engineIn = mPermIn.data();
    }
    if (permOut) {
        engineOut = mPermOut.data();
    }
    const auradsp_status geometryStatus =
            haveExpected
                ? auradsp_process_geometry(mHandle, engineIn, engineOut,
                                           static_cast<int>(frames), &expected)
                : AURADSP_E_PARAM;
    if (geometryStatus == AURADSP_OK && permOut) {
        for (size_t f = 0; f < frames; ++f) {
            const float* src = mPermOut.data() + f * static_cast<size_t>(channels);
            float* dst = out + f * static_cast<size_t>(channels);
            for (int i = 0; i < channels; ++i) dst[i] = src[mOutMap[i]];
        }
    }
    if (geometryStatus != AURADSP_OK) {
        if (out != in) {
            std::memcpy(out, in, frames * static_cast<size_t>(channels) * sizeof(float));
        }
        return;
    }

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
    /* 引擎无独立 reset 入口：销毁重建（控制线程，偶发）。reset() 就是
     * reconfigure(当前率) 的薄封装——同一段实现，行为不变（T6：重建会把参数
     * 抹回出厂态，按参数影子重放，保住「reset 保留配置」契约）。 */
    if (!reconfigureLocked(mRate)) {
        ALOGW("reset: recreate failed; keeping previous instance");
        return;
    }
    ALOGI("reset: engine recreated, replayed %d/%d params (failed %d)", mLastReplayReplayed,
          mLastReplayTotal, mLastReplayFailed);
}

bool AuradspEngine::reconfigure(int sampleRate) {
    std::lock_guard<std::mutex> lk(mMutex);
    if (!mHandle) {
        ALOGW("reconfigure: no engine handle (session closed or never opened)");
        return false;
    }
    return reconfigureLocked(sampleRate);
}

/* 换率重建（计划书 §4.4）。顺序：新句柄建好并钉住几何 → 重放影子 → 销毁旧句柄。
 * 与计划书字面的"先销毁旧句柄"有一处刻意差别：失败时必须保住旧实例，否则
 * reset()（＝reconfigure(mRate)）的既有语义（重建失败保留原实例）会被破坏。
 * "绝不回旧率引擎"不靠句柄状态保证，而由 HAL 的旁通闸门保证：reconfigure 返回
 * false 时 HAL 常开旁通，旧实例永不参与处理。 */
bool AuradspEngine::reconfigureLocked(int sampleRate) {
    if (sampleRate < 8000 || sampleRate > 192000) {
        ALOGW("reconfigure: rate %d outside [8000,192000]", sampleRate);
        return false;
    }
    if (mChannels != 2 && mChannels != 4 && mChannels != 6 && mChannels != 8) {
        ALOGW("reconfigure: %dch has no engine geometry", mChannels);
        return false;
    }
    auradsp_handle fresh =
            auradsp_create(static_cast<float>(sampleRate), static_cast<int>(mBlock));
    if (!fresh) {
        ALOGW("reconfigure: auradsp_create(%d, %zu) failed (%s); keeping previous instance",
              sampleRate, mBlock, auradsp_last_error(nullptr));
        return false;
    }
    /* pinGeometryLocked 只认 mHandle，所以临时换上新句柄再钉；失败则换回来并把
     * 新句柄丢掉——旧实例（旧率）保持可用，HAL 侧仍会旁通。 */
    auradsp_handle previous = mHandle;
    const auradsp_geometry previousPinned = mPinned;
    mHandle = fresh;
    if (!pinGeometryLocked(mChannels, mPinned.mode)) {
        mHandle = previous;
        storePinnedLocked(previousPinned);
        auradsp_destroy(fresh);
        ALOGW("reconfigure: cannot pin %dch/%dmode at %d Hz; keeping previous instance",
              mChannels, mPinned.mode, sampleRate);
        return false;
    }
    const int replayed = replayParamsLocked();
    if (!pinGeometryLocked(mChannels, mPinned.mode)) {
        mHandle = previous;
        storePinnedLocked(previousPinned);
        auradsp_destroy(fresh);
        ALOGW("reconfigure: cannot repin geometry after replay; keeping previous instance");
        return false;
    }
    mRate = sampleRate;
    /* 新实例没有任何 viz 帧，旧帧属于上一代句柄（T8）。句柄的 viz_seq 从 1
     * 重新计数，因此失效 floor 也必须随新代清零；旧句柄已销毁，不存在跨代
     * 旧帧残留。 */
    mHasViz = false;
    mVizFloorSeq = 0;
    mFramesSinceLog.store(0);
    const int rejected = static_cast<int>(mParamRejected.size());
    mLastReplayTotal = static_cast<int>(mParamShadow.size()) + rejected;
    mLastReplayReplayed = replayed;
    mLastReplayFailed = mLastReplayTotal - replayed;
    auradsp_destroy(previous);
    ALOGI("reconfigure: rate=%d ch=%d mode=%d block=%zu handle=%p replayed %d/%d (failed %d, rejected %d)",
          mRate, mPinned.channels, mPinned.mode, mBlock, static_cast<void*>(mHandle),
          mLastReplayReplayed, mLastReplayTotal, mLastReplayFailed, rejected);
    return true;
}

int AuradspEngine::replayTotalCount() const {
    std::lock_guard<std::mutex> lk(mMutex);
    return mLastReplayTotal;
}

int AuradspEngine::replayReplayedCount() const {
    std::lock_guard<std::mutex> lk(mMutex);
    return mLastReplayReplayed;
}

int AuradspEngine::replayFailedCount() const {
    std::lock_guard<std::mutex> lk(mMutex);
    return mLastReplayFailed;
}

void AuradspEngine::invalidateViz() {
    std::lock_guard<std::mutex> lk(mMutex);
    /* R5：清缓存只是第一步。SPSC 里可能还压着失效前由 RT 发布、尚未被
     * getNamedParam 读走的帧；只清 mHasViz 会在下一次轮询把它们当成“新帧”
     * 重新发布。这里排空当前队列并记录最大 seq 作为旧代下限。队列容量为 64，
     * 单帧临时变量在控制线程栈上复用；不触碰 RT 侧任何状态。 */
    mHasViz = false;
    if (!mHandle) return;
    auradsp_viz_frame f{};
    for (uint32_t i = 0; i < 64 && auradsp_viz_read(mHandle, &f, 1) > 0; ++i) {
        if (isNewerVizSeq(f.seq, mVizFloorSeq)) mVizFloorSeq = f.seq;
    }
    /* 锁顺序：HAL 侧调用点可能持 HAL mMutex，与本函数「HAL mMutex → 引擎
     * mMutex」的既有顺序一致；RESET/重建路径则只持数据面块锁后进入。 */
}

void AuradspEngine::close() {
    std::lock_guard<std::mutex> lk(mMutex);
    closeLocked();
}

void AuradspEngine::closeLocked() {
    if (mHandle) {
        auradsp_destroy(mHandle);
        mHandle = nullptr;
        ALOGI("close");
    }
    /* 会话结束：缓存帧属于已销毁的句柄（T8），参数影子也不该跨会话复活。 */
    mHasViz = false;
    mVizFloorSeq = 0;
    mParamShadow.clear();
    mParamShadowBytes = 0;
    mParamRejected.clear();
    mParamRejectedBytes = 0;
    mLastReplayTotal = 0;
    mLastReplayReplayed = 0;
    mLastReplayFailed = 0;
}

void AuradspEngine::storePinnedLocked(const auradsp_geometry& g) {
    mPinned = g;
    /* RV27 E-03：seq_cst 发布（同 geometry_snapshot.h）——奇数 seq 先于
     * payload、偶数 seq 后于 payload 的全序由 seq_cst 本身保证。 */
    const uint32_t seq = mPinnedSeq.load(std::memory_order_seq_cst);
    mPinnedSeq.store(seq + 1, std::memory_order_seq_cst);
    mPinnedGeneration.store(g.generation, std::memory_order_seq_cst);
    mPinnedChannels.store(g.channels, std::memory_order_seq_cst);
    mPinnedMode.store(g.mode, std::memory_order_seq_cst);
    mPinnedSeq.store(seq + 2, std::memory_order_seq_cst);
}

bool AuradspEngine::pinGeometryLocked(int channels, int mode) {
    if (!mHandle) return false;
    uint64_t generation = 0;
    if (auradsp_request_geometry(mHandle, static_cast<int32_t>(channels), static_cast<int32_t>(mode),
                                 &generation) != AURADSP_OK ||
        generation == 0) {
        return false;
    }
    storePinnedLocked({generation, channels, mode});
    return true;
}

/* 模式重钉：只发布几何代号，不重建引擎、不碰样本（计划书 §4.6）。
 * 前置条件：调用方已持数据面块锁（见头文件）。 */
bool AuradspEngine::setMode(int mode) {
    std::lock_guard<std::mutex> lk(mMutex);
    if (!mHandle) return false;
    if (mode != 0 && mode != 1) return false;
    /* 宽度必须仍是 open() 钉死的那一档，否则新几何与数据面缓冲不符。 */
    if (mChannels != 2 && mChannels != 4 && mChannels != 6 && mChannels != 8) return false;
    uint64_t generation = 0;
    if (auradsp_request_geometry(mHandle, static_cast<int32_t>(mChannels),
                                 static_cast<int32_t>(mode), &generation) != AURADSP_OK ||
        generation == 0) {
        return false;
    }
    storePinnedLocked({generation, mChannels, mode});
    return true;
}

bool AuradspEngine::setGeometryMode(int mode) { return setMode(mode); }

bool AuradspEngine::getPinnedGeometry(uint64_t* generation, int* channels, int* mode) const {
    std::lock_guard<std::mutex> lk(mMutex);
    if (!mHandle) return false;
    if (generation) *generation = mPinned.generation;
    if (channels) *channels = mPinned.channels;
    if (mode) *mode = mPinned.mode;
    return true;
}

/* T6：参数影子。按 id 去重、保留首次出现顺序；更新就地覆盖并调整字节账。
 * 超上限的写入不记录（引擎仍已收到该值；reset 后这一条会回出厂态并告警）。 */
void AuradspEngine::recordParamLocked(const char* id, const void* value, uint32_t bytes) {
    if (!id || !value || bytes == 0) return;
    if (isPinnedGeometryId(id)) return; /* 防御：几何 id 不允许进入影子 */
    for (auto& rec : mParamShadow) {
        if (rec.id != id) continue;
        const size_t oldBytes = rec.bytes.size();
        const size_t delta = bytes > oldBytes ? static_cast<size_t>(bytes) - oldBytes : 0;
        if (mParamShadowBytes + delta > kParamShadowMaxBytes) {
            ALOGW("param shadow full (%zu B), dropping update of '%s' (%u B)",
                  mParamShadowBytes, id, bytes);
            return;
        }
        rec.bytes.assign(static_cast<const uint8_t*>(value),
                         static_cast<const uint8_t*>(value) + bytes);
        mParamShadowBytes = mParamShadowBytes - oldBytes + bytes;
        return;
    }
    if (mParamShadowBytes + bytes > kParamShadowMaxBytes) {
        ALOGW("param shadow full (%zu B), dropping new '%s' (%u B)", mParamShadowBytes, id,
              bytes);
        return;
    }
    ParamRecord rec;
    rec.id = id;
    rec.bytes.assign(static_cast<const uint8_t*>(value),
                     static_cast<const uint8_t*>(value) + bytes);
    mParamShadow.push_back(std::move(rec));
    mParamShadowBytes += bytes;
}

void AuradspEngine::recordRejectedLocked(const char* id, const void* value, uint32_t bytes) {
    if (!id || !value || bytes == 0) return;
    for (auto& rec : mParamRejected) {
        if (rec.id != id) continue;
        const size_t oldBytes = rec.bytes.size();
        const size_t delta = bytes > oldBytes ? static_cast<size_t>(bytes) - oldBytes : 0;
        if (mParamRejectedBytes + delta > kParamShadowMaxBytes) return;
        rec.bytes.assign(static_cast<const uint8_t*>(value),
                         static_cast<const uint8_t*>(value) + bytes);
        mParamRejectedBytes = mParamRejectedBytes - oldBytes + bytes;
        return;
    }
    if (mParamRejectedBytes + bytes > kParamShadowMaxBytes) return;
    ParamRecord rec;
    rec.id = id;
    rec.bytes.assign(static_cast<const uint8_t*>(value),
                     static_cast<const uint8_t*>(value) + bytes);
    mParamRejected.push_back(std::move(rec));
    mParamRejectedBytes += bytes;
}

void AuradspEngine::eraseRejectedLocked(const char* id) {
    if (!id) return;
    for (auto it = mParamRejected.begin(); it != mParamRejected.end(); ++it) {
        if (it->id != id) continue;
        mParamRejectedBytes -= it->bytes.size();
        mParamRejected.erase(it);
        return;
    }
}

bool AuradspEngine::applyHrtfProfileLocked(const void* value, size_t bytes) {
    if (!mHandle) return false;
    if (bytes == 0) {
        return auradsp_hrtf_clear(mHandle) == 0;
    }
    if (!value || bytes < 12 || (bytes - 12) % 4 != 0) return false;
    int32_t head[3] = {0, 0, 0};
    std::memcpy(head, value, sizeof(head));
    const int count = head[0], taps = head[1], rate = head[2];
    if (count < 1 || count > 32 || taps < 8 || taps > 128 ||
        rate < 8000 || rate > 192000) {
        return false;
    }
    const size_t dirsFloats = static_cast<size_t>(count) * 2;
    const size_t irFloats = static_cast<size_t>(count) * static_cast<size_t>(taps);
    const size_t need = 12 + (dirsFloats + irFloats * 2) * sizeof(float);
    if (bytes != need) return false;
    const uint8_t* raw = static_cast<const uint8_t*>(value) + 12;
    std::vector<float> data(dirsFloats + irFloats * 2);
    std::memcpy(data.data(), raw, data.size() * sizeof(float));
    for (float v : data) {
        if (!std::isfinite(v)) return false;
    }
    const float* dirs = data.data();
    const float* left = dirs + dirsFloats;
    const float* right = left + irFloats;
    return auradsp_hrtf_load(mHandle, dirs, left, right, count, taps, rate) == 0;
}

void AuradspEngine::eraseParamLocked(const char* id) {
    if (!id) return;
    for (auto it = mParamShadow.begin(); it != mParamShadow.end(); ++it) {
        if (it->id != id) continue;
        mParamShadowBytes -= it->bytes.size();
        mParamShadow.erase(it);
        return;
    }
}

int AuradspEngine::replayParamsLocked() {
    if (!mHandle) return 0;
    int failed = 0;
    for (const auto& rec : mParamShadow) {
        if (rec.id == kIdHrtfProfile) {
            if (!applyHrtfProfileLocked(rec.bytes.data(), rec.bytes.size())) {
                ++failed;
                ALOGW("replay '%s' failed", rec.id.c_str());
            }
            continue;
        }
        const auradsp_status st = auradsp_set_param(
                mHandle, rec.id.c_str(), rec.bytes.data(), static_cast<uint32_t>(rec.bytes.size()));
        if (st != AURADSP_OK) {
            ++failed;
            ALOGW("replay '%s' failed: %d", rec.id.c_str(), static_cast<int>(st));
        }
    }
    return static_cast<int>(mParamShadow.size()) - failed;
}

bool AuradspEngine::setEngineParam(const char* id, const void* value, uint32_t bytes) {
    if (!mHandle) return false;
    const auradsp_status st = auradsp_set_param(mHandle, id, value, bytes);
    if (st != AURADSP_OK) {
        ALOGW("setParam %s failed: %d", id, static_cast<int>(st));
        if (st == AURADSP_E_PARAM && bytes > 0 && isRejectedShadowId(id)) {
            recordRejectedLocked(id, value, bytes);
        }
        return false;
    }
    eraseRejectedLocked(id);
    if (isClearActionId(id)) {
        const char* target = clearActionTarget(id);
        if (target) {
            eraseParamLocked(target);
            eraseRejectedLocked(target);
        }
        return true;
    }
    if (isClearableStringId(id) && isEmptyStringValue(value, bytes)) {
        eraseParamLocked(id);
        return true;
    }
    if (isGeometryPayloadId(id) &&
        !pinGeometryLocked(mChannels, mPinned.mode)) {
        /* RV27 E-05：payload 已被引擎接受、pending 代已发布，只是 mPinned
         * 未采纳（旧 active 按 ENG-24 继续处理）。值已生效就必须入影子，
         * 否则 reset 重放丢它、下次成功重钉又让它「复活」，两侧不一致。
         * 仍返回 false 让调用方知道采纳未完成。 */
        ALOGW("setParam %s: payload accepted but repin failed; "
              "recorded in shadow, pending generation not yet adopted", id);
        recordParamLocked(id, value, bytes);
        return false;
    }
    /* 成功的写入才进影子：失败值不会在 reset 后凭空出现（T6）。 */
    recordParamLocked(id, value, bytes);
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
    if (!id) return false;
    if (std::strcmp(id, kIdHrtfProfile) == 0) {
        if (bytes > 0 && !value) return false;
        const bool ok = applyHrtfProfileLocked(value, bytes);
        if (!ok) return false;
        if (bytes == 0) {
            eraseParamLocked(id);
        } else {
            recordParamLocked(id, value, static_cast<uint32_t>(bytes));
        }
        return true;
    }
    if (bytes == 0) {
        if (isClearableStringId(id)) {
            static const char kEmpty = '\0';
            return setEngineParam(id, &kEmpty, 1);
        }
        return false;
    }
    if (!value) return false;
    if (isPinnedGeometryId(id)) {
        ALOGW("setNamedParam '%s' rejected: geometry pinned to %dch by open()", id, mChannels);
        return false;
    }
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
        if (mHandle) {
            /* 取空当前 SPSC 积压，只发布严格新于失效下限的帧；逐条读到队尾，
             * 使后排更新的帧不会被队首旧帧挡住。单帧暂存约 1.6 KiB，且全在
             * binder/控制线程，绝不在 RT 侧。 */
            bool accepted = false;
            auradsp_viz_frame f{};
            for (uint32_t i = 0; i < 64 && auradsp_viz_read(mHandle, &f, 1) > 0; ++i) {
                if (isNewerVizSeq(f.seq, mVizFloorSeq)) {
                    mVizFloorSeq = f.seq;
                    mLastViz = f;
                    mHasViz = true;
                    accepted = true;
                }
            }
            if (accepted) {
                *frame = mLastViz;
                return true;
            }
        }
        *frame = mHasViz ? mLastViz : mIdleViz;
        return true;
    }
    return getEngineParam(id, out, static_cast<uint32_t>(bytes));
}

}  // namespace jamesdsp::registrar
