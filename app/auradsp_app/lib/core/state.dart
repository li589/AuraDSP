/*
 * state.dart — AppModel：主 isolate 侧的应用状态
 *
 * 职责：持有音频 isolate（唯一 auradsp_handle 所有者），把消息协议翻译为
 * 可观察状态；viz 高频数据走独立 ValueNotifier（30fps），避免整页重建。
 */
import 'dart:async';
import 'dart:convert' show jsonDecode, utf8;
import 'dart:io';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show Color, Locale;
import 'package:flutter/scheduler.dart';

import '../engine/audio_isolate.dart';
import '../engine/isolate/hrtf_payload.dart';
import '../engine/local_channel_policy.dart';
import '../engine/viz/viz_hub.dart';
import '../platform/port/system_monitor.dart';
import '../platform/port/audio_devices.dart';
import '../platform/port/linux_audio.dart';
import 'debug/debug_trace.dart';
import 'effect_registry.dart';
import 'plugins/plugin_scan_dirs.dart';
import 'nav.dart';
import '../engine/auradsp_ffi.dart' show ParamId, AuraDspLib, VizBands;
import '../engine/debug_log.dart';
import '../engine/head_tracker.dart';
import '../platform/platform_profile.dart';
import '../platform/port/app_icon.dart';
import '../platform/port/audio_capture.dart';
import '../platform/port/plugin_dirs.dart';
import '../platform/port/registry.dart';
import '../platform/port/root_effect.dart';
import '../platform/port/shizuku.dart';
import '../platform/port/system_fx.dart';
import '../platform/port/test_source.dart';
import '../platform/port/window.dart';
import '../platform/port/windows_system.dart';
import 'android_processing_mode.dart';
import 'config.dart';
import 'io/builtin_dirs.dart';
import 'notice.dart';
import 'audio_modes.dart';
import 'eel_slider_parser.dart';
import 'liveprog/compile_tracker.dart';
import 'plugins/plugin_manager.dart';
import 'error_sink.dart';
import 'io/resource_gate.dart';
import 'param_schema.dart';
import 'hrtf_profile.dart';
import 'milkdrop_path_policy.dart';
import 'path_memory.dart';
import 'ports/null_ports.dart';
import 'presets.dart';
import 'session_memory.dart';
import 'vaio_boot_guard.dart';
import 'vaio_reboot_state.dart';
import 'state/engine_connect_retry.dart';
import 'theme.dart';
import 'visualizer_types.dart';
import '../l10n/gen/app_localizations.dart';

part 'state/state_models.dart';
part 'state/state_core.dart';
part 'state/state_events.dart';
part 'state/state_session.dart';
part 'state/state_chain.dart';
part 'state/state_effects.dart';
part 'state/state_eq.dart';
part 'state/state_audio_modes.dart';
part 'state/state_audio_pipeline.dart';
part 'state/state_audio_linux.dart';
part 'state/state_audio_android.dart';
part 'state/state_vb_asio.dart';

// ---- 文件地图（2026-10-22 P0-P6 拆分）----------------------------------
//
// 入口（本文件）= 实例字段 + 构造/dispose + 留类 static + 少量核心方法。
// 按域拆分的 part 文件统一用 `extension Xxx on AppModel`（同库作用域，
// 实例调用 / tear-off / 跨 part 互调均解析不变）：
//
//   state_models.dart       6 个数据类 + ParamDefaults（纯顶层声明）
//   state_core.dart         引擎命令原语 / 强类型参数访问 / 乐观镜像 /
//                           isolate 生命周期 / 测试钩子
//   state_events.dart       isolate 事件路由（_onMessage 全量 case）/
//                           同因事件去重 / 组件延迟探测
//   state_session.dart      会话回放 / 预设脏跟踪 / 防抖自动保存 /
//                           主题本地化 / 自定义目录 / 采样率
//   state_chain.dart        处理链 stage/组/顺序 / 立体声链 / Liveprog /
//                           卷积/VDC/DDC / 低音斜坡
//   state_effects.dart      ~150 个同构效果 setter（comp/ddc/bass/
//                           spatial/reverb/gate/dyneq/loudness/...）
//   state_eq.dart           EQ 网格/曲线/预设 + 引擎响应探测 +
//                           EQ 静态助手（顶层函数/常量）
//   state_audio_modes.dart  音频模式/管线/设备枚举/VAIO 驱动/ASIO 注册/
//                           System APO 运维
//   state_vb_asio.dart      Voicemeeter 桥总线/插件组 + ASIO 驱动 +
//                           VAIO 输出端点
//
// 两条 extension 铁律（踩坑沉淀，改动前必读）：
//   1. notifyListeners() 是 ChangeNotifier @protected——extension 非子类
//      不可直呼，迁出方法统一改调类体内转发 _notifyUi()。
//   2. extension 作用域不含被扩展类型的 static 成员——纯函数/常量助手
//      放 part 文件顶层；对外 static（外部 AppModel.xxx 调用）留类体，
//      extension 内引用加 AppModel. 限定。

/// WP1：混响卡 curated 预设（按听感排序，标签复用 reverbPreset0..7）。
/// 引擎 `reverb.preset` 的真实 ID；非 curated 旧会话值走 legacy chip。
const List<int> kReverbCuratedPresets = [5, 3, 1, 2, 9, 7, 11, 15];

class AppModel extends ChangeNotifier {
  final HeadTracker _headTracker = HeadTracker();

  /// RV18-APP-05：头追启动代际。start 回调只认领自己那一代的失败，
  /// 被后发 start 取代的先发者返回 false 不得关掉已成功的头追。
  int _headTrackerStartGen = 0;

  /// 平台端口（组合根在 main.dart 注入；测试/缺省走 core/ports/null_ports）。
  final PluginDirsPort pluginDirs;
  final RegistryPort registry;
  final WindowsSystemPort windowsSystem;
  final WindowPort window;

  /// 无 Root 捕获端口（Android M-A3）；其余平台是 NullAudioCapture。
  final AudioCapturePort audioCapture;

  /// 系统全局效果端口（session 0 DynamicsProcessing）；其余平台空实现。
  final SystemFxPort systemFx;

  /// 测试源直通播放端口（Android：本地引擎无输出）；其余平台空实现
  /// （桌面端仍走 isolate 本地渲染）。
  final TestSourcePort testSource;

  /// 原生音频设备枚举端口（Linux ALSA）；其余平台空实现。
  final AudioDeviceEnumPort audioDevices;

  /// Linux 退出清理端口（虚拟 sink 卸载）；其余平台空实现。
  final LinuxAudioPort linuxAudio;

  /// 系统监听实现工厂（Windows/Linux 监听器装配）。
  final SystemMonitorFactory systemMonitorFactory;

  /// Shizuku 端口（B5b）；其余平台空实现。
  final ShizukuPort shizuku;

  /// Root 经典模式效果 attach 端口（B5c）；其余平台空实现。
  final RootEffectPort rootEffect;

  /// 会话列表应用图标端口（A-05 第 9 轮）；其余平台空实现。
  final AppIconPort appIcon;

  /// 四模式可用性探测快照（B5b）。默认全不可用，探测回来后覆盖。
  ModeProbeResult androidModeProbe = const ModeProbeResult();

  /// Shizuku 模式「当前出声应用」快照（会话表）。
  List<ShizukuSession> shizukuSessions = const <ShizukuSession>[];

  /// 会话列表应用图标缓存（包名 → PNG；仅获得应用列表权限后填充）。
  Map<String, Uint8List> appIcons = const <String, Uint8List>{};

  /// 设备是否存在 / 是否已授予「获取应用列表」权限。
  bool appListPermissionAvailable = false;
  bool appListPermissionGranted = false;
  final Set<String> _appIconInFlight = <String>{};

  /// 捕获态订阅（原生侧推回来的起停/异常）。
  StreamSubscription<CaptureStatus>? _captureSub;

  /// 声场展宽的引擎侧安全上限。
  /// libjamesdsp 的展宽在 mix=1.0 时执行 `band - centre`（中置完全剥离），
  /// 单声道内容会直接归零（表现为"拉满几乎没声音"）。UI 0..100% 线性映射到
  /// 引擎 0..0.75，既保留可感知的展宽，又不会把人声剥空。
  /// 声场展宽的引擎满量程（UI 0..1 → 引擎 0..本值）。
  ///
  /// 此前这里是 `static const = 0.75`，config 里的同名字段被持久化、被单测断言，
  /// 却从未参与换算——改 config.json 对听感零影响。现在直接读 config。
  /// 引擎侧上限仍是 1.0（vendor mix=1.0 会走 band-centre 中置全剥离导致静音），
  /// 故这里夹到 1.0 以内。
  double get stereoWidenMax => config.stereoWidenMax.clamp(0.0, 1.0);

  SendPort? _toIso;
  Isolate? _iso;

  // 引擎连接与状态
  EngineConn conn = EngineConn.connecting;
  String? fatalMsg;
  EngineInfo? info;

  /// 输出设备当前实际采样率（设备切换/回落后由 outputInfo / vaiostatus 刷新）。
  /// 与 [engineRate] 可能不同：本地捕获链输出设备拒绝引擎率回落原生率时，
  /// 引擎仍按 engineRate 处理，泵写设备前重采样。
  int get outputDeviceRate {
    if (vaioActive) {
      final sr = (vaioInfo['sr'] as num?)?.toInt() ?? 0;
      if (sr > 0) return sr;
    }
    final negotiated = info?.deviceRate ?? 0;
    if (negotiated > 0) return negotiated;
    if (PlatformProfile.supportsAppAudioCapture) return kAndroidCaptureRate;
    // 与历史口径一致：info 未到 → 48000 占位；info 到了但设备率为 0（降级
    // 就绪）→ 如实回 0，UI 据此展示无设备态。
    return info == null ? 48000 : 0;
  }

  /// DSP 采样率（插件延迟、IR 时长等「样本 → 毫秒」换算的唯一依据）。
  /// 本地捕获链输出设备回落原生率时仍按引擎率换算；VAIO 桥激活时
  /// 桥内引擎按物理输出 mix 率运行（status.sr），优先该真值。
  int get deviceRate => engineRate;

  /// EQ 建模必须使用的采样率：协商后的实际引擎采样率。
  ///
  /// `config.sampleRate` 只是发给设备的请求值，设备可能拒绝并回退到原生采样率。
  /// 频率网格、曲线钳位和响应探针都必须用实际值，否则三者在不同的采样率假设下
  /// 各自为政。info 尚未就绪时暂时用配置值，`ready` 事件到达后会按实际值重建。
  int get engineRate {
    if (vaioActive) {
      final sr = (vaioInfo['sr'] as num?)?.toInt() ?? 0;
      if (sr > 0) return sr;
    }
    final negotiated = info?.engineRate ?? 0;
    if (negotiated > 0) return negotiated;
    final dev = info?.deviceRate ?? 0;
    if (dev > 0) return dev;
    // P3（2026-12-06）：Root 模式下 DSP 跑在效果 HAL 进程，引擎实际按
    // 系统会话的率在处理（可能被系统换到 44.1k/96k）。会话遥测是唯一
    // 真值，必须先于平台常量判定——否则「已按 96k 处理」时界面仍报 48k。
    // 遥测只可能在 Android Root attach 期间存在，其它平台恒 null。
    final session = sessionRate;
    if (session != null) return session;
    // Android 无本地设备且引擎强制 48k（见 audio_isolate 的建引擎分支）。
    if (PlatformProfile.supportsAppAudioCapture) return kAndroidCaptureRate;
    return config.sampleRate > 0 ? config.sampleRate : 48000;
  }

  int engineState = 0; // 0=bypass 1=processing 2=error

  /// 音频路径延迟（ms）：输出设备缓冲段。唯一来源 = ready 事件的
  /// `bufferFrames / deviceRate`（2026-12-21 拆分）；**不再**存引擎链路值。
  /// DSP 核心链延迟走 engineCoreLatencyMs，插件走 pluginChainLatencyMs。
  double pathLatencyMs = 0;

  /// 引擎核心链延迟（ms）：`auradsp_get_latency_ms()` 的唯一镜像。
  /// 由 ready/state 事件写入；**是总延迟的核心部分**，不是“音频路径”。
  double engineCoreLatencyMs = 0;

  /// 引擎分组件延迟（ms）：`auradsp_get_component_latency_ms()` 的单源表。
  /// 卡片直接读本表；脉冲探针仅保留为独立校验工具。
  final Map<String, double> engineComponentLatencyMs = {};

  bool get hasEngineComponentLatency => engineComponentLatencyMs.isNotEmpty;

  /// 设备缓冲段毫秒值（一个 endpoint buffer 的上界）。没有真实设备时 0。
  double get deviceBufferLatencyMs {
    final frames = info?.bufferFrames ?? 0;
    final rate = info?.deviceRate ?? 0;
    if (frames <= 0 || rate <= 0) return 0.0;
    return frames / rate * 1000.0;
  }

  /// 端到端总延迟（ms）= 设备缓冲路径 + (引擎核心 + 插件)。
  /// 旁路/电源关闭时算法链不参与输出，fullChainLatencyMs 归零，只余路径。
  double get latencyMs => pathLatencyMs + fullChainLatencyMs;
  bool playing = false;
  // 频谱门：进程内 playing 或 VB/ASIO/VAIO 桥活着都算 live。
  // Linux 的 virtual/driver 模式没有「播放音源」，音频来自 PA 采集
  // （linuxCaptureActive，由 linuxstatus 事件回推）；漏掉这一路会让频谱卡
  // 与可视化舞台误判空闲，而电平表/峰值仍在跳动（2026-11-02 实测）。
  // sysapo 同理：音频在 audiodg 内流经、本地管线不跑，活体信号是
  // telemetry 座位（apoEngineActive）；漏掉这一路主页频谱与可视化舞台
  // 在 APO 真处理时恒判空闲（2026-11-11 真机验收实报，与 11-02 同型）。
  // Windows 捕获链（WASAPI 入×WASAPI 出）同理：音频走本地引擎、
  // 活体信号是 capturestatus 回推的 captureActive；漏掉这一路时
  // 电平在跳、viz 频谱在流，频谱卡与舞台仍恒判空闲（2026-12-02
  // 真机实报，同型第三例；回归测试 live_spectrum_gate_test 钉住）。
  bool get liveSpectrum =>
      playing ||
      vbActive ||
      asioActive ||
      vaioActive ||
      linuxCaptureActive ||
      apoEngineActive ||
      // M-A3：Android 无 Root 捕获在跑 = 音频确实在经引擎流动。漏掉这一路时
      // 电平表与频谱恒判空闲（viz 轮询被这条闸门挡住），看起来像"抓不到声音"。
      captureOn ||
      captureActive ||
      // Root 经典模式（B5c）：DSP 在效果 HAL 进程，本地 isolate 没有音频；
      // viz 由 HAL 反向上行（viz.frame）。漏掉这一路时电平在跳、频谱却在
      // 流数据到达后仍判空闲（2026-12-04 真机实报）。
      rootEffectAttached;
  // 四态显示口径（右上徽标/主页 hero 共用）：engineState==0 混了"用户旁路"与
  // "无源空闲"，以前一刀切标"旁路"，导致开关 OFF 却处处显示旁路。拆开：
  // 开关开→旁路；开关没开但引擎报 0→空闲；引擎 1→看有没有活数据。
  EngineDisplay get engineDisplay {
    if (engineState == 2) return EngineDisplay.error;
    if (systemFxAttached) return EngineDisplay.processing;
    if (bypass) return EngineDisplay.bypass;
    // Root 经典模式本地引擎不接线（engineState 恒 0），显示口径以效果
    // attach + HAL viz 活体为准，不能把真实处理标成空闲。
    if (engineState == 0 && !rootEffectAttached) return EngineDisplay.idle;
    return liveSpectrum ? EngineDisplay.processing : EngineDisplay.idle;
  }

  bool bypass = false;
  String sourceKind = ''; // '' | 'tone' | 'pink' | 'file'
  String sourcePath = ''; // 文件源路径（isolate 重启后重推音源用；tone/pink 为空）
  // 第四十四轮 S4：波形生成参数与文件传输态。sourcePath 在
  // 切到波形源后保留（已加载文件不卸载，测试页可切回续播）；
  // sourcePaused/sourcePosRatio 由 isolate 的 sourcepos 回执
  // 驱动（本地真游标/桥墙钟估算），UI 只读呈现。
  String waveShape = 'sine'; // 'sine' | 'square' | 'triangle'
  double waveFreq = 440;
  bool waveSweep = false;
  bool sourcePaused = false;
  double sourcePosRatio = 0;
  // WASAPI 输出缺失（默认端点被独占/幽灵）：isolate 降级就绪的报错原文；
  // 非空即降级态（引擎照跑，VB/ASIO 不受影响），进程内试音等重试恢复。
  String wasapiError = '';
  String sourceExt = ''; // 文件源扩展名（小写无点，如 'mp3'/'wav'；非文件源为空）

  /// Android 直通测试源：文件进度轮询与起播代际（防止旧起播结果
  /// 覆盖新状态）。桌面端不使用。
  Timer? _testSourcePollTimer;
  int _testSourceGen = 0;

  /// 桌面 isolate 测试源请求代际。每次 setSource（含 stop/换源）递增，
  /// 与仅用于可视化过滤的 [_vizGeneration] 分开；playing/sourcepos/
  /// sourceStartFailed 必须匹配当前值，旧源失败不得回滚新源。
  int _sourceReqId = 0;

  // P3: 全链路数据驱动参数体系：强类型 Spec 动态存储与访问器
  final Map<String, dynamic> _paramValues = {};

  // 参数镜像（engine 侧真相，UI 只做回显与乐观更新）
  bool bassOn = false, eqOn = false, limiterOn = true;
  double limiterReleaseMs = ParamDefaults.limiterRelease;
  double limiterThreshold = ParamDefaults.limiterThreshold;
  bool limiterLink = ParamDefaults.limiterLink;
  bool limiterLookahead = ParamDefaults.limiterLookahead;
  double bassGain = ParamDefaults.bassGain,
      stereoMix = ParamDefaults.stereoMix,
      postGain = ParamDefaults.postGain,
      inputGain = ParamDefaults.inputGain,
      inputBalanceL = ParamDefaults.inputBalanceL,
      inputBalanceR = ParamDefaults.inputBalanceR;
  int reverbPreset = -1;
  int channelsMode = 0;
  // [channels.upmix_fill] 矩阵模式下是否将立体声铺满未使用声道。
  // 2026-11-07 出厂默认改 0：未使用声道保持静默，需要时用户显式打开。
  int channelsUpmixFill = 0;
  int channelsCount = 2;
  int channelsCountMode = 0; // 0=自动, 1=手动
  int channelsLayout = 0; // 恒 0 = legacy(7.1)；5.1.2 已移除，字段仅为会话/配置兼容保留
  // 音频处理模式 id（AudioModes.optionsFor(currentOs) 取值；'auto' 表跟随当前引擎）。
  // 引擎接线待后续版本，当前仅持久化 + UI 展示。
  String audioMode = 'auto';
  // VB-Callback 桥状态（isolate 回推；inactive 时为空）。
  bool vbActive = false;
  Map<String, dynamic> vbInfo = {};

  /// 第四十五轮 S3：VB 回调协商出的每组声道能力（桥 status 的
  /// negNbo 折算：每总线恒 8 宽 → 有整总线即 8）。null = 尚未
  /// 协商/桥未运行。属系统监听的事实面：变化经 vbstatus 事件
  /// 到达，与设备 formatChanged 同级触发声道能力重算。
  int? vbNegotiatedCh;

  /// 当前可见页（shell 维护；P0-1 IndexedStack 保活后，页面定时器与高频
  /// 可视化消费点据此门控）。R2（2026-10-23）：改为 ValueNotifier——离屏页
  /// 30fps 高频消费点（频谱/电平/各级电平表）订阅它，仅在对应页可见时
  /// 才订阅数据通知器（IndexedStack 保活 = 离屏页仍在树上，SDK 实证全子
  /// 节点仍参与 layout，纯 VLB 消费点会随数据 30fps 重建）。
  final visiblePage = ValueNotifier<AppPage>(AppPage.home);

  /// 可视化「仅视效」沉浸档：shell 据此折叠左栏导航与顶栏，
  /// 让视效舞台真正铺满整个应用窗口。
  final visualizerImmersive = ValueNotifier<bool>(false);

  /// M-14（2026-12-21）：可视化页「仍有内层可退」（抽屉 / 底栏菜单 / 非还原
  /// 显示档）。外壳 PopScope 只在它为 false 时接管返回键，避免同一根路由上
  /// 两个 PopScope 叠吞：此前壳的回调先跑，抽屉开着也直接切回默认页。
  final visualizerInnerBack = ValueNotifier<bool>(false);

  /// 可视化配置唯一真相源（2026-10-31）：风格/配色/动态参数/歌词源等。
  /// 挂 AppModel 而不是页面私有状态，才能同时进入
  /// 「预设系统（ParamRegistry.visualizer 节）+ 会话记忆 + config.json」。
  late final ValueNotifier<VisualizerConfig> visualizerConfig;

  /// 唯一写入口：同步 config 落盘 + 主隔离通知 + 防抖会话保存。
  /// [persistConfig] 仅会话回放/预设应用批量写时置 false，避免逐项写盘。
  /// [sanitizeMilkdropPath] 用于 config/session 加载端：非法 MilkDrop 路径
  /// 立即清空，再按调用方要求覆盖写回。
  ///
  /// config.json 写盘做 300ms 防抖（2026-10-31 审查修复）：抽屉滑块拖动
  /// 每秒触发 ~60 次，旧实现每次同步全量 JSON 写主线程；一次预设切换也会
  /// 因 14 个 spec 连写 14 次。会话记忆已有防抖兜底，这里合并为一次写盘。
  Timer? _vizConfigSaveTimer;

  VisualizerConfig sanitizeLoadedVisualizerConfig(VisualizerConfig loaded) {
    final raw = loaded.milkdropPresetPath;
    if (raw == null) return loaded;
    if (raw.isEmpty) {
      return loaded.copyWith(clearMilkdropPresetPath: true);
    }
    if (MilkdropPathPolicy.isTrusted(
      raw,
      allowedFiles: PathMemory.milkdropFiles(),
      allowedDirs: PathMemory.milkdropDirs(),
    )) {
      return loaded;
    }
    dbgLog('visualizer: scrubbed untrusted loaded MilkDrop preset path: $raw');
    return loaded.copyWith(clearMilkdropPresetPath: true);
  }

  void setVisualizerConfig(
    VisualizerConfig next, {
    bool persistConfig = true,
    bool sanitizeMilkdropPath = false,
  }) {
    final target = sanitizeMilkdropPath
        ? sanitizeLoadedVisualizerConfig(next)
        : next;
    if (config.visualizerConfig == target) return;
    config.visualizerConfig = target;
    visualizerConfig.value = effectiveVisualizerConfig(target);
    _persistVisualizerConfig(persistConfig);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 全局档复位（审查 F5，user 裁定 2026-11-25）：只把调谐参数回
  /// 出厂——调谐字段口径 = [VisualizerStyleOverride] 的 10 字段
  /// （配色/灵敏度/衰减/重力/频段数/线宽/辉光/网格/峰值/dB 刻度）；
  /// 风格、歌词（开关/双语/来源）与 MilkDrop 预设选择保留当前值，
  /// 不再连带跳回 bars。各风格覆盖不动（按档复位不变）。
  void resetVisualizerTuningToDefaults() {
    final cur = config.visualizerConfig;
    setVisualizerConfig(
      VisualizerConfig(
        style: cur.style,
        showLyrics: cur.showLyrics,
        showTranslation: cur.showTranslation,
        lyricsSource: cur.lyricsSource,
        milkdropPresetPath: cur.milkdropPresetPath,
      ),
    );
  }

  void _persistVisualizerConfig(bool persistConfig) {
    if (persistConfig && !_isReplayingSession) {
      _vizConfigSaveTimer?.cancel();
      _vizConfigSaveTimer = Timer(const Duration(milliseconds: 300), () {
        _vizConfigSaveTimer = null;
        ConfigManager.save(config);
      });
    }
  }

  /// 生效配置（2026-11-23 user 裁定）：全局为底，当前风格的覆盖
  /// 表只替换调参字段（配色/灵敏度/衰减/重力/柱数/线宽/辉光/
  /// 网格/峰值/dB 刻度）；风格、歌词与 MilkDrop 路径恒归全局。
  /// [visualizerConfig] 通知器发布的恒为生效值，消费端无感。
  VisualizerConfig effectiveVisualizerConfig(VisualizerConfig global) {
    final entry = config.visualizerPerStyle[global.style.id];
    if (entry == null) return global;
    return entry.applyTo(global);
  }

  /// 当前风格是否存在单独覆盖（抽屉「当前预设」档状态显示）。
  bool get visualizerHasStyleOverride =>
      config.visualizerPerStyle.containsKey(config.visualizerConfig.style.id);

  /// 以生效值为基底的整份编辑写回全局（审查 Dart-F2，2026-11-24）：
  /// [edited] 相对改前生效值变化了的字段才施加到原始全局，其余
  /// 字段保持原始全局——防止当前风格的覆盖值被整份快照烤进全局
  /// 存储（旧 param_schema setter 与抽屉全局档的共同病灶）。抽屉
  /// 全局档、param_schema 全部 viz setter、页面单字段开关共用。
  void applyVisualizerEdit(VisualizerConfig edited) {
    final g = config.visualizerConfig;
    final before = effectiveVisualizerConfig(g);
    if (edited == before) return;
    var next = g;
    if (edited.style != before.style) {
      next = next.copyWith(style: edited.style);
    }
    if (edited.colorTheme != before.colorTheme) {
      next = next.copyWith(colorTheme: edited.colorTheme);
    }
    if (edited.sensitivity != before.sensitivity) {
      next = next.copyWith(sensitivity: edited.sensitivity);
    }
    if (edited.decayRate != before.decayRate) {
      next = next.copyWith(decayRate: edited.decayRate);
    }
    if (edited.gravity != before.gravity) {
      next = next.copyWith(gravity: edited.gravity);
    }
    if (edited.barCount != before.barCount) {
      next = next.copyWith(barCount: edited.barCount);
    }
    if (edited.lineWidth != before.lineWidth) {
      next = next.copyWith(lineWidth: edited.lineWidth);
    }
    if (edited.bloom != before.bloom) {
      next = next.copyWith(bloom: edited.bloom);
    }
    if (edited.showGrid != before.showGrid) {
      next = next.copyWith(showGrid: edited.showGrid);
    }
    if (edited.showPeaks != before.showPeaks) {
      next = next.copyWith(showPeaks: edited.showPeaks);
    }
    if (edited.showDbScale != before.showDbScale) {
      next = next.copyWith(showDbScale: edited.showDbScale);
    }
    if (edited.showLyrics != before.showLyrics) {
      next = next.copyWith(showLyrics: edited.showLyrics);
    }
    if (edited.showTranslation != before.showTranslation) {
      next = next.copyWith(showTranslation: edited.showTranslation);
    }
    if (edited.lyricsSource != before.lyricsSource) {
      next = next.copyWith(lyricsSource: edited.lyricsSource);
    }
    if (edited.milkdropPresetPath != before.milkdropPresetPath) {
      final requested = edited.milkdropPresetPath;
      final allowed = requested == null ||
          requested.isEmpty ||
          MilkdropPathPolicy.isTrusted(
            requested,
            allowedFiles: PathMemory.milkdropFiles(),
            allowedDirs: PathMemory.milkdropDirs(),
          );
      if (allowed) {
        next = next.copyWith(
          milkdropPresetPath: requested,
          clearMilkdropPresetPath: requested == null || requested.isEmpty,
        );
      } else {
        // 预设/参数注入的任意原生路径不生效；其他视觉字段仍应用。
        // RV22-APP-12：被拒不能只留日志——节计成功而用户无感知，
        // 必须 postNotice 明示该路径未生效。
        dbgLog('visualizer: rejected untrusted MilkDrop preset path: $requested');
        postNotice(l10n.milkdropPathRejected, level: NoticeLevel.warning);
      }
    }
    setVisualizerConfig(next);
  }

  /// 抽屉「当前预设」档写入口：把 [tuned] 与当前全局逐字段 diff
  /// 后稀疏记入当前风格覆盖表（只存改过字段，r64 裁定；diff 为
  /// 空则该风格无覆盖）；全局域字段（歌词/MilkDrop 路径）若有
  /// 变化同步落全局。
  void setVisualizerStyleOverride(VisualizerConfig tuned) {
    final g = config.visualizerConfig;
    final sparse = VisualizerStyleOverride.diff(tuned, g);
    if (sparse.isEmpty) {
      config.visualizerPerStyle.remove(g.style.id);
    } else {
      config.visualizerPerStyle[g.style.id] = sparse;
    }
    // RV22-APP-12：override 写入口与 applyVisualizerEdit 同过策略，
    // 不留绕过 isTrusted 的直写口（唯一调用方是 UI 抽屉，但不变量
    // 不能靠调用方自律）。被拒时保留旧路径、其余字段照常同步。
    var milkdropPath = tuned.milkdropPresetPath;
    if (milkdropPath != g.milkdropPresetPath &&
        milkdropPath != null &&
        milkdropPath.isNotEmpty &&
        !MilkdropPathPolicy.isTrusted(
          milkdropPath,
          allowedFiles: PathMemory.milkdropFiles(),
          allowedDirs: PathMemory.milkdropDirs(),
        )) {
      dbgLog(
        'visualizer: rejected untrusted MilkDrop preset path: $milkdropPath',
      );
      postNotice(l10n.milkdropPathRejected, level: NoticeLevel.warning);
      milkdropPath = g.milkdropPresetPath;
    }
    if (tuned.showLyrics != g.showLyrics ||
        tuned.showTranslation != g.showTranslation ||
        tuned.lyricsSource != g.lyricsSource ||
        milkdropPath != g.milkdropPresetPath) {
      config.visualizerConfig = g.copyWith(
        showLyrics: tuned.showLyrics,
        showTranslation: tuned.showTranslation,
        lyricsSource: tuned.lyricsSource,
        milkdropPresetPath: milkdropPath,
        clearMilkdropPresetPath: milkdropPath == null,
      );
    }
    visualizerConfig.value = effectiveVisualizerConfig(config.visualizerConfig);
    _persistVisualizerConfig(true);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 当前风格恢复跟随全局（删除其覆盖表条目）。
  void clearVisualizerStyleOverride() {
    if (config.visualizerPerStyle.remove(config.visualizerConfig.style.id) ==
        null) {
      return;
    }
    visualizerConfig.value = effectiveVisualizerConfig(config.visualizerConfig);
    _persistVisualizerConfig(true);
    _notifyUi();
    scheduleAutoSave();
  }

  // VB 总线掩码（bit g=第 g 条总线进 DSP；落盘，进桥时下发；CHANGE 重建不丢）。
  // 出厂只开 A1/A2：未开的路不建引擎句柄（按需开路再建）。
  int vbBusMask = 0x03;
  // 按路插件处理掩码（bit g=组 g 总线吃插件链；落盘，进桥时下发）。
  int vbPluginGroupMask = 0x03;
  // 路开关在途状态（2026-11-07 异步化）：g → 目标 on/off。
  // 点击即入表（UI 立刻显示加载/释放动画并暂禁重复点击），
  // 心跳 routeState 到达目标（开=2 / 关=0）后清除；超时兜底防永久锁死。
  final Map<int, bool> vbRoutePending = <int, bool>{};
  final Map<int, int> vbRoutePendingAt = <int, int>{};
  // v2 按路编辑器目标总线（会话级，不落盘）。
  // 取值：kVbRouteUnselected(-2)=未选择（初值；v3.3 已撤除「全部」，
  // 本值不承载任何合法路语义）；0-7=具体路；-1=无有效选中路。
  // 插件页「打开界面」按钮跟随此值路由；选中路失效时由
  // _fallbackVbPluginEditorGroup() 回落到最低有效路。
  int vbPluginEditorGroup = kVbRouteUnselected;

  /// 插件页下拉的有效路掩码 = 通道开着 且 插件勾选
  /// （busMask 关的组整组直通不进引擎，调参不上流；复选框关的组链级停跑）。
  int get vbEffectiveRouteMask => vbBusMask & vbPluginGroupMask & 0xFF;
  // ASIO 常驻桥状态（04 桥；isolate 回推，与 VB 桥互斥——一次只跑一个后端）。
  bool asioActive = false;
  Map<String, dynamic> asioInfo = {};

  /// 已为哪个汇端点 id 触发过一次设备表重扫（虚拟 ASIO 端点名解析
  /// 用；同一 id 只扫一次，避免遥测心跳把扫描打成循环）。
  String asioSinkRefreshedFor = '';
  // asio_detect 驱动清单（isolate 回推；[{name,dll,clsid}]，name 为 UTF-8 显示名）。
  List<Map<String, String>> asioDrivers = [];
  String asioDriversNote = ''; // 桥缺失/无驱动时的原因（设置页展示）
  // AuraVAIO 桥状态（01 桥；isolate 回推，与 VB/ASIO 互斥）。
  bool vaioActive = false;
  // VAIO 崩溃断路器（第六轮用户裁定）：构造期消费到「上一会
  // 话带着在跑的桥非正常结束」标记时为 true，本次跳过 VAIO
  // 自动起桥（一次性）；用户手动选 VAIO 即解除（见
  // vaio_boot_guard.dart 与 setAudioMode）。
  bool vaioBootGuardTripped = false;
  // 断路器跳过通知只发一轮（isolate 重启会重复进 ready 处理）。
  bool _vaioGuardNoticeShown = false;
  // 管线本地捕获链状态（全接线，isolate capturestatus 回推；
  // 与三桥互斥，是管线类别内子状态而非第四种 audioMode）。
  bool captureActive = false;
  String captureNote = '';
  // _captureCommand 最近一次拒绝起链的原因（'feedback' /
  // 'vaio-missing'，state_audio_modes.dart 消费）：调用方据此
  // 选提示文案，成功时清零。扩展不能声明字段，故落主类。
  String? captureBlockReason;
  // S5a（ADR-012 D-5）：Linux 两模式状态（isolate 的 linuxstatus 事件回推，
  // 设置页据此渲染可用性与提示，不拿它当错误态）。
  bool linuxCaptureActive = false;
  bool linuxVirtualSink = false;
  bool linuxDriverLoaded = false;
  String linuxModeNote = '';
  /// 默认 sink 的真实声道数（2/4/6/8；2026-12-08 补线）。0 = 尚未探测到
  /// （首启早于首次 linuxstatus），此时能力计算返回 null、由泵的 devCh
  /// 喂入。它同时是输出流协商宽度的状态侧真值，供声道卡与模式卡展示
  /// 「系统当前给的是几声道」——此前 Linux 完全无处查看该事实。
  int linuxDefaultSinkChannels = 0;
  // Batch 1 (B1-T4)：非本地音频设备输出平台（Android）后端状态，避免借用
  // wasapiError 展示误导性的 WASAPI 报错。
  String androidBackendState = '';

  /// 引擎句柄地址（Android 捕获泵借用的那个指针；0 = 引擎尚未就绪）。
  /// 生命周期仍归 isolate：本字段只读，只用于传给原生泵。
  int engineHandle = 0;

  /// Android 无 Root 捕获是否在跑（M-A3）。真源在原生侧，这里只是镜像：
  /// 起停与异常都经 [AudioCapturePort.changes] 回写。
  bool captureOn = false;

  /// 独占静音是否在生效（媒体压零 + 通知流输出）。原生在铃声切静音/
  /// 振动时会自行解除并推送 exclusive=false，此处只跟随原生真值。
  bool captureExclusive = false;

  /// Root 经典模式的效果 attach 是否生效（B5c）。效果实例跑在效果
  /// HAL 进程，这里只是句柄存在性的镜像，供电源开关与 UI 使用。
  bool rootEffectAttached = false;

  // ---- HAL 会话状态遥测（P3，2026-12-06） -------------------------------
  //
  // HAL 在命名参数 `session.state` 里以 40 字节定长小端上报「系统会话
  // 到底按什么在跑」（状态 / 原因 / 处理采样率 / 数据面宽度 / 声道模式 /
  // 参数回放结果，见 core/android/hal/include/registrar/Engine.h）。
  // 此前 App 侧只能靠常量猜：engineRate 恒 48k、displayChannelCount 恒
  // 2 声道——系统换采样率或旁通会话时，设置页在说谎。
  // 这里只存「最近一次**成功解析**值」的镜像；读取路径、节流与解析都在
  // state_audio_android.dart（轮询），非 Root 平台永不写入。

  /// 最近一次成功解析的会话遥测；null = 未知（非 Root / 尚未读到 /
  /// 已 detach）。解析失败时调用方保持旧值，不清零。
  AndroidSessionState? _sessionTelemetry;

  /// 遥测轮询节流计数器（每 N 个 viz tick 读一次，见
  /// state_audio_android.dart 的 `_rootSessionPollEveryTicks`）。
  int _rootSessionPollTick = 0;

  /// 遥测读取在途闸门：HAL 参数通道是跨进程调用，不允许请求堆叠。
  bool _rootSessionPollInFlight = false;

  /// 遥测是否可当「真实值」采用：Root 两模式（经典/增强）且已读到。
  /// 其余情况（Rootless / 系统全局 / 桌面 / 未 attach）恒 false——
  /// 非 Android 平台与 Rootless 行为因此零变化。
  bool get _rootSessionTrusted =>
      _sessionTelemetry != null &&
      (AndroidProcessingMode.fromId(audioMode)?.requiresRoot ?? false);

  /// HAL 会话处理状态：0=processing 1=pass_through 2=degraded
  /// 3=rebuilding；null = 未知（非 Root / 未读到）。
  int? get sessionState =>
      _rootSessionTrusted ? _sessionTelemetry!.state : null;

  /// 上一状态的成因码：0=none 1=unsupported_width 2=rate_out_of_range
  /// 3=engine_reject 4=geometry_mismatch；null = 未知。
  int? get sessionReason =>
      _rootSessionTrusted ? _sessionTelemetry!.reason : null;

  /// 系统会话**处理**采样率（Hz，HAL open 值）。0（未上报）= 未知 → null。
  int? get sessionRate {
    if (!_rootSessionTrusted) return null;
    final r = _sessionTelemetry!.rate;
    return r > 0 ? r : null;
  }

  /// 系统会话数据面宽度（声道数）。0（未上报）= 未知 → null。
  int? get sessionChannels {
    if (!_rootSessionTrusted) return null;
    final c = _sessionTelemetry!.channels;
    return c > 0 ? c : null;
  }

  /// 系统会话声道模式：0=矩阵 1=离散；null = 未知。
  int? get sessionMode => _rootSessionTrusted ? _sessionTelemetry!.mode : null;

  /// HAL 回放失败的参数条数（0 = 全部回放成功）；null = 未知。
  int? get sessionReplayFailed =>
      _rootSessionTrusted ? _sessionTelemetry!.replayFailed : null;

  /// 会话数据面宽度按显示口径归桶（2/4/6/8）后的值；null = 无真实值。
  int? get _rootSessionDisplayChannels {
    final c = sessionChannels;
    return c == null ? null : AndroidSessionState.normChannels(c);
  }

  /// 系统全局效果（session 0 DynamicsProcessing）是否已 attach
  /// （2026-12-04）。DSP 在 audioserver 就地处理，本进程无音频流。
  bool systemFxAttached = false;

  /// 系统全局模式的参数同步定时器/签名（只在 attach 期间跑）。
  Timer? systemFxSyncTimer;
  String? _systemFxSignature;

  /// 进入系统全局模式时被自动关闭的效果启用快照（stage id → 进入前
  /// 是否启用）。该模式只映射 均衡/低音/压限/限制器，其余效果卡的开关
  /// 置灰；这里把它们真正关掉，离开该模式时按快照恢复（2026-12-04
  /// user 实报：开关置灰后底层仍开着，没有自动关闭）。
  Map<String, bool>? _systemFxEffectSnapshot;

  /// 系统全局模式（session 0 DynamicsProcessing）可映射的卡片 id。
  /// 其余卡片在该模式下开关置灰；进入该模式时会真正关闭这些效果
  /// （_systemFxEffectSnapshot 记录进入前状态，离开时恢复）。
  static const Set<String> systemFxSupportedCards = {
    'input', // 输入增益 → DP input gain（预放大）
    'bass', // 低音增强 → EQ 低频段近似
    'comp', // 压限器 → 3 段 MBC 近似
    'eq', // 图形均衡 → 20 段 preEq
    'post', // 限制器/输出增益 → Limiter + preamp
  };

  /// Root 经典模式 viz 反向上行轮询器（2026-12-04）：DSP 在效果 HAL 进程，
  /// 本地 isolate 没有音频——attach 期间电平/频谱从 HAL 的 `viz.frame`
  /// 参数回读并投进同一条 viz 采纳路径；detach 即停。
  Timer? _rootVizPollTimer;
  bool _rootVizPollInFlight = false;

  /// R5（2026-12-06 审查）：上一帧 viz 的 seq。HAL 在旁通/重建失败时回静音帧
  /// （seq=0）且不主动清屏，同 seq 重复采纳会让旧频谱在清屏后复活。
  int _rootVizLastSeq = -1;

  /// Root 模式下 LiveProg 编译结果回读（HAL `liveprog.status`）：本地
  /// 引擎不编译脚本，不回读则 UI 永远停在「未应用/编译中」。
  Timer? _rootLpStatusTimer;

  /// 增强模式（B5d）UI 状态刷新定时器：对账本身在 Kotlin 守望线程里跑
  /// （后台安全），这里只在前台 2s 读一次原生缓存刷新显示；电源关/切模式即停。
  Timer? _rootEnhancedPollTimer;
  final Set<int> _rootEnhancedSessions = <int>{};
  bool _rootEnhancedUiTickInFlight = false;
  int _rootEnhancedUiTickSeq = 0;

  /// 「当前出声应用」会话表（Root 增强，设置页名单 UI 用）。
  List<RootSessionInfo> rootSessions = const <RootSessionInfo>[];

  /// 增强模式当前已接入的会话数（UI 显示「已接入 N 个应用」）。
  int get rootEnhancedSessionCount => _rootEnhancedSessions.length;

  /// 正在等系统授权框返回（已点开，尚未拿到结果）。
  bool _captureStarting = false;

  /// Android 起停/模式切换异步操作代际：切换模式或销毁时自增，过期回调不得写回状态。
  int _rootEffectOpGen = 0;
  int _systemFxOpGen = 0;
  int _captureOpGen = 0;
  bool _captureOrphanPending = false;

  /// Android 四模式探测代际（APP-29）：只采纳最新一次 refreshAndroidModeProbe 的结果。
  int _androidProbeGen = 0;

  /// 捕获「占用着」服务：已受理或正在受理。生命周期侧据此决定能不能停
  /// 保活服务——授权返回时 onActivityResult 早于 onResume，若把服务停掉，
  /// 刚开始的捕获会被一起掐死（真机实测：系统随后回调 onStop →
  /// projection_stopped）。
  bool get captureEngaged => captureOn || _captureStarting;

  /// 电源开关的显示真值（UI 唯一入口）：桌面 = 引擎非旁路；
  /// Android Rootless = 捕获真实在跑；Android Root（B5c）= 效果 attach
  /// 生效。不能用 !bypass 当 Android 的显示——bypass 默认 false，进程
  /// 每次重启都是"开"，而 MediaProjection 授权不可持久化/效果句柄随
  /// 进程消亡，真实处理并未恢复，开关会亮着却没有任何处理
  /// （2026-12-03 ACE6T 真机实报）。
  bool get powerOn {
    final mode = AndroidProcessingMode.fromId(audioMode);
    if (mode == AndroidProcessingMode.systemFx) return systemFxAttached;
    if (mode != null && mode.requiresRoot) return rootEffectAttached;
    if (!audioCapture.supported) return !bypass;
    return captureOn;
  }

  bool linuxDefaultIsVirtual = false;
  // 设备面板（设置页「设备」卡）展示：PulseAudio 默认输出与当前采集源。
  String linuxDefaultSink = '';
  String linuxCaptureSource = '';
  // 输出设备选择器数据源（LNX-REV-02，linuxstatus 探测回推）：
  // 全 sink 名单、各自声道宽度与人类可读描述；虚拟 sink 名供
  // UI 排除（选它作输出会构成反馈环）。
  List<String> linuxSinks = const [];
  Map<String, int> linuxSinkChannels = const {};
  Map<String, String> linuxSinkDescriptions = const {};
  String linuxVirtualSinkName = '';
  Map<String, dynamic> vaioInfo = {};
  // WIN-41（2026-12-28）：VAIO 输出端点回落状态（桥 status 解析）。
  bool vaioEndpointFallback = false;
  String vaioRequestedEndpoint = '';
  String vaioFallbackReason = '';
  String lastVaioFallbackKey = '';
  Map<String, dynamic> vaioDetectInfo = {};

  /// 桥失败通知去重锚（全面复审 S1，VAIO-5/ASIO-3）：桥状态以约
  /// 1s 节拍轮询回推，同一失败 note 只通知一次；桥恢复运行后清锚，
  /// 下一次失败可再通知。
  String lastVaioFailNote = '';
  bool? _lastVaioBridgeOutputVaio;

  /// 上次下发的捕获链载荷签名（APP1-23）：运行中 WASAPI↔VAIO
  /// 输出轴切换只改载荷不改合成链，靠签名变化触发 capturerestart。
  String? _lastCapturePayloadSig;
  String lastAsioFailNote = '';

  /// ASIO 驱动请求重置的热切换在飞标记（全面复审 S4 / ASIO-6）：
  /// asiostatus 心跳在桥清标志前会连报多帧 resetPending=1，此前
  /// 每帧都重发 asiorestart、桥被反复 stop/start。置位后等状态
  /// 回到 resetPending=0（或桥停）才允许下一次状态驱动重启。
  bool asioResetRestartInFlight = false;

  /// 等待下一次 vaiodetect 事件的完成器（安装/卸载后诚实校验用，
  /// 真机报告 2026-11-09 §2.2）；事件到达时由 state_events 完成。
  Completer<void>? vaioDetectWaiter;

  /// 最近一次 VAIO 安装/卸载「脚本报成功但复检不符」标记：通知层
  /// 据此改走未生效诚实文案（setVaioInstall/UninstallUnverified）。
  bool vaioActionUnverified = false;

  /// AuraVAIO 驱动已安装/卸载但需重启才完全生效（脚本退出码 8，
  /// 或 detect 报 rebootPending）。为真时驱动卡显「需要重启」并
  /// 置灰安装/卸载按钮，重启后由 detect 的 uptime 回推自动清除。
  bool vaioRebootPending = false;
  int vaioRebootUptimeMs = 0;

  // ADR-009 范式与细分项快捷 getter
  String get modeCategory => config.modeCategory;
  String get attachmentMode => config.attachmentMode;
  String get pipelineInput => config.pipelineInput;
  String get pipelineOutput => config.pipelineOutput;
  String get asioFlavor => config.asioFlavor;
  String get asioRenderEndpoint => config.asioRenderEndpoint;
  String get pipelineInputDevice => config.pipelineInputDevice;
  String get pipelineOutputDevice => config.pipelineOutputDevice;
  String get apoTargetEndpoint => config.apoTargetEndpoint;
  bool get monitorMirroring => config.monitorMirroring;

  /// 主页氛围背景开关（配置代理；关闭后页面不构造 AmbientSpectrum）。
  bool get ambientOn => config.ambientSpectrum;

  /// 氛围背景开关的页面级订阅源（见构造函数注释）。UI 必须听它，
  /// 不要依赖 model 的 notifyListeners —— 保活页收不到。
  late final ValueNotifier<bool> ambientEnabled;

  bool get pipelineInputEnabled => config.pipelineInputEnabled;
  bool get pipelineOutputEnabled => config.pipelineOutputEnabled;
  List<AudioDeviceItem> wasapiDevices = [];

  // 设备枚举加载态（第四十二轮 S4）：枚举全程走 isolate 消息
  // 不阻塞 UI，但此前没有加载呈现——首轮枚举返回前列表为空，
  // 面板只能显示「无可用端点」（误导）。inFlight = 已发出探
  // 测未回（refreshVaioDetect 置位、detect 事件清除，10 秒
  // 代际看守防 isolate 死亡后永转）；done = 至少完成过一轮。
  bool deviceScanInFlight = false;
  bool deviceScanDone = false;
  int _deviceScanGen = 0;

  /// 系统默认端点身份（第七轮 S2 地基）：apo_inspect 报告的
  /// defaultRender/defaultCapture（eConsole 口径端点 id）。解析层
  /// 此前只消费 endpoints、把这两个字段丢弃，模型层不知道
  /// 「默认」是谁——反馈守卫只能符号比较 ''、下拉互斥也撤不掉
  /// 默认端点的具名别名（项 3 定罪）。刷新成功后由
  /// refreshAudioDevices 写入；尚未刷新时为空（守卫退回旧口径）。
  String defaultRenderId = '';
  String defaultCaptureId = '';

  // 设备监听（2026-11-14 签名看守 → 第四十二轮 S5 收敛为平台
  // 统一系统监听模块）：WindowsSystemMonitor / LinuxSystemMonitor
  // 持有节拍、签名与变化分类，状态层只供探针闭包与事件处理
  // （逻辑在 state_audio_modes.dart 的设备枚举段）。
  WindowsSystemMonitorPort? _sysMonitor;
  LinuxSystemMonitorPort? _linuxSysMonitor;
  bool _deviceRefreshInFlight = false;
  Future<void>? _deviceRefreshFuture;
  DateTime? _lastDeviceRefreshAt;

  /// RV22-APP-07：设备扫描启动序号。手动刷新与监听探针启动时各
  /// 领一个序号，应用时只接受序号不小于已应用序号的扫描——先启
  /// 动后完成的旧扫描不得覆盖新结果。[_deviceScanSeq] 为最近
  /// 启动序号，[_deviceScanAppliedSeq] 为最近已应用序号（同序号
  /// 复 apply 供 sysmon tick 调和复核）。
  int _deviceScanSeq = 0;
  int _deviceScanAppliedSeq = 0;
  // 调和缺席起始时刻（键 in/out/vaio）：持续缺席满 20 秒才
  // 修复，见 state_audio_modes.dart 的 reconcileDeviceSelections。
  final Map<String, DateTime> _reconcileAbsentSince = {};

  /// 判断是否为 AuraDSP 自身虚拟端点（AuraVAIO、虚拟 ASIO 等）。
  /// 仅排除本应用自身创建的虚拟驱动，第三方虚拟端点（如 VB-Audio VoiceMeeter VAIO 等）保留。
  static bool isAuraVirtualDevice(String name, [String id = '']) {
    final n = name.toLowerCase();
    final idLower = id.toLowerCase();
    final isAuraVaio =
        n.contains('auravaio') ||
        (n.contains('aura') && n.contains('vaio')) ||
        idLower.contains('auravaio') ||
        (idLower.contains('aura') && idLower.contains('vaio'));
    final isAuraAsio =
        n.contains('auradsp virtual asio') ||
        n.contains('auradsp asio') ||
        idLower.contains('auradsp virtual asio') ||
        idLower.contains('auradsp asio');
    return isAuraVaio || isAuraAsio;
  }

  List<AudioDeviceItem> get filteredWasapiInputs {
    final list = <AudioDeviceItem>[];
    for (final d in wasapiDevices) {
      if (isAuraVirtualDevice(d.name, d.id)) continue;
      list.add(d);
    }
    // 空列表就返回空（2026-10-28）：此前这里塞 3 条带「Realtek / 英特尔智音」
    // 名字的**伪造设备**。启动初期引擎尚未上报枚举结果时，UI 会显示并不存在
    // 的设备；用户选中即写入 config 并落盘，下次被 routing.postApply 的
    // exists 校验清成空串。设备面板已有「默认设备」项与失效项兜底，无需伪造。
    return list;
  }

  /// VAIO 桥输入所吃的渲染端点（播放器输出指向它）在最近一轮设备
  /// 扫描中的在场项，含系统默认格式（rate/ch/bits，apo_inspect
  /// 读 PKEY_AudioEngine_DeviceFormat，r58 起与系统声音设置高级
  /// 页同源；用户改声道数/采样率/位深后，统一系统监听触发重扫
  /// 随之刷新）。
  /// I/O 面板据此显示实时声道布局与工作格式（r57 P1）；未扫到
  /// （未装驱动/未枚举）时为 null。
  AudioDeviceItem? get vaioRenderEndpoint {
    for (final d in wasapiDevices) {
      if (d.isRender && d.name.toLowerCase().contains('auravaio')) {
        return d;
      }
    }
    return null;
  }

  List<AudioDeviceItem> get filteredWasapiOutputs {
    final list = <AudioDeviceItem>[];
    for (final d in wasapiDevices) {
      if (!d.isRender) continue;
      if (isAuraVirtualDevice(d.name, d.id)) continue;
      list.add(d);
    }
    if (list.isEmpty) {
      final eps = (vaioDetectInfo['endpoints'] as List?) ?? [];
      for (final ep in eps) {
        String name = '';
        String id = '';
        if (ep is Map) {
          name = (ep['name'] as String?) ?? '';
          id = (ep['id'] as String?) ?? name;
        } else if (ep is String) {
          if (ep.startsWith('{') && ep.contains('name:')) {
            final m = RegExp(r'name:\s*(.*?)(?:,\s*id:|\s*})').firstMatch(ep);
            name = m != null ? m.group(1)!.trim() : ep;
            id = name;
          } else {
            name = ep;
            id = ep;
          }
        }
        if (name.isEmpty) continue;
        if (!isAuraVirtualDevice(name, id)) {
          list.add(AudioDeviceItem(id: id, name: name, isRender: true));
        }
      }
      // 同 filteredWasapiInputs：不再伪造「Realtek / USB Audio Device」占位项。
    }
    return list;
  }

  /// 输入是否占据一个渲染槽（第四轮项 2 互斥规格）：输入类型为
  /// WASAPI 且（设备为 '' 默认回录——其身份就是系统默认渲染端点，
  /// 或选中的是渲染端点）时为真。此时输出下拉的 '' 默认项与该
  /// 端点具名项都必须撤下（'' 正是它的别名）。
  bool get inputOccupiesRenderSlot {
    if (config.pipelineInput != AudioModes.inputWasapi) return false;
    if (config.pipelineInputDevice.isEmpty) return true;
    final item = _resolveWasapiDevice(config.pipelineInputDevice);
    return item?.isRender ?? false;
  }

  /// 输出候选（互斥规格）：filteredWasapiOutputs 剔除输入已选的
  /// 渲染端点。输入为录音端点时不剔除——同名不同端点、id 不同，
  /// 天然不误伤；解析不到（离线存值）时不剔除，起链守卫兜底。
  List<AudioDeviceItem> get wasapiOutputsExcludingInput {
    final outs = filteredWasapiOutputs;
    if (config.pipelineInput != AudioModes.inputWasapi) return outs;
    final capItem = _resolveWasapiDevice(config.pipelineInputDevice);
    if (capItem == null) {
      // 输入为 ''（默认回录）时解析不到具名项——默认端点本人的
      // 具名项是同一端点的别名，同须撤下（第七轮 S2 项 3；撤后
      // 只剩它时下拉即呈「无可用声卡」，与第四轮规格一致）。
      if (config.pipelineInputDevice.isEmpty && defaultRenderId.isNotEmpty) {
        return outs.where((d) => d.id != defaultRenderId).toList();
      }
      return outs;
    }
    if (!capItem.isRender) return outs;
    if (capItem.id.isNotEmpty) {
      return outs.where((d) => d.id != capItem.id).toList();
    }
    return outs.where((d) => d.name != capItem.name).toList();
  }

  /// 当前持久化的输入/输出设备值是否构成自激对（下拉呈现层用：
  /// 区分「当前输出值是被互斥规则撤下的」与「设备离线」）。
  bool get pipelinePairConflicts =>
      _isFeedbackPair(config.pipelineInputDevice, config.pipelineOutputDevice);

  /// 解析后的 VAIO 物理输出端点列表（过滤掉虚拟驱动自身，供 UI 选择真实物理扬声器/耳机）
  List<AudioDeviceItem> get vaioPhysicalEndpoints {
    final list = <AudioDeviceItem>[];
    final eps = (vaioDetectInfo['endpoints'] as List?) ?? [];
    for (final ep in eps) {
      String name = '';
      String id = '';
      if (ep is Map) {
        name = (ep['name'] as String?) ?? '';
        id = (ep['id'] as String?) ?? name;
      } else if (ep is String) {
        if (ep.startsWith('{') && ep.contains('name:')) {
          final m = RegExp(r'name:\s*(.*?)(?:,\s*id:|\s*})').firstMatch(ep);
          name = m != null ? m.group(1)!.trim() : ep;
          id = name;
        } else {
          name = ep;
          id = ep;
        }
      }
      if (name.isEmpty) continue;
      if (isAuraVirtualDevice(name, id)) continue;
      list.add(AudioDeviceItem(id: id, name: name, isRender: true));
    }
    // 若 VAIO 探测结果暂未就绪，使用 filteredWasapiOutputs 兜底
    if (list.isEmpty) {
      for (final d in filteredWasapiOutputs) {
        list.add(d);
      }
    }
    return list;
  }

  /// 获取有效输入设备（在就按记忆，不在/离线走默认 ''）
  String get effectivePipelineInputDevice {
    final dev = config.pipelineInputDevice;
    if (dev.isEmpty) return '';
    final exists = filteredWasapiInputs.any(
      (d) => d.id == dev || d.name == dev,
    );
    return exists ? dev : '';
  }

  /// 获取有效输出设备（在就按记忆，不在/离线走默认 ''）
  String get effectivePipelineOutputDevice {
    final dev = config.pipelineOutputDevice;
    if (dev.isEmpty) return '';
    final exists = filteredWasapiOutputs.any(
      (d) => d.id == dev || d.name == dev,
    );
    return exists ? dev : '';
  }

  /// 获取有效 VAIO 物理输出端点（在就按记忆，不在/离线走默认 ''）
  String get effectiveVaioOutputEndpoint {
    final ep = config.vaioOutputEndpoint;
    if (ep.isEmpty) return '';
    final exists = vaioPhysicalEndpoints.any((d) => d.name == ep || d.id == ep);
    return exists ? ep : '';
  }

  // ASIO 驱动注册状态 (AuraDSP Virtual ASIO Driver)
  bool asioDriverInstalled = false;

  /// AuraDSP 虚拟 ASIO 驱动的声道档位（2/4/6/8）：驱动构造时读
  /// HKCU\SOFTWARE\AuraDSP\AsioDriver\Channels（全面复审 S3 /
  /// ASIO-4——此前该值只有读者没有写者，档位永远是缺省 2）。
  /// 本字段为 App 侧镜像，checkAsioDriverStatus 时刷新。
  int asioDriverChannels = 2;
  // System APO 挂载状态与运行时遥测
  // apoAttached = 当前所选目标端点的附加态（附加裁定/引擎注记用）；
  // apoAnyAttached/apoAttachedName = 是否有任意端点已附加及其名
  // 称（状态行真值，第六轮项 3：装在 A 切到 B 时 A 的附加不得被
  // 「未附加」藏起，卸载亦应对实际附加端点执行）。
  bool apoAttached = false;
  bool apoAnyAttached = false;
  String apoAttachedName = '';
  // 切离 sysapo 的自动卸载（业主 2026-11-12）：在途旗标（UI
  // 据此禁选模式卡 + 显示等待动画）、落定后续行的目标模式、
  // 单测缝（真实卸载依赖提权工具与注册表，单测以此替代，
  // 与 ConfigManager.baseDirOverride 同例）。
  bool apoDetachBlocking = false;
  String? _pendingModeAfterDetach;
  Future<bool> Function()? apoDetachRunnerOverride;
  // status 枚举到的全部端点（第十二轮 B1）：自动附加的「目标仍
  // 存在」真值源；条目键为工具 status JSON 的 id/name 形状。
  List<Map<String, dynamic>> apoKnownEndpoints = [];
  // 启动自动附加一次性闩（第十二轮 B1）。
  bool _apoAutoAttachTried = false;
  // 遥测缺席监督的一次性通知闩（第十二轮 B2）：缺席周期内只
  // 通知一次，遥测恢复（任一正常 apotelemetry 事件）即复位。
  bool _apoAbsentNotified = false;
  // APO 真处理 telemetry（立项 P3）：isolate 读者经 apotelemetry
  // 事件回填——座位引擎是否在位 / 是否故障闩锁 / 引擎率与声道 /
  // 已应用参数项次。仅 sysapo 模式下有更新，其余模式保持复位值。
  bool apoEngineActive = false;
  bool apoEngineFault = false;
  int apoEngineRate = 0;
  int apoEngineChannels = 0;
  int apoParamsApplied = 0;
  // 加载诊断（第五轮 S3，telemetry v4）：audiodg 内最近一次引擎
  // 加载结局——loadStage 0 未试 / 1 自目录失败 / 2 DLL 加载失败 /
  // 3 ABI 不符 / 4 create 失败 / 5 就绪；loadErr 为 Win32 错误码。
  int apoLoadStage = 0;
  int apoLoadErr = 0;
  // telemetry v8 文件效果闭环诊断。旧宿主不伪造 ready/error：
  // fileStatusValid=false 时保留 App 影子状态并忽略整个新尾段。
  bool apoFileStatusValid = false;
  int apoEnginePathHash = 0;
  int apoEngineLoadGen = 0;
  int apoStopStatus = 0;
  String apoLastFileError = '';
  // APO 引擎生效值回读（telemetry v6，第三十五轮）：座位引擎经
  // auradsp_get_param 回读的真实值；-1 = 未知（旧版 APO 或引擎
  // 未就绪），面板据此显「未运行」语义文案而非误报 0（S8）。
  int apoEffMode = -1;
  int apoEffFill = -1;
  // APO 声道决议回显（第四十七轮 S3）：引擎 channels.count
  // 回读优先、宿主决议宽兜底；0 = 未知（旧 APO 无此回显）。
  // 与 apoEngineChannels（流宽）分开——驱动卡 APO 组声道行
  // 显示本值，才是「引擎实际按几声道处理」。
  int apoEffCount = 0;
  int apoUserChSeen = 0;
  // 本机/桥引擎生效值（isolate 'enginevalues' 应答，第三十五轮）：
  // {'mode': int, 'fill': int, 'rate': int, 'ch': int}；null = 未查。
  Map<String, int>? localEffValues;
  Map<String, int>? bridgeEffValues;
  DateTime? effValuesAt;
  bool apoHeartbeatAlive = false;
  int apoHeartbeatSeq = 0;
  int apoHeartbeatSr = 0;
  int apoHeartbeatFrames = 0;
  List<Map<String, dynamic>> apoInstalledEndpoints = [];
  // 一键附加的排队集（第四十一轮立、第四十六轮 S3 改义；
  // 会话级不落盘）：端点全 id。只存「已勾选待附加」的未附
  // 加端点——checkApoStatus 调和时已附加者一律移出（其行态
  // 由附加真值派生），故分离后回空而非以亮勾复活。
  final Set<String> apoCheckedEndpoints = {};
  // 已附加端点的锁定集（第四十六轮 S3 立、第四十七轮 S1
  // 改可逆）：暗勾点按 → 亮叉锁定，叉再点回暗勾（user 裁
  // 定）；锁定仅防误触排队逻辑，不影响卸载（分离后由调
  // 和自动遗忘）。会话级不落盘。
  final Set<String> apoLockedEndpoints = {};
  bool isApoOperating = false;
  bool apoCompositeMode = false;

  // 底层驱动与音频服务异常信息跟踪（用于 UI 内联报警与用户引导）
  String? lastAudioError;
  String? lastVaioError;
  String? lastAsioError;
  String? lastApoError;

  // Liveprog（v1.1）：status 0=无代码 1=编译成功 <0=引擎错误码
  bool lpEnabled = false;
  int lpStatus = 0;
  String? lpError; // 最近一次编译错误文案（事件条已显示，这里供编辑页内联标红）
  final List<double> lpParams = List.filled(8, 0);
  // 引擎侧编译耗时（ms），-1 = 未知；由编译回执认领（见 LiveprogCompileTracker）。
  // isolate 早已实测 tookMs（此前只记日志），现回传供控制台诊断与慢编译提醒。
  int get lpCompileMs => lpCompile.tookMs;
  // 2026-12-27：编译在途 / 结果追踪。lpStatus 是「引擎此刻在跑哪份代码」的
  // 全局量，不能回答「我刚点的那次编译完成了吗」——那是回执的事。
  final LiveprogCompileTracker lpCompile = LiveprogCompileTracker();
  Timer? _lpCompileWatchdog;
  /// testing 模式是否挂编译看门狗（默认关：widget 测试结束不得留挂起 Timer）。
  bool liveprogCompileWatchdogForTesting = false;
  // v2：预设存档时的代码指纹与当前编辑器代码不一致（全文不在预设里，
  // 恢复的滑块可能对不上号；UI 预留徽标位，当前仅置位不展示）。
  bool lpPresetCodeMismatch = false;
  // v2：上次应用代码的滑块声明签名。签名不变的重应用（改注释/调格式）
  // 保留用户已调的滑块值；声明变化才采纳新默认值。
  String _lpDeclSig = '';

  // 多声道 Liveprog（liveprog.mc，方案 B）：与立体声 lp* 平行、互不可见
  bool lpMcEnabled = false;
  int lpMcStatus = 0;
  String? lpMcError;
  final List<double> lpMcParams = List.filled(8, 0);
  int get lpMcCompileMs => lpMcCompile.tookMs;
  final LiveprogCompileTracker lpMcCompile = LiveprogCompileTracker();
  Timer? _lpMcCompileWatchdog;
  bool lpMcPresetCodeMismatch = false;

  // 卷积 / IR（v1.1 M4）：meta 由引擎门卫校验后回读
  bool convEnabled = false, convReady = false;
  int convFrames = 0, convChannels = 0, convSrcRate = 0;
  double convPeak = 0.0;
  List<List<double>> convSpectrum = [];

  /// IR 是否经过重采样：比较文件原始采样率与协商后的实际设备采样率。
  ///
  /// 不能用硬编码采样率，因为请求采样率可能被设备拒绝，
  /// 引擎实际一律按协商后的采样率工作。
  static bool irWasResampled({required int srcRate, required int deviceRate}) =>
      srcRate != 0 && srcRate != deviceRate;

  // M3-a：轻量效果
  bool tubeOn = false, xfeedOn = false;
  bool tubeOversample = ParamDefaults.tubeOversample;
  int xfeedMode = 0; // 0: Default, 1: Chu Moy, 2: Jan Meier, 3: Custom
  double xfeedFcut = 700.0; // 300..2000 Hz
  double xfeedFeed = 4.5; // 1.0..15.0 dB

  // 动态压限器（Compander）
  bool compOn = false;
  int compGranularity = 1;
  int compTfresolution = 1;
  double compThreshold = ParamDefaults.compThreshold;
  double compRatio = ParamDefaults.compRatio;
  double compKnee = ParamDefaults.compKnee;
  double compMix = ParamDefaults.compMix;
  double compAttack = ParamDefaults.compAttack;
  double compRelease = ParamDefaults.compRelease;
  double compScHpf = ParamDefaults.compScHpf;
  bool compMultiband = false;
  final List<double> compBandThresholds = List.filled(7, -18.0);
  final List<double> compBandRatios = List.filled(7, 4.0);
  final List<double> compBandKnees = List.filled(7, 0.0);
  final List<double> compBandAttacks = List.filled(7, 0.14);
  final List<double> compBandReleases = List.filled(7, 0.14);
  final List<bool> compBandEnables = List.filled(7, true);
  final List<bool> compBandSolos = List.filled(7, false);
  final List<bool> compBandMutes = List.filled(7, false);
  final List<double> compFreqs = [
    95.0,
    200.0,
    400.0,
    800.0,
    1600.0,
    3400.0,
    7500.0,
  ];
  final List<double> compGains = [
    -0.35,
    -0.35,
    -0.35,
    -0.35,
    -0.35,
    -0.35,
    -0.35,
  ];

  // M5/P-002：声场分带（0..1 每带；bandUsed=false 时随总滑块统一）
  final List<double> stereoBands = List.filled(5, 0.5);
  bool stereoBandUsed = false;
  // 声场开关（v1.2）：独立于滑块值的生效位。
  // 旧语义 stereoOn = mix>0 导致“滑块拉到 0 即关开关→滑块被禁用→卡死”，
  // 现开关只管是否生效，关闭时引擎侧收 0、UI 滑块值保留。
  bool stereoOn = false;

  // 脉冲响应干湿比 + VDC
  double convMix = 1.0;
  bool ddcOn = false, ddcReady = false;

  // M5-b：低音塑形（Bass Shaping：合并低频搁架与单声道化）
  bool shelfOn = false;
  double shelfFreq = 100, shelfGain = 0;
  // 低频单声道化（BassMono，WP4 支持多声道对与合并）
  bool bassmonoOn = false;
  double bassmonoFreq = 120;
  int bassmonoPairs = 1;
  int bassmonoMerge = 0;
  bool _wantedShelf = true;
  bool _wantedBassmono = true;
  bool get bassShapingOn => shelfOn || bassmonoOn;
  // Haas 差分环绕（stereo 后 / reverb 前）
  bool haasOn = false;
  double haasDelayMs = 12, haasMix = 1.0;
  int haasSide = 0; // 0=延迟右 1=延迟左
  // 空间音效 L1（haas 后 / exciter 前；默认关闭，用户显式开启）
  bool spatialOn = false;
  int spatialStyle = 0;
  double spatialRoom = 0.7, spatialWidth = 1.0, spatialCenter = 0.8;
  double spatialOutGain = 0.0;
  bool spatialAutoGain = false;
  double spatialMix = 1.0;
  double spatialElevation = 0.0;
  bool spatialBinaural = false;
  // 输出目标：0=auto（旧行为）、1=耳机、2=扬声器。扬声器目标下引擎
  // 忽略 binaural 请求，避免把物理 5.1/7.1 端点折叠成仅 FL/FR。
  int spatialOutput = 0;
  // 头跟预留（Phase 2 stub：透传 + 持久化，无 UI；传感器就绪后 DSP 按
  // azimuth 旋转摆位，详见 engine_internal.h spatial_headazim 注释）。
  double spatialHeadAzim = 0.0;
  bool spatialHeadTrack = false;
  // Phase 1 头追 6DoF / 距离：引擎块级平滑，手动滑块与 OpenTrack 共用。
  double spatialHeadPitch = 0.0;
  double spatialHeadRoll = 0.0;
  double spatialDistance = 0.0;
  double spatialLateSend = 0.0; // 空间组件自带双耳晚期混响送量
  int spatialMotion = 0; // 0=无、1=头部跟随、2=3D 环绕
  double spatialMotionSpeed = 30.0; // 3D 环绕角速度 °/s
  int headTrackerPort = 4242; // OpenTrack UDP 端口（App 侧配置）
  bool spatialHrtf = false; // 使用用户导入 HRIR（无 profile 时引擎回退参数化）
  // HRIR 导入状态（UI 展示；引擎侧 profile 通过 auradsp_hrtf_* 上传）
  String? hrtfPath;
  String hrtfName = '';
  int hrtfCount = 0;
  int hrtfTaps = 0;
  String? hrtfError;
  bool hrtfBusy = false;
  bool _hrtfRestoreTried = false;

  /// RV18-APP-03：HRIR 上传代际与待提交导入。导入以 hrtfStatus 成功
  /// 为提交点（此前先持久化+置字段+开 spatial，引擎拒绝时 UI 谎报
  /// 已导入且坏 profile 重启复活）。
  int _hrtfUploadGen = 0;
  /// 导入代际：clear/新导入/dispose 推进；await 解析完成后据此作废旧导入。
  int _hrtfImportGen = 0;
  ({HrtfProfile profile, String path, int uploadGen})? _pendingHrtfImport;
  Timer? _hrtfImportTimer;

  /// HRIR 导入回执超时（RV22-APP-04）；测试可缩短。生产恒 10s。
  @visibleForTesting
  Duration hrtfImportTimeoutForTesting = const Duration(seconds: 10);
  // 5.1 源模式（Phase 2）：0=混缩（默认） 1=直通；fileChannels>2 时设置页露芯片。
  int source51Mode = 0;
  // 当前文件源声道数（isolate playing 事件回填；直通/UI 门控据此判定）。
  int fileChannels = 2;
  // 效果页分类过滤（会话内有效，不持久化；默认第一类「前置整形」，无"全部"）。
  String effectsCategory = 'front';
  // 激励器（Haas 后 / reverb 前，最后一道音色工序）
  bool exciterOn = false;
  double exciterAmount = 0.3, exciterHifreq = 5000, exciterEven = 0.0;
  bool exciterOversample = ParamDefaults.exciterOversample;

  // WP1 混响边界：`reverb.preset` 是唯一开关（-1 关 / -2 自定义 / 0..18 预设）。
  // `freeverb.*` 仅作为“混响自定义参数”的 ABI 兼容名保留。
  double fvDecay = 0.5, fvDamp = 0.5, fvWet = 0.35, fvDry = 1.0;
  double fvRoomSize = 1.2, fvWidth = 1.0;
  double reverbPredelay = 0.0; // [0,100] ms，两引擎共用
  bool reverbLfe = false; // 仅 MC：LFE 入混响（120Hz LP + -6dB）
  int reverbEngine = -1; // 引擎回读：0=vendor stereo、1=MC FDN、-1=off
  // 关闭前的预设（会话内记忆，不持久化）：-1 关闭后重新开启时恢复，默认大音乐厅(5)。
  int _lastReverbPreset = 5;

  /// 混响是否开启（唯一真相：preset != -1）。
  bool get isSpatialReverbOn => reverbPreset != -1;

  /// 兼容旧调用点：`fvOn` 已降级为派生 getter。
  bool get fvOn => reverbPreset != -1;

  /// 实际工作声道数（UI 呈现与掩码渲染的唯一真相）：
  /// 手动模式下为 channelsCount；
  /// 自动模式下优先取 channelsCount（来自引擎/isolate 回读，默认 2）。
  ///
  /// P3（2026-12-06）：Root 模式下本进程不处理音频，`channels.count` 只是
  /// 「请求值」，真实数据面宽度在 HAL 的 `session.state` 里。有会话真值
  /// 就按它算（否则 7.1 被系统降成 2.0 时界面仍显示 7.1）；无真值完全
  /// 走原逻辑，Rootless / 桌面行为零变化。
  int get effectiveChannelCount {
    final session = _rootSessionDisplayChannels;
    if (session != null) return session;
    if (channelsCountMode == 1) {
      return (channelsCount == 4 || channelsCount == 6 || channelsCount == 8)
          ? channelsCount
          : 2;
    }
    if (channelsCount == 4 || channelsCount == 6 || channelsCount == 8) {
      return channelsCount;
    }
    return 2;
  }

  /// 判定当前是否走立体声/矩阵下混路径（掩码不生效）：
  /// 1. 声道数 == 2
  /// 2. 声道模式 == 0 (矩阵下混)
  /// 3. 双耳渲染激活（引擎同式：binaural && enable && output != 扬声器 &&
  ///    effectiveChannelCount >= 4）
  bool get spatialBinauralActive =>
      spatialBinaural && spatialOn && spatialOutput != 2 &&
      effectiveChannelCount >= 4;

  bool get isStereoPath =>
      effectiveChannelCount == 2 ||
      channelsMode == 0 ||
      spatialBinauralActive;

  /// 与 engine_chain.cpp `reverb_path_kind` 对齐的 UI 侧判定：
  /// 矩阵模式或双耳路径 → vendor 立体声；其余（含 mode=1 + 2ch）→ MC FDN。
  bool get reverbStereoPath =>
      channelsMode == 0 ||
      spatialBinauralActive;
  bool get reverbMcPath => !reverbStereoPath;

  /// MC FDN 是否真正在跑（路径 + 开关都满足）。
  bool get reverbMcActive => reverbMcPath && reverbPreset != -1;

  // M3.5-a：处理顺序（Dart 镜像；引擎侧表驱动 P-004）
  String? graphOrder;

  // 自动增益补偿与输出增益门
  bool bassAutoGain = ParamDefaults.bassAutoGain;
  double bassOutputGain = ParamDefaults.bassOutputGain;
  bool eqAutoGain = ParamDefaults.eqAutoGain;
  double eqOutputGain = ParamDefaults.eqOutputGain;
  bool reverbAutoGain = ParamDefaults.reverbAutoGain;
  double reverbOutputGain = ParamDefaults.reverbOutputGain;
  bool tubeAutoGain = ParamDefaults.tubeAutoGain;
  double tubeOutputGain = ParamDefaults.tubeOutputGain;
  bool compAutoGain = ParamDefaults.compAutoGain;
  double compOutputGain = ParamDefaults.compOutputGain;
  int compMode = ParamDefaults.compMode;

  // 噪声门（链头）+ Deesser + 自动增益补偿 + 迟滞/底线/保持
  bool gateOn = false;
  double gateThreshold = -40, gateAttackMs = 10, gateReleaseMs = 100;
  double gateHysteresis = ParamDefaults.gateHysteresis;
  double gateRange = ParamDefaults.gateRange;
  double gateHoldMs = ParamDefaults.gateHoldMs;
  bool gateAutoGain = false;
  bool deesserOn = false;
  double deesserFreq = 6000, deesserAmount = 0.5;
  double deesserThreshold = ParamDefaults.deesserThreshold;

  // 全参数动态EQ（3 段；默认全关）
  bool dyneqOn = false;
  double dyneqAttackMs = ParamDefaults.dyneqAttack;
  double dyneqReleaseMs = ParamDefaults.dyneqRelease;
  double dyneqB1Attack = ParamDefaults.dyneqB1Attack;
  double dyneqB1Release = ParamDefaults.dyneqB1Release;
  double dyneqB2Attack = ParamDefaults.dyneqB2Attack;
  double dyneqB2Release = ParamDefaults.dyneqB2Release;
  double dyneqB3Attack = ParamDefaults.dyneqB3Attack;
  double dyneqB3Release = ParamDefaults.dyneqB3Release;
  bool dyneqLowOn = false, dyneqMidOn = false, dyneqHighOn = false;
  double dyneqLowFreq = ParamDefaults.dyneqLowFreq;
  double dyneqLowQ = ParamDefaults.dyneqLowQ;
  double dyneqLowGain = ParamDefaults.dyneqLowGain;
  double dyneqLowRange = ParamDefaults.dyneqLowRange;
  double dyneqLowThreshold = ParamDefaults.dyneqLowThreshold;
  double dyneqMidFreq = ParamDefaults.dyneqMidFreq;
  double dyneqMidQ = ParamDefaults.dyneqMidQ;
  double dyneqMidGain = ParamDefaults.dyneqMidGain;
  double dyneqMidRange = ParamDefaults.dyneqMidRange;
  double dyneqMidThreshold = ParamDefaults.dyneqMidThreshold;
  double dyneqHighFreq = ParamDefaults.dyneqHighFreq;
  double dyneqHighQ = ParamDefaults.dyneqHighQ;
  double dyneqHighGain = ParamDefaults.dyneqHighGain;
  double dyneqHighRange = ParamDefaults.dyneqHighRange;
  double dyneqHighThreshold = ParamDefaults.dyneqHighThreshold;

  // 响度补偿（Stage 3 后 / 安全钳位前，最后一道音色工序）
  bool loudnessOn = false;
  double loudnessAmount = 0.5;
  bool arbmagOn = ParamDefaults.arbmagOn;
  String arbmagString = ParamDefaults.arbmagString;
  bool arbmagReady = false;
  int arbmagNodeCount = 0;

  /// 引擎回显的 eq.curve 下发原串（字符串回读对账用；null=引擎无副本）。
  /// 引擎存的是原串副本（不重序列化），故可与 `_pushEqCurve` 输出直接比对
  /// 检测引擎侧钳位/漂移。不回灌 eqGains/eqFreqs（避免与用户拖拽打架）。
  String? engineEqCurve;
  bool arbmagAutoGain = ParamDefaults.arbmagAutoGain;
  double arbmagOutputGain = ParamDefaults.arbmagOutputGain;

  // 低音重构（Phase 4）
  double bassIntensity = ParamDefaults.bassIntensity;
  int bassMode = ParamDefaults.bassMode;
  double bassCutoff = ParamDefaults.bassCutoff;
  double bassHarmonics = ParamDefaults.bassHarmonics;
  double bassHarmonicBlend = ParamDefaults.bassHarmonicBlend;
  double bassSubFloor = ParamDefaults.bassSubFloor;

  // 独立滤波器（gate 后 / bassmono 前）
  bool filterOn = false;
  int filterType = ParamDefaults.filterType;
  double filterFreq = ParamDefaults.filterFreq;
  double filterQ = ParamDefaults.filterQ;

  // 电子管模拟器（Phase 4）
  double tubeGain = ParamDefaults.tubeGain;
  int tubeStyle = ParamDefaults.tubeStyle;
  double tubeCompensation = ParamDefaults.tubeCompensation;
  double tubeMix = ParamDefaults.tubeMix;

  int eqBandsCount = ParamDefaults.eqBandsCount;

  /// 初值先用 48k 网格；构造函数体里 `config` 加载完后会按真实采样率重建
  /// （字段初始化器先于构造函数体执行，那时 config 还没读出来）。
  List<double> eqFrequencies = eqGridFor(ParamDefaults.eqBandsCount, 48000);
  List<double> eqGains = List.filled(15, 0.0);

  /// 每个可调频点的 Q 值（与 [eqFrequencies] 等长对齐）。
  ///
  /// vendor 的任意幅度 FIR 路径本身没有“每点 Q”的概念，这里按参数均衡器语义
  /// 处理：每个频点是一座 RBJ 峰值钟形，Q 决定钟形宽度；下发前先把全部钟形
  /// 按 dB 叠加成目标曲线（见 [eqTargetGains]），再走既有的 `eq.curve` 通道。
  /// 因此 Q 的变化一定会改变曲线签名与引擎实测响应——Q 是真参，不是摆设。
  List<double> eqQs = List.filled(15, ParamDefaults.eqQ);

  /// 旧版全局 Q（兼容旧预设/会话里的标量 `q`）：新 Q 数组的缺省填充值。
  /// 新建频带与读到无 `qs` 的旧数据时，用它补齐。
  double eqQ = ParamDefaults.eqQ;
  int eqFilter = ParamDefaults.eqFilter;
  int eqInterp = ParamDefaults.eqInterp;
  String eqPresetName = 'flat';
  bool eqBypass = false;

  /// EQ 是否真正作用于音频链：全局开关与旁路必须同时满足。
  ///
  /// 背景谱合成和响应曲线都要用这个统一条件，不能只看旁路，
  /// 否则全局关闭后仍会叠加一条已失效的旧响应。
  bool get isEqActive => eqOn && !eqBypass;

  // 组件级延迟评估刷新时间戳
  final Map<String, int> _latencyRefreshTicks = {};
  int getComponentLatencyTick(String compId) =>
      _latencyRefreshTicks[compId] ?? 0;

  // 用户偏好与外置配置
  late AppConfig config;
  String? activePresetName;

  /// 活跃预设的阵营（APP2-24 残余，2026-12-21）：面板高亮按（名字+阵营）
  /// 匹配，存量/手工拷入用户目录的同名文件不再让出厂/用户两行同时高亮。
  /// null = 未知（旧会话没有这个字段 / 没有活跃预设），此时退回只按名字。
  bool? activePresetIsFactory;

  /// 脏跟踪（2026-10-16 决策 #3）：最近一次成功应用预设时的状态指纹。
  /// null = 从未应用过预设（如全新安装），此时「偏离预设」无从谈起。
  String? appliedPresetFingerprint;

  /// 当前状态是否偏离已应用预设（任意一点偏离即 true → UI 显示
  /// 「自定义（未保存）」）。由 evaluatePresetDirty()（防抖保存回调内
  /// 统一触发）刷新，随 SessionMemory v5 持久化，重启后不丢。
  bool presetDirty = false;
  /// 预设只部分应用（systemFx 未映射效果/坏节/待迁移参数）：
  /// `presetDirty` 之外单独记账，避免下一次 evaluate 指纹自洽时被清掉。
  bool presetPartiallyApplied = false;
  String? convIrPath;
  String? ddcPath;

  /// 资源文件加载待确认项。paramResult 成功只表示接收/本地调用成功，
  /// 还要等 ready 回读（APO 为遥测）确认后才更新旧 PathMemory。
  final Map<String, List<({String path, bool remember, bool acked})>>
      _pendingResourcePathLoads = {};
  String? ddcFileName;
  String? ddcDetails;
  double _lastStereoMix = 0.5;
  String? lpCode;

  /// Liveprog 实时未编译草稿代码（软件关闭又打开不丢失正在编辑的代码）
  String? lpDraftCode;

  /// 多声道 Liveprog 已应用代码与草稿（方案 B，独立于立体声）
  String? lpMcCode;
  String? lpMcDraftCode;

  /// 多声道 Liveprog 滑块值/元数据（键为 slider 下标 1..64）
  final Map<int, double> lpMcSliderValues = {};
  final Map<int, EelSliderMeta> lpMcSliderMetas = {};

  /// Liveprog 扩展滑块参数表（支持 1..64 及自定义变量，以 meta.index 为键）
  final Map<int, double> lpSliderValues = {};

  /// Liveprog 扩展滑块元数据表（支持解析后的全部滑块）
  final Map<int, EelSliderMeta> lpSliderMetas = {};

  /// Liveprog 代码重载节流计时器与最后发送时间戳
  Timer? _lpCodeReloadTimer;
  int _lastLpCodeReloadMs = 0;

  double getLiveprogSliderVal(int idx, double defaultVal) {
    if (lpSliderValues.containsKey(idx)) {
      return lpSliderValues[idx]!;
    }
    if (idx >= 1 && idx <= 8) {
      return lpParams[idx - 1];
    }
    return defaultVal;
  }

  double getLiveprogMcSliderVal(int idx, double defaultVal) {
    if (lpMcSliderValues.containsKey(idx)) {
      return lpMcSliderValues[idx]!;
    }
    if (idx >= 1 && idx <= 8) {
      return lpMcParams[idx - 1];
    }
    return defaultVal;
  }

  /// 多声道滑块写值（方案 B）：只推引擎参数，不做立体声那套代码文本
  /// 对齐——MC 脚本的 slider 声明默认值在 setLiveprogMcCode 时采纳。
  void setLiveprogMcSliderVal(int idx, double v, {EelSliderMeta? meta}) {
    lpMcSliderValues[idx] = v;
    if (idx >= 1 && idx <= 8) {
      lpMcParams[idx - 1] = v;
    }
    if (idx >= 1 && idx <= 64) {
      setFloat('liveprogmc.param$idx', v);
    }
    _notifyUi();
    scheduleLiveprogProbe(multichannel: true);
    scheduleAutoSave();
  }

  void setLiveprogSliderVal(int idx, double v, {EelSliderMeta? meta}) {
    lpSliderValues[idx] = v;
    if (idx >= 1 && idx <= 8) {
      lpParams[idx - 1] = v;
    }
    if (idx >= 1 && idx <= 64) {
      setFloat('liveprog.param$idx', v);
    }
    _notifyUi();
    scheduleLiveprogProbe(multichannel: false);
    scheduleAutoSave();

    final m = meta ?? lpSliderMetas[idx];
    if (m != null && lpCode != null && lpCode!.isNotEmpty) {
      var code = lpCode!;
      var codeChanged = false;
      for (final varName in EelSliderParser.candidateVarNames(m)) {
        if (EelSliderParser.hasVariableAssignment(code, varName)) {
          final newCode = EelSliderParser.replaceVariableValue(
            code,
            varName,
            v,
            step: m.step,
          );
          if (newCode != code) {
            code = newCode;
            codeChanged = true;
          }
        }
      }
      if (codeChanged) {
        final oldCode = lpCode;
        lpCode = code;
        if (lpDraftCode == oldCode || lpDraftCode == null) {
          lpDraftCode = code;
        }
        // APP1-20：整数步进与 enum 下拉同样走 35ms 节流。此前离散取值绕过
        // 节流立即下发整段代码，而每次下发都要在音频 isolate 里同步编译整段
        // 脚本（大脚本 24–38ms）——整数滑块每 tick、恢复默认的整批滑块各编译
        // 一次，泵循环被编译占满。节流是前沿 + 尾沿：窗口外的首次取值照常
        // 立即下发（单次点选下拉无感知差异），窗口内的合并为一次，末值由
        // 定时器补发必达；界面值与 lpCode 始终即时更新。
        _scheduleLiveprogCodeReload(code);
      }
    }
  }

  void _sendLiveprogCodeNow(String code) {
    _lpCodeReloadTimer?.cancel();
    _lpCodeReloadTimer = null;
    _lastLpCodeReloadMs = DateTime.now().millisecondsSinceEpoch;
    send({'cmd': 'setParamStr', 'id': ParamId.lpCode, 'text': code});
  }

  void _scheduleLiveprogCodeReload(String code) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastLpCodeReloadMs;
    const throttleMs = 35;
    if (elapsed >= throttleMs) {
      _sendLiveprogCodeNow(code);
    } else {
      _lpCodeReloadTimer?.cancel();
      _lpCodeReloadTimer = Timer(
        Duration(milliseconds: throttleMs - elapsed),
        () {
          if (lpCode != null) {
            _sendLiveprogCodeNow(lpCode!);
          }
        },
      );
    }
  }

  Timer? _debounceSaveTimer;
  bool _isReplayingSession = false;

  /// APP1-46（2026-12-28）：预设 apply 期间抑制 setter 触发的 autosave，
  /// 部分应用（坏节跳过）不得把半应用状态固化进会话。
  bool _isApplyingPreset = false;

  /// 预设/会话回填期间抑制「改空间参数自动切自定义」：apply 会依次
  /// 调用 setSpatialMix 等 setter，若此时把 spatial.style 改成 3，
  /// 预设档（影院/定位/中性）与指纹都会被改坏。嵌套计数防重入。
  int _presetApplyScopeDepth = 0;
  bool get spatialCustomAutoSuppressed =>
      _presetApplyScopeDepth > 0 || _isApplyingPreset || _isReplayingSession;
  void enterPresetApplyScope() => _presetApplyScopeDepth++;
  void exitPresetApplyScope() {
    if (_presetApplyScopeDepth > 0) _presetApplyScopeDepth--;
  }

  /// RV18-APP-04：会话回放代际。await 窗口后只有最新一代继续下发，
  /// 旧一代不得复活旧 profile/清掉新一代的回放标志。
  int _replayGeneration = 0;

  /// 回放窗口内被吞的 autosave 请求：回放结束补存一次。
  bool _autoSavePendingAfterReplay = false;
  /// 清除会话/恢复默认后置位：阻止退出时的 `SessionMemory.save` 把刚清掉的
  /// 旧状态重新写回来。用户下一次真实编辑（scheduleAutoSave）自动解除。
  bool _sessionSaveSuppressed = false;

  /// RV22-APP-01：会话原件隔离失败（或恢复失败且原件可能仍在原位）后
  /// 置位，与清除会话的 [_sessionSaveSuppressed] 分开记账。hold 期间
  /// 一切落盘（saveSessionNow 直写、回放补存、引擎回执 autosave）都
  /// 不得覆盖原件；仅显式用户编辑（scheduleAutoSave 默认口径）解除。
  bool _sessionQuarantineHold = false;

  AuraThemeId themeId = AuraThemeId.auraDark;
  Locale locale = const Locale('zh');

  /// UX-X-01：state 层无 BuildContext，按当前 locale 同步取文案
  /// （lookupAppLocalizations 为 gen 的同步查表）。通知/错误文案
  /// 一律经此走 l10n，禁止再拼硬编码中文。
  AppLocalizations get l10n => lookupAppLocalizations(locale);
  // 注：延迟档（ADR-002）已由 ADR-006 撤销，不再有 latencyMode。
  // 延迟改为纯测量展示（组件级徽标 + 底栏总延迟），任何效果都可自由使能。

  // 高频可视化（独立 notifier，30fps）
  /// 1s 级状态心跳（P0-2，2026-10-23）：VB/VAIO/ASIO status 每秒到达，
  /// 只推这个 notifier 喂高频读数组件（电平表/保护行/设备读数），
  /// **不再**触发粗粒度 notifyListeners——否则 IndexedStack 保活后
  /// 离屏页面会被每秒整树重建。
  final ValueNotifier<int> hbTick = ValueNotifier<int>(0);

  /// 外观（主题/语言）变更计数。根 MaterialApp 只订阅它——否则任何参数/
  /// 引擎事件的粗通知都会把整棵应用（含 IndexedStack 里全部保活页）重建。
  final ValueNotifier<int> appearanceTick = ValueNotifier<int>(0);

  /// 连接态（connecting/ready/fatal）变更计数。ShellGate 只关心这一状态，
  /// 独立订阅，避免根层监听整份 AppModel。
  final ValueNotifier<int> connTick = ValueNotifier<int>(0);

  /// 唯一连接态写入口：同步 conn 并通知 ShellGate。
  void setConn(EngineConn next) {
    if (conn == next) return;
    conn = next;
    connTick.value++;
  }

  /// 可视化反馈统一层（VizHub）：唯一持有 viz ValueNotifier 的地方。
  ///
  /// 四套后端（进程内泵 / ASIO / APO / VB 桥）的帧统一经
  /// `VizWire.decode` 归一化后由本对象发布；下面的 getter 只是转发，
  /// 供既有 UI 调用点零改动使用。新增可视化数据**必须**走这里，
  /// 不得在别处新建 notifier 或直接拼装字段。
  final vizHub = VizHub();

  ValueNotifier<List<double>> get spectrum => vizHub.spectrum;
  final projectmPcmSnapshot = ValueNotifier<List<double>>(const <double>[]);

  /// vendor 链入口（= 均衡器输入）的 32 段频谱，口径与 [spectrum] 相同。
  ///
  /// [spectrum] 取的是整条链的**最终输出**——EQ 之后的 vendor 混响 /
  /// MC FDN / 卷积 / 插件全都算在内。拿它当均衡器面板的背景柱，用户看到的
  /// 频谱并不是均衡器输出的东西，调 EQ 时背景柱几乎不动。
  ValueNotifier<List<double>> get eqInSpectrum => vizHub.eqInSpectrum;
  ValueNotifier<double> get levelL => vizHub.levelL;
  ValueNotifier<double> get levelR => vizHub.levelR;
  // [M3.5-c] 12 个 stage 的实时双声道微型电平 (dBFS)
  ValueNotifier<List<double>> get stageLevelsL => vizHub.stageL;
  ValueNotifier<List<double>> get stageLevelsR => vizHub.stageR;
  // 输入级实时本级输入/输出电平 (dBFS)
  ValueNotifier<double> get inputMeterInL => vizHub.inputInL;
  ValueNotifier<double> get inputMeterInR => vizHub.inputInR;
  ValueNotifier<double> get inputMeterOutL => vizHub.inputOutL;
  ValueNotifier<double> get inputMeterOutR => vizHub.inputOutR;

  // [Phase B 多声道电平] per-channel 电平（ADR-003，2026-10-24）。
  // stereo 时 [0]/[1] 与 levelL/R 同源一致；MC（5.1/7.1）为全声道。
  // vizChannelCount=0（无帧/断流）时 UI 回退 L/R 两柱行为。
  // 第四十二轮 S3 起：静默期该值由 displayChannelCount 合成推入
  // （配置+设备格式即时反映），流活跃时仍由 viz 事件写流真值。
  ValueNotifier<int> get vizChannelCount => vizHub.channelCount;
  // S3 合成用的流真值登记（viz 声道事件到达时刻与值）。
  DateTime? _lastVizChAt;
  int _streamCh = 0;
  // 自动档统一生效值上次下发值（2026-12-03）：_sendChCap 据此
  // 去重，避免每次设备事件重发 channels.count；0 = 未下发。
  int _autoEffChSent = 0;
  // ASIO 形态失效时刻：切换前生成、切换后才送达的 viz 不得重建旧流 epoch。
  int _asioStreamInvalidatedAtMs = 0;
  // 显示合成代际（S3 收口复验修正）：显示相关状态（声道数/
  // 模式/目标端点/设备表）变更时递增；refreshDisplayChannelCount
  // 据此判断合成值是否有资格覆盖 vizChannelCount 的现值。
  int _displayGen = 0;
  int _displayGenConsumed = 0;

  /// 定长 kChannelMax；未用声道 -120。
  ValueNotifier<List<double>> get vizChannelLevels => vizHub.channelLevels;

  /// 扁平 [stage * kChannelMax + ch]，stage 0..kVizStageTelemetry-1 有效；
  /// 21..31（预留/GR）恒 -120。GR 单值仍读 stageLevelsL 的 L 列。
  ValueNotifier<List<double>> get vizStageChLevels => vizHub.stageChLevels;

  /// 当前 viz 帧的实际来源（生产者标签：'local'/'vaio'/'vb'/
  /// 'asio'/'sysapo'）；尚无帧或刚切换待新源首帧时为 null。
  /// 第二十三轮按数据来源治理频谱残留的状态面。
  String? vizSource;

  /// 当前 active pipeline 的可视化代际。模式/路由/音源停止及 isolate
  /// 重启都会推进；evt=viz 只接受携带此代际的帧，旧 isolate/旧桥迟到
  /// 帧不得重新涂热已清理的显示面。
  int _vizGeneration = 0;

  /// 上次「切换清零」时的预期来源基线（见 state_audio_modes 的
  /// expectedVizBackend / _syncVizSourceOnSwitch）。
  String? _vizSourceBaseline;

  /// 最近一次被来源过滤丢弃的帧标签（丢弃日志去重用）。
  String? _lastDroppedVizBackend;

  /// 可视化清屏看门狗记账（第四十九轮 S4，统一清屏机制）：
  /// 最近一帧被接受的时刻、连续全静默的起始时刻、显示面是
  /// 否已在清零态（防看门狗重复清的通知风暴）。切换清屏与
  /// 断流/静默清屏共用 _clearVizState 一个实现。
  DateTime? _vizLastFrameAt;
  DateTime? _vizSilentSince;
  bool _vizDisplayCleared = true;

  /// 累计清屏次数（P3 收尾测试探针）。[_clearVizState] 每执行一次 +1，
  /// 供「边沿清屏只发生一次」这类断言使用——只看电平地板无法区分
  /// 「没清」与「清完又被新帧重新涂上」，也数不出重复清屏。
  int _vizClearCount = 0;
  // 看门狗句柄由模型持有，dispose 时取消，避免退出后继续写可视化状态。
  Timer? _vizWatchdogTimer;

  // 动态衰减量计量 (Gain Reduction, dB, 负值或 0.0)
  ValueNotifier<double> get grLimiter => vizHub.grLimiter;
  ValueNotifier<double> get grComp => vizHub.grComp;
  ValueNotifier<List<double>> get grCompBands => vizHub.grCompBands;
  ValueNotifier<double> get grGate => vizHub.grGate;
  ValueNotifier<double> get grDyneqLow => vizHub.grDyneqLow;
  ValueNotifier<double> get grDyneqMid => vizHub.grDyneqMid;
  ValueNotifier<double> get grDyneqHigh => vizHub.grDyneqHigh;

  // 一次性事件（shell 监听弹 snackbar）
  final eventSeq = ValueNotifier<int>(0);
  GuardRejection? lastGuard;
  String? lastEngineError;
  String? lastInfo; // 非错误提示（如"已自动切到品质档"）
  int _guardSeq = 0;

  void clearLastInfo() {
    lastInfo = null;
  }

  void clearLastGuard() {
    lastGuard = null;
  }

  void clearLastEngineError() {
    lastEngineError = null;
  }

  /* ---- 通用通知队列（2026-11-09 通知组件化）----
   * 全 app 瞬时通知的唯一投递口：页面/状态层经 postNotice 入队，
   * shell 的 NoticeHost 逐条渲染为底部提醒框，不再各页面自行
   * showSnackBar。引擎事件（上方 guard/error/info 一次性字段）是
   * 本通道的专用前身，保持原字段与同因抑制不变；NoticeHost 先
   * 消费它们、再消费本队列。队列保证同帧连发不互相吞掉。 */
  final List<AppNotice> _noticeQueue = [];

  /// 投递一条通用通知（text 须为已本地化文案）。
  /// postNotice 同文去重锚（全面复审 S1，UI-10）：同一 (level|text)
  /// 在窗口内重复投递只入队一次——状态事件可由轮询/边沿双路触发，
  /// 防同因警告堆叠成串。窗口外再现视为新事件，正常投递。
  String _lastNoticeKey = '';
  int _lastNoticeAtMs = 0;
  static const int _kNoticeDedupWindowMs = 10000;

  void postNotice(
    String text, {
    NoticeLevel level = NoticeLevel.info,
    String? actionLabel,
    void Function()? onAction,
  }) {
    if (text.isEmpty) return;
    final now = debugNowOverride ?? DateTime.now().millisecondsSinceEpoch;
    final key = '${level.name}|$text';
    // RV18-APP-09：带 onAction 的通知（如撤销）每次都是独立可执行
    // 动作，同文去重会吞掉后一次的撤销入口——绕过去重且不更新锚，
    // 免得它顺带抑制紧随的同文普通通知。
    if (onAction == null) {
      if (key == _lastNoticeKey &&
          now - _lastNoticeAtMs < _kNoticeDedupWindowMs) {
        return;
      }
      _lastNoticeKey = key;
      _lastNoticeAtMs = now;
    }
    _noticeQueue.add(AppNotice(text, level,
        actionLabel: actionLabel, onAction: onAction));
    eventSeq.value = ++_guardSeq;
  }

  /// NoticeHost 消费端：取走队首一条（无则 null）。
  AppNotice? takeNotice() =>
      _noticeQueue.isEmpty ? null : _noticeQueue.removeAt(0);

  bool get hasPendingNotice => _noticeQueue.isNotEmpty;

  /* ---- 事件同因抑制（防通知条刷屏，2026-10-18 UI 排查）----
   * 引擎 guard 拒绝（paramResult rc!=0）与 isolate 错误（error 事件）在
   * 历史上零去重：预设全量 apply / session 回放 / EQ 曲线节流下发 /
   * liveprog 编译失败重试，任何一条批量路径都会把 N 个拒绝排成一串
   * 4s SnackBar 连续弹出；同一问题反复出现时更是持续不断。
   * 用户诉求：「出问题通知一两次就够了」。
   * 口径：同一 (kind|key|msg) 在 [_kEventDedupWindowMs] 内只放行第一次，
   * 后续同因静默抑制（不 bump eventSeq、不动一次性事件字段）；
   * 窗口外再次出现视为新事件，正常提示。不同成因永远立即放行。 */
  String _lastEventKey = '';
  int _lastEventAt = 0;
  int _lastEventSuppressed = 0;

  /// 测试可注入的时钟（ epoch ms ）；null = 系统时钟。
  @visibleForTesting
  int? debugNowOverride;

  /// 被抑制的同因事件累计次数（诊断/测试用；放行时不清零，
  /// 由下一次同因抑制继续累加，窗口外重新出现时自然失去参照）。
  @visibleForTesting
  int get debugEventSuppressedCount => _lastEventSuppressed;

  /// 测试探针：当前已下发、等待引擎 paramResult ACK 的参数 id
  /// 集合（R-H04 用它断言回读镜像不产生回声写入）。
  @visibleForTesting
  Set<String> get debugPendingSentIds => Set.unmodifiable(_pendingSentAt.keys);

  /// 测试探针：进程内累计可视化清屏次数（看门狗/切换/会话边沿/
  /// 关电源共用同一实现，一次调用计一次）。
  @visibleForTesting
  int get debugVizClearCount => _vizClearCount;

  /// 参数下发时刻（id → epoch ms），用于测量 点击→引擎确认 回环耗时
  final Map<String, int> _pendingSentAt = {};

  /// isolate 未就绪期间的参数暂存（2026-12-07）。
  ///
  /// 实测（3208 条录制）：启动后 223ms 内 UI 把手写清单里 179 个参数全发了
  /// 出去，此时 `_toIso` 还是 null，全部落进 send.dropped。等 isolate 就绪
  /// 再回放时，[replaySessionToEngine] 只覆盖它自己清单里的项，bass.enable /
  /// convolver.enable / ddc.enable 等 23 个参数从头到尾没有任何 ack——
  /// 用户重启前调过的设置静默丢失。
  ///
  /// 这里按 id 去重暂存最后一条值：同一参数在就绪前被改多次，只有最终值
  /// 有意义。就绪后立即补发并清空。
  final Map<String, Map<String, dynamic>> _preReadyParamQueue = {};

  /// 就绪前是否已发生丢包（测试探针）。
  @visibleForTesting
  int get debugPreReadyParamCount => _preReadyParamQueue.length;

  /// 就绪前插件命令暂存（APP1-17）：PluginManager 命令此前直发
  /// _toIso，重启/连接窗口静默丢失且槽位永久 busy。FIFO 暂存，
  /// isoReady 后按序补发（上限防失控堆积）。
  final List<Map<String, dynamic>> _preReadyCommandQueue = [];
  @visibleForTesting
  int get debugPreReadyCommandCount => _preReadyCommandQueue.length;

  /// 回读对账（2026-10-16 决策 #4）：
  /// 防抖回读已发出、'params' 事件未归时置位；_readbackRequestedAt 为发出
  /// 时刻，_lastEditAt 为最近一次用户编辑时刻。若编辑晚于发出 → 该轮回读
  /// **过期**，归来的事件不得采用（否则把用户最新一次改动回滚成旧值）。
  bool _readbackPending = false;
  int _readbackRequestedAt = 0;
  int _readbackRequestId = 0;
  int _lastEditAt = 0;

  late final PluginManager pluginManager;

  /// 安装内置目录登记（资源计划 P2）：打包期 builtin_dirs.json
  /// 的运行时视图；无登记（开发/测试）时为空，全链回退旧口径。
  final BuiltinDirs builtinDirs = BuiltinDirs.load();

  /// 内置目录可用性（ensureBuiltinDirs 启动检查后填充）：
  /// 绝对路径 → 目录是否存在（含创建尝试后的结果）。UI 失效
  /// 标记优先读此表，缺项时按实时存在性判断。
  final Map<String, bool> builtinDirStatus = {};

  String? savedPluginPath;
  String savedPluginId = '';
  bool savedPluginBypass = false;
  bool savedPluginPdc = false;
  final List<SavedPluginSlot> savedPluginSlots = [];

  ReceivePort? _fromIso;

  /// 测试隔离开关（Issue #2）：testing=true 时跳过音频 isolate 拉起
  /// 与 session 落盘（构造回放/防抖自动保存/dispose 保存）。
  /// 磁盘沙箱本身已有 `ConfigManager.baseDir`（FLUTTER_TEST 自动指临时目录），
  /// 这里解决的是另一半：真 isolate（拉 DLL + 开 WASAPI 设备）与竞态回读。
  /// 生产代码一律默认 false，行为零变化。
  final bool _testing;
  bool get isTesting => _testing;

  /// [PATCHED-AuraDSP P-032] testing 模式下记录已下发的 setParam 载荷。
  /// 供回归测试断言"参数确实发到了引擎"——此前 testing 模式下 _toIso
  /// 为 null，send 静默丢弃，任何"漏发参数"类缺陷在单测里都测不出来
  /// （P-032 修的正是三处漏发）。
  final List<Map<String, dynamic>> sentParamsForTesting = [];

  /// 同 [sentParamsForTesting]，记录字符串参数（`eq.curve` / `liveprog.code` 等）。
  /// 只存 id + 长度：曲线/脚本全文不值得在测试里整段搬运，断言“有没有下发”
  /// 已足够（架构/插值切换只改曲线前缀，不下发独立参数）。
  final List<Map<String, dynamic>> sentStrParamsForTesting = [];

  /// testing 模式记录 source/sourcepause/sourceseek，供请求 id 与
  /// 传输命令行为测试直接断言；生产环境不产生此列表写入。
  @visibleForTesting
  final List<Map<String, dynamic>> sentSourceCommandsForTesting = [];

  /// testing 模式记录管线/桥类 viz 生产命令（capturemode/vaiomode/
  /// asiomode/vbmode 等），供测试源结束后恢复捕获链等链路断言。
  @visibleForTesting
  final List<Map<String, dynamic>> sentPipelineCommandsForTesting = [];

  @visibleForTesting
  int get debugSourceReqId => _sourceReqId;

  /// ChangeNotifier 保护成员的库内转发。
  ///
  /// 拆分后 AppModel 的方法迁入 `extension ... on AppModel`（part 文件），
  /// 而 `notifyListeners()` 是 `@protected`——扩展不是 ChangeNotifier 子类，
  /// 直呼触发 invalid_use_of_protected_member。所有迁出的方法统一改调
  /// `_notifyUi()`，与类体内 notifyListeners() 完全同义。
  bool _notifyScheduled = false;
  bool _disposed = false;

  /// 同帧多次变更合并为一次 notifyListeners（P0-2）：批量恢复/心跳边缘
  /// 场景避免 N 次整树重建。microtask 在本帧绘制前执行，交互无感知。
  /// 测试模式（AppModel(testing:true)）保持同步通知——既有断言按
  /// 「setParam 调用后立刻可数」编写，合并属生产侧优化。
  void _notifyUi() {
    // 复核（2026-12-17）：_notifyUi 在 dispose 之后仍可能由延迟回调进入；
    // 先收敛显示声道数会把值写进已 dispose 的 vizChannelCount。
    if (_disposed) return;
    // S3：任何状态变更顺带把显示声道数向合成值收敛（流活跃时
    // 内部自跳过），使静默改设置/端点改格式即时反映到主页与
    // 输入级等只监听 vizChannelCount 的显示面。
    refreshDisplayChannelCount();
    if (_testing) {
      if (!_disposed) notifyListeners();
      return;
    }
    if (_notifyScheduled || _disposed) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }

  // ignore: prefer_initializing_formals (testing 是公开测试 API，不可用 this._testing 私有形参)
  AppModel({
    bool testing = false,
    PluginDirsPort? pluginDirs,
    RegistryPort? registry,
    WindowsSystemPort? windowsSystem,
    WindowPort? window,
    AudioCapturePort? audioCapture,
    AudioDeviceEnumPort? audioDevices,
    LinuxAudioPort? linuxAudio,
    SystemMonitorFactory? systemMonitorFactory,
    ShizukuPort? shizuku,
    RootEffectPort? rootEffect,
    AppIconPort? appIcon,
    SystemFxPort? systemFx,
    TestSourcePort? testSource,
  }) : _testing = testing,
       pluginDirs = pluginDirs ?? const NullPluginDirs(),
       registry = registry ?? const NullRegistry(),
       windowsSystem = windowsSystem ?? const NullWindowsSystem(),
       window = window ?? NullWindowPort(),
       audioCapture = audioCapture ?? const NullAudioCapture(),
       audioDevices = audioDevices ?? const NullAudioDeviceEnum(),
       linuxAudio = linuxAudio ?? const NullLinuxAudioPort(),
       systemMonitorFactory =
           systemMonitorFactory ?? const NullSystemMonitorFactory(),
       shizuku = shizuku ?? const NullShizukuPort(),
       rootEffect = rootEffect ?? const NullRootEffectPort(),
       appIcon = appIcon ?? const NullAppIconPort(),
       systemFx = systemFx ?? const NullSystemFxPort(),
       testSource = testSource ?? const NullTestSource() {
    config = ConfigManager.load();
    // 加载端收口：不再保留旧版/被篡改的任意 MilkDrop 原生路径；
    // 非法值直接清空并覆盖 config.json，不做隔离或兼容迁移。
    final sanitizedViz = sanitizeLoadedVisualizerConfig(config.visualizerConfig);
    if (sanitizedViz != config.visualizerConfig) {
      config.visualizerConfig = sanitizedViz;
      ConfigManager.save(config);
    }
    // 调试模式持久开（第四十四轮 S4）：配置要求开且命令行未
    // 开时，运行时补开结构化调试流。
    if (!_testing && config.debugMode) {
      DebugTrace.instance.setEnabledRuntime(true);
    }
    // 氛围背景开关的页面级订阅源：外壳用 IndexedStack 保活、页面实例缓存，
    // 模型 notifyListeners 不会让保活页重建（Settings 还是模态覆盖层，
    // visiblePage 也不变）。凡「设置里改、别的页要立刻响应」的开关都必须
    // 走这样一个 ValueListenable，否则改了配置但画面不动。
    ambientEnabled = ValueNotifier<bool>(config.ambientSpectrum);
    // 关窗偏好下发窗口端口（第十二轮 A1）：托盘 init 在 main._boot
    // 里先行，这里把持久化的偏好补推给它（默认 true 与端口默认一致）。
    this.window.setCloseToTray(config.closeToTray);
    // 可视化配置：config.json 是跨重启持久化副本，这里建立运行时真相源。
    // 随后 SessionMemory.restoreMemoryImage 会再用会话快照覆盖（若存在）。
    visualizerConfig = ValueNotifier<VisualizerConfig>(
      effectiveVisualizerConfig(config.visualizerConfig),
    );
    channelsCountMode = config.channelsCountMode.clamp(0, 1);
    final cc = config.channelsCount;
    channelsCount = (cc == 2 || cc == 4 || cc == 6 || cc == 8) ? cc : 2;
    // 8ch 布局只随会话记忆（sessionOnly），config 不持有：
    // 构造期先归零，restoreMemoryImage 若存在会话快照再恢复。
    channelsLayout = 0;
    headTrackerPort = config.headTrackerPort >= 1 &&
            config.headTrackerPort <= 65535
        ? config.headTrackerPort
        : 4242;
    // 存量 audioMode 归一化到当前平台合法集，并收口范式类别一致性
    // （2026-12-29 owner 第一批反馈：旧默认 sysapo × pipeline 混合态
    // 让状态层按 APO 能力/影子运行而界面仍显示管线范式）。
    final modeFix = AudioModes.reconcileMode(
      audioMode: config.audioMode,
      modeCategory: config.modeCategory,
      attachmentMode: config.attachmentMode,
      pipelineInput: config.pipelineInput,
      pipelineOutput: config.pipelineOutput,
      asioFlavor: config.asioFlavor,
    );
    audioMode = modeFix.audioMode;
    if (config.audioMode != audioMode ||
        config.modeCategory != modeFix.modeCategory ||
        config.asioFlavor != modeFix.asioFlavor) {
      config.audioMode = audioMode;
      config.modeCategory = modeFix.modeCategory;
      config.asioFlavor = modeFix.asioFlavor;
      ConfigManager.save(config);
    }
    if (!testing) {
      // 守护进程（增强模式）可能在 App 退出期间仍在守望：启动后延迟
      // 对齐一次（等引擎 isolate 建好再开回放/viz 轮询）。
      if (PlatformProfile.isAndroid) {
        Timer(const Duration(milliseconds: 1500), () {
          unawaited(adoptWatchDaemonIfRunning());
        });
      }
      // 可视化清屏看门狗（第四十九轮 S4）：1 秒一拍，断流或
      // 持续静默超 3 秒即统一清屏（见 state_events 的
      // vizWatchdogTick）。句柄随模型释放。
      _vizWatchdogTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => vizWatchdogTick(),
      );
      checkAsioDriverStatus();
      checkApoStatus(silent: true);
      // VAIO 崩溃断路器消费点：必须早于 isolate ready 的自动
      // 起桥（ready 处理在 state_events）。消费即删，本次跳过
      // 只生效一轮。
      if (PlatformProfile.supportsBridges &&
          VaioBootGuard.consume(ConfigManager.dataDir)) {
        vaioBootGuardTripped = true;
        dbgLog(
          'vaio-guard: previous session ended uncleanly with the '
          'VAIO bridge running; autostart will be skipped once',
        );
      }
      if (PlatformProfile.supportsBridges) {
        final rebootUptime = VaioRebootState.read(ConfigManager.dataDir);
        if (rebootUptime != null) {
          vaioRebootPending = true;
          vaioRebootUptimeMs = rebootUptime;
        }
      }
    }
    // VB 总线掩码：0 现在是合法状态（用户显式全关），不再回填全开；
    // 键缺失时 fromJson 已给出厂默认 0x03（A1/A2）。
    vbBusMask = config.vbBusMask & 0xFF;
    // 按路插件掩码：0（全关）是用户显式选择，直接取用；键缺失时
    // fromJson 已给出厂默认 0x03（A1/A2）。
    vbPluginGroupMask = config.vbPluginGroupMask & 0xFF;
    /* C4：按真实采样率重建 EQ 网格。必须放在 config 加载之后 ——
     * 字段初始化器早于构造函数体，那时 config 还是默认值。
     * 不重建的话，低采样率用户拿到的是含越界频点的出厂网格。 */
    _rebuildEqGridForSampleRate(notify: false);
    locale = Locale(config.locale);
    themeId = AuraThemeId.values.firstWhere(
      (t) => t.name == config.themeId,
      orElse: () => AuraThemeId.auraDark,
    );
    pluginManager = PluginManager(
      // APP1-17：走 send() 统一暂存口径，不再直发 _toIso。
      commandSender: (msg) => send(msg),
    )..locale = locale;
    // F-3：启动即同步 VB 多总线标志（配置里已是 vbcallback 时，-1 路
    // 从一开始就不是合法路——不能等首次模式切换才生效）。
    pluginManager.setVbMultiBus(audioMode == 'vbcallback');
    pluginManager.setApoShadow(
      modeCaps.pluginProcessing == PluginProcessing.apo,
    );
    pluginManager.addListener(notifyListeners);
    // 资源计划 P2：先做内置目录启动检查/创建，再归一插件扫描
    // 目录（其两级内置条目依赖登记与状态）。
    ensureBuiltinDirs();
    // 2026-10-28：扫描目录单源在 config.pluginScanDirs；该方法同时
    // 补内置条目、首次播种平台目录并同步参与扫描的目录集。
    ensurePluginScanDirs();
    pluginManager.loadCache();

    // 捕获态镜像（M-A3）：原生侧是唯一真相源，这里只跟着改 UI 与旁路。
    // 用户撤销投射、泵内异常都从这条流回来，不必轮询。
    // 注意 `this.` —— 构造参数同名且可空，裸名会解析到参数上。
    _captureSub = this.audioCapture.changes.listen(_onCaptureStatus);

    // 四模式探测（B5b）：Android 上异步取一次（root/模块/Shizuku 三态），
    // 失败保持默认"全不可用"，不阻塞启动。
    if (this.shizuku is! NullShizukuPort) {
      refreshAndroidModeProbe();
    }

    if (config.autoRestoreSession && !_testing) {
      final session = SessionMemory.load();
      if (session != null) {
        // 回放守卫：restoreMemoryImage → apply 会触发各 setter 的
        // scheduleAutoSave；不置位则启动 500ms 后必把刚读入的数据
        // 原样写回磁盘（自写），且与引擎异步 getParams 存在竞态窗口。
        _isReplayingSession = true;
        var restored = false;
        try {
          restored = SessionMemory.restoreMemoryImage(this, session);
        } finally {
          _isReplayingSession = false;
        }
        // 恢复失败（结构损坏/非当前 schema）时 restoreMemoryImage 已隔离
        // 原件；此处绝不能再用半恢复状态立刻 save 覆盖证据。
        if (restored) {
          // 第五轮 S1 对齐：恢复中的规范化/派生（audioMode normalize、
          // 管线输出推导等）只落在内存，磁盘仍是旧快照——立即对齐
          // 一次，防旧快照里的过期路由字段在后续启动继续回滚派生值。
          saveSessionNow();
        } else {
          // 恢复异常/结构不可用：restoreMemoryImage 已隔离原件；本次
          // 不再保存半恢复状态，避免它成为下一次启动的“新真相”。
          // RV22-APP-01：隔离本身也可能失败（原件仍在原位），独立
          // hold 保证回放补存/直写都不能覆盖它，仅用户编辑解除。
          _sessionSaveSuppressed = true;
          _sessionQuarantineHold = true;
        }
      } else if (SessionMemory.originalLeftInPlace) {
        // APP-27（2026-12-20）：文件读不出 / 非当前 schema 且隔离失败——原件
        // （可能是未来版本写的数据）还在原位。此时保存默认态等于把它直接
        // 覆盖掉。本次启动不落盘；用户第一次真实编辑会解除抑制。
        _sessionSaveSuppressed = true;
        _sessionQuarantineHold = true;
      } else {
        saveSessionNow();
      }
    }
    if (!_testing) {
      // 第十二轮 B1：开机/启动自动附加（内部按模式、记忆目标、
      // 目标存在性、未附加四重自门控；放在会话恢复之后，确保
      // 恢复出的模式/目标就是裁定依据）。
      unawaited(maybeAutoAttachApo());
    }
    if (!_testing) _spawn();
  }

  /// vendor 链 12 stage 白名单（与引擎 kAuraStages 对齐；Issue #4）。
  ///
  /// 链页展示序混有 engine 自研 stage（gate/filter/dyneq/…），而 vendor
  /// JamesDSPRebuildChain 要求恰好 12 个已知 id——混发必 E_PARAM。
  /// 此处过滤只保序去杂，不补不增：缺 vendor id 时引擎照常拒收并 set_error。
  /// engine 自研 stage 的顺序本就钉死在 process_stereo_chain，过滤不丢任何功能。
  static const _vendorStageIds = {
    'tube',
    'comp',
    'bass',
    'eq',
    'arbmag',
    'convolver',
    'ddc',
    'liveprog',
    'crossfeed',
    'stereo',
    'reverb',
    'output',
  };

  static String filterVendorOrder(String order) => order
      .split(',')
      .map((s) => s.trim())
      .where(_vendorStageIds.contains)
      .join(',');

  /// SES-4（2026-11-30 增量审查）：chainOrder 入口规范化。引擎
  /// JamesDSPRebuildChain 要求 12 个 vendor id 恰好各一次：重复/
  /// 未知/残缺串会被引擎拒收（链保持旧序），而展示侧却按收敛序
  /// 呈现，两边不一致；超长串还会无界落盘。故存储与下发统一先
  /// 规范化——与展示侧同一收敛口径（[vendorSubsequenceOf] 保序
  /// 去重、丢未知、缺失按默认相对序回插），'output' 恒居末位
  /// （链卡既有约定：vendor 子序 + ',output'）。
  static String normalizeChainOrder(String order) {
    final ids = order
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    return '${vendorSubsequenceOf(ids).join(',')},output';
  }

  /* ---- 多段图形均衡器（Phase 3） ---- */

  /// C4：按当前采样率重建 EQ 频率网格，增益按**频率**重新映射。
  ///
  /// 裁掉高频带时不能简单截断 gains —— 那样低频段的增益会整体错位。
  /// 这里对每个新频点取旧网格中最接近的旧频点上的增益，
  /// 于是 Nyquist 以内的部分行为完全不变，只有越界的频带连同其增益一起消失。
  /// 采样率变更后由调用方触发，重建网格并把新值落盘。
  /// 进程内模式：重启 isolate（spawn 路径按新采样率建链，就绪后走标准 session
  /// 回放：参数/脚本/IR/插件/音源/bypass 全回来，约 1 秒静音间隙）。
  /// 桥模式跟对端走：仅落盘（回进程内/下次启动生效），设置页有 hint 明示。
  bool _pendingRestartPush = false; // isolate 重启后就绪时重推音源/bypass

  /// isolate 生成时带入的采样率（全面复审 S4 / ENG-2）：桥模式
  /// 下改采样率只落盘，isolate 仍按此旧率运行；切回进程内模式
  /// 时与 config.sampleRate 比对、不符则重启 isolate 生效。
  int isolateSpawnSampleRate = 0;

  /// isolate 重启（采样率等 spawn 期配置变更用）：关旧端口、杀旧实例、重起。
  /// 就绪后标准回放 + _pendingRestartPush 重推音源/bypass。
  int _restartToken = 0;

  /// spawn 代际（2026-12-06 全库审查 R8）：每次 `_spawn()` 单调递增，spawn
  /// 回调只认自己这一代——迟到实例立即 kill 且不得写 `_iso`。
  int _spawnSeq = 0;

  /// 当前 spawn 的落定 future（成功/失败都算落定）。restart 先等它再决定
  /// 停谁：首实例尚未 spawn 完成时 `_iso` 还是 null，不等就再 spawn 会让
  /// 两个音频 isolate（各持一份引擎与音频泵）并行存活。
  Future<void>? _spawnSettled;

  /// 托盘可见性监听是否已订阅：_spawn() 每次（含重启）都会调用，
  /// 旧实现每次都 addListener → 重启一次叠一个监听（重复下发
  /// setVizSuspended 且常驻泄漏）。
  bool _trayVisibilitySubscribed = false;

  // fatal-backoff 重试计数（'ready' 到达即清零；只对设备失效用）。
  int _fatalRetries = 0;

  // APP1-85：连接看门狗与退避重试（10 s 超时；2/4/8 s 三次退避）。
  final EngineConnectRetry _connectRetry = EngineConnectRetry();
  Timer? _connectTimer;
  Timer? _connectRetryTimer;

  // eq.curve 节流状态（常量 A3 与下发逻辑见 state_eq.dart）。
  String? _pendingEqCurve;
  Timer? _eqCurveTimer;
  DateTime _lastEqCurveSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 引擎实测响应（dB），长度 [eqResponsePoints]；null 表示尚未取得。
  /// 绘制时应与 [eqResponseCurve] 比对，不一致说明已过期，需回退近似。
  List<double>? eqResponseDb;

  /// [eqResponseDb] 的实际上限频率：引擎按采样率 Nyquist 收窄，
  /// 不能假设恒为 20000Hz。
  double? eqResponseFMax;

  /// [eqResponseDb] 对应的曲线字符串，用于失效判定。
  String? eqResponseCurve;

  Timer? _eqResponseTimer;

  /* ---- Liveprog 频率响应实测缓存（C++ 隔离宿主，立体声 + MC 分账） ---- */
  static const int lpResponsePoints = 129;
  final Map<String, ({double fMax, List<double> gainsDb})> lpResponseCache = {};
  final Map<String, ({double fMax, List<double> gainsDb})> lpMcResponseCache =
      {};
  final Set<String> _lpProbeInFlight = {};
  final Set<String> _lpProbeFailedKeys = {};
  Timer? _lpResponseTimer;
  String _lpActiveSpectrumChannel = 'FL';

  /// UI 侧的引擎句柄。探针必须由 **UI isolate** 直接调用：
  /// 音频 isolate 正在驱动 WASAPI，在那里跑 29 ms 的探针必然造成 underrun。
  AuraDspLib? _ffiLib;

  /* ---- 组件级微型延迟（真实脉冲响应实测，非查表） ---- */

  /// 实测得到的组件算法延迟（毫秒）。未探测过的组件返回 null，
  /// UI 必须显示"未测量"而不是编一个数字。
  final Map<String, double> _measuredLatencyMs = {};

  /// 测试专用：注入一个“已实测”值，验证它只影响卡片展示、不进总延迟。
  @visibleForTesting
  void debugSetMeasuredLatency(String compId, double ms) {
    _measuredLatencyMs[compId] = ms;
    _notifyUi();
  }

  /// 正在探测中的组件（UI 据此显示进度并禁用重复点击）。
  final Set<String> _probing = {};
  /// 每组件延迟探针代际：参数/文件资源变化时递增，迟到结果按代际丢弃。
  final Map<String, int> _latencyEpoch = {};

  /// APP-12（2026-12-21）：延迟探针串行队列（见 state_events.dart 的
  /// refreshComponentLatency / _drainLatencyProbeQueue）。
  final List<({String compId, int attempt, Completer<void> done})>
      _latencyProbeQueue = [];
  bool _latencyProbeRunning = false;

  /// 第三方插件槽位累计延迟（ms）：全链路延迟的插件部分。
  ///
  /// R-05：全链路延迟的拆分口径只在这里算一次，频响分析器等消费方
  /// 直接读取本 getter，不得再自行遍历槽位做样本→毫秒换算。
  double get pluginChainLatencyMs {
    double totalMs = 0.0;
    if (deviceRate <= 0) return 0.0;
    for (var s = 0; s < PluginManager.kMaxSlots; s++) {
      if (pluginManager.isSlotActive(s) && !pluginManager.isSlotBypassed(s)) {
        totalMs += samplesToMs(pluginManager.getSlotLatency(s), deviceRate);
      }
    }
    return totalMs;
  }

  /// 核心效果器链累计延迟（ms）= 引擎聚合唯一值；旁路时为 0。
  /// 不再用 fullChain − plugin 反推（那会把插件误差/路径误算进核心）。
  double get coreChainLatencyMs {
    if (!powerOn) return 0.0;
    return engineCoreLatencyMs;
  }

  /// 全链路算法延迟（ms）：引擎核心聚合 + 第三方插件槽位延迟。
  /// 2026-12-21 起不再逐组件实测求和——探针只用于卡片展示，不能决定总延迟。
  double get fullChainLatencyMs {
    // 旁路/电源关闭：算法链不参与输出，只有设备缓冲路径仍在。
    if (!powerOn) return 0.0;
    return engineCoreLatencyMs + pluginChainLatencyMs;
  }

  /// 该组件当前可显示的延迟，带来源与模式（实测 / 实时推算 / 零延迟 / 未测定）。
  ({double ms, bool measured, bool estimated, LatencyMode mode})
  componentLatency(String compId) {
    // 2026-12-21：post 是 limiter 的 UI 别名，统一读同一份实测/估算。
    if (compId == 'post') compId = 'limiter';

    // 实测优先：脉冲探针成功后，measured 覆盖引擎表的 formula 值。
    final m = _measuredLatencyMs[compId];
    if (m != null) {
      return (
        ms: m,
        measured: true,
        estimated: false,
        mode: LatencyMode.measured,
      );
    }

    // 探测中优先于引擎表，给徽标真实的“测定中”反馈。
    if (_probing.contains(compId)) {
      return (
        ms: 0.0,
        measured: false,
        estimated: false,
        mode: LatencyMode.probing,
      );
    }

    // 无实测时使用引擎分组件表（estimated fallback）。
    if (compId == 'bass_shaping') {
      final shelf = engineComponentLatencyMs['shelf'];
      final mono = engineComponentLatencyMs['bassmono'];
      if (shelf != null || mono != null) {
        return (
          ms: (shelf ?? 0.0) + (mono ?? 0.0),
          measured: false,
          estimated: true,
          mode: LatencyMode.estimated,
        );
      }
    }
    final engineLatency = engineComponentLatencyMs[compId];
    if (engineLatency != null) {
      return (
        ms: engineLatency,
        measured: false,
        estimated: true,
        mode: LatencyMode.estimated,
      );
    }
    // 3. 算法与参数实时精确推算（非硬编码常数，基于当前滑块/资源/模型计算）
    if (compId == 'convolver' &&
        convEnabled &&
        convReady &&
        convFrames > 0 &&
        deviceRate > 0) {
      final ms = samplesToMs(convFrames, deviceRate);
      return (
        ms: ms,
        measured: false,
        estimated: true,
        mode: LatencyMode.estimated,
      );
    }

    if ((compId == 'post' || compId == 'limiter') && limiterOn) {
      // Limiter 只有开前瞻时才有 1.5ms 延迟线；默认 lookahead=0 是
      // 0ms 实时模式。旧实现无条件报 1.5ms，刷新实测后变 0.0ms，
      // 造成「首次 1.5 → 刷新 0.0」的不一致（2026-12-04 真机实报）。
      if (limiterLookahead) {
        // 2026-12-21：与引擎 compute_latency 同一公式 la_len = int(1.5ms×fs+0.5)，
        // 延迟线实占 la_len-1 帧；不再硬编码 1.5ms（48k 实际 71 帧=1.4792ms）。
        final rate = deviceRate > 0 ? deviceRate : 48000;
        final laLen = (0.0015 * rate + 0.5).floor();
        final ms = laLen > 1 ? (laLen - 1) / rate * 1000.0 : 0.0;
        return (
          ms: ms,
          measured: false,
          estimated: true,
          mode: LatencyMode.estimated,
        );
      }
      return (
        ms: 0.0,
        measured: false,
        estimated: false,
        mode: LatencyMode.unmeasured,
      );
    }

    return (
      ms: 0.0,
      measured: false,
      estimated: false,
      mode: LatencyMode.unmeasured,
    );
  }

  /// 采样率/延迟相关配置变化后丢弃实测值，迫使下一次 UI 自动探针重测。
  void invalidateMeasuredLatency(String compId) {
    _latencyEpoch[compId] = (_latencyEpoch[compId] ?? 0) + 1;
    if (_measuredLatencyMs.remove(compId) != null) _notifyUi();
  }

  void invalidateAllMeasuredLatencies() {
    for (final k in _latencyEpoch.keys.toList()) {
      _latencyEpoch[k] = _latencyEpoch[k]! + 1;
    }
    if (_measuredLatencyMs.isEmpty) return;
    _measuredLatencyMs.clear();
    _notifyUi();
  }

  /// 该组件是否支持实测。
  ///
  /// 必须与引擎 `probe_is_supported`（engine/chain/engine_probe.cpp 的
  /// kSupported 表）保持一致——历史上这个集合与引擎两张皮：UI 给 ↻ 但
  /// 引擎一律返回 -1，用户点任何一次都只得到「未测量」（2026-10-16 修）；
  /// 2026-10-18 再修反向漂移：haas（引擎注释明示探针结构性失明，必测出
  /// 0ms 造假）与 bass_shaping（引擎无此 id，其探针名是 shelf）曾在本
  /// 集合中，配 refreshComponentLatency 的假测量分支把标称值冒充实测。
  /// 现集合 = 引擎 kSupported 中有卡片的部分 + 两个资源型组件
  /// （convolver / ddc：资源已加载时可测，未加载时如实报「未测量」）。
  /// param_contract_test Part G 以引擎源文件断言该集合不得越界。
  /// 2026-10-19：haas / spatial 入列——引擎探针改逐声道首非零取最大后
  /// 两者均可如实测量（haas 测当前延迟、spatial 测 0ms 诚实链延迟）。
  static bool isLatencyProbeSupported(String compId) =>
      kLatencyProbeIds.contains(compId);

  /// 该组件是否显示 ↻ 刷新按钮（探针支持集与别名见 effect_registry.dart）。
  /// 2026-10-19：haas/spatial 探针已支持后，全部卡片都是真探针或别名探针
  /// ——三档口径收敛为两档，不再有「只刷新标称」的档位。
  static bool hasLatencyRefresh(String compId) =>
      isLatencyProbeSupported(compId) ||
      kLatencyProbeAliases.containsKey(compId);

  void toggleBypass() {
    bypass = !bypass;
    notifyListeners();
    send({'cmd': 'bypass', 'value': bypass});
  }

  void _setBypass(bool value) {
    if (bypass == value) return;
    bypass = value;
    send({'cmd': 'bypass', 'value': bypass});
  }

  void resetConfig() {
    // 取消所有待写 timer，避免 reset 后 300/500ms 的 timer 把旧状态写回。
    _debounceSaveTimer?.cancel();
    _debounceSaveTimer = null;
    _lpCodeReloadTimer?.cancel();
    _lpCodeReloadTimer = null;
    _vizConfigSaveTimer?.cancel();
    _vizConfigSaveTimer = null;
    _eqCurveTimer?.cancel();
    _eqResponseTimer?.cancel();
    _lpResponseTimer?.cancel();

    _isReplayingSession = true;
    try {
      config = ConfigManager.resetToDefaults();
      // 可视化配置同属 config.json：复位必须同步刷新运行时真相源。
      visualizerConfig.value =
          effectiveVisualizerConfig(config.visualizerConfig);

      // 全量 DSP 参数回默认基线（含 visualizer/效果/脚本使能）。
      // apply 内部按节隔离错误；基线来自 assets/defaults.json，未预载
      // 时 defaultPreset() 退回全默认模型快照。
      PresetLibrary.apply(
        this,
        PresetLibrary.defaultPreset(),
        respectSystemFx: false,
      );

      // 会话级/设备字段（不在预设系统里）单独复位。
      channelsMode = 0;
      channelsUpmixFill = 0;
      channelsCountMode = config.channelsCountMode;
      channelsCount = config.channelsCount;
      channelsLayout = 0;
      audioMode = AudioModes.normalize(config.audioMode);
      vbBusMask = config.vbBusMask & 0xFF;
      vbPluginGroupMask = config.vbPluginGroupMask & 0xFF;
      headTrackerPort = config.headTrackerPort;
      themeId = AuraThemeId.values.firstWhere(
        (t) => t.name == config.themeId,
        orElse: () => AuraThemeId.auraDark,
      );
      locale = Locale(config.locale);
      appearanceTick.value++;
      ambientEnabled.value = config.ambientSpectrum;
      // 布局恒为 0：仍下发一次，覆盖引擎侧可能残留的旧布局（5.1.2 已移除）。
      setInt(ParamId.channelsLayout, 0);
      setInt('channels.mode', 0);
      setInt('channels.countMode', config.channelsCountMode);
      setInt('channels.upmix_fill', 0);
      setInt('channels.count', config.channelsCount);
      source51Mode = 0;
      send({'cmd': 'source51', 'value': 0});
      _setBypass(false);
      setGraphOrder(AppModel.normalizeChainOrder(''));
      _rebuildEqGridForSampleRate(notify: false);

      // 外部资源/脚本/插件运行时状态复位；文件本身不删除（与 UI 文案一致）。
      clearConvolver();
      clearVdc();
      // APP-37：HRIR 同属外部资源，此前漏清——复位后界面仍显示旧 profile。
      clearHrtfProfile(deleteFile: false);
      unloadLiveprog();
      unloadLiveprogMc();
      setArbmagString('');
      lpCode = null;
      lpDraftCode = null;
      lpMcCode = null;
      lpMcDraftCode = null;
      savedPluginSlots.clear();
      savedPluginPath = null;
      savedPluginId = '';
      savedPluginBypass = false;
      savedPluginPdc = false;
      for (var s = 0; s < PluginManager.kMaxSlots; s++) {
        if (pluginManager.isSlotActive(s) ||
            pluginManager.getSlotPlugin(s) != null) {
          send({'cmd': 'pluginSlotUnload', 'slot': s});
        }
      }

      // 预设身份/锚点归零：不保留旧预设名，也不再用旧指纹判脏。
      activePresetName = null;
      activePresetIsFactory = null;
      presetDirty = false;
      presetPartiallyApplied = false;
      appliedPresetFingerprint = PresetLibrary.fingerprintOf(this);
    } finally {
      _isReplayingSession = false;
    }
    SessionMemory.clear();
    // 退出时不得把旧模型状态写回；第一次用户编辑会自动解除。
    _sessionSaveSuppressed = true;
    // 用户显式恢复默认且原件已清：quarantine hold 无对象，解除。
    _sessionQuarantineHold = false;
    notifyListeners();
  }

  /// 废除品质档限定拦截，所有效果均自由放行
  @override
  void dispose() {
    _disposed = true;
    // LNX-REV-03：退出前先卸 Linux 虚拟 sink（同步 PA 清理，
    // 赶在进程结束前完成；内部自吞异常）。
    if (!_testing) unloadLinuxVirtualSinkOnExit(); // APP1-18
    _rootEffectOpGen++;
    _systemFxOpGen++;
    _captureOpGen++;
    // 让任何在途的 isolate 重启/重试在下一个检查点自行退出（细审 #15）。
    _restartToken++;
    _cancelConnectTimers();
    _stopRootVizPolling();
    _stopRootEnhancedWatcher();
    systemFxSyncTimer?.cancel();
    systemFxSyncTimer = null;
    _testSourcePollTimer?.cancel();
    _testSourcePollTimer = null;
    unawaited(testSource.stop());
    if (systemFxAttached) {
      systemFxAttached = false;
      unawaited(systemFx.detach());
    }
    if (rootEffectAttached) {
      rootEffectAttached = false;
      unawaited(rootEffect.detach());
    }
    if (captureOn || _captureStarting) {
      captureOn = false;
      _captureStarting = false;
      unawaited(audioCapture.stop());
    }
    _captureSub?.cancel();
    _captureSub = null;
    _vizGeneration++; // 销毁后的迟到 viz 一律失效
    hbTick.dispose();
    appearanceTick.dispose();
    connTick.dispose();
    visiblePage.dispose();
    ambientEnabled.dispose();
    visualizerImmersive.dispose();
    visualizerInnerBack.dispose();
    visualizerConfig.dispose();
    _headTracker.stop();
    _hrtfImportGen++;
    _hrtfImportTimer?.cancel();
    window.visibleListenable.removeListener(_onWindowVisibilityChanged);
    _trayVisibilitySubscribed = false;
    _debounceSaveTimer?.cancel();
    _lpCodeReloadTimer?.cancel();
    _lpCompileWatchdog?.cancel();
    _lpMcCompileWatchdog?.cancel();
    _vizWatchdogTimer?.cancel();
    _vizWatchdogTimer = null;
    _sysMonitor?.stop();
    _sysMonitor = null;
    _linuxSysMonitor?.stop();
    _linuxSysMonitor = null;
    _eqCurveTimer?.cancel();
    _eqResponseTimer?.cancel();
    _lpResponseTimer?.cancel();
    // 可视化 config 写盘防抖：退出前补一次同步落盘，避免最后一次改动丢失
    if (_vizConfigSaveTimer != null) {
      _vizConfigSaveTimer!.cancel();
      _vizConfigSaveTimer = null;
      ConfigManager.save(config);
    }
    // 测试隔离：testing 构造不落盘（且 _iso/_fromIso 本来就是 null，?. 本就安全）。
    if (!_testing) {
      // 清除会话/恢复默认后的退出不得把旧状态重新写回，否则 UI
      // 「下次启动使用默认设置」的承诺会被 dispose 直接违背。
      if (!_sessionSaveSuppressed && !_sessionQuarantineHold) {
        saveSessionNow();
      }
      // 正常退出 = 干净收尾：解除 VAIO 断路器布防（桥还在跑
      // 也不算未净退出——进程是被正常关闭的）。
      VaioBootGuard.disarm(ConfigManager.dataDir);
    }
    _toIso?.send({'cmd': 'shutdown'});
    _iso?.kill(priority: Isolate.beforeNextEvent);
    _fromIso?.close();
    // viz 数据面（含 spectrum）由 VizHub 一次性释放；此处不得再单独
    // dispose 转发 getter，否则同一 notifier 会被释放两次。
    projectmPcmSnapshot.dispose();
    vizHub.dispose();
    eventSeq.dispose();
    pluginManager.removeListener(notifyListeners);
    pluginManager.dispose();
    super.dispose();
  }
}

/// dBFS 线性表读数（等宽显示用）
String dbfsText(double db) {
  if (db <= -90) return '-INF';
  final v = db.abs() < 0.05 ? 0.0 : db;
  return '${v >= 0 ? '' : '-'}${v.abs().toStringAsFixed(1)}';
}

/// 延迟徽标配色档位：四阶声学色彩动力学（直通/零开销为弱灰，录音监听级为绿，影视游戏级为金，缓冲级为红）
/// 全链路效果器延迟计算与显示状态模式
enum LatencyMode {
  measured, // 真实脉冲响应实测（实测值，实线高保真绿）
  estimated, // 算法/参数实时精准推算（动态推算值，带 ≈ 前缀）
  probing, // 正在测定中（高频脉冲）
  zero, // 零延迟或直通（沉稳次级灰）
  unmeasured, // 未测定（微弱灰）
}

/// 延迟展示与换算的唯一入口：格式化、配色、样本→毫秒一律走这里。
/// 新增展示点不得再手写 `toStringAsFixed(1)` 或 `samples / rate * 1000`。
abstract final class LatencyPresenter {
  /// 一位小数的毫秒数值（供 StatReadout 等数值/单位分离的控件使用）。
  static String number(double ms) => ms.toStringAsFixed(1);

  /// 标准展示串：`12.3 ms`。
  static String format(double ms) => '${number(ms)} ms';

  /// 延迟挡位配色（唯一规范）：按实测毫秒分档，与实测/估算模式无关。
  /// ≤5ms 绿 / ≤15ms 黄绿 / ≤30ms 琥珀 / >30ms 橙红。
  static Color tierColor(double ms, AuraPalette p) {
    if (ms <= 5.0) return p.success;
    if (ms <= 15.0) return p.accent;
    if (ms <= 30.0) return p.warning;
    return p.accent2;
  }

  /// 聚合延迟配色（主监视舱 / 首页读数等无模式场景）。
  static Color color(double ms, AuraPalette p) {
    if (ms <= 0) return p.textDim;
    return tierColor(ms, p);
  }

  /// 模式感知配色（组件级延迟徽标）：颜色一律按挡位，不随模式偏色。
  static Color colorByMode({
    required LatencyMode mode,
    required double ms,
    required AuraPalette p,
  }) {
    switch (mode) {
      case LatencyMode.probing:
        return p.accent;
      case LatencyMode.measured:
      case LatencyMode.estimated:
      case LatencyMode.zero:
        return tierColor(ms, p);
      case LatencyMode.unmeasured:
        return p.textDim;
    }
  }
}

/// 样本数 → 毫秒（唯一换算口径）；采样率未知（0）时返回 0，避免 NaN/Infinity。
double samplesToMs(int samples, int rate) =>
    rate > 0 ? samples / rate * 1000.0 : 0.0;
