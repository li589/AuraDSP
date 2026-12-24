/*
 * param_schema.dart — AuraDSP 全链路统一参数元数据体系 (SSOT)
 *
 * 规范：定义每一个音频参数的全局唯一标识、归属节、键名、类型、默认值、
 * 取值范围、单位、序列化标志位、UI 分类与双向存取访问器。
 * 驱动 C++ 引擎分发、Dart 状态、预设通用快照/应用与 UI 自绑定控件。
 */

import 'state.dart';
import 'visualizer_types.dart';

/// 参数数据类型
enum ParamType {
  float,    // 连续浮点 (如 gain: dB, freq: Hz, ratio)
  int32,    // 离散整型 (如 bandsCount, filterType, style)
  boolean,  // 二元布尔开关 (如 enable, autoGain)
  string,   // 字符串/路径/曲线/脚本
  blob,     // 浮点数组 (如 stereo.bands, eq.frequencies)
}

/// UI 布局分类
enum ParamCategory {
  main,       // 卡片主体主显参数
  advanced,   // 折叠高级抽屉内参数
  outputGate, // 每模块输出级 (AGC + Trim)
  routing,    // 路由与设备端点
  hidden,     // 内部状态/纯逻辑参数
}

/// 参数属性标志位 (掩码)
abstract final class ParamFlags {
  static const int none               = 0;
  static const int presetSerializable = 1 << 0; // 是否参与预设持久化 (DSP 参数=1, 设备 GUID=0)
  static const int sessionOnly        = 1 << 1; // 仅存会话记忆，不入公共预设
  static const int realtimeSafe       = 1 << 2; // RT 线程安全 (无锁/无内存分配)
  static const int requiresDspRebuild = 1 << 3; // 修改会触发 DSP 重建 (如 FFT 点数/IR 重载)
  static const int isDerivation       = 1 << 4; // 派生参数 (UI 不直接设值，如 bass.gain)
  static const int hostOwned          = 1 << 5; // 宿主拥有并消费；引擎仅镜像回读/远程状态
}

/// 强类型参数描述符
class ParamSpec<T> {
  final String id;             // 引擎全局唯一标识符 (如 "tube.gain", "bass.cutoff")
  final String section;        // 所属处理节 (如 "tube", "bass", "eq")
  final String? subSection;    // 所属子节 (如 dyneq 的 "low", "mid", "high")
  final String key;            // 节内键名 (如 "gain", "cutoff")
  final ParamType type;        // 数据类型
  final T defaultValue;        // 规范默认值 (唯一真相源)
  final double min;            // 最小值 (数值型有效)
  final double max;            // 最大值 (数值型有效)
  final double step;           // 步进 (用于 Slider/微调)
  final String unit;           // 单位标签 (dB, Hz, ms, %, 等)
  final int flags;             // 特性位掩码
  final ParamCategory category;// UI 分类
  final int order;             // 应用排序权重 (默认 0；开关通常设为 100，确保最后开启)
  final String Function(T)? formatter; // 显示格式化闭包
  final List<String>? options; // 枚举型专用备选项列表 (如 Style 0/1/2)

  final T Function(AppModel m) getter;
  final void Function(AppModel m, T value) setter;

  const ParamSpec({
    required this.id,
    required this.section,
    this.subSection,
    required this.key,
    required this.type,
    required this.defaultValue,
    this.min = 0.0,
    this.max = 1.0,
    this.step = 0.01,
    this.unit = '',
    this.flags = ParamFlags.presetSerializable | ParamFlags.realtimeSafe,
    this.category = ParamCategory.main,
    this.order = 0,
    this.formatter,
    this.options,
    required this.getter,
    required this.setter,
  });

  bool get isPresetSerializable => (flags & ParamFlags.presetSerializable) != 0;
  bool get isSessionOnly => (flags & ParamFlags.sessionOnly) != 0;
  bool get isRealtimeSafe => (flags & ParamFlags.realtimeSafe) != 0;
  bool get isDerivation => (flags & ParamFlags.isDerivation) != 0;
  bool get isHostOwned => (flags & ParamFlags.hostOwned) != 0;

  T read(AppModel m) => getter(m);
  void write(AppModel m, T val) => setter(m, clamp(val));

  /// 安全类型转换与兜底（APP1-32 全函数：任何输入不抛、
  /// 非有限数值回落默认——字符串 "NaN"/"Infinity"、int 型
  /// NaN/Infinity、blob 坏元素此前可抛或放行 NaN 下发）。
  T cast(dynamic raw) {
    if (raw == null) return defaultValue;
    if (type == ParamType.float) {
      if (raw is num && raw.isFinite) return raw.toDouble() as T;
      if (raw is String) {
        final parsed = double.tryParse(raw);
        if (parsed != null && parsed.isFinite) return parsed as T;
      }
    } else if (type == ParamType.int32) {
      if (raw is num && raw.isFinite) return raw.toInt() as T;
      if (raw is String) {
        final parsed = int.tryParse(raw);
        if (parsed != null) return parsed as T;
      }
    } else if (type == ParamType.boolean) {
      if (raw is bool) return raw as T;
      if (raw is num) return (raw != 0) as T;
      if (raw is String) {
        final lower = raw.trim().toLowerCase();
        if (lower == 'true' || lower == '1') return true as T;
        if (lower == 'false' || lower == '0') return false as T;
      }
    } else if (type == ParamType.string) {
      return raw.toString() as T;
    } else if (type == ParamType.blob) {
      if (raw is List && raw.every((e) => e is num && e.isFinite)) {
        return raw.map((e) => (e as num).toDouble()).toList() as T;
      }
    }
    return defaultValue;
  }

  /// 边界安全钳位（NaN 回落默认，clamp 对 NaN 不收敛）。
  T clamp(T val) {
    if (type == ParamType.float && val is num) {
      if (!val.isFinite) {
        return val.isNaN ? defaultValue : (val > 0 ? max : min) as T;
      }
      return (val.toDouble().clamp(min, max)) as T;
    }
    if (type == ParamType.int32 && val is num) {
      if (!val.isFinite) return defaultValue;
      return (val.toInt().clamp(min.toInt(), max.toInt())) as T;
    }
    return val;
  }
}

/// 处理节定义 (支持复合逻辑自定义拦截钩子)
class ParamSection {
  final String name;
  final List<ParamSpec> specs;
  final bool customApplyOnly;
  final void Function(AppModel m, Map<String, dynamic> sectionData, bool fullRewrite)? postApply;
  final void Function(AppModel m, Map<String, dynamic> sectionData)? customSnapshot;

  ParamSection({
    required this.name,
    required this.specs,
    this.customApplyOnly = false,
    this.postApply,
    this.customSnapshot,
  });
}

/// 集中式参数元数据注册中心 (ParamRegistry)
abstract final class ParamRegistry {
  /* =========================================================================
   * 0. 输入级 (Input Stage)
   * ========================================================================= */
  static final inputGain = ParamSpec<double>(
    id: 'input.gain', section: 'input', key: 'gain',
    type: ParamType.float, defaultValue: ParamDefaults.inputGain,
    min: -15.0, max: 15.0, step: 0.1, unit: 'dB',
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.inputGain,
    setter: (m, v) => m.setInputGain(v),
  );
  static final inputBalanceL = ParamSpec<double>(
    id: 'input.balance.1', section: 'input', key: 'balanceL',
    type: ParamType.float, defaultValue: ParamDefaults.inputBalanceL,
    // 上限 2.0 与引擎 indexed 处理一致（input_ch_gain 全 8 声道
    // 同口径 [0,2]）：曾误写 1.0 使 L/R 被 App 侧钳在 100%、而
    // 无 spec 的 3–8 声道可达 200%（2026-11-12 用户实报）。
    min: 0.0, max: 2.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.inputBalanceL,
    setter: (m, v) => m.setInputBalanceL(v),
  );
  static final inputBalanceR = ParamSpec<double>(
    id: 'input.balance.2', section: 'input', key: 'balanceR',
    type: ParamType.float, defaultValue: ParamDefaults.inputBalanceR,
    min: 0.0, max: 2.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.inputBalanceR,
    setter: (m, v) => m.setInputBalanceR(v),
  );
  /// F-06：输入卡逐声道平衡 3..8（隐藏 spec，与 L/R 同域 [0,2]）。
  /// 此前 3..8 无 spec：不进预设/会话、引擎重建后回 1.0 且 UI 镜像陈旧。
  /// 逐条显式声明（不用循环生成）：param_contract_test 静态解析按
  /// `static final x = ParamSpec<T>(` 匹配，循环生成会漏检 Part B/D/F。
  static final inputBalance3 = ParamSpec<double>(
    id: 'input.balance.3', section: 'input', key: 'balance3',
    type: ParamType.float, defaultValue: 1.0,
    min: 0.0, max: 2.0, step: 0.01, unit: '%',
    category: ParamCategory.hidden,
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.mirrorFloat('input.balance.3', 1.0),
    setter: (m, v) => m.setFloat('input.balance.3', v),
  );
  static final inputBalance4 = ParamSpec<double>(
    id: 'input.balance.4', section: 'input', key: 'balance4',
    type: ParamType.float, defaultValue: 1.0,
    min: 0.0, max: 2.0, step: 0.01, unit: '%',
    category: ParamCategory.hidden,
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.mirrorFloat('input.balance.4', 1.0),
    setter: (m, v) => m.setFloat('input.balance.4', v),
  );
  static final inputBalance5 = ParamSpec<double>(
    id: 'input.balance.5', section: 'input', key: 'balance5',
    type: ParamType.float, defaultValue: 1.0,
    min: 0.0, max: 2.0, step: 0.01, unit: '%',
    category: ParamCategory.hidden,
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.mirrorFloat('input.balance.5', 1.0),
    setter: (m, v) => m.setFloat('input.balance.5', v),
  );
  static final inputBalance6 = ParamSpec<double>(
    id: 'input.balance.6', section: 'input', key: 'balance6',
    type: ParamType.float, defaultValue: 1.0,
    min: 0.0, max: 2.0, step: 0.01, unit: '%',
    category: ParamCategory.hidden,
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.mirrorFloat('input.balance.6', 1.0),
    setter: (m, v) => m.setFloat('input.balance.6', v),
  );
  static final inputBalance7 = ParamSpec<double>(
    id: 'input.balance.7', section: 'input', key: 'balance7',
    type: ParamType.float, defaultValue: 1.0,
    min: 0.0, max: 2.0, step: 0.01, unit: '%',
    category: ParamCategory.hidden,
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.mirrorFloat('input.balance.7', 1.0),
    setter: (m, v) => m.setFloat('input.balance.7', v),
  );
  static final inputBalance8 = ParamSpec<double>(
    id: 'input.balance.8', section: 'input', key: 'balance8',
    type: ParamType.float, defaultValue: 1.0,
    min: 0.0, max: 2.0, step: 0.01, unit: '%',
    category: ParamCategory.hidden,
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.mirrorFloat('input.balance.8', 1.0),
    setter: (m, v) => m.setFloat('input.balance.8', v),
  );
  static final List<ParamSpec<double>> inputBalanceCh = [
    inputBalance3, inputBalance4, inputBalance5,
    inputBalance6, inputBalance7, inputBalance8,
  ];

  /* =========================================================================
   * 1. 低音增强 (Bass Boost)
   * ========================================================================= */
  static final bassIntensity = ParamSpec<double>(
    id: 'bass.intensity', section: 'bass', key: 'intensity',
    type: ParamType.float, defaultValue: ParamDefaults.bassIntensity,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.bassIntensity,
    setter: (m, v) => m.setBassIntensity(v),
  );
  static final bassMode = ParamSpec<int>(
    id: 'bass.mode', section: 'bass', key: 'mode',
    type: ParamType.int32, defaultValue: ParamDefaults.bassMode,
    // [用户裁定 2026-11-29] 3 = 用户自定义：手调 harmonics/blend 后由 UI
    // 自动切入，hook 不覆写现场值；chips 只渲染 0..2，值 3 时三个都不选中。
    min: 0, max: 3,
    options: ['动态增强', '纯净低架', '心理声学谐波'],
    getter: (m) => m.bassMode,
    setter: (m, v) => m.setBassMode(v),
  );
  static final bassCutoff = ParamSpec<double>(
    id: 'bass.cutoff', section: 'bass', key: 'cutoff',
    type: ParamType.float, defaultValue: ParamDefaults.bassCutoff,
    min: 30.0, max: 300.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.bassCutoff,
    setter: (m, v) => m.setBassCutoff(v),
  );
  static final bassHarmonics = ParamSpec<double>(
    id: 'bass.harmonics', section: 'bass', key: 'harmonics',
    type: ParamType.float, defaultValue: ParamDefaults.bassHarmonics,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    category: ParamCategory.advanced,
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.bassHarmonics,
    setter: (m, v) => m.setBassHarmonics(v),
  );
  static final bassHarmonicBlend = ParamSpec<double>(
    id: 'bass.harmonicBlend', section: 'bass', key: 'harmonicBlend',
    type: ParamType.float, defaultValue: ParamDefaults.bassHarmonicBlend,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    category: ParamCategory.advanced,
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.bassHarmonicBlend,
    setter: (m, v) => m.setBassHarmonicBlend(v),
  );
  static final bassSubFloor = ParamSpec<double>(
    id: 'bass.subFloor', section: 'bass', key: 'subFloor',
    type: ParamType.float, defaultValue: ParamDefaults.bassSubFloor,
    min: 10.0, max: 40.0, step: 1.0, unit: 'Hz',
    category: ParamCategory.advanced,
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.bassSubFloor,
    setter: (m, v) => m.setBassSubFloor(v),
  );
  static final bassGain = ParamSpec<double>(
    id: 'bass.gain', section: 'bass', key: 'gain',
    type: ParamType.float, defaultValue: ParamDefaults.bassGain,
    min: 0.0, max: 15.0, step: 0.1, unit: 'dB',
    flags: ParamFlags.presetSerializable | ParamFlags.isDerivation,
    getter: (m) => m.bassGain,
    setter: (m, v) => {}, // 派生字段，由 intensity 计算
  );
  static final bassAutoGain = ParamSpec<bool>(
    id: 'bass.autogain', section: 'bass', key: 'autoGain',
    type: ParamType.boolean, defaultValue: ParamDefaults.bassAutoGain,
    category: ParamCategory.outputGate,
    getter: (m) => m.bassAutoGain,
    setter: (m, v) => m.setBassAutoGain(v),
  );
  static final bassOutputGain = ParamSpec<double>(
    id: 'bass.outgain', section: 'bass', key: 'outputGain',
    type: ParamType.float, defaultValue: ParamDefaults.bassOutputGain,
    min: -12.0, max: 6.0, step: 0.1, unit: 'dB',
    category: ParamCategory.outputGate,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.bassOutputGain,
    setter: (m, v) => m.setBassOutputGain(v),
  );
  static final bassEnable = ParamSpec<bool>(
    id: 'bass.enable', section: 'bass', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100, // 最后开开关
    getter: (m) => m.bassOn,
    setter: (m, v) => m.setInt('bass.enable', v ? 1 : 0),
  );

  /* =========================================================================
   * 2. 空间混响 (Spatial Reverb)
   * ========================================================================= */
  static final reverbPreset = ParamSpec<int>(
    id: 'reverb.preset', section: 'reverb', key: 'preset',
    type: ParamType.int32, defaultValue: -1,
    min: -2, max: 18,
    flags: ParamFlags.presetSerializable | ParamFlags.isDerivation,
    getter: (m) => m.reverbPreset,
    setter: (m, v) => m.setReverbPreset(v),
  );
  static final reverbDecay = ParamSpec<double>(
    id: 'reverb.decay', section: 'reverb', key: 'decay',
    type: ParamType.float, defaultValue: ParamDefaults.fvDecay,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    flags: ParamFlags.presetSerializable | ParamFlags.isDerivation,
    getter: (m) => m.fvDecay,
    setter: (m, v) => m.setReverbCustomParam('decay', v),
  );
  static final reverbDamp = ParamSpec<double>(
    id: 'reverb.damp', section: 'reverb', key: 'damp',
    type: ParamType.float, defaultValue: ParamDefaults.fvDamp,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    flags: ParamFlags.presetSerializable | ParamFlags.isDerivation,
    getter: (m) => m.fvDamp,
    setter: (m, v) => m.setReverbCustomParam('damp', v),
  );
  static final reverbWet = ParamSpec<double>(
    id: 'reverb.wet', section: 'reverb', key: 'wet',
    type: ParamType.float, defaultValue: ParamDefaults.fvWet,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    flags: ParamFlags.presetSerializable | ParamFlags.isDerivation,
    getter: (m) => m.fvWet,
    setter: (m, v) => m.setReverbCustomParam('wet', v),
  );
  static final reverbDry = ParamSpec<double>(
    id: 'reverb.dry', section: 'reverb', key: 'dry',
    type: ParamType.float, defaultValue: ParamDefaults.fvDry,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    flags: ParamFlags.presetSerializable | ParamFlags.isDerivation,
    getter: (m) => m.fvDry,
    setter: (m, v) => m.setReverbCustomParam('dry', v),
  );
  static final reverbRoomSize = ParamSpec<double>(
    id: 'reverb.roomSize', section: 'reverb', key: 'roomSize',
    type: ParamType.float, defaultValue: ParamDefaults.fvRoomSize,
    min: 0.5, max: 2.5, step: 0.05, unit: 'x',
    formatter: (v) => '${v.toStringAsFixed(2)}x',
    flags: ParamFlags.presetSerializable | ParamFlags.isDerivation,
    getter: (m) => m.fvRoomSize,
    setter: (m, v) => m.setReverbCustomParam('roomSize', v),
  );
  static final reverbStereoWidth = ParamSpec<double>(
    id: 'reverb.width', section: 'reverb', key: 'stereoWidth',
    type: ParamType.float, defaultValue: ParamDefaults.fvWidth,
    min: 0.2, max: 2.0, step: 0.05, unit: 'x',
    formatter: (v) => '${v.toStringAsFixed(2)}x',
    flags: ParamFlags.presetSerializable | ParamFlags.isDerivation,
    getter: (m) => m.fvWidth,
    setter: (m, v) => m.setReverbCustomParam('width', v),
  );
  static final reverbPredelay = ParamSpec<double>(
    id: 'reverb.predelay', section: 'reverb', key: 'predelay',
    type: ParamType.float, defaultValue: ParamDefaults.reverbPredelay,
    min: 0.0, max: 100.0, step: 1.0, unit: 'ms',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.reverbPredelay,
    setter: (m, v) => m.setReverbPredelay(v),
  );
  static final reverbLfe = ParamSpec<bool>(
    id: 'reverb.lfe', section: 'reverb', key: 'lfe',
    type: ParamType.boolean, defaultValue: ParamDefaults.reverbLfe,
    getter: (m) => m.reverbLfe,
    setter: (m, v) => m.setReverbLfe(v),
  );
  static final reverbAutoGain = ParamSpec<bool>(
    id: 'reverb.autogain', section: 'reverb', key: 'autoGain',
    type: ParamType.boolean, defaultValue: ParamDefaults.reverbAutoGain,
    category: ParamCategory.outputGate,
    getter: (m) => m.reverbAutoGain,
    setter: (m, v) => m.setReverbAutoGain(v),
  );
  static final reverbOutputGain = ParamSpec<double>(
    id: 'reverb.outgain', section: 'reverb', key: 'outputGain',
    type: ParamType.float, defaultValue: ParamDefaults.reverbOutputGain,
    min: -12.0, max: 6.0, step: 0.1, unit: 'dB',
    category: ParamCategory.outputGate,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.reverbOutputGain,
    setter: (m, v) => m.setReverbOutputGain(v),
  );
  static final reverbEnable = ParamSpec<bool>(
    id: 'reverb.enable', section: 'reverb', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.isSpatialReverbOn,
    setter: (m, v) => m.setSpatialReverbEnabled(v),
  );

  /* =========================================================================
   * 3. 电子管模拟器 (Tube Simulator)
   * ========================================================================= */
  static final tubeGain = ParamSpec<double>(
    id: 'tube.gain', section: 'tube', key: 'gain',
    type: ParamType.float, defaultValue: ParamDefaults.tubeGain,
    min: -3.0, max: 12.0, step: 0.1, unit: 'dB',
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.tubeGain,
    setter: (m, v) => m.setTubeGain(v),
  );
  static final tubeStyle = ParamSpec<int>(
    id: 'tube.style', section: 'tube', key: 'style',
    type: ParamType.int32, defaultValue: ParamDefaults.tubeStyle,
    min: 0, max: 2,
    options: ['三极管 (暖)', '五极管 (利)', '磁带 (温)'],
    getter: (m) => m.tubeStyle,
    setter: (m, v) => m.setTubeStyle(v),
  );
  static final tubeCompensation = ParamSpec<double>(
    id: 'tube.compensation', section: 'tube', key: 'compensation',
    type: ParamType.float, defaultValue: ParamDefaults.tubeCompensation,
    min: -12.0, max: 12.0, step: 0.1, unit: 'dB',
    category: ParamCategory.advanced,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.tubeCompensation,
    setter: (m, v) => m.setTubeCompensation(v),
  );
  static final tubeMix = ParamSpec<double>(
    id: 'tube.mix', section: 'tube', key: 'mix',
    type: ParamType.float, defaultValue: ParamDefaults.tubeMix,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    category: ParamCategory.advanced,
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.tubeMix,
    setter: (m, v) => m.setTubeMix(v),
  );
  static final tubeAutoGain = ParamSpec<bool>(
    id: 'tube.autogain', section: 'tube', key: 'autoGain',
    type: ParamType.boolean, defaultValue: ParamDefaults.tubeAutoGain,
    category: ParamCategory.outputGate,
    getter: (m) => m.tubeAutoGain,
    setter: (m, v) => m.setTubeAutoGain(v),
  );
  static final tubeOutputGain = ParamSpec<double>(
    id: 'tube.outgain', section: 'tube', key: 'outputGain',
    type: ParamType.float, defaultValue: ParamDefaults.tubeOutputGain,
    min: -12.0, max: 6.0, step: 0.1, unit: 'dB',
    category: ParamCategory.outputGate,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.tubeOutputGain,
    setter: (m, v) => m.setTubeOutputGain(v),
  );
  static final tubeOversample = ParamSpec<bool>(
    id: 'tube.oversample', section: 'tube', key: 'oversample',
    type: ParamType.boolean, defaultValue: true,  // B-3(A1)：对齐引擎 tube_oversample=1
    category: ParamCategory.advanced,
    getter: (m) => m.tubeOversample,
    setter: (m, v) => m.setTubeOversample(v),
  );
  static final tubeEnable = ParamSpec<bool>(
    id: 'tube.enable', section: 'tube', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.tubeOn,
    setter: (m, v) => m.setInt('tube.enable', v ? 1 : 0),
  );

  /* =========================================================================
   * 4. 图形均衡器 (Multimodal EQ)
   * ========================================================================= */
  static final eqBandsCount = ParamSpec<int>(
    id: 'eq.bandsCount', section: 'eq', key: 'bandsCount',
    type: ParamType.int32, defaultValue: ParamDefaults.eqBandsCount,
    min: 10, max: 31,
    getter: (m) => m.eqBandsCount,
    setter: (m, v) => m.setEqBandsCount(v),
  );
  static final eqQ = ParamSpec<double>(
    id: 'eq.q', section: 'eq', key: 'q',
    type: ParamType.float, defaultValue: ParamDefaults.eqQ,
    min: 0.1, max: 10.0, step: 0.01,
    category: ParamCategory.advanced,
    flags: ParamFlags.presetSerializable | ParamFlags.isDerivation,
    getter: (m) => m.eqQ,
    setter: (m, v) => m.fillEqQ(v),
  );
  static final eqFilter = ParamSpec<int>(
    id: 'eq.filter', section: 'eq', key: 'filter',
    type: ParamType.int32, defaultValue: ParamDefaults.eqFilter,
    min: 0, max: 2,
    category: ParamCategory.advanced,
    options: ['FIR 最小相位', '6阶 IIR', '12阶 IIR'],
    getter: (m) => m.eqFilter,
    setter: (m, v) => m.setEqFilter(v),
  );
  static final eqInterp = ParamSpec<int>(
    id: 'eq.interp', section: 'eq', key: 'interp',
    type: ParamType.int32, defaultValue: ParamDefaults.eqInterp,
    min: 0, max: 1,
    category: ParamCategory.advanced,
    options: ['PCHIP', 'Makima'],
    getter: (m) => m.eqInterp,
    setter: (m, v) => m.setEqInterp(v),
  );
  static final eqPresetName = ParamSpec<String>(
    id: 'eq.presetName', section: 'eq', key: 'presetName',
    type: ParamType.string, defaultValue: 'flat',
    getter: (m) => m.eqPresetName,
    setter: (m, v) => m.eqPresetName = v,
  );
  static final eqBypass = ParamSpec<bool>(
    id: 'eq.bypass', section: 'eq', key: 'bypass',
    type: ParamType.boolean, defaultValue: false,
    getter: (m) => m.eqBypass,
    setter: (m, v) => m.setEqBypass(v),
  );
  static final eqAutoGain = ParamSpec<bool>(
    id: 'eq.autogain', section: 'eq', key: 'autoGain',
    type: ParamType.boolean, defaultValue: ParamDefaults.eqAutoGain,
    category: ParamCategory.outputGate,
    getter: (m) => m.eqAutoGain,
    setter: (m, v) => m.setEqAutoGain(v),
  );
  static final eqOutputGain = ParamSpec<double>(
    id: 'eq.outgain', section: 'eq', key: 'outputGain',
    type: ParamType.float, defaultValue: ParamDefaults.eqOutputGain,
    min: -12.0, max: 6.0, step: 0.1, unit: 'dB',
    category: ParamCategory.outputGate,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.eqOutputGain,
    setter: (m, v) => m.setEqOutputGain(v),
  );
  static final eqEnable = ParamSpec<bool>(
    id: 'eq.enable', section: 'eq', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.eqOn,
    setter: (m, v) => m.setInt('eq.enable', v ? 1 : 0),
  );

  /* =========================================================================
   * 5. 立体声展宽 (Stereo Widen)
   * ========================================================================= */
  static final stereoMix = ParamSpec<double>(
    id: 'stereo.mix', section: 'stereo', key: 'mix',
    type: ParamType.float, defaultValue: ParamDefaults.stereoMix,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.stereoMix,
    setter: (m, v) => m.setStereoMix(v),
  );
  static final stereoBandUsed = ParamSpec<bool>(
    id: 'stereo.bandUsed', section: 'stereo', key: 'bandUsed',
    type: ParamType.boolean, defaultValue: false,
    order: 50, // 必须在 setStereoMix 之后执行，覆盖 setStereoMix 副作用
    getter: (m) => m.stereoBandUsed,
    setter: (m, v) => m.stereoBandUsed = v,
  );
  static final stereoOn = ParamSpec<bool>(
    id: 'stereo.enable', section: 'stereo', key: 'on',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.stereoOn,
    setter: (m, v) => m.setStereoEnabled(v),
  );
  static final stereoBand1 = ParamSpec<double>(
    id: 'stereo.band1', section: 'stereo', key: 'band0',
    type: ParamType.float, defaultValue: ParamDefaults.stereoBand,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.stereoBands[0],
    setter: (m, v) => m.setStereoBand(0, v),
  );
  static final stereoBand2 = ParamSpec<double>(
    id: 'stereo.band2', section: 'stereo', key: 'band1',
    type: ParamType.float, defaultValue: ParamDefaults.stereoBand,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.stereoBands[1],
    setter: (m, v) => m.setStereoBand(1, v),
  );
  static final stereoBand3 = ParamSpec<double>(
    id: 'stereo.band3', section: 'stereo', key: 'band2',
    type: ParamType.float, defaultValue: ParamDefaults.stereoBand,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.stereoBands[2],
    setter: (m, v) => m.setStereoBand(2, v),
  );
  static final stereoBand4 = ParamSpec<double>(
    id: 'stereo.band4', section: 'stereo', key: 'band3',
    type: ParamType.float, defaultValue: ParamDefaults.stereoBand,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.stereoBands[3],
    setter: (m, v) => m.setStereoBand(3, v),
  );
  static final stereoBand5 = ParamSpec<double>(
    id: 'stereo.band5', section: 'stereo', key: 'band4',
    type: ParamType.float, defaultValue: ParamDefaults.stereoBand,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.stereoBands[4],
    setter: (m, v) => m.setStereoBand(4, v),
  );
  static final stereoBands = [stereoBand1, stereoBand2, stereoBand3, stereoBand4, stereoBand5];
  static ParamSpec<bool> get stereoEnable => stereoOn;
  static ParamSpec<double> get stereoWide => stereoMix;

  /* =========================================================================
   * 6. 低频搁架 (Shelf Filter)
   * ========================================================================= */
  static final shelfFreq = ParamSpec<double>(
    id: 'shelf.freq', section: 'shelf', key: 'freq',
    type: ParamType.float, defaultValue: ParamDefaults.shelfFreq,
    min: 40.0, max: 400.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.shelfFreq,
    setter: (m, v) => m.setShelfFreq(v),
  );
  static final shelfGain = ParamSpec<double>(
    id: 'shelf.gain', section: 'shelf', key: 'gain',
    type: ParamType.float, defaultValue: ParamDefaults.shelfGain,
    min: -15.0, max: 15.0, step: 0.1, unit: 'dB',
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.shelfGain,
    setter: (m, v) => m.setShelfGain(v),
  );
  static final shelfEnable = ParamSpec<bool>(
    id: 'shelf.enable', section: 'shelf', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.shelfOn,
    setter: (m, v) => m.setShelfEnabled(v),
  );

  /* =========================================================================
   * 7. 低频单声道化 (Bass Mono)
   * ========================================================================= */
  static final bassmonoFreq = ParamSpec<double>(
    id: 'bassmono.freq', section: 'bassmono', key: 'freq',
    type: ParamType.float, defaultValue: ParamDefaults.bassmonoFreq,
    min: 20.0, max: 300.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.bassmonoFreq,
    setter: (m, v) => m.setBassmonoFreq(v),
  );
  static final bassmonoEnable = ParamSpec<bool>(
    id: 'bassmono.enable', section: 'bassmono', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.bassmonoOn,
    setter: (m, v) => m.setBassmonoEnabled(v),
  );
  static final bassmonoPairs = ParamSpec<int>(
    id: 'bassmono.pairs', section: 'bassmono', key: 'pairs',
    type: ParamType.int32, defaultValue: ParamDefaults.bassmonoPairs,
    min: 0, max: 15, step: 1,
    formatter: (v) => '0x${v.toRadixString(16).toUpperCase()}',
    getter: (m) => m.bassmonoPairs,
    setter: (m, v) => m.setBassmonoPairs(v),
  );
  static final bassmonoMerge = ParamSpec<int>(
    id: 'bassmono.merge', section: 'bassmono', key: 'merge',
    type: ParamType.int32, defaultValue: ParamDefaults.bassmonoMerge,
    min: 0, max: 1, step: 1,
    formatter: (v) => v == 0 ? 'Per-pair' : 'Global',
    getter: (m) => m.bassmonoMerge,
    setter: (m, v) => m.setBassmonoMerge(v),
  );

  /* =========================================================================
   * 7B. 低音塑形 (Bass Shaping) — 合并低频搁架与低频单声道化
   * ========================================================================= */
  // B3 定案：bass_shaping.enable 为纯 UI 虚拟开关（setter 重定向到 shelf.enable），
  // 无独立引擎参数，删除 spec；开关由 bass_shaping_card 直接驱动
  // model.setBassShapingEnabled（组合 shelf.enable + bassmono.enable）。

  /* =========================================================================
   * 8. Haas 差分环绕 (Haas Effect)
   * ========================================================================= */
  static final haasDelay = ParamSpec<double>(
    id: 'haas.delay', section: 'haas', key: 'delay',
    type: ParamType.float, defaultValue: ParamDefaults.haasDelayMs,
    min: 0.0, max: 25.0, step: 0.1, unit: 'ms',
    formatter: (v) => v.toStringAsFixed(1),
    getter: (m) => m.haasDelayMs,
    setter: (m, v) => m.setHaasDelay(v),
  );
  static final haasMix = ParamSpec<double>(
    id: 'haas.mix', section: 'haas', key: 'mix',
    type: ParamType.float, defaultValue: ParamDefaults.haasMix,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.haasMix,
    setter: (m, v) => m.setHaasMix(v),
  );
  static final haasSide = ParamSpec<int>(
    id: 'haas.side', section: 'haas', key: 'side',
    type: ParamType.int32, defaultValue: ParamDefaults.haasSideRight,
    min: 0, max: 1,
    options: ['延迟右声道', '延迟左声道'],
    getter: (m) => m.haasSide,
    setter: (m, v) => m.setHaasSide(v),
  );
  static final haasEnable = ParamSpec<bool>(
    id: 'haas.enable', section: 'haas', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.haasOn,
    setter: (m, v) => m.setHaasEnabled(v),
  );

  /* =========================================================================
   * 9. 高频激励器 (Harmonic Exciter)
   * ========================================================================= */
  static final exciterAmount = ParamSpec<double>(
    id: 'exciter.amount', section: 'exciter', key: 'amount',
    type: ParamType.float, defaultValue: ParamDefaults.exciterAmount,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.exciterAmount,
    setter: (m, v) => m.setExciterAmount(v),
  );
  static final exciterHifreq = ParamSpec<double>(
    id: 'exciter.hifreq', section: 'exciter', key: 'hifreq',
    type: ParamType.float, defaultValue: ParamDefaults.exciterHifreq,
    min: 3000.0, max: 10000.0, step: 50.0, unit: 'Hz',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.exciterHifreq,
    setter: (m, v) => m.setExciterHifreq(v),
  );
  static final exciterEven = ParamSpec<double>(
    id: 'exciter.even', section: 'exciter', key: 'even',
    type: ParamType.float, defaultValue: ParamDefaults.exciterEven,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.exciterEven,
    setter: (m, v) => m.setExciterEven(v),
  );
  static final exciterOversample = ParamSpec<bool>(
    id: 'exciter.oversample', section: 'exciter', key: 'oversample',
    type: ParamType.boolean, defaultValue: true,  // B-3(A1)：对齐引擎 exciter_oversample=1
    category: ParamCategory.advanced,
    getter: (m) => m.exciterOversample,
    setter: (m, v) => m.setExciterOversample(v),
  );
  static final exciterEnable = ParamSpec<bool>(
    id: 'exciter.enable', section: 'exciter', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.exciterOn,
    setter: (m, v) => m.setExciterEnabled(v),
  );

  /* =========================================================================
   * 9B. 空间音效 (Spatial L1 HRTF)
   * ========================================================================= */
  static final spatialStyle = ParamSpec<int>(
    id: 'spatial.style', section: 'spatial', key: 'style',
    type: ParamType.int32, defaultValue: ParamDefaults.spatialStyle,
    min: 0, max: 3,
    // 预设应用时先写 style（引擎 hook 同步规范值），再写 room/width/center；
    // 顺序反了会让 custom hook 把 style 改成 3。
    order: -1,
    options: ['影院', '定位', '中性', '自定义'],
    getter: (m) => m.spatialStyle,
    setter: (m, v) => m.setSpatialStyle(v),
  );
  static final spatialRoom = ParamSpec<double>(
    id: 'spatial.room', section: 'spatial', key: 'room',
    type: ParamType.float, defaultValue: ParamDefaults.spatialRoom,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.spatialRoom,
    setter: (m, v) => m.setSpatialRoom(v),
  );
  static final spatialWidth = ParamSpec<double>(
    id: 'spatial.width', section: 'spatial', key: 'width',
    type: ParamType.float, defaultValue: ParamDefaults.spatialWidth,
    min: 0.5, max: 1.5, step: 0.01, unit: '×',
    formatter: (v) => v.toStringAsFixed(2),
    getter: (m) => m.spatialWidth,
    setter: (m, v) => m.setSpatialWidth(v),
  );
  static final spatialCenter = ParamSpec<double>(
    id: 'spatial.center', section: 'spatial', key: 'center',
    type: ParamType.float, defaultValue: ParamDefaults.spatialCenter,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.spatialCenter,
    setter: (m, v) => m.setSpatialCenter(v),
  );
  static final spatialOutGain = ParamSpec<double>(
    id: 'spatial.outgain', section: 'spatial', key: 'outgain',
    type: ParamType.float, defaultValue: ParamDefaults.spatialOutGain,
    min: -12.0, max: 6.0, step: 0.1, unit: 'dB',
    category: ParamCategory.outputGate,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.spatialOutGain,
    setter: (m, v) => m.setSpatialOutGain(v),
  );
  static final spatialAutoGain = ParamSpec<bool>(
    id: 'spatial.autogain', section: 'spatial', key: 'autoGain',
    type: ParamType.boolean, defaultValue: false,
    category: ParamCategory.outputGate,
    getter: (m) => m.spatialAutoGain,
    setter: (m, v) => m.setSpatialAutoGain(v),
  );
  static final spatialMix = ParamSpec<double>(
    id: 'spatial.mix', section: 'spatial', key: 'mix',
    type: ParamType.float, defaultValue: ParamDefaults.spatialMix,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.spatialMix,
    setter: (m, v) => m.setSpatialMix(v),
  );
  static final spatialElevation = ParamSpec<double>(
    id: 'spatial.elevation', section: 'spatial', key: 'elevation',
    type: ParamType.float, defaultValue: ParamDefaults.spatialElevation,
    min: -30.0, max: 30.0, step: 1.0, unit: '°',
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(0),
    getter: (m) => m.spatialElevation,
    setter: (m, v) => m.setSpatialElevation(v),
  );
  static final spatialBinaural = ParamSpec<bool>(
    id: 'spatial.binaural', section: 'spatial', key: 'binaural',
    type: ParamType.boolean, defaultValue: ParamDefaults.spatialBinaural,
    getter: (m) => m.spatialBinaural,
    setter: (m, v) => m.setSpatialBinaural(v),
  );
  /// 输出目标：0=auto（旧行为）、1=耳机、2=扬声器。扬声器目标下
  /// 引擎忽略 binaural 请求，避免物理多声道端点被折叠成仅 FL/FR。
  static final spatialOutput = ParamSpec<int>(
    id: 'spatial.output', section: 'spatial', key: 'output',
    type: ParamType.int32, defaultValue: ParamDefaults.spatialOutput,
    min: 0, max: 2,
    getter: (m) => m.spatialOutput,
    setter: (m, v) => m.setSpatialOutput(v),
  );
  static final spatialHeadAzim = ParamSpec<double>(
    id: 'spatial.headazim', section: 'spatial', key: 'headAzim',
    type: ParamType.float, defaultValue: ParamDefaults.spatialHeadAzim,
    min: -180.0, max: 180.0, step: 1.0, unit: '°',
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(0),
    getter: (m) => m.spatialHeadAzim,
    setter: (m, v) => m.setSpatialHeadAzim(v),
  );
  // 宿主 OpenTrack 镜像契约（R-H04）：本参数是 hostOwned——跟踪器
  // 生命周期（UDP 4242 监听）由宿主（AppModel._headTracker）拥有，
  // 引擎侧参数仅是镜像，供回读/远程状态对齐。三条通路必须一致地
  // 经本 spec 的 setter（setSpatialHeadTrack → 字段 + 镜像写 +
  // 跟踪器同步）：UI 开关、预设快照/应用、会话恢复。引擎回读翻转
  // 时只同步跟踪器、**不回发 setInt**（回读是实况镜像，不是用户
  // 指令；回声写入会与对账打架）。回归钉：head_tracker_test.dart
  // 的 R-H04 组（快速开关、预设应用、无回声断言）。
  static final spatialHeadTrack = ParamSpec<bool>(
    id: 'spatial.headtrack', section: 'spatial', key: 'headTrack',
    type: ParamType.boolean, defaultValue: ParamDefaults.spatialHeadTrack,
    flags: ParamFlags.presetSerializable | ParamFlags.realtimeSafe |
        ParamFlags.hostOwned,
    getter: (m) => m.spatialHeadTrack,
    setter: (m, v) => m.setSpatialHeadTrack(v),
  );
  /// Phase 1：头部 6DoF 的俯仰/侧倾（度）；OpenTrack 与手动滑块共用。
  static final spatialHeadPitch = ParamSpec<double>(
    id: 'spatial.headpitch', section: 'spatial', key: 'headPitch',
    type: ParamType.float, defaultValue: ParamDefaults.spatialHeadPitch,
    min: -80.0, max: 80.0, step: 1.0, unit: '°',
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(0),
    getter: (m) => m.spatialHeadPitch,
    setter: (m, v) => m.setSpatialHeadPitch(v),
  );
  static final spatialHeadRoll = ParamSpec<double>(
    id: 'spatial.headroll', section: 'spatial', key: 'headRoll',
    type: ParamType.float, defaultValue: ParamDefaults.spatialHeadRoll,
    min: -80.0, max: 80.0, step: 1.0, unit: '°',
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(0),
    getter: (m) => m.spatialHeadRoll,
    setter: (m, v) => m.setSpatialHeadRoll(v),
  );
  /// 虚拟源距离/空气吸收（0=旧行为）。
  static final spatialDistance = ParamSpec<double>(
    id: 'spatial.distance', section: 'spatial', key: 'distance',
    type: ParamType.float, defaultValue: ParamDefaults.spatialDistance,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.spatialDistance,
    setter: (m, v) => m.setSpatialDistance(v),
  );
  /// 空间组件自带双耳晚期混响送量（独立于混响卡；0=关）。
  static final spatialLateSend = ParamSpec<double>(
    id: 'spatial.late_send', section: 'spatial', key: 'lateSend',
    type: ParamType.float, defaultValue: ParamDefaults.spatialLateSend,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.spatialLateSend,
    setter: (m, v) => m.setSpatialLateSend(v),
  );
  /// 是否使用用户导入的 HRIR profile（无 profile 时引擎自动回退参数化）。
  static final spatialHrtf = ParamSpec<bool>(
    id: 'spatial.hrtf', section: 'spatial', key: 'hrtf',
    type: ParamType.boolean, defaultValue: ParamDefaults.spatialHrtf,
    getter: (m) => m.spatialHrtf,
    setter: (m, v) => m.setSpatialHrtf(v),
  );
  /// 8ch 声道布局：只支持 legacy 7.1 布局，5.1.2 天空声道已移除。
  static final channelsLayout = ParamSpec<int>(
    id: 'channels.layout', section: 'spatial', key: 'channelLayout',
    type: ParamType.int32, defaultValue: ParamDefaults.channelsLayout,
    // 声道几何属会话级配置（与 count/mode 同类），只随 SessionMemory 顶层
    // 字段持久化；不得被预设全量复写或进入预设指纹/默认基线。
    flags: ParamFlags.sessionOnly,
    min: 0, max: 0, // 只支持 0 (legacy 7.1)
    getter: (m) => m.channelsLayout,
    setter: (m, v) => m.setChannelsLayout(v),
  );
  /// 声像运动：0=无、1=头部跟随、2=3D 环绕。
  static final spatialMotion = ParamSpec<int>(
    id: 'spatial.motion', section: 'spatial', key: 'motion',
    type: ParamType.int32, defaultValue: ParamDefaults.spatialMotion,
    min: 0, max: 2,
    getter: (m) => m.spatialMotion,
    setter: (m, v) => m.setSpatialMotion(v),
  );
  static final spatialMotionSpeed = ParamSpec<double>(
    id: 'spatial.motion_speed', section: 'spatial', key: 'motionSpeed',
    type: ParamType.float, defaultValue: ParamDefaults.spatialMotionSpeed,
    // 2026-12-18：有符号角速度——负值为逆时针环绕（旋转方向按钮）。
    min: -180.0, max: 180.0, step: 1.0, unit: '°/s',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.spatialMotionSpeed,
    setter: (m, v) => m.setSpatialMotionSpeed(v),
  );
  static final spatialEnable = ParamSpec<bool>(
    id: 'spatial.enable', section: 'spatial', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.spatialOn,
    setter: (m, v) => m.setSpatialEnabled(v),
  );

  /* =========================================================================
   * 10. 噪声门 (Noise Gate)
   * ========================================================================= */
  static final gateThreshold = ParamSpec<double>(
    id: 'gate.threshold', section: 'gate', key: 'threshold',
    type: ParamType.float, defaultValue: ParamDefaults.gateThreshold,
    min: -60.0, max: 0.0, step: 0.5, unit: 'dB',
    formatter: (v) => v.toStringAsFixed(1),
    getter: (m) => m.gateThreshold,
    setter: (m, v) => m.setGateThreshold(v),
  );
  static final gateAttack = ParamSpec<double>(
    id: 'gate.attack', section: 'gate', key: 'attack',
    type: ParamType.float, defaultValue: ParamDefaults.gateAttack,
    min: 1.0, max: 100.0, step: 1.0, unit: 'ms',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.gateAttackMs,
    setter: (m, v) => m.setGateAttack(v),
  );
  static final gateRelease = ParamSpec<double>(
    id: 'gate.release', section: 'gate', key: 'release',
    type: ParamType.float, defaultValue: ParamDefaults.gateRelease,
    min: 10.0, max: 500.0, step: 5.0, unit: 'ms',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.gateReleaseMs,
    setter: (m, v) => m.setGateRelease(v),
  );
  static final gateHysteresis = ParamSpec<double>(
    id: 'gate.hysteresis', section: 'gate', key: 'hysteresis',
    type: ParamType.float, defaultValue: ParamDefaults.gateHysteresis,
    min: 0.0, max: 12.0, step: 0.5, unit: 'dB',
    formatter: (v) => v.toStringAsFixed(1),
    getter: (m) => m.gateHysteresis,
    setter: (m, v) => m.setGateHysteresis(v),
  );
  static final gateRange = ParamSpec<double>(
    id: 'gate.range', section: 'gate', key: 'range',
    type: ParamType.float, defaultValue: ParamDefaults.gateRange,
    min: -80.0, max: 0.0, step: 1.0, unit: 'dB',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.gateRange,
    setter: (m, v) => m.setGateRange(v),
  );
  static final gateHoldMs = ParamSpec<double>(
    id: 'gate.hold', section: 'gate', key: 'hold',
    type: ParamType.float, defaultValue: ParamDefaults.gateHoldMs,
    min: 0.0, max: 500.0, step: 5.0, unit: 'ms',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.gateHoldMs,
    setter: (m, v) => m.setGateHoldMs(v),
  );
  static final gateAutoGain = ParamSpec<bool>(
    id: 'gate.autogain', section: 'gate', key: 'autoGain',
    type: ParamType.boolean, defaultValue: false,
    category: ParamCategory.outputGate,
    getter: (m) => m.gateAutoGain,
    setter: (m, v) => m.setGateAutoGain(v),
  );
  static final gateEnable = ParamSpec<bool>(
    id: 'gate.enable', section: 'gate', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.gateOn,
    setter: (m, v) => m.setGateEnabled(v),
  );

  /* =========================================================================
   * 11. 齿音消除 (Deesser)
   * ========================================================================= */
  static final deesserFreq = ParamSpec<double>(
    id: 'deesser.freq', section: 'deesser', key: 'freq',
    type: ParamType.float, defaultValue: ParamDefaults.deesserFreq,
    min: 2000.0, max: 10000.0, step: 50.0, unit: 'Hz',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.deesserFreq,
    setter: (m, v) => m.setDeesserFreq(v),
  );
  static final deesserThreshold = ParamSpec<double>(
    id: 'deesser.threshold', section: 'deesser', key: 'threshold',
    type: ParamType.float, defaultValue: ParamDefaults.deesserThreshold,
    min: -48.0, max: -6.0, step: 0.1, unit: 'dB',
    formatter: (v) => v.toStringAsFixed(1),
    getter: (m) => m.deesserThreshold,
    setter: (m, v) => m.setDeesserThreshold(v),
  );
  static final deesserAmount = ParamSpec<double>(
    id: 'deesser.amount', section: 'deesser', key: 'amount',
    type: ParamType.float, defaultValue: 0.5,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.deesserAmount,
    setter: (m, v) => m.setDeesserAmount(v),
  );
  static final deesserEnable = ParamSpec<bool>(
    id: 'deesser.enable', section: 'deesser', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.deesserOn,
    setter: (m, v) => m.setDeesserEnabled(v),
  );
  static final deesserChannels = ParamSpec<int>(
    id: 'deesser.channels', section: 'deesser', key: 'channels',
    type: ParamType.int32, defaultValue: ParamDefaults.deesserChannels,
    min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('deesser.channels', ParamDefaults.deesserChannels),
    setter: (m, v) => m.setInt('deesser.channels', v),
  );

  /* =========================================================================
   * 12. 动态均衡器 (Dynamic EQ: 3 Bands)
   * ========================================================================= */
  static final dyneqAttack = ParamSpec<double>(
    id: 'dyneq.attack', section: 'dyneq', key: 'attack',
    type: ParamType.float, defaultValue: 2.0,
    // APP2-35（2026-12-20）：以引擎表为准（engine_param_table.h dyneq.attack
    // [0.1,100]，卡片与 setter 同域）；spec min 1.0 曾把 0.1–1.0 的预设/
    // 会话恢复值抬到 1.0。三段 band attack 的 spec 本就是 0.1。
    min: 0.1, max: 100.0, step: 0.1, unit: 'ms',
    getter: (m) => m.dyneqAttackMs,
    setter: (m, v) => m.setDyneqAttack(v),
  );
  static final dyneqRelease = ParamSpec<double>(
    id: 'dyneq.release', section: 'dyneq', key: 'release',
    type: ParamType.float, defaultValue: 120.0,
    // FX-01：与引擎表及 dyneq 卡片手写滑块对齐 [10,1000]ms；原 500
    // 与任何实际执行路径都不一致（setter 钳 [10,1000]）。
    min: 10.0, max: 1000.0, step: 5.0, unit: 'ms',
    getter: (m) => m.dyneqReleaseMs,
    setter: (m, v) => m.setDyneqRelease(v),
  );
  static final dyneqB1Attack = ParamSpec<double>(
    id: 'dyneq.b1.attack', section: 'dyneq', subSection: 'low', key: 'attack',
    type: ParamType.float, defaultValue: ParamDefaults.dyneqB1Attack,
    min: 0.1, max: 100.0, step: 0.5, unit: 'ms',
    getter: (m) => m.dyneqB1Attack,
    setter: (m, v) => m.setDyneqB1Attack(v),
  );
  static final dyneqB1Release = ParamSpec<double>(
    id: 'dyneq.b1.release', section: 'dyneq', subSection: 'low', key: 'release',
    type: ParamType.float, defaultValue: ParamDefaults.dyneqB1Release,
    min: 10.0, max: 1000.0, step: 5.0, unit: 'ms',
    getter: (m) => m.dyneqB1Release,
    setter: (m, v) => m.setDyneqB1Release(v),
  );
  static final dyneqB2Attack = ParamSpec<double>(
    id: 'dyneq.b2.attack', section: 'dyneq', subSection: 'mid', key: 'attack',
    type: ParamType.float, defaultValue: ParamDefaults.dyneqB2Attack,
    min: 0.1, max: 100.0, step: 0.5, unit: 'ms',
    getter: (m) => m.dyneqB2Attack,
    setter: (m, v) => m.setDyneqB2Attack(v),
  );
  static final dyneqB2Release = ParamSpec<double>(
    id: 'dyneq.b2.release', section: 'dyneq', subSection: 'mid', key: 'release',
    type: ParamType.float, defaultValue: ParamDefaults.dyneqB2Release,
    min: 10.0, max: 1000.0, step: 5.0, unit: 'ms',
    getter: (m) => m.dyneqB2Release,
    setter: (m, v) => m.setDyneqB2Release(v),
  );
  static final dyneqB3Attack = ParamSpec<double>(
    id: 'dyneq.b3.attack', section: 'dyneq', subSection: 'high', key: 'attack',
    type: ParamType.float, defaultValue: ParamDefaults.dyneqB3Attack,
    min: 0.1, max: 100.0, step: 0.5, unit: 'ms',
    getter: (m) => m.dyneqB3Attack,
    setter: (m, v) => m.setDyneqB3Attack(v),
  );
  static final dyneqB3Release = ParamSpec<double>(
    id: 'dyneq.b3.release', section: 'dyneq', subSection: 'high', key: 'release',
    type: ParamType.float, defaultValue: ParamDefaults.dyneqB3Release,
    min: 10.0, max: 1000.0, step: 5.0, unit: 'ms',
    getter: (m) => m.dyneqB3Release,
    setter: (m, v) => m.setDyneqB3Release(v),
  );
  // Low Band
  static final dyneqLowEnable = ParamSpec<bool>(
    id: 'dyneq.low.enable', section: 'dyneq', subSection: 'low', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 50,
    getter: (m) => m.dyneqLowOn,
    setter: (m, v) => m.setDyneqLowEnabled(v),
  );
  static final dyneqLowFreq = ParamSpec<double>(
    id: 'dyneq.low.freq', section: 'dyneq', subSection: 'low', key: 'freq',
    type: ParamType.float, defaultValue: 120.0,
    min: 20.0, max: 500.0, step: 1.0, unit: 'Hz',
    getter: (m) => m.dyneqLowFreq,
    setter: (m, v) => m.setDyneqLowFreq(v),
  );
  static final dyneqLowQ = ParamSpec<double>(
    id: 'dyneq.low.q', section: 'dyneq', subSection: 'low', key: 'q',
    type: ParamType.float, defaultValue: 0.707,
    min: 0.5, max: 2.0, step: 0.01,
    getter: (m) => m.dyneqLowQ,
    setter: (m, v) => m.setDyneqLowQ(v),
  );
  static final dyneqLowGain = ParamSpec<double>(
    id: 'dyneq.low.gain', section: 'dyneq', subSection: 'low', key: 'gain',
    type: ParamType.float, defaultValue: 0.0,
    min: -12.0, max: 12.0, step: 0.1, unit: 'dB',
    getter: (m) => m.dyneqLowGain,
    setter: (m, v) => m.setDyneqLowGain(v),
  );
  static final dyneqLowRange = ParamSpec<double>(
    id: 'dyneq.low.range', section: 'dyneq', subSection: 'low', key: 'range',
    type: ParamType.float, defaultValue: 6.0,
    min: 0.0, max: 24.0, step: 0.1, unit: 'dB',
    getter: (m) => m.dyneqLowRange,
    setter: (m, v) => m.setDyneqLowRange(v),
  );
  static final dyneqLowThreshold = ParamSpec<double>(
    id: 'dyneq.low.threshold', section: 'dyneq', subSection: 'low', key: 'threshold',
    type: ParamType.float, defaultValue: -30.0,
    min: -60.0, max: 0.0, step: 0.5, unit: 'dB',
    getter: (m) => m.dyneqLowThreshold,
    setter: (m, v) => m.setDyneqLowThreshold(v),
  );
  // Mid Band
  static final dyneqMidEnable = ParamSpec<bool>(
    id: 'dyneq.mid.enable', section: 'dyneq', subSection: 'mid', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 50,
    getter: (m) => m.dyneqMidOn,
    setter: (m, v) => m.setDyneqMidEnabled(v),
  );
  static final dyneqMidFreq = ParamSpec<double>(
    id: 'dyneq.mid.freq', section: 'dyneq', subSection: 'mid', key: 'freq',
    type: ParamType.float, defaultValue: 1000.0,
    // APP2-35（2026-12-20）：以引擎表为准（dyneq.mid.freq [200,8000]）；
    // spec max 5000 曾把 5000–8000 的恢复值钳回 5000。
    min: 200.0, max: 8000.0, step: 10.0, unit: 'Hz',
    getter: (m) => m.dyneqMidFreq,
    setter: (m, v) => m.setDyneqMidFreq(v),
  );
  static final dyneqMidQ = ParamSpec<double>(
    id: 'dyneq.mid.q', section: 'dyneq', subSection: 'mid', key: 'q',
    type: ParamType.float, defaultValue: 1.0,
    min: 0.3, max: 10.0, step: 0.01,
    getter: (m) => m.dyneqMidQ,
    setter: (m, v) => m.setDyneqMidQ(v),
  );
  static final dyneqMidGain = ParamSpec<double>(
    id: 'dyneq.mid.gain', section: 'dyneq', subSection: 'mid', key: 'gain',
    type: ParamType.float, defaultValue: 0.0,
    min: -12.0, max: 12.0, step: 0.1, unit: 'dB',
    getter: (m) => m.dyneqMidGain,
    setter: (m, v) => m.setDyneqMidGain(v),
  );
  static final dyneqMidRange = ParamSpec<double>(
    id: 'dyneq.mid.range', section: 'dyneq', subSection: 'mid', key: 'range',
    type: ParamType.float, defaultValue: 6.0,
    min: 0.0, max: 24.0, step: 0.1, unit: 'dB',
    getter: (m) => m.dyneqMidRange,
    setter: (m, v) => m.setDyneqMidRange(v),
  );
  static final dyneqMidThreshold = ParamSpec<double>(
    id: 'dyneq.mid.threshold', section: 'dyneq', subSection: 'mid', key: 'threshold',
    type: ParamType.float, defaultValue: -30.0,
    min: -60.0, max: 0.0, step: 0.5, unit: 'dB',
    getter: (m) => m.dyneqMidThreshold,
    setter: (m, v) => m.setDyneqMidThreshold(v),
  );
  // High Band
  static final dyneqHighEnable = ParamSpec<bool>(
    id: 'dyneq.high.enable', section: 'dyneq', subSection: 'high', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 50,
    getter: (m) => m.dyneqHighOn,
    setter: (m, v) => m.setDyneqHighEnabled(v),
  );
  static final dyneqHighFreq = ParamSpec<double>(
    id: 'dyneq.high.freq', section: 'dyneq', subSection: 'high', key: 'freq',
    type: ParamType.float, defaultValue: 6000.0,
    min: 2000.0, max: 20000.0, step: 50.0, unit: 'Hz',
    getter: (m) => m.dyneqHighFreq,
    setter: (m, v) => m.setDyneqHighFreq(v),
  );
  static final dyneqHighQ = ParamSpec<double>(
    id: 'dyneq.high.q', section: 'dyneq', subSection: 'high', key: 'q',
    type: ParamType.float, defaultValue: 0.707,
    min: 0.5, max: 2.0, step: 0.01,
    getter: (m) => m.dyneqHighQ,
    setter: (m, v) => m.setDyneqHighQ(v),
  );
  static final dyneqHighGain = ParamSpec<double>(
    id: 'dyneq.high.gain', section: 'dyneq', subSection: 'high', key: 'gain',
    type: ParamType.float, defaultValue: 0.0,
    min: -12.0, max: 12.0, step: 0.1, unit: 'dB',
    getter: (m) => m.dyneqHighGain,
    setter: (m, v) => m.setDyneqHighGain(v),
  );
  static final dyneqHighRange = ParamSpec<double>(
    id: 'dyneq.high.range', section: 'dyneq', subSection: 'high', key: 'range',
    type: ParamType.float, defaultValue: 6.0,
    min: 0.0, max: 24.0, step: 0.1, unit: 'dB',
    getter: (m) => m.dyneqHighRange,
    setter: (m, v) => m.setDyneqHighRange(v),
  );
  static final dyneqHighThreshold = ParamSpec<double>(
    id: 'dyneq.high.threshold', section: 'dyneq', subSection: 'high', key: 'threshold',
    type: ParamType.float, defaultValue: -30.0,
    min: -60.0, max: 0.0, step: 0.5, unit: 'dB',
    getter: (m) => m.dyneqHighThreshold,
    setter: (m, v) => m.setDyneqHighThreshold(v),
  );
  static final dyneqEnable = ParamSpec<bool>(
    id: 'dyneq.enable', section: 'dyneq', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.dyneqOn,
    setter: (m, v) => m.setDyneqEnabled(v),
  );

  /* =========================================================================
   * 13. 响度补偿 (Loudness Contour)
   * ========================================================================= */
  static final loudnessAmount = ParamSpec<double>(
    id: 'loudness.amount', section: 'loudness', key: 'amount',
    type: ParamType.float, defaultValue: 0.5,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.loudnessAmount,
    setter: (m, v) => m.setLoudnessAmount(v),
  );
  static final loudnessEnable = ParamSpec<bool>(
    id: 'loudness.enable', section: 'loudness', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.loudnessOn,
    setter: (m, v) => m.setLoudnessEnabled(v),
  );

  /* =========================================================================
   * 14. 独立滤波器 (Filter)
   * ========================================================================= */
  static final filterType = ParamSpec<int>(
    id: 'filter.type', section: 'filter', key: 'type',
    type: ParamType.int32, defaultValue: ParamDefaults.filterType,
    min: 0, max: 2,
    options: ['高通 (HP)', '低通 (LP)', '带通 (BP)'],
    getter: (m) => m.filterType,
    setter: (m, v) => m.setFilterType(v),
  );
  static final filterFreq = ParamSpec<double>(
    id: 'filter.freq', section: 'filter', key: 'freq',
    type: ParamType.float, defaultValue: ParamDefaults.filterFreq,
    min: 20.0, max: 20000.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.filterFreq,
    setter: (m, v) => m.setFilterFreq(v),
  );
  static final filterQ = ParamSpec<double>(
    id: 'filter.q', section: 'filter', key: 'q',
    type: ParamType.float, defaultValue: ParamDefaults.filterQ,
    min: 0.3, max: 10.0, step: 0.01,
    getter: (m) => m.filterQ,
    setter: (m, v) => m.setFilterQ(v),
  );
  static final filterEnable = ParamSpec<bool>(
    id: 'filter.enable', section: 'filter', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.filterOn,
    setter: (m, v) => m.setFilterEnabled(v),
  );

  /* =========================================================================
   * 15. 脉冲响应卷积器 (Convolver)
   * ========================================================================= */
  static final convMix = ParamSpec<double>(
    id: 'convolver.mix', section: 'convolver', key: 'mix',
    type: ParamType.float, defaultValue: ParamDefaults.convMix,
    min: 0.0, max: 1.0, step: 0.01, unit: '%',
    formatter: (v) => (v * 100).toStringAsFixed(0),
    getter: (m) => m.convMix,
    setter: (m, v) {
      m.convMix = v;
      m.setFloat('convolver.mix', v);
    },
  );
  static final convEnable = ParamSpec<bool>(
    id: 'convolver.enable', section: 'convolver', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.convEnabled,
    setter: (m, v) => m.setConvolverEnabled(v),
  );

  /* =========================================================================
   * 16. DDC 耳机校准 (Digital Device Correction)
   * ========================================================================= */
  static final ddcEnable = ParamSpec<bool>(
    id: 'ddc.enable', section: 'ddc', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.ddcOn,
    setter: (m, v) => m.setDdcEnabled(v),
  );

  /* =========================================================================
   * 17. 动态压限器 (Compressor)
   * ========================================================================= */
  static final compGranularity = ParamSpec<int>(
    id: 'comp.granularity', section: 'comp', key: 'granularity',
    type: ParamType.int32, defaultValue: 1,
    // FX-01（全项目审查 S7）：与引擎表对齐 [0,4]——legacy compander 对
    // 0..4 各有独立 avgBW 曲线（dynamic.c CompressorApplyParamTail），
    // 原 schema 上限 2 系陈旧截断，模式 3/4 是真实功能而非越界值。
    min: 0, max: 4,
    getter: (m) => m.compGranularity,
    setter: (m, v) => m.setCompGranularity(v),
  );
  static final compTfresolution = ParamSpec<int>(
    id: 'comp.tfresolution', section: 'comp', key: 'tfresolution',
    type: ParamType.int32, defaultValue: 1,
    // FX-01：与引擎表对齐 [0,3]——tfresolution==3 在 legacy 是独立
    // 分支（全采样率 fgt_fac），非保留值。
    min: 0, max: 3,
    getter: (m) => m.compTfresolution,
    setter: (m, v) => m.setCompTfresolution(v),
  );
  static final compThreshold = ParamSpec<double>(
    id: 'comp.threshold', section: 'comp', key: 'threshold',
    type: ParamType.float, defaultValue: ParamDefaults.compThreshold,
    min: -48.0, max: 0.0, step: 0.5, unit: 'dB',
    formatter: (v) => v.toStringAsFixed(1),
    getter: (m) => m.compThreshold,
    setter: (m, v) => m.setCompThreshold(v),
  );
  static final compRatio = ParamSpec<double>(
    id: 'comp.ratio', section: 'comp', key: 'ratio',
    type: ParamType.float, defaultValue: ParamDefaults.compRatio,
    min: 1.0, max: 20.0, step: 0.1, unit: '',
    formatter: (v) => v.toStringAsFixed(1),
    getter: (m) => m.compRatio,
    setter: (m, v) => m.setCompRatio(v),
  );

  static final compKnee = ParamSpec<double>(
    id: 'comp.knee', section: 'comp', key: 'knee',
    type: ParamType.float, defaultValue: ParamDefaults.compKnee,
    min: 0.0, max: 18.0, step: 0.5, unit: 'dB',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.compKnee,
    setter: (m, v) => m.setCompKnee(v),
  );

  static final compMix = ParamSpec<double>(
    id: 'comp.mix', section: 'comp', key: 'mix',
    type: ParamType.float, defaultValue: ParamDefaults.compMix,
    min: 0.0, max: 1.0, step: 0.01, unit: '',
    formatter: (v) => '${(v * 100).round()}%',
    getter: (m) => m.compMix,
    setter: (m, v) => m.setCompMix(v),
  );

  static final compAttack = ParamSpec<double>(
    id: 'comp.attack', section: 'comp', key: 'attack',
    type: ParamType.float, defaultValue: ParamDefaults.compAttack,
    min: 0.001, max: 0.5, step: 0.001, unit: 's',
    formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
    getter: (m) => m.compAttack,
    setter: (m, v) => m.setCompAttack(v),
  );

  static final compRelease = ParamSpec<double>(
    id: 'comp.release', section: 'comp', key: 'release',
    type: ParamType.float, defaultValue: ParamDefaults.compRelease,
    min: 0.02, max: 0.5, step: 0.001, unit: 's',
    formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
    getter: (m) => m.compRelease,
    setter: (m, v) => m.setCompRelease(v),
  );

  static final compScHpf = ParamSpec<double>(
    id: 'comp.sc_hpf', section: 'comp', key: 'sc_hpf',
    type: ParamType.float, defaultValue: ParamDefaults.compScHpf,
    min: 0.0, max: 1000.0, step: 1.0, unit: 'Hz',
    // L-24：“Off” 文案由卡片按 l10n 渲染（formatter 无 BuildContext，不能本地化）。
    formatter: (v) => '${v.round()} Hz',
    getter: (m) => m.compScHpf,
    setter: (m, v) => m.setCompScHpf(v),
  );
  static final compMbEnable = ParamSpec<bool>(
    id: 'comp.mb_enable', section: 'comp', key: 'mb_enable',
    type: ParamType.boolean, defaultValue: false,
    getter: (m) => m.compMultiband,
    setter: (m, v) => m.setCompMultiband(v),
  );
  static final List<ParamSpec> compBandSpecs = [
    ParamSpec<double>(
      id: 'comp.band1.threshold', section: 'comp', key: 'band1.threshold',
      type: ParamType.float, defaultValue: -18.0,
      min: -48.0, max: 0.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandThresholds[0],
      setter: (m, v) => m.setCompBandThreshold(0, v),
    ),
    ParamSpec<double>(
      id: 'comp.band1.ratio', section: 'comp', key: 'band1.ratio',
      type: ParamType.float, defaultValue: 4.0,
      min: 1.0, max: 20.0, step: 0.1, unit: '',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandRatios[0],
      setter: (m, v) => m.setCompBandRatio(0, v),
    ),
    ParamSpec<double>(
      id: 'comp.band1.knee', section: 'comp', key: 'band1.knee',
      type: ParamType.float, defaultValue: 0.0,
      min: 0.0, max: 18.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandKnees[0],
      setter: (m, v) => m.setCompBandKnee(0, v),
    ),
    ParamSpec<double>(
      id: 'comp.band1.attack', section: 'comp', key: 'band1.attack',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.001, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandAttacks[0],
      setter: (m, v) => m.setCompBandAttack(0, v),
    ),
    ParamSpec<double>(
      id: 'comp.band1.release', section: 'comp', key: 'band1.release',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.02, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandReleases[0],
      setter: (m, v) => m.setCompBandRelease(0, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band1.enable', section: 'comp', key: 'band1.enable',
      type: ParamType.boolean, defaultValue: true,
      getter: (m) => m.compBandEnables[0],
      setter: (m, v) => m.setCompBandEnabled(0, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band1.solo', section: 'comp', key: 'band1.solo',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandSolos[0],
      setter: (m, v) => m.setCompBandSolo(0, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band1.mute', section: 'comp', key: 'band1.mute',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandMutes[0],
      setter: (m, v) => m.setCompBandMute(0, v),
    ),
    ParamSpec<double>(
      id: 'comp.band2.threshold', section: 'comp', key: 'band2.threshold',
      type: ParamType.float, defaultValue: -18.0,
      min: -48.0, max: 0.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandThresholds[1],
      setter: (m, v) => m.setCompBandThreshold(1, v),
    ),
    ParamSpec<double>(
      id: 'comp.band2.ratio', section: 'comp', key: 'band2.ratio',
      type: ParamType.float, defaultValue: 4.0,
      min: 1.0, max: 20.0, step: 0.1, unit: '',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandRatios[1],
      setter: (m, v) => m.setCompBandRatio(1, v),
    ),
    ParamSpec<double>(
      id: 'comp.band2.knee', section: 'comp', key: 'band2.knee',
      type: ParamType.float, defaultValue: 0.0,
      min: 0.0, max: 18.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandKnees[1],
      setter: (m, v) => m.setCompBandKnee(1, v),
    ),
    ParamSpec<double>(
      id: 'comp.band2.attack', section: 'comp', key: 'band2.attack',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.001, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandAttacks[1],
      setter: (m, v) => m.setCompBandAttack(1, v),
    ),
    ParamSpec<double>(
      id: 'comp.band2.release', section: 'comp', key: 'band2.release',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.02, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandReleases[1],
      setter: (m, v) => m.setCompBandRelease(1, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band2.enable', section: 'comp', key: 'band2.enable',
      type: ParamType.boolean, defaultValue: true,
      getter: (m) => m.compBandEnables[1],
      setter: (m, v) => m.setCompBandEnabled(1, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band2.solo', section: 'comp', key: 'band2.solo',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandSolos[1],
      setter: (m, v) => m.setCompBandSolo(1, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band2.mute', section: 'comp', key: 'band2.mute',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandMutes[1],
      setter: (m, v) => m.setCompBandMute(1, v),
    ),
    ParamSpec<double>(
      id: 'comp.band3.threshold', section: 'comp', key: 'band3.threshold',
      type: ParamType.float, defaultValue: -18.0,
      min: -48.0, max: 0.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandThresholds[2],
      setter: (m, v) => m.setCompBandThreshold(2, v),
    ),
    ParamSpec<double>(
      id: 'comp.band3.ratio', section: 'comp', key: 'band3.ratio',
      type: ParamType.float, defaultValue: 4.0,
      min: 1.0, max: 20.0, step: 0.1, unit: '',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandRatios[2],
      setter: (m, v) => m.setCompBandRatio(2, v),
    ),
    ParamSpec<double>(
      id: 'comp.band3.knee', section: 'comp', key: 'band3.knee',
      type: ParamType.float, defaultValue: 0.0,
      min: 0.0, max: 18.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandKnees[2],
      setter: (m, v) => m.setCompBandKnee(2, v),
    ),
    ParamSpec<double>(
      id: 'comp.band3.attack', section: 'comp', key: 'band3.attack',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.001, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandAttacks[2],
      setter: (m, v) => m.setCompBandAttack(2, v),
    ),
    ParamSpec<double>(
      id: 'comp.band3.release', section: 'comp', key: 'band3.release',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.02, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandReleases[2],
      setter: (m, v) => m.setCompBandRelease(2, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band3.enable', section: 'comp', key: 'band3.enable',
      type: ParamType.boolean, defaultValue: true,
      getter: (m) => m.compBandEnables[2],
      setter: (m, v) => m.setCompBandEnabled(2, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band3.solo', section: 'comp', key: 'band3.solo',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandSolos[2],
      setter: (m, v) => m.setCompBandSolo(2, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band3.mute', section: 'comp', key: 'band3.mute',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandMutes[2],
      setter: (m, v) => m.setCompBandMute(2, v),
    ),
    ParamSpec<double>(
      id: 'comp.band4.threshold', section: 'comp', key: 'band4.threshold',
      type: ParamType.float, defaultValue: -18.0,
      min: -48.0, max: 0.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandThresholds[3],
      setter: (m, v) => m.setCompBandThreshold(3, v),
    ),
    ParamSpec<double>(
      id: 'comp.band4.ratio', section: 'comp', key: 'band4.ratio',
      type: ParamType.float, defaultValue: 4.0,
      min: 1.0, max: 20.0, step: 0.1, unit: '',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandRatios[3],
      setter: (m, v) => m.setCompBandRatio(3, v),
    ),
    ParamSpec<double>(
      id: 'comp.band4.knee', section: 'comp', key: 'band4.knee',
      type: ParamType.float, defaultValue: 0.0,
      min: 0.0, max: 18.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandKnees[3],
      setter: (m, v) => m.setCompBandKnee(3, v),
    ),
    ParamSpec<double>(
      id: 'comp.band4.attack', section: 'comp', key: 'band4.attack',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.001, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandAttacks[3],
      setter: (m, v) => m.setCompBandAttack(3, v),
    ),
    ParamSpec<double>(
      id: 'comp.band4.release', section: 'comp', key: 'band4.release',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.02, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandReleases[3],
      setter: (m, v) => m.setCompBandRelease(3, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band4.enable', section: 'comp', key: 'band4.enable',
      type: ParamType.boolean, defaultValue: true,
      getter: (m) => m.compBandEnables[3],
      setter: (m, v) => m.setCompBandEnabled(3, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band4.solo', section: 'comp', key: 'band4.solo',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandSolos[3],
      setter: (m, v) => m.setCompBandSolo(3, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band4.mute', section: 'comp', key: 'band4.mute',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandMutes[3],
      setter: (m, v) => m.setCompBandMute(3, v),
    ),
    ParamSpec<double>(
      id: 'comp.band5.threshold', section: 'comp', key: 'band5.threshold',
      type: ParamType.float, defaultValue: -18.0,
      min: -48.0, max: 0.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandThresholds[4],
      setter: (m, v) => m.setCompBandThreshold(4, v),
    ),
    ParamSpec<double>(
      id: 'comp.band5.ratio', section: 'comp', key: 'band5.ratio',
      type: ParamType.float, defaultValue: 4.0,
      min: 1.0, max: 20.0, step: 0.1, unit: '',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandRatios[4],
      setter: (m, v) => m.setCompBandRatio(4, v),
    ),
    ParamSpec<double>(
      id: 'comp.band5.knee', section: 'comp', key: 'band5.knee',
      type: ParamType.float, defaultValue: 0.0,
      min: 0.0, max: 18.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandKnees[4],
      setter: (m, v) => m.setCompBandKnee(4, v),
    ),
    ParamSpec<double>(
      id: 'comp.band5.attack', section: 'comp', key: 'band5.attack',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.001, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandAttacks[4],
      setter: (m, v) => m.setCompBandAttack(4, v),
    ),
    ParamSpec<double>(
      id: 'comp.band5.release', section: 'comp', key: 'band5.release',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.02, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandReleases[4],
      setter: (m, v) => m.setCompBandRelease(4, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band5.enable', section: 'comp', key: 'band5.enable',
      type: ParamType.boolean, defaultValue: true,
      getter: (m) => m.compBandEnables[4],
      setter: (m, v) => m.setCompBandEnabled(4, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band5.solo', section: 'comp', key: 'band5.solo',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandSolos[4],
      setter: (m, v) => m.setCompBandSolo(4, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band5.mute', section: 'comp', key: 'band5.mute',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandMutes[4],
      setter: (m, v) => m.setCompBandMute(4, v),
    ),
    ParamSpec<double>(
      id: 'comp.band6.threshold', section: 'comp', key: 'band6.threshold',
      type: ParamType.float, defaultValue: -18.0,
      min: -48.0, max: 0.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandThresholds[5],
      setter: (m, v) => m.setCompBandThreshold(5, v),
    ),
    ParamSpec<double>(
      id: 'comp.band6.ratio', section: 'comp', key: 'band6.ratio',
      type: ParamType.float, defaultValue: 4.0,
      min: 1.0, max: 20.0, step: 0.1, unit: '',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandRatios[5],
      setter: (m, v) => m.setCompBandRatio(5, v),
    ),
    ParamSpec<double>(
      id: 'comp.band6.knee', section: 'comp', key: 'band6.knee',
      type: ParamType.float, defaultValue: 0.0,
      min: 0.0, max: 18.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandKnees[5],
      setter: (m, v) => m.setCompBandKnee(5, v),
    ),
    ParamSpec<double>(
      id: 'comp.band6.attack', section: 'comp', key: 'band6.attack',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.001, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandAttacks[5],
      setter: (m, v) => m.setCompBandAttack(5, v),
    ),
    ParamSpec<double>(
      id: 'comp.band6.release', section: 'comp', key: 'band6.release',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.02, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandReleases[5],
      setter: (m, v) => m.setCompBandRelease(5, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band6.enable', section: 'comp', key: 'band6.enable',
      type: ParamType.boolean, defaultValue: true,
      getter: (m) => m.compBandEnables[5],
      setter: (m, v) => m.setCompBandEnabled(5, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band6.solo', section: 'comp', key: 'band6.solo',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandSolos[5],
      setter: (m, v) => m.setCompBandSolo(5, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band6.mute', section: 'comp', key: 'band6.mute',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandMutes[5],
      setter: (m, v) => m.setCompBandMute(5, v),
    ),
    ParamSpec<double>(
      id: 'comp.band7.threshold', section: 'comp', key: 'band7.threshold',
      type: ParamType.float, defaultValue: -18.0,
      min: -48.0, max: 0.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandThresholds[6],
      setter: (m, v) => m.setCompBandThreshold(6, v),
    ),
    ParamSpec<double>(
      id: 'comp.band7.ratio', section: 'comp', key: 'band7.ratio',
      type: ParamType.float, defaultValue: 4.0,
      min: 1.0, max: 20.0, step: 0.1, unit: '',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandRatios[6],
      setter: (m, v) => m.setCompBandRatio(6, v),
    ),
    ParamSpec<double>(
      id: 'comp.band7.knee', section: 'comp', key: 'band7.knee',
      type: ParamType.float, defaultValue: 0.0,
      min: 0.0, max: 18.0, step: 0.1, unit: 'dB',
      formatter: (v) => v.toStringAsFixed(1),
      getter: (m) => m.compBandKnees[6],
      setter: (m, v) => m.setCompBandKnee(6, v),
    ),
    ParamSpec<double>(
      id: 'comp.band7.attack', section: 'comp', key: 'band7.attack',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.001, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandAttacks[6],
      setter: (m, v) => m.setCompBandAttack(6, v),
    ),
    ParamSpec<double>(
      id: 'comp.band7.release', section: 'comp', key: 'band7.release',
      type: ParamType.float, defaultValue: 0.14,
      min: 0.02, max: 0.5, step: 0.001, unit: 's',
      formatter: (v) => '${(v * 1000).toStringAsFixed(0)} ms',
      getter: (m) => m.compBandReleases[6],
      setter: (m, v) => m.setCompBandRelease(6, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band7.enable', section: 'comp', key: 'band7.enable',
      type: ParamType.boolean, defaultValue: true,
      getter: (m) => m.compBandEnables[6],
      setter: (m, v) => m.setCompBandEnabled(6, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band7.solo', section: 'comp', key: 'band7.solo',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandSolos[6],
      setter: (m, v) => m.setCompBandSolo(6, v),
    ),
    ParamSpec<bool>(
      id: 'comp.band7.mute', section: 'comp', key: 'band7.mute',
      type: ParamType.boolean, defaultValue: false,
      getter: (m) => m.compBandMutes[6],
      setter: (m, v) => m.setCompBandMute(6, v),
    ),
  ];
  static final compFreq1 = ParamSpec<double>(
    id: 'comp.freq1', section: 'comp', key: 'freq1',
    type: ParamType.float, defaultValue: 95.0,
    min: 20.0, max: 20000.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)} kHz' : '${v.toStringAsFixed(0)} Hz',
    getter: (m) => m.compFreqs[0],
    setter: (m, v) => m.setCompFreq(0, v),
  );
  static final compFreq2 = ParamSpec<double>(
    id: 'comp.freq2', section: 'comp', key: 'freq2',
    type: ParamType.float, defaultValue: 200.0,
    min: 20.0, max: 20000.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)} kHz' : '${v.toStringAsFixed(0)} Hz',
    getter: (m) => m.compFreqs[1],
    setter: (m, v) => m.setCompFreq(1, v),
  );
  static final compFreq3 = ParamSpec<double>(
    id: 'comp.freq3', section: 'comp', key: 'freq3',
    type: ParamType.float, defaultValue: 400.0,
    min: 20.0, max: 20000.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)} kHz' : '${v.toStringAsFixed(0)} Hz',
    getter: (m) => m.compFreqs[2],
    setter: (m, v) => m.setCompFreq(2, v),
  );
  static final compFreq4 = ParamSpec<double>(
    id: 'comp.freq4', section: 'comp', key: 'freq4',
    type: ParamType.float, defaultValue: 800.0,
    min: 20.0, max: 20000.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)} kHz' : '${v.toStringAsFixed(0)} Hz',
    getter: (m) => m.compFreqs[3],
    setter: (m, v) => m.setCompFreq(3, v),
  );
  static final compFreq5 = ParamSpec<double>(
    id: 'comp.freq5', section: 'comp', key: 'freq5',
    type: ParamType.float, defaultValue: 1600.0,
    min: 20.0, max: 20000.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)} kHz' : '${v.toStringAsFixed(0)} Hz',
    getter: (m) => m.compFreqs[4],
    setter: (m, v) => m.setCompFreq(4, v),
  );
  static final compFreq6 = ParamSpec<double>(
    id: 'comp.freq6', section: 'comp', key: 'freq6',
    type: ParamType.float, defaultValue: 3400.0,
    min: 20.0, max: 20000.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)} kHz' : '${v.toStringAsFixed(0)} Hz',
    getter: (m) => m.compFreqs[5],
    setter: (m, v) => m.setCompFreq(5, v),
  );
  static final compFreq7 = ParamSpec<double>(
    id: 'comp.freq7', section: 'comp', key: 'freq7',
    type: ParamType.float, defaultValue: 7500.0,
    min: 20.0, max: 20000.0, step: 1.0, unit: 'Hz',
    formatter: (v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)} kHz' : '${v.toStringAsFixed(0)} Hz',
    getter: (m) => m.compFreqs[6],
    setter: (m, v) => m.setCompFreq(6, v),
  );
  static final compGain1 = ParamSpec<double>(
    id: 'comp.gain1', section: 'comp', key: 'gain1',
    type: ParamType.float, defaultValue: -0.35,
    min: -1.2, max: 1.2, step: 0.01,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(2),
    getter: (m) => m.compGains[0],
    setter: (m, v) => m.setCompGain(0, v),
  );
  static final compGain2 = ParamSpec<double>(
    id: 'comp.gain2', section: 'comp', key: 'gain2',
    type: ParamType.float, defaultValue: -0.35,
    min: -1.2, max: 1.2, step: 0.01,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(2),
    getter: (m) => m.compGains[1],
    setter: (m, v) => m.setCompGain(1, v),
  );
  static final compGain3 = ParamSpec<double>(
    id: 'comp.gain3', section: 'comp', key: 'gain3',
    type: ParamType.float, defaultValue: -0.35,
    min: -1.2, max: 1.2, step: 0.01,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(2),
    getter: (m) => m.compGains[2],
    setter: (m, v) => m.setCompGain(2, v),
  );
  static final compGain4 = ParamSpec<double>(
    id: 'comp.gain4', section: 'comp', key: 'gain4',
    type: ParamType.float, defaultValue: -0.35,
    min: -1.2, max: 1.2, step: 0.01,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(2),
    getter: (m) => m.compGains[3],
    setter: (m, v) => m.setCompGain(3, v),
  );
  static final compGain5 = ParamSpec<double>(
    id: 'comp.gain5', section: 'comp', key: 'gain5',
    type: ParamType.float, defaultValue: -0.35,
    min: -1.2, max: 1.2, step: 0.01,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(2),
    getter: (m) => m.compGains[4],
    setter: (m, v) => m.setCompGain(4, v),
  );
  static final compGain6 = ParamSpec<double>(
    id: 'comp.gain6', section: 'comp', key: 'gain6',
    type: ParamType.float, defaultValue: -0.35,
    min: -1.2, max: 1.2, step: 0.01,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(2),
    getter: (m) => m.compGains[5],
    setter: (m, v) => m.setCompGain(5, v),
  );
  static final compGain7 = ParamSpec<double>(
    id: 'comp.gain7', section: 'comp', key: 'gain7',
    type: ParamType.float, defaultValue: -0.35,
    min: -1.2, max: 1.2, step: 0.01,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(2),
    getter: (m) => m.compGains[6],
    setter: (m, v) => m.setCompGain(6, v),
  );
  static final compFreqs = [compFreq1, compFreq2, compFreq3, compFreq4, compFreq5, compFreq6, compFreq7];
  static final compGains = [compGain1, compGain2, compGain3, compGain4, compGain5, compGain6, compGain7];

  static List<double> normalizeCompFrequencies(List<double> values) {
    final out = List<double>.of(values);
    for (var i = 0; i < out.length; i++) {
      final value = out[i];
      out[i] = value.isNaN
          ? compFreqs[i].defaultValue
          : value.clamp(20.0, 20000.0);
    }
    for (var i = 1; i < out.length; i++) {
      if (out[i] < out[i - 1] + 1.0) out[i] = out[i - 1] + 1.0;
    }
    if (out.isNotEmpty && out.last > 20000.0) out[out.length - 1] = 20000.0;
    for (var i = out.length - 2; i >= 0; i--) {
      if (out[i] > out[i + 1] - 1.0) out[i] = out[i + 1] - 1.0;
    }
    return out;
  }
  static final compAutoGain = ParamSpec<bool>(
    id: 'comp.autogain', section: 'comp', key: 'autoGain',
    type: ParamType.boolean, defaultValue: ParamDefaults.compAutoGain,
    category: ParamCategory.outputGate,
    getter: (m) => m.compAutoGain,
    setter: (m, v) => m.setCompAutoGain(v),
  );
  static final compOutputGain = ParamSpec<double>(
    id: 'comp.outgain', section: 'comp', key: 'outputGain',
    type: ParamType.float, defaultValue: ParamDefaults.compOutputGain,
    min: -12.0, max: 6.0, step: 0.1, unit: 'dB',
    category: ParamCategory.outputGate,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.compOutputGain,
    setter: (m, v) => m.setCompOutputGain(v),
  );
  static final compEnable = ParamSpec<bool>(
    id: 'comp.enable', section: 'comp', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.compOn,
    setter: (m, v) => m.setCompEnabled(v),
  );
  static final compMode = ParamSpec<int>(
    id: 'comp.mode', section: 'comp', key: 'mode',
    type: ParamType.int32, defaultValue: ParamDefaults.compMode,
    min: 0, max: 1,
    options: ['逐声道', '性能模式 (逐对)'],
    getter: (m) => m.compMode,
    setter: (m, v) => m.setCompMode(v),
  );

  /* =========================================================================
   * 18. 任意响应均衡 (ArbMag EQ)
   * ========================================================================= */
  static final arbmagString = ParamSpec<String>(
    id: 'arbmag.string', section: 'arbmag', key: 'string',
    type: ParamType.string, defaultValue: '',
    getter: (m) => m.arbmagString,
    setter: (m, v) {
      if (v.isNotEmpty) m.setArbmagString(v);
    },
  );
  static final arbmagAutoGain = ParamSpec<bool>(
    id: 'arbmag.autogain', section: 'arbmag', key: 'autoGain',
    type: ParamType.boolean, defaultValue: false,
    category: ParamCategory.outputGate,
    getter: (m) => m.arbmagAutoGain,
    setter: (m, v) => m.setArbmagAutoGain(v),
  );
  static final arbmagOutputGain = ParamSpec<double>(
    id: 'arbmag.outgain', section: 'arbmag', key: 'outputGain',
    type: ParamType.float, defaultValue: 0.0,
    min: -12.0, max: 6.0, step: 0.1, unit: 'dB',
    category: ParamCategory.outputGate,
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.arbmagOutputGain,
    setter: (m, v) => m.setArbmagOutputGain(v),
  );
  static final arbmagEnable = ParamSpec<bool>(
    id: 'arbmag.enable', section: 'arbmag', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.arbmagOn && m.arbmagReady,
    setter: (m, v) => m.setArbmagEnabled(v),
  );

  /* =========================================================================
   * 19. 交叉反馈 (Crossfeed)
   * ========================================================================= */
  static final crossfeedFcut = ParamSpec<double>(
    id: 'crossfeed.fcut', section: 'crossfeed', key: 'fcut',
    type: ParamType.float, defaultValue: 700.0,
    min: 300.0, max: 2000.0, step: 10.0, unit: 'Hz',
    getter: (m) => m.xfeedFcut,
    setter: (m, v) => m.setCrossfeedFcut(v),
  );
  static final crossfeedFeed = ParamSpec<double>(
    id: 'crossfeed.feed', section: 'crossfeed', key: 'feed',
    type: ParamType.float, defaultValue: 4.5,
    min: 1.0, max: 15.0, step: 0.1, unit: 'dB',
    getter: (m) => m.xfeedFeed,
    setter: (m, v) => m.setCrossfeedFeed(v),
  );
  static final crossfeedMode = ParamSpec<int>(
    id: 'crossfeed.mode', section: 'crossfeed', key: 'mode',
    type: ParamType.int32, defaultValue: 0,
    min: 0, max: 3,
    order: 10,
    options: ['默认', 'Chu Moy', 'Jan Meier', '自定义'],
    getter: (m) => m.xfeedMode,
    setter: (m, v) => m.setCrossfeedMode(v),
  );
  static final crossfeedEnable = ParamSpec<bool>(
    id: 'crossfeed.enable', section: 'crossfeed', key: 'enable',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.xfeedOn,
    setter: (m, v) => m.setCrossfeedEnabled(v),
  );

  /* =========================================================================
   * 20. 动态编程脚本 (Liveprog EEL2)
   * ========================================================================= */
  static final liveprogEnabled = ParamSpec<bool>(
    id: 'liveprog.enable', section: 'liveprog', key: 'enabled',
    type: ParamType.boolean, defaultValue: false,
    order: 100,
    getter: (m) => m.lpEnabled,
    setter: (m, v) => m.setLiveprogEnabled(v),
  );
  static final liveprogCodeHash = ParamSpec<String>(
    id: 'liveprog.codeHash', section: 'liveprog', key: 'codeHash',
    type: ParamType.string, defaultValue: '',
    getter: (m) => _lpCodeHash(m.lpCode),
    setter: (m, v) => {}, // 由 apply 特殊对账消费
  );
  static final liveprogMcEnabled = ParamSpec<bool>(
    id: 'liveprogmc.enable', section: 'liveprogmc', key: 'enabled',
    type: ParamType.boolean, defaultValue: false,
    order: 102,
    getter: (m) => m.lpMcEnabled,
    setter: (m, v) => m.setLiveprogMcEnabled(v),
  );
  static final liveprogMcCodeHash = ParamSpec<String>(
    id: 'liveprogmc.codeHash', section: 'liveprogmc', key: 'codeHash',
    type: ParamType.string, defaultValue: '',
    getter: (m) => _lpCodeHash(m.lpMcCode),
    setter: (m, v) => {}, // 由 apply 特殊对账消费
  );

  /* =========================================================================
   * 21. 后级增益与主限幅器 (Post Gain & Main Limiter)
   * ========================================================================= */
  static final postGain = ParamSpec<double>(
    id: 'post.gain', section: 'post', key: 'gain',
    type: ParamType.float, defaultValue: ParamDefaults.postGain,
    min: -15.0, max: 15.0, step: 0.1, unit: 'dB',
    formatter: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
    getter: (m) => m.postGain,
    setter: (m, v) => m.setFloat('post.gain', v),
  );
  static final postLimiterEnable = ParamSpec<bool>(
    id: 'limiter.enable', section: 'post', key: 'limiterEnable',
    type: ParamType.boolean, defaultValue: true,
    order: 100,
    getter: (m) => m.limiterOn,
    setter: (m, v) => m.setInt('limiter.enable', v ? 1 : 0),
  );
  static final limiterRelease = ParamSpec<double>(
    id: 'limiter.release', section: 'post', key: 'release',
    type: ParamType.float, defaultValue: ParamDefaults.limiterRelease,
    min: 10.0, max: 500.0, step: 5.0, unit: 'ms',
    formatter: (v) => v.toStringAsFixed(0),
    getter: (m) => m.limiterReleaseMs,
    setter: (m, v) => m.setLimiterRelease(v),
  );
  static final limiterThreshold = ParamSpec<double>(
    id: 'limiter.threshold', section: 'post', key: 'threshold',
    type: ParamType.float, defaultValue: ParamDefaults.limiterThreshold,
    min: -24.0, max: 0.0, step: 0.1, unit: 'dBFS',
    formatter: (v) => v.toStringAsFixed(1),
    getter: (m) => m.limiterThreshold,
    setter: (m, v) => m.setLimiterThreshold(v),
  );
  static final limiterLink = ParamSpec<bool>(
    id: 'limiter.link', section: 'post', key: 'link',
    type: ParamType.boolean, defaultValue: true,
    getter: (m) => m.limiterLink,
    setter: (m, v) => m.setLimiterLink(v),
  );
  static final limiterLookahead = ParamSpec<bool>(
    id: 'limiter.lookahead', section: 'post', key: 'lookahead',
    type: ParamType.boolean, defaultValue: false, // B-3(A1)：对齐引擎 limiter_lookahead=0
    getter: (m) => m.limiterLookahead,
    setter: (m, v) => m.setLimiterLookahead(v),
  );

  /* =========================================================================
   * 22. 音频路由与设备配置 (Audio Routing & Endpoints)
   * ========================================================================= */
  static final routingModeCategory = ParamSpec<String>(
    id: 'routing.modeCategory', section: 'routing', key: 'modeCategory',
    type: ParamType.string, defaultValue: 'pipeline',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.modeCategory,
    setter: (m, v) => {},
  );
  static final routingAsioFlavor = ParamSpec<String>(
    id: 'routing.asioFlavor', section: 'routing', key: 'asioFlavor',
    type: ParamType.string, defaultValue: 'client',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.asioFlavor,
    setter: (m, v) => {},
  );
  static final routingAsioRenderEndpoint = ParamSpec<String>(
    id: 'routing.asioRenderEndpoint',
    section: 'routing',
    key: 'asioRenderEndpoint',
    type: ParamType.string, defaultValue: '',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.asioRenderEndpoint,
    setter: (m, v) => {},
  );
  static final routingAttachmentMode = ParamSpec<String>(
    id: 'routing.attachmentMode', section: 'routing', key: 'attachmentMode',
    type: ParamType.string, defaultValue: 'sysapo',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.attachmentMode,
    setter: (m, v) => {},
  );
  static final routingPipelineInput = ParamSpec<String>(
    id: 'routing.pipelineInput', section: 'routing', key: 'pipelineInput',
    type: ParamType.string, defaultValue: 'wasapi',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.pipelineInput,
    setter: (m, v) => {},
  );
  static final routingPipelineOutput = ParamSpec<String>(
    id: 'routing.pipelineOutput', section: 'routing', key: 'pipelineOutput',
    type: ParamType.string, defaultValue: 'wasapi',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.pipelineOutput,
    setter: (m, v) => {},
  );
  static final routingPipelineInputDevice = ParamSpec<String>(
    id: 'routing.pipelineInputDevice', section: 'routing', key: 'pipelineInputDevice',
    type: ParamType.string, defaultValue: '',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.pipelineInputDevice,
    setter: (m, v) => m.setPipelineInputDevice(v),
  );
  static final routingPipelineOutputDevice = ParamSpec<String>(
    id: 'routing.pipelineOutputDevice', section: 'routing', key: 'pipelineOutputDevice',
    type: ParamType.string, defaultValue: '',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.pipelineOutputDevice,
    setter: (m, v) => m.setPipelineOutputDevice(v),
  );
  static final routingPipelineInputEnabled = ParamSpec<bool>(
    id: 'routing.pipelineInputEnabled', section: 'routing', key: 'pipelineInputEnabled',
    type: ParamType.boolean, defaultValue: true,
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.pipelineInputEnabled,
    setter: (m, v) => m.setPipelineInputEnabled(v),
  );
  static final routingPipelineOutputEnabled = ParamSpec<bool>(
    id: 'routing.pipelineOutputEnabled', section: 'routing', key: 'pipelineOutputEnabled',
    type: ParamType.boolean, defaultValue: true,
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.pipelineOutputEnabled,
    setter: (m, v) => m.setPipelineOutputEnabled(v),
  );
  static final routingAsioDriver = ParamSpec<String>(
    id: 'routing.asioDriver', section: 'routing', key: 'asioDriver',
    type: ParamType.string, defaultValue: '',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.asioDriver,
    setter: (m, v) => m.setAsioDriver(v),
  );
  static final routingAsioBufSize = ParamSpec<int>(
    id: 'routing.asioBufSize', section: 'routing', key: 'asioBufSize',
    type: ParamType.int32, defaultValue: 0,
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.asioBufSize,
    setter: (m, v) => m.setAsioBufSize(v),
  );
  static final routingAsioOutPair = ParamSpec<int>(
    id: 'routing.asioOutPair', section: 'routing', key: 'asioOutPair',
    type: ParamType.int32, defaultValue: 0,
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.asioOutPair,
    setter: (m, v) => m.setAsioOutPair(v),
  );
  static final routingVaioOutputEndpoint = ParamSpec<String>(
    id: 'routing.vaioOutputEndpoint', section: 'routing', key: 'vaioOutputEndpoint',
    type: ParamType.string, defaultValue: '',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.vaioOutputEndpoint,
    setter: (m, v) => m.setVaioOutputEndpoint(v),
  );
  static final routingApoTargetEndpoint = ParamSpec<String>(
    id: 'routing.apoTargetEndpoint', section: 'routing', key: 'apoTargetEndpoint',
    type: ParamType.string, defaultValue: '',
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.apoTargetEndpoint,
    setter: (m, v) => m.setApoTargetEndpoint(v),
  );
  static final routingMonitorMirroring = ParamSpec<bool>(
    id: 'routing.monitorMirroring', section: 'routing', key: 'monitorMirroring',
    type: ParamType.boolean, defaultValue: true,
    flags: ParamFlags.presetSerializable | ParamFlags.sessionOnly,
    getter: (m) => m.config.monitorMirroring,
    setter: (m, v) => m.setMonitorMirroring(v),
  );

  /* ---- 可视化参数（2026-10-31）：AppModel.visualizerConfig 的预设角 ----
   * 全部为纯 Dart 侧状态（不下发引擎）；id 按契约测试要求字面量书写。 */
  static final vizStyle = ParamSpec<String>(
    id: 'visualizer.style', section: 'visualizer', key: 'style',
    type: ParamType.string, defaultValue: 'bars',
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.style.id,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(style: VisualizerStyle.fromId(v))),
  );
  static final vizColorTheme = ParamSpec<String>(
    id: 'visualizer.colorTheme', section: 'visualizer', key: 'colorTheme',
    type: ParamType.string, defaultValue: 'system',
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.colorTheme.id,
    setter: (m, v) => m.applyVisualizerEdit(m.visualizerConfig.value
        .copyWith(colorTheme: VisualizerColorTheme.fromId(v))),
  );
  static final vizSensitivity = ParamSpec<double>(
    id: 'visualizer.sensitivity', section: 'visualizer', key: 'sensitivity',
    type: ParamType.float, defaultValue: 1.0, min: 0.2, max: 3.0, step: 0.1,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.sensitivity,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(sensitivity: v)),
  );
  static final vizDecayRate = ParamSpec<double>(
    id: 'visualizer.decayRate', section: 'visualizer', key: 'decayRate',
    type: ParamType.float, defaultValue: 0.6, min: 0.1, max: 0.95,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.decayRate,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(decayRate: v)),
  );
  static final vizGravity = ParamSpec<double>(
    id: 'visualizer.gravity', section: 'visualizer', key: 'gravity',
    type: ParamType.float, defaultValue: 1.8, min: 0.5, max: 4.0,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.gravity,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(gravity: v)),
  );
  static final vizBarCount = ParamSpec<int>(
    id: 'visualizer.barCount', section: 'visualizer', key: 'barCount',
    type: ParamType.int32, defaultValue: 32, min: 32, max: 64,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.barCount,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(barCount: v)),
  );
  static final vizLineWidth = ParamSpec<double>(
    id: 'visualizer.lineWidth', section: 'visualizer', key: 'lineWidth',
    type: ParamType.float, defaultValue: 1.5, min: 0.8, max: 3.5,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.lineWidth,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(lineWidth: v)),
  );
  static final vizBloom = ParamSpec<double>(
    id: 'visualizer.bloom', section: 'visualizer', key: 'bloom',
    type: ParamType.float, defaultValue: 0.5, min: 0.0, max: 1.0,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.bloom,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(bloom: v)),
  );
  static final vizShowGrid = ParamSpec<bool>(
    id: 'visualizer.showGrid', section: 'visualizer', key: 'showGrid',
    type: ParamType.boolean, defaultValue: true,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.showGrid,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(showGrid: v)),
  );
  static final vizShowPeaks = ParamSpec<bool>(
    id: 'visualizer.showPeaks', section: 'visualizer', key: 'showPeaks',
    type: ParamType.boolean, defaultValue: true,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.showPeaks,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(showPeaks: v)),
  );
  static final vizShowDbScale = ParamSpec<bool>(
    id: 'visualizer.showDbScale', section: 'visualizer', key: 'showDbScale',
    type: ParamType.boolean, defaultValue: true,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.showDbScale,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(showDbScale: v)),
  );
  static final vizShowLyrics = ParamSpec<bool>(
    id: 'visualizer.showLyrics', section: 'visualizer', key: 'showLyrics',
    type: ParamType.boolean, defaultValue: false,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.showLyrics,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(showLyrics: v)),
  );
  static final vizShowTranslation = ParamSpec<bool>(
    id: 'visualizer.showTranslation', section: 'visualizer', key: 'showTranslation',
    type: ParamType.boolean, defaultValue: true,
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.showTranslation,
    setter: (m, v) => m.applyVisualizerEdit(
        m.visualizerConfig.value.copyWith(showTranslation: v)),
  );
  static final vizLyricsSource = ParamSpec<String>(
    id: 'visualizer.lyricsSource', section: 'visualizer', key: 'lyricsSource',
    type: ParamType.string, defaultValue: 'auto',
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.lyricsSource.id,
    setter: (m, v) => m.applyVisualizerEdit(m.visualizerConfig.value
        .copyWith(lyricsSource: LyricsSource.fromId(v))),
  );
  static final vizMilkdropPresetPath = ParamSpec<String>(
    id: 'visualizer.milkdropPresetPath', section: 'visualizer', key: 'milkdropPresetPath',
    type: ParamType.string, defaultValue: '',
    category: ParamCategory.hidden,
    getter: (m) => m.visualizerConfig.value.milkdropPresetPath ?? '',
    setter: (m, v) => m.applyVisualizerEdit(v.isEmpty
        ? m.visualizerConfig.value.copyWith(clearMilkdropPresetPath: true)
        : m.visualizerConfig.value.copyWith(milkdropPresetPath: v)),
  );

  /* =========================================================================
   * 全量处理节登记表 (Ordered Sections)
   * ========================================================================= */
  static final List<ParamSection> sections = [
    // 0. 输入
    ParamSection(
      name: 'input',
      specs: [inputGain, inputBalanceL, inputBalanceR, ...inputBalanceCh],
    ),
    // 1. 低音
    ParamSection(
      name: 'bass',
      specs: [
        bassIntensity, bassMode, bassCutoff, bassHarmonics, bassHarmonicBlend,
        bassSubFloor, bassGain, bassAutoGain, bassOutputGain, bassEnable,
      ],
    ),
    // 2. 混响
    ParamSection(
      name: 'reverb',
      specs: [
        reverbPreset, reverbDecay, reverbDamp, reverbWet, reverbDry,
        reverbRoomSize, reverbStereoWidth, reverbPredelay, reverbLfe,
        reverbAutoGain, reverbOutputGain, reverbEnable,
      ],
      postApply: (m, rev, fullRewrite) {
        // WP1 迁移（工程文档 §4.2）：
        //   旧 `enable=1 && preset=-1` → 自定义态 -2（旧双开关的“自定义开着”）；
        //   新 preset>=0 → 预设；preset=-2 → 自定义；
        //   preset=-1 且未开 → 只更新自定义参数，不改变开关。
        final pr = (rev['preset'] as num?)?.toInt();
        final legacyOn = rev['enable'] == true;
        final hasCustom = rev.containsKey('decay') ||
            rev.containsKey('damp') ||
            rev.containsKey('wet') ||
            rev.containsKey('dry') ||
            rev.containsKey('roomSize') ||
            rev.containsKey('stereoWidth');
        double? d(String k) => (rev[k] as num?)?.toDouble();
        if (pr != null && pr >= 0) {
          m.selectReverbPreset(pr);
        } else if (pr == -2 || (pr == -1 && legacyOn)) {
          m.applyReverbCustomParams(
            decay: d('decay'),
            damp: d('damp'),
            wet: d('wet'),
            dry: d('dry'),
            roomSize: d('roomSize'),
            width: d('stereoWidth'),
            activate: true,
          );
        } else if (hasCustom) {
          m.applyReverbCustomParams(
            decay: d('decay'),
            damp: d('damp'),
            wet: d('wet'),
            dry: d('dry'),
            roomSize: d('roomSize'),
            width: d('stereoWidth'),
            activate: false,
          );
        }
      },
    ),
    // 3. 电子管
    ParamSection(
      name: 'tube',
      specs: [
        tubeGain, tubeStyle, tubeCompensation, tubeMix,
        tubeAutoGain, tubeOutputGain, tubeOversample, tubeEnable,
        tubeChannels,
      ],
    ),
    // 4. 均衡器
    ParamSection(
      name: 'eq',
      specs: [
        eqBandsCount, eqQ, eqFilter, eqInterp, eqPresetName, eqBypass,
        eqAutoGain, eqOutputGain, eqEnable, eqChannels,
      ],
      customSnapshot: (m, map) {
        map['frequencies'] = List<double>.of(m.eqFrequencies);
        map['gains'] = List<double>.of(m.eqGains);
        map['qs'] = List<double>.of(m.eqQs);
      },
      postApply: (m, eq, fullRewrite) {
        final presetFreqs = (eq['frequencies'] as List?)
            ?.map((e) => (e as num).toDouble())
            .toList();
        if (eq['qs'] is List) {
          final qs = (eq['qs'] as List).map((e) => (e as num).toDouble()).toList();
          m.applyEqQs(presetFreqs, qs);
          // 标量 q 与列表同步（APP-26 回滚需要）：只有标量的旧预设走
          // fillEqQ 会改写 eqQ，随后失败的回滚若只恢复列表，标量就留在
          // 坏预设的值上。快照同时携带 q 与 qs，此处对齐到携带值。
          final scalarQ = eq['q'];
          if (scalarQ is num) {
            m.eqQ = scalarQ.toDouble().clamp(0.3, 10.0);
          }
        } else if (eq['q'] != null) {
          m.fillEqQ((eq['q'] as num).toDouble());
        }
        if (eq['gains'] is List) {
          final list = (eq['gains'] as List).map((e) => (e as num).toDouble()).toList();
          final freqs = (eq['frequencies'] as List?)
              ?.map((e) => (e as num).toDouble()).toList();
          if (freqs != null && freqs.length == list.length && freqs.isNotEmpty) {
            m.applyEqCurve(freqs, list);
          } else {
            m.applyEqGains(list);
          }
        }
      },
    ),
    // 5. 立体声
    ParamSection(
      name: 'stereo',
      specs: [stereoMix, stereoBandUsed, stereoOn, ...stereoBands],
      customApplyOnly: true,
      customSnapshot: (m, map) {
        map['bands'] = List<double>.of(m.stereoBands);
      },
      postApply: (m, st, fullRewrite) {
        final mixVal = (st['mix'] as num?)?.toDouble();
        if (st['on'] != null) {
          m.stereoOn = st['on'] as bool;
        } else if (mixVal != null) {
          m.stereoOn = mixVal > 0.0;
        }
        if (st['bands'] is List) {
          final bands = (st['bands'] as List).map((e) => (e as num).toDouble()).toList();
          for (var i = 0; i < bands.length && i < 5; i++) {
            m.stereoBands[i] = bands[i].clamp(0.0, 1.0);
          }
        }
        if (st['mix'] != null) {
          m.setStereoMix((st['mix'] as num).toDouble());
        } else if (st['bands'] is List) {
          for (var i = 0; i < 5; i++) {
            m.setStereoBand(i, m.stereoBands[i]);
          }
        }
        if (st['bandUsed'] != null) {
          m.stereoBandUsed = st['bandUsed'] as bool;
        }
      },
    ),
    // 6. 搁架
    ParamSection(
      name: 'shelf',
      specs: [shelfFreq, shelfGain, shelfEnable, shelfChannels],
    ),
    // 7. 低频单声道
    ParamSection(
      name: 'bassmono',
      specs: [bassmonoFreq, bassmonoEnable, bassmonoPairs, bassmonoMerge],
    ),
    // 8. Haas
    ParamSection(
      name: 'haas',
      specs: [haasDelay, haasMix, haasSide, haasEnable],
    ),
    // 9. 激励器
    ParamSection(
      name: 'exciter',
      specs: [exciterAmount, exciterHifreq, exciterEven, exciterOversample,
        exciterEnable, exciterChannels],
    ),
    // 9B. 空间音效
    ParamSection(
      name: 'spatial',
      specs: [
        spatialStyle, spatialRoom, spatialWidth, spatialCenter,
        spatialOutGain, spatialAutoGain, spatialMix, spatialElevation,
        spatialBinaural, spatialOutput,
        spatialHeadAzim, spatialHeadTrack,
        spatialHeadPitch, spatialHeadRoll, spatialDistance,
        spatialLateSend, spatialHrtf, channelsLayout,
        spatialMotion, spatialMotionSpeed, spatialEnable,
      ],
    ),
    // 10. 噪声门
    ParamSection(
      name: 'gate',
      specs: [
        gateThreshold, gateAttack, gateRelease,
        gateHysteresis, gateRange, gateHoldMs,
        gateAutoGain, gateEnable, gateChannels,
      ],
    ),
    // 11. 齿音消除
    ParamSection(
      name: 'deesser',
      specs: [
        deesserFreq, deesserThreshold, deesserAmount,
        deesserEnable, deesserChannels,
      ],
    ),
    // 12. 动态均衡
    ParamSection(
      name: 'dyneq',
      specs: [
        dyneqAttack, dyneqRelease,
        dyneqB1Attack, dyneqB1Release,
        dyneqB2Attack, dyneqB2Release,
        dyneqB3Attack, dyneqB3Release,
        dyneqLowEnable, dyneqLowFreq, dyneqLowQ, dyneqLowGain, dyneqLowRange, dyneqLowThreshold,
        dyneqMidEnable, dyneqMidFreq, dyneqMidQ, dyneqMidGain, dyneqMidRange, dyneqMidThreshold,
        dyneqHighEnable, dyneqHighFreq, dyneqHighQ, dyneqHighGain, dyneqHighRange, dyneqHighThreshold,
        dyneqEnable, dyneqChannels,
      ],
    ),
    // 13. 响度补偿
    ParamSection(
      name: 'loudness',
      specs: [loudnessAmount, loudnessEnable, loudnessChannels],
    ),
    // 14. 独立滤波
    ParamSection(
      name: 'filter',
      specs: [filterType, filterFreq, filterQ, filterEnable, filterChannels],
    ),
    // 15. 卷积器
    ParamSection(
      name: 'convolver',
      specs: [convMix, convEnable],
    ),
    // 16. DDC
    ParamSection(
      name: 'ddc',
      specs: [ddcEnable],
    ),
    // 17. 压缩器
    ParamSection(
      name: 'comp',
      specs: [
        compThreshold, compRatio, compKnee, compMix, compAttack, compRelease,
        compScHpf,
        compMbEnable, ...compBandSpecs,
        compGranularity, compTfresolution,
        compAutoGain, compOutputGain, compMode, compEnable, compChannels,
        ...compFreqs, ...compGains, // B2：14 动态段注册进预设系统（真实驱动引擎）
      ],
    ),
    // 18. ArbMag
    ParamSection(
      name: 'arbmag',
      specs: [arbmagString, arbmagAutoGain, arbmagOutputGain, arbmagEnable,
        arbmagChannels],
    ),
    // 19. 交叉反馈
    ParamSection(
      name: 'crossfeed',
      specs: [crossfeedFcut, crossfeedFeed, crossfeedMode, crossfeedEnable],
    ),
    // 20. 脚本
    ParamSection(
      name: 'liveprog',
      specs: [liveprogEnabled, liveprogCodeHash],
      customApplyOnly: true,
      customSnapshot: (m, map) {
        map['params'] = List<double>.of(m.lpParams);
      },
      postApply: (m, lp, fullRewrite) {
        if (lp.isNotEmpty) {
          if (lp['params'] is List) {
            final saved = (lp['params'] as List).map((e) => (e as num).toDouble()).toList();
            for (var i = 0; i < saved.length && i < 8; i++) {
              m.lpParams[i] = saved[i];
            }
          }
          if (lp['enabled'] != null) m.lpEnabled = lp['enabled'] as bool;
          final savedHash = lp['codeHash'] as String?;
          m.lpPresetCodeMismatch = savedHash != null &&
              savedHash.isNotEmpty &&
              savedHash != _lpCodeHash(m.lpCode);
          m.setLiveprogEnabled(m.lpEnabled);
          for (var i = 0; i < 8; i++) {
            m.setLiveprogParam(i, m.lpParams[i]);
          }
        }
      },
    ),
    // 20b. 多声道脚本（方案 B；与 liveprog 同构的特殊对账节）
    ParamSection(
      name: 'liveprogmc',
      specs: [liveprogMcEnabled, liveprogMcCodeHash],
      customApplyOnly: true,
      customSnapshot: (m, map) {
        map['params'] = List<double>.of(m.lpMcParams);
      },
      postApply: (m, lp, fullRewrite) {
        if (lp.isNotEmpty) {
          if (lp['params'] is List) {
            final saved = (lp['params'] as List).map((e) => (e as num).toDouble()).toList();
            for (var i = 0; i < saved.length && i < 8; i++) {
              m.lpMcParams[i] = saved[i];
            }
          }
          if (lp['enabled'] != null) m.lpMcEnabled = lp['enabled'] as bool;
          final savedHash = lp['codeHash'] as String?;
          m.lpMcPresetCodeMismatch = savedHash != null &&
              savedHash.isNotEmpty &&
              savedHash != _lpCodeHash(m.lpMcCode);
          m.setLiveprogMcEnabled(m.lpMcEnabled);
          for (var i = 0; i < 8; i++) {
            m.setLiveprogMcParam(i, m.lpMcParams[i]);
          }
        }
      },
    ),
    // 21. 后级
    ParamSection(
      name: 'post',
      specs: [
        postGain, postLimiterEnable,
        limiterRelease, limiterThreshold, limiterLink, limiterLookahead,
        limiterChannels,
      ],
      customSnapshot: (m, map) {
        final trims = <double>[];
        for (var c = 0; c < 8; c++) {
          trims.add(m.mirrorFloat('post.gain.c$c', 0.0));
        }
        map['channelTrims'] = trims;
      },
      postApply: (m, post, fullRewrite) {
        if (post['channelTrims'] is List) {
          final list = post['channelTrims'] as List;
          for (var c = 0; c < 8 && c < list.length; c++) {
            final v = (list[c] as num).toDouble();
            m.setFloat('post.gain.c$c', v);
          }
        }
      },
    ),
    // 22. 可视化（2026-10-31）：风格/配色/动态参数/歌词源全部纳入预设与
    // 指纹。纯 Dart 侧参数（不下发引擎，故 realtimeSafe 位无意义，保持默认）。
    ParamSection(
      name: 'visualizer',
      specs: [
        vizStyle, vizColorTheme, vizSensitivity, vizDecayRate, vizGravity,
        vizBarCount, vizLineWidth, vizBloom, vizShowGrid, vizShowPeaks,
        vizShowDbScale, vizShowLyrics, vizShowTranslation, vizLyricsSource,
        vizMilkdropPresetPath,
      ],
    ),
    // 23. 路由
    ParamSection(
      name: 'routing',
      specs: [
        routingModeCategory, routingAttachmentMode, routingPipelineInput,
        routingPipelineOutput, routingAsioFlavor, routingAsioRenderEndpoint, routingPipelineInputDevice, routingPipelineOutputDevice,
        routingPipelineInputEnabled, routingPipelineOutputEnabled,
        routingAsioDriver, routingAsioBufSize, routingAsioOutPair,
        routingVaioOutputEndpoint, routingApoTargetEndpoint, routingMonitorMirroring,
      ],
      customApplyOnly: true,
      // RV22-APP-09：回滚镜像含钩子消费的全部键。当前 routing 全节
      // sessionOnly，PresetLibrary.apply 整节跳过、钩子不可达，snapshot
      // 也不采集本节；此镜像为钩子一旦可达时的回滚准备。异步管线
      // 重建本身不可撤销，属尽力回滚残余。
      customSnapshot: (m, map) {
        map['pipelineInputEnabled'] = m.config.pipelineInputEnabled;
        map['pipelineOutputEnabled'] = m.config.pipelineOutputEnabled;
        map['monitorMirroring'] = m.config.monitorMirroring;
        map['pipelineInputDevice'] = m.config.pipelineInputDevice;
        map['pipelineOutputDevice'] = m.config.pipelineOutputDevice;
        map['vaioOutputEndpoint'] = m.config.vaioOutputEndpoint;
        map['apoTargetEndpoint'] = m.config.apoTargetEndpoint;
        map['asioDriver'] = m.config.asioDriver;
        map['asioBufSize'] = m.config.asioBufSize;
        map['asioOutPair'] = m.config.asioOutPair;
      },
      postApply: (m, routing, fullRewrite) {
        if (routing.isEmpty) return;
        if (routing['pipelineInputEnabled'] is bool) {
          m.setPipelineInputEnabled(routing['pipelineInputEnabled'] as bool);
        }
        if (routing['pipelineOutputEnabled'] is bool) {
          m.setPipelineOutputEnabled(routing['pipelineOutputEnabled'] as bool);
        }
        if (routing['monitorMirroring'] is bool) {
          m.setMonitorMirroring(routing['monitorMirroring'] as bool);
        }
        if (routing['pipelineInputDevice'] is String) {
          final dev = routing['pipelineInputDevice'] as String;
          final exists = dev.isNotEmpty &&
              m.wasapiDevices.any((d) => !d.isRender && (d.id == dev || d.name == dev));
          m.setPipelineInputDevice(exists ? dev : '');
        }
        if (routing['pipelineOutputDevice'] is String) {
          final dev = routing['pipelineOutputDevice'] as String;
          final exists = dev.isNotEmpty &&
              m.wasapiDevices.any((d) => d.isRender && (d.id == dev || d.name == dev));
          m.setPipelineOutputDevice(exists ? dev : '');
        }
        if (routing['vaioOutputEndpoint'] is String) {
          final ep = routing['vaioOutputEndpoint'] as String;
          final exists = ep.isNotEmpty &&
              m.vaioPhysicalEndpoints.any((d) => d.name == ep || d.id == ep);
          m.setVaioOutputEndpoint(exists ? ep : '');
        }
        if (routing['apoTargetEndpoint'] is String) {
          final ep = routing['apoTargetEndpoint'] as String;
          final exists = ep.isNotEmpty &&
              (m.vaioPhysicalEndpoints.any((d) => d.name == ep || d.id == ep) ||
                  m.wasapiDevices.any((d) => d.id == ep || d.name == ep));
          m.setApoTargetEndpoint(exists ? ep : '');
        }
        if (routing['asioDriver'] is String) {
          final drv = routing['asioDriver'] as String;
          final names = [for (final d in m.asioDrivers) d['name'] ?? ''];
          final exists = drv.isNotEmpty && names.contains(drv);
          m.setAsioDriver(exists ? drv : (names.isNotEmpty ? names.first : ''));
        }
        if (routing['asioBufSize'] is num) {
          m.setAsioBufSize((routing['asioBufSize'] as num).toInt());
        }
        if (routing['asioOutPair'] is num) {
          m.setAsioOutPair((routing['asioOutPair'] as num).toInt());
        }
      },
    ),
  ];

  // ---- B-3（未决清单 B1）：11 个 *.channels 声道掩码注册 int spec ----
  // 引擎默认：dyneq/exciter 为 0xF7（默认排除 LFE），其余 0xFF；
  // getter 走 mirrorInt（引擎为唯一真相，所有写路径经 setInt 同步镜像）。
  // 注意：id 必须字面量书写（契约测试静态解析），不得经工厂插值。
  static final arbmagChannels = ParamSpec<int>(
    id: 'arbmag.channels', section: 'arbmag', key: 'channels',
    type: ParamType.int32, defaultValue: 0xFF, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('arbmag.channels', 0xFF),
    setter: (m, v) => m.setInt('arbmag.channels', v),
  );
  static final compChannels = ParamSpec<int>(
    id: 'comp.channels', section: 'comp', key: 'channels',
    type: ParamType.int32, defaultValue: 0xFF, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('comp.channels', 0xFF),
    setter: (m, v) => m.setInt('comp.channels', v),
  );
  static final dyneqChannels = ParamSpec<int>(
    id: 'dyneq.channels', section: 'dyneq', key: 'channels',
    type: ParamType.int32, defaultValue: 0xF7, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('dyneq.channels', 0xF7),
    setter: (m, v) => m.setInt('dyneq.channels', v),
  );
  static final eqChannels = ParamSpec<int>(
    id: 'eq.channels', section: 'eq', key: 'channels',
    type: ParamType.int32, defaultValue: 0xFF, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('eq.channels', 0xFF),
    setter: (m, v) => m.setInt('eq.channels', v),
  );
  static final exciterChannels = ParamSpec<int>(
    id: 'exciter.channels', section: 'exciter', key: 'channels',
    type: ParamType.int32, defaultValue: 0xF7, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('exciter.channels', 0xF7),
    setter: (m, v) => m.setInt('exciter.channels', v),
  );
  static final filterChannels = ParamSpec<int>(
    id: 'filter.channels', section: 'filter', key: 'channels',
    type: ParamType.int32, defaultValue: 0xFF, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('filter.channels', 0xFF),
    setter: (m, v) => m.setInt('filter.channels', v),
  );
  static final gateChannels = ParamSpec<int>(
    id: 'gate.channels', section: 'gate', key: 'channels',
    type: ParamType.int32, defaultValue: 0xFF, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('gate.channels', 0xFF),
    setter: (m, v) => m.setInt('gate.channels', v),
  );
  static final limiterChannels = ParamSpec<int>(
    id: 'limiter.channels', section: 'post', key: 'channels',
    type: ParamType.int32, defaultValue: 0xFF, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('limiter.channels', 0xFF),
    setter: (m, v) => m.setInt('limiter.channels', v),
  );
  static final loudnessChannels = ParamSpec<int>(
    id: 'loudness.channels', section: 'loudness', key: 'channels',
    type: ParamType.int32, defaultValue: 0xFF, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('loudness.channels', 0xFF),
    setter: (m, v) => m.setInt('loudness.channels', v),
  );
  static final shelfChannels = ParamSpec<int>(
    id: 'shelf.channels', section: 'shelf', key: 'channels',
    type: ParamType.int32, defaultValue: 0xFF, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('shelf.channels', 0xFF),
    setter: (m, v) => m.setInt('shelf.channels', v),
  );
  static final tubeChannels = ParamSpec<int>(
    id: 'tube.channels', section: 'tube', key: 'channels',
    type: ParamType.int32, defaultValue: 0xFF, min: 0, max: 255,
    category: ParamCategory.hidden,
    getter: (m) => m.mirrorInt('tube.channels', 0xFF),
    setter: (m, v) => m.setInt('tube.channels', v),
  );

  static final Map<String, ParamSection> bySection = {
    for (final s in sections) s.name: s,
  };

  static final List<ParamSpec> allParams = [
    for (final s in sections) ...s.specs,
  ];

  static final Map<String, ParamSpec> byId = {
    for (final p in allParams) p.id: p,
  };

  /// 辅助计算脚本代码 FNV-1a 哈希
  static String _lpCodeHash(String? code) {
    if (code == null || code.isEmpty) return '';
    var h = 0x811C9DC5;
    for (var i = 0; i < code.length; i++) {
      h ^= code.codeUnitAt(i);
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }
}
