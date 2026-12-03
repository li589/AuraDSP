/*
 * main.cpp — libauradsp_effect.so：AuraDSP 引擎的进程外效果库入口。
 *
 * B4/M-A1 正式整合：与 spike 的 libjdsp.so 同构（registrar 三导出 +
 * AIDL IEffect），但 DSP 内核换成 engine/ 唯一内核（auradsp C ABI），
 * 不再是 vendor-src/libjamesdsp 上游快照。
 *
 * impl UUID 是新分配的 AuraDSP effect 身份（不得复用 spike/jdsp 的）；
 * 设备侧 audio_effects_config.xml 必须注册该 UUID 后 queryEffect/
 * createEffect 才能到达本库。
 */
#include <registrar/Exports.h>

#include "AuradspEngine.h"

using jamesdsp::registrar::RegistrarEntry;

/* AuraDSP effect impl uuid（B4 分配；与 libjdsp/spike 均不同）。 */
static const char* kImplUuid = "a1c9d2e4-7f3b-4b8e-9d21-6e5a4c3b2f10";
/* 标准 equalizer effect type uuid。 */
static const char* kTypeUuid = "0bed4300-ddd6-11db-8f34-0002a5d5c51b";

static RegistrarEntry& entry() {
    static RegistrarEntry e(
            kImplUuid, kTypeUuid, "AuraDSP Engine", "AuraDSP Core",
            [] { return std::static_pointer_cast<jamesdsp::registrar::IAudioEngine>(
                         std::make_shared<jamesdsp::registrar::AuradspEngine>()); });
    return e;
}

extern "C" JDSP_REGISTRAR_EXPORT binder_exception_t createEffect(
        const ::aidl::android::media::audio::common::AudioUuid* in_impl_uuid,
        std::shared_ptr<::aidl::android::hardware::audio::effect::IEffect>* instance_ptr) {
    return entry().createEffect(in_impl_uuid, instance_ptr);
}

extern "C" JDSP_REGISTRAR_EXPORT binder_exception_t destroyEffect(
        const std::shared_ptr<::aidl::android::hardware::audio::effect::IEffect>& in_handle) {
    return entry().destroyEffect(in_handle);
}

extern "C" JDSP_REGISTRAR_EXPORT binder_exception_t queryEffect(
        const ::aidl::android::media::audio::common::AudioUuid* in_impl_uuid,
        ::aidl::android::hardware::audio::effect::Descriptor* _aidl_return) {
    return entry().queryEffect(in_impl_uuid, _aidl_return);
}
