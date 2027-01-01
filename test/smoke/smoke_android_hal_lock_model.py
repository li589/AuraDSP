# -*- coding: utf-8 -*-
"""效果库 HAL 锁模型的主机并发夹具（2026-12-05 五域审查 T5）。

libauradsp_effect.so 跑在 hal_audio_default 进程内，锁模型的毛病（慢参数卡住
音频、状态回写卡住所有 binder 调用、close 与 open 竞争）没有真机很难稳定复现。
AidlEffectBase.cpp 只依赖 AIDL 生成头、libfmq 与 ndk binder，所以可以在主机上把
**真实的 registrar 源码**接到**垫片头**上跑：本门禁现场编译并逐场景执行它。

什么是真的、什么是假的
  真      core/android/hal/src/AidlEffectBase.cpp（被测对象，一字不改）、DataPlaneLimits.h
  垫片    AIDL 生成类型（Tag/变体/get<_tag>/set<_tag>，tag 值照抄）、AidlMessageQueue、
          EventFlag（按 vendored libfmq 的语义：wait 一进入就清掉等待位）、binder 状态码
  假引擎  带控制面锁（对应 AuradspEngine::mMutex），process() 不取锁只读原子量；可以给
          process / reset / 命名参数注入耗时，可以用闸门把块停在 process() 里
  假框架  照 AOSP EffectHalAidl::process()：写输入 → wake → 阻塞读状态 → 读输出，
          状态校验同 waitHalStatusFmq()

场景与判定
  S1 data_plane                  功能基线：状态机、参数回读、20 块逐样本核对
  S2 control_free_during_process [L] 工作线程在引擎里时，setParameter/getParameter/getState 立即返回
  S3 audio_during_slow_param     [D] 慢命名参数（250 ms，持引擎控制面锁）期间数据面继续走块
  S4 reset_excludes_process      保持：RESET/STOP 落在在途块上 40 次外加并发 START，
                                 process() 从不与 reset() 重叠、不互锁
  S5 close_liveness              保持：处理中 close() 不死锁；18 轮 open/close 后仍可用、不留 EventFlag
  S6 open_during_close           [L] close() 还在 join 工作线程时，并发的 open() 被拒
  S7 status_stall_control_free   [L] 状态队列满、工作线程卡在回写上时，控制面不被挡
  S8 mixed_stress                压力回归：泵 + 读写参数 + 命令风暴并发 1 s
  S9 open_failure_cleanup        [P1]（计划书 §4.2）：引擎拒绝 → 直通会话（不再拒绝
                                 open）；处理会话的 specific 被拒仍整段回收
  S10 fail_open_contract         [P1]（计划书 §4.2/§4.6/§4.8）：1ch 与越界率直通、
                                 引擎失败降级、channels.mode 块内重钉一次、
                                 channels.count 同宽 no-op+ok / 异宽拒、
                                 session.state 字段与容量守卫
  S11 rate_change_rebuild        [P2]（计划书 §4.4）：common 换率立即返回 ok 并进入
                                 旁通 + rebuilding；重建完成后处理率变新、旁通清除、
                                 重放条数如实上报；注入 create 失败 → 保持旁通 +
                                 degraded + 60s 内不重试；重建窗口内 close → join、
                                 无崩溃/泄漏
  S12 open_initial_geometry      [R1]（2026-12-06 全库审查）：open 带初始 channels.mode
                                 必须返回（修复前同线程二次加锁、永久挂死）；初始
                                 异宽 channels.count 整段回收；open 放锁窗口里并发
                                 open 被拒、并发 close 不破坏后续换率重建
  S13 rate_change_superseded     [R3]：重建在途又换率（→192k / 回 48k），旧一轮不得
                                 发布 processing@旧率，最终按最新目标处理
  [L]/[D] 是判别项：对修复前的源码必须变红。其余是保持性质，两版都应成立。
  [L] 的观察窗由夹具把工作线程按在忙碌点撑开（夹具放行才结束，带超时兜底），
  不靠定时器精度；[D] 的计数窗由假引擎在慢调用的入口/出口自己取数。

反向对照：门禁用 `git show <取材提交>:...` 取出修复前的 registrar 源码，每个取材提交
编一份夹具。S2/S3/S6/S7/S9/S10/S11 在 PRE_FIX_COMMIT 上、S12/S13 在
PRE_REVIEW_FIX_COMMIT 上必须失败（断言失败、崩溃、被看门狗杀掉都算），S1/S4/S5/S8
在 PRE_FIX_COMMIT 上必须通过——证明判别信号是活的、保持性质不是空转。

ThreadSanitizer：Linux 上默认追加一轮 `-fsanitize=thread`（需要 libtsan；WSL2 这类
高熵 ASLR 的内核上再用 setarch -R 关掉 ASLR）。任何 ThreadSanitizer 告警都判 FAIL。
环境变量 JDSP_LOCK_MODEL_TSAN=0 关闭这一轮，=1 在任何平台上强制尝试。

用法：python test/smoke/smoke_android_hal_lock_model.py
      （退出码 0 = 全绿；平台非 Windows/Linux 或找不到 C++ 编译器时 SKIP）
"""
import os
import platform as _platform
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "test"))
from engine_artifact import current_platform  # noqa: E402

HAL_INCLUDE = os.path.join(ROOT, "core", "android", "hal", "include")
REGISTRAR_SOURCE_REL = "core/android/hal/src/AidlEffectBase.cpp"
REGISTRAR_HEADER_REL = "core/android/hal/include/registrar/AidlEffectBase.h"
REGISTRAR_SOURCE = os.path.join(ROOT, *REGISTRAR_SOURCE_REL.split("/"))
# 修复前源码的取材点：P0 落成提交，即锁模型拆分（T5）之前的最后一个版本。分支
# 被改写导致该提交不存在时，门禁会明确报「反向对照不可用」——把这里更新到新的
# 「T5 之前」提交即可。
PRE_FIX_COMMIT = "8088d9ca"
# 2026-12-06 全库审查 R1/R3 的取材点：审查快照，即这两项修复之前的最后一个版本。
PRE_REVIEW_FIX_COMMIT = "56eb87a4"
# 新增的概率性并发/精确交错场景只验证当前实现；不把“旧版每次必红”当作契约。
SKIP_REVERSE = "SKIP_REVERSE"

COMPILE_SECONDS = 240
SCENARIO_SECONDS = 25  # 单场景看门狗；正常场景最长约 4 s

# (可执行文件里的场景名, 编号, 说明, 反向对照的取材提交)
# 取材提交为 None 的是保持项：在 PRE_FIX_COMMIT 上也必须通过。其余是判别项：在
# 各自的取材提交上必须变红。
SCENARIOS = (
    ("data_plane", "S1", "功能基线", None),
    ("control_free_during_process", "S2", "[L] 数据面在引擎里时控制面不被挡", PRE_FIX_COMMIT),
    ("audio_during_slow_param", "S3", "[D] 慢参数期间数据面继续走块", PRE_FIX_COMMIT),
    ("reset_excludes_process", "S4", "保持：RESET 与 process 互斥", None),
    ("close_liveness", "S5", "保持：处理中 close 不死锁", None),
    ("open_during_close", "S6", "[L] close 期间的 open 被拒", PRE_FIX_COMMIT),
    ("status_stall_control_free", "S7", "[L] 状态回写卡住时控制面不被挡", PRE_FIX_COMMIT),
    ("mixed_stress", "S8", "压力回归", None),
    ("open_failure_cleanup", "S9", "[P1] 引擎拒绝 → 直通会话；specific 被拒仍整段回收",
     PRE_FIX_COMMIT),
    ("fail_open_contract", "S10", "[P1] open fail-open / 模式重钉 / session.state",
     PRE_FIX_COMMIT),
    ("rate_change_rebuild", "S11", "[P2] 换率 → 旁通 → 后台重建 / 失败退避 / close join",
     PRE_FIX_COMMIT),
    ("open_initial_geometry", "S12", "[R1] open 带初始几何参数不自锁；放锁窗口不双开",
     PRE_REVIEW_FIX_COMMIT),
    ("rate_change_superseded", "S13", "[R3] 重建在途又换率：旧一轮不发布，按最新目标重建",
     PRE_REVIEW_FIX_COMMIT),
    ("rate_backoff_retry", "S14", "[N5] 退避中改最新目标，到期自动重试且不忙循环",
     SKIP_REVERSE),
    ("concurrent_close_join", "S15", "[N4] 并发 close 只 join 一次，open 可复用线程",
     SKIP_REVERSE),
    ("reset_generation", "S16", "[N3] 旧 RESET 的迟到计数不覆盖新会话/新重配",
     SKIP_REVERSE),
)
SANITIZER_TOKENS = ("WARNING: ThreadSanitizer", "ERROR: ThreadSanitizer",
                    "FATAL: ThreadSanitizer", "ERROR: AddressSanitizer", "runtime error:")
TSAN_MAPPING_ERROR = "unexpected memory mapping"

# 垫片头：相对 include 根目录的路径 -> 文件内容（运行时落到临时目录）。
SHIM_FILES = {
    'binder_shim.h': r'''/*
 * binder_shim.h — 主机垫片：ndk binder 的最小替身。
 * 只覆盖 AidlEffectBase.cpp 用到的表面：ScopedAStatus、AParcelableHolder、
 * 异常码与 STATUS_OK（真实头是 android/binder_status.h、android/binder_parcelable.h）。
 */
#pragma once

#include <cstdint>
#include <optional>
#include <string>

using binder_status_t = int32_t;
constexpr binder_status_t STATUS_OK = 0;

/* android/binder_status.h 的异常码（全局作用域）。 */
constexpr int32_t EX_NONE = 0;
constexpr int32_t EX_ILLEGAL_ARGUMENT = -3;
constexpr int32_t EX_NULL_POINTER = -4;
constexpr int32_t EX_ILLEGAL_STATE = -5;
constexpr int32_t EX_UNSUPPORTED_OPERATION = -7;

namespace ndk {

enum ParcelingStability : int8_t { STABILITY_LOCAL = 0, STABILITY_VINTF = 1 };

class ScopedAStatus {
public:
    ScopedAStatus() = default;
    static ScopedAStatus ok() { return ScopedAStatus(); }
    static ScopedAStatus fromExceptionCode(int32_t exception) {
        ScopedAStatus s;
        s.mException = exception;
        return s;
    }
    bool isOk() const { return mException == EX_NONE; }
    int32_t getExceptionCode() const { return mException; }
    int32_t getStatus() const { return 0; }
    int32_t getServiceSpecificError() const { return 0; }
    std::string getDescription() const { return "exception " + std::to_string(mException); }

private:
    int32_t mException = EX_NONE;
};

/* 模板参数就是被包裹的具体类型（真实实现是类型擦除的，这里用不着）。 */
template <typename T>
class AParcelableHolder {
public:
    explicit AParcelableHolder(ParcelingStability stability) : mStability(stability) {}
    binder_status_t getParcelable(std::optional<T>* parcelable) const {
        *parcelable = mValue;
        return STATUS_OK;
    }
    template <typename U>
    binder_status_t setParcelable(const U& parcelable) {
        mValue = parcelable;
        return STATUS_OK;
    }

private:
    ParcelingStability mStability;
    std::optional<T> mValue;
};

}  // namespace ndk
''',
    'aidl/android/hardware/audio/effect/BassBoost.h': r'''/* BassBoost.h — 主机垫片（tag 值与真实生成头一致：vendor=0, strengthPm=1）。 */
#pragma once

#include <aidl/android/hardware/audio/effect/ParameterTag.h>
#include <aidl/android/hardware/audio/effect/Tagged.h>
#include <aidl/android/hardware/audio/effect/VendorExtension.h>

#include <cstdint>

namespace aidl::android::hardware::audio::effect::detail {

enum class BassBoostTag : int32_t { vendor = 0, strengthPm = 1 };
enum class BassBoostIdTag : int32_t { vendorExtensionTag = 0, commonTag = 1 };

class BassBoostId : public Tagged<BassBoostIdTag, VendorExtension, ParameterTag> {
public:
    using Tag = BassBoostIdTag;
    static const inline Tag vendorExtensionTag = Tag::vendorExtensionTag;
    static const inline Tag commonTag = Tag::commonTag;
};

}  // namespace aidl::android::hardware::audio::effect::detail

namespace aidl::android::hardware::audio::effect {

class BassBoost : public Tagged<detail::BassBoostTag, VendorExtension, int32_t> {
public:
    using Tag = detail::BassBoostTag;
    using Id = detail::BassBoostId;
    static const inline Tag vendor = Tag::vendor;
    static const inline Tag strengthPm = Tag::strengthPm;
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/BnEffect.h': r'''/*
 * IEffect.h / BnEffect.h — 主机垫片：只保留虚函数签名与两个嵌套类型
 * （Status、OpenEffectReturn），与 NDK 生成头一致。BnEffect 不带 binder 管道。
 */
#pragma once

#include <aidl/android/hardware/audio/effect/CommandId.h>
#include <aidl/android/hardware/audio/effect/Descriptor.h>
#include <aidl/android/hardware/audio/effect/Parameter.h>
#include <aidl/android/hardware/audio/effect/State.h>
#include <aidl/android/hardware/common/fmq/MQDescriptor.h>
#include <binder_shim.h>

#include <cstdint>
#include <optional>

namespace aidl::android::hardware::audio::effect {

class IEffect {
public:
    virtual ~IEffect() = default;

    struct Status {
        int32_t status = 0;
        int32_t fmqConsumed = 0;
        int32_t fmqProduced = 0;
    };

    class OpenEffectReturn {
    public:
        ::aidl::android::hardware::common::fmq::MQDescriptor<Status, ::aidl::android::hardware::common::fmq::SynchronizedReadWrite>
                statusMQ;
        ::aidl::android::hardware::common::fmq::MQDescriptor<float, ::aidl::android::hardware::common::fmq::SynchronizedReadWrite>
                inputDataMQ;
        ::aidl::android::hardware::common::fmq::MQDescriptor<float, ::aidl::android::hardware::common::fmq::SynchronizedReadWrite>
                outputDataMQ;
    };

    virtual ::ndk::ScopedAStatus open(const Parameter::Common& common,
                                      const std::optional<Parameter::Specific>& specific,
                                      OpenEffectReturn* _aidl_return) = 0;
    virtual ::ndk::ScopedAStatus close() = 0;
    virtual ::ndk::ScopedAStatus getDescriptor(Descriptor* _aidl_return) = 0;
    virtual ::ndk::ScopedAStatus command(CommandId in_commandId) = 0;
    virtual ::ndk::ScopedAStatus getState(State* _aidl_return) = 0;
    virtual ::ndk::ScopedAStatus setParameter(const Parameter& in_param) = 0;
    virtual ::ndk::ScopedAStatus getParameter(const Parameter::Id& in_paramId,
                                              Parameter* _aidl_return) = 0;
    virtual ::ndk::ScopedAStatus reopen(OpenEffectReturn* _aidl_return) = 0;
};

class BnEffect : public IEffect {};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/CommandId.h': r'''/* CommandId.h — 主机垫片（枚举值与真实生成头一致）。 */
#pragma once

#include <cstdint>

namespace aidl::android::hardware::audio::effect {

enum class CommandId : int32_t {
    START = 0,
    STOP = 1,
    RESET = 2,
    VENDOR_COMMAND_0 = 256,
    VENDOR_COMMAND_1 = 257,
    VENDOR_COMMAND_2 = 258,
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/DefaultExtension.h': r'''/* DefaultExtension.h — 主机垫片。 */
#pragma once

#include <cstdint>
#include <vector>

namespace aidl::android::hardware::audio::effect {

struct DefaultExtension {
    std::vector<uint8_t> bytes;
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/Descriptor.h': r'''/* Descriptor.h — 主机垫片：代码只读 desc.common.name。 */
#pragma once

#include <string>

namespace aidl::android::hardware::audio::effect {

class Descriptor {
public:
    class Common {
    public:
        std::string name;
        std::string implementor;
    };
    Common common;
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/Equalizer.h': r'''/*
 * Equalizer.h — 主机垫片（tag 值与真实生成头一致：vendor=0, bandLevels=1,
 * preset=2, centerFreqMh=3, bandFrequencies=4, presets=5；Id: vendorExtensionTag=0）。
 */
#pragma once

#include <aidl/android/hardware/audio/effect/ParameterTag.h>
#include <aidl/android/hardware/audio/effect/Tagged.h>
#include <aidl/android/hardware/audio/effect/VendorExtension.h>

#include <cstdint>
#include <vector>

namespace aidl::android::hardware::audio::effect::detail {

struct EqualizerBandLevel {
    int32_t index = 0;
    int32_t levelMb = 0;
};

enum class EqualizerTag : int32_t {
    vendor = 0,
    bandLevels = 1,
    preset = 2,
    centerFreqMh = 3,
    bandFrequencies = 4,
    presets = 5,
};
enum class EqualizerIdTag : int32_t { vendorExtensionTag = 0, commonTag = 1 };

class EqualizerId : public Tagged<EqualizerIdTag, VendorExtension, ParameterTag> {
public:
    using Tag = EqualizerIdTag;
    static const inline Tag vendorExtensionTag = Tag::vendorExtensionTag;
    static const inline Tag commonTag = Tag::commonTag;
};

}  // namespace aidl::android::hardware::audio::effect::detail

namespace aidl::android::hardware::audio::effect {

class Equalizer : public Tagged<detail::EqualizerTag, VendorExtension, std::vector<detail::EqualizerBandLevel>,
                                   int32_t, Unused<3>, Unused<4>, Unused<5>> {
public:
    using Tag = detail::EqualizerTag;
    using BandLevel = detail::EqualizerBandLevel;
    using Id = detail::EqualizerId;
    static const inline Tag vendor = Tag::vendor;
    static const inline Tag bandLevels = Tag::bandLevels;
    static const inline Tag preset = Tag::preset;
    static const inline Tag centerFreqMh = Tag::centerFreqMh;
    static const inline Tag bandFrequencies = Tag::bandFrequencies;
    static const inline Tag presets = Tag::presets;
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/Parameter.h': r'''/*
 * Parameter.h — 主机垫片：tag 值（= 变体下标）与 NDK 生成头一致。
 *   Parameter            common=0 … sourceMetadata=8
 *   Parameter::Specific  vendorEffect=0 … bassBoost=4, equalizer=8, presetReverb=12 …
 *   Parameter::Id        vendorEffectTag=0 … bassBoostTag=4, equalizerTag=8,
 *                        presetReverbTag=12 … commonTag=16 …
 * 代码只按 tag 取值，所以内容类型只需在下标上对齐。
 */
#pragma once

#include <aidl/android/hardware/audio/effect/BassBoost.h>
#include <aidl/android/hardware/audio/effect/Equalizer.h>
#include <aidl/android/hardware/audio/effect/PresetReverb.h>
#include <aidl/android/hardware/audio/effect/Tagged.h>
#include <aidl/android/media/audio/common/AudioConfig.h>

#include <cstdint>

namespace aidl::android::hardware::audio::effect::detail {

struct ParameterCommon {
    int32_t session = 0;
    int32_t ioHandle = 0;
    ::aidl::android::media::audio::common::AudioConfig input;
    ::aidl::android::media::audio::common::AudioConfig output;
};

struct ParameterVolumeStereo {
    float left = 0.f;
    float right = 0.f;
};

enum class SpecificTag : int32_t {
    vendorEffect = 0,
    acousticEchoCanceler = 1,
    automaticGainControlV1 = 2,
    automaticGainControlV2 = 3,
    bassBoost = 4,
    downmix = 5,
    dynamicsProcessing = 6,
    environmentalReverb = 7,
    equalizer = 8,
    hapticGenerator = 9,
    loudnessEnhancer = 10,
    noiseSuppression = 11,
    presetReverb = 12,
    virtualizer = 13,
    visualizer = 14,
    volume = 15,
    spatializer = 16,
    eraser = 17,
};

class Specific : public Tagged<SpecificTag, VendorExtension, Unused<1>, Unused<2>, Unused<3>, BassBoost,
                                   Unused<5>, Unused<6>, Unused<7>, Equalizer, Unused<9>, Unused<10>,
                                   Unused<11>, PresetReverb, Unused<13>, Unused<14>, Unused<15>,
                                   Unused<16>, Unused<17>> {
public:
    using Tag = SpecificTag;
    static const inline Tag vendorEffect = Tag::vendorEffect;
    static const inline Tag bassBoost = Tag::bassBoost;
    static const inline Tag equalizer = Tag::equalizer;
    static const inline Tag presetReverb = Tag::presetReverb;
    static const inline Tag visualizer = Tag::visualizer;
};

enum class IdTag : int32_t {
    vendorEffectTag = 0,
    acousticEchoCancelerTag = 1,
    automaticGainControlV1Tag = 2,
    automaticGainControlV2Tag = 3,
    bassBoostTag = 4,
    downmixTag = 5,
    dynamicsProcessingTag = 6,
    environmentalReverbTag = 7,
    equalizerTag = 8,
    hapticGeneratorTag = 9,
    loudnessEnhancerTag = 10,
    noiseSuppressionTag = 11,
    presetReverbTag = 12,
    virtualizerTag = 13,
    visualizerTag = 14,
    volumeTag = 15,
    commonTag = 16,
    spatializerTag = 17,
    eraserTag = 18,
};

class Id : public Tagged<IdTag, VendorExtension, Unused<1>, Unused<2>, Unused<3>, BassBoost::Id, Unused<5>,
                          Unused<6>, Unused<7>, Equalizer::Id, Unused<9>, Unused<10>, Unused<11>,
                          PresetReverb::Id, Unused<13>, Unused<14>, Unused<15>, ParameterTag, Unused<17>,
                          Unused<18>> {
public:
    using Tag = IdTag;
    static const inline Tag vendorEffectTag = Tag::vendorEffectTag;
    static const inline Tag bassBoostTag = Tag::bassBoostTag;
    static const inline Tag equalizerTag = Tag::equalizerTag;
    static const inline Tag presetReverbTag = Tag::presetReverbTag;
    static const inline Tag commonTag = Tag::commonTag;
};

}  // namespace aidl::android::hardware::audio::effect::detail

namespace aidl::android::hardware::audio::effect {

namespace mediacomm = ::aidl::android::media::audio::common;

class Parameter : public Tagged<detail::ParameterTag, detail::ParameterCommon, mediacomm::AudioDeviceDescription,
                               mediacomm::AudioMode, mediacomm::AudioSource, mediacomm::Offload,
                               detail::ParameterVolumeStereo, detail::Specific, mediacomm::SinkMetadata,
                               mediacomm::SourceMetadata> {
public:
    using Tag = detail::ParameterTag;
    static const inline Tag common = Tag::common;
    static const inline Tag deviceDescription = Tag::deviceDescription;
    static const inline Tag mode = Tag::mode;
    static const inline Tag source = Tag::source;
    static const inline Tag offload = Tag::offload;
    static const inline Tag volumeStereo = Tag::volumeStereo;
    static const inline Tag specific = Tag::specific;
    static const inline Tag sinkMetadata = Tag::sinkMetadata;
    static const inline Tag sourceMetadata = Tag::sourceMetadata;

    using Common = detail::ParameterCommon;
    using VolumeStereo = detail::ParameterVolumeStereo;
    using Specific = detail::Specific;
    using Id = detail::Id;
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/ParameterTag.h': r'''/*
 * ParameterTag.h — 主机垫片内部：Parameter 的 Tag 枚举。
 * 单独成头是因为 BassBoost::Id / Equalizer::Id 等的变体表要引用它，而
 * Parameter::Id 的变体表又要引用那些 Id 类型。
 */
#pragma once

#include <cstdint>

namespace aidl::android::hardware::audio::effect::detail {

enum class ParameterTag : int32_t {
    common = 0,
    deviceDescription = 1,
    mode = 2,
    source = 3,
    offload = 4,
    volumeStereo = 5,
    specific = 6,
    sinkMetadata = 7,
    sourceMetadata = 8,
};

}  // namespace aidl::android::hardware::audio::effect::detail
''',
    'aidl/android/hardware/audio/effect/PresetReverb.h': r'''/* PresetReverb.h — 主机垫片（tag 值与真实生成头一致：vendor=0, supportedPresets=1, preset=2）。 */
#pragma once

#include <aidl/android/hardware/audio/effect/ParameterTag.h>
#include <aidl/android/hardware/audio/effect/Tagged.h>
#include <aidl/android/hardware/audio/effect/VendorExtension.h>

#include <cstdint>

namespace aidl::android::hardware::audio::effect::detail {

enum class PresetReverbPresets : int32_t {
    NONE = 0,
    SMALLROOM = 1,
    MEDIUMROOM = 2,
    LARGEROOM = 3,
    MEDIUMHALL = 4,
    LARGEHALL = 5,
    PLATE = 6,
};
enum class PresetReverbTag : int32_t { vendor = 0, supportedPresets = 1, preset = 2 };
enum class PresetReverbIdTag : int32_t { vendorExtensionTag = 0, commonTag = 1 };

class PresetReverbId : public Tagged<PresetReverbIdTag, VendorExtension, ParameterTag> {
public:
    using Tag = PresetReverbIdTag;
    static const inline Tag vendorExtensionTag = Tag::vendorExtensionTag;
    static const inline Tag commonTag = Tag::commonTag;
};

}  // namespace aidl::android::hardware::audio::effect::detail

namespace aidl::android::hardware::audio::effect {

class PresetReverb
    : public Tagged<detail::PresetReverbTag, VendorExtension, Unused<1>, detail::PresetReverbPresets> {
public:
    using Tag = detail::PresetReverbTag;
    using Presets = detail::PresetReverbPresets;
    using Id = detail::PresetReverbId;
    static const inline Tag vendor = Tag::vendor;
    static const inline Tag supportedPresets = Tag::supportedPresets;
    static const inline Tag preset = Tag::preset;
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/State.h': r'''/* State.h — 主机垫片（枚举值与真实生成头一致）。 */
#pragma once

#include <cstdint>

namespace aidl::android::hardware::audio::effect {

enum class State : int8_t {
    INIT = 0,
    IDLE = 1,
    PROCESSING = 2,
    DRAINING = 3,
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/Tagged.h': r'''/*
 * Tagged.h — 主机垫片：NDK 生成的 union 形状的最小替身。
 * Tag 枚举值就是变体下标；get<_tag>() 在 tag 不符时中止进程（真实生成代码走
 * __assert2）。Unused<N> 只是变体表里从未被读取的占位，保证下标对齐。
 */
#pragma once

#include <cstdlib>
#include <utility>
#include <variant>

namespace aidl::android::hardware::audio::effect {

template <int kIndex>
struct Unused {};

template <typename Tag, typename... Alts>
class Tagged {
public:
    Tagged() : mValue(std::in_place_index<0>) {}
    Tag getTag() const { return static_cast<Tag>(mValue.index()); }
    template <Tag kTag>
    const auto& get() const {
        if (getTag() != kTag) std::abort();
        return std::get<static_cast<size_t>(kTag)>(mValue);
    }
    template <Tag kTag, typename... Args>
    void set(Args&&... args) {
        mValue.template emplace<static_cast<size_t>(kTag)>(std::forward<Args>(args)...);
    }

private:
    std::variant<Alts...> mValue;
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/audio/effect/VendorExtension.h': r'''/* VendorExtension.h — 主机垫片（成员类型与真实生成头一致：ndk::AParcelableHolder）。 */
#pragma once

#include <aidl/android/hardware/audio/effect/DefaultExtension.h>
#include <binder_shim.h>

namespace aidl::android::hardware::audio::effect {

class VendorExtension {
public:
    ::ndk::AParcelableHolder<DefaultExtension> extension{::ndk::STABILITY_VINTF};
};

}  // namespace aidl::android::hardware::audio::effect
''',
    'aidl/android/hardware/common/fmq/MQDescriptor.h': r'''/*
 * MQDescriptor.h — 主机垫片：aidl::android::hardware::common::fmq 的最小替身。
 * 用进程内环形缓冲代替共享内存：描述符持有同一个 Ring 即「指向同一段内存」。
 */
#pragma once

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>

namespace aidl::android::hardware::common::fmq {

struct SynchronizedReadWrite {};

template <typename T>
struct Ring {
    explicit Ring(size_t n) : buf(n), cap(n) {}
    std::vector<T> buf;
    const size_t cap;
    bool hasEf = false;
    std::atomic<uint32_t> efWord{0};
    std::mutex m;
    std::condition_variable cv;
    size_t readPos = 0;   /* 单调递增 */
    size_t writePos = 0;  /* 单调递增 */
};

template <typename T, typename Flavor>
class MQDescriptor {
public:
    std::shared_ptr<Ring<T>> ring;
};

}  // namespace aidl::android::hardware::common::fmq
''',
    'aidl/android/media/audio/common/AudioChannelLayout.h': r'''/*
 * AudioChannelLayout.h — 主机垫片。真实类型是 union（none/invalid/indexMask/
 * layoutMask/voiceMask，tag 值照抄）；代码只读 tag 并把值转成 uint32 数位数，
 * 所以这里用一个 tag + 一个 int32 即可。
 */
#pragma once

#include <cstdlib>
#include <cstdint>

namespace aidl::android::media::audio::common {

class AudioChannelLayout {
public:
    enum class Tag : int32_t {
        none = 0,
        invalid = 1,
        indexMask = 2,
        layoutMask = 3,
        voiceMask = 4,
    };
    static const inline Tag none = Tag::none;
    static const inline Tag invalid = Tag::invalid;
    static const inline Tag indexMask = Tag::indexMask;
    static const inline Tag layoutMask = Tag::layoutMask;
    static const inline Tag voiceMask = Tag::voiceMask;

    Tag getTag() const { return mTag; }
    template <Tag kTag>
    int32_t get() const {
        if (mTag != kTag) std::abort();
        return mValue;
    }
    template <Tag kTag>
    void set(int32_t value) {
        mTag = kTag;
        mValue = value;
    }

private:
    Tag mTag = Tag::none;
    int32_t mValue = 0;
};

}  // namespace aidl::android::media::audio::common
''',
    'aidl/android/media/audio/common/AudioCommonTypes.h': r'''/*
 * AudioCommonTypes.h — 主机垫片：aidl::android::media::audio::common 里
 * AidlEffectBase.cpp 点得到名字的类型。枚举只保留身份与底层类型（代码里只做
 * int32 往返和读写比对）；Offload/SinkMetadata/SourceMetadata 等只是
 * Parameter 变体表里的占位，内容从不被读取。
 */
#pragma once

#include <cstdint>

namespace aidl::android::media::audio::common {

enum class AudioMode : int32_t { INVALID = -1, CURRENT = 0, NORMAL = 1, IN_CALL = 3 };

enum class AudioSource : int32_t { INVALID = -1, DEFAULT = 0, MIC = 1 };

struct AudioDeviceDescription {};
struct Offload {};
struct SinkMetadata {};
struct SourceMetadata {};
struct AudioOffloadInfo {};

}  // namespace aidl::android::media::audio::common
''',
    'aidl/android/media/audio/common/AudioConfig.h': r'''/*
 * AudioConfig.h — 主机垫片：AudioConfig{ base{ sampleRate, channelMask, format{ pcm } },
 * offloadInfo, frameCount }，与真实生成头的字段路径一致。
 */
#pragma once

#include <aidl/android/media/audio/common/AudioChannelLayout.h>
#include <aidl/android/media/audio/common/AudioCommonTypes.h>
#include <aidl/android/media/audio/common/AudioFormat.h>
#include <aidl/android/media/audio/common/AudioUuid.h>

#include <cstdint>
#include <optional>

namespace aidl::android::media::audio::common {

struct AudioConfigBase {
    int32_t sampleRate = 0;
    AudioChannelLayout channelMask;
    AudioFormat format;
};

struct AudioConfig {
    AudioConfigBase base;
    std::optional<AudioOffloadInfo> offloadInfo;
    int32_t frameCount = 0;
};

}  // namespace aidl::android::media::audio::common
''',
    'aidl/android/media/audio/common/AudioFormat.h': r'''/*
 * AudioFormat.h — 主机垫片。真实类型是 union，代码按成员形式读 .pcm
 * （AOSP EffectContext::setCommon 同样写法），这里直接给一个成员。
 */
#pragma once

#include <aidl/android/media/audio/common/PcmType.h>

namespace aidl::android::media::audio::common {

struct AudioFormat {
    PcmType pcm = PcmType::DEFAULT;
};

}  // namespace aidl::android::media::audio::common
''',
    'aidl/android/media/audio/common/AudioUuid.h': r'''/* AudioUuid.h — 主机垫片（AidlEffectBase.h 里有一条 using 声明指向它）。 */
#pragma once

#include <cstdint>

namespace aidl::android::media::audio::common {

struct AudioUuid {
    int32_t leastSigBits = 0;
    int32_t mostSigBits = 0;
    int16_t leastSigSignificant = 0;
    int16_t mostSigSignificant = 0;
};

}  // namespace aidl::android::media::audio::common
''',
    'aidl/android/media/audio/common/PcmType.h': r'''/* PcmType.h — 主机垫片（枚举值与真实生成头一致：FLOAT_32_BIT = 4）。 */
#pragma once

#include <cstdint>

namespace aidl::android::media::audio::common {

enum class PcmType : int8_t {
    DEFAULT = 0,
    PCM_16_BIT = 1,
    PCM_8_BIT = 2,
    PCM_32_BIT = 3,
    FLOAT_32_BIT = 4,
};

}  // namespace aidl::android::media::audio::common
''',
    'fmq/AidlMessageQueue.h': r'''/*
 * fmq/AidlMessageQueue.h — 主机垫片：只实现 AidlEffectBase.cpp 用到的成员。
 * 阻塞读写的语义与真实 fmq 一致：空间/数据不够才等待，超时返回 false。
 */
#pragma once

#include <aidl/android/hardware/common/fmq/MQDescriptor.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <mutex>

namespace android {

/* 探针：调用线程此刻是否阻塞在 writeBlocking 里（状态回写卡住的场景用）。 */
inline std::atomic<bool> hal_test_fmq_write_blocking{false};
inline std::atomic<long> hal_test_fmq_write_timeouts{0};

/* 夹具的「保持」闸门：置位期间，需要等待的 writeBlocking 不计超时地等到被放行
 * 或保持期到期。用来把「工作线程卡在状态回写上」这个观察窗撑开到夹具说停
 * 才停，而不是靠 50 ms 的超时碰运气。保持到期后，真实超时若已到则按超时返回。 */
inline std::mutex hal_test_fmq_hold_mutex;
inline std::condition_variable hal_test_fmq_hold_cv;
inline bool hal_test_fmq_held = false; /* 受 hal_test_fmq_hold_mutex 保护 */
inline std::chrono::steady_clock::time_point hal_test_fmq_hold_until; /* 同上 */

inline void hal_test_fmq_hold_writes(int maxMs) {
    {
        std::lock_guard<std::mutex> lk(hal_test_fmq_hold_mutex);
        hal_test_fmq_held = true;
        hal_test_fmq_hold_until =
                std::chrono::steady_clock::now() + std::chrono::milliseconds(maxMs);
    }
}

inline void hal_test_fmq_release_writes() {
    {
        std::lock_guard<std::mutex> lk(hal_test_fmq_hold_mutex);
        hal_test_fmq_held = false;
    }
    hal_test_fmq_hold_cv.notify_all();
}

template <typename T, typename Flavor>
class AidlMessageQueue {
    using Ring = ::aidl::android::hardware::common::fmq::Ring<T>;
    using Clock = std::chrono::steady_clock;

public:
    using Descriptor = ::aidl::android::hardware::common::fmq::MQDescriptor<T, Flavor>;

    AidlMessageQueue(size_t numElementsInQueue, bool configureEventFlagWord = false)
        : mRing(std::make_shared<Ring>(numElementsInQueue)) {
        mRing->hasEf = configureEventFlagWord;
    }

    AidlMessageQueue(const Descriptor& desc, bool /*resetPointers*/ = true) : mRing(desc.ring) {}

    bool isValid() const { return mRing != nullptr; }

    std::atomic<uint32_t>* getEventFlagWord() const {
        return (mRing && mRing->hasEf) ? &mRing->efWord : nullptr;
    }

    Descriptor dupeDesc() const {
        Descriptor d;
        d.ring = mRing;
        return d;
    }

    size_t availableToRead() const {
        if (!mRing) return 0;
        std::lock_guard<std::mutex> lk(mRing->m);
        return mRing->writePos - mRing->readPos;
    }

    size_t availableToWrite() const {
        if (!mRing) return 0;
        std::lock_guard<std::mutex> lk(mRing->m);
        return mRing->cap - (mRing->writePos - mRing->readPos);
    }

    bool read(T* data, size_t count) {
        if (!mRing || !data) return false;
        std::lock_guard<std::mutex> lk(mRing->m);
        if (mRing->writePos - mRing->readPos < count) return false;
        copyOut(data, count);
        mRing->readPos += count;
        mRing->cv.notify_all();
        return true;
    }

    bool write(const T* data, size_t count) {
        if (!mRing || !data) return false;
        std::lock_guard<std::mutex> lk(mRing->m);
        if (mRing->cap - (mRing->writePos - mRing->readPos) < count) return false;
        copyIn(data, count);
        mRing->writePos += count;
        mRing->cv.notify_all();
        return true;
    }

    bool readBlocking(T* data, size_t count, int64_t timeoutNs) {
        if (!mRing || !data) return false;
        std::unique_lock<std::mutex> lk(mRing->m);
        const bool got = mRing->cv.wait_for(lk, std::chrono::nanoseconds(timeoutNs), [&] {
            return mRing->writePos - mRing->readPos >= count;
        });
        if (!got) return false;
        copyOut(data, count);
        mRing->readPos += count;
        mRing->cv.notify_all();
        return true;
    }

    bool writeBlocking(const T* data, size_t count, int64_t timeoutNs) {
        if (!mRing || !data) return false;
        std::unique_lock<std::mutex> lk(mRing->m);
        const auto room = [&] { return mRing->cap - (mRing->writePos - mRing->readPos); };
        if (room() < count) {
            hal_test_fmq_write_blocking = true;
            const Clock::time_point realDeadline =
                    Clock::now() + std::chrono::nanoseconds(timeoutNs);
            bool got = false;
            for (;;) {
                Clock::time_point holdUntil;
                bool held = false;
                {
                    std::lock_guard<std::mutex> hk(hal_test_fmq_hold_mutex);
                    held = hal_test_fmq_held;
                    holdUntil = hal_test_fmq_hold_until;
                }
                if (held) {
                    /* 保持期间不算超时：放开环形缓冲的锁，等夹具放行或保持期到期。 */
                    lk.unlock();
                    {
                        std::unique_lock<std::mutex> hlk(hal_test_fmq_hold_mutex);
                        hal_test_fmq_hold_cv.wait_until(hlk, holdUntil,
                                                        [] { return !hal_test_fmq_held; });
                    }
                    lk.lock();
                    if (Clock::now() >= realDeadline) break; /* 真实超时已到 */
                    if (room() >= count) got = true;         /* 等到了读者 */
                    if (got) break;
                    continue;
                }
                got = mRing->cv.wait_until(lk, realDeadline, [&] { return room() >= count; });
                if (got || Clock::now() >= realDeadline) break;
            }
            hal_test_fmq_write_blocking = false;
            if (!got) {
                hal_test_fmq_write_timeouts.fetch_add(1);
                return false;
            }
        }
        copyIn(data, count);
        mRing->writePos += count;
        mRing->cv.notify_all();
        return true;
    }

private:
    void copyOut(T* data, size_t count) {
        for (size_t i = 0; i < count; ++i) data[i] = mRing->buf[(mRing->readPos + i) % mRing->cap];
    }
    void copyIn(const T* data, size_t count) {
        for (size_t i = 0; i < count; ++i)
            mRing->buf[(mRing->writePos + i) % mRing->cap] = data[i];
    }

    std::shared_ptr<Ring> mRing;
};

}  // namespace android
''',
    'fmq/EventFlag.h': r'''/*
 * fmq/EventFlag.h — 主机垫片：按 vendored libfmq 的真实语义实现 EventFlag。
 *
 * 关键语义（core/android/platform-src/libfmq/EventFlag.cpp::waitHelper）：
 *   - wake(mask)   只做按位或，不清任何位；
 *   - wait(mask)   一进来就 atomic_fetch_and(~mask) 把等待的位**清掉**再判断，
 *                  位已置则立即返回 OK（消费掉这次通知）；否则睡眠，醒来再清一次；
 *                  超时返回 -ETIMEDOUT 且 *efState = 0。
 * 所以「输入非空」通知是等待方消费的，框架侧只 wake，没有人需要清位。
 */
#pragma once

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cerrno>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>

namespace android {

using status_t = int32_t;
constexpr status_t OK = 0;
constexpr status_t BAD_VALUE = -22;  // -EINVAL

namespace hardware {

class EventFlag {
public:
    EventFlag() = default;

    /* 同一事件字上的所有使用者共享一个 EventFlag（libfmq 的全局注册表同理）。 */
    static status_t createEventFlag(std::atomic<uint32_t>* fwAddr, EventFlag** efGroup) {
        if (!fwAddr || !efGroup) return BAD_VALUE;
        Registry& reg = registry();
        std::lock_guard<std::mutex> lk(reg.m);
        std::shared_ptr<EventFlag>& slot = reg.map[fwAddr];
        if (!slot) {
            slot = std::make_shared<EventFlag>();
            slot->mEfWordPtr = fwAddr;
        }
        ++slot->mRefs;
        *efGroup = slot.get();
        return OK;
    }

    static status_t deleteEventFlag(EventFlag** efGroup) {
        if (!efGroup || !*efGroup) return BAD_VALUE;
        Registry& reg = registry();
        std::lock_guard<std::mutex> lk(reg.m);
        EventFlag* ef = *efGroup;
        auto it = reg.map.find(ef->mEfWordPtr);
        if (it != reg.map.end() && it->second.get() == ef && --ef->mRefs <= 0) reg.map.erase(it);
        *efGroup = nullptr;
        return OK;
    }

    /* 仍存活的事件字个数：close 之后必须回到 0（资源回收检查）。 */
    static size_t liveCount() {
        Registry& reg = registry();
        std::lock_guard<std::mutex> lk(reg.m);
        return reg.map.size();
    }

    status_t wake(uint32_t mask) {
        if (mask == 0) return OK;
        {
            std::lock_guard<std::mutex> lk(mMutex);
            std::atomic_fetch_or(mEfWordPtr, mask);
        }
        mCv.notify_all();
        return OK;
    }

    status_t wait(uint32_t mask, uint32_t* efState, int64_t timeoutNs, bool retry) {
        if (mask == 0 || !efState || !mEfWordPtr) return BAD_VALUE;
        const auto deadline = timeoutNs > 0
                                      ? std::chrono::steady_clock::now() +
                                                std::chrono::nanoseconds(timeoutNs)
                                      : std::chrono::steady_clock::time_point::max();
        for (;;) {
            std::unique_lock<std::mutex> lk(mMutex);
            uint32_t old = std::atomic_fetch_and(mEfWordPtr, ~mask);
            if (old & mask) {
                *efState = old & mask;
                return OK;
            }
            bool timedOut = false;
            const auto hasBits = [&] { return (mEfWordPtr->load() & mask) != 0; };
            if (timeoutNs > 0) {
                timedOut = !mCv.wait_until(lk, deadline, hasBits);
            } else {
                mCv.wait(lk, hasBits);
            }
            if (timedOut) {
                *efState = 0;
                return -ETIMEDOUT;
            }
            old = std::atomic_fetch_and(mEfWordPtr, ~mask);
            if (old & mask) {
                *efState = old & mask;
                return OK;
            }
            if (!retry) {
                *efState = 0;
                return -EINTR;
            }
            if (std::chrono::steady_clock::now() >= deadline) {
                *efState = 0;
                return -ETIMEDOUT;
            }
        }
    }

private:
    struct Registry {
        std::mutex m;
        std::map<std::atomic<uint32_t>*, std::shared_ptr<EventFlag>> map;
    };
    static Registry& registry() {
        static Registry r;
        return r;
    }

    EventFlag(const EventFlag&) = delete;
    EventFlag& operator=(const EventFlag&) = delete;

    std::atomic<uint32_t>* mEfWordPtr = nullptr;
    std::mutex mMutex;
    std::condition_variable mCv;
    int mRefs = 0;
};

}  // namespace hardware
}  // namespace android
''',
    'utils/Log.h': r'''/*
 * utils/Log.h — 主机垫片：日志空实现。
 * 参数照常求值（不留「设置了未使用」的告警），但不做格式检查——格式的正确性
 * 由 NDK 编译（clang -Wformat）保证。
 */
#pragma once

template <typename... Args>
inline void hal_test_log_noop(Args&&...) {}

#define ALOGI(...) hal_test_log_noop(__VA_ARGS__)
#define ALOGW(...) hal_test_log_noop(__VA_ARGS__)
#define ALOGE(...) hal_test_log_noop(__VA_ARGS__)
#define ALOGD(...) hal_test_log_noop(__VA_ARGS__)
#define ALOGV(...) hal_test_log_noop(__VA_ARGS__)
''',
}

DRIVER = r'''/*
 * driver.cpp — AidlEffectBase 锁模型夹具的驱动（2026-12-05 五域审查 T5）。
 *
 * 被测对象是真实的 core/android/hal/src/AidlEffectBase.cpp；AIDL/fmq/binder 由
 * 垫片头替代（语义照 vendored libfmq 与 NDK 生成头）。驱动里有两个角色：
 *   FakeEngine  假引擎：带控制面锁（对应 AuradspEngine::mMutex），process() 不取锁、
 *               只读原子量（对应 RT 路径）；可以给 process / reset / 命名参数注入
 *               耗时，可以把块停在 process() 里（闸门），并提供「此刻是否在
 *               process/reset/慢参数里」的探针与违约计数。
 *   Framework  假框架：照 AOSP EffectHalAidl::process() 的步骤——写输入 FMQ、
 *               wake(kEventFlagDataMqNotEmpty)、阻塞读状态、读输出 FMQ，并像
 *               waitHalStatusFmq() 那样校验 consumed == 写入量。
 *
 * 判定方式（不依赖定时器精度，也不依赖「跑得够久」）：
 *   L  控制面在数据面忙碌时是否被挡住——夹具先把工作线程按在忙碌点（引擎的
 *      process() 里，或状态回写的 writeBlocking 里），再发控制面调用；调用返回
 *      时忙碌探针必须仍然为真。忙碌点由夹具放行才结束，所以重载机器上的调度
 *      抖动不会造成假红；放行有超时兜底，修复前的源码（调用被挡到放行为止）
 *      也不会把进程拖死。
 *   D  慢参数期间数据面是否继续走块（计数窗从引擎进入慢调用起算）。
 *   其余是保持性质（RESET 与 process 互斥、close 不死锁、open 失败回收）与压力回归。
 * 每个场景一个进程（argv[1]），由外层看门狗计时。
 */
#include <registrar/AidlEffectBase.h>

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <optional>
#include <random>
#include <string>
#include <thread>
#include <vector>

using ::aidl::android::hardware::audio::effect::BassBoost;
using ::aidl::android::hardware::audio::effect::CommandId;
using ::aidl::android::hardware::audio::effect::DefaultExtension;
using ::aidl::android::hardware::audio::effect::Descriptor;
using ::aidl::android::hardware::audio::effect::IEffect;
using ::aidl::android::hardware::audio::effect::Parameter;
using ::aidl::android::hardware::audio::effect::State;
using ::aidl::android::hardware::audio::effect::VendorExtension;
using ::aidl::android::hardware::common::fmq::SynchronizedReadWrite;
using ::aidl::android::media::audio::common::AudioChannelLayout;
using ::aidl::android::media::audio::common::AudioConfig;
using ::aidl::android::media::audio::common::AudioMode;
using ::aidl::android::media::audio::common::AudioSource;
using ::aidl::android::media::audio::common::Offload;
using ::aidl::android::media::audio::common::PcmType;
using ::android::AidlMessageQueue;
using ::android::hardware::EventFlag;
using jamesdsp::registrar::AidlEffectBase;
using jamesdsp::registrar::IAudioEngine;
using jamesdsp::registrar::kSessionStateParam;
using jamesdsp::registrar::SessionStateFrame;
namespace SessionStateCode = jamesdsp::registrar::SessionStateCode;
namespace SessionReasonCode = jamesdsp::registrar::SessionReasonCode;
using namespace jamesdsp::registrar::VendorParamId;

namespace hal_test_types = ::aidl::android::hardware::audio::effect;

static constexpr int kSampleRate = 48000;
static constexpr int kFrames = 192; /* 4 ms @48k，立体声 */
static constexpr int kChannels = 2;
static constexpr size_t kFloats = static_cast<size_t>(kFrames * kChannels);
/* 与 AidlEffectBase.cpp 里的常量同名同值（那边是文件内 static，这里自带一份）。 */
static constexpr uint32_t kEventFlagDataMqNotEmpty = 1u << 11;

static int g_fail = 0;
/* TST1-50：process 与 reconfigure/close/reset 的重叠由 FakeEngine 记录到
 * 全局，main 在场景末统一判红——此前 violation 只记在实例上，多数场景
 * 从不回读，重叠回归可静默通过。 */
static std::atomic<bool> g_overlapViolation{false};

static void check(bool ok, const char* what) {
    std::printf("%s  %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) ++g_fail;
}

using Clock = std::chrono::steady_clock;

static long msSince(Clock::time_point t0) {
    return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - t0).count();
}

static void sleepMs(int ms) {
    std::this_thread::sleep_for(std::chrono::milliseconds(ms));
}

template <typename Pred>
static bool spinUntil(Pred pred, int timeoutMs) {
    const auto deadline = Clock::now() + std::chrono::milliseconds(timeoutMs);
    while (!pred()) {
        if (Clock::now() > deadline) return false;
        std::this_thread::yield();
    }
    return true;
}

/* ---------------------------------------------------------------- 假引擎 */

class FakeEngine : public IAudioEngine {
public:
    /* 旋钮。都是原子量：有的要在工作线程跑着的时候改。 */
    std::atomic<int> processDelayUs{0}; /* 单块 process 的附加耗时 */
    std::atomic<int> resetDelayMs{0};   /* 引擎重建（销毁 + 新建 + 钉几何）的耗时 */
    std::atomic<int> slowParamMs{0};    /* 命名参数 test.slow 的耗时：持控制面锁，像 EEL 编译 */
    std::atomic<bool> rejectOpen{false};
    /* 闸门：holdBlocks 为真时，块停在 process() 里，直到 gateOpen 或 gateTimeoutMs 到期。 */
    std::atomic<bool> holdBlocks{false};
    std::atomic<bool> gateOpen{false};
    std::atomic<int> gateTimeoutMs{1000};

    /* 探针。 */
    std::atomic<bool> isOpen{false};
    std::atomic<bool> inProcess{false};
    std::atomic<int> inReset{0};
    std::atomic<bool> inSlowParam{false}; /* 已持控制面锁、正在慢参数里 */
    /* 慢调用入口/出口的块计数：差值 = 慢调用期间处理掉的块，由引擎自己取数。 */
    std::atomic<long> slowStartBlocks{0}, slowEndBlocks{0};
    std::atomic<bool> violation{false};   /* process 重入，或与 reset 并发 */
    std::atomic<long> processCalls{0};
    std::atomic<long> resetCalls{0};
    std::atomic<long> closeCalls{0};
    /* P1（2026-12-06 计划书 §4.6/§4.8）观察点：几何重钉与遥测快照。 */
    std::atomic<long> openCalls{0};
    std::atomic<int> openChannels{0};
    std::atomic<int> openRate{0};
    std::atomic<long> geometryModeCalls{0};
    std::atomic<int> pinnedMode{0};
    /* P2（§4.4）观察点：换率重建。reconfigureDelayMs 把重建窗口撑开，供夹具在
     * 窗口内下发控制面调用 / close();rejectReconfigure 注入 create 失败。 */
    std::atomic<int> reconfigureDelayMs{0};
    std::atomic<bool> rejectReconfigure{false};
    std::atomic<int> replayFailed{0};
    std::atomic<long> reconfigureCalls{0};
    std::atomic<bool> inReconfigure{false};
    std::atomic<bool> inClose{false};
    /* N3：允许测试让下一次 replayFailedCount() 返回指定值，制造“旧 RESET
     * 在释放数据锁后被新重配抢先”的窗口。 */
    mutable std::atomic<int> nextReplayFailed{-1};
    mutable std::atomic<int> replayFailedReads{0};
    mutable std::atomic<int> replayFailedForNextRead{-1};
    mutable std::atomic<bool> replayReadGate{false};
    mutable std::atomic<bool> replayReadEntered{false};

    bool open(int rate, int channels, size_t) override {
        std::lock_guard<std::mutex> lk(ctl);
        openCalls.fetch_add(1);
        if (rejectOpen.load()) return false;
        isOpen = true;
        openChannels = channels;
        openRate = rate;
        pinnedMode = 0;
        gain = 1.0f;
        return true;
    }

    void process(const float* in, float* out, size_t frames, int channels) override {
        /* RT 路径：不取 ctl（与 AuradspEngine::process 一致，只读原子量）。 */
        if (inProcess.exchange(true) || inReset.load() != 0 ||
            inReconfigure.load() || inClose.load()) {
            violation = true;
            g_overlapViolation = true;
        }
        if (holdBlocks.load()) {
            const auto deadline =
                    Clock::now() + std::chrono::milliseconds(gateTimeoutMs.load());
            while (!gateOpen.load() && Clock::now() < deadline)
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
        const int delayUs = processDelayUs.load();
        if (delayUs > 0) std::this_thread::sleep_for(std::chrono::microseconds(delayUs));
        const size_t n = frames * static_cast<size_t>(channels);
        const float g = gain.load();
        for (size_t i = 0; i < n; ++i) out[i] = in[i] * g;
        processCalls.fetch_add(1);
        inProcess = false;
    }

    void reset() override {
        std::lock_guard<std::mutex> lk(ctl);
        if (!isOpen.load()) return;
        inReset = 1;
        if (inProcess.load() || inReconfigure.load() || inClose.load()) {
            violation = true;
            g_overlapViolation = true;
        }
        const int delayMs = resetDelayMs.load();
        if (delayMs > 0) std::this_thread::sleep_for(std::chrono::milliseconds(delayMs));
        gain = 1.0f; /* 与真实引擎一致：重建把参数抹回出厂态（T6 已知未决） */
        resetCalls.fetch_add(1);
        inReset = 0;
    }

    void close() override {
        inClose = true;
        if (inProcess.load() || inReconfigure.load()) {
            violation = true;
            g_overlapViolation = true;
        }
        std::lock_guard<std::mutex> lk(ctl);
        isOpen = false;
        closeCalls.fetch_add(1);
        inClose = false;
    }

    const char* name() const override { return "Fake"; }

    bool setVendorParam(int32_t id, const void* data, size_t bytes) override {
        std::lock_guard<std::mutex> lk(ctl);
        if (!isOpen.load()) return false;
        if (id == kBassBoostGainDb && bytes == sizeof(float)) {
            float db = 0.f;
            std::memcpy(&db, data, sizeof(db));
            gain = db * 0.25f;
        }
        return true;
    }

    bool getVendorParam(int32_t id, void* out, size_t bytes) const override {
        std::lock_guard<std::mutex> lk(ctl);
        if (!isOpen.load() || !out) return false;
        if (id == kBassBoostGainDb && bytes == sizeof(float)) {
            const float db = gain.load() / 0.25f;
            std::memcpy(out, &db, sizeof(db));
        }
        return true;
    }

    bool setNamedParam(const char* id, const void*, size_t) override {
        std::lock_guard<std::mutex> lk(ctl);
        if (!isOpen.load()) return false;
        if (std::strcmp(id, "test.slow") != 0) return false;
        slowStartBlocks = processCalls.load();
        inSlowParam = true;
        const int delayMs = slowParamMs.load();
        if (delayMs > 0) std::this_thread::sleep_for(std::chrono::milliseconds(delayMs));
        slowEndBlocks = processCalls.load();
        inSlowParam = false;
        return true;
    }

    bool getNamedParam(const char* id, void* out, size_t bytes) const override {
        std::lock_guard<std::mutex> lk(ctl);
        if (!isOpen.load() || !out || bytes < 4) return false;
        if (std::strcmp(id, "viz.frame") != 0) return false;
        std::memset(out, 0, 4);
        return true;
    }

    /* P1 §4.6：模式重钉是几何代，不重建。只记调用次数与生效值。 */
    bool setGeometryMode(int mode) override {
        std::lock_guard<std::mutex> lk(ctl);
        geometryModeCalls.fetch_add(1);
        if (!isOpen.load()) return false;
        if (mode != 0 && mode != 1) return false;
        pinnedMode = mode;
        return true;
    }

    /* P1 §4.8：session.state 的几何字段由引擎提供（控制线程、定长、无分配）。 */
    bool getPinnedGeometry(uint64_t* generation, int* channels, int* mode) const override {
        if (!isOpen.load()) return false;
        if (generation) {
            *generation = 0x9E3779B900000000ull + static_cast<uint64_t>(pinnedMode.load());
        }
        if (channels) *channels = openChannels.load();
        if (mode) *mode = pinnedMode.load();
        return true;
    }

    /* P2 §4.4：换率重建。真引擎会销毁重建句柄（慢），这里用延迟模拟；失败注入
     * 用 rejectReconfigure。调用方（重建线程）已持数据面块锁，所以这里只取 ctl。 */
    bool reconfigure(int rate) override {
        if (inReconfigure.exchange(true) || inProcess.load() || inClose.load()) {
            violation = true;
            g_overlapViolation = true;
        }
        std::lock_guard<std::mutex> lk(ctl);
        reconfigureCalls.fetch_add(1);
        if (!isOpen.load()) {
            inReconfigure = false;
            return false;
        }
        const int delayMs = reconfigureDelayMs.load();
        if (delayMs > 0) std::this_thread::sleep_for(std::chrono::milliseconds(delayMs));
        inReconfigure = false;
        if (rejectReconfigure.load()) return false;
        openRate = rate;
        return true;
    }

    int replayTotalCount() const override { return 2; }
    int replayReplayedCount() const override { return 2 - replayFailed.load(); }
    int replayFailedCount() const override {
        ++replayFailedReads;
        const int forced = nextReplayFailed.exchange(-1);
        const int tagged = replayFailedForNextRead.exchange(-1);
        if (tagged >= 0) {
            replayReadEntered = true;
            while (!replayReadGate.load()) std::this_thread::yield();
        }
        return forced >= 0 ? forced : (tagged >= 0 ? tagged : replayFailed.load());
    }

private:
    mutable std::mutex ctl; /* 控制面锁（对应 AuradspEngine::mMutex） */
    std::atomic<float> gain{1.0f};
};

/* ---------------------------------------------------------------- 假框架 */

class Framework {
public:
    explicit Framework(const IEffect::OpenEffectReturn& ret)
        : mStatus(ret.statusMQ), mIn(ret.inputDataMQ), mOut(ret.outputDataMQ) {
        mValid = mStatus.isValid() && mIn.isValid() && mOut.isValid();
        if (mValid &&
            EventFlag::createEventFlag(mStatus.getEventFlagWord(), &mEf) != ::android::OK) {
            mEf = nullptr;
        }
        mValid = mValid && mEf != nullptr;
    }
    ~Framework() {
        if (mEf) EventFlag::deleteEventFlag(&mEf);
    }
    Framework(const Framework&) = delete;
    Framework& operator=(const Framework&) = delete;

    bool valid() const { return mValid; }

    size_t statusAvailable() const { return mStatus.availableToRead(); }

    /* writeToHalInputFmqAndSignal()：写入全部样本后 wake。 */
    bool writeInput(const std::vector<float>& in) {
        if (!mValid || mIn.availableToWrite() < in.size()) return false;
        if (!mIn.write(in.data(), in.size())) return false;
        mEf->wake(kEventFlagDataMqNotEmpty);
        return true;
    }

    /* waitHalStatusFmq() 的阻塞读。 */
    bool waitStatus(IEffect::Status* st, int timeoutMs = 2000) {
        return mStatus.readBlocking(st, 1, static_cast<int64_t>(timeoutMs) * 1000000);
    }

    /* readFromHalOutputFmq()：读回本块产出。 */
    bool readOutput(size_t floats, std::vector<float>* out) {
        out->assign(floats, 0.f);
        return mOut.availableToRead() >= floats && mOut.read(out->data(), floats);
    }

    /* EffectHalAidl::process() 的一个周期；状态校验同 waitHalStatusFmq()。 */
    bool pump(const std::vector<float>& in, std::vector<float>* out, int timeoutMs = 2000) {
        if (!writeInput(in)) {
            timeouts.fetch_add(1);
            return false;
        }
        IEffect::Status st{};
        if (!waitStatus(&st, timeoutMs)) {
            timeouts.fetch_add(1);
            recover();
            return false;
        }
        const int32_t n = static_cast<int32_t>(in.size());
        if (st.status != 0 || st.fmqConsumed != n || st.fmqProduced != n) {
            errors.fetch_add(1);
            recover();
            return false;
        }
        if (!readOutput(in.size(), out)) {
            errors.fetch_add(1);
            recover();
            return false;
        }
        ok.fetch_add(1);
        return true;
    }

    /* 夹具专用的恢复出口。真实框架在状态超时/错配后会卡住直到效果重开
     * （输出队列没人读，2 倍容量积满后 HAL 再也写不进去）；这里把输出队列
     * 读空，好让 RESET/STOP 风暴的场景能继续往下跑。只在拿不到有效状态后调用。 */
    void recover() {
        std::vector<float> scratch;
        for (;;) {
            const size_t n = mOut.availableToRead();
            if (n == 0) break;
            scratch.assign(n, 0.f);
            if (!mOut.read(scratch.data(), n)) break;
        }
    }

    std::atomic<int> timeouts{0};
    std::atomic<int> errors{0};
    std::atomic<int> ok{0};

private:
    AidlMessageQueue<IEffect::Status, SynchronizedReadWrite> mStatus;
    AidlMessageQueue<float, SynchronizedReadWrite> mIn;
    AidlMessageQueue<float, SynchronizedReadWrite> mOut;
    EventFlag* mEf = nullptr;
    bool mValid = false;
};

/* ------------------------------------------------------------ 参数组包 */

static Parameter::Common makeCommon(int frames = kFrames) {
    Parameter::Common c;
    c.session = 1;
    c.ioHandle = 7;
    for (AudioConfig* cfg : {&c.input, &c.output}) {
        cfg->base.sampleRate = kSampleRate;
        cfg->base.channelMask.set<AudioChannelLayout::layoutMask>(0x3); /* 立体声 */
        cfg->base.format.pcm = PcmType::FLOAT_32_BIT;
        cfg->frameCount = frames;
    }
    return c;
}

static ::ndk::ScopedAStatus openFx(AidlEffectBase& fx, IEffect::OpenEffectReturn* ret) {
    return fx.open(makeCommon(), std::nullopt, ret);
}

/* 掩码的 popcount 就是声道数（与 AidlEffectBase::channelCount 同口径）。 */
static uint32_t maskFor(int channels) {
    switch (channels) {
        case 1: return 0x1;
        case 2: return 0x3;
        case 3: return 0x7;
        case 4: return 0x33;
        case 6: return 0x3F;
        case 8: return 0x63F;
        default: return 0x3;
    }
}

/* 指定声道数/采样率的 common（帧数默认 kFrames）。 */
static Parameter::Common makeCommonEx(int channels, int rate = kSampleRate,
                                      int frames = kFrames) {
    Parameter::Common c = makeCommon(frames);
    for (AudioConfig* cfg : {&c.input, &c.output}) {
        cfg->base.channelMask.set<AudioChannelLayout::layoutMask>(maskFor(channels));
        cfg->base.sampleRate = rate;
    }
    return c;
}

static State stateOf(AidlEffectBase& fx) {
    State s = State::INIT;
    fx.getState(&s);
    return s;
}

static bool isExc(const ::ndk::ScopedAStatus& st, int32_t code) {
    return !st.isOk() && st.getExceptionCode() == code;
}

static Parameter pMode(int v) {
    Parameter p;
    p.set<Parameter::mode>(static_cast<AudioMode>(v));
    return p;
}

static Parameter pSource(int v) {
    Parameter p;
    p.set<Parameter::source>(static_cast<AudioSource>(v));
    return p;
}

static Parameter pVolume(float l, float r) {
    Parameter::VolumeStereo vs;
    vs.left = l;
    vs.right = r;
    Parameter p;
    p.set<Parameter::volumeStereo>(vs);
    return p;
}

static Parameter pCommon(const Parameter::Common& c) {
    Parameter p;
    p.set<Parameter::common>(c);
    return p;
}

static Parameter pOffload() {
    Parameter p;
    p.set<Parameter::offload>(Offload{});
    return p;
}

static Parameter::Id idCommon(Parameter::Tag tag) {
    Parameter::Id id;
    id.set<Parameter::Id::commonTag>(tag);
    return id;
}

static Parameter pBassBoost(int strengthPm) {
    BassBoost bb;
    bb.set<BassBoost::strengthPm>(strengthPm);
    Parameter::Specific s;
    s.set<Parameter::Specific::bassBoost>(bb);
    Parameter p;
    p.set<Parameter::specific>(s);
    return p;
}

static Parameter::Id idBassBoost() {
    BassBoost::Id bb;
    Parameter::Id id;
    id.set<Parameter::Id::bassBoostTag>(bb);
    return id;
}

static void put32(std::vector<uint8_t>* b, size_t off, uint32_t v) {
    std::memcpy(b->data() + off, &v, sizeof(v));
}

/* legacy effect_param_t 包：[status][psize][vsize][参数区（4 对齐）][值区]。
 * 返回值区起点；包长 = 12 + psize + valueBytes。 */
static size_t putNamedHeader(std::vector<uint8_t>* b, const char* name, uint32_t valueBytes) {
    const size_t nameLen = std::strlen(name);
    const uint32_t paramArea = static_cast<uint32_t>(sizeof(uint32_t) + 1 + nameLen);
    const uint32_t psize = (paramArea + 3u) & ~3u;
    b->assign(sizeof(uint32_t) * 3 + psize + valueBytes, 0);
    put32(b, 4, psize);
    put32(b, 8, valueBytes);
    put32(b, 12, static_cast<uint32_t>(kNamedParam));
    (*b)[16] = static_cast<uint8_t>(nameLen);
    std::memcpy(b->data() + 17, name, nameLen);
    return b->size() - valueBytes;
}

static Parameter pVendorBytes(const std::vector<uint8_t>& bytes) {
    DefaultExtension de;
    de.bytes = bytes;
    VendorExtension ve;
    ve.extension.setParcelable(de);
    Parameter::Specific s;
    s.set<Parameter::Specific::vendorEffect>(ve);
    Parameter p;
    p.set<Parameter::specific>(s);
    return p;
}

static Parameter pNamedSet(const char* name, const void* value, uint32_t vsize) {
    std::vector<uint8_t> b;
    const size_t valueAt = putNamedHeader(&b, name, vsize);
    std::memcpy(b.data() + valueAt, value, vsize);
    return pVendorBytes(b);
}

static Parameter::Id idNamedGet(const char* name, uint32_t valueCap) {
    std::vector<uint8_t> b;
    putNamedHeader(&b, name, valueCap);
    DefaultExtension de;
    de.bytes = b;
    VendorExtension ve;
    ve.extension.setParcelable(de);
    Parameter::Id id;
    id.set<Parameter::Id::vendorEffectTag>(ve);
    return id;
}

/* 读 HAL 自有的 session.state（P1 §4.8）：变体不符或值区短于结构体即失败。 */
static bool readSessionState(AidlEffectBase& fx, SessionStateFrame* out) {
    Parameter p;
    const uint32_t cap = static_cast<uint32_t>(sizeof(SessionStateFrame));
    if (!fx.getParameter(idNamedGet(kSessionStateParam, cap), &p).isOk()) return false;
    if (p.getTag() != Parameter::specific) return false;
    const auto& spec = p.get<Parameter::specific>();
    if (spec.getTag() != Parameter::Specific::Tag::vendorEffect) return false;
    std::optional<DefaultExtension> de;
    if (spec.get<Parameter::Specific::Tag::vendorEffect>().extension.getParcelable(&de) !=
            STATUS_OK ||
        !de.has_value()) {
        return false;
    }
    const std::vector<uint8_t>& b = de->bytes;
    if (b.size() < 12) return false;
    uint32_t psize = 0, vsize = 0;
    std::memcpy(&psize, b.data() + 4, sizeof(psize));
    std::memcpy(&vsize, b.data() + 8, sizeof(vsize));
    const size_t padded = (static_cast<size_t>(psize) + 3u) & ~size_t{3};
    if (vsize < sizeof(SessionStateFrame) || b.size() < 12 + padded + vsize) return false;
    std::memcpy(out, b.data() + 12 + padded, sizeof(SessionStateFrame));
    return true;
}

/* ---------------------------------------------------------------- 夹具 */

struct Fixture {
    std::shared_ptr<FakeEngine> engine = std::make_shared<FakeEngine>();
    AidlEffectBase fx;
    IEffect::OpenEffectReturn ret;
    Fixture()
        : fx(makeDescriptor(), engine) {}

    static Descriptor makeDescriptor() {
        Descriptor d;
        d.common.name = "FakeEffect";
        d.common.implementor = "lock-model fixture";
        return d;
    }
};

/* 往新打开的效果里打一块，验证数据面通。 */
static bool pumpsOnce(Fixture& f, float sample) {
    Framework fw(f.ret);
    if (!fw.valid()) return false;
    const std::vector<float> in(kFloats, sample);
    std::vector<float> out;
    return fw.pump(in, &out) && out[0] == sample && out[kFloats - 1] == sample;
}

/* 打一块并核对整块的期望值（用于区分「引擎处理过」与「原样旁通」）。 */
static bool pumpsExpect(Fixture& f, float sample, float expect) {
    Framework fw(f.ret);
    if (!fw.valid()) return false;
    const std::vector<float> in(kFloats, sample);
    std::vector<float> out;
    if (!fw.pump(in, &out)) return false;
    for (size_t k = 0; k < kFloats; ++k)
        if (std::fabs(out[k] - expect) > 1e-6f) return false;
    return true;
}

/* 把下一块按在引擎的 process() 里（夹具放行或闸门超时才结束）。工作线程此刻
 * 必须不在 process 里：调用点都在上一块的状态被读走之后。 */static void armGate(Fixture& f, int timeoutMs) {
    f.engine->gateTimeoutMs = timeoutMs;
    f.engine->gateOpen = false;
    f.engine->holdBlocks = true;
}

static void releaseGate(Fixture& f) {
    f.engine->gateOpen = true;
}

/* S1 数据面功能：状态机、参数回读、20 块逐样本核对。 */
static int s1() {
    Fixture f;
    check(openFx(f.fx, &f.ret).isOk(), "S1 open: float32 stereo accepted");
    check(stateOf(f.fx) == State::IDLE, "S1 state IDLE after open");

    check(f.fx.setParameter(pMode(3)).isOk(), "S1 setParameter(mode)");
    check(f.fx.setParameter(pSource(1)).isOk(), "S1 setParameter(source)");
    check(f.fx.setParameter(pVolume(0.25f, 0.75f)).isOk(), "S1 setParameter(volumeStereo)");
    check(f.fx.setParameter(pOffload()).isOk(), "S1 unsupported framework tag accepted, ignored");
    check(f.fx.setParameter(pBassBoost(250)).isOk(),
          "S1 setParameter(bassBoost strengthPm=250) routed to the engine outside any lock");

    Parameter out;
    f.fx.getParameter(idCommon(Parameter::volumeStereo), &out);
    const auto& vs = out.get<Parameter::volumeStereo>();
    check(vs.left == 0.25f && vs.right == 0.75f, "S1 getParameter(volumeStereo) round-trips");
    f.fx.getParameter(idCommon(Parameter::mode), &out);
    check(static_cast<int>(out.get<Parameter::mode>()) == 3, "S1 getParameter(mode) round-trips");
    f.fx.getParameter(idCommon(Parameter::common), &out);
    check(out.get<Parameter::common>().input.frameCount == kFrames,
          "S1 getParameter(common) round-trips");
    f.fx.getParameter(idBassBoost(), &out);
    check(out.get<Parameter::specific>()
                  .get<Parameter::Specific::bassBoost>()
                  .get<BassBoost::strengthPm>() == 250,
          "S1 getParameter(bassBoost) round-trips through the engine");
    check(f.fx.getParameter(idNamedGet("viz.frame", 4), &out).isOk() &&
              out.getTag() == Parameter::specific &&
              out.get<Parameter::specific>().getTag() == Parameter::Specific::Tag::vendorEffect,
          "S1 named get (viz.frame) answered in the vendorEffect variant");

    f.fx.command(CommandId::START);
    check(stateOf(f.fx) == State::PROCESSING, "S1 state PROCESSING after START");
    {
        Framework fw(f.ret);
        check(fw.valid(), "S1 framework attached to the duped queues");
        int good = 0;
        for (int i = 0; i < 20; ++i) {
            std::vector<float> in(kFloats), outBuf;
            for (size_t k = 0; k < kFloats; ++k)
                in[k] = 0.25f * static_cast<float>((i + k) % 7) - 0.5f;
            if (!fw.pump(in, &outBuf)) break;
            bool ok = true;
            for (size_t k = 0; k < kFloats; ++k)
                ok = ok && std::fabs(outBuf[k] - in[k] * 0.9375f) < 1e-6f;
            good += ok;
        }
        /* strengthPm=250 -> 3.75 dB -> 假引擎增益 0.9375 */
        check(good == 20, "S1 20 blocks processed: consumed==produced==written, samples scaled");
        check(fw.timeouts == 0 && fw.errors == 0 && fw.ok == 20, "S1 framework saw no timeout/mismatch");
        check(f.engine->processCalls == 20, "S1 engine processed exactly 20 blocks");
    }
    f.fx.command(CommandId::STOP);
    check(stateOf(f.fx) == State::IDLE, "S1 state IDLE after STOP");
    check(f.fx.command(CommandId::RESET).isOk() && stateOf(f.fx) == State::IDLE,
          "S1 RESET in IDLE keeps IDLE");
    check(f.fx.close().isOk(), "S1 close");
    check(stateOf(f.fx) == State::INIT, "S1 state INIT after close");
    check(EventFlag::liveCount() == 0, "S1 no EventFlag left alive after close");
    check(!f.engine->isOpen.load(), "S1 engine closed together with the effect");
    return g_fail;
}

/* S2 [L] 工作线程在引擎里时，控制面调用不被挡。 */
static int s2() {
    Fixture f;
    check(openFx(f.fx, &f.ret).isOk(), "S2 open");
    f.fx.command(CommandId::START);
    int blocked = 0, pumped = 0, windows = 0;
    {
        Framework fw(f.ret);
        check(fw.valid(), "S2 framework attached");
        for (int i = 0; i < 3; ++i) {
            const std::vector<float> in(kFloats, 0.5f);
            std::vector<float> out;
            armGate(f, 400); /* 下一块停在 process() 里，放行前不出引擎 */
            if (!fw.writeInput(in)) {
                check(false, "S2 input queued");
                break;
            }
            if (!spinUntil([&] { return f.engine->inProcess.load(); }, 2000)) {
                check(false, "S2 worker entered process()");
                break;
            }
            ++windows;
            /* 工作线程正在引擎里：控制面三件调用都必须立刻返回。 */
            f.fx.setParameter(pMode(1 + i));
            bool still = f.engine->inProcess.load();
            Parameter outParam;
            f.fx.getParameter(idCommon(Parameter::common), &outParam);
            still = still && f.engine->inProcess.load();
            (void)stateOf(f.fx);
            still = still && f.engine->inProcess.load();
            if (!still) ++blocked;
            releaseGate(f);
            IEffect::Status st{};
            if (fw.waitStatus(&st, 2000) && st.fmqConsumed == static_cast<int32_t>(kFloats) &&
                fw.readOutput(kFloats, &out))
                ++pumped;
        }
    }
    f.engine->holdBlocks = false;
    std::printf("INFO  S2 windows=%d blocked=%d\n", windows, blocked);
    check(windows == 3 && blocked == 0,
          "S2 setParameter/getParameter/getState return while the worker is inside process()");
    check(pumped == 3, "S2 every block was still processed and reported");
    check(f.fx.close().isOk(), "S2 close");
    check(EventFlag::liveCount() == 0, "S2 no EventFlag left alive after close");
    return g_fail;
}

/* S3 [D] 慢参数（250 ms，持引擎控制面锁）期间数据面继续走块。
 * 计数窗 = 引擎在慢调用里的那一段，由引擎在入口/出口自己取块计数：
 *  - 起点不能更早——修复前工作线程连等事件都握着 mMutex，参数线程可能排在它
 *    后面很多个块才拿得到锁，那些块不是「慢调用期间」；
 *  - 终点不能更晚——setParameter 返回之后数据面当然恢复走块，主线程从 join
 *    醒来再取样会把这些块也算进去。 */
static int s3() {
    Fixture f;
    f.engine->slowParamMs = 250;
    check(openFx(f.fx, &f.ret).isOk(), "S3 open");
    f.fx.command(CommandId::START);
    long during = 0;
    int pumpErrors = 0;
    bool paramOk = false, entered = false;
    {
        Framework fw(f.ret);
        std::atomic<bool> stop{false};
        const std::vector<float> in(kFloats, 0.125f);
        /* 背靠背地泵：块率只受线程交接延迟限制，不依赖定时器精度。 */
        std::thread pump([&] {
            std::vector<float> out;
            while (!stop.load()) fw.pump(in, &out);
        });
        sleepMs(60);
        const int32_t one = 1;
        ::ndk::ScopedAStatus st;
        std::thread param([&] { st = f.fx.setParameter(pNamedSet("test.slow", &one, 4)); });
        entered = spinUntil([&] { return f.engine->inSlowParam.load(); }, 2000);
        param.join();
        during = f.engine->slowEndBlocks.load() - f.engine->slowStartBlocks.load();
        stop = true;
        pump.join();
        paramOk = st.isOk();
        pumpErrors = fw.errors.load();
    }
    std::printf("INFO  S3 %ld blocks processed while the engine was inside the slow param\n",
                during);
    check(entered && paramOk, "S3 the slow named param reached the engine");
    check(during >= 5, "S3 data plane kept processing during the slow param");
    check(pumpErrors == 0, "S3 no status/output mismatch during the slow param");
    check(!f.engine->violation.load(), "S3 engine saw no re-entrant process()");
    f.fx.command(CommandId::STOP);
    check(f.fx.close().isOk(), "S3 close");
    check(EventFlag::liveCount() == 0, "S3 no EventFlag left alive after close");
    return g_fail;
}

/* S4 保持性质：RESET/STOP/START 风暴里 process() 从不与 reset() 重叠。 */
static int s4() {
    Fixture f;
    f.engine->processDelayUs = 3000;
    f.engine->resetDelayMs = 5;
    check(openFx(f.fx, &f.ret).isOk(), "S4 open");
    f.fx.command(CommandId::START);
    std::atomic<int> commands{0}, raced{0};
    std::atomic<bool> starterStop{false};
    {
        Framework fw(f.ret);
        std::atomic<bool> stop{false};
        const std::vector<float> in(kFloats, 0.25f);
        /* 与真实框架一致：只在 PROCESSING 时投喂（EffectHalAidl::process 的前置判断）。 */
        std::thread pump([&] {
            std::vector<float> out;
            State s = State::INIT;
            while (!stop.load()) {
                f.fx.getState(&s);
                if (s == State::PROCESSING) {
                    fw.pump(in, &out, 50);
                } else {
                    sleepMs(1);
                }
            }
        });
        /* 控制线程：每一轮都等到块正在飞，才把 RESET/STOP 打进去——HAL 先置
         * IDLE，再等在途的那一个块结束才进引擎重建。这条互斥路径每轮必走。 */
        std::thread control([&] {
            std::mt19937 rng(12345);
            for (int i = 0; i < 40; ++i) {
                f.fx.command(CommandId::START);
                if (!spinUntil([&] { return f.engine->inProcess.load(); }, 2000)) continue;
                raced.fetch_add(1);
                f.fx.command((rng() % 4) == 0 ? CommandId::STOP : CommandId::RESET);
                commands.fetch_add(1);
                sleepMs(1);
            }
        });
        /* 并发 START：撞上「RESET 正持 mDataMutex 等块/重建引擎」的窗口时不能互锁。 */
        std::thread starter([&] {
            while (!starterStop.load()) {
                f.fx.command(CommandId::START);
                sleepMs(1);
            }
        });
        control.join();
        starterStop = true;
        starter.join();
        f.fx.command(CommandId::START);
        sleepMs(30);
        stop = true;
        pump.join();
    }
    std::printf("INFO  S4 blocks=%ld resets=%ld raced=%d commands=%d\n",
                f.engine->processCalls.load(), f.engine->resetCalls.load(), raced.load(),
                commands.load());
    check(commands == 40 && raced == 40, "S4 40 RESET/STOP landed on in-flight blocks, no deadlock");
    check(!f.engine->violation.load(), "S4 process() never overlapped reset()");
    check(f.engine->resetCalls >= 10, "S4 engine reset actually ran");
    f.fx.command(CommandId::STOP);
    check(f.fx.close().isOk(), "S4 close");
    check(EventFlag::liveCount() == 0, "S4 no EventFlag left alive after close");
    check(openFx(f.fx, &f.ret).isOk() && f.fx.command(CommandId::START).isOk(), "S4 reopen after the storm");
    check(pumpsOnce(f, 0.5f), "S4 data plane still works after the storm");
    check(f.fx.close().isOk(), "S4 final close");
    return g_fail;
}

/* S5 保持性质：处理中 close() 不死锁；反复 open/close 之后仍可用、不留 EventFlag。 */
static int s5() {
    Fixture f;
    int bad = 0;
    const int delays[] = {0, 2000, 30000};
    for (int iter = 0; iter < 18; ++iter) {
        f.engine->processDelayUs = delays[iter % 3];
        if (!openFx(f.fx, &f.ret).isOk()) {
            check(false, "S5 open");
            ++bad;
            break;
        }
        f.fx.command(CommandId::START);
        Framework fw(f.ret);
        std::atomic<bool> stop{false};
        const std::vector<float> in(kFloats, 0.25f);
        std::thread pump([&] {
            std::vector<float> out;
            while (!stop.load()) fw.pump(in, &out, 100);
        });
        /* 0~22 ms：块中途、事件等待中、状态回写中都会撞上。 */
        sleepMs((iter * 7) % 23);
        const auto t0 = Clock::now();
        const auto st = f.fx.close();
        const long took = msSince(t0);
        stop = true;
        pump.join();
        if (!st.isOk() || took > 2000 || stateOf(f.fx) != State::INIT) ++bad;
    }
    check(bad == 0, "S5 close() during processing always returned promptly, state INIT (18 rounds)");
    check(EventFlag::liveCount() == 0, "S5 no EventFlag left alive after the open/close loop");
    check(openFx(f.fx, &f.ret).isOk() && f.fx.command(CommandId::START).isOk(), "S5 reopen after the loop");
    check(pumpsOnce(f, 0.5f), "S5 data plane works after the loop");
    check(f.fx.close().isOk(), "S5 final close");
    return g_fail;
}

/* S6 [L] close() 已放开锁、还在 join 工作线程时，并发的 open() 必须被拒绝。 */
static int s6() {
    Fixture f;
    check(openFx(f.fx, &f.ret).isOk(), "S6 open");
    f.fx.command(CommandId::START);
    {
        Framework fw(f.ret);
        /* 闸门兜底 1.5 s：close 的 join 一定落在「块还在飞」的窗口里。 */
        armGate(f, 1500);
        check(fw.writeInput(std::vector<float>(kFloats, 0.5f)), "S6 input queued");
        check(spinUntil([&] { return f.engine->inProcess.load(); }, 2000),
              "S6 worker inside process()");
        ::ndk::ScopedAStatus closeSt;
        std::thread closer([&] { closeSt = f.fx.close(); });
        /* 等到 close() 把状态翻成 INIT：此后它放开 mMutex、在 join 里等这一块，
         * 直到闸门放行才会走完。在这里发 open() 才是真正的竞争窗口——早了会
         * 撞上「已打开」分支，测不到 mClosing。 */
        check(spinUntil([&] { return stateOf(f.fx) == State::INIT; }, 2000),
              "S6 close() reached the join window");
        IEffect::OpenEffectReturn racing;
        auto t0 = Clock::now();
        const auto openSt = f.fx.open(makeCommon(), std::nullopt, &racing);
        const long openTook = msSince(t0);
        releaseGate(f);
        closer.join();
        f.engine->holdBlocks = false;
        std::printf("INFO  S6 racing open() returned in %ld ms\n", openTook);
        check(closeSt.isOk(), "S6 close() finished cleanly");
        check(isExc(openSt, EX_ILLEGAL_STATE),
              "S6 open() during close is rejected with EX_ILLEGAL_STATE");
        check(openTook < 1000, "S6 the rejection is immediate, not a wait for close()");
        check(stateOf(f.fx) == State::INIT, "S6 state INIT after the racing pair");
        /* 效果自己那份已经释放，剩下的是假框架在旧事件字上的那一份。 */
        check(EventFlag::liveCount() == 1, "S6 the effect released its EventFlag in close()");
    }
    check(EventFlag::liveCount() == 0, "S6 no EventFlag left alive once both sides let go");
    check(openFx(f.fx, &f.ret).isOk(), "S6 open after close succeeds");
    f.fx.command(CommandId::START);
    check(pumpsOnce(f, 0.5f), "S6 data plane works on the reopened effect");
    check(f.fx.close().isOk(), "S6 final close");
    check(EventFlag::liveCount() == 0, "S6 no EventFlag left alive after close");
    return g_fail;
}

/* S7 [L] 状态队列满（框架不读状态）时工作线程卡在回写上，控制面仍不被挡。 */
static int s7() {
    Fixture f;
    check(openFx(f.fx, &f.ret).isOk(), "S7 open");
    f.fx.command(CommandId::START);
    int windows = 0, blocked = 0;
    {
        Framework fw(f.ret);
        const std::vector<float> in(kFloats, 0.5f);
        /* 先让状态队列积满：投一块但框架不读状态。 */
        check(fw.writeInput(in), "S7 first block queued");
        check(spinUntil([&] { return fw.statusAvailable() == 1; }, 2000),
              "S7 status MQ is full (framework stopped consuming)");
        for (int i = 0; i < 10; ++i) {
            /* 保持闸门兜底 400 ms：工作线程进了回写就停在那里，直到夹具放行。 */
            ::android::hal_test_fmq_hold_writes(400);
            if (!fw.writeInput(in)) {
                check(false, "S7 input queued");
                break;
            }
            if (!spinUntil(
                        [&] { return ::android::hal_test_fmq_write_blocking.load(); }, 2000)) {
                ::android::hal_test_fmq_release_writes();
                check(false, "S7 worker blocked in status writeBlocking");
                break;
            }
            ++windows;
            /* 工作线程卡在状态回写里：控制面调用必须立刻返回。 */
            f.fx.setParameter(pVolume(0.5f, 0.5f));
            bool still = ::android::hal_test_fmq_write_blocking.load();
            (void)stateOf(f.fx);
            still = still && ::android::hal_test_fmq_write_blocking.load();
            if (!still) ++blocked;
            ::android::hal_test_fmq_release_writes();
            /* 等这一轮回写超时结束；输出队列由夹具读空，让下一块还能走到回写点。 */
            spinUntil([&] { return !::android::hal_test_fmq_write_blocking.load(); }, 2000);
            fw.recover();
        }
    }
    std::printf("INFO  S7 windows=%d blocked=%d write timeouts=%ld\n", windows, blocked,
                ::android::hal_test_fmq_write_timeouts.load());
    check(windows == 10 && blocked == 0,
          "S7 setParameter/getState return while the worker is stuck in the status write");
    check(::android::hal_test_fmq_write_timeouts >= 10, "S7 status writes really timed out");
    check(f.fx.close().isOk(), "S7 close with the status MQ still full");
    check(EventFlag::liveCount() == 0, "S7 no EventFlag left alive after close");
    return g_fail;
}

/* S8 压力回归：泵 + 写参数 + 读参数 + 命令风暴并发 1 s。 */
static int s8() {
    Fixture f;
    f.engine->processDelayUs = 200;
    f.engine->resetDelayMs = 1;
    f.engine->slowParamMs = 5;
    check(openFx(f.fx, &f.ret).isOk(), "S8 open");
    f.fx.command(CommandId::START);
    std::atomic<long> sets{0}, gets{0}, cmds{0};
    {
        Framework fw(f.ret);
        std::atomic<bool> stop{false};
        const std::vector<float> in(kFloats, 0.25f);
        std::thread pump([&] {
            std::vector<float> out;
            State s = State::INIT;
            while (!stop.load()) {
                f.fx.getState(&s);
                if (s == State::PROCESSING) {
                    fw.pump(in, &out, 50);
                } else {
                    sleepMs(1);
                }
            }
        });
        std::thread setter([&] {
            std::mt19937 rng(7);
            const int32_t one = 1;
            while (!stop.load()) {
                f.fx.setParameter(pCommon(makeCommon()));
                f.fx.setParameter(pMode(static_cast<int>(rng() % 3) + 1));
                f.fx.setParameter(pVolume(0.1f, 0.9f));
                f.fx.setParameter(pBassBoost(static_cast<int>(rng() % 1001)));
                f.fx.setParameter(pNamedSet("test.slow", &one, 4));
                sets.fetch_add(5);
                sleepMs(1);
            }
        });
        std::thread getter([&] {
            Parameter out;
            while (!stop.load()) {
                f.fx.getParameter(idCommon(Parameter::common), &out);
                f.fx.getParameter(idCommon(Parameter::mode), &out);
                f.fx.getParameter(idCommon(Parameter::volumeStereo), &out);
                f.fx.getParameter(idBassBoost(), &out);
                f.fx.getParameter(idNamedGet("viz.frame", 4), &out);
                gets.fetch_add(5);
                sleepMs(1);
            }
        });
        std::thread commander([&] {
            std::mt19937 rng(99);
            while (!stop.load()) {
                const int roll = static_cast<int>(rng() % 8);
                /* 多数时候 START（保持 PROCESSING 让泵一直有活干），偶尔 STOP/RESET。 */
                if (roll < 2) {
                    f.fx.command(roll == 0 ? CommandId::RESET : CommandId::STOP);
                    f.fx.command(CommandId::START);
                    cmds.fetch_add(2);
                } else {
                    f.fx.command(CommandId::START);
                    cmds.fetch_add(1);
                }
                sleepMs(1);
            }
        });
        sleepMs(1000);
        stop = true;
        pump.join();
        setter.join();
        getter.join();
        commander.join();
    }
    std::printf("INFO  S8 sets=%ld gets=%ld cmds=%ld blocks=%ld resets=%ld\n", sets.load(),
                gets.load(), cmds.load(), f.engine->processCalls.load(),
                f.engine->resetCalls.load());
    check(sets > 20 && gets > 20 && cmds > 20 && f.engine->processCalls > 20,
          "S8 all four stressors actually ran");
    check(!f.engine->violation.load(),
          "S8 engine saw no process()/reset() overlap and no re-entrant process()");
    f.fx.command(CommandId::STOP);
    const auto t0 = Clock::now();
    const bool closed = f.fx.close().isOk();
    check(closed && msSince(t0) < 2000, "S8 close after the storm returned promptly");
    check(stateOf(f.fx) == State::INIT, "S8 state INIT after close");
    check(EventFlag::liveCount() == 0, "S8 no EventFlag left alive after close");
    return g_fail;
}

/* S9（P1 §4.2 契约变更）：引擎拒绝不再是 open 的失败理由——会话降级为
 * PASS_THROUGH 并原声直通；整段回收只对"数据面物理不可解释"与资源分配失败
 * 负责（处理会话里初始 specific 被拒仍然失败并回收，G3-7 保持）。 */
static int s9() {
    Fixture f;
    f.engine->rejectOpen = true;
    check(openFx(f.fx, &f.ret).isOk(), "S9 engine reject -> open still succeeds (fail-open)");
    check(stateOf(f.fx) == State::IDLE, "S9 state IDLE after the degraded open");
    check(!f.engine->isOpen.load(), "S9 engine left closed by the degraded session");
    check(EventFlag::liveCount() == 1, "S9 degraded session keeps its EventFlag");
    check(f.fx.command(CommandId::START).isOk(), "S9 degraded session starts");
    {
        const long before = f.engine->processCalls.load();
        check(pumpsOnce(f, 0.5f), "S9 degraded session passes audio through unchanged");
        check(f.engine->processCalls.load() == before,
              "S9 engine process() never called for a pass-through block");
    }
    check(f.fx.close().isOk(), "S9 close after the degraded session");
    check(EventFlag::liveCount() == 0, "S9 no EventFlag left after close");

    /* 处理会话（引擎可用）里初始 specific 被拒 → 仍然失败且整段回收。 */
    f.engine->rejectOpen = false;
    Parameter::Specific unsupported;
    unsupported.set<Parameter::Specific::visualizer>(hal_test_types::Unused<14>{});
    check(isExc(f.fx.open(makeCommon(), unsupported, &f.ret), EX_ILLEGAL_ARGUMENT),
          "S9 unsupported initial param still fails a processing session");
    check(stateOf(f.fx) == State::INIT, "S9 state INIT after the failed open");
    check(EventFlag::liveCount() == 0, "S9 resources released after the failed open");
    check(!f.engine->isOpen.load(), "S9 engine closed by the failed open");

    check(openFx(f.fx, &f.ret).isOk() && f.fx.command(CommandId::START).isOk(), "S9 open works afterwards");
    check(pumpsOnce(f, 0.5f), "S9 data plane works on the reopened effect");
    check(f.fx.close().isOk(), "S9 final close");
    check(EventFlag::liveCount() == 0, "S9 no EventFlag left alive after close");
    return g_fail;
}

/* S10（P1 §4.2/§4.6/§4.8）：open 分流、直通数据面、模式重钉、session.state。
 *   ① 1ch 同宽（引擎无该几何）→ PASS_THROUGH，open 成功且整块原声回写
 *   ② 采样率越界 → PASS_THROUGH，不交给引擎
 *   ③ 引擎 open 失败 → degraded + 直通，MQ 不回收
 *   ④ 处理会话：channels.mode 块内重钉一次、channels.count 同宽 no-op+ok /
 *      异宽拒并记 mismatch、session.state 字段与容量守卫 */
static int s10() {
    SessionStateFrame st{};

    /* ① 1ch：数据面同宽可直通，引擎没有 1 声道几何。 */
    {
        Fixture f;
        IEffect::OpenEffectReturn ret;
        const long engineOpens = f.engine->openCalls.load();
        check(f.fx.open(makeCommonEx(1), std::nullopt, &ret).isOk(),
              "S10 [1] 1ch open succeeds as a PASS_THROUGH session");
        check(f.engine->openCalls.load() == engineOpens, "S10 [1] engine open() never called");
        check(f.fx.command(CommandId::START).isOk(), "S10 [1] pass-through session starts");
        {
            Framework fw(ret);
            std::vector<float> in(64, 0.375f), out;
            check(fw.valid() && fw.pump(in, &out) && out[0] == 0.375f && out[63] == 0.375f,
                  "S10 [1] block written back unchanged (consumed==produced==64)");
        }
        check(readSessionState(f.fx, &st), "S10 [1] session.state readable");
        check(st.state == SessionStateCode::kPassThrough &&
                  st.reason == SessionReasonCode::kUnsupportedWidth && st.rate == kSampleRate &&
                  st.channels == 1 && st.pinnedGeneration == 0,
              "S10 [1] telemetry: pass_through / unsupported_width / 1ch / no generation");
        check(f.fx.close().isOk() && EventFlag::liveCount() == 0, "S10 [1] closes cleanly");
    }

    /* ② 采样率越界：同样直通，不建引擎也不拒绝会话。 */
    {
        Fixture f;
        IEffect::OpenEffectReturn ret;
        const long engineOpens = f.engine->openCalls.load();
        check(f.fx.open(makeCommonEx(2, 4000), std::nullopt, &ret).isOk(),
              "S10 [2] rate 4000 open succeeds as a PASS_THROUGH session");
        check(f.engine->openCalls.load() == engineOpens, "S10 [2] engine open() never called");
        check(readSessionState(f.fx, &st) && st.state == SessionStateCode::kPassThrough &&
                  st.reason == SessionReasonCode::kRateOutOfRange && st.rate == 4000,
              "S10 [2] telemetry: pass_through / rate_out_of_range / rate 4000");
        check(f.fx.close().isOk(), "S10 [2] closes cleanly");
    }

    /* ③ 引擎失败（含 OOM）：degraded，MQ/EventFlag 照常可用。 */
    {
        Fixture f;
        IEffect::OpenEffectReturn ret;
        f.engine->rejectOpen = true;
        check(f.fx.open(makeCommonEx(6), std::nullopt, &ret).isOk(),
              "S10 [3] engine reject open succeeds (degraded session)");
        f.engine->rejectOpen = false;
        check(readSessionState(f.fx, &st) && st.state == SessionStateCode::kDegraded &&
                  st.reason == SessionReasonCode::kEngineReject && st.channels == 6,
              "S10 [3] telemetry: degraded / engine_reject / 6ch");
        check(f.fx.command(CommandId::START).isOk(), "S10 [3] degraded session starts");
        {
            Framework fw(ret);
            const long calls = f.engine->processCalls.load();
            std::vector<float> in(6 * 32, 0.5f), out;
            check(fw.valid() && fw.pump(in, &out) && out[0] == 0.5f && out[6 * 32 - 1] == 0.5f,
                  "S10 [3] 6ch block passes through unchanged");
            check(f.engine->processCalls.load() == calls,
                  "S10 [3] engine process() never called in the degraded session");
        }
        check(f.fx.close().isOk() && EventFlag::liveCount() == 0, "S10 [3] closes cleanly");
    }

    /* ④ 6ch 处理会话：模式重钉 / 宽度恒拒 / 遥测。 */
    {
        Fixture g;
        IEffect::OpenEffectReturn ret;
        check(g.fx.open(makeCommonEx(6), std::nullopt, &ret).isOk(), "S10 [4] 6ch open accepted");
        check(g.engine->isOpen.load() && g.engine->openChannels.load() == 6 &&
                  g.engine->openRate.load() == kSampleRate,
              "S10 [4] engine opened at 6ch/48k");
        check(readSessionState(g.fx, &st) && st.state == SessionStateCode::kProcessing &&
                  st.reason == SessionReasonCode::kNone && st.channels == 6 && st.mode == 0 &&
                  st.pinnedGeneration != 0,
              "S10 [4] telemetry: processing / 6ch / mode 0 / generation set");

        int32_t mode1 = 1, mode2 = 2, count8 = 8;
        check(g.fx.setParameter(pNamedSet("channels.mode", &mode1, 4)).isOk(),
              "S10 [4] channels.mode=1 accepted in-session");
        check(g.engine->geometryModeCalls.load() == 1 && g.engine->pinnedMode.load() == 1,
              "S10 [4] engine geometry re-pinned exactly once");
        check(g.engine->resetCalls.load() == 0, "S10 [4] mode switch does not rebuild the engine");
        check(readSessionState(g.fx, &st) && st.mode == 1 &&
                  st.state == SessionStateCode::kProcessing,
              "S10 [4] telemetry follows the mode");
        {
            /* 会话回放会带一条与 open 宽度相同的 channels.count：计划书 §4.6 口径是
             * 「同宽 no-op + ok」。它不是降级：遥测保持 none，也不得惊动几何代
             * （引擎的 pin 调用与 pinnedGeneration 都不许动）。 */
            int32_t sameWidth = 6;
            const auto genBefore = st.pinnedGeneration;
            const long modeCallsBefore = g.engine->geometryModeCalls.load();
            check(g.fx.setParameter(pNamedSet("channels.count", &sameWidth, 4)).isOk(),
                  "S10 [4] same-width channels.count accepted as a no-op");
            check(readSessionState(g.fx, &st) && st.reason == SessionReasonCode::kNone &&
                      st.state == SessionStateCode::kProcessing,
                  "S10 [4] same-width no-op keeps the reason clean (none)");
            check(st.pinnedGeneration == genBefore &&
                      g.engine->geometryModeCalls.load() == modeCallsBefore,
                  "S10 [4] same-width no-op publishes no new geometry generation");
        }
        check(isExc(g.fx.setParameter(pNamedSet("channels.count", &count8, 4)), EX_ILLEGAL_ARGUMENT),
              "S10 [4] channels.count=8 rejected (width pinned by open)");
        check(readSessionState(g.fx, &st) && st.reason == SessionReasonCode::kGeometryMismatch &&
                  st.state == SessionStateCode::kProcessing,
              "S10 [4] count rejection records geometry_mismatch, session stays processing");
        check(isExc(g.fx.setParameter(pNamedSet("channels.mode", &mode2, 4)), EX_ILLEGAL_ARGUMENT),
              "S10 [4] channels.mode=2 rejected");
        check(g.engine->pinnedMode.load() == 1, "S10 [4] rejected mode keeps the applied one");
        {
            int16_t shortPayload = 1;
            check(isExc(g.fx.setParameter(pNamedSet("channels.mode", &shortPayload, 2)),
                        EX_ILLEGAL_ARGUMENT),
                  "S10 [4] non-int32 geometry payload rejected");
        }
        {
            Parameter p;
            check(!g.fx.getParameter(idNamedGet(kSessionStateParam, 39), &p).isOk(),
                  "S10 [4] session.state refuses a buffer shorter than the ABI");
        }
        check(g.fx.command(CommandId::START).isOk(), "S10 [4] 6ch session starts");
        {
            Framework fw(ret);
            const long calls = g.engine->processCalls.load();
            std::vector<float> in(6 * 32, 0.25f), out;
            check(fw.valid() && fw.pump(in, &out),
                  "S10 [4] 6ch processing still pumps after the rejected geometry requests");
            check(g.engine->processCalls.load() > calls,
                  "S10 [4] rejected geometry did not turn processing off");
        }
        check(g.fx.close().isOk() && EventFlag::liveCount() == 0, "S10 [4] closes cleanly");
    }
    return g_fail;
}

/* S11（P2 §4.4）：换率必须"立刻旁通 + 后台重建"，绝不在 binder 线程上 create/
 * destroy，也绝不用旧率实例继续处理新率样本（错率＝变调）。
 *   ① common 换率 → 立即返回 ok、进入旁通、session.state=rebuilding
 *   ② 重建完成后：处理率变新、旁通清除、影子重放条数如实上报
 *   ③ 注入 create 失败 → 保持旁通 + degraded + 60 s 内不重试
 *   ④ close 落在重建窗口里 → 线程 join、无崩溃/泄漏 */
static int s11() {
    SessionStateFrame st{};

    /* ① + ②：检测 → 旁通 → 重建 → 恢复处理。 */
    {
        Fixture f;
        check(openFx(f.fx, &f.ret).isOk(), "S11 [1] open(2ch/48k) ok");
        check(f.engine->openCalls.load() == 1 && f.engine->openRate.load() == kSampleRate,
              "S11 [1] engine opened at 48k");
        /* 假引擎把 strengthPm 映射成线性增益（S1 口径）：200 -> 0.75。
         * 用增益差异区分"引擎处理过"与"整块原样旁通"。 */
        check(f.fx.setParameter(pBassBoost(200)).isOk(), "S11 [1] engine gain armed (0.75)");
        f.fx.command(CommandId::START);
        check(pumpsExpect(f, 0.25f, 0.1875f), "S11 [1] first block processed by the engine");

        /* 换率请求：必须立即返回（重建不在 binder 线程），并立刻旁通。 */
        f.engine->replayFailed = 1; /* 让 replay_failed 的接线可见（W15 用真引擎验 N==M） */
        const auto t0 = Clock::now();
        const auto rateSt = f.fx.setParameter(pCommon(makeCommonEx(2, 96000)));
        const long took = msSince(t0);
        check(rateSt.isOk(), "S11 [1] setParameter(common sr=96000) returns ok");
        check(took < 100, "S11 [1] the call returns immediately (rebuild is deferred)");
        check(readSessionState(f.fx, &st) && st.state == SessionStateCode::kRebuilding,
              "S11 [1] telemetry: session.state = rebuilding");
        check(st.rate == kSampleRate,
              "S11 [1] telemetry still reports the processing rate (48k), not the requested one");
        {
            /* 重建线程先"等一个块"让音频进入旁通，再拿块锁重建。这一块必须原样
             * 回写且不碰引擎——这就是"不许用旧率引擎处理新率样本"的数据面证据。 */
            const long calls = f.engine->processCalls.load();
            check(pumpsExpect(f, 0.25f, 0.25f), "S11 [1] block bypassed: output == input");
            check(f.engine->processCalls.load() == calls,
                  "S11 [1] engine process() not called during the bypass");
        }
        check(spinUntil([&] { return f.engine->reconfigureCalls.load() == 1; }, 3000),
              "S11 [2] the rebuild thread ran reconfigure() once");
        SessionStateFrame done{};
        check(spinUntil([&] { return readSessionState(f.fx, &done) &&
                                      done.state == SessionStateCode::kDegraded &&
                                      done.reason == SessionReasonCode::kReplayFailed; }, 3000),
              "S11 [2] rebuild completes as degraded(replay_failed) (AND-17)");
        check(done.rate == 96000, "S11 [2] telemetry reports the new processing rate");
        check(f.engine->openRate.load() == 96000, "S11 [2] the engine was rebuilt at 96k");
        check(done.replayFailed == 1 && f.engine->replayReplayedCount() == 1 &&
                  f.engine->replayTotalCount() == 2,
              "S11 [2] replay_failed is plumbed from the engine (1 of 2 failed)");
        check(f.engine->reconfigureCalls.load() == 1, "S11 [2] exactly one rebuild, no storm");
        {
            const long calls = f.engine->processCalls.load();
            check(pumpsExpect(f, 0.25f, 0.1875f),
                  "S11 [2] processing resumes on the new rate instance");
            check(f.engine->processCalls.load() == calls + 1, "S11 [2] engine used again");
        }
        {
            int32_t count8 = 8;
            check(isExc(f.fx.setParameter(pNamedSet("channels.count", &count8, 4)),
                        EX_ILLEGAL_ARGUMENT),
                  "S11 [2] geometry mismatch still rejected in replay-degraded state");
            SessionStateFrame afterMismatch{};
            check(readSessionState(f.fx, &afterMismatch) &&
                      afterMismatch.state == SessionStateCode::kDegraded &&
                      afterMismatch.reason == SessionReasonCode::kReplayFailed,
                  "S11 [2] geometry mismatch does not hide replay_failed");
        }
        check(f.fx.close().isOk(), "S11 [2] close after the rebuild");
        check(EventFlag::liveCount() == 0, "S11 [2] no EventFlag left alive after close");
    }

    /* ③ 重建失败：保持旁通 + degraded，60 s 内不重试（绝不回旧率引擎）。 */
    {
        Fixture f;
        check(openFx(f.fx, &f.ret).isOk(), "S11 [3] open");
        f.fx.command(CommandId::START);
        check(f.fx.setParameter(pBassBoost(200)).isOk(), "S11 [3] engine gain armed");
        f.engine->rejectReconfigure = true;
        check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk(),
              "S11 [3] the rate change is still accepted (fail-open)");
        SessionStateFrame d{};
        check(spinUntil([&] { return readSessionState(f.fx, &d) &&
                                      d.state == SessionStateCode::kDegraded; }, 3000),
              "S11 [3] failed rebuild reports degraded");
        check(d.reason == SessionReasonCode::kEngineReject && d.rate == kSampleRate,
              "S11 [3] degraded / engine_reject, processing rate still 48k");
        {
            const long calls = f.engine->processCalls.load();
            check(pumpsExpect(f, 0.25f, 0.25f),
                  "S11 [3] audio stays bypassed (unchanged), never on the old-rate engine");
            check(f.engine->processCalls.load() == calls,
                  "S11 [3] old-rate instance never processes the new-rate samples");
        }
        {
            const long rebuilds = f.engine->reconfigureCalls.load();
            check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk(),
                  "S11 [3] the same rate is re-sent (framework retry)");
            sleepMs(150);
            check(f.engine->reconfigureCalls.load() == rebuilds,
                  "S11 [3] no retry inside the 60 s back-off window");
            check(readSessionState(f.fx, &d) && d.state == SessionStateCode::kDegraded,
                  "S11 [3] still degraded after the resent request");
        }
        check(f.fx.close().isOk(), "S11 [3] closes cleanly");
        check(EventFlag::liveCount() == 0, "S11 [3] no EventFlag left alive after close");
    }

    /* ④ close 落在重建窗口里：必须先 join 重建线程，再回收资源。 */
    {
        Fixture f;
        check(openFx(f.fx, &f.ret).isOk(), "S11 [4] open");
        f.fx.command(CommandId::START);
        f.engine->reconfigureDelayMs = 300;
        check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk(),
              "S11 [4] rate change accepted");
        check(spinUntil([&] { return f.engine->inReconfigure.load(); }, 3000),
              "S11 [4] the rebuild thread is inside reconfigure()");
        const auto t0 = Clock::now();
        const auto closeSt = f.fx.close();
        const long took = msSince(t0);
        std::printf("INFO  S11 close during a rebuild returned in %ld ms\n", took);
        check(closeSt.isOk(), "S11 [4] close() returns ok while a rebuild is in flight");
        check(took < 3000, "S11 [4] close() waited for the rebuild thread instead of racing it");
        check(stateOf(f.fx) == State::INIT, "S11 [4] state INIT after close");
        check(EventFlag::liveCount() == 0, "S11 [4] no EventFlag left alive after close");
        check(!f.engine->isOpen.load(), "S11 [4] engine closed together with the effect");
        check(openFx(f.fx, &f.ret).isOk(), "S11 [4] reopen after a rebuild-interrupted close");
        f.fx.command(CommandId::START);
        check(pumpsOnce(f, 0.5f), "S11 [4] data plane works on the reopened effect");
        check(f.fx.close().isOk(), "S11 [4] final close");
        check(EventFlag::liveCount() == 0, "S11 [4] no EventFlag left alive after the final close");
    }
    return g_fail;
}

/* 在 3 s 内完成 open，否则判红并立即退出：binder 线程挂死（R1 的症状）既不能
 * join，也不该拖满 25 s 的场景看门狗。 */
static ::ndk::ScopedAStatus openOrDie(AidlEffectBase& fx, const Parameter::Common& c,
                                      const Parameter::Specific& sp,
                                      IEffect::OpenEffectReturn* ret, const char* what) {
    std::atomic<bool> done{false};
    ::ndk::ScopedAStatus st;
    std::thread t([&] {
        st = fx.open(c, sp, ret);
        done = true;
    });
    if (!spinUntil([&] { return done.load(); }, 3000)) {
        std::printf("FAIL  %s: open() did not return within 3 s (self-deadlock)\n", what);
        std::fflush(stdout);
        std::_Exit(1);
    }
    t.join();
    return st;
}

static Parameter::Specific namedSpecific(const char* name, int32_t v) {
    return pNamedSet(name, &v, sizeof(v)).get<Parameter::specific>();
}

/* S12（2026-12-06 全库审查 R1）：open() 带初始几何参数。
 *   ① 初始 specific = channels.mode=1：open 必须返回（修复前同线程二次加锁、永久挂死）
 *   ② 模式重钉一次生效、遥测跟上；同宽 channels.count 同样放行
 *   ③ 异宽 channels.count：open 失败且整段回收
 *   ④ open 放锁下发初始参数的窗口里：并发 open() 被拒、引擎不双开；并发 close()
 *      不破坏会话（之后换率重建照常能起来） */
static int s12() {
    {
        Fixture f;
        const auto st = openOrDie(f.fx, makeCommonEx(6), namedSpecific("channels.mode", 1),
                                  &f.ret, "S12 [1]");
        check(st.isOk(), "S12 [1] open with an initial channels.mode returns ok (no self-deadlock)");
        check(stateOf(f.fx) == State::IDLE, "S12 [1] state IDLE after the open");
        check(f.engine->geometryModeCalls.load() == 1 && f.engine->pinnedMode.load() == 1,
              "S12 [2] the initial mode is pinned exactly once");
        SessionStateFrame ss{};
        check(readSessionState(f.fx, &ss) && ss.state == SessionStateCode::kProcessing &&
                  ss.channels == 6 && ss.mode == 1,
              "S12 [2] telemetry: processing / 6ch / mode 1");
        check(f.fx.command(CommandId::START).isOk(), "S12 [2] session starts");
        {
            Framework fw(f.ret);
            std::vector<float> in(6 * 32, 0.5f), out;
            check(fw.valid() && fw.pump(in, &out), "S12 [2] 6ch data plane works");
        }
        check(f.fx.close().isOk() && EventFlag::liveCount() == 0, "S12 [2] closes cleanly");
    }
    {
        Fixture f;
        const auto st = openOrDie(f.fx, makeCommonEx(6), namedSpecific("channels.count", 6),
                                  &f.ret, "S12 [2]");
        check(st.isOk(), "S12 [2] same-width initial channels.count accepted as a no-op");
        check(f.fx.close().isOk(), "S12 [2] closes cleanly");
    }
    {
        Fixture f;
        const auto st = openOrDie(f.fx, makeCommonEx(6), namedSpecific("channels.count", 8),
                                  &f.ret, "S12 [3]");
        check(isExc(st, EX_ILLEGAL_ARGUMENT), "S12 [3] mismatched initial channels.count fails the open");
        check(stateOf(f.fx) == State::INIT && EventFlag::liveCount() == 0 &&
                  !f.engine->isOpen.load(),
              "S12 [3] the failed open released the MQs, EventFlag and engine");
        check(openFx(f.fx, &f.ret).isOk() && f.fx.close().isOk(),
              "S12 [3] the effect opens again afterwards");
    }
    {
        /* 慢命名参数把 open 的放锁窗口撑开 300 ms。 */
        Fixture f;
        f.engine->slowParamMs = 300;
        const auto spec = namedSpecific("test.slow", 1);
        ::ndk::ScopedAStatus first = ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
        std::thread opener([&] { first = f.fx.open(makeCommon(), spec, &f.ret); });
        check(spinUntil([&] { return f.engine->inSlowParam.load(); }, 3000),
              "S12 [4] the first open is applying its initial params");
        IEffect::OpenEffectReturn ret2;
        check(isExc(f.fx.open(makeCommon(), std::nullopt, &ret2), EX_ILLEGAL_STATE),
              "S12 [4] a concurrent open inside the window is rejected");
        check(f.engine->openCalls.load() == 1, "S12 [4] the engine was opened exactly once");
        check(isExc(f.fx.close(), EX_ILLEGAL_STATE),
              "S12 [4] a concurrent close inside the window finds no session");
        opener.join();
        check(first.isOk(), "S12 [4] the first open completes ok");
        f.fx.command(CommandId::START);
        check(pumpsOnce(f, 0.5f), "S12 [4] data plane works");
        check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk(),
              "S12 [4] rate change accepted");
        SessionStateFrame d{};
        check(spinUntil([&] { return readSessionState(f.fx, &d) &&
                                      d.state == SessionStateCode::kProcessing &&
                                      d.rate == 96000; }, 3000),
              "S12 [4] the rate rebuild still runs after the concurrent close");
        check(f.fx.close().isOk() && EventFlag::liveCount() == 0, "S12 [4] closes cleanly");
    }
    return g_fail;
}

/* S13（2026-12-06 全库审查 R3）：重建在途时又来换率，旧一轮的结果不得发布。
 *   ① 48k → 96k（在途）→ 192k：96k 建好后保持旁通，最终按 192k 处理
 *   ② 48k → 96k（在途）→ 48k：请求回打开率不能被当成"没变"，最终回到 48k
 * 一条线程每 1 ms 读一次 session.state：修复前旧一轮会发布 processing @ 96k，并
 * 一直持续到下一轮重建结束（约 300 ms），轮询必然撞上。 */
static int s13() {
    const struct {
        int32_t second;
        const char* tag;
    } cases[] = {{192000, "S13 [1]"}, {kSampleRate, "S13 [2]"}};
    for (const auto& c : cases) {
        auto what = [&](const char* s) { return std::string(c.tag) + " " + s; };
        Fixture f;
        check(openFx(f.fx, &f.ret).isOk(), what("open(2ch/48k)").c_str());
        check(f.fx.setParameter(pBassBoost(200)).isOk(), what("engine gain armed (0.75)").c_str());
        f.fx.command(CommandId::START);
        f.engine->reconfigureDelayMs = 300;
        std::atomic<bool> stop{false}, sawStale{false};
        std::thread watcher([&] {
            SessionStateFrame s{};
            while (!stop.load()) {
                if (readSessionState(f.fx, &s) && s.state == SessionStateCode::kProcessing &&
                    s.rate == 96000) {
                    sawStale = true;
                }
                sleepMs(1);
            }
        });
        check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk(),
              what("96k requested").c_str());
        check(spinUntil([&] { return f.engine->inReconfigure.load(); }, 3000),
              what("the 96k rebuild is in flight").c_str());
        check(f.fx.setParameter(pCommon(makeCommonEx(2, c.second))).isOk(),
              what("the next rate is requested while 96k is in flight").c_str());
        check(spinUntil([&] { return f.engine->reconfigureCalls.load() >= 2 &&
                                     !f.engine->inReconfigure.load(); }, 5000),
              what("a second rebuild ran for the latest target").c_str());
        SessionStateFrame done{};
        check(spinUntil([&] { return readSessionState(f.fx, &done) &&
                                     done.state == SessionStateCode::kProcessing; }, 3000),
              what("the session is processing again").c_str());
        stop = true;
        watcher.join();
        check(!sawStale.load(), what("the stale 96k rebuild was never published").c_str());
        check(done.rate == c.second && f.engine->openRate.load() == c.second,
              what("telemetry and engine both sit at the latest target rate").c_str());
        check(pumpsExpect(f, 0.25f, 0.1875f), what("the engine processes again").c_str());
        check(f.fx.close().isOk() && EventFlag::liveCount() == 0, what("closes cleanly").c_str());
    }
    return g_fail;
}

/* S14（N5）：失败退避不是永久旁通。测试构建把 60s 覆盖为 2s；失败后在窗口
 * 内把目标从 96k 改成 192k，到期必须用“最新目标”自动重试。另在窗口内重发
 * 同一目标，验证不会重置失败时刻、也不会忙循环。 */
static int s14() {
    Fixture f;
    check(openFx(f.fx, &f.ret).isOk(), "S14 open");
    f.fx.command(CommandId::START);
    f.engine->rejectReconfigure = true;
    check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk(),
          "S14 first rate target accepted");
    SessionStateFrame d{};
    check(spinUntil([&] { return readSessionState(f.fx, &d) &&
                                      d.state == SessionStateCode::kDegraded; }, 3000),
          "S14 initial rebuild failed and entered degraded backoff");
    const long afterFailure = f.engine->reconfigureCalls.load();
    sleepMs(150);
    check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk() &&
              f.fx.setParameter(pCommon(makeCommonEx(2, 192000))).isOk(),
          "S14 same-rate retry and then a newer 192k target during backoff accepted");
    sleepMs(600);
    check(f.engine->reconfigureCalls.load() == afterFailure,
          "S14 explicit requests inside the window do not immediately rebuild");
    f.engine->rejectReconfigure = false;
    check(spinUntil([&] { return f.engine->reconfigureCalls.load() >= afterFailure + 1; }, 6000),
          "S14 the existing rebuild thread wakes at the backoff deadline");
    SessionStateFrame done{};
    check(spinUntil([&] { return readSessionState(f.fx, &done) &&
                                      done.state == SessionStateCode::kProcessing &&
                                      done.rate == 192000; }, 5000),
          "S14 deadline retry uses the latest pending 192k target, not stale 96k");
    check(f.engine->openRate.load() == 192000, "S14 engine actually rebuilt at 192k");
    sleepMs(300);
    check(f.engine->reconfigureCalls.load() == afterFailure + 1,
          "S14 success does not spin or schedule another immediate rebuild");
    check(pumpsExpect(f, 0.25f, 0.25f), "S14 data plane remains valid after recovery");
    check(f.fx.close().isOk() && EventFlag::liveCount() == 0, "S14 closes cleanly");
    return g_fail;
}

/* S15（N4）：两个 close 并发落在同一重建线程上，不能双重 join；首个调用者
 * 完成 join 后另一个安全返回，随后 open 能复用已回收的 std::thread 对象。 */
static int s15() {
    for (int round = 0; round < 5; ++round) {
        Fixture f;
        check(openFx(f.fx, &f.ret).isOk(), "S15 open before concurrent close");
        f.engine->reconfigureDelayMs = 100;
        check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk(),
              "S15 rebuild queued");
        check(spinUntil([&] { return f.engine->inReconfigure.load(); }, 3000),
              "S15 rebuild in flight");
        ::ndk::ScopedAStatus c1, c2;
        std::thread t1([&] { c1 = f.fx.close(); });
        std::thread t2([&] { c2 = f.fx.close(); });
        t1.join();
        t2.join();
        /* 先翻到 INIT 的 close 负责回收；后到者走既有 wasInit 分支并返回
         * EX_ILLEGAL_STATE，但也必须安全完成残留线程 join。 */
        check((c1.isOk() || isExc(c1, EX_ILLEGAL_STATE)) &&
                  (c2.isOk() || isExc(c2, EX_ILLEGAL_STATE)),
              "S15 both concurrent close() calls return without double-join abort");
        check(!f.engine->isOpen.load(), "S15 engine closed after joins");
        check(openFx(f.fx, &f.ret).isOk(), "S15 open recreates the rebuild thread after join");
        f.engine->reconfigureDelayMs = 0;
        check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk(),
              "S15 reopened session can queue another rebuild");
        SessionStateFrame reopened{};
        check(spinUntil([&] { return readSessionState(f.fx, &reopened) &&
                                          reopened.state == SessionStateCode::kProcessing; },
                        3000),
              "S15 rebuilt thread processes the reopened session target");
        check(f.fx.close().isOk(), "S15 final close joins the recreated thread");
    }
    check(EventFlag::liveCount() == 0, "S15 no EventFlag leaks across rounds");
    return g_fail;
}

/* S16（N3）：RESET 的 replay_failed 在数据锁内快照；若发布前已有更新的重配，
 * 旧值不得覆盖新结果。这里用引擎 getter 的一次性返回值区分旧 RESET 与后续
 * 重配，并用并发 RESET 制造真实的代际交错。 */
static int s16() {
    Fixture f;
    check(openFx(f.fx, &f.ret).isOk(), "S16 open");
    f.engine->replayFailed = 3;
    f.engine->nextReplayFailed = 7; /* 下一次 getter 属于首个 RESET。 */
    check(f.fx.command(CommandId::RESET).isOk(), "S16 first RESET with forced old count");
    SessionStateFrame st{};
    check(readSessionState(f.fx, &st) && st.replayFailed == 7 &&
              st.state == SessionStateCode::kDegraded &&
              st.reason == SessionReasonCode::kReplayFailed,
          "S16 a current RESET publishes its own count as degraded(replay_failed)");

    /* 确定性交错：RESET 在数据锁内取到旧值 7 后被挡在 getter 返回处；测试
     * 持有 HAL mMutex，确保它还没发布。放行并等 RESET 结束后，再执行一次
     * 当前 RESET（新值 1），最后启动一个迟到发布窗口。为直接验证“旧 RESET
     * 不能覆盖新重配”，再用第二个被挡住的旧 RESET，在它发布前完成换率。 */
    f.engine->replayFailed = 1;
    f.engine->replayFailedForNextRead = 7;
    f.engine->replayReadGate = false;
    f.engine->replayReadEntered = false;
    std::thread staleReset([&] { f.fx.command(CommandId::RESET); });
    check(spinUntil([&] { return f.engine->replayReadEntered.load(); }, 3000),
          "S16 stale RESET reached its gated replay-failed snapshot");
    f.engine->rejectReconfigure = false;
    check(f.fx.setParameter(pCommon(makeCommonEx(2, 96000))).isOk(),
          "S16 newer rate rebuild requested while old RESET is paused");
    /* 重建线程需要 mDataMutex，而旧 RESET 仍在数据锁内的 getter 中；放行后
     * 它先完成 drain，再由重建取得数据锁并推进 mRebuildGeneration。 */
    f.engine->replayReadGate = true;
    staleReset.join();
    SessionStateFrame rebuilt{};
    check(spinUntil([&] { return readSessionState(f.fx, &rebuilt) &&
                                      rebuilt.state == SessionStateCode::kDegraded &&
                                      rebuilt.reason == SessionReasonCode::kReplayFailed &&
                                      rebuilt.rate == 96000; }, 5000),
          "S16 newer rebuild publishes degraded(replay_failed) after the stale RESET");
    check(rebuilt.replayFailed == 1,
          "S16 stale RESET did not overwrite the newer rebuild replay count");

    /* AND-17：重放恢复完整后，RESET 必须把 degraded(replay_failed) 收回 processing/none。 */
    f.engine->replayFailed = 0;
    check(f.fx.command(CommandId::RESET).isOk(), "S16 RESET with full replay");
    SessionStateFrame recovered{};
    check(readSessionState(f.fx, &recovered) &&
              recovered.state == SessionStateCode::kProcessing &&
              recovered.reason == SessionReasonCode::kNone &&
              recovered.replayFailed == 0,
          "S16 full replay restores processing/none");

    check(f.fx.close().isOk(), "S16 close after stale-reset/rebuild race");
    check(openFx(f.fx, &f.ret).isOk(), "S16 reopen");
    check(readSessionState(f.fx, &st) && st.replayFailed == 0,
          "S16 new session starts with replay_failed=0");
    check(f.fx.close().isOk() && EventFlag::liveCount() == 0, "S16 final close");
    return g_fail;
}

int main(int argc, char** argv) {
    std::setvbuf(stdout, nullptr, _IONBF, 0);
    const std::string name = argc > 1 ? argv[1] : "";
    const struct {
        const char* name;
        int (*fn)();
    } table[] = {
            {"data_plane", s1},
            {"control_free_during_process", s2},
            {"audio_during_slow_param", s3},
            {"reset_excludes_process", s4},
            {"close_liveness", s5},
            {"open_during_close", s6},
            {"status_stall_control_free", s7},
            {"mixed_stress", s8},
            {"open_failure_cleanup", s9},
            {"fail_open_contract", s10},
            {"rate_change_rebuild", s11},
            {"open_initial_geometry", s12},
            {"rate_change_superseded", s13},
            {"rate_backoff_retry", s14},
            {"concurrent_close_join", s15},
            {"reset_generation", s16},
    };
    for (const auto& entry : table) {
        if (name != entry.name) continue;
        g_fail = 0;
        g_overlapViolation = false;
        int fails = entry.fn();
        if (g_overlapViolation.load()) {
            std::printf("FAIL  %s process overlapped reconfigure/close/reset\n",
                        entry.name);
            ++fails;
        }
        std::printf("SCENARIO %s fails=%d\n", entry.name, fails);
        return fails == 0 ? 0 : 1;
    }
    std::printf("unknown scenario '%s'\n", name.c_str());
    return 2;
}
'''


def find_compiler(host):
    names = ("g++",) if host == "windows" else ("g++", "clang++", "c++")
    for name in names:
        path = shutil.which(name)
        if path:
            return path
    return None


def write_bytes(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as handle:
        handle.write(data)


def write_text(path, text):
    write_bytes(path, text.encode("utf-8"))


def compile_variant(compiler, workdir, tag, source, extra_includes=(), extra_flags=(),
                    backoff_seconds=None):
    host = current_platform()
    exe = os.path.join(workdir, "lock_model_%s%s" % (tag, ".exe" if host == "windows" else ""))
    cmd = [compiler, "-std=c++17", "-O1", "-g", "-Wall", "-Werror", "-pthread"]
    cmd += list(extra_flags)
    if backoff_seconds is not None:
        cmd.append("-DAURADSP_RATE_REBUILD_BACKOFF_SECONDS=%d" % backoff_seconds)
    for inc in extra_includes:
        cmd += ["-I", inc]
    cmd += ["-I", os.path.join(workdir, "shim"), "-I", HAL_INCLUDE,
            os.path.join(workdir, "driver.cpp"), source, "-o", exe]
    result = subprocess.run(cmd, cwd=workdir, capture_output=True, timeout=COMPILE_SECONDS,
                            check=False)
    return exe, result


def run_scenario(exe, name, wrapper=()):
    """返回 (退出码, 输出)；被看门狗杀掉时退出码为 None。"""
    try:
        result = subprocess.run(list(wrapper) + [exe, name], cwd=os.path.dirname(exe),
                                capture_output=True, timeout=SCENARIO_SECONDS, check=False)
    except subprocess.TimeoutExpired:
        return None, ""
    return result.returncode, (result.stdout + result.stderr).decode("utf-8", "replace")


def extract_pre_fix(workdir, commit):
    def show(rel):
        result = subprocess.run(["git", "show", "%s:%s" % (commit, rel)], cwd=ROOT,
                                capture_output=True, check=False)
        if result.returncode != 0:
            raise RuntimeError(result.stderr.decode("utf-8", "replace").strip() or "git show 失败")
        return result.stdout

    inc = os.path.join(workdir, "pre_" + commit)
    write_bytes(os.path.join(inc, "registrar", "AidlEffectBase.h"), show(REGISTRAR_HEADER_REL))
    cpp = os.path.join(inc, "AidlEffectBase.cpp")
    write_bytes(cpp, show(REGISTRAR_SOURCE_REL))
    return cpp, inc


def tsan_available(compiler, workdir):
    probe = os.path.join(workdir, "tsan_probe.cpp")
    write_text(probe, "#include <thread>\nint main() { std::thread t([] {}); t.join(); return 0; }\n")
    try:
        result = subprocess.run([compiler, "-std=c++17", "-fsanitize=thread", "-pthread", probe,
                                 "-o", probe + ".bin"], cwd=workdir, capture_output=True,
                                timeout=COMPILE_SECONDS, check=False)
    except subprocess.TimeoutExpired:
        return False
    return result.returncode == 0


# 各场景 PASS 断言下限（TST1-50）：按当前驱动实测 PASS 数取约八成，
# 条件分支少跑一两条不误红，但删光/提前 return/场景映射错位必红。
MIN_CHECKS = {
    "data_plane": 18,
    "control_free_during_process": 5,
    "audio_during_slow_param": 6,
    "reset_excludes_process": 7,
    "close_liveness": 4,
    "open_during_close": 11,
    "status_stall_control_free": 6,
    "mixed_stress": 5,
    "open_failure_cleanup": 14,
    "fail_open_contract": 30,
    "rate_change_rebuild": 36,
    "open_initial_geometry": 17,
    "rate_change_superseded": 18,
    "rate_backoff_retry": 9,
    "concurrent_close_join": 37,
    "reset_generation": 9,
}


def passed(rc, output, name):
    if rc != 0 or "FAIL  " in output:
        return False
    if ("SCENARIO %s fails=0" % name) not in output.splitlines():
        return False
    return output.count("PASS  ") >= MIN_CHECKS[name]


def failed(rc, output, name):
    return not passed(rc, output, name)


def describe(rc, output):
    if rc is None:
        return "被看门狗杀掉（%ds 无返回）" % SCENARIO_SECONDS
    if "FAIL  " in output:
        return "rc=%s，%d 项断言失败" % (rc, output.count("FAIL  "))
    if "fails=" not in output:
        return "rc=%s，未跑完（崩溃/中止）" % rc
    return "rc=%s" % rc


def print_details(output, limit=14):
    lines = [line for line in output.splitlines() if line.strip()]
    for line in lines[-limit:]:
        print("      " + line)


def main():
    host = current_platform()
    if host not in ("windows", "linux"):
        print("SKIP（主机夹具只验证过 Windows 与 Linux，当前 %s）" % host)
        return 2
    compiler = find_compiler(host)
    if not compiler:
        print("SKIP（找不到 C++ 编译器）")
        return 2
    for rel in (REGISTRAR_SOURCE_REL, REGISTRAR_HEADER_REL):
        if not os.path.isfile(os.path.join(ROOT, *rel.split("/"))):
            print("FAIL  被测源码不存在：%s" % rel)
            return 1

    # 生产默认退避钉死 60s（TST1-20）：测试变体覆盖为 2s 不得掩盖
    # 默认值被改小/改大——字面核对 registrar 源码的 #define。
    with open(REGISTRAR_SOURCE, encoding="utf-8") as handle:
        registrar_text = handle.read()
    if not re.search(r"#define\s+AURADSP_RATE_REBUILD_BACKOFF_SECONDS\s+60\b",
                     registrar_text):
        print("FAIL  生产默认退避不是 60s（AURADSP_RATE_REBUILD_BACKOFF_SECONDS）")
        return 1
    print("PASS  生产默认退避 60s（测试变体覆盖 2s）")

    failures = []
    workdir = tempfile.mkdtemp(prefix="hal_lock_model_")
    try:
        for rel, text in SHIM_FILES.items():
            write_text(os.path.join(workdir, "shim", *rel.split("/")), text)
        write_text(os.path.join(workdir, "driver.cpp"), DRIVER)

        # ---- 当前源码：全部场景必须通过 ----
        exe, build = compile_variant(compiler, workdir, "current", REGISTRAR_SOURCE,
                                     backoff_seconds=2)
        if build.returncode != 0:
            print("FAIL  编译失败（当前 registrar 源码 + 垫片，rc=%d）：" % build.returncode)
            print((build.stdout + build.stderr).decode("utf-8", "replace")[-4000:])
            return 1
        print("PASS  编译：当前 AidlEffectBase.cpp + 垫片（-std=c++17 -Wall -Werror）")
        for name, sid, title, _ in SCENARIOS:
            rc, output = run_scenario(exe, name)
            if passed(rc, output, name):
                checks = output.count("PASS  ")
                print("PASS  %s %s — %s（%d 项断言）" % (sid, name, title, checks))
            else:
                failures.append("%s %s：%s" % (sid, name, describe(rc, output)))
                print("FAIL  %s %s — %s" % (sid, name, describe(rc, output)))
            for line in output.splitlines():
                if line.startswith("INFO  "):
                    print("      " + line)

        # ---- 反向对照：各取材提交上，判别场景必须变红；保持场景在 PRE_FIX_COMMIT 上必须通过 ----
        commits = []
        for scenario in SCENARIOS:
            commit = scenario[3] or PRE_FIX_COMMIT
            if commit != SKIP_REVERSE and commit not in commits:
                commits.append(commit)
        for commit in commits:
            try:
                pre_cpp, pre_inc = extract_pre_fix(workdir, commit)
            except (RuntimeError, OSError) as exc:
                failures.append("反向对照不可用（git show %s）：%s" % (commit, exc))
                continue
            pre_exe, pre_build = compile_variant(compiler, workdir, "prefix_" + commit, pre_cpp,
                                                 extra_includes=[pre_inc])
            if pre_build.returncode != 0:
                print("FAIL  编译失败（修复前源码 %s + 垫片，rc=%d）：" % (commit,
                                                                pre_build.returncode))
                print((pre_build.stdout + pre_build.stderr).decode("utf-8", "replace")[-4000:])
                failures.append("反向对照：修复前源码 %s 编译失败" % commit)
            else:
                for name, sid, title, pre_fix in SCENARIOS:
                    if pre_fix == SKIP_REVERSE:
                        continue
                    expected_commit = pre_fix or PRE_FIX_COMMIT
                    if expected_commit != commit:
                        continue
                    # 只有 None 才是“旧版也应通过”的保持性质；其余非 SKIP
                    # 取材都是判别场景，旧版必须变红。
                    discriminating = pre_fix is not None
                    rc, output = run_scenario(pre_exe, name)
                    if discriminating:
                        if failed(rc, output, name):
                            print("PASS  反向 %s %s — 修复前源码如预期变红（%s）" % (sid, name,
                                                                      describe(rc, output)))
                        else:
                            failures.append("反向 %s %s：修复前源码竟然通过，判别信号已死" % (sid, name))
                            print("FAIL  反向 %s %s — 修复前源码竟然通过" % (sid, name))
                    else:
                        if passed(rc, output, name):
                            print("PASS  反向 %s %s — 保持性质在修复前源码上同样成立" % (sid, name))
                        else:
                            failures.append("反向 %s %s：保持性质在修复前源码上不成立（%s）" % (
                                sid, name, describe(rc, output)))
                            print("FAIL  反向 %s %s — %s" % (sid, name, describe(rc, output)))
                            print_details(output)

        # ---- ThreadSanitizer（Linux 默认开）：任何告警都判失败 ----
        mode = os.environ.get("JDSP_LOCK_MODEL_TSAN")
        want_tsan = mode == "1" or (mode != "0" and host == "linux")
        tsan_summary = "未跑"
        if want_tsan:
            if not tsan_available(compiler, workdir):
                tsan_summary = "编译器不支持 -fsanitize=thread"
                if mode == "1":
                    failures.append("JDSP_LOCK_MODEL_TSAN=1 但编译器不支持 -fsanitize=thread")
                print("SKIP  ThreadSanitizer：" + tsan_summary)
            else:
                # TST1-20：TSan 变体同传退避覆盖，否则生产默认 60s 使
                # S14 的 6s/5s 等待窗必超时、整门假红。
                tsan_exe, tsan_build = compile_variant(compiler, workdir, "tsan", REGISTRAR_SOURCE,
                                                       extra_flags=["-fsanitize=thread"],
                                                       backoff_seconds=2)
                if tsan_build.returncode != 0:
                    failures.append("ThreadSanitizer 变体编译失败（rc=%d）" % tsan_build.returncode)
                    print((tsan_build.stdout + tsan_build.stderr).decode("utf-8", "replace")[-4000:])
                    tsan_summary = "编译失败"
                else:
                    wrapper = ()
                    clean = 0
                    for name, sid, title, _ in SCENARIOS:
                        rc, output = run_scenario(tsan_exe, name, wrapper)
                        if TSAN_MAPPING_ERROR in output and not wrapper:
                            # 高熵 ASLR 的内核（WSL2 等）：关掉 ASLR 再跑。
                            wrapper = ("setarch", _platform.machine(), "-R")
                            rc, output = run_scenario(tsan_exe, name, wrapper)
                        if passed(rc, output, name) and not any(tok in output for tok in SANITIZER_TOKENS):
                            clean += 1
                            print("PASS  TSan %s %s — 零告警" % (sid, name))
                        else:
                            failures.append("ThreadSanitizer %s %s：%s" % (
                                sid, name,
                                "有告警" if any(tok in output for tok in SANITIZER_TOKENS)
                                else describe(rc, output)))
                            print("FAIL  TSan %s %s" % (sid, name))
                            print_details(output, limit=30)
                    tsan_summary = "%d/%d 场景零告警" % (clean, len(SCENARIOS))
    finally:
        shutil.rmtree(workdir, ignore_errors=True)

    print("编译器：%s" % compiler)
    if failures:
        for item in failures:
            print("FAIL  " + item)
        return 1
    nudging = sum(1 for s in SCENARIOS if s[3] and s[3] != SKIP_REVERSE)
    keeping = sum(1 for s in SCENARIOS if s[3] is None)
    print("ALL PASS：AidlEffectBase 锁模型（当前源码 %d 场景全绿；反向对照 %d 个判别场景变红、"
          "%d 个保持场景通过、%d 个仅正向回归；ThreadSanitizer %s）" % (
              len(SCENARIOS), nudging, keeping, len(SCENARIOS) - nudging - keeping,
              tsan_summary))
    return 0


if __name__ == "__main__":
    sys.exit(main())
