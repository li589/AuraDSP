// APP1-25/44/53/62/63。
import 'dart:io';

import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/engine/isolate/capture_resample.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('APP1-44 槽位逐条容错+钳制，坏条不中断其后', () {
    final slots = parseSavedPluginSlots([
      {'slot': 'x', 'path': '/a.vst3', 'stage': 'y', 'channels': 'z'},
      {'slot': 99, 'path': '/b.vst3', 'stage': 99, 'channels': 9999,
       'bypassed': 'yes', 'routeChannels': [1, 'x', 999]},
      {'path': 42},
      'junk',
      {'slot': 2, 'path': '/c.vst3'},
    ]);
    expect(slots.length, 3);
    expect(slots[0].slot, 0);
    expect(slots[0].stage, 3);
    expect(slots[1].slot, lessThanOrEqualTo(15));
    expect(slots[1].stage, lessThanOrEqualTo(4));
    expect(slots[1].channels, 0xFF);
    expect(slots[1].bypass, isFalse);
    expect(slots[1].routeChannels, [1, 0xFF, 0xFF]);
    expect(slots[2].path, '/c.vst3');
  });

  test('APP1-62 重采样 drop 不超过在仓帧数', () {
    // _n=4, ratio=2.9, produce=2 → consumed=5.8，旧 drop=5 > 4。
    final r = captureResampleDrop(consumed: 5.8, inFifo: 4);
    expect(r.$1, lessThanOrEqualTo(4));
    expect(r.$2, 0, reason: '钳制后分数游标归零，不指向仓外');
    final ok = captureResampleDrop(consumed: 2.5, inFifo: 10);
    expect(ok.$1, 2);
    expect(ok.$2, closeTo(0.5, 1e-9));
    expect(captureResampleDrop(consumed: 0.5, inFifo: 0).$1, 0);
  });

  test('APP1-25/53/63 源码契约', () {
    final pipe =
        File('lib/core/state/state_audio_pipeline.dart').readAsStringSync();
    expect(pipe.contains('if (isApoOperating)'), isTrue,
        reason: 'detach 等待超时后必须复查，不得并发第二次卸载');
    final iso = File('lib/engine/audio_isolate.dart').readAsStringSync();
    expect(iso.contains('final chSnapshot = asioCh;'), isTrue,
        reason: '桥死亡回收须快照 asioCh');
    expect(iso.contains('channels: chSnapshot'), isTrue);
    final win =
        File('lib/engine/audio_isolate_windows.dart').readAsStringSync();
    expect(win.contains('8192 *'), isTrue,
        reason: '捕获块须与 maxBlockFrames 上限 8192 对齐');
    expect(win.contains('captureResampleDrop'), isTrue);
  });
}
