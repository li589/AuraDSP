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

/// Canonical compressor band gains used when a node is reset.
const List<double> kCompDefaultGains = [
  -0.35,
  -0.35,
  -0.35,
  -0.35,
  -0.35,
  -0.35,
  -0.35,
];

/// 引擎实际斜率 = 1 + (1 − 1/ratio) × bandWeight（压缩段斜率约定）。
/// 逐段权重编辑入口已随 APP-07 取消：`comp_band_editor.dart` 与
/// `compEffectiveRatio` 已删除（2026-12-21，批 E18）；owner 2026-12-24
/// 裁定不恢复，经典模式以阈值/比率等为准、所有频段一致处理。下面两个
/// 函数保留为当前 UI/曲线共用的替换/混合换算（comp.gain1..7 仍由引擎
/// 读取，旧预设全零时由零权重警告+恢复按钮兜底）。

/// 频带权重的宽带平均，作为传输曲线斜率与小球位置的等效权重
/// （RV22-APP-48：从 comp_card 私有 getter 抽出，数值语义有单测守卫；
/// 空表回 0 = 无压缩方向）。
double compBandWeightAverage(List<double> gains) =>
    gains.isEmpty ? 0.0 : gains.reduce((a, b) => a + b) / gains.length;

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
