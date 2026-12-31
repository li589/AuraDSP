// 可视化反馈统一层（VizHub）。
//
// 背景：引擎侧的可视化反馈曾有四套生产者（进程内泵 / ASIO 桥 / APO 宿主 /
// VB 桥），每套各自拼一份 Map，字段名与补零口径互不相通；UI 侧又有十余个
// 组件直接从 AppModel 上散落的 ValueNotifier 取数。加一个后端要改四处拼装，
// 字段口径漂移只能靠人肉比对（VB "只有 FL/FR 有电平" 就是这类漂移的产物）。
//
// 本文件是该数据面的唯一契约：
//   · VizFrame —— 不可变快照，唯一一份字段定义；
//   · VizWire  —— 唯一解码点，把各后端线上格式归一化成 VizFrame；
//   · VizHub   —— 唯一发布点，持有全部 viz ValueNotifier；
//   · VizChannelView —— 唯一声道视图，count/labels/levels 一处裁决。
//
// 约束：除本文件外，任何地方都不得直接构造 viz 数据面形状。新增后端只需要
// 在 [VizWire.decode] 增加一种入参形态，并在桥/isolate 侧产出同构字段。

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../auradsp_ffi.dart' show kEngineStageCount, kVizChannelMax, kVizStageTelemetry;

/// 频带数量（与引擎 `kBandEdges` / `ADSR_VISUALIZER_BANDS` 一致）。
const int kVizBands = 32;

/// 无信号电平地板（dBFS）。与引擎 `emit_viz` 的 -120 出口一致。
const double kVizFloorDb = -120.0;

/// 单帧可视化快照。所有字段在构造后不可变。
@immutable
class VizFrame {
  const VizFrame({
    required this.spectrum,
    required this.eqInSpectrum,
    required this.levelL,
    required this.levelR,
    required this.stageL,
    required this.stageR,
    this.hasGr = false,
    required this.inputInL,
    required this.inputInR,
    required this.inputOutL,
    required this.inputOutR,
    required this.channelCount,
    required this.channelLevels,
    required this.stageChLevels,
    this.backend = 'local',
    this.seq = 0,
    this.timestampMs = 0.0,
  });

  /// 整链输出频谱（32 带，归一化 0..1）。
  final List<double> spectrum;

  /// vendor 链入口（= EQ 输入）频谱，口径同上。
  final List<double> eqInSpectrum;

  /// 整链输出峰值电平（dBFS）。
  final double levelL;
  final double levelR;

  /// 32 个 stage 的双声道电平（dBFS，索引 24..29 为 GR）。
  final List<double> stageL;
  final List<double> stageR;

  /// 该帧是否带完整 GR 槽位（stageL 长度 >= 30）。为 false 时发布器
  /// 不得把补齐出来的 -120 地板当成 GR（那会被读成"压了 120 dB"）。
  final bool hasGr;

  /// 链首输入级的本级输入/输出电平（dBFS，L/R 单值）。
  final double inputInL;
  final double inputInR;
  final double inputOutL;
  final double inputOutR;

  /// 本帧有效声道数（0 = 无帧/未知）。
  final int channelCount;

  /// 定长 [kVizChannelMax] 的逐声道输出电平（dBFS）。
  final List<double> channelLevels;

  /// 扁平 [stage * kVizChannelMax + ch]，stage 0..[kVizStageTelemetry]-1。
  final List<double> stageChLevels;

  /// 生产者标签：local / vaio / vb / asio / sysapo。
  final String backend;

  /// 引擎侧帧序号与时间戳（诊断用）。
  final int seq;
  final double timestampMs;

  /// 该帧是否"全静默"（L/R 均低于 -89 dBFS 且频谱近零）。
  ///
  /// 看门狗用它判断"有帧但无声"，与"断流无帧"分开计量。
  bool get silent =>
      levelL <= -89.0 &&
      levelR <= -89.0 &&
      spectrum.every((v) => v <= 0.001);
}

/// 线上格式 → [VizFrame] 的唯一解码器。
///
/// 四套后端最终都发送同构 Map（isolate/bridge/APO 的定长数组由调用方先转成
/// Map），因此这里只认键、不认后端。缺列补地板值、短列补零、非数值丢弃。
abstract final class VizWire {
  /// 解码一帧。`raw` 必须至少含 `spectrum` 与 `l`/`r`，否则返回 null
  /// （调用方据此丢弃该帧，不得用空帧污染显示面）。
  static VizFrame? decode(Map<dynamic, dynamic> raw) {
    final spectrum = _bands(raw['spectrum']);
    if (spectrum == null) return null;
    final l = _num(raw['l']);
    final r = _num(raw['r']);
    if (l == null || r == null) return null;
    final rawStageL = raw['stageL'];
    final chCount = _int(raw['chCount']) ?? 0;

    return VizFrame(
      spectrum: spectrum,
      eqInSpectrum: _bands(raw['eqIn']) ?? _zeroBands(),
      levelL: l,
      levelR: r,
      stageL: _stages(rawStageL),
      stageR: _stages(raw['stageR']),
      hasGr: rawStageL is List && rawStageL.length >= 30,
      inputInL: _num(raw['inputInL']) ?? kVizFloorDb,
      inputInR: _num(raw['inputInR']) ?? kVizFloorDb,
      inputOutL: _num(raw['inputOutL']) ?? kVizFloorDb,
      inputOutR: _num(raw['inputOutR']) ?? kVizFloorDb,
      channelCount: chCount,
      channelLevels: _channels(raw['chLevels']),
      stageChLevels: _stageGrid(raw['stageCh'], chCount),
      // APP1-136：生产者标签只认字符串。此前 `as String?` 遇到非字符串
      // 整帧抛 TypeError，一帧畸形数据把这一拍的全部计量一起丢掉；
      // 类型不对按「没说」处理，回落 local。
      backend: raw['backend'] is String ? raw['backend'] as String : 'local',
      seq: _int(raw['seq']) ?? 0,
      timestampMs: _num(raw['ts']) ?? 0.0,
    );
  }

  /// 32 带频谱；长度不足补 0，超长截断。非 List 返回 null。
  static List<double>? _bands(Object? value) {
    if (value is! List) return null;
    final out = List<double>.filled(kVizBands, 0.0);
    for (var i = 0; i < kVizBands && i < value.length; ++i) {
      final v = _num(value[i]);
      if (v == null) continue;
      out[i] = v.isFinite ? v.clamp(0.0, 1.0) : 0.0;
    }
    return out;
  }

  static List<double> _zeroBands() => List<double>.filled(kVizBands, 0.0);

  /// stage 电平：补齐到 [kEngineStageCount]，缺列取地板值。
  static List<double> _stages(Object? value) {
    final out = List<double>.filled(kEngineStageCount, kVizFloorDb);
    if (value is! List) return out;
    for (var i = 0; i < kEngineStageCount && i < value.length; ++i) {
      final v = _num(value[i]);
      if (v != null && v.isFinite) out[i] = v;
    }
    return out;
  }

  /// 逐声道电平：定长 [kVizChannelMax]，缺列地板值。
  static List<double> _channels(Object? value) {
    final out = List<double>.filled(kVizChannelMax, kVizFloorDb);
    if (value is! List) return out;
    for (var i = 0; i < kVizChannelMax && i < value.length; ++i) {
      final v = _num(value[i]);
      if (v != null && v.isFinite) out[i] = v;
    }
    return out;
  }

  /// stage × 声道遥测网格：线上是 stage-major（21×chCount），此处规范成
  /// 定长 21×8，缺列保持地板值。旧后端（无 stageCh）整块地板值。
  static List<double> _stageGrid(Object? value, int chCount) {
    final out = List<double>.filled(kVizStageTelemetry * kVizChannelMax, kVizFloorDb);
    if (value is! List || chCount <= 0) return out;
    final n = chCount > kVizChannelMax ? kVizChannelMax : chCount;
    if (value.length < kVizStageTelemetry * n) return out;
    for (var s = 0; s < kVizStageTelemetry; ++s) {
      for (var c = 0; c < n; ++c) {
        final v = _num(value[s * n + c]);
        if (v != null && v.isFinite) out[s * kVizChannelMax + c] = v;
      }
    }
    return out;
  }

  static double? _num(Object? value) =>
      value is num ? value.toDouble() : null;

  static int? _int(Object? value) => value is num ? value.toInt() : null;

  // ---- Root 经典模式反向上行（2026-12-04） ----
  //
  // Root 模式 DSP 跑在效果 HAL 进程，App 本地 isolate 没有音频；频谱/电平
  // 由 HAL 的 `viz.frame` 参数回读（engine/auradsp_engine.h 的
  // auradsp_viz_frame，1600B；此处按 64 位宿主布局逐字段解析）。
  // 解析结果与 isolate 的 viz 事件同构，走同一条 [_onMessage] 采纳路径，
  // 显示/看门狗/声道宽逻辑零分叉。

  /// Root 反向上行帧的最小字节数（1596 = 1600 - 尾填充）。
  static const int rootFrameMinBytes = 1596;

  static const int _rfSpectrum = 16; // 32 × f32
  static const int _rfEqIn = 144; // 32 × f32
  static const int _rfLevelL = 272;
  static const int _rfLevelR = 276;
  static const int _rfStageL = 280; // 32 × f32
  static const int _rfStageR = 408; // 32 × f32
  static const int _rfChannelCount = 536; // u32
  static const int _rfChannelLevels = 540; // 8 × f32
  static const int _rfStageCh = 572; // [32][8] × f32（stage-major）

  /// `auradsp_viz_frame` 原始字节 → viz 事件同构 Map（不含 evt/generation，
  /// 由调用方补齐）。长度不足或字段非法返回 null。
  static Map<String, dynamic>? rootFrameToWire(Uint8List bytes) {
    if (bytes.length < rootFrameMinBytes) return null;
    final bd = ByteData.sublistView(bytes);
    double f(int off) => bd.getFloat32(off, Endian.little);
    final spectrum = <double>[for (var i = 0; i < kVizBands; i++) f(_rfSpectrum + i * 4)];
    final eqIn = <double>[for (var i = 0; i < kVizBands; i++) f(_rfEqIn + i * 4)];
    final stageL = <double>[
      for (var i = 0; i < kEngineStageCount; i++) f(_rfStageL + i * 4)
    ];
    final stageR = <double>[
      for (var i = 0; i < kEngineStageCount; i++) f(_rfStageR + i * 4)
    ];
    final chCount = bd.getUint32(_rfChannelCount, Endian.little).clamp(0, kVizChannelMax);
    final chLevels = <double>[
      for (var i = 0; i < chCount; i++) f(_rfChannelLevels + i * 4)
    ];
    final stageCh = <double>[];
    for (var s = 0; s < kVizStageTelemetry; s++) {
      for (var c = 0; c < chCount; c++) {
        stageCh.add(f(_rfStageCh + (s * kVizChannelMax + c) * 4));
      }
    }
    return <String, dynamic>{
      'spectrum': spectrum,
      'eqIn': eqIn,
      'l': f(_rfLevelL),
      'r': f(_rfLevelR),
      'stageL': stageL,
      'stageR': stageR,
      'inputInL': stageL[12],
      'inputInR': stageR[12],
      'inputOutL': stageL[13],
      'inputOutR': stageR[13],
      'chCount': chCount,
      'chLevels': chLevels,
      'stageCh': stageCh,
      'ts': bd.getFloat64(8, Endian.little),
      // R5（2026-12-06 审查）：帧序号（auradsp_viz_frame.seq，offset 0，u64）。
      // HAL 在旁通/重建失败时回 mIdleViz（seq=0），调用方按本字段去重即可
      // 避免旧帧在会话边沿清屏后被轮询重新发布。
      'seq': bd.getUint64(0, Endian.little),
    };
  }
}

/// 声道视图：主页/效果器卡的声道条只从这里取 count/labels/levels。
///
/// 4ch 是 Quad 4.0（FL FR BL BR），6/8ch 才是 FL FR C LFE SL SR [BL BR]。
/// 这条映射此前散落在 `home_page._labelsFor`，各卡各写一份，4ch 被标成
/// C/LFE 的历史错位就是这么来的。
@immutable
class VizChannelView {
  const VizChannelView({
    required this.count,
    required this.levels,
    required this.labels,
    this.merged = false,
  });

  /// 有效声道数（0 = 无帧，调用方回退 L/R 两柱）。
  final int count;

  /// 定长 [kVizChannelMax] 电平（dBFS），索引与 [labels] 对齐。
  final List<double> levels;

  /// 与 [levels] 同序的声道名。
  final List<String> labels;

  /// 是否跨总线合并（VB 多总线）。true 时这组柱描述"系统全声道"，
  /// 而不是某一条总线的声道。
  final bool merged;

  bool get isMultichannel => count > 2;

  /// 由一帧构造视图。[overrideCount] 供 AppModel 的显示合成
  /// （配置宽 vs 流真值）覆盖帧内声道数；显示宽与帧内引擎宽不同时
  /// 按扬声器身份重映射电平，避免把 8 宽引擎的 C/LFE 当成 4.0 的
  /// BL/BR（第 8 轮 W-05）。
  static VizChannelView fromFrame(
    VizFrame? frame, {
    int? overrideCount,
    bool merged = false,
  }) {
    final count = overrideCount ?? frame?.channelCount ?? 0;
    final n = count.clamp(0, kVizChannelMax);
    final levels = frame == null
        ? List<double>.filled(kVizChannelMax, kVizFloorDb)
        : remapChannelLevels(
            frame.channelLevels,
            frame.channelCount,
            n,
          );
    return VizChannelView(
      count: n,
      levels: levels,
      labels: labelsFor(n),
      merged: merged,
    );
  }

  /// 逐声道电平按布局重映射（帧内引擎宽 [fromCh] → 显示宽 [toCh]）。
  ///
  /// 引擎/流序：2=FL FR；4=FL FR BL BR；6=FL FR C LFE SL SR；
  /// 8=FL FR C LFE SL SR BL BR。目标缺失某扬声器时按最近角色回退
  /// （4.0 的 BL/BR 在 6 宽源里取 SL/SR；6/8 宽的 SL/SR 在 4 宽源里
  /// 取 BL/BR），其余保持地板值。源宽非法或与目标同宽时原样返回。
  static List<double> remapChannelLevels(
    List<double> source,
    int fromCh,
    int toCh,
  ) {
    final src = List<double>.filled(kVizChannelMax, kVizFloorDb);
    for (var i = 0; i < kVizChannelMax && i < source.length; ++i) {
      final v = source[i];
      src[i] = v.isFinite ? v : kVizFloorDb;
    }
    if (fromCh < 2 || fromCh > kVizChannelMax ||
        toCh < 2 || toCh > kVizChannelMax ||
        fromCh == toCh) {
      return src;
    }
    int? pos(int ch, String name) {
      const full = <String>['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR'];
      if (ch == 4) {
        const quad = <String>['FL', 'FR', 'BL', 'BR'];
        final i = quad.indexOf(name);
        return i >= 0 ? i : null;
      }
      final i = full.indexOf(name);
      if (i < 0) return null;
      if (ch == 6 && i >= 6) return null;
      if (i >= ch) return null;
      return i;
    }

    double pick(String label) {
      var from = pos(fromCh, label);
      if (from == null) {
        // 对侧声道回退只在目标布局没有独立的对侧槽位时成立：
        // 4→8 目标同时有 SL/SR 与 BL/BR，源 BL/BR 直接落 6/7，
        // 不得再复制到 4/5；6→4、4→6 才需要跨对回退。
        if (label == 'BL' || label == 'BR') {
          final other = label == 'BL' ? 'SL' : 'SR';
          if (pos(toCh, other) == null) from = pos(fromCh, other);
        } else if (label == 'SL' || label == 'SR') {
          final other = label == 'SL' ? 'BL' : 'BR';
          if (pos(toCh, other) == null) from = pos(fromCh, other);
        }
      }
      return from == null ? kVizFloorDb : src[from];
    }

    final out = List<double>.filled(kVizChannelMax, kVizFloorDb);
    if (toCh == 2) {
      out[0] = pick('FL');
      out[1] = pick('FR');
      return out;
    }
    if (toCh == 4) {
      out[0] = pick('FL');
      out[1] = pick('FR');
      out[2] = pick('BL');
      out[3] = pick('BR');
      return out;
    }
    const labels = <String>['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR'];
    for (var i = 0; i < toCh && i < labels.length; ++i) {
      out[i] = pick(labels[i]);
    }
    return out;
  }

  /// 声道名表。count<=2 默认返回 L/R；[stereoAsFront] 为 true 时返回
  /// FL/FR（post trim 这类按"前置对"命名的场景）。
  static List<String> labelsFor(int count, {bool stereoAsFront = false}) {
    if (count <= 0) return const <String>[];
    if (count <= 2) {
      return stereoAsFront
          ? const <String>['FL', 'FR']
          : const <String>['L', 'R'];
    }
    if (count == 4) {
      return const <String>['FL', 'FR', 'BL', 'BR'];
    }
    const full = <String>['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR'];
    return switch (count.clamp(0, full.length)) {
      3 => const <String>['FL', 'FR', 'C'],
      5 => const <String>['FL', 'FR', 'C', 'LFE', 'SL'],
      6 => const <String>['FL', 'FR', 'C', 'LFE', 'SL', 'SR'],
      7 => const <String>['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL'],
      _ => full,
    };
  }
}

/// 可视化反馈发布器：唯一持有 viz ValueNotifier 的地方。
///
/// AppModel 保留"准入"职责（代际/来源/端点/看门狗），把"解析 + 发布"整体
/// 交给本类；UI 通过 AppModel 的转发 getter 读取，调用点无需改动。
class VizHub {
  final ValueNotifier<List<double>> spectrum =
      ValueNotifier<List<double>>(List<double>.filled(kVizBands, 0.0));
  final ValueNotifier<List<double>> eqInSpectrum =
      ValueNotifier<List<double>>(List<double>.filled(kVizBands, 0.0));
  final ValueNotifier<double> levelL = ValueNotifier<double>(-90.0);
  final ValueNotifier<double> levelR = ValueNotifier<double>(-90.0);

  final ValueNotifier<List<double>> stageL =
      ValueNotifier<List<double>>(List<double>.filled(kEngineStageCount, kVizFloorDb));
  final ValueNotifier<List<double>> stageR =
      ValueNotifier<List<double>>(List<double>.filled(kEngineStageCount, kVizFloorDb));

  final ValueNotifier<double> inputInL = ValueNotifier<double>(kVizFloorDb);
  final ValueNotifier<double> inputInR = ValueNotifier<double>(kVizFloorDb);
  final ValueNotifier<double> inputOutL = ValueNotifier<double>(kVizFloorDb);
  final ValueNotifier<double> inputOutR = ValueNotifier<double>(kVizFloorDb);

  final ValueNotifier<int> channelCount = ValueNotifier<int>(0);
  final ValueNotifier<List<double>> channelLevels =
      ValueNotifier<List<double>>(List<double>.filled(kVizChannelMax, kVizFloorDb));
  final ValueNotifier<List<double>> stageChLevels = ValueNotifier<List<double>>(
    List<double>.filled(kVizStageTelemetry * kVizChannelMax, kVizFloorDb),
  );

  final ValueNotifier<double> grLimiter = ValueNotifier<double>(0.0);
  final ValueNotifier<double> grComp = ValueNotifier<double>(0.0);
  final ValueNotifier<List<double>> grCompBands =
      ValueNotifier<List<double>>(List<double>.filled(7, 0.0));
  final ValueNotifier<double> grGate = ValueNotifier<double>(0.0);
  final ValueNotifier<double> grDyneqLow = ValueNotifier<double>(0.0);
  final ValueNotifier<double> grDyneqMid = ValueNotifier<double>(0.0);
  final ValueNotifier<double> grDyneqHigh = ValueNotifier<double>(0.0);

  /// 当前快照（供非 Listenable 场景一次性读取，例如导出诊断）。
  VizFrame? get frame => _frame;
  VizFrame? _frame;

  /// 诊断计数：解码成功/被丢弃（解码失败或未通过准入）的帧数。
  /// 清屏不重置（生命周期统计），排查"某个后端电平不显示"时先看
  /// 这两个数与 [lastBackend]。
  int _accepted = 0;
  int _rejected = 0;
  int get acceptedFrames => _accepted;
  int get rejectedFrames => _rejected;
  String? get lastBackend => _frame?.backend;

  void noteFrameRejected() => _rejected++;
  void noteFrameAccepted() => _accepted++;

  /// 最近一次发布的声道视图（含标签与合并标记）。
  VizChannelView get channels => _channels;
  VizChannelView _channels =
      VizChannelView.fromFrame(null, merged: false);

  /// 发布一帧。[displayChannelCount] 由 AppModel 的显示合成给出
  /// （配置宽 / 流真值 / 迟到帧钳制），null 时用帧内真值。
  /// [mergedChannels] 标记该帧的逐声道电平是否已跨总线合并（VB）。
  void publish(
    VizFrame frame, {
    int? displayChannelCount,
    bool mergedChannels = false,
  }) {
    _frame = frame;
    spectrum.value = frame.spectrum;
    eqInSpectrum.value = frame.eqInSpectrum;
    levelL.value = frame.levelL;
    levelR.value = frame.levelR;
    stageL.value = frame.stageL;
    stageR.value = frame.stageR;
    // GR 槽位 24..29 是全链单值计量，只从 L 列取；帧不带 GR 槽位时
    // 归零（补齐出来的 -120 是"无电平"，不是"压了 120 dB"）。
    if (frame.hasGr) {
      grLimiter.value = frame.stageL[24];
      grComp.value = frame.stageL[25];
      // 后端未填充的预留槽是 -120（无电平），不是 GR。负值/非有限一律归零。
      double bandGr(double v) => v.isFinite && v > 0 ? v : 0.0;
      _publishGrCompBandsValues(
        bandGr(frame.stageL[22]),
        bandGr(frame.stageR[22]),
        bandGr(frame.stageL[23]),
        bandGr(frame.stageR[23]),
        bandGr(frame.stageL[30]),
        bandGr(frame.stageR[30]),
        bandGr(frame.stageL[31]),
      );
      grGate.value = frame.stageL[26];
      grDyneqLow.value = frame.stageL[27];
      grDyneqMid.value = frame.stageL[28];
      grDyneqHigh.value = frame.stageL[29];
    } else {
      grLimiter.value = 0.0;
      grComp.value = 0.0;
      _publishGrCompBandsValues(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
      grGate.value = 0.0;
      grDyneqLow.value = 0.0;
      grDyneqMid.value = 0.0;
      grDyneqHigh.value = 0.0;
    }
    inputInL.value = frame.inputInL;
    inputInR.value = frame.inputInR;
    inputOutL.value = frame.inputOutL;
    inputOutR.value = frame.inputOutR;
    final cc = (displayChannelCount ?? frame.channelCount).clamp(0, kVizChannelMax);
    final alignedLevels = VizChannelView.remapChannelLevels(
      frame.channelLevels,
      frame.channelCount,
      cc,
    );
    channelLevels.value = alignedLevels;
    stageChLevels.value = frame.stageChLevels;
    if (channelCount.value != cc) channelCount.value = cc;
    _channels = VizChannelView.fromFrame(
      frame,
      overrideCount: cc,
      merged: mergedChannels,
    );
  }

  /// 分频压缩表（APP-37）：值逐项相等时不通知，且未变化时不分配新 List。
  /// 每帧 new List 会让监听方（压缩表的 7 个增益缩减表）在未压缩时也
  /// 每帧重建；频谱等逐帧必然变化的面不走这条。
  void _publishGrCompBandsValues(
    double v0,
    double v1,
    double v2,
    double v3,
    double v4,
    double v5,
    double v6,
  ) {
    final cur = grCompBands.value;
    if (cur.length == 7 &&
        cur[0] == v0 &&
        cur[1] == v1 &&
        cur[2] == v2 &&
        cur[3] == v3 &&
        cur[4] == v4 &&
        cur[5] == v5 &&
        cur[6] == v6) {
      return;
    }
    grCompBands.value = <double>[v0, v1, v2, v3, v4, v5, v6];
  }

  /// 清屏：所有消费面回到文档化地板值。
  ///
  /// 与旧 `_clearVizState` 逐字段等价（电平 -90、频谱 0、GR 0、
  /// 逐声道 -120、声道数 0），唯一声道数回填由 AppModel 的显示合成负责。
  void clear() {
    _frame = null;
    _channels = VizChannelView.fromFrame(null, merged: false);
    spectrum.value = List<double>.filled(kVizBands, 0.0);
    eqInSpectrum.value = List<double>.filled(kVizBands, 0.0);
    levelL.value = -90.0;
    levelR.value = -90.0;
    stageL.value = List<double>.filled(kEngineStageCount, -90.0);
    stageR.value = List<double>.filled(kEngineStageCount, -90.0);
    inputInL.value = kVizFloorDb;
    inputInR.value = kVizFloorDb;
    inputOutL.value = kVizFloorDb;
    inputOutR.value = kVizFloorDb;
    grLimiter.value = 0.0;
    grComp.value = 0.0;
    grCompBands.value = List<double>.filled(7, 0.0);
    grGate.value = 0.0;
    grDyneqLow.value = 0.0;
    grDyneqMid.value = 0.0;
    grDyneqHigh.value = 0.0;
    channelCount.value = 0;
    channelLevels.value = List<double>.filled(kVizChannelMax, kVizFloorDb);
    stageChLevels.value =
        List<double>.filled(kVizStageTelemetry * kVizChannelMax, kVizFloorDb);
  }

  /// 某舞台某声道的电平（越界/无帧一律地板值，UI 不必各自判空）。
  double stageChannel(int stage, int channel) {
    if (stage < 0 || stage >= kVizStageTelemetry) return kVizFloorDb;
    if (channel < 0 || channel >= kVizChannelMax) return kVizFloorDb;
    return stageChLevels.value[stage * kVizChannelMax + channel];
  }

  /// 某声道电平（越界地板值）。
  double channel(int index) {
    final v = channelLevels.value;
    if (index < 0 || index >= v.length) return kVizFloorDb;
    return v[index];
  }

  /// 线性峰值 → dBFS，与引擎出口同口径（-120 地板）。
  static double dbFromPeak(double peak) =>
      peak > 1e-6 ? math.max(kVizFloorDb, 20.0 * math.log(peak) / math.ln10) : kVizFloorDb;

  void dispose() {
    spectrum.dispose();
    eqInSpectrum.dispose();
    levelL.dispose();
    levelR.dispose();
    stageL.dispose();
    stageR.dispose();
    inputInL.dispose();
    inputInR.dispose();
    inputOutL.dispose();
    inputOutR.dispose();
    channelCount.dispose();
    channelLevels.dispose();
    stageChLevels.dispose();
    grLimiter.dispose();
    grComp.dispose();
    grCompBands.dispose();
    grGate.dispose();
    grDyneqLow.dispose();
    grDyneqMid.dispose();
    grDyneqHigh.dispose();
  }
}
