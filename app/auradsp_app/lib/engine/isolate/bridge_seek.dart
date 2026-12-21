/// 桥文件测试源的定位帧换算（L-23，2026-12-20）。
///
/// 桥文件解码出 0 帧时，旧式 `(ratio * frames).round().clamp(0, frames - 1)`
/// 的 `clamp(0, -1)` 会抛 ArgumentError——被 isolate 的总 catch 转成一条无语义
/// 的 error 事件。调用方在 `frames <= 0` 时不要换算，只回报当前位置。
library;

/// 比例 [ratio]（自动钳到 0..1）对应的帧号，范围 `0 .. frames - 1`。
/// 调用方保证 `frames > 0`。
int bridgeSeekFrame(double ratio, int frames) {
  final r = ratio.isFinite ? ratio.clamp(0.0, 1.0).toDouble() : 0.0;
  return (r * frames).round().clamp(0, frames - 1);
}
