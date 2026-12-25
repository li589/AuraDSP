// hrtf_isolate_payload_test.dart — isolate 侧 HRIR 载荷形状校验与桥文件定位换算
//（L-25 / L-23，批 D13 / D15，2026-12-20）。
//
// - 原生 auradsp_hrtf_load 按 count/taps 读三块缓冲；HrtfProfile 的公共构造允许
//   dirs/left/right 与 count/taps 不一致，isolate 不校验就送 FFI 是越界读堆。
// - 桥文件 0 帧时旧式 `clamp(0, frames - 1)` 抛 ArgumentError，被总 catch 转成
//   无语义的 error 事件。
// isolate 主循环无法在单测里直接驱动，这里测抽出来的纯函数，并用源码形状断言
// 钉住「校验/早退确实接在 FFI 与换算之前」。
import 'dart:typed_data';

import 'package:auradsp_app/engine/isolate/bridge_seek.dart';
import 'package:auradsp_app/engine/isolate/hrtf_payload.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

/// isolate 源码（已剥注释：注释里的字样不能替代码满足断言）。
String _isolateSource() => readRepoSource('lib/engine/audio_isolate.dart');

/// 按「与 count/taps 一致」的缺省长度造三块缓冲；可分别覆盖。
String? _shape({
  int count = 2,
  int taps = 8,
  int dirsLen = -1,
  int leftLen = -1,
  int rightLen = -1,
}) {
  int sized(int want, int override) =>
      override < 0 ? want.clamp(0, 1 << 20) : override;
  return hrtfPayloadShapeError(
    dirs: Float32List(sized(count * 2, dirsLen)),
    left: Float32List(sized(count * taps, leftLen)),
    right: Float32List(sized(count * taps, rightLen)),
    count: count,
    taps: taps,
  );
}

void main() {
  group('hrtfPayloadShapeError', () {
    test('长度一致 → null（可送 FFI）', () {
      expect(_shape(), isNull);
      expect(_shape(count: 1, taps: 8), isNull);
      expect(_shape(count: 32, taps: 128), isNull);
    });

    test('dirs 必须是 count×2', () {
      expect(_shape(dirsLen: 3), 'dirs 3 != 4');
      expect(_shape(dirsLen: 5), 'dirs 5 != 4');
      expect(_shape(count: 1, dirsLen: 4), 'dirs 4 != 2');
    });

    test('left / right 必须是 count×taps', () {
      expect(_shape(leftLen: 15), 'left 15 != 16');
      expect(_shape(rightLen: 17), 'right 17 != 16');
      expect(_shape(count: 3, taps: 32, leftLen: 96, rightLen: 64), 'right 64 != 96');
    });

    test('count / taps 越出引擎契约 → 拒收（原生同样会 E_PARAM，但不得先读缓冲）', () {
      for (final bad in [0, -1, 33, 1000]) {
        expect(_shape(count: bad), 'count $bad');
      }
      for (final bad in [0, 7, 129]) {
        expect(_shape(taps: bad), 'taps $bad');
      }
    });

    test('原因是机器可读的「数组 实际 ≠ 期望」，供回执 detail 带回 UI', () {
      final e = _shape(leftLen: 8);
      expect(e, matches(RegExp(r'^left \d+ != \d+$')));
    });
  });

  group('bridgeSeekFrame', () {
    test('比例 → 帧号，钳到 0..frames−1', () {
      expect(bridgeSeekFrame(0, 1000), 0);
      expect(bridgeSeekFrame(0.5, 1000), 500);
      expect(bridgeSeekFrame(1, 1000), 999);
      expect(bridgeSeekFrame(-3, 1000), 0, reason: '越界比例按 0');
      expect(bridgeSeekFrame(7, 1000), 999, reason: '越界比例按 1');
      expect(bridgeSeekFrame(double.nan, 1000), 0, reason: 'NaN 按 0');
      expect(bridgeSeekFrame(0.4, 1), 0);
    });
  });

  group('isolate 源码形状（接线）', () {
    test('hrtfUpload：形状校验在 malloc / FFI 之前，失败回 hrtf_shape 码', () {
      final src = _isolateSource();
      final block = extractBodyAfter(src, 'Future<void> handleHrtfUpload(');
      expect(block, contains('hrtfPayloadShapeError('),
          reason: '送 FFI 前必须校验载荷形状');
      // 校验结果必须真的被用来拒收（只调用不看结果等于没校验）。
      expect(block, contains('if (shapeError != null)'));
      expect(block, contains("'error': 'hrtf_shape'"));
      expect(block, contains("'error': 'hrtf_local_only'"),
          reason: 'isolate 不写文案，只回机器码');
      expect(block, isNot(contains('仅支持本地引擎模式')),
          reason: '不得回退成硬编码文案');
      final worker = readRepoSource(
          'lib/engine/isolate/audio_control_worker.dart');
      final wStart = worker.indexOf("op == 'hrtfUpload'");
      expect(wStart, greaterThanOrEqualTo(0));
      final wEnd = worker.indexOf("op == 'hrtfClear'", wStart);
      final wBlock = worker.substring(wStart, wEnd);
      final wCheck = wBlock.indexOf('hrtfPayloadShapeError(');
      final wMalloc = wBlock.indexOf('malloc<Float>(');
      expect(wCheck, greaterThanOrEqualTo(0));
      expect(wMalloc, greaterThan(wCheck),
          reason: 'worker 校验必须在分配/拷贝缓冲之前');
    });

    test('sourceseek：桥文件 0 帧时不做帧换算（clamp(0, −1) 会抛）', () {
      final src = _isolateSource();
      final i = src.indexOf("case 'sourceseek':");
      expect(i, greaterThan(0));
      final j = src.indexOf("case 'linuxmode':", i);
      final block = src.substring(i, j);
      expect(block, contains('if (bridgeFileFrames > 0)'));
      expect(block, contains('bridgeSeekFrame(ratio, bridgeFileFrames)'));
      expect(block.indexOf('if (bridgeFileFrames > 0)'),
          lessThan(block.indexOf('bridgeSeekFrame(')));
      expect(block, isNot(contains('.clamp(0, bridgeFileFrames - 1)')));
    });
  });
}
