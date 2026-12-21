// dyneq_curve.dart — 动态 EQ 频响曲线的纯函数（APP2-53，2026-12-20）。
//
// 卡片曲线此前是与引擎无关的近似式：shelf 不含 Q、bell 是对数频轴上的钟形——
// 调 lowQ/highQ/threshold 时图上一动不动（所见非所调）。这里按
// engine/dsp/dsp_dyneq.cpp 的 RBJ 系数算真实幅频，并把 threshold 折进动态曲线。
//
// 引擎语义：每段有静态路径 H(g) 与衰减路径 H(g − range)，按
// over = (env − thr)/env 在两者之间做**线性幅度**交叉淡化。检波包络的上限是
// 满刻度，所以 over 至多 1 − 10^(thr/20)：阈值越接近 0 dBFS，动态路径能走到
// 的深度越小。这里的「动态曲线」= 满刻度信号下的输出，即动态作用的上界。
import 'dart:math' as math;

enum DyneqBandKind { lowShelf, bell, highShelf }

class DyneqBand {
  final DyneqBandKind kind;
  final bool on;
  final double freq;

  /// bell：Q [0.3, 10]；shelf：斜率 S [0.5, 2]。
  final double q;

  /// dB [−12, 12]。
  final double gain;

  /// dB [0, 24]。
  final double range;

  /// dBFS [−60, 0]。
  final double threshold;

  const DyneqBand({
    required this.kind,
    required this.on,
    required this.freq,
    required this.q,
    required this.gain,
    required this.range,
    required this.threshold,
  });
}

/// 引擎采样率未知时的显示用标称值。
const double kDyneqCurveNominalRate = 48000;

double _clamp(double v, double lo, double hi) => v.clamp(lo, hi);

/// 满刻度输入下动态路径的交叉淡化权重（0 = 不触发，1 = 完全走衰减路径）。
double dyneqEngagementOver(double thresholdDb) =>
    _clamp(1.0 - math.pow(10.0, _clamp(thresholdDb, -60.0, 0.0) / 20.0), 0.0, 1.0);

/// RBJ 双二阶节系数（归一化，a0 = 1），与引擎 rbj_lshelf / rbj_bell / rbj_hshelf 同式。
(double b0, double b1, double b2, double a1, double a2) _coeffs(
    DyneqBandKind kind, double f0, double fs, double q, double gdb) {
  final a = math.pow(10.0, gdb / 40.0);
  final w0 = 2.0 * math.pi * f0 / fs;
  final cw = math.cos(w0);
  final sw = math.sin(w0);
  if (kind == DyneqBandKind.bell) {
    final alpha = sw / (2.0 * q);
    final a0 = 1.0 + alpha / a;
    return (
      (1.0 + alpha * a) / a0,
      (-2.0 * cw) / a0,
      (1.0 - alpha * a) / a0,
      (-2.0 * cw) / a0,
      (1.0 - alpha / a) / a0,
    );
  }
  // 引擎 2026-12-17 的域修复：被开方数在 A 远离 1 且 S>1 时可为负，钳到非负。
  final alphaArg = (a + 1.0 / a) * (1.0 / q - 1.0) + 2.0;
  final alpha = sw / 2.0 * math.sqrt(alphaArg > 0.0 ? alphaArg : 0.0);
  final sq = 2.0 * math.sqrt(a) * alpha;
  if (kind == DyneqBandKind.lowShelf) {
    final a0 = (a + 1.0) + (a - 1.0) * cw + sq;
    return (
      (a * ((a + 1.0) - (a - 1.0) * cw + sq)) / a0,
      (2.0 * a * ((a - 1.0) - (a + 1.0) * cw)) / a0,
      (a * ((a + 1.0) - (a - 1.0) * cw - sq)) / a0,
      (-2.0 * ((a - 1.0) + (a + 1.0) * cw)) / a0,
      ((a + 1.0) + (a - 1.0) * cw - sq) / a0,
    );
  }
  final a0 = (a + 1.0) - (a - 1.0) * cw + sq;
  return (
    (a * ((a + 1.0) + (a - 1.0) * cw + sq)) / a0,
    (-2.0 * a * ((a - 1.0) + (a + 1.0) * cw)) / a0,
    (a * ((a + 1.0) + (a - 1.0) * cw - sq)) / a0,
    (2.0 * ((a - 1.0) - (a + 1.0) * cw)) / a0,
    ((a + 1.0) - (a - 1.0) * cw - sq) / a0,
  );
}

double _magAt(double b0, double b1, double b2, double a1, double a2, double w) {
  final c1 = math.cos(w);
  final s1 = math.sin(w);
  final c2 = math.cos(2.0 * w);
  final s2 = math.sin(2.0 * w);
  final reNum = b0 + b1 * c1 + b2 * c2;
  final imNum = b1 * s1 + b2 * s2;
  final reDen = 1.0 + a1 * c1 + a2 * c2;
  final imDen = a1 * s1 + a2 * s2;
  return math.sqrt((reNum * reNum + imNum * imNum) / (reDen * reDen + imDen * imDen));
}

/// 一段滤波器在频率 [f] 处的幅值（线性）。参数钳位与引擎 dyneq_process 同域。
///
/// 静态路径传 gain（钳 [-12, 12]）；动态路径传 gain - range（钳 [-36, 12]）。
double _bandMag(
    DyneqBandKind kind, double freq, double q, double gdb, double f, double fs) {
  final fMin = kind == DyneqBandKind.lowShelf
      ? 20.0
      : (kind == DyneqBandKind.bell ? 200.0 : 2000.0);
  final fMax = kind == DyneqBandKind.lowShelf
      ? 500.0
      : (kind == DyneqBandKind.bell ? 8000.0 : 20000.0);
  var f0 = _clamp(freq, fMin, fMax);
  if (f0 > fs * 0.49) f0 = fs * 0.49;
  final isBell = kind == DyneqBandKind.bell;
  final qq = _clamp(q, isBell ? 0.3 : 0.5, isBell ? 10.0 : 2.0);
  // 系数输入域与引擎 dyneq_process 同域（Codex 评审 P2 订正：旧实现把动态分支
  // 也钳到 [-12, 12]，大 range 时画出的动态曲线比引擎实际衰减浅）：
  //   引擎先钳 gain ∈ [-12, 12]、range ∈ [0, 24]，再用 g - range 算动态路径系数
  //   （→ 可低至 -36 dB，不再二次钳位）。调用方负责先把 gain 钳到 [-12, 12]；
  //   这里只守系数输入的绝对边界 [-36, 12]。
  final g = _clamp(gdb, -36.0, 12.0);
  final (b0, b1, b2, a1, a2) = _coeffs(kind, f0, fs, qq, g);
  return _magAt(b0, b1, b2, a1, a2, 2.0 * math.pi * f / fs);
}

double _db(double mag) => 20.0 * math.log(mag) / math.ln10;

/// 静态响应（over = 0）：该段在 [gain] 下的幅频，dB。关闭的段恒为 0 dB。
double dyneqBandStaticDb(DyneqBand band, double f, double fs) {
  if (!band.on) return 0.0;
  return _db(_bandMag(
      band.kind, band.freq, band.q, _clamp(band.gain, -12.0, 12.0), f, fs));
}

/// 动态响应：满刻度信号下该段的输出幅频，dB。关闭的段恒为 0 dB。
double dyneqBandDynamicDb(DyneqBand band, double f, double fs) {
  if (!band.on) return 0.0;
  final over = dyneqEngagementOver(band.threshold);
  if (over <= 0.0) return dyneqBandStaticDb(band, f, fs);
  final g = _clamp(band.gain, -12.0, 12.0);
  final base = _bandMag(band.kind, band.freq, band.q, g, f, fs);
  // 引擎动态路径：g（已钳）− range（已钳 [0,24]），不再对差值二次钳位。
  final dyn = _bandMag(
      band.kind, band.freq, band.q, g - _clamp(band.range, 0.0, 24.0), f, fs);
  return _db(base + over * (dyn - base));
}
