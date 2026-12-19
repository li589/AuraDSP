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

/// 引擎实际斜率 = 1 + (1 − 1/ratio) × bandWeight；该函数把它换算成
/// “有效压缩比率”。bandWeight<0 为压缩（ratio>1），>0 为扩展（ratio<1），
/// 0 为 1:1。斜率 ≤0 时输入越大输出越小，按无限强压缩处理。
double compEffectiveRatio(double rawRatio, double bandWeight) {
  final ratio = rawRatio.clamp(1.0, 20.0).toDouble();
  final slope = 1.0 + (1.0 - 1.0 / ratio) * bandWeight;
  if (slope <= 0.0) return double.infinity;
  return 1.0 / slope;
}

int compTfresEngineToUi(int engineValue) =>
    kCompTfresEngineOrder.indexOf(engineValue).clamp(0, 3);

int compTfresUiToEngine(int uiPosition) =>
    kCompTfresEngineOrder[uiPosition.clamp(0, 3)];
