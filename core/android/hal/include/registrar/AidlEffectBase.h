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

    void threadLoop();
    /* 工作线程的一次数据面周期：持 mMutex 拷贝句柄即释放 → 无锁等事件 →
     * 每个「读-处理-写」块持 mDataMutex → 无锁回写状态。音频路径不碰慢速引擎
     * 调用，也不被它们卡住（2026-12-05 审查 T5）。 */
    void processOnce();
    int channelCount(const AudioChannelLayout& layout);
    /* open() 失败路径与 close() 共用的资源回收（调用方持 mMutex）。 */
    void releaseResourcesLocked();
    /* 排空输入队列。前提：没有「读-处理-写」块在进行（RESET 已置 IDLE 并持
     * mDataMutex）。用调用线程自己的暂存区按块读，不碰数据面的工作缓冲。 */
    static void drainInputQueue(DataMQ* inputMQ);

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

    const Descriptor mDescriptor;
    const std::string mName;
    std::shared_ptr<IAudioEngine> mEngine;

    /* 锁模型（2026-12-05 审查 T5）。两把锁一律不嵌套，唯一例外是 START 在
     * mMutex 内短暂取 mThreadMutex——mThreadMutex 从不在持有它时去取 mMutex，
     * 所以不成环。
     *
     * mMutex 控制面：状态迁移、回读字段（mCommon 等）、数据面句柄（三条 MQ、
     *   EventFlag、工作缓冲）的生命周期。工作线程每次被唤醒只在里面拷贝句柄就
     *   释放；持它期间不调引擎、不 join 工作线程。
     * mDataMutex 数据面：把一个「读-处理-写」块与 command(RESET) 的引擎重建、
     *   输入排空互斥。工作线程按块持有（RESET 至多等一个块），事件等待与状态
     *   回写都在它之外；RESET 持它时不持 mMutex。
     * 引擎的参数面调用（setNamedParam 等，可能很慢）在任何锁之外转发，并发与
     * 串行化由 IAudioEngine 实现自己负责。 */
    std::mutex mMutex;
    std::mutex mDataMutex;
    std::atomic<State> mState{State::INIT};
    /* close() 已把状态翻回 INIT、资源尚未回收的窗口；open() 见到它即拒绝。
     * 受 mMutex 保护。 */
    bool mClosing = false;

    Parameter::Common mCommon;
    /* 数据面处理宽度 = open() 时验证通过的输入声道数（T7 第二子项，
     * 2026-12-05 审查 G3-7）：open 后到达的 Parameter::common 只更新回读值，
     * 不再改变数据面宽度。0 = 未打开。受 mMutex 保护。 */
    int mChannels = 0;
    int32_t mAudioMode = 0;
    int32_t mAudioSource = 0;
    Parameter::VolumeStereo mVolumeStereo;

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
