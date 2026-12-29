/*
 * config.dart — AuraDSP 全局外置配置中心
 *
 * 职责：接管原本散落在代码各处的硬编码参数（采样率、缓冲区、安全阈值、界面偏好等）。
 * 存储路径：ConfigManager.baseDir/config.json
 *（Windows: %APPDATA%/AuraDSP；其它: ~/.config/auradsp）。
 * 启动时自动加载，缺失时自动生成标准模板，支持热更新与重置。
 */

import 'dart:io';

import 'defaults/defaults_layer.dart';
import 'io/document_store.dart';
import 'io/resource_gate.dart';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'audio_modes.dart';
import 'plugins/plugin_scan_dirs.dart';
import 'visualizer_types.dart';
import '../platform/platform_profile.dart';

import 'error_sink.dart';
/// 配置字段安全取读（APP1-31）：类型损坏的合法 JSON 逐字段回落
/// 默认，不抛 TypeError 崩启动（坏档隔离只管解析失败，管不了
/// 类型损坏）。
Map<String, dynamic> _cfgMap(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : {};
String? _cfgStr(Object? v) => v is String ? v : null;
int? _cfgInt(Object? v) => v is num && v.isFinite ? v.toInt() : null;
double? _cfgDouble(Object? v) =>
    v is num && v.isFinite ? v.toDouble() : null;
bool? _cfgBool(Object? v) => v is bool ? v : null;

class AppConfig {
  /// 可视化帧率默认值。核显上 30fps 的全窗口重绘会把 GPU 顶到 ~70%
  ///（L-15 / §13.4.27.3），默认降到 20。
  static const int defaultVizFps = 20;

  // 音频引擎参数
  int sampleRate;
  int maxBlockFrames;
  String audioMode;

  /// Shizuku 模式的处理名单（uid）。空 = 处理全部捕获到的应用；
  /// 非空 = 只处理名单内 uid（AudioPlaybackCaptureConfiguration
  /// addMatchingUid）。仅 Android rootless_shizuku 模式消费。
  List<int> androidCaptureUids;

  /// 普通独占模式说明是否已确认过（2026-12-04）。首次选择该模式时必须
  /// 阅读 3 秒才能确认；确认一次后仅持久化本标记，后续不再限时。
  bool rootlessExclusiveNoticeSeen;

  /// Linux 音频后端（二期 ALSA 专家模式，ADR-012 D-6 二期）：
  /// 'pulse'（默认，PulseAudio simple API）| 'alsa'（ALSA 直连）。
  /// 仅 Linux 生效；Windows 忽略本字段。
  String linuxAudioBackend;

  /// ALSA 输出 PCM 设备名（'' → 'default'）。仅 backend='alsa' 时用。
  String alsaOutputDevice;

  /// ALSA 采集 PCM 设备名（'' → 'default'）。driver 模式的 ALSA
  /// 直连路径不走本字段（固定 hw:Loopback），本字段供 A2 的通用
  /// 采集选择预留。
  String alsaCaptureDevice;

  /// Linux Pulse 输出 sink 选择（LNX-REV-02）：'' = 跟随系统
  /// 默认；否则为目标 sink 名（auradsp_virtual 本人不在可选集，
  /// 防反馈环）。仅 backend='pulse' 时用，与 Windows 的 WASAPI
  /// 输出选择器对位（virtual 模式输入写死 monitor、输出可指
  /// 实体设备）。
  String linuxOutputSink;
  int vizFps;
  int vizFftSize;
  double stereoWidenMax;
  int channelsCountMode; // 0=auto, 1=manual
  int channelsCount; // 2, 4, 6, 8
  int headTrackerPort; // OpenTrack UDP 端口（默认 4242）

  // ADR-009 两大交互范式扩展
  String modeCategory; // 'attachment' | 'pipeline'
  String attachmentMode; // 'sysapo' | 'voicemeeter_api'
  String pipelineInput; // 'asio_driver' | 'vaio' | 'wasapi'
  String pipelineOutput; // 'wasapi' | 'vaio' | 'asio_client'
  String asioFlavor; // ASIO 范式子形态：'virtual' | 'client'（2026-11-20 重构）
  String asioRenderEndpoint; // 虚拟 ASIO 汇后端端点 id（''=跟随系统默认；S3）
  String pipelineInputDevice; // WASAPI 采集端点
  String pipelineOutputDevice; // WASAPI 渲染端点
  bool pipelineInputEnabled; // 输入端启用开关
  bool pipelineOutputEnabled; // 输出端启用开关
  String apoTargetEndpoint; // System APO 选中端点（UI 跟随对象；v2 起多端点可同时附加，本值只定选中）

  // 分端点声道覆写（第四十一轮）已于第四十二轮 S2 废除（user
  // 裁定声道设置只剩全局一份）：本键不再读写，旧 config 中残留
  // 的 apoEndpointChannels 在加载时忽略、下次保存时消失；端点
  // FX 里 r41 写入的覆写值在下次附加时由 install --props clear
  // 清除。引擎侧参数块 v3 覆写表保留休眠。
  bool monitorMirroring; // VAIO 本地监听门（2026-11-23 B 案：关=本地静音，默认开）

  // ASIO 桥选择项（audioMode=='asio' 时生效；见 AsioBridge.h 契约）
  String asioDriver; // detect 的 name（UTF-8 显示名）；''=未选择
  int asioBufSize; // 0=驱动 preferredSize；其余为显式档位（帧）
  int asioOutPair; // 输出对起始声道（L=R+1 配对）
  int vbBusMask; // VB 总线处理掩码（bit g=第 g 条总线进 DSP，出厂只开 A1/A2=0x03）
  int vbPluginGroupMask; // 按路插件处理掩码（bit g=组 g 总线吃插件链，出厂只勾 A1/A2=0x03）
  bool vbAutoProtect; // Z12 超预算自动保护：回调持续超预算时收窄插件到监听总线
  String vaioOutputEndpoint; // AuraVAIO 桥物理输出端点子串（'' = 自动探测物理扬声器）

  // 界面与记忆参数
  String locale;
  String themeId;
  bool autoRestoreSession;

  /// 主页氛围背景（频谱光晕）。关闭后不再构造氛围层，等于零绘制开销。
  bool ambientSpectrum;

  /// EEL2 编辑器字号（UX-LIB-26：触屏 A-/A+ 调节后持久化）。
  double liveprogEditorFontSize;
  int autoSaveDebounceMs;

  /// 关窗行为（第十二轮 A1，此前设置页开关是写死常开的假开关）：
  /// true = 关闭窗口隐藏到托盘（默认，与旧「常驻」行为一致）；
  /// false = 点关闭按钮直接退出。托盘不可用时恒直接退出。
  bool closeToTray;

  /// 调试模式（第四十四轮 S4）：开 = 运行时启用结构化调试
  /// 流（DebugTrace，默认临时目录路径）；关 = 停流关文件。
  /// 与 --debug 命令行并存（命令行优先开，开关只补开/关运行时）。
  bool debugMode;

  // 安全与资源参数
  double maxIrDurationSeconds;
  double maxFileSizeMb;

  // 自定义检索与外部预设目录
  /// 插件扫描目录（2026-10-28 改版）：显式条目 + 勾选态 + 内置标记。
  /// 旧版 `customPluginDirs`（纯路径表）在 [fromJson] 中自动迁移。
  List<PluginScanDirEntry> pluginScanDirs;

  /// 平台预置目录是否已做过一次性播种（用户清空列表后不再自动加回）。
  bool pluginScanDirsSeeded;
  List<String> customScriptDirs;

  /// 可视化配置（2026-10-31）：风格/配色/动态/歌词源等全部参数。
  /// 这里是跨重启的持久化副本；运行时真相源是 AppModel.visualizerConfig，
  /// 同一份数据另随会话记忆与预设系统保存/恢复。
  VisualizerConfig visualizerConfig;

  /// 每方案（风格）可视化覆盖表（2026-11-23 user 裁定）：键为
  /// VisualizerStyle.id，只替换调参字段（配色/灵敏度/衰减/重力/
  /// 柱数/线宽/辉光/网格/峰值/dB 刻度）；风格、歌词与 MilkDrop
  /// 路径恒归全局 [visualizerConfig]。抽屉「当前预设」档写入。
  Map<String, VisualizerStyleOverride> visualizerPerStyle;

  AppConfig({
    this.sampleRate = 48000,
    this.maxBlockFrames = 1024,
    this.audioMode = 'auto',
    this.androidCaptureUids = const <int>[],
    this.rootlessExclusiveNoticeSeen = false,
    this.linuxAudioBackend = 'pulse',
    this.alsaOutputDevice = '',
    this.alsaCaptureDevice = '',
    this.linuxOutputSink = '',
    this.channelsCountMode = 0,
    this.channelsCount = 2,
    this.headTrackerPort = 4242,
    String? modeCategory,
    String? attachmentMode,
    String? pipelineInput,
    String? pipelineOutput,
    String? asioFlavor,
    this.asioRenderEndpoint = '',
    this.pipelineInputDevice = '',
    this.pipelineOutputDevice = '',
    this.pipelineInputEnabled = true,
    this.pipelineOutputEnabled = true,
    this.apoTargetEndpoint = '',
    this.monitorMirroring = true,
    this.asioDriver = '',
    this.asioBufSize = 0,
    this.asioOutPair = 0,
    this.vbBusMask = 0x03,
    this.vbPluginGroupMask = 0x03,
    this.vbAutoProtect = true,
    this.vaioOutputEndpoint = '',
    this.vizFps = defaultVizFps,
    this.vizFftSize = 4096,
    this.stereoWidenMax = 0.75,
    this.locale = 'zh',
    this.themeId = 'auraDark',
    this.autoRestoreSession = true,
    this.ambientSpectrum = true,
    this.liveprogEditorFontSize = 12.5,
    this.closeToTray = true,
    this.debugMode = false,
    this.autoSaveDebounceMs = 500,
    this.maxIrDurationSeconds = 30.0,
    this.maxFileSizeMb = 64.0,
    List<PluginScanDirEntry>? pluginScanDirs,
    this.pluginScanDirsSeeded = false,
    List<String>? customScriptDirs,
    VisualizerConfig? visualizerConfig,
    Map<String, VisualizerStyleOverride>? visualizerPerStyle,
  })  : modeCategory = modeCategory ?? AudioModes.categoryForMode(audioMode),
        attachmentMode = attachmentMode ??
            ((audioMode == 'vbcallback' || audioMode == 'voicemeeter_api')
                ? AudioModes.attachVoicemeeterApi
                : AudioModes.attachSysApo),
        pipelineInput = pipelineInput ?? AudioModes.inputWasapi,
        // 2026-12-29 owner 第一批反馈：缺省管线输出恒为 WASAPI（与
        // composeMode 的 vaio 簿记对齐）。旧口径按 audioMode=='vaio'
        // 回填 outputVaio，稀疏落盘省略 pipelineOutput 后重载会把
        // 默认 WASAPI-WASAPI 链偷换成 VAIO 输出（无驱动即起链失败）。
        pipelineOutput = pipelineOutput ??
            (audioMode == 'asio'
                ? AudioModes.outputAsioClient
                : AudioModes.outputWasapi),
        asioFlavor = asioFlavor ?? AudioModes.asioClient,
        pluginScanDirs = pluginScanDirs ?? [],
        customScriptDirs = customScriptDirs ?? [],
        visualizerConfig = visualizerConfig ?? const VisualizerConfig(),
        visualizerPerStyle = visualizerPerStyle ?? {} {
    // ASIO 模式重构 S1 迁移：旧存量「管线类别 + ASIO 管线对」
    // 在此统一提升为 ASIO 范式（纯函数 migrateParadigm，config
    // 加载与会话恢复同口径）。新鲜构造（默认对 wasapi/wasapi）
    // 不受影响。
    // 注意 asioFlavor 传的是构造参数原文（可空）：字段初值已填
    // 缺省 client，若把字段值传给迁移，「未存过 flavor」与
    // 「存了 client」不可分辨，推导（输入优先）会被缺省值短路。
    final mig = AudioModes.migrateParadigm(
      category: this.modeCategory,
      pipelineInput: this.pipelineInput,
      pipelineOutput: this.pipelineOutput,
      asioFlavor: asioFlavor,
    );
    this.modeCategory = mig.category;
    this.asioFlavor = mig.flavor;
  }

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    final audio = _cfgMap(json['audio']);
    final ui = _cfgMap(json['ui']);
    final viz = _cfgMap(json['visualizer']);
    final safety = _cfgMap(json['safety']);
    final paths = _cfgMap(json['paths']);

    final rawMode = _cfgStr(audio['audioMode']) ?? 'auto';
    final rawCategory = _cfgStr(audio['modeCategory']);
    final rawAttach = _cfgStr(audio['attachmentMode']);
    final rawPipeIn = _cfgStr(audio['pipelineInput']);
    final rawPipeOut = _cfgStr(audio['pipelineOutput']);

    return AppConfig(
      sampleRate: _cfgInt(audio['sampleRate']) ?? 48000,
      maxBlockFrames: _cfgInt(audio['maxBlockFrames']) ?? 1024,
      audioMode: rawMode,
      androidCaptureUids: audio['androidCaptureUids'] is List
          ? (audio['androidCaptureUids'] as List)
              .whereType<num>()
              .where((e) => e.isFinite)
              .map((e) => e.toInt())
              .toList()
          : const <int>[],
      rootlessExclusiveNoticeSeen:
          _cfgBool(audio['rootlessExclusiveNoticeSeen']) ?? false,
      linuxAudioBackend: _cfgStr(audio['linuxAudioBackend']) ?? 'pulse',
      alsaOutputDevice: _cfgStr(audio['alsaOutputDevice']) ?? '',
      alsaCaptureDevice: _cfgStr(audio['alsaCaptureDevice']) ?? '',
      linuxOutputSink: _cfgStr(audio['linuxOutputSink']) ?? '',
      modeCategory: rawCategory,
      attachmentMode: rawAttach,
      pipelineInput: rawPipeIn,
      pipelineOutput: rawPipeOut,
      asioFlavor: _cfgStr(audio['asioFlavor']),
      asioRenderEndpoint: _cfgStr(audio['asioRenderEndpoint']) ?? '',
      pipelineInputDevice: _cfgStr(audio['pipelineInputDevice']) ?? '',
      pipelineOutputDevice: _cfgStr(audio['pipelineOutputDevice']) ?? '',
      pipelineInputEnabled: _cfgBool(audio['pipelineInputEnabled']) ?? true,
      pipelineOutputEnabled: _cfgBool(audio['pipelineOutputEnabled']) ?? true,
      apoTargetEndpoint: _cfgStr(audio['apoTargetEndpoint']) ?? '',
      monitorMirroring: _cfgBool(audio['monitorMirroring']) ?? true,
      asioDriver: _cfgStr(audio['asioDriver']) ?? '',
      asioBufSize: _cfgInt(audio['asioBufSize']) ?? 0,
      asioOutPair: _cfgInt(audio['asioOutPair']) ?? 0,
      vbBusMask: _cfgInt(audio['vbBusMask']) ?? 0x03,
      vbPluginGroupMask: _cfgInt(audio['vbPluginGroupMask']) ?? 0x03,
      vbAutoProtect: _cfgBool(audio['vbAutoProtect']) ?? true,
      vaioOutputEndpoint: _cfgStr(audio['vaioOutputEndpoint']) ?? '',
      vizFps: _cfgInt(audio['vizFps']) ?? defaultVizFps,
      vizFftSize: _cfgInt(audio['vizFftSize']) ?? 4096,
      stereoWidenMax: _cfgDouble(audio['stereoWidenMax']) ?? 0.75,
      channelsCountMode: _cfgInt(audio['channelsCountMode']) ?? 0,
      channelsCount: _cfgInt(audio['channelsCount']) ?? 2,
      headTrackerPort: _cfgInt(audio['headTrackerPort']) ?? 4242,
      locale: _cfgStr(ui['locale']) ?? 'zh',
      themeId: _cfgStr(ui['themeId']) ?? 'auraDark',
      autoRestoreSession: _cfgBool(ui['autoRestoreSession']) ?? true,
      ambientSpectrum: _cfgBool(ui['ambientSpectrum']) ?? true,
      liveprogEditorFontSize:
          (_cfgDouble(ui['liveprogEditorFontSize']) ?? 12.5).clamp(9.0, 26.0),
      closeToTray: _cfgBool(ui['closeToTray']) ?? true,
      debugMode: _cfgBool(ui['debugMode']) ?? false,
      autoSaveDebounceMs: _cfgInt(ui['autoSaveDebounceMs']) ?? 500,
      maxIrDurationSeconds: _cfgDouble(safety['maxIrDurationSeconds']) ?? 30.0,
      maxFileSizeMb: _cfgDouble(safety['maxFileSizeMb']) ?? 64.0,
      // 2026-10-28 改版：pluginScanDirs 为显式条目；旧配置只有
      // customPluginDirs（路径字符串），读入时一律迁移为「启用、非内置」。
      pluginScanDirs: _readPluginScanDirs(paths),
      pluginScanDirsSeeded: _cfgBool(paths['pluginScanDirsSeeded']) ?? false,
      customScriptDirs: paths['customScriptDirs'] is List
          ? (paths['customScriptDirs'] as List)
              .whereType<String>()
              .toList()
          : [],
      visualizerConfig: VisualizerConfig.fromJson(viz),
      visualizerPerStyle: _readVisualizerPerStyle(viz),
    );
  }

  /// 每方案覆盖表解析：visualizer 节的 perStyle 子表，键为风格
  /// id、值为稀疏覆盖 JSON（只含被改过的调参字段）。旧档整份
  /// 快照 JSON 同样可读（在场调参字段视为覆盖）。坏条目逐条跳过。
  static Map<String, VisualizerStyleOverride> _readVisualizerPerStyle(
      Map<String, dynamic> viz) {
    final out = <String, VisualizerStyleOverride>{};
    final raw = viz['perStyle'];
    if (raw is Map) {
      for (final e in raw.entries) {
        if (e.key is String && e.value is Map) {
          out[e.key as String] = VisualizerStyleOverride.fromJson(
              Map<String, dynamic>.from(e.value as Map));
        }
      }
    }
    return out;
  }

  /// 扫描目录解析（含旧键迁移）。容错：坏条目跳过，不因单条脏数据丢全表。
  static List<PluginScanDirEntry> _readPluginScanDirs(Map<String, dynamic> paths) {
    final out = <PluginScanDirEntry>[];
    final raw = paths['pluginScanDirs'];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final entry = PluginScanDirEntry.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (entry.path.trim().isNotEmpty) out.add(entry);
        } else if (item is String && item.trim().isNotEmpty) {
          out.add(PluginScanDirEntry(path: item));
        }
      }
      return out;
    }
    final legacy = paths['customPluginDirs'];
    if (legacy is List) {
      for (final item in legacy) {
        final p = item?.toString().trim() ?? '';
        if (p.isNotEmpty) out.add(PluginScanDirEntry(path: p));
      }
    }
    return out;
  }

  /// 配置 v3→v4 一次性迁移（全面复审 S3 / ASIO-1）：asioOutPair 的
  /// 语义由「声道对序号」（旧面板 0..3，标签 ch 1/2、3/4…）统一为
  /// 「输出块起始声道偏移」（桥 AsioHost::create_io 的 outBase 本
  /// 就按偏移消费，配置注释亦然——旧面板是唯一按序号解读处，用
  /// 户选 ch 3/4 实际却从偏移 1 起播）。按旧面板标签意图换算：
  /// 0→0、1→2、2→4、3→6；其余值（手改档）钳制到 0..6 偶数。
  static int migrateAsioOutPairV4(int old) {
    if (old >= 0 && old <= 3) return old * 2;
    return (old.clamp(0, 6) ~/ 2) * 2;
  }

  Map<String, dynamic> toJson() => {
        'version': 4,
        'audio': {
          'sampleRate': sampleRate,
          'maxBlockFrames': maxBlockFrames,
          'audioMode': audioMode,
          'androidCaptureUids': androidCaptureUids,
          'rootlessExclusiveNoticeSeen': rootlessExclusiveNoticeSeen,
          'linuxAudioBackend': linuxAudioBackend,
          'linuxOutputSink': linuxOutputSink,
          'alsaOutputDevice': alsaOutputDevice,
          'alsaCaptureDevice': alsaCaptureDevice,
          'channelsCountMode': channelsCountMode,
          'channelsCount': channelsCount,
          'headTrackerPort': headTrackerPort,
          'modeCategory': modeCategory,
          'attachmentMode': attachmentMode,
          'pipelineInput': pipelineInput,
          'pipelineOutput': pipelineOutput,
          'asioFlavor': asioFlavor,
          'asioRenderEndpoint': asioRenderEndpoint,
          'pipelineInputDevice': pipelineInputDevice,
          'pipelineOutputDevice': pipelineOutputDevice,
          'pipelineInputEnabled': pipelineInputEnabled,
          'pipelineOutputEnabled': pipelineOutputEnabled,
          'apoTargetEndpoint': apoTargetEndpoint,
          'monitorMirroring': monitorMirroring,
          'asioDriver': asioDriver,
          'asioBufSize': asioBufSize,
          'asioOutPair': asioOutPair,
          'vbBusMask': vbBusMask,
          'vbPluginGroupMask': vbPluginGroupMask,
          'vbAutoProtect': vbAutoProtect,
          'vaioOutputEndpoint': vaioOutputEndpoint,
          'vizFps': vizFps,
          'vizFftSize': vizFftSize,
          'stereoWidenMax': stereoWidenMax,
        },
        'ui': {
          'locale': locale,
          'themeId': themeId,
          'autoRestoreSession': autoRestoreSession,
          'ambientSpectrum': ambientSpectrum,
          'liveprogEditorFontSize': liveprogEditorFontSize,
          'closeToTray': closeToTray,
          'debugMode': debugMode,
          'autoSaveDebounceMs': autoSaveDebounceMs,
        },
        'safety': {
          'maxIrDurationSeconds': maxIrDurationSeconds,
          'maxFileSizeMb': maxFileSizeMb,
        },
        'paths': {
          'pluginScanDirs': pluginScanDirs.map((e) => e.toJson()).toList(),
          'pluginScanDirsSeeded': pluginScanDirsSeeded,
          'customScriptDirs': customScriptDirs,
        },
        'visualizer': {
          ...visualizerConfig.toJson(),
          'perStyle': visualizerPerStyle
              .map((k, v) => MapEntry(k, v.toJson())),
        },
      };
}

abstract final class ConfigManager {
  static String? _baseDir;

  static String get baseDir {
    if (_baseDir != null) return _baseDir!;
    // 单测自动沙箱：flutter test 进程自带 FLUTTER_TEST=true，
    // 此时一律指向系统临时目录，永不触碰用户真实数据。
    // 根因史：plugin_cache 曾被假数据覆盖（事后补了 baseDirOverride）；
    // AppModel 构造回放真实 session 曾让 stereoBandUsed 断言失败（§13.4.26）。
    // 显式 baseDirOverride 仍优先（个别测试可自选目录）。
    if (PlatformProfile.isTestRun) {
      _baseDir = Directory.systemTemp.createTempSync('auradsp_test_').path;
      return _baseDir!;
    }
    _baseDir = PlatformProfile.configDir;
    return _baseDir!;
  }

  /// 仅供单元测试注入临时根目录（优先于 FLUTTER_TEST 自动沙箱）。
  ///
  /// 自 §13.4.26 起，`flutter test` 下 `baseDir` 默认即沙箱（系统临时目录），
  /// 无需每个测试文件手动注入。本 setter 保留给需要固定目录的测试
  ///（如 plugin_manager_test 断言缓存回写位置），语义不变：非空即优先。
  @visibleForTesting
  static set baseDirOverride(String? dir) => _baseDir = dir;

  /// 统一的子目录/文件路径拼接（跨平台）。
  /// baseDir 是全应用唯一根目录（Windows: %APPDATA%/AuraDSP，
  /// 其它: ~/.config/auradsp）。此前 plugin_manager / liveprog_page
  /// 各自用 APPDATA 拼路径，在非 Windows 上会退化成相对路径 ./AuraDSP，
  /// 预设/缓存/脚本就散落到三个不同根目录。
  static String path(String relative) =>
      baseDir + Platform.pathSeparator + relative;

  static Directory subDir(String relative) {
    final d = Directory(path(relative));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  static String? _dataDir;

  /// 用户数据根目录（S5b XDG 拆分）：Linux 为
  /// `PlatformProfile.dataDir`（$XDG_DATA_HOME/auradsp），其它平台与
  /// [baseDir] 相同。测试沙箱下与 baseDir 同根，存量断言不受影响。
  /// Linux 首次解析时把拆分前的存量数据从配置根迁入（见 _migrateLegacyData）。
  static String get dataDir {
    if (_dataDir != null) return _dataDir!;
    if (PlatformProfile.isTestRun) {
      // 沙箱下不缓存：baseDir 随 baseDirOverride 逐测变化，dataDir 必须
      // 实时跟随（缓存旧临时根会让插件缓存类测试读写到上一测的目录）。
      return baseDir;
    }
    _dataDir = PlatformProfile.dataDir;
    _migrateLegacyData();
    return _dataDir!;
  }

  /// 仅供单元测试注入数据根目录（语义同 [baseDirOverride]）。
  @visibleForTesting
  static set dataDirOverride(String? dir) => _dataDir = dir;

  /// 数据根下的路径拼接 / 子目录（语义同 [path] / [subDir]）。
  static String dataPath(String relative) =>
      dataDir + Platform.pathSeparator + relative;

  static Directory dataSubDir(String relative) {
    final d = Directory(dataPath(relative));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// 拆分前混放在配置根下的数据条目（S5b 迁移清单，与消费者切换一一对应）。
  static const List<String> _legacyDataEntries = [
    'presets',
    'session_state.json',
    'plugin_data',
    'plugin_presets',
    'plugins',
    'liveprog',
  ];

  /// Linux 一次性迁移：条目在数据根缺失且配置根存在时整体改名迁入。
  /// 逐条独立 try：单条失败不阻塞其余条目与启动，旧数据仍留在配置根原处。
  /// rename 在跨文件系统（EXDEV）等场景不可用，此时退化为复制 + 校验 +
  /// 删源：只有目标完整落盘才删源，复制/校验失败清理半成品并保留源。
  /// 非 Linux（dataDir == baseDir）直接跳过。
  static void _migrateLegacyData() {
    if (_dataDir == null || _dataDir == baseDir) return;
    final sep = Platform.pathSeparator;
    for (final name in _legacyDataEntries) {
      try {
        final dst = '$_dataDir$sep$name';
        if (FileSystemEntity.typeSync(dst) !=
            FileSystemEntityType.notFound) {
          continue;
        }
        final src = '$baseDir$sep$name';
        final type = FileSystemEntity.typeSync(src);
        if (type == FileSystemEntityType.notFound) continue;
        Directory(_dataDir!).createSync(recursive: true);
        try {
          if (type == FileSystemEntityType.directory) {
            Directory(src).renameSync(dst);
          } else {
            File(src).renameSync(dst);
          }
        } on FileSystemException catch (e, st) {
          // 同文件系统内 rename 是原子的；失败通常是跨设备（EXDEV）。
          swallow(e, st);
          try {
            _copyLegacyEntry(src, dst, type);
          } catch (copyError, copyStack) {
            swallow(copyError, copyStack);
            // 清掉本轮半成品，避免残缺 dst 占位让下次启动按「已迁移」跳过。
            _deletePartialCopy(dst);
          }
        }
      } catch (e, st) {
        // swallow: 迁移失败不阻塞启动：该条目从空开始，旧数据仍在配置根。
        swallow(e, st);
      }
    }
  }

  /// rename 回退：把 [src] 复制到 [dst] 并逐项校验（存在 + 文件尺寸），
  /// 全部通过后才删源。任何一步失败都抛出，源数据保持不动。
  static void _copyLegacyEntry(
    String src,
    String dst,
    FileSystemEntityType type,
  ) {
    if (type == FileSystemEntityType.directory) {
      _copyDirectoryVerified(Directory(src), Directory(dst));
      _deleteLegacySource(src);
      return;
    }
    final source = File(src);
    File(dst).parent.createSync(recursive: true);
    final copied = source.copySync(dst);
    if (!copied.existsSync() || copied.lengthSync() != source.lengthSync()) {
      throw FileSystemException('legacy migration copy size mismatch', dst);
    }
    _deleteLegacySource(src);
  }

  /// 测试 seam：直接验证 EXDEV 回退的复制+校验+删源逻辑（无法在单测
  /// 可靠制造跨文件系统 rename 失败）。
  @visibleForTesting
  static void debugCopyLegacyEntryForTesting(String src, String dst) {
    final type = FileSystemEntity.typeSync(src, followLinks: false);
    _copyLegacyEntry(src, dst, type);
  }

  /// 复制 + 校验通过后删源；删不掉（句柄占用/权限）也只吞异常，保留已
  /// 校验的新副本——下次启动 dst 存在即跳过，不会把已搬好的数据再删掉。
  static void _deleteLegacySource(String src) {
    try {
      final type = FileSystemEntity.typeSync(src, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        Directory(src).deleteSync(recursive: true);
      } else if (type == FileSystemEntityType.link) {
        Link(src).deleteSync();
      } else {
        File(src).deleteSync();
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 递归复制目录并按源树逐项校验目标（文件比尺寸，链接比类型）。
  static void _copyDirectoryVerified(Directory src, Directory dst) {
    dst.createSync(recursive: true);
    final root = src.path;
    // 不跟随链接：链接按链接复制，避免复制路径穿越到链接目标、随后删源
    // 时误伤目录之外的数据。
    for (final entity in src.listSync(recursive: true, followLinks: false)) {
      final target =
          '${dst.path}${entity.path.substring(root.length)}';
      if (entity is Directory) {
        Directory(target).createSync(recursive: true);
      } else if (entity is File) {
        File(target).parent.createSync(recursive: true);
        final copied = entity.copySync(target);
        if (!copied.existsSync() ||
            copied.lengthSync() != entity.lengthSync()) {
          throw FileSystemException(
              'legacy migration copy incomplete', target);
        }
      } else if (entity is Link) {
        File(target).parent.createSync(recursive: true);
        Link(target).createSync(entity.targetSync());
        if (FileSystemEntity.typeSync(target, followLinks: false) !=
            FileSystemEntityType.link) {
          throw FileSystemException('legacy migration link missing', target);
        }
      } else {
        throw FileSystemException('legacy migration unsupported entry',
            entity.path);
      }
    }
  }

  /// 复制回退失败后清理目标半成品；目标不存在时无操作。
  static void _deletePartialCopy(String dst) {
    try {
      final type = FileSystemEntity.typeSync(dst);
      if (type == FileSystemEntityType.directory) {
        Directory(dst).deleteSync(recursive: true);
      } else if (type != FileSystemEntityType.notFound) {
        File(dst).deleteSync();
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 以两空格缩进把 [value] 写成 JSON 文件，自动建父目录。
  ///
  /// 实现已收敛到 `core/io/document_store.dart`（统一落盘治理）；
  /// 本方法保留为兼容薄委托，旧调用零改动。
  static bool writeJsonFile(String filePath, Object? value) =>
      DocumentStore.writeJson(filePath, value);

  static String get configPath =>
      '$baseDir${Platform.pathSeparator}config.json';

  static AppConfig load() {
    final read = DocumentStore.readJson(configPath);
    if (read.ok) {
      final userJson = read.data!;
      // 版本号先从用户原始档读（迁移判定口径不变）：分层合并后
      // version 会被默认层同名键干扰——用户档缺 version 的远古
      // 档若被默认层的现行 version 顶上，迁移会被误跳过。
      final ver = (userJson['version'] as num?)?.toInt() ?? 0;
      // 分层解析（资源计划 Part D）：默认层（安装目录 defaults/
      // config.default.json）在下、用户档在上深合并——用户覆盖
      // 默认、未覆盖用默认；无默认层时合并恒等、行为不变。
      final defaults = DefaultsLayer.configDefaults();
      final json = defaults.isEmpty
          ? userJson
          : DefaultsLayer.deepMergeUnder(defaults, userJson);
      AppConfig cfg;
      try {
        cfg = AppConfig.fromJson(json);
      } catch (e, st) {
        // APP1-31：fromJson 已逐字段容错，此处兜底任何残余抛错：
        // 隔离坏档后走默认，绝不崩启动。
        swallow(e, st);
        try {
          File(configPath).renameSync(
              '$configPath.corrupt-${DateTime.now().millisecondsSinceEpoch}');
        } catch (e2, st2) {
          swallow(e2, st2);
        }
        cfg = AppConfig();
        save(cfg);
        return cfg;
      }
      // v2 -> v3 迁移：可视化帧率旧默认 30 在核显上把 GPU 顶到 ~70%
      //（30fps 全窗口重绘，见 §13.4.27.3）。旧配置里 vizFps 恒为旧默认
      //（无 UI 可改），故按版本号安全强制降到新默认并落盘新版本。
      if (ver < 3) {
        cfg.vizFps = AppConfig.defaultVizFps;
        save(cfg);
      }
      // v3 -> v4 迁移：asioOutPair 语义统一为起始声道偏移
      // （全面复审 S3 / ASIO-1），按旧面板标签意图一次性换算落盘。
      if (ver < 4) {
        cfg.asioOutPair = AppConfig.migrateAsioOutPairV4(cfg.asioOutPair);
        save(cfg);
      }
      return cfg;
    }
    // APP-01（全项目审查 S7）：文件存在但解析失败（badJson/unreadable/
    // tooLarge 等）时，先把坏档改名隔离再生成默认——旧实现直接以默认
    // 覆盖，用户设置与损坏证据一并销毁且无从抢救。首次运行（missing）
    // 不隔离。隔离失败不阻塞启动（swallow 后继续走默认）。
    if (read.issue != ResourceIssue.missing) {
      try {
        final bad = File(configPath);
        if (bad.existsSync()) {
          bad.renameSync('$configPath.corrupt-'
              '${DateTime.now().millisecondsSinceEpoch}');
        }
      } catch (e, st) {
        swallow(e, st);
      }
    }
    // 首次运行或解析失败，生成并写入默认配置。有默认层时以
    // 它为基（分发面可携带与代码默认不同的发行口径）；无默认
    // 层时即代码默认 AppConfig()，行为与分层前一致。
    final defaults = DefaultsLayer.configDefaults();
    final cfg =
        defaults.isEmpty ? AppConfig() : AppConfig.fromJson(defaults);
    save(cfg);
    return cfg;
  }

  static Map<String, dynamic>? _codeDefaultsJson;

  static bool save(AppConfig config) {
    try {
      // 稀疏落盘（资源计划 Part D 后置步，2026-11-12 落地）：
      // 用户档只写与基线不同的键。基线 = load 时会垫在用户档
      // 之下的同一张表——默认层在场用默认层（发行口径可能与
      // 代码默认不同），缺失时用代码默认（进程内缓存一次）。
      // 收益：用户文件瘦身；默认层随版本升级时，未被用户改过
      // 的键自动跟随新默认（全量落盘会把旧默认冻在用户档里
      // 永远盖住新默认）。version 强制落盘：load 的迁移判定
      // 读用户原始档的 version，稀疏掉会误判远古档、重复执行
      // 已完成的迁移（如 asioOutPair 二次换算 = 数据损坏）。
      // 等价性（merge(baseline, sparse) ≡ 全量）由
      // test/config_sparse_save_test.dart 的回归电池钉死。
      final layer = DefaultsLayer.configDefaults();
      final baseline = layer.isNotEmpty
          ? layer
          : (_codeDefaultsJson ??= AppConfig().toJson());
      final sparse = DefaultsLayer.sparseDiff(
        baseline,
        config.toJson(),
        forceKeep: const {'version'},
      );
      return writeJsonFile(configPath, sparse);
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  static AppConfig resetToDefaults() {
    final cfg = AppConfig();
    save(cfg);
    return cfg;
  }
}
