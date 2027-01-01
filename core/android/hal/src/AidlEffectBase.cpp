/*
 * AidlEffectBase.cpp — AIDL effect skeleton (extracted from the verified
 * spike-global-effect implementation; see docs/Spike2-AIDL效果库验证报告.md).
 */
#define LOG_TAG "JDSP_Registrar"
#include <registrar/AidlEffectBase.h>
#include <registrar/DataPlaneLimits.h>
#include <registrar/GeometryIntent.h>

#include <aidl/android/hardware/audio/effect/DefaultExtension.h>
#include <aidl/android/media/audio/common/AudioConfig.h>
#include <aidl/android/media/audio/common/PcmType.h>
#include <utils/Log.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <exception>
#include <optional>
#include <string>
#include <vector>

/* Constants aligned with system/audio_effects/aidl_effects_utils.h */
static constexpr uint32_t kEventFlagDataMqNotEmpty = 0x1 << 11;
/* Worker EventFlag wait timeout: bounds how long a worker can stay stuck in
 * wait() after mExit is set. AOSP relies on wake() alone; we add a timeout
 * as belt-and-braces (crash postmortem 2026-10-08: close() joined a worker
 * blocked in no-timeout wait -> audioserver TimeCheck timeout -> reboot). */
static constexpr int64_t kEfWaitTimeoutNs = 100'000'000;   // 100ms
/* Status MQ depth is 1; if the framework stops consuming status while audio
 * still flows, an unbounded writeBlocking would stall the worker thread forever
 * (and, before the T5 lock split, hold mMutex and deadlock close()). Bound it
 * and treat failure as best-effort. */
static constexpr int64_t kStatusWriteTimeoutNs = 50'000'000;  // 50ms
/* legacy effect_param_t header: status + psize + vsize (system/audio_effect.h,
 * data 为零长数组，sizeof = 12)。早前按 8 字节解析会把 status 当 psize——
 * 真机 v0.5.3 首测即暴露（psize=0/vsize=4 的错位日志）。status 由客户端
 * 组包时可能未初始化，一律忽略。 */
static constexpr size_t kLegacyParamStatusOffset = 0;
static constexpr size_t kLegacyParamPsizeOffset = sizeof(uint32_t);
static constexpr size_t kLegacyParamVsizeOffset = 2 * sizeof(uint32_t);
static constexpr size_t kLegacyParamHeader = 3 * sizeof(uint32_t);
/* T19（2026-12-06 五域审查）：psize/vsize 来自对端字节，先做上下限校验再参与
 * 任何长度运算。参数区上限 1 MiB 远高于任何合法命名参数（名字 ≤255 B），
 * 32 位 psize 的 `((psize-1)/4+1)*4` 在接近 0xFFFFFFFF 时回绕的安全隐患
 * 因此被排除；paddedPsize 一律用 64 位中间量计算。 */
static constexpr uint32_t kLegacyParamMaxPsize = 1u << 20;

/* R4（2026-12-06 审查）：vsize 同样来自对端字节，必须设上限。缺上限时
 * 32 位 size_t 上 `paddedPsize + vsize` 会按 32 位回绕（vsize = 2^32 -
 * paddedPsize 使和为 0），整段剩余长度检查被绕过：GET 可在 vector 尾后写
 * 整个 SessionStateFrame，SET 可把近 4 GiB 的值区长度交给引擎。
 * 上限取 4 MiB —— 远高于任何已知参数（liveprog.code / arbmag.string
 * 各 256 KiB、eq.curve 4 KiB、viz.frame 1600 B），又远小于回绕所需量级。
 * 注意：这只解决"值区多大算合法"，长度运算本身也一律用 uint64_t 做
 * （见两处 paddedPsize64），两层都要有。 */
static constexpr uint32_t kLegacyParamMaxVsize = 4u << 20;

/* 引擎可用的采样率区间（auradsp_create 的门槛，engine/auradsp_engine.cpp:190-193）。
 * 越界不是拒绝会话的理由，而是直通的理由（2026-12-06 计划书 §4.2）。 */
static constexpr int32_t kEngineMinRate = 8000;
static constexpr int32_t kEngineMaxRate = 192000;

/* 换率重建失败后的退避窗口（计划书 §4.4 T5 / §4.7 "重建失败"）。同一目标率在
 * 窗口内不再重试：反复失败的重建只会延长旁通、放大断音，且 create 失败多为
 * OOM/资源类，立刻重试几乎必然再失败。 */
#ifndef AURADSP_RATE_REBUILD_BACKOFF_SECONDS
#define AURADSP_RATE_REBUILD_BACKOFF_SECONDS 60
#endif
/* 主机锁模型可用编译期覆盖缩短等待；正式 Android 构建不定义该宏，恒为 60s。 */
static constexpr auto kRateRebuildBackoff =
        std::chrono::seconds(AURADSP_RATE_REBUILD_BACKOFF_SECONDS);
/* 重建线程下手前的"等一个块"上界（§4.4 T1→T2）。有音频流动时一个块就结束等待
 * （几毫秒）；没有音频流动时到点就继续——这段等待只会推迟重建，不会推迟任何
 * 正在播的声音（此刻队列是空的）。 */
static constexpr auto kRebuildLeadWait = std::chrono::milliseconds(250);

namespace jamesdsp::registrar {

using ::aidl::android::hardware::audio::effect::BassBoost;
using ::aidl::android::hardware::audio::effect::DefaultExtension;
using ::aidl::android::hardware::audio::effect::Equalizer;
using ::aidl::android::hardware::audio::effect::PresetReverb;
using ::aidl::android::hardware::audio::effect::VendorExtension;

AidlEffectBase::AidlEffectBase(const Descriptor& desc, std::shared_ptr<IAudioEngine> engine)
    : mDescriptor(desc),
      mName(desc.common.name),
      mEngine(std::move(engine)) {}

AidlEffectBase::~AidlEffectBase() {
    /* Same ordering as close(): wake flags/worker first, join without
     * holding mMutex, then clean up. The rate-rebuild thread (P2) is joined
     * first: it publishes state under mMutex, so it must not be waited on
     * while we hold that lock. */
    mBypass.store(true, std::memory_order_release);
    stopRebuildThread();
    {
        std::lock_guard tl(mThreadMutex);
        mStop = true;
        mExit = true;
    }
    mCv.notify_all();
    if (mEfGroup) mEfGroup->wake(kEventFlagDataMqNotEmpty);
    if (mThread.joinable()) mThread.join();
    std::lock_guard lg(mMutex);
    if (mEfGroup) {
        EventFlag::deleteEventFlag(&mEfGroup);
        mEfGroup = nullptr;
    }
}

/* AND-12 异常屏障：-fexceptions 构建下 bad_alloc/线程创建失败等
 * 绝不穿透 binder 边界。open 失败路径额外回收半建资源。 */
::ndk::ScopedAStatus AidlEffectBase::open(const Parameter::Common& common,
                                          const std::optional<Parameter::Specific>& specific,
                                          OpenEffectReturn* ret) {
    try {
        return openImpl(common, specific, ret);
    } catch (const std::exception& e) {
        ALOGE("%s open: exception %s", mName.c_str(), e.what());
        try {
            bool cleanup = false;
            {
                std::lock_guard lg(mMutex);
                mOpening = false;
                if (mState == State::INIT && !mClosing) {
                    releaseResourcesLocked();
                    cleanup = true;
                }
            }
            if (cleanup) mEngine->close();
        } catch (...) {
        }
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
    } catch (...) {
        ALOGE("%s open: unknown exception", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
    }
}

::ndk::ScopedAStatus AidlEffectBase::close() {
    try {
        return closeImpl();
    } catch (...) {
        ALOGE("%s close: exception", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
}

::ndk::ScopedAStatus AidlEffectBase::command(CommandId in_commandId) {
    try {
        return commandImpl(in_commandId);
    } catch (...) {
        ALOGE("%s command: exception", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
}

::ndk::ScopedAStatus AidlEffectBase::setParameter(const Parameter& in_param) {
    try {
        return setParameterImpl(in_param);
    } catch (...) {
        ALOGE("%s setParameter: exception", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
}

::ndk::ScopedAStatus AidlEffectBase::getParameter(const Parameter::Id& in_paramId,
                                                  Parameter* _aidl_return) {
    try {
        return getParameterImpl(in_paramId, _aidl_return);
    } catch (...) {
        ALOGE("%s getParameter: exception", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
}

::ndk::ScopedAStatus AidlEffectBase::reopen(OpenEffectReturn* _aidl_return) {
    try {
        return reopenImpl(_aidl_return);
    } catch (...) {
        ALOGE("%s reopen: exception", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
}

uint32_t layoutMaskOf(const AudioChannelLayout& layout) {
    if (layout.getTag() != AudioChannelLayout::layoutMask) return 0;
    return static_cast<uint32_t>(layout.get<AudioChannelLayout::layoutMask>());
}

int AidlEffectBase::channelCount(const AudioChannelLayout& layout) {
    switch (layout.getTag()) {
        case AudioChannelLayout::indexMask:
            return __builtin_popcount(
                    static_cast<uint32_t>(layout.get<AudioChannelLayout::indexMask>()));
        case AudioChannelLayout::layoutMask:
            return __builtin_popcount(
                    static_cast<uint32_t>(layout.get<AudioChannelLayout::layoutMask>()));
        default:
            /* AND-09：none/invalid/voiceMask 等未知布局返回 0（不可解释），
             * 绝不伪造立体声几何——缓冲宽度与真实数据不符比拒绝更糟。 */
            return 0;
    }
}

::ndk::ScopedAStatus AidlEffectBase::openImpl(const Parameter::Common& common,
                                          const std::optional<Parameter::Specific>& specific,
                                          OpenEffectReturn* ret) {
    /* 与 stopRebuildThread 的整个 join 临界段互斥，确保这里检查/复用的
     * mRebuildThread 不会被另一个线程同时 join。锁序 lifecycle → mMutex；
     * stop 持 lifecycle 时不取 mMutex（join 由重建线程自行取），不成环。
     * 检查完即释放 lifecycle：初始 specific 下发窗口仍由 mOpening 防护，
     * 不能让并发 open 被这次慢调用串行化（S12 要求立即拒绝）。 */
    std::unique_lock rebuildLife(mRebuildLifecycleMutex);
    std::unique_lock ul(mMutex);
    if (mState != State::INIT) {
        ALOGW("%s open: already open, state=%d", mName.c_str(), static_cast<int>(mState.load()));
        /* AND-08：已打开返回 ok 必须与 reopen 同口径填三条 MQ 描述符，
         * 否则框架拿到 ok + 空描述符建数据面。 */
        if (!ret || !mStatusMQ || !mInputMQ || !mOutputMQ) {
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
        }
        ret->statusMQ = mStatusMQ->dupeDesc();
        ret->inputDataMQ = mInputMQ->dupeDesc();
        ret->outputDataMQ = mOutputMQ->dupeDesc();
        return ::ndk::ScopedAStatus::ok();
    }
    /* close() 翻回 INIT 之后、回收资源之前有个窗口（它必须放开 mMutex 才能
     * join 工作线程）。此时重开的话，close 的回收会把新会话刚建好的 MQ、
     * EventFlag 和引擎一并拆掉。让框架稍后重试。 */
    if (mClosing) {
        ALOGW("%s open: close still in progress", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
    if (mOpening) {
        ALOGW("%s open: another open is still applying its initial params", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
    /* P2：重建线程还活着说明上一轮 close/open 在竞态里擦肩（close 已 join 过它，
     * 这里见到 joinable 只可能是并发调用）。绝不双开：先拒绝，框架重试即可。 */
    {
        std::lock_guard rl(mRebuildMutex);
        if (mRebuildThread.joinable()) {
            ALOGE("%s open: rate-rebuild thread still alive (close/open race) -> reject",
                  mName.c_str());
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
        }
    }
    rebuildLife.unlock();
    using ::aidl::android::media::audio::common::PcmType;
    if (common.input.base.format.pcm != PcmType::FLOAT_32_BIT ||
        common.output.base.format.pcm != PcmType::FLOAT_32_BIT) {
        ALOGE("%s open: only float32 supported", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }

    mCommon = common;
    /* 帧数越界一律硬拒（计划书 §4.2）：工作缓冲与两条 FMQ 的容量都由它定，
     * 0/负数与超单块上限都没有可解释的数据面，也谈不上直通。 */
    if (common.input.frameCount <= 0 || common.output.frameCount <= 0) {
        /* AOSP 的 EffectContext 对 frameCount 不做校验，0 会一路走成 0 容量的
         * DataMQ（读写出界，框架侧异常值而不是合法请求）。硬拒比悄悄按
         * 默认 1024 帧顶替诚实：这条日志就是那种会话的唯一证据。 */
        ALOGW("%s open: frameCount must be >0, got in=%lld out=%lld (AOSP EffectContext does "
              "not validate this; 0 would yield a 0-capacity FMQ) -> reject",
              mName.c_str(), static_cast<long long>(common.input.frameCount),
              static_cast<long long>(common.output.frameCount));
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    if (common.input.frameCount > kDataPlaneMaxFrames ||
        common.output.frameCount > kDataPlaneMaxFrames) {
        ALOGE("%s open: frameCount out of range in=%lld out=%lld (1..%d)",
              mName.c_str(), static_cast<long long>(common.input.frameCount),
              static_cast<long long>(common.output.frameCount),
              static_cast<int>(kDataPlaneMaxFrames));
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const size_t inFrames = static_cast<size_t>(common.input.frameCount);
    const size_t outFrames = static_cast<size_t>(common.output.frameCount);
    const int inCh = channelCount(common.input.base.channelMask);
    const int outCh = channelCount(common.output.base.channelMask);
    if (inCh <= 0 || outCh <= 0) {
        ALOGE("%s open: unknown channel layout in=%d out=%d -> reject", mName.c_str(),
              inCh, outCh);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const size_t inFloats = inFrames * static_cast<size_t>(inCh);
    const size_t outFloats = outFrames * static_cast<size_t>(outCh);
    ALOGI("%s open: sr=%d inF=%zu(ch%d) outF=%zu(ch%d)", mName.c_str(),
          common.input.base.sampleRate, inFrames, inCh, outFrames, outCh);

    /* 异宽硬拒（计划书 §4.2）：连直通都解释不了——输入/输出两条 FMQ 的元素数
     * 不同，原样回写会破坏框架的 consumed/produced 记账（2026-12-05 审查 N-4）。 */
    if (inCh != outCh) {
        ALOGE("%s open: asymmetric channels in=%d out=%d not supported", mName.c_str(), inCh,
              outCh);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    /* 工作缓冲与引擎单块上限在此定死（规则单源见 DataPlaneLimits.h）：
     * 与两条 FMQ 的 2x 容量一致，可读/可写永不出界。 */
    size_t workFloats = 0;
    size_t engineBlockFloats = 0;
    if (!dataPlaneWorkFloats(static_cast<int32_t>(inFrames), static_cast<int32_t>(outFrames),
                             inCh, outCh, &workFloats, &engineBlockFloats)) {
        ALOGE("%s open: geometry out of range inF=%zu(ch%d) outF=%zu(ch%d)", mName.c_str(),
              inFrames, inCh, outFrames, outCh);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }

    /* 会话分流（计划书 §4.2 / §4.7）：只有「同宽 ∈{2,4,6,8} 且 rate∈[8k,192k]」
     * 建引擎；其余一律 PASS_THROUGH——open 仍返回 ok、MQ 与工作缓冲照常按
     * open 宽度建、每块原声回写。框架摘链（无效果且无提示）比"挂上但直通"
     * 严重得多，所以除"数据面物理不可解释"外一律 fail-open。 */
    mPassThrough = true;
    mSessionState = SessionStateCode::kPassThrough;
    mSessionReason = SessionReasonCode::kNone;
    const int32_t rate = common.input.base.sampleRate;
    if (inCh != 2 && inCh != 4 && inCh != 6 && inCh != 8) {
        /* 引擎几何只有 2/4/6/8。同宽意味着可以安全原样回写。 */
        mSessionReason = SessionReasonCode::kUnsupportedWidth;
        ALOGW("%s open: %dch has no engine geometry -> PASS_THROUGH session", mName.c_str(),
              inCh);
    } else if (rate < kEngineMinRate || rate > kEngineMaxRate) {
        mSessionReason = SessionReasonCode::kRateOutOfRange;
        ALOGW("%s open: rate %d outside [%d,%d] -> PASS_THROUGH session", mName.c_str(), rate,
              kEngineMinRate, kEngineMaxRate);
    } else if (common.output.base.sampleRate != rate) {
        /* AND-09：输入/输出采样率不一致此前不查，按输入率建引擎会变调/
         * 漂移且遥测报 processing。异率同宽可原样回写 -> 直通。 */
        mSessionReason = SessionReasonCode::kRateOutOfRange;
        ALOGW("%s open: in/out rate mismatch %d != %d -> PASS_THROUGH session",
              mName.c_str(), rate, common.output.base.sampleRate);
    } else {
        /* AND-11：引擎 open 是慢调用（create+pin），移到 mMutex 外。
         * mOpening 窗口挡并发 open；并发 close 见 INIT+opening 直接
         * 返回错误，不动本会话。 */
        mOpening = true;
        ul.unlock();
        bool engineOk = false;
        try {
            engineOk = mEngine->open(rate, inCh, inFrames);
        } catch (...) {
            engineOk = false;
        }
        ul.lock();
        mOpening = false;
        if (!engineOk) {
            /* 引擎失败（含 OOM / pin 失败）不回退 open，也**不回收 MQ**：会话仍要
             * 能原声直通（计划书 §4.7 "degraded / oom"）。 */
            mSessionState = SessionStateCode::kDegraded;
            mSessionReason = SessionReasonCode::kEngineReject;
            ALOGE("%s open: engine rejected %dch/%dHz -> degraded PASS_THROUGH session",
                  mName.c_str(), inCh, rate);
        } else {
            try {
                mEngine->setChannelLayout(
                        layoutMaskOf(common.input.base.channelMask),
                        layoutMaskOf(common.output.base.channelMask));
            } catch (...) {
                ALOGW("%s open: setChannelLayout failed (identity order)", mName.c_str());
            }
            mPassThrough = false;
            mSessionState = SessionStateCode::kProcessing;
        }
    }

    /* 2x slack on both data MQs: room for a full buffer even when one cycle
     * is missed, so a transient stall self-heals on the next wake instead of
     * wedging (real root cause of the 2026-10-09 stall was the libfmq
     * bool-read conversion bug — see processOnce — slack is cheap insurance). */
    mStatusMQ = std::make_shared<StatusMQ>(1, true /* eventFlagWord */);
    mInputMQ = std::make_shared<DataMQ>(inFloats * 2);
    mOutputMQ = std::make_shared<DataMQ>(outFloats * 2);
    if (!mStatusMQ->isValid() || !mInputMQ->isValid() || !mOutputMQ->isValid()) {
        ALOGE("%s open: invalid FMQ status=%d in=%d out=%d", mName.c_str(),
              mStatusMQ->isValid(), mInputMQ->isValid(), mOutputMQ->isValid());
        releaseResourcesLocked();
        ul.unlock();
        mEngine->close();
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
    }
    if (EventFlag::createEventFlag(mStatusMQ->getEventFlagWord(), &mEfGroup) != ::android::OK ||
        !mEfGroup) {
        ALOGE("%s open: EventFlag creation failed", mName.c_str());
        releaseResourcesLocked();
        ul.unlock();
        mEngine->close();
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
    }

    mWorkBuffer.resize(workFloats);
    mEngineBlockFloats = engineBlockFloats;
    /* 数据面宽度在此定死（T7）：之后的 processOnce 与 setParameter(common)
     * 都以它为准，不再每块从 mCommon 的 channelMask 现算。 */
    mChannels = inCh;
    mOpenedRate = rate;
    ++mSessionGeneration;
    /* mRebuildGeneration 跨会话保持单调；旧 RESET 另由 sessionGen 拒绝。 */
    /* P2：新会话从"不旁通"开始，换率退避与重放计数一并清零（会话级状态）。
     * 重建线程不在这里创建——open 只把上一次 close 遗留的退出标志复位。 */
    mBypass.store(false, std::memory_order_release);
    mPendingRate = 0;
    mReplayFailed = 0;
    mRateFailRate = 0;
    mRateFailUntil = std::chrono::steady_clock::time_point{};
    {
        std::lock_guard rl(mRebuildMutex);
        mRebuildExit = false;
        mRebuildRequested = false;
        mRebuildRequestRate = 0;
        mRebuildNotBefore = {};
    }
    mBypassBlocks.store(0, std::memory_order_relaxed);
    /* 上一个会话若在 open 的放锁窗口里被打断（R1），两个窗口标志在这里归位。 */
    mClosing = false;
    mOpening = false;
    /* 新会话从矩阵模式开始（与桌面默认一致，计划书 §4.2）；用户偏好由后续
     * channels.mode 请求重钉。 */
    mModeIntent = 0;

    /* 初始 specific 只在处理会话里下发：PASS_THROUGH 会话没有引擎句柄，强发
     * 必然失败并把 open 打成错误——fail-open 就白做了。
     * 下发期间放开 mMutex（2026-12-06 审查 R1）：几何参数的处理路径
     * applyGeometryNamedParam 自己要取 mMutex，持锁调用就是同线程二次加锁、
     * binder 线程永久挂死。放锁窗口里 mState 仍是 INIT、工作线程未起，由
     * mOpening 挡住并发的 open()；并发的 close() 见到 INIT 直接返回。 */
    if (specific.has_value() && !mPassThrough) {
        mOpening = true;
        ul.unlock();
        auto st = setParameterSpecific(specific.value());
        ul.lock();
        mOpening = false;
        /* 失败必须整段回收（2026-12-05 审查 G3-7）：此前不关引擎、不清
         * MQ、不删 EventFlag，状态留在 INIT，框架重试 open 会在一个已打开
         * 的引擎上再开一次。 */
        if (!st.isOk()) {
            releaseResourcesLocked();
            ul.unlock();
            mEngine->close();
            return st;
        }
    } else if (specific.has_value()) {
        ALOGI("%s open: PASS_THROUGH session, initial specific params skipped", mName.c_str());
    }

    ret->statusMQ = mStatusMQ->dupeDesc();
    ret->inputDataMQ = mInputMQ->dupeDesc();
    ret->outputDataMQ = mOutputMQ->dupeDesc();

    mState = State::IDLE;

    if (mThread.joinable()) mThread.join();
    mExit = false;
    mStop = true;
    try {
        mThread = std::thread(&AidlEffectBase::threadLoop, this);
    } catch (...) {
        /* AND-12：工作线程起不来则整段回收，不留半开会话。 */
        mState = State::INIT;
        releaseResourcesLocked();
        ul.unlock();
        mEngine->close();
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
    }

    ALOGI("%s open: OK, effect attached (session=%s reason=%d %dch/%dHz)", mName.c_str(),
          mPassThrough ? "pass_through" : "processing", static_cast<int>(mSessionReason), inCh,
          rate);
    return ::ndk::ScopedAStatus::ok();
}

::ndk::ScopedAStatus AidlEffectBase::closeImpl() {
    /* AOSP EffectImpl::close pattern (audio/aidl/default/EffectImpl.cpp):
     * 1. take mutex ONLY to flip state -> worker stops entering process;
     * 2. wake the EventFlag so a worker blocked in wait() can observe exit;
     * 3. set stop/exit + join WITHOUT holding mMutex (the worker takes
     *    mMutex inside processOnce — holding it here deadlocks, which is
     *    exactly the audioserver TimeCheck-reboot crash of 2026-10-08);
     * 4. retake mutex to release resources.
     * 步骤 1~4 的顺序与「join 不持 mMutex」不得改动。mClosing 覆盖第 1 步放开
     * 锁到第 4 步之间的窗口：并发的 open() 会被拒绝，而不是建好新资源又被第
     * 4 步回收。
     * P2 追加第 0 步：先把旁通闸门常开、再停掉重建线程——重建线程会调引擎的
     * reconfigure（持 mDataMutex、可能上百毫秒），必须等它退出之后才允许回收
     * 资源，否则引擎句柄会被两个线程同时拆。 */
    bool wasInit = false;
    bool opening = false;
    EventFlag* efGroup = nullptr;
    {
        std::lock_guard lg(mMutex);
        if (mState == State::INIT) {
            wasInit = true;
            opening = mOpening;
        } else {
            /* AND-07：旁通只在确有会话时置位。open 的初始 specific
             * 放锁窗口里 mState 仍 INIT，此前无条件置旁通后 close
             * 返回错误、open 正常完成，旁通无人清除、会话永久直通。 */
            mBypass.store(true, std::memory_order_release);
            mState = State::INIT;
            mClosing = true;
            efGroup = mEfGroup;
        }
    }
    if (wasInit) {
        /* 没有会话可关：仍然把可能的残留重建线程收掉（不持 mMutex），再报错。
         * open() 正在放锁下发初始参数时（R1）没有残留可收，而 stopRebuildThread
         * 会把 open 刚复位的退出标志重新置位、让本会话的换率重建永远起不来。 */
        if (!opening) stopRebuildThread();
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
    /* 状态已是 INIT + mClosing，setParameter(common) 不可能再拉起新的重建请求；
     * 这里 join 的是可能正在 reconfigure 里的那一条。 */
    stopRebuildThread();
    if (efGroup) efGroup->wake(kEventFlagDataMqNotEmpty);
    {
        std::lock_guard tl(mThreadMutex);
        mStop = true;
        mExit = true;
    }
    mCv.notify_all();
    if (mThread.joinable()) mThread.join();
    {
        /* 先取 mDataMutex 再回收（2026-12-06 审查 R2）：channels.mode 的几何请求
         * 只持 mDataMutex 调引擎，不先等它退出，引擎句柄就可能在它手里被销毁。
         * 工作线程与重建线程此时都已 join，这把锁只会等在途的几何调用。 */
        std::lock_guard data(mDataMutex);
        std::lock_guard lg(mMutex);
        releaseResourcesLocked();
        /* 注意：mClosing **不在**这里清除，见下方 close() 之后。
         * 2026-12-12（Codex review #46 P2）：原实现在本块内就把 mClosing 置
         * false，而 mEngine->close() 在锁外执行——存在窗口：open() 抢在两者
         * 之间进来，看到 mClosing==false 便打开共享引擎；紧接着这里对
         * **同一个共享引擎**调用 close()，把刚建立的新会话句柄销毁，
         * 而新会话仍被标记为 processing，音频被静默透传。
         * 关闭闸门必须保持到 close() 完成之后。 */
    }
    /* AND-11：引擎 close 在全部锁外（代际已递增，在途几何请求会
     * 因代际不符被拒，不会摸到正在销毁的句柄）。 */
    mEngine->close();
    {
        /* close() 已完成，此时才放开重建闸门：此后到达的 open() 看到的是
         * 一个干净收尾的引擎，不会与本次销毁竞争。 */
        std::lock_guard lg(mMutex);
        mClosing = false;
    }
    ALOGI("%s close: OK", mName.c_str());
    return ::ndk::ScopedAStatus::ok();
}

/* 排空输入队列——本进程是它的唯一消费者，按块读、单次读取量有界。
 * 输出队列不读：本进程是它的生产者，其中未读走的数据都已按
 * status.fmqProduced 报给 AudioFlinger，由生产者读走等于单生产者单消费者
 * 队列多出一个消费者，并让框架等待的产出消失。
 * 暂存区是调用线程栈上的 4 KiB：不碰数据面的 mWorkBuffer，也就不必为了
 * 排空去拿 mDataMutex 之外的数据面状态。 */
void AidlEffectBase::drainInputQueue(DataMQ* inputMQ) {
    if (!inputMQ) return;
    float scratch[1024];
    for (;;) {
        const size_t avail =
                std::min(inputMQ->availableToRead(), sizeof(scratch) / sizeof(scratch[0]));
        if (avail == 0) break;
        if (!inputMQ->read(scratch, avail)) break;
    }
}

/* 调用方持 mMutex，且工作线程不得正在 processOnce 内：open() 的失败路径
 * 此时还没有工作线程，close() 已先行 join。 */
void AidlEffectBase::releaseResourcesLocked() {
    if (mEfGroup) {
        EventFlag::deleteEventFlag(&mEfGroup);
        mEfGroup = nullptr;
    }
    mStatusMQ.reset();
    mInputMQ.reset();
    mOutputMQ.reset();
    mWorkBuffer.clear();
    mWorkBuffer.shrink_to_fit();
    mEngineBlockFloats = 0;
    mChannels = 0;
    /* 会话结束：遥测回出厂态（getState 已是 INIT，字段只作"无会话"占位）。 */
    mPassThrough = false;
    mSessionState = SessionStateCode::kProcessing;
    mSessionReason = SessionReasonCode::kNone;
    mOpenedRate = 0;
    mModeIntent = 0;
    /* 使本会话所有在途 RESET 的发布令牌失效；下一次 open 还会再取一个新代。 */
    ++mSessionGeneration;
    /* P2 会话级状态一并归位：旁通、待定率、重放计数、失败退避。 */
    mBypass.store(false, std::memory_order_release);
    mPendingRate = 0;
    mReplayFailed = 0;
    mRateFailRate = 0;
    mRateFailUntil = std::chrono::steady_clock::time_point{};
    mBypassBlocks.store(0, std::memory_order_relaxed);
    /* AND-11：引擎 close 是慢调用，不在这里（持 mMutex）执行；
     * 调用方在放开全部锁后调 mEngine->close()。 */
}

/* ---- P2 换率旁通与重建线程（计划书 §4.4） ----
 *
 * 时序（对应计划书 T0..T5）：
 *   T0 binder（setParameter(common)）：比对率 → 原子置 mBypass → 唤醒重建线程 →
 *      立即返回 ok（这里不 create/destroy，慢活不在 binder 线程上）。
 *   T1 音频线程（下一块）：见 mBypass → 整块原样回写（读写同址即天然直通），
 *      状态回写照常，consumed == produced。
 *   T2 重建线程：拿 mDataMutex（等完在途块）→ 引擎 reconfigure(newRate) →
 *      新实例重钉几何 + 重放参数影子。
 *   T3 重建成功：清旁通 → 下一块起按新率处理（一次性原子写，无交换指针）。
 *   T4 失败：保持旁通、state=degraded(reason=engine_reject)、记录该率失败时间，
 *      60s 内不再重试。**绝不回旧率引擎**——错率＝变调，比断音更难察觉。
 */
void AidlEffectBase::requestRebuildLocked(int32_t rate) {
    if (rate < kEngineMinRate || rate > kEngineMaxRate) return;  // AND-10 纵深
    /* 数据面立刻旁通：原子写，音频线程下一块即见，不再把样本交给旧率实例。 */
    mBypass.store(true, std::memory_order_release);
    /* R5 失效缓存帧由调用方在放开 mMutex 后做（AND-11：invalidateViz
     * 取引擎锁排空队列，不在控制面锁内执行）。 */
    mPendingRate = rate;
    mSessionState = SessionStateCode::kRebuilding;
    mSessionReason = SessionReasonCode::kNone;
    ALOGI("%s setParameter: rebuild queued %d -> %d Hz (bypass on, engine not touched here)",
          mName.c_str(), mOpenedRate, mPendingRate);
    {
        /* 重建线程按需创建：open() 不建，首次换率时建，close() join。会话内只会
         * 建一次（此后 joinable 恒真），所以这里不是热路径上的线程创建。 */
        std::lock_guard rl(mRebuildMutex);
        mRebuildRequested = true;
        mRebuildRequestRate = rate;
        /* 显式的新目标/退避到期重试立即唤醒；旧的失败定时不得再压过它。 */
        mRebuildNotBefore = {};
        if (!mRebuildThread.joinable()) {
            try {
                mRebuildThread = std::thread(&AidlEffectBase::rebuildLoop, this);
            } catch (...) {
                /* AND-12：线程创建失败不得让异常穿透、也不得留下
                 * 「旁通已置、无人重建」的悬空态：标 degraded 并记
                 * 退避，下一次 common 请求在退避后重试拉起。 */
                mRebuildRequested = false;
                mSessionState = SessionStateCode::kDegraded;
                mSessionReason = SessionReasonCode::kEngineReject;
                mRateFailRate = rate;
                mRateFailUntil = std::chrono::steady_clock::now() + kRateRebuildBackoff;
                ALOGE("%s setParameter: rebuild thread creation failed -> degraded",
                      mName.c_str());
            }
        }
    }
    mRebuildCv.notify_all();
}

void AidlEffectBase::stopRebuildThread() {
    /* 只允许一个调用者对同一个 std::thread 执行 join；其他 close/destructor
     * 在生命周期锁上等待，直到 join 完成后看到不可 join 的线程对象并直接返回。
     * 这里不持 mMutex：重建线程发布结果时要取它（持锁 join ＝ 2026-10-08 那类
     * 死锁的翻版）。正在 reconfigure 里的那一条会跑完再退出，close 因此最多等
     * 一次重建的时长。 */
    std::lock_guard life(mRebuildLifecycleMutex);
    {
        std::lock_guard rl(mRebuildMutex);
        mRebuildExit = true;
        mRebuildRequested = false;
        mRebuildNotBefore = {};
    }
    mRebuildCv.notify_all();
    if (mRebuildThread.joinable()) mRebuildThread.join();
}

void AidlEffectBase::rebuildLoop() {
    pthread_setname_np(pthread_self(), "JdspRateRebuild");
    for (;;) {
        int32_t rate = 0;
        {
            std::unique_lock l(mRebuildMutex);
            auto ready = [&] {
                return mRebuildExit || mRebuildRequested ||
                       (mRebuildNotBefore != std::chrono::steady_clock::time_point{} &&
                        std::chrono::steady_clock::now() >= mRebuildNotBefore);
            };
            while (!ready()) {
                const auto until = mRebuildNotBefore;
                if (until == std::chrono::steady_clock::time_point{}) {
                    mRebuildCv.wait(l, ready);
                } else {
                    /* 到期必须真的醒来；若等待期间截止时间被改晚，循环按新值
                     * 继续等，绝不把旧 deadline 当成重试许可。 */
                    mRebuildCv.wait_until(l, until, ready);
                }
            }
            if (mRebuildExit) return;
            if (mRebuildRequested) {
                rate = mRebuildRequestRate;
                mRebuildRequested = false;
                /* 不在这里清 mRebuildNotBefore：退避分支可能已为“被顶替后的
                 * 最新目标”安排到期重试。只有 requestRebuildLocked 的显式
                 * 新目标请求会主动清除旧定时。 */
            } else {
                /* 退避到期：不能直接用失败那一轮的局部 rate。释放重建锁后在
                 * mMutex 下取最新 mPendingRate，期间到达的新目标会通过
                 * requested/换代让本轮结果按既有 R3 规则作废。 */
                mRebuildNotBefore = {};
                l.unlock();
                std::lock_guard lg(mMutex);
                if (mState == State::INIT || mClosing || mPendingRate == 0) continue;
                rate = mPendingRate;
            }
        }
        /* 等一个块（计划书 §4.4 T1→T2 的窗口）：先让音频真正进入旁通——旁通是
         * 原子的，但"在途的块"可能已经读过旧标志。用块计数做有界等待（无音频流动
         * 时到点即继续），随后拿块锁，保证没有任何块停在标志读与 process() 之间。
         * 重建整段持块锁，音频线程因此绝不会碰到正在销毁/重建的句柄；代价是这段
         * 窗口不排空队列——即"短断音"，计划书 §4.4 已定案（旁通 + 短断音，
         * 不做 slot/双引擎）。 */
        {
            const uint64_t seen = mBypassBlocks.load(std::memory_order_relaxed);
            const auto deadline = std::chrono::steady_clock::now() + kRebuildLeadWait;
            while (mBypassBlocks.load(std::memory_order_relaxed) == seen &&
                   std::chrono::steady_clock::now() < deadline) {
                std::this_thread::sleep_for(std::chrono::microseconds(500));
            }
        }
        {
            /* 等待期间 close() 可能已经要求退出：绝不拿一个已关闭会话的句柄重建。 */
            std::lock_guard rl(mRebuildMutex);
            if (mRebuildExit) return;
        }
        bool ok = false;
        uint64_t rebuildGen = 0;
        {
            std::lock_guard data(mDataMutex);
            rebuildGen = mRebuildGeneration.fetch_add(1, std::memory_order_acq_rel) + 1;
            try {
                ok = mEngine->reconfigure(static_cast<int>(rate));
            } catch (...) {
                ok = false;  // AND-12：重建线程不因异常死亡
            }
        }
        const int replayFailed = mEngine->replayFailedCount();
        bool superseded = false;
        int32_t latestRate = 0;
        {
            std::lock_guard lg(mMutex);
            /* 过期判定（2026-12-06 审查 R3）：重建期间又来了换率请求，本轮结果
             * 就不能发布——否则会清掉新请求的旁通，让旧率实例去处理新率样本。
             * mPendingRate 与 requestRebuildLocked 在同一把 mMutex 下更新，这里
             * 判定与发布之间没有空档。只比对目标率而不用代号：发布与否只取决于
             * 建好的实例是否就是当前目标，中途绕回同一个率也照常发布。 */
            superseded = mPendingRate != rate;
            latestRate = mPendingRate;
            if (superseded) {
                /* 保持旁通，不动状态与退避记录：下一轮按最新目标重建。
                 * 若最新目标是在退避窗口内改的，既有 mRebuildNotBefore 必须
                 * 保留，不能因本轮结束而丢掉到期自动重试。 */
                mBypass.store(true, std::memory_order_release);
            } else if (ok) {
                /* RESET 可能在本轮 reconfigure 后、发布前插入并产生更新的重放
                 * 结果；此时不要用本轮计数覆盖它。速率/旁通仍属于当前目标。 */
                if (mRebuildGeneration.load(std::memory_order_acquire) == rebuildGen) {
                    mReplayFailed = replayFailed;
                }
                mOpenedRate = rate;
                mPendingRate = 0;
                mRateFailRate = 0;
                /* AND-17：重放部分失败时引擎仍按新率处理（bypass 仍清），但
                 * 状态必须诚实标 degraded(replay_failed)，不能报 processing。
                 * 用 mReplayFailed（而非本轮局部值）：若 RESET 在发布前插入，
                 * 它更新的计数才是最新结果。 */
                if (mReplayFailed > 0) {
                    mSessionState = SessionStateCode::kDegraded;
                    mSessionReason = SessionReasonCode::kReplayFailed;
                } else {
                    mSessionState = SessionStateCode::kProcessing;
                    mSessionReason = SessionReasonCode::kNone;
                }
                {
                    std::lock_guard rl(mRebuildMutex);
                    mRebuildNotBefore = {};
                }
                /* 最后一步才清旁通：所有发布字段先就位，音频线程看到"不旁通"时
                 * 读到的一定是新的率与几何。 */
                mBypass.store(false, std::memory_order_release);
            } else {
                /* 保持旁通（不清 mBypass），旧实例即使还在也不再参与处理。 */
                mBypass.store(true, std::memory_order_release);
                mSessionState = SessionStateCode::kDegraded;
                mSessionReason = SessionReasonCode::kEngineReject;
                mRateFailRate = rate;
                mRateFailUntil = std::chrono::steady_clock::now() + kRateRebuildBackoff;
                /* 让既有线程在退避到期自动重试；不能留成“回到 cv 无限等待”。
                 * 不另起定时器/线程，也不重置固定的 mRateFailUntil。 */
                {
                    std::lock_guard rl(mRebuildMutex);
                    if (!mRebuildExit) mRebuildNotBefore = mRateFailUntil;
                }
                mRebuildCv.notify_all();
            }
        }
        /* R5：本轮没有发布新实例（被更新请求顶替、或重建失败）时，缓存帧
         * 属于上一代处理状态——失效，避免降级/旁通期间旧频谱被轮询复活。
         * 成功分支不在此处理：reconfigure 已把 mHasViz 置 false。
         * AND-11：invalidateViz 在 mMutex 外执行。 */
        if (superseded || !ok) mEngine->invalidateViz();
        if (superseded) {
            ALOGI("%s rebuild: %d Hz %s but the target is now %d Hz -> stay bypassed, "
                  "rebuild again", mName.c_str(), rate, ok ? "built" : "failed", latestRate);
        } else if (ok) {
            ALOGI("%s rebuild: %d Hz ready (bypass cleared, %llu blocks bypassed, "
                  "replay_failed=%d)", mName.c_str(), rate,
                  static_cast<unsigned long long>(mBypassBlocks.load(std::memory_order_relaxed)),
                  replayFailed);
        } else {
            ALOGE("%s rebuild: %d Hz failed -> stay bypassed, degraded, no retry for 60s",
                  mName.c_str(), rate);
        }
    }
}

::ndk::ScopedAStatus AidlEffectBase::getDescriptor(Descriptor* _aidl_return) {
    try {
        *_aidl_return = mDescriptor;
    } catch (...) {
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
    return ::ndk::ScopedAStatus::ok();
}

::ndk::ScopedAStatus AidlEffectBase::commandImpl(CommandId in_commandId) {
    ALOGI("%s command: %d (state=%d)", mName.c_str(), static_cast<int>(in_commandId),
          static_cast<int>(mState.load()));
    switch (in_commandId) {
        case CommandId::START: {
            /* 只在状态迁移时持 mMutex；先落状态再唤醒，工作线程从事件等待里
             * 醒来即可见 PROCESSING。 */
            std::lock_guard lg(mMutex);
            if (mState == State::IDLE || mState == State::DRAINING) {
                {
                    std::lock_guard tl(mThreadMutex);
                    mStop = false;
                }
                mState = State::PROCESSING;
                mCv.notify_all();
                if (mEfGroup) mEfGroup->wake(kEventFlagDataMqNotEmpty);  // AOSP: notifyEventFlag
            }
            break;
        }
        case CommandId::STOP: {
            std::lock_guard lg(mMutex);
            if (mState == State::PROCESSING || mState == State::DRAINING) {
                mStop = true;
                mState = State::IDLE;
                if (mEfGroup) mEfGroup->wake(kEventFlagDataMqNotEmpty);  // unstick wait()
            }
            break;
        }
        case CommandId::RESET: {
            std::shared_ptr<DataMQ> inputMQ;
            /* 在首次状态检查的同一把 mMutex 下捕获会话代际；不能等慢 reset
             * 结束后再取，否则 close/open 已完成时会把新会话误认成自己的。 */
            uint64_t sessionGen = 0;
            {
                std::lock_guard lg(mMutex);
                if (mState == State::INIT) break;
                sessionGen = mSessionGeneration.load(std::memory_order_acquire);
                /* 先置 IDLE：工作线程不再进入新的块；在途的那一个块由下面的
                 * mDataMutex 等完。事件唤醒放在放开 mMutex 之前——EventFlag 的
                 * 增删受 mMutex 保护，不拿着裸指针出锁。
                 * AND-03：与 STOP 同口径置 mStop——漏置时 threadLoop
                 * 谓词 !mStop 恒真、processOnce 因 IDLE 立即返回，
                 * 工作线程 100% CPU 自旋到下一次 START/STOP。 */
                if (mState == State::PROCESSING || mState == State::DRAINING) {
                    mStop = true;
                    mState = State::IDLE;
                }
                if (mEfGroup) mEfGroup->wake(kEventFlagDataMqNotEmpty);  // unstick wait()
                inputMQ = mInputMQ;
            }
            uint64_t resetGen = 0;
            int replayFailed = 0;
            {
                /* 引擎重建（销毁 + 新建，慢）与工作线程的 process() 互斥，且不
                 * 持 mMutex：期间的 setParameter/getParameter 不被卡住。 */
                std::lock_guard data(mDataMutex);
                if (mSessionGeneration.load(std::memory_order_acquire) != sessionGen) break;
                resetGen = mRebuildGeneration.fetch_add(1, std::memory_order_acq_rel) + 1;
                mEngine->reset();
                /* 必须在数据锁内读取本次 reset 的结果：释放数据锁后，另一个
                 * RESET/换率重建可能立刻覆盖引擎里的计数。 */
                replayFailed = mEngine->replayFailedCount();
                drainInputQueue(inputMQ.get());
            }
            /* 发布前同时校验会话与重配代际。close/open 会使 sessionGen 失效；
             * 更新的 RESET/换率会使 resetGen 失效。宁可保留更新操作的结果，也
             * 不让这次迟到的发布覆盖它。取 mMutex 前不反向持有数据锁。 */
            if (mSessionGeneration.load(std::memory_order_acquire) == sessionGen &&
                mRebuildGeneration.load(std::memory_order_acquire) == resetGen) {
                std::lock_guard lg(mMutex);
                if (mSessionGeneration.load(std::memory_order_acquire) == sessionGen &&
                    mRebuildGeneration.load(std::memory_order_acquire) == resetGen &&
                    mState != State::INIT && !mClosing) {
                    mReplayFailed = replayFailed;
                    /* AND-17：RESET 后按本次重放结果发布状态；旁通/直通会话
                     * 不在这里改状态（旁通仍由 mBypass 保证，直通没有引擎）。 */
                    if (!mPassThrough && !mBypass.load(std::memory_order_acquire)) {
                        if (replayFailed > 0) {
                            mSessionState = SessionStateCode::kDegraded;
                            mSessionReason = SessionReasonCode::kReplayFailed;
                        } else if (mSessionState == SessionStateCode::kDegraded &&
                                   mSessionReason == SessionReasonCode::kReplayFailed) {
                            mSessionState = SessionStateCode::kProcessing;
                            mSessionReason = SessionReasonCode::kNone;
                        }
                    }
                }
            }
            break;
        }
        default:
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    return ::ndk::ScopedAStatus::ok();
}

::ndk::ScopedAStatus AidlEffectBase::getState(State* _aidl_return) {
    *_aidl_return = mState.load();
    return ::ndk::ScopedAStatus::ok();
}

::ndk::ScopedAStatus AidlEffectBase::setParameterImpl(const Parameter& in_param) {
    /* 回读字段只在更新时短暂持 mMutex；转发给引擎的调用（可能很慢，例如 EEL
     * 编译）一律在锁外（2026-12-05 审查 T5）。 */
    switch (in_param.getTag()) {
        case Parameter::common: {
            std::unique_lock lg(mMutex);
            bool needInvalidateViz = false;
            mCommon = in_param.get<Parameter::common>();
            const int32_t newRate = mCommon.input.base.sampleRate;
            ALOGI("%s setParameter: common sr=%d frameCount=%lld", mName.c_str(), newRate,
                  static_cast<long long>(mCommon.input.frameCount));
            /* 只更新回读值（T7 第二子项）：数据面宽度是 open() 定死的，换掩码
             * 不会改变处理宽度；与打开值不一致时告警，便于排查框架侧误用。 */
            const int channelsNow = channelCount(mCommon.input.base.channelMask);
            if (mChannels > 0 && channelsNow != mChannels) {
                ALOGW("%s setParameter: common channelMask now %dch (open width %dch) "
                      "accepted for readback only; data plane stays %dch",
                      mName.c_str(), channelsNow, mChannels, mChannels);
            }
            /* 换率（P2 计划书 §4.4）。AOSP 定案：输出线程采样率不可变，换格式＝
             * 换输出＝换线程＝新 open()，所以这条路径是**防御性**的（防客户端误用
             * / 未来 reopen / 厂商定制）。正常不会触发；一旦触发，唯一的正确做法
             * 是"立刻旁通 + 重建"，绝不能用旧率实例继续处理新率样本。
             *
             * 这里只做检测与旁通置位，随即返回 ok：create/destroy 是慢调用，绝不
             * 放在 binder 线程上（会卡死 audioserver 的 TimeCheck）。 */
            /* 比对的是当前目标率（2026-12-06 审查 R3）：重建在途时目标是待定率。
             * 只比打开率的话，96k 在途时请求回 48k 会被当成"没变"而丢掉，96k 建好
             * 后照常发布。同一个率在途时重发不再排队；它若刚失败过，走下面的退避。 */
            /* AND-10：非法率（0/负数/超界）只更新回读并告警，绝不触发
             * 换率重建——rate=0 还会与 mPendingRate 的无待定哨兵冲突，
             * 退避到期后永不重试、旁通永久化。 */
            if (newRate < kEngineMinRate || newRate > kEngineMaxRate) {
                ALOGW("%s setParameter: common sr=%d outside [%d,%d], readback only",
                      mName.c_str(), newRate, kEngineMinRate, kEngineMaxRate);
                break;
            }
            const int32_t rateTarget = mPendingRate != 0 ? mPendingRate : mOpenedRate;
            const bool targetFailed = mRateFailRate != 0 && mRateFailRate == newRate;
            const bool anyBackoff = mRateFailRate != 0 &&
                    std::chrono::steady_clock::now() < mRateFailUntil;
            if (mState != State::INIT && !mClosing && !mPassThrough && mOpenedRate > 0 &&
                (newRate != rateTarget || targetFailed)) {
                /* 退避是“最近一次失败重建”的时间窗，不只绑死原 rate：窗口内
                 * 改到另一个新目标也只更新 mPendingRate，到期重试最新目标。 */
                const bool backingOff = anyBackoff;
                if (backingOff) {
                    /* 60s 退避窗口内：保持旁通与 degraded，不再重试。在途的另一轮
                     * 重建会因目标变了而作废，状态由这里定成 degraded。 */
                    mBypass.store(true, std::memory_order_release);
                    /* R5：退避期间同样是旁通态，旧帧失效（锁外执行）。 */
                    needInvalidateViz = true;
                    mPendingRate = newRate;
                    mSessionState = SessionStateCode::kDegraded;
                    mSessionReason = SessionReasonCode::kEngineReject;
                    /* 只更换到期重试的目标；mRateFailUntil 保持首次失败时刻，
                     * 同一目标重复 common 请求不会把 60s 窗口向后滚。 */
                    {
                        std::lock_guard rl(mRebuildMutex);
                        if (!mRebuildExit &&
                            mRebuildNotBefore ==
                                    std::chrono::steady_clock::time_point{}) {
                            mRebuildNotBefore = mRateFailUntil;
                        }
                    }
                    mRebuildCv.notify_all();
                    ALOGW("%s setParameter: common sr=%d within 60s back-off after a failed "
                          "rebuild -> staying bypassed until the scheduled retry (degraded)",
                          mName.c_str(), newRate);
                } else {
                    ALOGW("%s setParameter: common sr=%d != opened %d -> bypass + rebuild "
                          "(defensive path; AOSP says rate changes come as a new open)",
                          mName.c_str(), newRate, mOpenedRate);
                    requestRebuildLocked(newRate);
                    needInvalidateViz = true;
                }
            }
            if (needInvalidateViz) {
                lg.unlock();
                mEngine->invalidateViz();
            }
            break;
        }
        case Parameter::mode: {
            std::lock_guard lg(mMutex);
            mAudioMode = static_cast<int32_t>(in_param.get<Parameter::mode>());
            break;
        }
        case Parameter::source: {
            std::lock_guard lg(mMutex);
            mAudioSource = static_cast<int32_t>(in_param.get<Parameter::source>());
            break;
        }
        case Parameter::volumeStereo: {
            std::lock_guard lg(mMutex);
            mVolumeStereo = in_param.get<Parameter::volumeStereo>();
            ALOGI("%s setParameter: volumeStereo L=%.3f R=%.3f (accepted, not routed)",
                  mName.c_str(), mVolumeStereo.left, mVolumeStereo.right);
            break;
        }
        case Parameter::deviceDescription:
            break;  // accepted, ignored
        /* 框架会下发、本库不消费的 tag 必须显式接住。NDK 生成的
         * Parameter::get<T>() 在 tag 不符时走 __assert2 直接中止进程——
         * 原先它们全部落进 default 去取 specific，hal_audio_default 随之崩掉
         * （2026-12-05 审查 G3-1）。AOSP audio/aidl/default 的 EffectImpl
         * 同样是「显式 case specific + 其余 tag 不碰 get<>」。 */
        case Parameter::offload:
        case Parameter::sinkMetadata:
        case Parameter::sourceMetadata:
            ALOGI("%s setParameter: tag=%d accepted, ignored", mName.c_str(),
                  static_cast<int>(in_param.getTag()));
            break;
        case Parameter::specific:
            return setParameterSpecific(in_param.get<Parameter::specific>());
        default:
            ALOGE("%s setParameter: unsupported tag=%d", mName.c_str(),
                  static_cast<int>(in_param.getTag()));
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    return ::ndk::ScopedAStatus::ok();
}

::ndk::ScopedAStatus AidlEffectBase::setParameterSpecific(const Parameter::Specific& specific) {
    /* Translate standard AIDL effect parameters onto the engine's vendor
     * param protocol (VendorParamId in Engine.h). Our declared type UUID is
     * the standard equalizer type, so APPs may address us through the
     * stock android.media.audiofx.Equalizer/BassBoost/PresetReverb APIs. */
    using Tag = Parameter::Specific::Tag;
    ALOGI("%s setParameterSpecific: tag=%d", mName.c_str(),
          static_cast<int>(specific.getTag()));
    switch (specific.getTag()) {
        case Tag::vendorEffect:
            return applyVendorPacket(specific);
        case Tag::bassBoost: {
            const auto& bb = specific.get<Tag::bassBoost>();
            if (bb.getTag() != BassBoost::strengthPm) {
                return ::ndk::ScopedAStatus::ok();  /* vendor-only query, nothing to apply */
            }
            /* AIDL strength 0..1000 per-mille -> our 0..15 dB range. */
            const float db =
                    static_cast<float>(bb.get<BassBoost::strengthPm>()) / 1000.0f * 15.0f;
            const int32_t on = 1;
            mEngine->setVendorParam(VendorParamId::kBassBoostEnable, &on, sizeof(on));
            mEngine->setVendorParam(VendorParamId::kBassBoostGainDb, &db, sizeof(db));
            ALOGI("%s setParameter: bassBoost strengthPm=%d -> %.1f dB", mName.c_str(),
                  bb.get<BassBoost::strengthPm>(), db);
            return ::ndk::ScopedAStatus::ok();
        }
        case Tag::presetReverb: {
            const auto& pr = specific.get<Tag::presetReverb>();
            if (pr.getTag() != PresetReverb::preset) {
                return ::ndk::ScopedAStatus::ok();
            }
            int32_t jidx = -1;
            switch (pr.get<PresetReverb::preset>()) {
                using P = PresetReverb::Presets;
                case P::NONE:       jidx = -1; break;  /* disabled */
                case P::SMALLROOM:  jidx = 7;  break;  /* SF_REVERB_PRESET_SMALLROOM1 */
                case P::MEDIUMROOM: jidx = 9;  break;  /* SF_REVERB_PRESET_MEDIUMROOM1 */
                case P::LARGEROOM:  jidx = 11; break;  /* SF_REVERB_PRESET_LARGEROOM1 */
                case P::MEDIUMHALL: jidx = 3;  break;  /* SF_REVERB_PRESET_MEDIUMHALL1 */
                case P::LARGEHALL:  jidx = 5;  break;  /* SF_REVERB_PRESET_LARGEHALL1 */
                case P::PLATE:      jidx = 15; break;  /* SF_REVERB_PRESET_PLATEHIGH */
            }
            mEngine->setVendorParam(VendorParamId::kReverbPreset, &jidx, sizeof(jidx));
            ALOGI("%s setParameter: presetReverb=%d -> jdsp preset %d", mName.c_str(),
                  static_cast<int>(pr.get<PresetReverb::preset>()), jidx);
            return ::ndk::ScopedAStatus::ok();
        }
        case Tag::equalizer: {
            const auto& eq = specific.get<Tag::equalizer>();
            /* type UUID 是 EQ 的效果，audioserver 把未知 paramId 的
             * setParameter 包进 Equalizer::vendor（AidlConversionEq
             * default 分支）——这正是 App 的 named-param 通道。 */
            if (eq.getTag() == Equalizer::vendor) {
                return applyVendorExt(eq.get<Equalizer::vendor>());
            }
            if (eq.getTag() == Equalizer::bandLevels) {
                /* First-cut mapping: lowest band (0) drives bass boost; the
                 * remaining bands are accepted but unmapped until the full
                 * MultimodalEqualizer axis table is wired (AxisInterpolation). */
                for (const auto& bl : eq.get<Equalizer::bandLevels>()) {
                    const float db = static_cast<float>(bl.levelMb) / 100.0f; /* mB -> dB */
                    if (bl.index == 0) {
                        const int32_t on = 1;
                        mEngine->setVendorParam(VendorParamId::kBassBoostEnable, &on, sizeof(on));
                        mEngine->setVendorParam(VendorParamId::kBassBoostGainDb, &db, sizeof(db));
                    }
                    ALOGI("%s setParameter: EQ band %d levelMb=%d (%.1f dB)%s", mName.c_str(),
                          bl.index, bl.levelMb, db,
                          bl.index == 0 ? " -> bass boost" : " (unmapped, accepted)");
                }
            } else if (eq.getTag() == Equalizer::preset) {
                ALOGI("%s setParameter: EQ preset=%d (accepted, unmapped)", mName.c_str(),
                      eq.get<Equalizer::preset>());
            } else {
                ALOGI("%s setParameter: EQ tag=%d (accepted, unmapped)", mName.c_str(),
                      static_cast<int>(eq.getTag()));
            }
            return ::ndk::ScopedAStatus::ok();
        }
        default:
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
}

::ndk::ScopedAStatus AidlEffectBase::getParameterImpl(const Parameter::Id& in_paramId,
                                                  Parameter* _aidl_return) {
    /* 回读字段只在读取时短暂持 mMutex；转发给引擎的调用在锁外（同 setParameter）。 */
    switch (in_paramId.getTag()) {
        case Parameter::Id::commonTag: {
            switch (in_paramId.get<Parameter::Id::commonTag>()) {
                case Parameter::common: {
                    std::lock_guard lg(mMutex);
                    _aidl_return->set<Parameter::common>(mCommon);
                    break;
                }
                case Parameter::mode: {
                    std::lock_guard lg(mMutex);
                    _aidl_return->set<Parameter::mode>(
                            static_cast<::aidl::android::media::audio::common::AudioMode>(
                                    mAudioMode));
                    break;
                }
                case Parameter::source: {
                    std::lock_guard lg(mMutex);
                    _aidl_return->set<Parameter::source>(
                            static_cast<::aidl::android::media::audio::common::AudioSource>(
                                    mAudioSource));
                    break;
                }
                case Parameter::volumeStereo: {
                    std::lock_guard lg(mMutex);
                    _aidl_return->set<Parameter::volumeStereo>(mVolumeStereo);
                    break;
                }
                default:
                    return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
            }
            break;
        }
        default: {
            Parameter::Specific specific;
            auto st = getParameterSpecific(in_paramId, &specific);
            if (!st.isOk()) return st;
            _aidl_return->set<Parameter::specific>(specific);
            break;
        }
    }
    return ::ndk::ScopedAStatus::ok();
}

::ndk::ScopedAStatus AidlEffectBase::getParameterSpecific(const Parameter::Id& id,
                                                          Parameter::Specific* specific) {
    using IdTag = Parameter::Id::Tag;
    switch (id.getTag()) {
        case IdTag::vendorEffectTag:
            return readVendorPacket(id, specific);
        case IdTag::bassBoostTag: {
            float db = 0.0f;
            mEngine->getVendorParam(VendorParamId::kBassBoostGainDb, &db, sizeof(db));
            BassBoost bb;
            bb.set<BassBoost::strengthPm>(
                    static_cast<int32_t>(std::lround(db / 15.0f * 1000.0f)));
            specific->set<Parameter::Specific::bassBoost>(bb);
            return ::ndk::ScopedAStatus::ok();
        }
        case IdTag::presetReverbTag: {
            int32_t jidx = -1;
            mEngine->getVendorParam(VendorParamId::kReverbPreset, &jidx, sizeof(jidx));
            PresetReverb::Presets p = PresetReverb::Presets::NONE;
            switch (jidx) {  /* inverse of setParameterSpecific's mapping */
                case 7:  p = PresetReverb::Presets::SMALLROOM;  break;
                case 9:  p = PresetReverb::Presets::MEDIUMROOM; break;
                case 11: p = PresetReverb::Presets::LARGEROOM;  break;
                case 3:  p = PresetReverb::Presets::MEDIUMHALL; break;
                case 5:  p = PresetReverb::Presets::LARGEHALL;  break;
                case 15: p = PresetReverb::Presets::PLATE;      break;
                default: p = PresetReverb::Presets::NONE;       break;
            }
            PresetReverb pr;
            pr.set<PresetReverb::preset>(p);
            specific->set<Parameter::Specific::presetReverb>(pr);
            return ::ndk::ScopedAStatus::ok();
        }
        case IdTag::equalizerTag: {
            /* EQ 类型 effect 的 vendor 参数回读：请求 id 在
             * Equalizer::Id::vendorExtensionTag，响应变体必须是
             * Parameter::Specific::vendorEffect——AidlConversionEq 的
             * VENDOR_EXTENSION_GET_AND_RETURN 宏用
             * aidl2legacy_Parameter_EffectParameterWriter 提取该变体
             * （真机 v0.5.5 首测：回 Specific::equalizer 被拒 BAD_VALUE）。 */
            const auto& eqId = id.get<IdTag::equalizerTag>();
            if (eqId.getTag() != Equalizer::Id::vendorExtensionTag) {
                return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
            }
            std::vector<uint8_t> out;
            auto st = readVendorExt(eqId.get<Equalizer::Id::vendorExtensionTag>(), &out);
            if (!st.isOk()) return st;
            DefaultExtension resp;
            resp.bytes = std::move(out);
            VendorExtension ve;
            ve.extension.setParcelable(resp);
            specific->set<Parameter::Specific::vendorEffect>(ve);
            return ::ndk::ScopedAStatus::ok();
        }
        default:
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
}

/* ---- Root 经典参数通道（vendorEffect 包，2026-12-04） ----
 *
 * 包格式与 libaudioclient 的 effect_param_t 完全一致（data 为零长数组）：
 *   [0..3]   status uint32  客户端组包时常为未初始化垃圾，忽略
 *   [4..7]   psize  uint32  参数区字节数（客户端按 4 对齐给出）
 *   [8..11]  vsize  uint32  值区字节数
 *   [12..]   data   参数区 + 值区
 * framework（AidlConversionVendorExtension）把整个包原样放进
 * VendorExtension(DefaultExtension.bytes) 下发；回读反向同构。
 * named 参数（paramId=0x100）：
 *   参数区 = [int32 0x100][u8 nameLen][name][补零到 4 对齐]
 *   值区   = value（SET）或回读容量（GET）
 * name 必须放参数区：GET 方向 audioserver 只把 header+参数区拷进请求
 * 缓冲（handleGetParameter），值区不随请求下发——放值区则 name 恒空
 * （真机 v0.5.4 首测即暴露）。 */
::ndk::ScopedAStatus AidlEffectBase::applyVendorPacket(const Parameter::Specific& specific) {
    return applyVendorExt(specific.get<Parameter::Specific::Tag::vendorEffect>());
}

::ndk::ScopedAStatus AidlEffectBase::applyVendorExt(const VendorExtension& ext) {
    std::optional<DefaultExtension> defaultExt;
    if (ext.extension.getParcelable(&defaultExt) != STATUS_OK || !defaultExt.has_value()) {
        ALOGW("%s setParameter: vendorEffect without DefaultExtension", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const std::vector<uint8_t>& bytes = defaultExt->bytes;
    ALOGI("%s vendorEffect packet: %zu bytes", mName.c_str(), bytes.size());
    if (bytes.size() < kLegacyParamHeader + sizeof(uint32_t)) {
        ALOGW("%s setParameter: vendorEffect too short (%zu B)", mName.c_str(), bytes.size());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    uint32_t psize = 0, vsize = 0;
    std::memcpy(&psize, bytes.data() + kLegacyParamPsizeOffset, sizeof(psize));
    std::memcpy(&vsize, bytes.data() + kLegacyParamVsizeOffset, sizeof(vsize));
    /* data 区按 4 对齐放置 value（AOSP EffectParamWrapper 同口径）。
     * 先校验上下限，再用 64 位中间量算 paddedPsize（T19）。 */
    if (psize < sizeof(uint32_t) || psize > kLegacyParamMaxPsize) {
        ALOGW("%s setParameter: vendorEffect bad psize=%u len=%zu", mName.c_str(), psize,
              bytes.size());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    if (vsize > kLegacyParamMaxVsize) {
        ALOGW("%s setParameter: vendorEffect vsize=%u out of range (max %u)", mName.c_str(),
              vsize, kLegacyParamMaxVsize);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    /* R4：长度运算整段走 uint64_t。32 位 size_t 下 `paddedPsize + vsize`
     * 会回绕，回绕后的和能骗过剩余长度检查。 */
    const uint64_t paddedPsize64 = (static_cast<uint64_t>(psize) + 3u) & ~uint64_t{3};
    const uint64_t avail = static_cast<uint64_t>(bytes.size()) - kLegacyParamHeader;
    if (avail < paddedPsize64 + vsize) {
        ALOGW("%s setParameter: vendorEffect bad sizes psize=%u vsize=%u len=%zu",
              mName.c_str(), psize, vsize, bytes.size());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const size_t paddedPsize = static_cast<size_t>(paddedPsize64);
    int32_t paramId = 0;
    std::memcpy(&paramId, bytes.data() + kLegacyParamHeader, sizeof(paramId));
    const uint8_t* value = bytes.data() + kLegacyParamHeader + paddedPsize;
    if (paramId != VendorParamId::kNamedParam) {
        /* 1..6 的 legacy 枚举面与 standard 映射同义，直通。 */
        if (psize != sizeof(uint32_t)) {
            ALOGW("%s setParameter: vendorEffect bad sizes psize=%u vsize=%u len=%zu",
                  mName.c_str(), psize, vsize, bytes.size());
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
        }
        return mEngine->setVendorParam(paramId, value, vsize)
                       ? ::ndk::ScopedAStatus::ok()
                       : ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    /* kNamedParam 参数区：[int32 0x100][u8 nameLen][name UTF-8][补零到 4 对齐]。
     * name 放参数区而非值区：GET 方向 framework 只回传参数区，值区不随
     * 请求下发（真机 v0.5.4 首测：值区读到的 nameLen 恒为 0）。 */
    if (psize < sizeof(uint32_t) + 1) {
        ALOGW("%s setParameter: named param area too short psize=%u", mName.c_str(), psize);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const uint8_t nameLen = bytes[kLegacyParamHeader + sizeof(uint32_t)];
    if (psize < sizeof(uint32_t) + 1u + nameLen) {
        ALOGW("%s setParameter: named param nameLen=%u > psize=%u", mName.c_str(), nameLen,
              psize);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const std::string name(reinterpret_cast<const char*>(bytes.data() + kLegacyParamHeader +
                                                         sizeof(uint32_t) + 1),
                           nameLen);
    /* 几何命名参数在 HAL 侧拦截（计划书 §4.6）：宽度由 open() 钉死，只有
     * channels.mode 0/1 能在会话内重钉，且走块边界几何代——绝不转发给引擎的
     * 普通参数面，也绝不 self-call close()/open()。 */
    if (geometryParamKind(name.c_str()) != GeometryParamKind::kOther) {
        return applyGeometryNamedParam(name, value, vsize);
    }
    if (!mEngine->setNamedParam(name.c_str(), value, vsize)) {
        ALOGW("%s setParameter: named param '%s' rejected (%u B)", mName.c_str(),
              name.c_str(), vsize);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    ALOGI("%s setParameter: named %s (%u B)", mName.c_str(), name.c_str(), vsize);
    return ::ndk::ScopedAStatus::ok();
}

/* 几何命名参数（计划书 §4.6 / §4.5）。两条硬约束：
 *   - 宽度不可原地改：FMQ 容量在 open() 按它分配。channels.count 与 open 宽度
 *     相同 -> no-op + ok（会话回放的常规路径）；不同 -> 拒，只能等框架
 *     close/open；
 *   - 模式切换只发布 pending 几何代，不重建引擎，因此只需在块边界重钉，
 *     拿 mDataMutex（至多等一个块）即可，binder 线程不会被慢调用卡住。 */
::ndk::ScopedAStatus AidlEffectBase::applyGeometryNamedParam(const std::string& name,
                                                             const uint8_t* value,
                                                             size_t bytes) {
    if (!value || !geometryPayloadOk(bytes)) {
        ALOGW("%s setParameter: '%s' payload must be one int32 (%zu B)", mName.c_str(),
              name.c_str(), bytes);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    int32_t requested = 0;
    std::memcpy(&requested, value, sizeof(requested));

    const bool isMode = geometryParamKind(name.c_str()) == GeometryParamKind::kMode;
    int openedChannels = 0;
    bool passThrough = true;
    uint64_t sessionGen = 0;
    {
        std::lock_guard lg(mMutex);
        openedChannels = mChannels;
        passThrough = mPassThrough;
        /* AND-13：快照捕获会话代际，应用前复核（RESET 路径同口径）。 */
        sessionGen = mSessionGeneration.load(std::memory_order_acquire);
        /* 只有"真的不一样"才算 mismatch：会话回放会带一条与 open 宽度相同的
         * channels.count，那不是降级，不能把健康的处理会话标成 geometry_mismatch
         * （session.state 必须诚实）。直通会话的 reason 是 open 的分流结论，
         * 也不许被一次被拒的几何请求覆盖。 */
        const bool realMismatch = !isMode && requested != openedChannels;
        if (realMismatch && !mPassThrough &&
            mSessionState == SessionStateCode::kProcessing) {
            mSessionReason = SessionReasonCode::kGeometryMismatch;
        }
    }
    if (!isMode) {
        if (requested == openedChannels && openedChannels > 0) {
            /* 计划书 §4.6 口径："同宽 no-op + ok"。App 每次会话回放都会带一条
             * 与 open 宽度相同的 channels.count，一律报错只会产生无意义的失败
             * 记录。宽度没变 -> 不碰几何代、不记 mismatch，只留一条日志。 */
            ALOGI("%s setParameter: count re-request %d == open width, no-op", mName.c_str(),
                  requested);
            return ::ndk::ScopedAStatus::ok();
        }
        ALOGW("%s setParameter: channels.count=%d rejected (width pinned to %dch at open; "
              "reopen_required)", mName.c_str(), requested, openedChannels);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    if (!geometryModeAllowed(requested, openedChannels)) {
        ALOGW("%s setParameter: channels.mode=%d rejected (allowed 0/1, session width %dch)",
              mName.c_str(), requested, openedChannels);
        std::lock_guard lg(mMutex);
        if (!mPassThrough && mSessionState == SessionStateCode::kProcessing) {
            mSessionReason = SessionReasonCode::kGeometryMismatch;
        }
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }

    bool applied = false;
    {
        /* 块级锁：至多等一个「读-处理-写」块；引擎只改 pending 几何代，
         * 下一块天然激活（P2 的换率重建走另一条路，与本函数无关）。
         * AND-13：快照与应用之间 close/open 可完成并换宽度，代际
         * 不符即拒绝，旧 mode 不得落到新会话引擎。 */
        std::lock_guard data(mDataMutex);
        if (mSessionGeneration.load(std::memory_order_acquire) != sessionGen) {
            ALOGW("%s setParameter: channels.mode=%d stale session, rejected",
                  mName.c_str(), requested);
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
        }
        if (!passThrough) applied = mEngine->setGeometryMode(requested);
    }
    {
        std::lock_guard lg(mMutex);
        if (mSessionGeneration.load(std::memory_order_acquire) != sessionGen) {
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
        }
        if (applied) {
            mModeIntent = requested;
        } else if (!mPassThrough &&
                   mSessionState == SessionStateCode::kProcessing) {
            mSessionReason = SessionReasonCode::kGeometryMismatch;
        }
    }
    if (!applied) {
        ALOGW("%s setParameter: channels.mode=%d not applied (no engine slot for this session)",
              mName.c_str(), requested);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    ALOGI("%s setParameter: channels.mode=%d pinned for next block (no rebuild)", mName.c_str(),
          requested);
    return ::ndk::ScopedAStatus::ok();
}

/* 会话遥测帧（计划书 §4.8）。字段全部来自 HAL 侧状态，只有几何代号问引擎要；
 * 引擎的快照读是定长、无分配、微秒级，不是慢调用。 */
void AidlEffectBase::fillSessionStateLocked(SessionStateFrame* out) const {
    std::memset(out, 0, sizeof(*out));
    out->state = mSessionState;
    out->reason = mSessionReason;
    out->rate = mOpenedRate;
    out->channels = mChannels;
    out->mode = mModeIntent;
    uint64_t generation = 0;
    int ch = 0;
    int mode = 0;
    if (mEngine->getPinnedGeometry(&generation, &ch, &mode)) {
        out->pinnedGeneration = generation;
        if (ch > 0) out->channels = ch;
        out->mode = mode;
    }
    /* P2：replay_failed 取重建线程发布的镜像（引擎 getter）。遥测读路径因此
     * 不必去拿引擎控制面锁——那条锁在重建期间要持有上百毫秒。
     * clamped_param_count 本轮保持 0：新率对频率上界 min(24kHz, 0.495*fs) 的钳制
     * 分析（计划书 §4.4 最后一条）留到 P3，这里如实报 0 而不是猜一个数。 */
    out->clampedParamCount = 0;
    out->replayFailed = mReplayFailed;
}

::ndk::ScopedAStatus AidlEffectBase::readVendorPacket(const Parameter::Id& id,
                                                      Parameter::Specific* specific) {
    std::vector<uint8_t> out;
    auto st = readVendorExt(id.get<Parameter::Id::Tag::vendorEffectTag>(), &out);
    if (!st.isOk()) return st;
    DefaultExtension resp;
    resp.bytes = std::move(out);
    VendorExtension ve;
    ve.extension.setParcelable(resp);
    specific->set<Parameter::Specific::Tag::vendorEffect>(ve);
    return ::ndk::ScopedAStatus::ok();
}

::ndk::ScopedAStatus AidlEffectBase::readVendorExt(const VendorExtension& ext,
                                                   std::vector<uint8_t>* out) {
    std::optional<DefaultExtension> defaultExt;
    if (ext.extension.getParcelable(&defaultExt) != STATUS_OK || !defaultExt.has_value()) {
        ALOGW("%s getParameter: vendorEffect without DefaultExtension", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const std::vector<uint8_t>& req = defaultExt->bytes;
    if (req.size() < kLegacyParamHeader + sizeof(uint32_t)) {
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    uint32_t psize = 0, vsize = 0;
    std::memcpy(&psize, req.data() + kLegacyParamPsizeOffset, sizeof(psize));
    std::memcpy(&vsize, req.data() + kLegacyParamVsizeOffset, sizeof(vsize));
    if (psize < sizeof(uint32_t) || psize > kLegacyParamMaxPsize) {
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    /* R4：同 SET 侧——vsize 上限 + 全 64 位长度运算，32 位 size_t 不回绕。 */
    if (vsize > kLegacyParamMaxVsize) {
        ALOGW("%s getParameter: vendorEffect vsize=%u out of range (max %u)", mName.c_str(),
              vsize, kLegacyParamMaxVsize);
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const uint64_t paddedPsize64 = (static_cast<uint64_t>(psize) + 3u) & ~uint64_t{3};
    const uint64_t avail = static_cast<uint64_t>(req.size()) - kLegacyParamHeader;
    if (avail < paddedPsize64 + vsize) {
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const size_t paddedPsize = static_cast<size_t>(paddedPsize64);
    int32_t paramId = 0;
    std::memcpy(&paramId, req.data() + kLegacyParamHeader, sizeof(paramId));
    if (paramId != VendorParamId::kNamedParam ||
        psize < sizeof(uint32_t) + 1) {
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    /* 参数区：[int32 0x100][u8 nameLen][name]。GET 请求只带参数区
     * （audioserver handleGetParameter 只复制 header+param 区），值区
     * 由本层按 header.vsize 填充。 */
    const uint8_t nameLen = req[kLegacyParamHeader + sizeof(uint32_t)];
    if (psize < sizeof(uint32_t) + 1u + nameLen) {
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    const std::string name(reinterpret_cast<const char*>(req.data() + kLegacyParamHeader +
                                                         sizeof(uint32_t) + 1),
                           nameLen);
    const size_t valueCap = vsize;
    /* 回读值写回请求原包的值区（容量由调用方给），整包交回调用方组变体。 */
    *out = req;
    uint8_t* outValue = out->data() + kLegacyParamHeader + paddedPsize;
    if (std::strcmp(name.c_str(), kSessionStateParam) == 0) {
        /* 会话遥测（计划书 §4.8）由 HAL 自己回答：引擎不知道自己被挂上却
         * 直通。容量不足就拒绝——App 拿到半截字段比拿不到更糟。 */
        std::lock_guard lg(mMutex);
        /* R4：valueCap 来自对端 header，长度检查通过只证明请求"声明"了这么大。
         * 写回前再按 out（req 的副本）的实际大小核一次——即便 32 位长度回绕
         * 发生，也不会写到 vector 尾后。 */
        if (valueCap < sizeof(SessionStateFrame) ||
            out->size() < kLegacyParamHeader + paddedPsize + sizeof(SessionStateFrame)) {
            ALOGW("%s getParameter: %s needs %zu B, got %zu (buffer %zu)", mName.c_str(),
                  kSessionStateParam, sizeof(SessionStateFrame), valueCap, out->size());
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
        }
        SessionStateFrame frame{};
        fillSessionStateLocked(&frame);
        std::memcpy(outValue, &frame, sizeof(frame));
        return ::ndk::ScopedAStatus::ok();
    }
    if (valueCap > 0 && !mEngine->getNamedParam(name.c_str(), outValue, valueCap)) {
        ALOGW("%s getParameter: named %s read failed", mName.c_str(), name.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    return ::ndk::ScopedAStatus::ok();
}

::ndk::ScopedAStatus AidlEffectBase::reopenImpl(OpenEffectReturn* _aidl_return) {
    std::lock_guard lg(mMutex);
    if (mState == State::INIT || !mStatusMQ || !mInputMQ || !mOutputMQ) {
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
    }
    _aidl_return->statusMQ = mStatusMQ->dupeDesc();
    _aidl_return->inputDataMQ = mInputMQ->dupeDesc();
    _aidl_return->outputDataMQ = mOutputMQ->dupeDesc();
    return ::ndk::ScopedAStatus::ok();
}

void AidlEffectBase::threadLoop() {
    pthread_setname_np(pthread_self(), "JdspEffectWorker");
    while (!mExit) {
        {
            std::unique_lock l(mThreadMutex);
            /* AND-03 双保险：谓词同时要求处理态，任一路径漏置 mStop
             * 也不会自旋（START 先置 mStop=false 再落 PROCESSING
             * 并 notify，谓词在唤醒后复核）。 */
            mCv.wait(l, [&] {
                return mExit.load() ||
                       (!mStop.load() &&
                        (mState.load() == State::PROCESSING ||
                         mState.load() == State::DRAINING));
            });
        }
        if (mExit) return;
        try {
            processOnce();
        } catch (...) {
            /* AND-12：工作线程不因异常死亡；短暂让步防异常风暴自旋。 */
            ALOGE("%s dataPlane: processOnce exception", mName.c_str());
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
    }
}

void AidlEffectBase::processOnce() {
    /* 1) 控制面快照：持 mMutex 拷贝数据面句柄与打开几何，随即释放。此后的音频
     *    路径不再碰 mMutex——setParameter/getParameter、慢速引擎调用与 close 的
     *    状态翻转都不再卡住音频（2026-12-05 审查 G3-5）。 */
    std::shared_ptr<StatusMQ> statusMQ;
    std::shared_ptr<DataMQ> inputMQ;
    std::shared_ptr<DataMQ> outputMQ;
    EventFlag* efGroup = nullptr;
    size_t safeCh = 2;
    bool passThrough = false;
    {
        std::lock_guard lg(mMutex);
        if (mState != State::PROCESSING && mState != State::DRAINING) return;
        if (!mStatusMQ || !mInputMQ || !mOutputMQ || !mEfGroup) return;
        statusMQ = mStatusMQ;
        inputMQ = mInputMQ;
        outputMQ = mOutputMQ;
        /* EventFlag 只在 open()/close() 里增删，两者都保证此刻没有工作线程在跑
         * （open 的失败路径尚未起线程；close 先 join 再回收），快照里的裸指针
         * 在本函数内有效。 */
        efGroup = mEfGroup;
        /* 处理宽度用 open() 时验证过的值（T7 第二子项）：mCommon 可能在
         * open 后被 Parameter::common 改过通道掩码，但数据面缓冲按打开宽度
         * 备料，宽度只能以它为准。 */
        safeCh = static_cast<size_t>(mChannels > 0 ? mChannels : 1);
        /* 直通会话与句柄同一次快照读取：会话内不会翻转（open/close 都要先
         * 停线程），所以音频路径拿到的就是本会话的真实身份，不必每块再查。 */
        passThrough = mPassThrough;
    }

    /* 2) 等事件（无锁）。Bounded wait (AOSP uses no-timeout + explicit wake; we add
     * a timeout so mExit is always observed within one cycle regardless of wake
     * ordering). */
    uint32_t efState = 0;
    if (::android::OK != efGroup->wait(kEventFlagDataMqNotEmpty, &efState,
                                       kEfWaitTimeoutNs, true /* retry */) ||
        !(efState & kEventFlagDataMqNotEmpty)) {
        static std::atomic<int> waitMiss{0};
        if (mState == State::PROCESSING && ++waitMiss % 100 == 1) {
            ALOGW("%s dataPlane: wait miss (flag not set) state=%d", mName.c_str(),
                  static_cast<int>(mState.load()));
        }
        return;
    }
    if (mExit) return;

    static std::atomic<int> dbgCount{0};
    const bool dbg = (dbgCount++ % 100 == 0);  // periodic data-plane trace
    if (dbg) {
        ALOGW("%s dataPlane: in=%zu outW=%zu", mName.c_str(),
              inputMQ->availableToRead(), outputMQ->availableToWrite());
    }

    /* Drain loop: consume everything currently queued in the input MQ so the
     * framework's next write always finds full room. Steady state is one
     * write per wake, so consumed_total == floatsToWrite exactly (what the
     * framework validates). Partial leftover only in recovery, and with the
     * 2x MQ slack it re-syncs within a cycle.
     *
     * POSTMORTEM 2026-10-09: libfmq's read(T*, size_t)/write(const T*, size_t)
     * return BOOL, not element counts. The old code assigned them to size_t,
     * so every successful full-buffer read/write became "1 element" — engine
     * processed n/ch == 0 frames and Status reported fmqConsumed=1 forever,
     * wedging the framework ("FMQ consumed 1 (of 3840)" storm). The earlier
     * "output MQ exactly one buffer" theory was wrong; capacity was innocent. */
    size_t consumedTotal = 0;
    size_t producedTotal = 0;
    double inSq = 0.0, outSq = 0.0;  /* RMS diagnostic on dbg cycles */
    while (mState == State::PROCESSING || mState == State::DRAINING) {
        /* 3) 一个「读-处理-写」块：mDataMutex 只在这里持有，command(RESET) 至多
         *    等这一个块；上面的事件等待与下面的状态回写都在它之外。 */
        std::lock_guard data(mDataMutex);
        const size_t inAvailNow = inputMQ->availableToRead();
        if (inAvailNow == 0) break;
        const size_t outRoomNow = outputMQ->availableToWrite();
        if (outRoomNow == 0) break;
        /* 单次读取量 = 整帧、不超过工作缓冲、不超过引擎单块上限（规则见
         * DataPlaneLimits.h）。漏拍时输入队列可积压 2 个块：循环按块分次
         * 「读-处理-写」，既不会把 2x 的可读量读进缓冲，也不会触发引擎对
         * 超长块只处理前段、尾部清零的行为。 */
        const size_t chunk = dataPlaneChunkFloats(
                inAvailNow, outRoomNow, mWorkBuffer.size(),
                mEngineBlockFloats ? mEngineBlockFloats : mWorkBuffer.size(), safeCh);
        if (chunk == 0) break;
        if (inAvailNow > mEngineBlockFloats) {
            /* 积压证据：修复前这里 min(可读, 可写) 可达 2x，直接读进 1x 缓冲。 */
            static std::atomic<int> backlogMiss{0};
            if (++backlogMiss % 20 == 1)
                ALOGW("%s dataPlane: backlog in=%zu outW=%zu (draining in block-sized steps)",
                      mName.c_str(), inAvailNow, outRoomNow);
        }
        if (!inputMQ->read(mWorkBuffer.data(), chunk)) break;
        if (dbg)
            for (size_t i = 0; i < chunk; i++) {
                const float v = mWorkBuffer.data()[i];
                inSq += static_cast<double>(v) * v;
            }
        /* P2 换率旁通：每个块边界都重新读一次（relaxed），而不是只在周期开头
         * 读一次——换率请求可能正好落在一个多块周期的中途。旁通期间整块原样
         * 回写（读写同址即天然直通，不额外 memcpy），状态回写照常、consumed ==
         * produced，框架的记账与处理会话完全一致。 */
        const bool engineActive = !passThrough && !mBypass.load(std::memory_order_relaxed);
        if (engineActive) {
            mEngine->process(mWorkBuffer.data(), mWorkBuffer.data(),
                             chunk / safeCh, static_cast<int>(safeCh));
        } else if (!passThrough) {
            /* 换率旁通窗：只自增一个原子计数（不分配、不打日志）。 */
            mBypassBlocks.fetch_add(1, std::memory_order_relaxed);
        }
        /* PASS_THROUGH 会话到此就"处理完了"：读写同址，工作缓冲里已经是原声，
         * 不调引擎即天然直通（不要额外 memcpy，那只会多一次整块搬运）。
         * consumed == produced == chunk，框架的记账与处理会话完全一致。 */
        if (dbg)
            for (size_t i = 0; i < chunk; i++) {
                const float v = mWorkBuffer.data()[i];
                outSq += static_cast<double>(v) * v;
            }
        if (!outputMQ->write(mWorkBuffer.data(), chunk)) break;
        consumedTotal += chunk;
        producedTotal += chunk;
    }
    if (consumedTotal == 0) return;

    /* 4) 状态回写（无锁）。Bounded: a full status MQ (framework stopped consuming)
     * must never block the worker forever — 修复前这段写与整个音频路径都在
     * mMutex 里，超时就等于卡死所有 binder 调用并 deadlock close()。 */
    IEffect::Status status{};
    status.status = 0;  // STATUS_OK
    status.fmqConsumed = static_cast<int32_t>(consumedTotal);
    status.fmqProduced = static_cast<int32_t>(producedTotal);
    if (!statusMQ->writeBlocking(&status, 1, kStatusWriteTimeoutNs)) {
        static std::atomic<int> stDrop{0};
        if (++stDrop % 20 == 1)
            ALOGW("%s dataPlane: status write TIMEOUT (framework not consuming)",
                  mName.c_str());
    } else if (dbg) {
        ALOGW("%s dataPlane: wrote status consumed=%zu produced=%zu", mName.c_str(),
              static_cast<size_t>(status.fmqConsumed), static_cast<size_t>(status.fmqProduced));
    }
    if (dbg && inSq > 0.0) {
        /* Engine-side A/B evidence: >0 dB means the DSP is actually altering
         * the stream; ~0 dB over many cycles means pass-through. */
        ALOGW("%s dataPlane: engine rmsDiff=%+.2f dB", mName.c_str(),
              10.0 * log10(outSq / inSq));
    }
}

}  // namespace jamesdsp::registrar
