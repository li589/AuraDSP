/*
 * Android App 内音频泵的 JNI 入口（M-A3，2026-12-03）。
 *
 * 与桌面构型的差别只在「谁掌握设备 I/O」：
 *   - 桌面：设备枚举/环形缓冲/泵循环都在原生侧（audio_isolate + AudioOut），
 *     Dart 只发参数。
 *   - Android：MediaProjection 捕获只能由系统 API 发起，AudioRecord /
 *     AudioTrack 必须在 Java 侧，因此泵循环跑在 Kotlin 线程，每个音频块经
 *     本入口调一次 auradsp_process。
 *
 * 句柄所有权仍在 Dart（AuraDspLib.create）。Kotlin 只持有地址（jlong），
 * 参数下发、预设应用、可视化读取全走既有 Dart→引擎路径——这里不新增任何
 * 控制面，避免出现「第二套 DSP 参数真相源」。
 *
 * 为什么单独成一个 .so：engine/auradsp_engine.map 用 `local: *` 把导出集钉死
 * 为 Windows .def 的 64 个符号（ADR-012），Java_* 与 JNI_OnLoad 会被收起。
 * 把 JNI 塞进引擎库就得动这份跨平台契约；独立 libauradsp_audio.so 只消费
 * 引擎已导出的 C ABI，契约零改动。
 *
 * RT 约束：nativeProcess 只调 auradsp_process（引擎侧保证零分配/零锁/零 IO），
 * 本文件自身也不分配、不加锁、不打日志。
 */

#include <jni.h>

#include "auradsp_engine.h"

namespace {

/* 直接缓冲地址（allocateDirect 的 ByteBuffer 才有地址；堆缓冲返回 nullptr，
 * 调用方必须用直接缓冲——真机验证时确认过 AudioRecord/AudioTrack 的
 * read/write(ByteBuffer) 允许直接缓冲）。 */
inline float* directFloats(JNIEnv* env, jobject buf) {
    if (buf == nullptr) return nullptr;
    return static_cast<float*>(env->GetDirectBufferAddress(buf));
}

}  // namespace

extern "C" {

/*
 * class com.auradsp.app.AudioEngineBridge
 *   external fun nativeProcess(handle: Long, input: ByteBuffer, output: ByteBuffer, frames: Int)
 *
 * input/output 均为 frames*channels 交织 float32，容量已由 Kotlin 侧按
 * 声道数算好；这里不再校验容量（JNI 拿不到 limit 也便宜，但多一次调用不划算），
 * 越界属于调用方违约，由 nativeChannels 在起始处把宽度对齐。
 */
JNIEXPORT void JNICALL
Java_com_auradsp_app_AudioEngineBridge_nativeProcess(JNIEnv* env, jobject /*thiz*/,
                                                     jlong handle, jobject input,
                                                     jobject output, jint frames) {
    if (handle == 0 || frames <= 0) return;
    float* in = directFloats(env, input);
    float* out = directFloats(env, output);
    if (in == nullptr || out == nullptr) return;
    auradsp_process(reinterpret_cast<auradsp_handle>(handle), in, out, frames);
}

/*
 * external fun nativeChannels(handle: Long): Int
 *
 * 起始自检用（控制线程，非 RT）：返回引擎当前激活几何的声道数，0 表示
 * 句柄无效或几何暂不可读。泵固定按 48 kHz / 立体声取数，宽度对不上就必须
 * 在启动时报错——静默按 2 声道喂 6 声道引擎会得到错位音频，比不出声更难查。
 */
JNIEXPORT jint JNICALL
Java_com_auradsp_app_AudioEngineBridge_nativeChannels(JNIEnv* /*env*/, jobject /*thiz*/,
                                                      jlong handle) {
    if (handle == 0) return 0;
    auradsp_geometry g{};
    if (auradsp_get_active_geometry(reinterpret_cast<auradsp_handle>(handle), &g) !=
        AURADSP_OK) {
        return 0;
    }
    return static_cast<jint>(g.channels);
}

}  // extern "C"
