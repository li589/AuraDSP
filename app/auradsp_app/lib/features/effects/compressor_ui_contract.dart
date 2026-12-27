import 'dart:math' as math;

/// Engine value order for displaying compressor time-frequency resolution from
/// fast to slow. UI positions are indices into this list, never engine values.
const List<int> kCompTfresEngineOrder = [3, 0, 1, 2];

/// Canonical compressor crossover frequencies in hertz.
const List<double> kCompDefaultFrequencies = [
  95,
  200,
  400,
  800,
  1600,
  3400,
  7500,
];

/// Legacy default values for `comp.gain1..7` (kept for preset/session
/// compatibility; the engine ignores these parameters since RV27-F-04).
const List<double> kCompDefaultGains = [
  -0.35,
  -0.35,
  -0.35,
  -0.35,
  -0.35,
  -0.35,
  -0.35,
];

/// RV27-F-04：逐段权重功能已取消，经典/多段统一按标准压制 -1.0 处理。
/// `comp.gain1..7` 仅保留参数兼容，引擎不再读取；UI 曲线与小球固定使用
/// 该统一权重，不再从 `compGains` 推导。
const double kCompUniformBandWeight = -1.0;

/// 引擎实际斜率 = 1 + (1 − 1/ratio) × bandWeight（压缩段斜率约定）。
/// 逐段权重编辑入口已随 APP-07 取消：`comp_band_editor.dart` 与
/// `compEffectiveRatio` 已删除（2026-12-21，批 E18）；owner 2026-12-24
/// 裁定不恢复，2026-12-27 进一步裁定功能一并取消（RV27-F-04）。

int compTfresEngineToUi(int engineValue) =>
    kCompTfresEngineOrder.indexOf(engineValue).clamp(0, 3);

int compTfresUiToEngine(int uiPosition) =>
    kCompTfresEngineOrder[uiPosition.clamp(0, 3)];

/// 压缩段（wet 路径）的输出电平 dB，未混合 mix、未加 makeup。
///
/// 与引擎 CompressorDetectorGainDb 同式：过阈值后衰减量 = 超出量 × (1 − 1/ratio)
/// × bandWeight（负权 = 压缩），软膝在 T ± knee/2 之间二次过渡，T ± knee/2 处
/// 函数值与斜率都连续。
double compCompressedDb(
  double xDb, {
  required double threshold,
  required double ratio,
  required double knee,
  required double bandWeight,
}) {
  final k = 1.0 - 1.0 / ratio;
  final overDb = xDb - threshold;
  final double gr;
  if (knee <= 0.0) {
    gr = overDb <= 0.0 ? 0.0 : overDb * k;
  } else {
    final half = 0.5 * knee;
    if (overDb <= -half) {
      gr = 0.0;
    } else if (overDb >= half) {
      gr = overDb * k;
    } else {
      final t = overDb + half;
      gr = (t * t) / (2.0 * knee) * k;
    }
  }
  return xDb + gr * bandWeight;
}

/// 传输曲线输出电平（dB，含 makeup，未做绘图钳制）。
///
/// M-20（2026-12-20）：mix 在**线性幅度域**混合，与引擎同式
/// （engine/legacy/jdsp/Effects/dynamic.c processfftCompdB：增益
/// `(1 − mix) + mix · wet` 再取 dB）。此前在 dB 域线性混合，并行压缩
/// 叠深压时曲线偏差可达数 dB，而曲线是用户唯一的可视化反馈。
/// mix ≥ 1 只剩 wet 路径，mix ≤ 0 恒为 1:1（引擎的显式分支）。
double compTransferDb(
  double xDb, {
  required double threshold,
  required double ratio,
  required double knee,
  required double bandWeight,
  required double mix,
  double makeup = 0.0,
}) {
  final yDb = compCompressedDb(
    xDb,
    threshold: threshold,
    ratio: ratio,
    knee: knee,
    bandWeight: bandWeight,
  );
  final double blended;
  if (mix >= 1.0) {
    blended = yDb;
  } else if (mix <= 0.0) {
    blended = xDb;
  } else {
    final wet = math.pow(10.0, yDb / 20.0);
    final dry = math.pow(10.0, xDb / 20.0);
    blended = 20.0 * math.log((1.0 - mix) * dry + mix * wet) / math.ln10;
  }
  return blended + makeup;
}
