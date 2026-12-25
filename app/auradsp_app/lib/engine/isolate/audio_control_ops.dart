// audio_control_ops.dart — 控制 worker 与音频 isolate 共用的引擎控制辅助。
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../auradsp_ffi.dart';

/// 2026-12-21（A 路线）：从引擎读取分组件延迟表（固定 id 顺序见 auradsp_ffi）。
/// 只在 ready/state 变化或手动刷新时调用，不在逐样本路径。
Map<String, double> readEngineComponentLatencies(
    AuraDspLib lib, Pointer<Void> handle) {
  final out = calloc<Double>();
  final result = <String, double>{};
  try {
    for (final id in kEngineLatencyComponents) {
      final idPtr = id.toNativeUtf8();
      try {
        if (lib.getComponentLatencyMs(handle, idPtr, out) == 0) {
          // RV22-APP-17：NaN/负值不入表（合并侧同过滤，双守）。
          final v = out.value;
          if (v.isFinite && v >= 0) result[id] = v;
        }
      } finally {
        malloc.free(idPtr);
      }
    }
  } catch (e) {
    // swallow: 旧引擎缺少该导出时静默降级为空表，UI 回退探针
    return <String, double>{};
  } finally {
    malloc.free(out);
  }
  return result;
}
