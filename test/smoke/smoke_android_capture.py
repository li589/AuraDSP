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
  8. 独占模式（B5a，2026-12-04 重做）：媒体压零 + 处理音优先走
     STREAM_NOTIFICATION，DND/通知流不可用时走 STREAM_ALARM；前置不满足
     不得静默回落混音（会双重音频），必须如实提示并拒绝独占；原音量
     持久化 + 四条恢复路径（停止/销毁/泵异常/下次启动）；音量键增量镜像
     到目标流后压回 0。
  9. Shizuku 模式（B5b）：SDK 依赖与 provider 声明；包可见性（queries）与
     uid→包名 shell 回退；会话表双代格式解析；per-app 白名单经
     addMatchingUid 下发（且不得与 excludeUid 混用——API 禁止）。
 10. Root 经典模式（B5c）：RootEffectBridge 以公开构造器创建 AudioEffect
     （type/impl UUID 与 ksu 模块一致）、单例句柄可释放；通道两端一致；
     模块探测走 /vendor 部署事实（应用无权读 /data/adb）；Dart 端口装配；
     电源开关 attach/detach 语义与模式切换的释放/停捕获联动；设置页
     两层模式卡（一级 Rootless/Root + 二级磁贴）。
 11. Root 经典参数通道（v1）：HAL 收/回 vendorEffect 包；App setParam 与
     viz 反向上行（getParam）同通道。
 12. Root 反向上行（2026-12-04）：HAL getNamedParam 暴露 viz.frame（引擎
     auradsp_viz_read）；App 轮询解码并投进 viz 事件；attach 期间屏蔽本地
     引擎 getParams 回读（否则效果器/脚本 0.5s 后自动关闭）。
 13. 第 4 种 Rootless 模式「附加」（2026-12-31）：rootless_attach 抓全部
     应用 + 逐会话静音原声（输出普通媒体流）；DUMP 权限直读会话表或借
     Shizuku；Shizuku 模式按白名单逐会话静音原声、未就绪回退附加；
     普通独占副标题/弹框耳机警告；UI 设计约定 §9。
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


MISSING = []


def read(path):
    # 缺失不得回空串（not in 恒真假绿，TST1-36）：记录并在汇总判 FAIL。
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        MISSING.append(path)
        return ""
    if not text.strip():
        MISSING.append(path + " (empty)")
    return text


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
    state_android = read(os.path.join(LIB, "core", "state", "state_audio_android.dart"))
    adapters = read(os.path.join(LIB, "platform", "adapters.dart"))
    engine_map = read(os.path.join(ENGINE, "auradsp_engine.map"))
    exclusive = read(os.path.join(KOTLIN, "ExclusiveAudio.kt"))
    shizuku_bridge = read(os.path.join(KOTLIN, "ShizukuBridge.kt"))
    session_dump = read(os.path.join(KOTLIN, "SessionDump.kt"))
    root_bridge = read(os.path.join(KOTLIN, "RootEffectBridge.kt"))
    session_parser = read(os.path.join(
        APP, "android", "daemon", "src", "com", "auradsp", "watch", "SessionParser.java"))
    shizuku_port = read(os.path.join(LIB, "platform", "port", "shizuku.dart"))
    shizuku_impl = read(os.path.join(LIB, "platform", "android", "shizuku_port_impl.dart"))
    hidden_api = read(os.path.join(KOTLIN, "HiddenApiExempt.kt"))
    session_mute = read(os.path.join(KOTLIN, "SessionMuteManager.kt"))
    proc_mode = read(os.path.join(LIB, "core", "android_processing_mode.dart"))
    audio_modes = read(os.path.join(LIB, "core", "audio_modes.dart"))
    capture_port = read(os.path.join(LIB, "platform", "port", "audio_capture.dart"))
    l10n_en = read(os.path.join(LIB, "l10n", "app_en.arb"))
    l10n_ja = read(os.path.join(LIB, "l10n", "app_ja.arb"))
    ui_spec = read(os.path.join(ROOT, ".ai", "rules", "ui_design_spec.md"))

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
        "无能力平台 togglePower 退化为旁路（B2 起在 state_audio_android part）",
        "if (!audioCapture.supported)" in state_android,
    )

    # 8. 独占模式（B5a，S1 定稿：媒体压零 + 通知流输出）
    check(
        "声明 MODIFY_AUDIO_SETTINGS（独占压零/恢复媒体流音量）",
        "android.permission.MODIFY_AUDIO_SETTINGS" in manifest,
    )
    check(
        "独占前置检查：媒体音量 > 0 + 通知/闹钟流可用（DND 走闹钟）",
        "getStreamVolume(AudioManager.STREAM_MUSIC) > 0" in exclusive
        and "chooseOutput" in exclusive
        and "STREAM_ALARM" in exclusive
        and "isStreamMute(AudioManager.STREAM_NOTIFICATION)" in exclusive,
    )
    check(
        "独占输出优先 USAGE_NOTIFICATION（DND/静音时降级闹钟流）",
        "USAGE_NOTIFICATION" in service and "USAGE_ACCESSIBILITY" not in service,
    )
    check(
        "媒体压零先落盘原值与标记（SharedPreferences）",
        'PREFS = "auradsp_exclusive"' in exclusive and "KEY_ORIG_MUSIC" in exclusive,
    )
    check(
        "恢复路径：停止捕获即回卷（stopCaptureInternal）",
        "ExclusiveAudio.restore(this)" in service[service.find("private fun stopCaptureInternal"):],
    )
    check(
        "恢复路径：泵异常中止也回卷",
        "ExclusiveAudio.restore(this)" in service[service.find("catch (e: Throwable)"):],
    )
    check(
        "恢复路径：启动兜底 restoreOnLaunch（进程被杀遗留标记）",
        "restoreOnLaunch" in exclusive and "restoreOnLaunch" in activity,
    )
    check(
        "音量键镜像：媒体增量转目标流后压回 0",
        "exclusive volume-key mirror" in exclusive
        and "STREAM_NOTIFICATION, targetVol" in exclusive
        and "STREAM_MUSIC, 0" in exclusive,
    )
    check(
        "授权框返回后原生复核前置条件（期间铃声可能已变）",
        "exclusive preconditions not met" in service,
    )
    check(
        "Dart 侧独占参数透传（output/muteMedia）",
        "'output': output" in capture and "'muteMedia': muteMedia" in capture,
    )
    check(
        "canExclusive 通道两端一致",
        '"canExclusive"' in activity and "invokeMethod<bool>('canExclusive')" in capture,
    )
    check(
        "独占状态随捕获态推回 Dart（state/status 均带 exclusive）",
        activity.count('"exclusive" to') >= 2 and "'exclusive'" in capture,
    )
    check(
        "Dart 独占不可用如实提示（不静默回落混音）",
        "独占不可用" in state_android and "exclusive_unavailable" in state_android,
    )

    # 9. Shizuku 模式（B5b）
    gradle_deps = read(os.path.join(APP, "android", "app", "build.gradle.kts"))
    check(
        "Gradle 引入 Shizuku api + provider",
        "dev.rikka.shizuku:api" in gradle_deps
        and "dev.rikka.shizuku:provider" in gradle_deps,
    )
    check(
        "Manifest 声明 ShizukuProvider 与包可见性",
        "rikka.shizuku.ShizukuProvider" in manifest
        and 'android:name="moe.shizuku.privileged.api"' in manifest,
    )
    check(
        "探测三态 + root/模块（ShizukuBridge）",
        "pingBinder" in shizuku_bridge
        and "checkSelfPermission" in shizuku_bridge
        and "rootAvailable" in shizuku_bridge,
    )
    check(
        "exec 走反射 newProcess（api 13 私有化后的唯一通道）",
        'getDeclaredMethod(' in shizuku_bridge and "newProcess" in shizuku_bridge,
    )
    check(
        "自动授权 DUMP + RECORD_AUDIO（pm grant）",
        "android.permission.DUMP" in shizuku_bridge
        and "pm grant" in shizuku_bridge,
    )
    check(
        "会话表双代格式解析（API 29 / 33，两代合并 + 块边界隔离）",
        "Session Id:" in session_dump and "Session ID:" in session_dump
        and "sessionRegex.findAll(dump)" in session_dump
        and "sessionRegex33.findAll(dump)" in session_dump
        and "if (matches.isEmpty())" not in session_dump
        and "BLOCK_BODY" in session_dump
        and "SESSION_33.matcher(dump)" in session_parser
        and "if (matches.isEmpty())" not in session_parser
        and "BLOCK_BODY" in session_parser,
    )
    check(
        "会话 uid→包名 shell 回退（包可见性绕过）",
        "pm list packages -U" in activity,
    )
    check(
        "通道两端一致（com.auradsp/shizuku）",
        '"com.auradsp/shizuku"' in activity and "'com.auradsp/shizuku'" in shizuku_impl,
    )
    check(
        "授权监听回收（OnRequestPermissionResultListener）",
        "addRequestPermissionResultListener" in activity,
    )
    check(
        "per-app 白名单：addMatchingUid 且不与 excludeUid 混用",
        "addMatchingUid" in service
        and "if (uids.isNotEmpty())" in service
        and re.search(
            r"if \(uids\.isNotEmpty\(\)\) \{[\s\S]*?\} else \{[\s\S]*?excludeUid",
            service,
        )
        is not None,
    )
    check(
        "Dart 端口装配：Android 真实现 / 其余 Null",
        "AndroidShizukuPort()" in adapters and "NullShizukuPort()" in adapters,
    )
    check(
        "togglePower 按白名单透传（rootless_shizuku）",
        "rootless_shizuku" in state_android and "uids: captureUids" in state_android,
    )
    check(
        "白名单持久化（config.androidCaptureUids）",
        "androidCaptureUids" in read(os.path.join(LIB, "core", "config.dart")),
    )

    # 10. Root 经典模式（B5c）
    root_bridge = read(os.path.join(KOTLIN, "RootEffectBridge.kt"))
    root_port = read(os.path.join(LIB, "platform", "port", "root_effect.dart"))
    root_impl = read(
        os.path.join(LIB, "platform", "android", "root_effect_port_impl.dart"))
    settings_tab = read(
        os.path.join(LIB, "features", "settings", "settings_audio_tab.dart"))
    check(
        "RootEffectBridge 反射构造 AudioEffect（@hide 构造器 + 统一 hidden API 豁免，UUID 与模块一致）",
        "newInstance(TYPE_UUID, IMPL_UUID, priority, sessionId)" in root_bridge
        and "getDeclaredConstructor" in root_bridge
        and "HiddenApiExempt.ensure" in root_bridge
        and "setHiddenApiExemptions" in hidden_api
        and "Landroid/media/audiofx/AudioEffect;" in root_bridge
        and "0bed4300-ddd6-11db-8f34-0002a5d5c51b" in root_bridge
        and "a1c9d2e4-7f3b-4b8e-9d21-6e5a4c3b2f10" in root_bridge,
    )
    check(
        "RootEffectBridge 多句柄 + 释放路径（detach/detachSession/setEnabled/status 齐全）",
        all(k in root_bridge for k in ("fun attach", "fun detach", "fun detachSession", "fun setEnabled", "fun status"))
        and "releaseHandleLocked" in root_bridge
        and "LinkedHashMap<Int, AudioEffect>" in root_bridge,
    )
    check(
        "通道两端一致（com.auradsp/root_effect）",
        '"com.auradsp/root_effect"' in activity
        and "'com.auradsp/root_effect'" in root_impl,
    )
    check(
        "模块探测走 vendor 部署事实（应用无权读 /data/adb）",
        "/vendor/lib64/soundfx/libauradsp_effect.so"
        in read(os.path.join(KOTLIN, "ShizukuBridge.kt")),
    )
    check(
        "Dart 端口装配：Android 真实现 / 其余 Null",
        "AndroidRootEffectPort()" in adapters
        and "NullRootEffectPort()" in adapters,
    )
    check(
        "电源开关 Root 分支：attach/detach + 前置检查 + 增强未开放拦截",
        "_toggleRootEffect" in state_android
        and "rootEffect.attach(session: 0)" in state_android
        and "rootEffect.detach()" in state_android
        and "rootEnhanced" in state_android,
    )
    check(
        "模式切走 Root 自动释放 / 切入 Root 停捕获",
        "_detachRootEffectQuiet" in state_android
        and "_stopCaptureQuiet" in state_android,
    )
    check(
        "设置页两层模式卡（一级 Rootless/Root + 二级磁贴）",
        "familyRootless" in settings_tab
        and "familyRoot" in settings_tab
        and "_AndroidModeTile" in settings_tab,
    )

    # 11. Root 经典参数通道（v1）
    hal_engine = read(
        os.path.join(ROOT, "core", "android", "hal", "include", "registrar", "Engine.h"))
    hal_effect = read(
        os.path.join(ROOT, "core", "android", "hal", "src", "AidlEffectBase.cpp"))
    state_core = read(os.path.join(LIB, "core", "state", "state_core.dart"))
    check(
        "HAL 收 vendorEffect 包（legacy effect_param_t → named 参数）",
        "kNamedParam" in hal_engine
        and "setNamedParam" in hal_engine
        and "applyVendorPacket" in hal_effect
        and "readVendorPacket" in hal_effect
        and "Tag::vendorEffect" in hal_effect
        and "vendorEffectTag" in hal_effect,
    )
    check(
        "HAL 分包协议：12 字节头 + name 在参数区 + 响应 vendorEffect 变体",
        "kLegacyParamHeader = 3 * sizeof(uint32_t)" in hal_effect
        and "applyVendorExt" in hal_effect
        and "readVendorExt" in hal_effect
        and "bytes[kLegacyParamHeader + sizeof(uint32_t)]" in hal_effect
        and "Specific::vendorEffect>(ve)" in hal_effect,
    )
    check(
        "Kotlin 参数包与通道方法（setParam/getParam，paramId 0x100）",
        "NAMED_PARAM_ID = 0x100" in root_bridge
        and "fun setParam" in root_bridge
        and "fun getParam" in root_bridge
        and '"setParam"' in activity
        and '"getParam"' in activity,
    )
    check(
        "Dart 漏斗路由：attach 期间 setParam/setParamStr/bypass 改投 root 通道",
        "rootEffectAttached" in state_core
        and "'root.route'" in state_core
        and "rootEffect.setEnabled" in state_core
        and "rootEffect.setParam" in state_core,
    )
    check(
        "attach 成功后全量会话回放（Root 效果从缺省链起步）",
        "replaySessionToEngine()" in state_android
        and "_toggleRootEffect" in state_android,
    )

    # 12. Root 反向上行：viz 帧回读 + 本地回读屏蔽（2026-12-04）
    hal_engine_cpp = read(
        os.path.join(ROOT, "core", "android", "hal", "effect", "AuradspEngine.cpp"))
    state_session = read(os.path.join(LIB, "core", "state", "state_session.dart"))
    state_events = read(os.path.join(LIB, "core", "state", "state_events.dart"))
    viz_hub = read(os.path.join(LIB, "engine", "viz", "viz_hub.dart"))
    check(
        "HAL 暴露 viz.frame 反向上行（auradsp_viz_read，SPSC 读侧）",
        '"viz.frame"' in hal_engine_cpp
        and "auradsp_viz_read" in hal_engine_cpp,
    )
    check(
        "App 轮询 viz.frame 并解码（40ms，attach 期间）",
        "getParam('viz.frame', 1600)" in state_android
        and "_startRootVizPolling" in state_android
        and "_stopRootVizPolling" in state_android
        and "rootFrameToWire" in viz_hub,
    )
    check(
        "Root attach 期间屏蔽本地 getParams 回读（效果器/脚本不自动关闭）",
        "if (rootEffectAttached) return;" in state_session
        and ("if (rootEffectAttached) break;" in state_events
             or "if (rootEffectAttached) return;" in state_events),
    )
    check(
        "Root 端口 getParam 两端一致（Dart 抽象 + Android 实现 + Kotlin 通道）",
        "Future<Uint8List?> getParam" in root_port
        and "'getParam'" in root_impl
        and '"getParam"' in activity,
    )
    check(
        "Root LiveProg 编译结果回读（liveprog.status / liveprogmc.status）",
        "liveprog.status" in state_android
        and "liveprogmc.status" in state_android
        and "_scheduleRootLiveprogStatusProbe" in state_core,
    )
    state_dart = read(os.path.join(LIB, "core", "state.dart"))
    check(
        "Root 活体信号并入 liveSpectrum（频谱/可视化不判空闲）",
        "rootEffectAttached;" in state_dart
        and "engineState == 0 && !rootEffectAttached" in state_dart,
    )

    # 13. Root 增强模式（B5d）：per-session attach + 名单直通（2026-12-05）
    # 2026-12-06 后台修正：App 退后台 UID cgroup 被 OEM 冻结（do_freezer_trap），
    # 进程内轮询不成立；会话对账与效果句柄下沉到独立 root 守护进程
    # （app_process + assets/watch_daemon.dex），App 仅经抽象 socket 交互。
    settings_ui = read(
        os.path.join(LIB, "features", "settings", "settings_audio_tab.dart"))
    l10n_zh = read(os.path.join(LIB, "l10n", "app_zh.arb"))
    daemon_src = os.path.join(APP, "android", "daemon", "src", "com", "auradsp", "watch")
    daemon_core = read(os.path.join(daemon_src, "EffectCore.java"))
    daemon_main = read(os.path.join(daemon_src, "WatchDaemon.java"))
    watch_client = read(os.path.join(KOTLIN, "WatchDaemonClient.kt"))
    watch_dex = os.path.join(ANDROID, "assets", "watch_daemon.dex")
    check(
        "Kotlin 多句柄会话桥：句柄表 + detachSession + su 会话枚举",
        "LinkedHashMap<Int, AudioEffect>" in root_bridge
        and "fun detachSession" in root_bridge
        and "fun sessions(" in root_bridge
        and "dumpsys media.audio_policy" in root_bridge,
    )
    check(
        "Root 守护进程源码：守望循环 + 参数缓存回放 + 名单规则",
        "auradsp-watch" in daemon_main
        and "WATCH_INTERVAL_MS = 2000L" in daemon_main
        and "if (e.sessionId <= 0) continue" in daemon_main
        and "!allowed.contains(e.uid)" in daemon_main
        and "core.attach(sid, 0)" in daemon_main
        and "lastSetParams" in daemon_core
        and "replayParamsLocked" in daemon_core
        and "do_freezer_trap" in daemon_main,  # 背景动机留痕（防误删注释）
    )
    check(
        "守护进程 dex 资产在位（app_process CLASSPATH 可加载）",
        os.path.exists(watch_dex)
        and open(watch_dex, "rb").read(4) == b"dex\n",
    )
    check(
        "dex 构建脚本在位（android/daemon 源码 → assets）",
        os.path.exists(os.path.join(
            ROOT, "installer", "build", "android", "build_watch_dex.py")),
    )
    check(
        "通道两侧一致：sessions / detachSession / 守护六通道",
        '"sessions"' in activity
        and '"detachSession"' in activity
        and '"watchStart"' in activity
        and '"watchStop"' in activity
        and '"watchUids"' in activity
        and '"watchStatus"' in activity
        and '"watchSetParam"' in activity
        and '"watchGetParam"' in activity
        and "ensureAndStart" in watch_client
        and "app_process /system/bin" in watch_client
        and "sessions" not in watch_client
        and "Future<List<RootSessionInfo>?> sessions" in root_port
        and "Future<bool> detachSession" in root_port
        and "Future<bool> startWatcher" in root_port
        and "Future<RootEnhancedStatus?> watcherStatus" in root_port
        and "'watchStart'" in root_impl
        and "'watchStatus'" in root_impl
        and "'watchSetParam'" in root_impl
        and "_enhanced ? 'watchSetParam' : 'setParam'" in root_impl,
    )
    check(
        "电源语义：守护 start/stop + 前台 2s 读缓存刷新 + 重启对齐",
        "_rootEnhancedUiRefreshMs = 2000" in state_android
        and "startWatcher(config.androidCaptureUids)" in state_android
        and ".watcherStatus()" in state_android
        and "stopWatcher()" in state_android
        and "updateWatcherUids(sel)" in state_android
        and "adoptWatchDaemonIfRunning" in state_android,
    )
    check(
        "UI 磁贴可选 + 增强名单块（共用 androidCaptureUids）",
        "androidModeEnhancedDesc" in settings_ui
        and "_rootEnhancedListBlock" in settings_ui
        and "toggleProcessingUid" in settings_ui
        and "rootEnhanced) return false" not in settings_ui,
    )
    check(
        "增强模式副标题已开放语义（非待开放）",
        "androidModeEnhancedDesc" in l10n_zh
        and "待开放" not in l10n_zh.split("androidModeEnhancedDesc")[1][:80],
    )

    # 14. 第 4 种 Rootless 模式「附加」（A-02 第 8 轮，2026-12-31）
    check(
        "rootless_attach 进入模式枚举（6 模式 + 4 个 Rootless 磁贴）",
        "rootlessAttach('rootless_attach')" in proc_mode
        and "'rootless_attach'" in audio_modes
        and "rootlessAttach" in proc_mode
        and "mutesSessions" in proc_mode,
    )
    check(
        "附加模式声明 DUMP 权限（tools:ignore 标注，与 RootlessJamesDSP 同路径）",
        'android.permission.DUMP' in manifest
        and 'tools:ignore="ProtectedPermissions"' in manifest,
    )
    check(
        "SessionDump 直读 audio_policy（DUMP 探测 + ServiceManager/dumpAsync 反射 + usage 过滤）",
        "fun hasDumpPermission" in session_dump
        and "fun dumpDirect" in session_dump
        and "ServiceManager" in session_dump
        and "dumpAsync" in session_dump
        and "fun isRecordableUsage" in session_dump
        and "USAGE_MEDIA" in session_dump,
    )
    check(
        "SessionDump 第 9 轮：dumpsys audio 兜底（ServiceManager audio + AudioPlaybackConfiguration + parseMerged）",
        "fun dumpAudioDirect" in session_dump
        and '"audio"' in session_dump
        and "FileDescriptor::class.java" in session_dump
        and "fun hasAudioServiceSection" in session_dump
        and "AudioPlaybackConfiguration" in session_dump
        and "fun parseMerged" in session_dump
        and "sessionId" in session_dump,
    )
    check(
        "SessionMuteManager 第 9 轮：policy+audio 合并加载，空会话释放残留",
        "loadDumps" in session_mute
        and "dumpAudioDirect" in session_mute
        and "dumpAudioService" in session_mute
        and "SessionDump.parseMerged" in session_mute
        and "hasAudioServiceSection" in session_mute
        and "ShizukuBridge.dumpAudioService()" in session_mute,
    )
    check(
        "SessionMuteManager 第 10 轮：控制权丢失释放并广播 CLOSE + AudioFlinger pid→sid 兜底",
        "setControlStatusListener" in session_mute
        and "ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION" in session_mute
        and "sendBroadcast" in session_mute
        and ".hasControl()" not in session_mute
        and "parseAudioFlingerSessionRefs" in session_dump
        and "dumpAudioFlingerDirect" in session_mute
        and "dumpAudioFlinger()" in session_mute,
    )
    check(
        "Root/Shizuku 会话入口第 9 轮：audio dump 兜底",
        "SessionDump.parseMerged(policy, audio" in root_bridge
        and "dumpsys audio" in root_bridge
        and "SessionDump.parseMerged(policy, audio" in activity
        and "ShizukuBridge.dumpAudioService()" in activity,
    )
    check(
        "HiddenApiExempt 累计豁免 + 双重反射（setHiddenApiExemptions 不被后调用冲掉）",
        "object HiddenApiExempt" in hidden_api
        and "LinkedHashSet<String>" in hidden_api
        and "setHiddenApiExemptions" in hidden_api
        and "forName" in hidden_api,
    )
    check(
        "SessionMuteManager 逐会话静音原声（DP -200dB 优先 + 隐藏 Volume 回退 + 控制广播 + 轮询）",
        "object SessionMuteManager" in session_mute
        and "DynamicsProcessing" in session_mute
        and "setInputGainAllChannelsTo(-200f)" in session_mute
        and "09e8ede0-ddde-11db-b4f6-0002a5d5c51b" in session_mute
        and "registerAudioPlaybackCallback" in session_mute
        and "ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION" in session_mute
        and "POLL_INTERVAL_MS" in session_mute,
    )
    check(
        "捕获服务透传 muteSessions 并全路径停止静音（停止/异常/销毁）",
        "EXTRA_MUTE_SESSIONS" in service
        and "SessionMuteManager.start(" in service
        and service.count("SessionMuteManager.stop()") >= 3
        and '"muteSessions"' in activity
        and "'muteSessions'" in capture
        and "bool muteSessions" in capture_port,
    )
    check(
        "Dart 附加模式状态机：全部应用 + muteSessions + 可选 Shizuku 补 DUMP",
        "targetMode == 'rootless_attach'" in state_android
        and "muteSessions = true" in state_android
        and "grantSessionDump" in state_android
        and "muteSessions: muteSessions" in state_android
        and "dumpGranted" in shizuku_port
        and "dumpGranted" in shizuku_impl,
    )
    check(
        "Shizuku 模式按白名单逐会话静音原声；未就绪回退附加",
        "captureUids = List<int>.from(config.androidCaptureUids)" in state_android
        and "muteSessions = true" in state_android
        and "noticeExclusiveFallbackShizuku" in state_android
        and "noticeCaptureSelectedApps" in state_android,
    )
    check(
        "普通独占文案 + 耳机警告（三语 arb）与设计约定 §9",
        "利用通知或闹铃通道独占输出" in l10n_zh
        and "exclusiveNoticeHeadphone" in l10n_zh
        and "exclusiveNoticeHeadphone" in l10n_en
        and "exclusiveNoticeHeadphone" in l10n_ja
        and "androidModeAttach" in l10n_zh
        and "androidAttachDumpAdb" in l10n_zh
        and "Android Rootless 模式文案与说明约定" in ui_spec,
    )
    check(
        "Shizuku 定位为按应用附加（文案不再声称无法静音原声/只能重叠）",
        "只处理勾选的应用并静音原声" in l10n_zh
        and "逐会话静音原声" in l10n_zh
        and "per-app 真替换留给 Root 增强" not in l10n_zh,
    )

    # 15. A-05 第 9 轮：会话列表应用图标（仅获得「获取应用列表」权限时加载）
    app_icon_kt = read(os.path.join(KOTLIN, "AppIconBridge.kt"))
    app_icon_port = read(os.path.join(LIB, "platform", "port", "app_icon.dart"))
    app_icon_impl = read(os.path.join(
        LIB, "platform", "android", "app_icon_port_impl.dart"))
    adapters = read(os.path.join(LIB, "platform", "adapters.dart"))
    state_main = read(os.path.join(LIB, "core", "state.dart"))
    state_android_src = read(os.path.join(
        LIB, "core", "state", "state_audio_android.dart"))
    settings_ui = read(os.path.join(
        LIB, "features", "settings", "settings_audio_tab.dart"))
    check(
        "Manifest 声明 com.android.permission.GET_INSTALLED_APPS（tools:ignore 标注）",
        'com.android.permission.GET_INSTALLED_APPS' in manifest
        and 'tools:ignore="ProtectedPermissions"' in manifest
        and 'android.intent.category.LAUNCHER' in manifest,
    )
    check(
        "AppIconBridge：权限可用/已授予/96px PNG Base64，无权限返回空 map",
        "object AppIconBridge" in app_icon_kt
        and "com.android.permission.GET_INSTALLED_APPS" in app_icon_kt
        and "fun permissionAvailable" in app_icon_kt
        and "fun permissionGranted" in app_icon_kt
        and "fun icons(" in app_icon_kt
        and "Base64.encodeToString" in app_icon_kt
        and "if (!permissionGranted(context)) return emptyMap()" in app_icon_kt,
    )
    check(
        "MainActivity root_effect 通道：appListPermission/requestAppListPermission/appIcons + REQ_APP_LIST",
        '"appListPermission"' in activity
        and '"requestAppListPermission"' in activity
        and '"appIcons"' in activity
        and "REQ_APP_LIST" in activity
        and "AppIconBridge.icons" in activity
        and "pendingAppListPermission" in activity,
    )
    check(
        "Dart AppIconPort + Android 实现 + adapters/main 注入 + AppModel 权限门控",
        "abstract class AppIconPort" in app_icon_port
        and "class NullAppIconPort" in app_icon_port
        and "AndroidAppIconPort" in app_icon_impl
        and "com.auradsp/root_effect" in app_icon_impl
        and "appListPermission" in app_icon_impl
        and "appIcons" in app_icon_impl
        and "appIcon:" in adapters
        and "appIcon: adapters.appIcon" in read(os.path.join(LIB, "main.dart"))
        and "final AppIconPort appIcon;" in state_main
        and "Map<String, Uint8List> appIcons" in state_main
        and "refreshAppIconPermission" in state_android_src
        and "refreshAppIconsForSessions" in state_android_src
        and "requestAppListPermission" in state_android_src,
    )
    check(
        "会话列表 UI：仅已取到图标时渲染 Image.memory，未授权显示授权 chip",
        "_sessionAppIcon" in settings_ui
        and "Image.memory" in settings_ui
        and "model.appIcons[" in settings_ui
        and "_appListPermissionChip" in settings_ui
        and "model.appListPermissionAvailable" in settings_ui
        and "model.requestAppListPermission()" in settings_ui,
    )

    check("全部被读源文件存在且非空（缺失不回空串假绿）",
          not MISSING, "; ".join(MISSING[:5]))
    print()
    if FAIL:
        print(f"FAILED {len(FAIL)}: " + ", ".join(FAIL))
        return 1
    print("ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
