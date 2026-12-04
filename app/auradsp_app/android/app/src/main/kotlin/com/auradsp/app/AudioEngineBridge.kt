package com.auradsp.app

import java.nio.ByteBuffer

/**
 * 引擎 JNI 泵（M-A3）。
 *
 * 只做一件事：把一块交织 float32 交给引擎处理。句柄是 Dart 侧
 * `AuraDspLib.create` 建出来的地址——参数下发、预设应用、可视化读取仍走
 * Dart→引擎的既有路径，这里不持有任何配置，避免出现第二套参数真相源。
 *
 * 原生实现在 engine/platform/android/audio_pump_android.cpp，单独编成
 * libauradsp_audio.so（引擎库的导出集被 version script 钉死为 C ABI，
 * 塞不进 Java_* 符号）。
 */
object AudioEngineBridge {
    init {
        System.loadLibrary("auradsp_audio")
    }

    /**
     * 处理一块音频。[input]/[output] 必须是直接缓冲，容量 ≥ frames*channels
     * 个 float；[output] 由引擎整块覆写。
     */
    external fun nativeProcess(
        handle: Long,
        input: ByteBuffer,
        output: ByteBuffer,
        frames: Int,
    )

    /** 引擎当前激活几何的声道数；0 = 句柄无效或几何暂不可读。控制线程调用。 */
    external fun nativeChannels(handle: Long): Int
}
