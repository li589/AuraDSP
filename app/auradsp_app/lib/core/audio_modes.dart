/*
 * audio_modes.dart — 音频处理模式（后端）模型
 *
 * 各平台可选 id（与 Windows 驱动四模式方案对齐；Linux/macOS 暂定）：
 * - windows: vaio（AuraVAIO 虚拟声卡）, vbcallback（Voicemeeter 回调）,
 *   sysapo（System APO）, asio（专业 ASIO）
 * - android: root, rootless（暂定）
 * - linux: virtual, driver（2026-12-09 业主裁定取消 system：
 *   全局音效器无「不接任何输入」档，见 docs/20-执行/Linux系统
 *   模式取消与代码抽出计划-2026-12-09.md）；macos 仍为占位三档
 * - 其他: auto（跟随当前引擎行为）
 *
 * 本文件纯 Dart（只依赖 dart:io），可单测；label 由 UI 层经 l10n 映射。
 * 接线现状（2026-11-11 全面复审 S6 校订）：四模式全接线——vaio/asio
 * 经桥活切、sysapo 为 APO 真处理（业主 2026-11-10 裁定，引擎嵌入
 * APOProcess；旧「sysapo 回归纯配置面」方向锁定已被该裁定取代）、
 * vbcallback 活切；进程内采样率经 isolate 重启生效（桥模式下改率
 * 只落盘、切回进程内模式时对账重启，见 setAudioMode 的 ENG-2）。
 *
 * 【2026-11-10 业主裁定变更】管线模式全接线推翻了上款对管线
 * 输入侧的适用：管线输入 WASAPI 的回录捕获链（进程内本地链）
 * 正式接线为受支持链路（见 composeChain）；「不再上新功能」
 * 只余对 sysapo/附加范式的约束。管线合成规则以 composeChain
 * 为唯一真相：输入第一次参与合成，切换输入即驱动链路起停。
 */
import '../platform/platform_profile.dart';

abstract final class AudioModes {
  // ADR-009 两大交互范式；2026-11-20 ASIO 模式重构（业主裁定）
  // 起 ASIO 升为第三范式：ASIO 是全双工单设备协议，不再拆进管线
  // 的输入/输出交叉组合（方案 docs/20-执行/ASIO模式重构方案）。
  static const String categoryAttachment = 'attachment';
  static const String categoryPipeline = 'pipeline';
  static const String categoryAsio = 'asio';
  static const String categoryPlatform = 'platform';

  // ASIO 范式子形态：virtual = Driver 线（DAW 宿主我们的虚拟
  // 驱动）；client = Client 线（App 宿主第三方 ASIO 驱动）。
  static const String asioVirtual = 'virtual';
  static const String asioClient = 'client';
  static const List<String> asioFlavorOptions = [asioVirtual, asioClient];

  // 附加模式子项
  static const String attachSysApo = 'sysapo';
  static const String attachVoicemeeterApi = 'voicemeeter_api';

  // 管线模式输入端
  static const String inputWasapi = 'wasapi';
  static const String inputVaio = 'vaio';
  static const String inputAsioDriver = 'asio_driver';

  // 管线模式输出端
  static const String outputWasapi = 'wasapi';
  static const String outputVaio = 'vaio';
  static const String outputAsioClient = 'asio_client';

  static const List<String> categories = [
    categoryAttachment,
    categoryPipeline,
    categoryAsio,
  ];

  static const List<String> attachmentOptions = [
    attachSysApo,
    attachVoicemeeterApi,
  ];

  static const List<String> pipelineInputOptions = [
    inputWasapi,
    inputVaio,
    inputAsioDriver,
  ];

  static const List<String> pipelineOutputOptions = [
    outputWasapi,
    outputVaio,
    outputAsioClient,
  ];

  static const List<String> windows = [
    'vaio',
    'vbcallback',
    'sysapo',
    'asio',
  ];
  // B3（2026-12-03）四模式：Rootless（独占/Shizuku）+ Root（经典/增强）。
  // 2026-12-04 增补 system_fx：session 0 内置 DynamicsProcessing 全局效果。
  // 'rootless' 沿用存量 id = 独占；语义与依赖见 android_processing_mode.dart。
  static const List<String> android = [
    'rootless',
    'rootless_attach',
    'rootless_shizuku',
    'system_fx',
    'root',
    'root_enhanced',
  ];
  static const List<String> linux = ['virtual', 'driver'];
  static const List<String> macos = ['system', 'virtual', 'driver'];
  static const List<String> fallback = ['auto'];

  // 2026-12-29 owner 第一批反馈：Windows 鲜装默认改为管线范式
  // （composeMode 产出 'vaio'，输入/输出缺省 wasapi/wasapi → 进程内
  // 捕获链），不再默认落 System APO（旧默认让便携包鲜装即 APO
  // 影子，第三方插件被拦）。
  static const Map<String, String> defaults = {
    'windows': 'vaio',
    'android': 'rootless',
    'linux': 'virtual',
    'macos': 'system',
  };

  static String currentOs() => PlatformProfile.os;

  static List<String> optionsFor(String os) {
    switch (os) {
      case 'windows':
        return windows;
      case 'android':
        return android;
      case 'linux':
        return linux;
      case 'macos':
        return macos;
      default:
        return fallback;
    }
  }

  static String defaultFor(String os) => defaults[os] ?? 'auto';

  /// 归一化存量值：未知 id 回退平台默认，保证 UI 总有合法选中项。
  static String normalize(String? id, [String? os]) {
    final o = os ?? currentOs();
    final opts = optionsFor(o);
    if (id != null && opts.contains(id)) return id;
    if (id == 'voicemeeter_api') return 'vbcallback';
    return defaultFor(o);
  }

  /// 根据存量 audioMode 推断范式类别（ADR-009）
  static String categoryForMode(String mode) {
    switch (mode) {
      case 'sysapo':
      case 'vbcallback':
      case 'voicemeeter_api':
        return categoryAttachment;
      case 'asio':
        return categoryAsio;
      case 'root':
      case 'rootless':
      case 'rootless_attach':
      case 'rootless_shizuku':
      case 'system_fx':
      case 'root_enhanced':
      case 'virtual':
      case 'driver':
        return categoryPlatform;
      case 'vaio':
      default:
        return categoryPipeline;
    }
  }

  /// 将范式与细分项合成底层的 audioMode
  ///
  /// Windows 走 ADR-009 两范式合成（默认）。Linux（ADR-012 D-5）没有
  /// 范式分层、UI 直选模式：传入 [os] = 'linux' 时，候选值
  /// （[attachmentMode] 优先、否则 [pipelineOut]）本身就是模式 id，
  /// 在候选 id 内即产出、否则回落 Linux 默认——保证每个 Linux id
  /// 都能被合成路径产出（S5a 修复点：旧实现只产 Windows 四 id）。
  static String composeMode({
    required String category,
    String? attachmentMode,
    String? pipelineOut,
    String? os,
  }) {
    if (os == 'linux' || os == 'macos') {
      final candidate = attachmentMode ?? pipelineOut;
      final opts = optionsFor(os!);
      if (candidate != null && opts.contains(candidate)) return candidate;
      return defaultFor(os);
    }
    if (os == 'android') {
      final candidate = attachmentMode ?? pipelineOut;
      final opts = optionsFor('android');
      if (candidate != null && opts.contains(candidate)) return candidate;
      return defaultFor('android');
    }
    if (category == categoryAttachment) {
      if (attachmentMode == attachVoicemeeterApi || attachmentMode == 'vbcallback') {
        return 'vbcallback';
      }
      return 'sysapo';
    }
    // ASIO 范式两子形态同合成 'asio' 模式；形态差异落在管线对
    // （virtual → 输入 asio_driver；client → 输出 asio_client），
    // 由状态层 setAsioFlavor/setModeCategory 拨对后合成链恒 asio。
    if (category == categoryAsio) {
      return 'asio';
    }
    if (pipelineOut == outputAsioClient || pipelineOut == 'asio') {
      return 'asio';
    }
    return 'vaio';
  }

  /// 管线链路合成（全接线，2026-11-10 业主裁定）：输入第一次
  /// 参与合成——链路由（输入, 输出）共同决定，切换任一端都
  /// 必须重估链路（state 的 applyPipelineChain 是唯一下发方）。
  ///
  /// 规则（桥自带双端，输入选择从属于桥）：
  /// - 输出 ASIO 客户端 或 输入 ASIO 驱动 -> asio 桥链；
  /// - 输入 VAIO -> vaio 桥链（环的消费方只有 VAIO 桥）；
  /// - 输入 WASAPI + 输出 WASAPI -> capture 本地捕获链
  ///   （回录/直采 -> 本地引擎 -> 指定输出端点）；
  /// - 输入 WASAPI + 输出 VAIO -> capture 本地捕获链（2×2
  ///   口径，r65 S4）：处理后渲染进 VAIO 扬声器端点、驱动
  ///   回环交付 VAIO 麦克风；监听开时镜像渲染到所选物理
  ///   设备。此前回落桥链与输入轴语义不符（桥的输入实为
  ///   VAIO 端点），2×2 起按轴归位；
  /// - 其余/未知 -> vaio 桥链（历史默认）。
  static PipelineChain composeChain({
    required String input,
    required String output,
  }) {
    if (output == outputAsioClient || input == inputAsioDriver) {
      return PipelineChain.asio;
    }
    if (input == inputVaio) return PipelineChain.vaio;
    if (input == inputWasapi) {
      return PipelineChain.capture;
    }
    return PipelineChain.vaio;
  }

  /// ASIO 子形态推导（存量管线对）：输入为 ASIO 驱动（DAW 注入，
  /// 虚拟 ASIO 是主语义）优先判 virtual；其余判 client（输出
  /// ASIO Client 是历史默认形态，旧默认路径即此）。
  static String deriveAsioFlavor({
    required String pipelineInput,
    required String pipelineOutput,
  }) {
    return pipelineInput == inputAsioDriver ? asioVirtual : asioClient;
  }

  static bool isValidAsioFlavor(String? v) =>
      v == asioVirtual || v == asioClient;

  /// 范式迁移（ASIO 模式重构 S1，纯函数）：把旧「管线范式内嵌
  /// ASIO」的存量组合提升为 ASIO 范式。config 加载与会话恢复
  /// 共用同一口径，避免两处判定漂移。
  ///
  /// 规则：合成链为 asio（输入 asio_driver 或输出 asio_client）
  /// 且类别非附加 → 类别升为 asio；已是 asio 类别时保持（子形态
  /// 以已存合法值为准）。子形态缺失/非法时由存量对推导；其余
  /// 组合类别原样返回，flavor 仍给出推导值备日后切入 ASIO 用。
  static ({String category, String flavor}) migrateParadigm({
    required String category,
    required String pipelineInput,
    required String pipelineOutput,
    String? asioFlavor,
  }) {
    final flavor = isValidAsioFlavor(asioFlavor)
        ? asioFlavor!
        : deriveAsioFlavor(
            pipelineInput: pipelineInput,
            pipelineOutput: pipelineOutput,
          );
    if (category == categoryAsio) {
      return (category: categoryAsio, flavor: flavor);
    }
    if (category != categoryAttachment &&
        composeChain(input: pipelineInput, output: pipelineOutput) ==
            PipelineChain.asio) {
      return (category: categoryAsio, flavor: flavor);
    }
    return (category: category, flavor: flavor);
  }

  /// 启动/会话恢复时收口 (audioMode, modeCategory) 一致性（2026-12-29
  /// owner 第一批反馈）：旧版 Windows 默认模式为 sysapo，鲜装配置在
  /// 归一化后落成 audioMode='sysapo' + modeCategory='pipeline'（状态层
  /// 按 audioMode 走 APO 影子/能力，界面与管线却按 pipeline 起捕获链），
  /// 便携包共享旧配置亦同。Windows 以合法范式类别为主重算 audioMode
  /// （类别缺失/非法时由 audioMode 推导；管线对含 ASIO 时与
  /// migrateParadigm 同口径升 ASIO 范式），其它平台维持原模式归一。
  static ({String audioMode, String modeCategory, String asioFlavor})
      reconcileMode({
    required String? audioMode,
    required String? modeCategory,
    required String? attachmentMode,
    String? pipelineInput,
    String? pipelineOutput,
    String? asioFlavor,
    String? os,
  }) {
    final o = os ?? currentOs();
    final validMode = normalize(audioMode, o);
    if (o != 'windows') {
      return (
        audioMode: validMode,
        modeCategory: categoryForMode(validMode),
        asioFlavor: asioFlavor ?? 'client',
      );
    }
    final rawCat = categories.contains(modeCategory)
        ? modeCategory!
        : categoryForMode(validMode);
    final mig = migrateParadigm(
      category: rawCat,
      pipelineInput: pipelineInput ?? inputWasapi,
      pipelineOutput: pipelineOutput ?? outputWasapi,
      asioFlavor: asioFlavor,
    );
    final composed = normalize(
      composeMode(
        category: mig.category,
        attachmentMode: attachmentMode,
        pipelineOut: pipelineOutput,
        os: o,
      ),
      o,
    );
    return (
      audioMode: composed,
      modeCategory: mig.category,
      asioFlavor: mig.flavor,
    );
  }

  /// 模式切换时对 pipelineOutput 的覆写（非损口径，2026-11-09
  /// 真机报告 §2.1）：引擎模式与输出端是多对一映射（wasapi/vaio
  /// 输出同合成 vaio 模式），覆写只纠正与模式硬冲突的选择——
  /// asio 模式必须 ASIO 输出；vaio 模式下残留的 ASIO 选择降为
  /// VAIO；其余情况不得改动用户已选的兼容输出（历史上把
  /// wasapi 覆写成 vaio，输出分段控件被拖回中间项、需二次
  /// 点击才落位）。纯函数：setAudioMode 的 OS 归一化使
  /// AppModel 级 Windows 管线用例无法在 Linux CI 运行，本
  /// helper 即落位口径的可测接缝。
  static String pipelineOutputForMode(String mode, String current) {
    if (mode == 'asio') return outputAsioClient;
    if (mode == 'vaio') {
      return current == outputAsioClient ? outputVaio : current;
    }
    return outputWasapi;
  }

  /// 模式能力查表（Q0-7 定版）：未知 id 回退本地链缺省。
  /// sysapo 的 fileEffects 曾为 false（文件型效果自动关闭）；
  /// 资源计划 P4（2026-11-12）起经 APO 文件中转（参数块只传
  /// %ProgramData% 中转副本路径、引擎侧围栏校验）后可用，翻
  /// 为 true——进 APO 模式不再自动关闭卷积/DDC，状态层重放路
  /// 径时由发布者自动换副本（UI 仍显示原始路径，业主 Q3）。
  /// mcScript 仍 false：多声道脚本的引擎内编译面未覆盖 APO。
  static ModeCaps capsFor(String mode) {
    switch (mode) {
      case 'sysapo':
        return const ModeCaps(
          pluginProcessing: PluginProcessing.apo,
          routeSelector: false,
          fileEffects: true,
          mcScript: false,
        );
      case 'vbcallback':
      case 'voicemeeter_api':
        return const ModeCaps(
          pluginProcessing: PluginProcessing.local,
          routeSelector: true,
          fileEffects: true,
          mcScript: true,
        );
      default:
        return ModeCaps.localDefault;
    }
  }
}

/// 插件处理位置（ModeCaps.pluginProcessing）。
enum PluginProcessing { local, apo, none }

/// 模式能力模型（Part I Q0-7 定版，2026-11-10）：功能层只问
/// 能力、不再写模式字符串判断。随模式变化的能力才进本表；
/// 故障旁路的呈现与恢复语义与模式无关、不进本表（计划书
/// I.4——那是槽状态 fault 字段在插件栈一处的决定）。
///
/// 全面复审 S3（APO-5）删位记录：pluginEditors / pluginLiveMeters /
/// chainVizLive 三位自立项起无任何生产消费点（仅测试断言），且
/// pluginLiveMeters 的 sysapo=false 与现实相悖（APO 槽电平实际经
/// telemetry 合并呈现）——能力表与行为可静默分叉，故删位。三者
/// 的真实机制各自存续：编辑器形态由 state_events 的 P1-1 路由锁
/// 定决定（sysapo 恒影子实例）；插件电平由 telemetry/状态合并的
/// 数据有无驱动；链路 viz 实时性由 viz 事件来源（本地泵 / APO
/// telemetry）决定。
class ModeCaps {
  final PluginProcessing pluginProcessing;

  /// VB 路线选择类 UI（插件页路线下拉、频谱仪总线行）。
  final bool routeSelector;

  /// 依赖外部文件的效果（卷积 IR / DDC）是否可用。
  final bool fileEffects;

  /// 多声道 EEL 脚本级是否可用。
  final bool mcScript;

  const ModeCaps({
    required this.pluginProcessing,
    required this.routeSelector,
    required this.fileEffects,
    required this.mcScript,
  });

  /// 本地链缺省能力（未知/新模式的回退：与历史行为一致）。
  static const ModeCaps localDefault = ModeCaps(
    pluginProcessing: PluginProcessing.local,
    routeSelector: false,
    fileEffects: true,
    mcScript: true,
  );
}

/// 管线链路种类（composeChain 的产出）：vaio/asio 为桥链，
/// capture 为本地捕获链（进程内引擎 + WASAPI 捕获源 +
/// 指定端点输出）。capture 不是 audioMode id——模式簿记仍由
/// composeMode 产出（vaio），链路是管线类别内的子状态，由
/// isolate 的 capturestatus 事件回填。
enum PipelineChain { vaio, asio, capture }

/// Linux 模式卡的提示决策（打磨二期，纯逻辑可单测）。
///
/// 把 isolate 回推的状态（失败 note + 旗标）收敛为一个提示 id，
/// UI 层只做 id 到 l10n 文案的映射。优先级（高到低）：
///   1. isolate 的具体失败 note（`note:<token>`）——原因最具体，
///      优先于一切派生提示；snd-aloop-not-loaded 归入
///      driver-missing（已有专门文案）；未知 token 不拦截，
///      落到派生逻辑，防协议演进时提示空白；
///   2. driver 模式且模块未加载 -> driver-missing；
///   3. virtual 模式且系统默认输出就是虚拟 sink -> feedback-warning
///      （采集的正是它的 monitor，处理结果又写回它 = 反馈环）；
///   4. virtual/driver 且采集未建立 -> capture-inactive（排在
///      virtual-ready 之前：sink 在位但采集没起来时报「就绪」
///      是误导，打磨二期顺序修正）；
///   5. 非 virtual 模式且默认输出是虚拟 sink -> output-to-virtual
///      （处理结果会被送进虚拟设备、本机听不见）；
///   6. virtual 且 sink 在位 -> virtual-ready（接入指引）；
///   7. 其余 -> ''（无提示）。
String linuxModeHintId({
  required String mode,
  required String note,
  required bool driverLoaded,
  required bool captureActive,
  required bool virtualSinkPresent,
  required bool defaultIsVirtual,
}) {
  const knownNotes = {
    'virtual-sink-unavailable',
    'loopback-source-unavailable',
    'alsa-capture-unavailable',
    'pulse-unavailable',
    'capture-lost',
  };
  if (knownNotes.contains(note)) return 'note:$note';
  if (note == 'snd-aloop-not-loaded') return 'driver-missing';
  if (mode == 'driver' && !driverLoaded) return 'driver-missing';
  if (mode == 'virtual' && defaultIsVirtual) return 'feedback-warning';
  if ((mode == 'virtual' || mode == 'driver') && !captureActive) {
    return 'capture-inactive';
  }
  if (mode != 'virtual' && defaultIsVirtual) return 'output-to-virtual';
  if (mode == 'virtual' && virtualSinkPresent) return 'virtual-ready';
  return '';
}

/// 专家模式（ALSA 后端）的回路风险判定（纯逻辑可单测）。
///
/// virtual 模式的采集源是虚拟 sink 的 monitor；ALSA 输出设备留空
/// （即 'default'）时，声音经 pipewire-alsa 落到系统默认输出——若
/// 默认输出正是虚拟 sink 本人，处理结果会绕回采集端构成反馈环
/// （2026-12-10 user 实测：暂停播放后电平被链上限幅钉在约
/// -0.1 dBFS 自持不散）。模式卡的通用 feedback-warning 只说「去
/// 系统设置换默认输出」，但专家模式的正解是给 ALSA 设备填真实
/// 声卡名，故在 ALSA 设备行旁单独告警。成立条件（缺一不可）：
/// virtual 模式 + ALSA 后端 + 设备未显式命名 + 默认输出是虚拟
/// sink。driver 模式采集走 snd-aloop、与虚拟 sink 无环，不在此列。
bool linuxAlsaLoopbackRisk({
  required String mode,
  required String backend,
  required String alsaOutputDevice,
  required bool defaultIsVirtual,
}) {
  if (mode != 'virtual' || backend != 'alsa' || !defaultIsVirtual) {
    return false;
  }
  final dev = alsaOutputDevice.trim();
  return dev.isEmpty || dev == 'default';
}
