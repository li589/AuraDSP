import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/head_tracker.dart';

Future<void> _until(bool Function() cond, {int timeoutMs = 3000}) async {
  final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('OpenTrack UDP yaw parser', () {
    test('parses 6-double packet', () {
      final data = ByteData(48);
      data.setFloat64(0, 42.5, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), 42.5);
    });

    test('parses 6-float packet', () {
      final data = ByteData(24);
      data.setFloat32(0, -17.25, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), -17.25);
    });

    test('clamps yaw to +/-180', () {
      final data = ByteData(48);
      data.setFloat64(0, 999.0, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), 180.0);
      data.setFloat64(0, -999.0, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), -180.0);
    });

    test('rejects short/invalid packets', () {
      expect(parseOpenTrackYaw(List<int>.filled(8, 0)), isNull);
      final data = ByteData(48);
      data.setFloat64(0, double.nan, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), isNull);
    });
  });

  group('启停一致性（APP-1 / APP-2，2026-11-30 增量审查）', () {
    test('APP-2: stop() during a pending start() wins', () async {
      final tracker = HeadTracker();
      final started = tracker.start(port: 0, onYaw: (_) {});
      // bind 尚在途时立刻 stop —— 旧实现里 _socket 还是 null，
      // stop 是空操作，bind 落地后跟踪器照样常驻监听。
      await tracker.stop();
      final ok = await started;
      expect(ok, isFalse, reason: '被 stop 取代的 start 不得报成功');
      expect(tracker.isRunning, isFalse);
    });

    test('APP-2: a later start() supersedes an in-flight start()', () async {
      final tracker = HeadTracker();
      final first = tracker.start(port: 0, onYaw: (_) {});
      final second = tracker.start(port: 0, onYaw: (_) {});
      expect(await first, isFalse);
      expect(await second, isTrue);
      expect(tracker.isRunning, isTrue);
      await tracker.stop();
      expect(tracker.isRunning, isFalse);
    });

    test('APP-1: engine readback flipping spatialHeadTrack syncs the tracker',
        () async {
      final m = AppModel(testing: true);
      m.setSpatialHeadTrack(true);
      await _until(() => m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isTrue);

      // 引擎回读把字段翻成关：跟踪器必须跟随停止（旧实现只写字段，
      // UDP 4242 继续监听并回写方位，UI 显示关、实际在跟踪）。
      m.handleMessageForTesting({'evt': 'params', 'spatialHeadTrack': 0});
      expect(m.spatialHeadTrack, isFalse);
      expect(m.headTrackerRunningForTesting, isFalse);

      // 反向：回读翻成开，跟踪器应启动。
      m.handleMessageForTesting({'evt': 'params', 'spatialHeadTrack': 1});
      expect(m.spatialHeadTrack, isTrue);
      await _until(() => m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isTrue);

      m.setSpatialHeadTrack(false);
      await _until(() => !m.headTrackerRunningForTesting);
    });
  });
}
