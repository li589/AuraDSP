// VizFrame 的 Dart 布局必须与 engine/auradsp_engine.h 的
// auradsp_viz_frame 逐位一致（ABI v2，1600B）。偏移漂移时
// pumpCaptureViz 会读到错位的电平/频谱，表现为「电平有值、频谱与
// 逐声道表全空」这类隐性故障。
import 'dart:ffi';

import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('VizFrame size matches C ABI v2', () {
    expect(sizeOf<VizFrame>(), 1600);
  });
}
