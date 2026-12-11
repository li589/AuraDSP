// APP1-29/47/54/56/57 源码契约（代际/顺序类，无可注入接缝）。
//
// 集成订正（2026-12-12）：旧版用 indexOf 首现位置切段，锚点
// 函数在文件中的定义顺序变化（或首现是调用点）即 RangeError/
// 误判；改用 _source_guard 的 extractBodyAfter 按定义提取函数
// 体再断言不变量，并同步集成改名（mirrorSyncGen /
// scheduleWidthFollow）。读取走 readRepoSource（包根锚定+剥
// 注释），注释字样不能满足断言。
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

String read(String p) => readRepoSource(p);

void main() {
  test('APP1-29 adopt 代际+模式双查，旧 start 不误杀新守望', () {
    final src = read('lib/core/state/state_audio_android.dart');
    final adopt =
        extractBodyAfter(src, 'Future<void> adoptWatchDaemonIfRunning()');
    // 代际快照必须在 await 之前取，完成后再与当前代际比对；
    // 模式双查（进入时 + await 后）缺一都会让旧 adopt 置
    // attached/启动轮询。
    final snapIdx = adopt.indexOf('final op = _rootEffectOpGen');
    final awaitIdx = adopt.indexOf('await rootEffect');
    expect(snapIdx, greaterThanOrEqualTo(0));
    expect(awaitIdx, greaterThan(snapIdx),
        reason: '代际快照必须在 await watcherStatus 之前');
    expect(adopt, contains('op != _rootEffectOpGen'));
    expect(adopt, contains('AndroidProcessingMode.rootEnhanced.id'));
    final start = extractBodyAfter(src, 'Future<void> _startRootEnhanced()');
    expect(start, contains('op != _rootEffectOpGen'));
    // 仍在增强模式说明新一轮 start 已接管守望，旧完成不得
    // stopWatcher 误杀；仅切离模式才停。
    expect(start,
        contains('if (audioMode != mode.id) unawaited(rootEffect.stopWatcher())'),
        reason: 'stopWatcher 必须受模式已切离守卫');
  });

  test('APP1-47 _boot 分段兜底+fatal 重试', () {
    final src = read('lib/main.dart');
    expect(src, contains('_bootError'));
    expect(src, contains('_bootStep'));
  });

  test('APP1-54 镜像同步代际守卫+被拒不清镜像', () {
    final src = read('lib/engine/audio_isolate.dart');
    final sync = extractBodyAfter(
        src, 'Future<void> syncPluginMirrorToLocal(AuraDspLib? l, Pointer<Void>? h)');
    expect(sync, contains('final gen = ++mirrorSyncGen'));
    expect(sync, contains('gen != mirrorSyncGen'),
        reason: '代际被推进时在途同步必须放弃剩余槽位');
    // 被拒（rc == -1）分支不得清镜像：在跑任务自己落终态。
    final rejIdx = sync.indexOf('rc == -1');
    expect(rejIdx, greaterThanOrEqualTo(0));
    final elseIdx = sync.indexOf('} else {', rejIdx);
    expect(elseIdx, greaterThan(rejIdx));
    expect(sync.substring(rejIdx, elseIdx),
        isNot(contains('c.loaded = false')),
        reason: '被拒不清镜像，配置不因竞态丢失');
    final slots = read('lib/engine/audio_slots.dart');
    expect(slots, contains('if (!accepted) return -1;'));
  });

  test('APP1-56 引擎宽变化统一触发跟随（含泵内/linuxreopen）', () {
    final src = read('lib/engine/audio_isolate.dart');
    // 泵内改宽（applyEngineChannels 成功）必须调度跟随，
    // 不能只靠命令路径。
    final apply = extractBodyAfter(src, 'int applyEngineChannels(int want)');
    expect(apply, contains('scheduleWidthFollow()'));
    final sched = extractBodyAfter(src, 'void scheduleWidthFollow()');
    expect(sched, contains('followPulseOutputWidth()'));
    expect(sched, contains('linuxModes.onEngineChannelsChanged()'));
    final reopenStart = src.indexOf("case 'linuxreopen':");
    expect(reopenStart, greaterThanOrEqualTo(0));
    final reopenEnd = src.indexOf("case 'capturemode':", reopenStart);
    expect(reopenEnd, greaterThan(reopenStart));
    expect(src.substring(reopenStart, reopenEnd),
        contains('followPulseOutputWidth()'),
        reason: 'linuxreopen 重开后须按引擎工作宽再跟随一次');
  });

  test('APP1-57 setParam 失败不写镜像不派发', () {
    final src = read('lib/engine/audio_isolate.dart');
    final start = src.indexOf("case 'setParam':");
    expect(start, greaterThanOrEqualTo(0));
    final end = src.indexOf("case 'setParamStr':", start);
    expect(end, greaterThan(start));
    final seg = src.substring(start, end);
    final failIdx = seg.indexOf('if (rc != Status.ok)');
    final mirrorIdx = seg.indexOf('paramMirror[');
    expect(failIdx, greaterThanOrEqualTo(0));
    expect(mirrorIdx, greaterThanOrEqualTo(0));
    expect(failIdx, lessThan(mirrorIdx),
        reason: '失败分支必须在写镜像之前短路');
  });
}
