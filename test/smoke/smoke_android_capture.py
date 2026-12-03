"""smoke_android_capture.py — Android 无 Root 捕获门禁（M-A3）。

契约（源码层可证伪，真机行为另见计划书 §10.4 / §11.4）：
  1. 清单声明 FOREGROUND_SERVICE_MEDIA_PROJECTION，服务类型含 mediaProjection
     —— Android 14+ 少了这条，getMediaProjection() 直接 SecurityException；
  2. 顺序不倒：startForeground(mediaProjection) 必须早于 getMediaProjection；
  3. JNI 泵单独成库（libauradsp_audio），且引擎导出脚本不得出现 Java_* ——
     auradsp_engine.map 的 `local: *` 是跨平台不变量（.so 导出集 ≡ .def）；
  4. Kotlin 类名/包名与 JNI 符号一一对应，Dart 通道名两端一致；
  5. 采样率与块长两端同值（48 kHz / 256 帧），且抓取格式为 float32 立体声；
  6. 引擎在 Android 上按抓取率建（不许沿用用户配置的 44.1k/96k：
     抓 48k 喂 96k 引擎会整体变调）；
  7. 捕获态只认原生推送，Dart 侧不轮询；无捕获能力的平台落 Null 端口。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = os.path.join(ROOT, "app", "auradsp_app")
ANDROID = os.path.join(APP, "android", "app", "src", "main")
KOTLIN = os.path.join(ANDROID, "kotlin", "com", "auradsp", "app")
LIB = os.path.join(APP, "lib")
ENGINE = os.path.join(ROOT, "engine")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError:
        return ""


def main():
    manifest = read(os.path.join(ANDROID, "AndroidManifest.xml"))
    service = read(os.path.join(KOTLIN, "AuraForegroundService.kt"))
    activity = read(os.path.join(KOTLIN, "MainActivity.kt"))
    bridge = read(os.path.join(KOTLIN, "AudioEngineBridge.kt"))
    pump = read(os.path.join(ENGINE, "platform", "android", "audio_pump_android.cpp"))
    cmake = read(os.path.join(ROOT, "core", "android", "engine", "CMakeLists.txt"))
    gradle = read(os.path.join(APP, "android", "app", "build.gradle.kts"))
    profile = read(os.path.join(LIB, "platform", "platform_profile.dart"))
    capture = read(os.path.join(LIB, "platform", "capture", "android_audio_capture.dart"))
    isolate = read(os.path.join(LIB, "engine", "audio_isolate.dart"))
    state = read(os.path.join(LIB, "core", "state.dart"))
    adapters = read(os.path.join(LIB, "platform", "adapters.dart"))
    engine_map = read(os.path.join(ENGINE, "auradsp_engine.map"))

    # 1. 权限与服务类型
    check(
        "声明 FOREGROUND_SERVICE_MEDIA_PROJECTION",
        "android.permission.FOREGROUND_SERVICE_MEDIA_PROJECTION" in manifest,
    )
    check(
        "服务类型含 mediaProjection",
        re.search(r'foregroundServiceType="[^"]*mediaProjection', manifest) is not None,
    )
    # 播放捕获在系统眼里是录音：缺 RECORD_AUDIO 时 AudioRecord 不报错、只回静音
    # （真机实测 peak=0 且零异常，最容易被误判成"引擎没出声"）。
    check("声明 RECORD_AUDIO", "android.permission.RECORD_AUDIO" in manifest)
    check(
        "运行时申请录音权限（未授权就如实报 mic_denied）",
        "Manifest.permission.RECORD_AUDIO" in activity
        and "REQ_RECORD_AUDIO" in activity
        and "mic_denied" in service,
    )

    # 2. 顺序：先抬前台（带 mediaProjection 类型）再取投影句柄
    #    （只看 startCaptureInternal 函数体，注释里的同名串不算数）
    body = service[service.find("private fun startCaptureInternal"):]
    i_fg = body.find("promoteForeground(capturingService = true)")
    i_proj = body.find("manager.getMediaProjection(")
    check(
        "startForeground 早于 getMediaProjection",
        0 <= i_fg < i_proj,
        f"fg={i_fg} proj={i_proj}",
    )

    # 3. JNI 泵独立成库，引擎导出集不被污染
    check("CMake 产出 auradsp_audio 目标", "add_library(auradsp_audio SHARED" in cmake)
    check(
        "CMake 泵源文件指向 engine/platform/android",
        "platform/android/audio_pump_android.cpp" in cmake,
    )
    check("Gradle 构建 auradsp_audio", '"auradsp_audio"' in gradle)
    check(
        "引擎导出脚本不含 Java_*（导出集仍 ≡ .def）",
        "Java_" not in engine_map,
    )

    # 4. 符号/通道两端一致
    check(
        "JNI 符号与 Kotlin 类名一致",
        "Java_com_auradsp_app_AudioEngineBridge_nativeProcess" in pump
        and "object AudioEngineBridge" in bridge
        and "external fun nativeProcess" in bridge,
    )
    check(
        "Dart/Kotlin 通道名一致",
        '"com.auradsp/capture"' in activity and "'com.auradsp/capture'" in capture,
    )
    check(
        "服务态经通道推回 Dart（非轮询）",
        '"state"' in activity and "invokeMethod(" in activity and "setMethodCallHandler" in capture,
    )

    # 5. 采样率/块长/格式
    dart_rate = re.search(r"kAndroidCaptureRate\s*=\s*(\d+)", profile)
    check("Dart 抓取率 48000", dart_rate is not None and dart_rate.group(1) == "48000")
    check(
        "Kotlin 默认采样率 48000 且块长 256",
        'EXTRA_SAMPLE_RATE, 48000' in service and 'EXTRA_FRAMES, 256' in service,
    )
    check(
        "抓取用 float32 + 立体声",
        "ENCODING_PCM_FLOAT" in service and "CHANNEL_IN_STEREO" in service,
    )
    check(
        "捕获排除自身 UID，避免 AudioTrack 输出回授",
        ".excludeUid(Process.myUid())" in service,
    )
    check(
        "AudioTrack 禁止被播放捕获，双重阻断自回授",
        "setAllowedCapturePolicy(AudioAttributes.ALLOW_CAPTURE_BY_NONE)" in service,
    )
    check(
        "输出为 float32 立体声（低延迟优先）",
        "CHANNEL_OUT_STEREO" in service and "PERFORMANCE_MODE_LOW_LATENCY" in service,
    )

    # 6. Android 引擎按抓取率建
    check(
        "isolate 在 Android 上强制 48k 建引擎",
        "supportsAppAudioCapture" in isolate and "kAndroidCaptureRate" in isolate,
    )
    check(
        "AppModel 采样率换算认 Android 的 48k",
        "supportsAppAudioCapture ? kAndroidCaptureRate" in state.replace("\n", " ")
        or "if (PlatformProfile.supportsAppAudioCapture) return kAndroidCaptureRate;" in state,
    )

    # 7. 能力位与装配
    check(
        "捕获能力位只给 Android",
        re.search(
            r"supportsAppAudioCapture\s*=>\s*Platform\.isAndroid;", profile
        )
        is not None,
    )
    check(
        "组合根限 Android 装配真实端口",
        "os == 'android' ? AndroidAudioCapture() : const NullAudioCapture()" in adapters,
    )
    check(
        "无能力平台 togglePower 退化为旁路",
        "if (!audioCapture.supported)" in state,
    )

    print()
    if FAIL:
        print(f"FAILED {len(FAIL)}: " + ", ".join(FAIL))
        return 1
    print("ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
