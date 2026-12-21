/// 用户 HRIR 载荷在送 FFI 之前的形状校验（L-25，2026-12-20）。
///
/// 原生 `auradsp_hrtf_load` 按 `count` / `taps` 读三块缓冲。`HrtfProfile` 的公共
/// 构造允许 `dirs` / `left` / `right` 的长度与 `count` / `taps` 不一致——isolate
/// 侧不校验就是越界读堆。当前唯一的发送点长度一致，这是防御缺口；这里在
/// malloc / 拷贝之前拦下。
library;

import 'dart:typed_data';

/// 返回 null 表示可以送 FFI；否则返回机器可读的原因（`数组 实际 ≠ 期望`）。
///
/// 边界与引擎契约同域：1 ≤ count ≤ 32、8 ≤ taps ≤ 128。
String? hrtfPayloadShapeError({
  required Float32List dirs,
  required Float32List left,
  required Float32List right,
  required int count,
  required int taps,
}) {
  if (count < 1 || count > 32) return 'count $count';
  if (taps < 8 || taps > 128) return 'taps $taps';
  if (dirs.length != count * 2) return 'dirs ${dirs.length} != ${count * 2}';
  final want = count * taps;
  if (left.length != want) return 'left ${left.length} != $want';
  if (right.length != want) return 'right ${right.length} != $want';
  return null;
}
