// APP3-19：SMTC 时间线归一（duration=End-Start、position 相对
// Start）与解析钳制；启停代际防子进程泄漏以源码契约钉住。
import 'dart:io';

import 'package:auradsp_app/platform/media/windows_smtc_provider.dart';
import 'package:flutter_test/flutter_test.dart';


String _readSource(String rel) {
  for (final base in const ['', 'app/auradsp_app/', '../']) {
    final f = File('$base$rel');
    if (f.existsSync()) return f.readAsStringSync();
  }
  throw StateError('找不到 $rel');
}

void main() {
  group('parseSmtcLine', () {
    test('正常曲目行', () {
      final t = WindowsSmtcProvider.parseSmtcLine(
          '{"title":"A","artist":"B","album":"C","isPlaying":true,'
          '"positionSec":12.5,"durationSec":200}');
      expect(t, isNotNull);
      expect(t!.title, 'A');
      expect(t.position, const Duration(milliseconds: 12500));
      expect(t.duration, const Duration(seconds: 200));
    });

    test('empty 与坏行返回 null，负值钳制为 0', () {
      expect(WindowsSmtcProvider.parseSmtcLine('{"empty":true}'), isNull);
      expect(WindowsSmtcProvider.parseSmtcLine('not json'), isNull);
      final t = WindowsSmtcProvider.parseSmtcLine(
          '{"title":"A","positionSec":-5,"durationSec":-1}');
      expect(t!.position, Duration.zero);
      expect(t.duration, Duration.zero);
    });

    test('字段类型漂移不抛错', () {
      final t = WindowsSmtcProvider.parseSmtcLine(
          '{"title":7,"isPlaying":"yes","positionSec":"x"}');
      expect(t, isNotNull);
      expect(t!.title, '');
      expect(t.isPlaying, isFalse);
    });
  });

  test('脚本以 StartTime 归一时间线，启停带代际', () {
    final src =
        _readSource('lib/platform/media/windows_smtc_provider.dart');
    expect(src, contains('EndTime.TotalSeconds - \$tl.StartTime.TotalSeconds'));
    expect(src, contains('Position.TotalSeconds - \$tl.StartTime.TotalSeconds'));
    expect(src, contains('_generation'));
    // stop 必须发 empty 并清 lastTrack。
    final stop = src.substring(src.indexOf('void stop()'));
    expect(stop, contains('MediaTrackMetadata.empty'));
  });
}
