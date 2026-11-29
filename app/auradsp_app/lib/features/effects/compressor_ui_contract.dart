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

int compTfresEngineToUi(int engineValue) =>
    kCompTfresEngineOrder.indexOf(engineValue).clamp(0, 3);

int compTfresUiToEngine(int uiPosition) =>
    kCompTfresEngineOrder[uiPosition.clamp(0, 3)];
