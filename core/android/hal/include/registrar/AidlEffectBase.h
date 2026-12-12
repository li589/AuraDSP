/*
 * AidlEffectBase.h — Android-agnostic effect skeleton for AIDL HALs (Android 14+).
 *
 * Owns: state machine (INIT/IDLE/PROCESSING/DRAINING), FMQ data plane
 * (status/input/output), worker thread, common-parameter handling.
 * Delegates actual DSP to an IAudioEngine provided by the library.
 *
 * Library side only needs:
 *   1. an IAudioEngine implementation,
 *   2. one RegistrarEntry (see Exports.h) wired to the three extern "C" exports.
 */
#pragma once

#include <aidl/android/hardware/audio/effect/BnEffect.h>
#include <fmq/AidlMessageQueue.h>
#include <fmq/EventFlag.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#include <registrar/Engine.h>

namespace jamesdsp::registrar {

using ::aidl::android::hardware::audio::effect::BnEffect;
using ::aidl::android::hardware::audio::effect::CommandId;
using ::aidl::android::hardware::audio::effect::Descriptor;
using ::aidl::android::hardware::audio::effect::IEffect;
using ::aidl::android::hardware::audio::effect::Parameter;
using ::aidl::android::hardware::audio::effect::State;
using ::aidl::android::hardware::audio::effect::VendorExtension;
using ::aidl::android::media::audio::common::AudioChannelLayout;
using ::aidl::android::media::audio::common::AudioUuid;
using ::aidl::android::hardware::common::fmq::SynchronizedReadWrite;

class AidlEffectBase : public BnEffect {
public:
    /* desc: descriptor returned by getDescriptor(); engine: DSP backend. */
    AidlEffectBase(const Descriptor& desc, std::shared_ptr<IAudioEngine> engine);
    ~AidlEffectBase() override;

    /* --- IEffect --- */
    ::ndk::ScopedAStatus open(const Parameter::Common& common,
                              const std::optional<Parameter::Specific>& specific,
                              OpenEffectReturn* _aidl_return) override;
    ::ndk::ScopedAStatus close() override;
    ::ndk::ScopedAStatus getDescriptor(Descriptor* _aidl_return) override;
    ::ndk::ScopedAStatus command(CommandId in_commandId) override;
    ::ndk::ScopedAStatus getState(State* _aidl_return) override;
    ::ndk::ScopedAStatus setParameter(const Parameter& in_param) override;
    ::ndk::ScopedAStatus getParameter(const Parameter::Id& in_paramId,
                                      Parameter* _aidl_return) override;
    ::ndk::ScopedAStatus reopen(OpenEffectReturn* _aidl_return) override;

    /* Subclass hook: respond to library-specific Parameter::Specific.
     * Default: EX_ILLEGAL_ARGUMENT. */
    virtual ::ndk::ScopedAStatus setParameterSpecific(const Parameter::Specific& specific);
    virtual ::ndk::ScopedAStatus getParameterSpecific(const Parameter::Id& id,
                                                      Parameter::Specific* specific);

    /* Log tag / instance label. */
    const char* effectName() const { return mName.c_str(); }

private:
    using StatusMQ = ::android::AidlMessageQueue<IEffect::Status, SynchronizedReadWrite>;
    using DataMQ = ::android::AidlMessageQueue<float, SynchronizedReadWrite>;
    using EventFlag = ::android::hardware::EventFlag;

    /* AND-12：IEffect 入口异常屏障——实现体在 *Impl，公开入口只做
     * try/catch 转状态码，C++ 异常绝不穿透 binder 边界拖崩 HAL 进程。 */
    ::ndk::ScopedAStatus openImpl(const Parameter::Common& common,
                                  const std::optional<Parameter::Specific>& specific,
                                  OpenEffectReturn* ret);
    ::ndk::ScopedAStatus closeImpl();
    ::ndk::ScopedAStatus commandImpl(CommandId in_commandId);
    ::ndk::ScopedAStatus setParameterImpl(const Parameter& in_param);
    ::ndk::ScopedAStatus getParameterImpl(const Parameter::Id& in_paramId,
                                          Parameter* _aidl_return);
    ::ndk::ScopedAStatus reopenImpl(OpenEffectReturn* _aidl_return);

    void threadLoop();
    /* 工作线程的一次数据面周期：持 mMutex 拷贝句柄即释放 → 无锁等事件 →
     * 每个「读-处理-写」块持 mDataMutex → 无锁回写状态。音频路径不碰慢速引擎
     * 调用，也不被它们卡住（2026-12-05 审查 T5）。PASS_THROUGH 会话与换率旁通
     * 同一套「读-写」循环，只是跳过引擎调用（读写同址即天然直通）。 */
    void processOnce();
    int channelCount(const AudioChannelLayout& layout);
    /* open() 失败路径与 close() 共用的资源回收（调用方持 mMutex）。 */
    void releaseResourcesLocked();
    /* 排空输入队列。前提：没有「读-处理-写」块在进行（RESET 已置 IDLE 并持
     * mDataMutex）。用调用线程自己的暂存区按块读，不碰数据面的工作缓冲。 */
    static void drainInputQueue(DataMQ* inputMQ);

    /* --- 换率重建调度（P2，2026-12-06 计划书 §4.4） ---
     * 旁通 → 重建线程 → 块边界重建 → 结果发布。为什么不复用 RESET：RESET 在块内
     * 原地重建会让音频线程阻塞上百毫秒（2x MQ slack 不足 → xrun），而这里音频
     * 线程只做一次原子读（mBypass）就整块直通，慢活全在重建线程。
     * 前置事实（AOSP android16-release 源码，计划书 §6.2）：输出线程采样率不可变，
     * 换格式=换输出=换线程=新 open()，所以本路径是**防御性**实现（防客户端误用 /
     * 未来 reopen 路径），允许"旁通 + 短断音"，不做 slot/无锁双引擎。 */
    void rebuildLoop();                        /* 重建线程体（按需创建，close 时 join） */
    void stopRebuildThread();                  /* 唤醒并 join；不持任何锁 */
    void requestRebuildLocked(int32_t rate);   /* 调用方持 mMutex */
    /* 组 session.state 帧（调用方持 mMutex）。 */
    void fillSessionStateLocked(SessionStateFrame* out) const;

    /* Root 经典参数通道（2026-12-04）：legacy effect_param_t 包的收发。
     * framework 的 AidlConversionVendorExtension 把 libaudioclient 的
     * effect_param_t 原样塞进 VendorExtension(DefaultExtension.bytes)，
     * 这里按同格式解包 → 路由到 IAudioEngine 的 vendor/named 参数面。
     * 两条来源并存：非 EQ 类型 effect 走 Specific::vendorEffect；EQ 类型
     * （我们注册的 type UUID）被 audioserver 的 AidlConversionEq 装进
     * Equalizer::vendor / Equalizer::Id::vendorExtensionTag。 */
    ::ndk::ScopedAStatus applyVendorPacket(const Parameter::Specific& specific);
    ::ndk::ScopedAStatus readVendorPacket(const Parameter::Id& id,
                                          Parameter::Specific* specific);
    ::ndk::ScopedAStatus applyVendorExt(const VendorExtension& ext);
    ::ndk::ScopedAStatus readVendorExt(const VendorExtension& ext,
                                       std::vector<uint8_t>* out);

    /* 几何命名参数（channels.mode / channels.count）的 HAL 侧拦截：宽度由
     * open() 钉死，只有 mode 0/1 能在会话内重钉（计划书 §4.6）。mode 调用在
     * mDataMutex 块内（至多等一个块），且绝不 self-call close()/open()。 */
    ::ndk::ScopedAStatus applyGeometryNamedParam(const std::string& name,
                                                 const uint8_t* value, size_t bytes);

    const Descriptor mDescriptor;
    const std::string mName;
    std::shared_ptr<IAudioEngine> mEngine;

    /* 锁模型（2026-12-05 审查 T5）。两把锁基本不嵌套，例外两处：START 在
     * mMutex 内短暂取 mThreadMutex（mThreadMutex 从不在持有它时去取 mMutex）；
     * close() 回收资源时持 mDataMutex 再取 mMutex（2026-12-06 审查 R2）。
     * 嵌套顺序因此固定为 mDataMutex → mMutex → 引擎控制面锁，任何路径都不得
     * 在持 mMutex 时去取 mDataMutex。
     *
     * mMutex 控制面：状态迁移、回读字段（mCommon 等）、数据面句柄（三条 MQ、
     *   EventFlag、工作缓冲）的生命周期。工作线程每次被唤醒只在里面拷贝句柄就
     *   释放。持它期间不调引擎慢路径（open/close/invalidateViz 均已移到
     *   锁外，AND-11）、不 join 工作线程——唯一例外是 open() 末尾对旧
     *   工作线程的 join：可达路径上它恒为不可 join（close 已 join 或
     *   从未启动），属防御性空操作。
     * mDataMutex 数据面：把一个「读-处理-写」块与 command(RESET) 的引擎重建、
     *   输入排空互斥。工作线程按块持有（RESET 至多等一个块），事件等待与状态
     *   回写都在它之外；RESET 持它时不持 mMutex。几何模式重钉（2026-12-06 P1）
     *   也只在它之内转发引擎，语义同 RESET：等一个块、不重建；close() 销毁
     *   引擎前也取它，等在途的几何调用退出（R2）。换率重建（P2）
     *   同样只在这把锁里调引擎的 reconfigure——音频线程在此期间整块旁通，
     *   代价是这段窗口排空停顿（短断音，§4.4 已定案）。
     * 引擎的参数面调用（setNamedParam 等，可能很慢）在任何锁之外转发，并发与
     * 串行化由 IAudioEngine 实现自己负责。 */
    std::mutex mMutex;
    std::mutex mDataMutex;
    std::atomic<State> mState{State::INIT};
    /* close() 已把状态翻回 INIT、资源尚未回收的窗口；open() 见到它即拒绝。
     * 受 mMutex 保护。 */
    bool mClosing = false;
    /* open() 放开 mMutex 下发初始 specific 的窗口（2026-12-06 审查 R1）：资源已建、
     * mState 仍是 INIT。并发的 open() 见到它即拒绝；close() 见到它不去动重建线程
     * 标志。受 mMutex 保护。 */
    bool mOpening = false;
    /* open 新会话与 close 回收时递增。RESET 在数据锁内捕获它，发布前复核，
     * 避免跨 close/open 覆盖新会话。控制面写、RESET 无 mMutex 读，故原子。 */
    std::atomic<uint64_t> mSessionGeneration{0};
    /* 每次 RESET/换率重建在数据锁内开始重配时递增。RESET 取自己的令牌并在
     * 发布前要求仍是最新；换率发布若发现已有更新的重配（例如插入的 RESET），
     * 只跳过 replay_failed 镜像，速率/旁通状态仍按本轮目标收敛。非 RT。 */
    std::atomic<uint64_t> mRebuildGeneration{0};

    Parameter::Common mCommon;
    /* 数据面处理宽度 = open() 时验证通过的输入声道数（T7 第二子项，
     * 2026-12-05 审查 G3-7）：open 后到达的 Parameter::common 只更新回读值，
     * 不再改变数据面宽度。0 = 未打开。受 mMutex 保护。 */
    int mChannels = 0;
    /* open() 的分流结果（2026-12-06 计划书 §4.2）：PASS_THROUGH 会话照常建
     * MQ/工作缓冲并起工作线程，但每块不调引擎、原样回写。工作线程在每次周期
     * 的句柄快照里读它（同一次持锁），音频路径不额外加锁。受 mMutex 保护。 */
    bool mPassThrough = false;
    /* session.state 遥测（§4.8）。HAL 侧自有：引擎不知道自己被挂上却直通。 */
    int32_t mSessionState = SessionStateCode::kProcessing;
    int32_t mSessionReason = SessionReasonCode::kNone;
    /* open() 时的处理采样率：setParameter(common) 的换率请求只改回读值，
     * 遥测必须报**处理态**的真实值（重建成功后才跟着变）。受 mMutex 保护。 */
    int32_t mOpenedRate = 0;
    /* 当前生效/期望的 0=矩阵 1=离散模式（直通会话没有引擎，遥测用它兜底）。 */
    int32_t mModeIntent = 0;
    int32_t mAudioMode = 0;
    int32_t mAudioSource = 0;
    Parameter::VolumeStereo mVolumeStereo;

    /* --- P2 换率旁通与重建（计划书 §4.4） --- */
    /* 旁通闸门：音频线程每块 relaxed 读一次；换率请求时置位，重建成功后清除，
     * 失败则**长期置位**（绝不回旧率引擎——错率＝变调，比断音更难察觉）。
     * 原子量，唯一用途就是"这块不要交给引擎"。 */
    std::atomic<bool> mBypass{false};
    /* 旁通掉的块数（只计数，不打印）：重建线程用它"等一个块"让音频先进入旁通，
     * 重建结束时把窗口长度写进日志一次。RT 侧只有一次原子自增。 */
    std::atomic<uint64_t> mBypassBlocks{0};
    /* 换率目标率（日志/回读用）。受 mMutex 保护。 */
    int32_t mPendingRate = 0;
    /* 最近一次重建的参数影子重放失败条数（引擎 getter 的镜像）。遥测读路径因此
     * 不必去拿引擎控制面锁。受 mMutex 保护。 */
    int32_t mReplayFailed = 0;
    /* 失败退避：同一目标率在 mRateFailUntil 前不重试；到期由既有重建线程
     * wait_until 自动重试最新 mPendingRate。受 mMutex 保护。 */
    int32_t mRateFailRate = 0;
    std::chrono::steady_clock::time_point mRateFailUntil{};
    /* 重建线程（按需创建：open 不建、首次换率时建、close 时 join）。
     * mRebuildMutex 保护请求/退出/最早唤醒时间与 cv；线程等待时释放它，且从不在
     * 持有它时去取 mMutex，所以「持 mMutex 再取 mRebuildMutex」不成环。
     * mRebuildLifecycleMutex 串行化 stop 的“置退出 + join”，避免两个 close
     * 同时 join 同一 std::thread；open 在确认旧线程已回收后才能重建对象。 */
    std::thread mRebuildThread;
    std::mutex mRebuildMutex;
    std::mutex mRebuildLifecycleMutex;
    std::condition_variable mRebuildCv;
    bool mRebuildExit = false;
    bool mRebuildRequested = false;
    int32_t mRebuildRequestRate = 0;
    std::chrono::steady_clock::time_point mRebuildNotBefore{};

    std::shared_ptr<StatusMQ> mStatusMQ;
    std::shared_ptr<DataMQ> mInputMQ;
    std::shared_ptr<DataMQ> mOutputMQ;
    EventFlag* mEfGroup = nullptr;
    /* 工作缓冲 = max(输入, 输出) 的 2 倍，与两条 FMQ 容量一致（规则见
     * DataPlaneLimits.h）；mEngineBlockFloats 是单次引擎调用的 float 数上限。 */
    std::vector<float> mWorkBuffer;
    size_t mEngineBlockFloats = 0;

    std::thread mThread;
    std::mutex mThreadMutex;
    std::condition_variable mCv;
    std::atomic<bool> mStop{true};
    std::atomic<bool> mExit{false};
};

}  // namespace jamesdsp::registrar
