// APP1-29/47/54/56/57 源码契约（代际/顺序类，无可注入接缝）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String read(String p) => File(p).readAsStringSync();

void main() {
  test('APP1-29 adopt 代际+模式双查，旧 start 不误杀新守望', () {
    final src = read('lib/core/state/state_audio_android.dart');
    final adopt = src.substring(src.indexOf('adoptWatchDaemonIfRunning'),
        src.indexOf('_stopRootEnhancedWatcher'));
    expect(adopt.contains('_rootEffectOpGen'), isTrue);
    expect(adopt.contains('rootEnhanced.id'), isTrue);
    final start = src.substring(src.indexOf('_startRootEnhanced()'),
        src.indexOf('_startRootEnhancedUiRefresh'));
    expect(start.contains('audioMode != mode.id'), isTrue,
        reason: '仍在增强模式时旧完成不得 stopWatcher 误杀新守望');
  });

  test('APP1-47 _boot 分段兜底+fatal 重试', () {
    final src = read('lib/main.dart');
    expect(src.contains('_bootError'), isTrue);
    expect(src.contains('_bootStep'), isTrue);
  });

  test('APP1-54 镜像同步代际守卫+被拒不清镜像', () {
    final src = read('lib/engine/audio_isolate.dart');
    expect(src.contains('_mirrorSyncGen'), isTrue);
    expect(src.contains('rc == -1'), isTrue);
    final slots = read('lib/engine/audio_slots.dart');
    expect(slots.contains('if (!accepted) return -1;'), isTrue);
  });

  test('APP1-56 引擎宽变化统一触发跟随（含泵内/linuxreopen）', () {
    final src = read('lib/engine/audio_isolate.dart');
    expect(src.contains('_scheduleWidthFollow'), isTrue);
    final reopen = src.substring(src.indexOf("case 'linuxreopen':"),
        src.indexOf("case 'capturemode':"));
    expect(reopen.contains('followPulseOutputWidth'), isTrue);
  });

  test('APP1-57 setParam 失败不写镜像不派发', () {
    final src = read('lib/engine/audio_isolate.dart');
    final seg = src.substring(src.indexOf("case 'setParam':"),
        src.indexOf("case 'setParamStr':"));
    final failIdx = seg.indexOf('if (rc != Status.ok)');
    final mirrorIdx = seg.indexOf('paramMirror[');
    expect(failIdx, greaterThanOrEqualTo(0));
    expect(failIdx, lessThan(mirrorIdx),
        reason: '失败分支必须在写镜像之前短路');
  });
}
