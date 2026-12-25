// 12-25 复审低项回归（B11）：Dart 侧 L1/L2/L3/L4/L6/L7/L8/L21。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

void main() {
  test('L1 APO 字符串文件效果在 flush 完成后不重复写槽', () {
    final apo = stripSourceComments(
      readRepoSource('lib/engine/audio_isolate_apo.dart'),
    );
    expect(apo, contains('int _flushGeneration = 0;'));
    final effect = extractBodyAfter(apo, 'Future<void> _onStringFileEffect(');
    expect(effect, contains('final flushGen = _flushGeneration;'));
    expect(effect, contains('_flushGeneration != flushGen'));
    final loop = extractBodyAfter(apo, 'Future<void> _runFlushLoop()');
    expect(loop, contains('_flushGeneration++;'));
  });

  test('L2 APO baseline 控制失败不误判为无 baseline', () {
    final iso = stripSourceComments(
      readRepoSource('lib/engine/audio_isolate.dart'),
    );
    final body = extractBodyAfter(iso, 'Future<void> handleApoRestoreBaseline(');
    final failAt = body.indexOf("res['rc'] != Status.ok");
    final noBaselineAt = body.indexOf('noBaseline = true;');
    expect(failAt, greaterThanOrEqualTo(0));
    expect(noBaselineAt, greaterThan(failAt));
    expect(body, contains('apo baseline restore: control failed'));
    expect(body, contains('else {'));
  });

  test('L3 bypass 控制失败回滚本地状态并检查 resync rc', () {
    final iso = stripSourceComments(
      readRepoSource('lib/engine/audio_isolate.dart'),
    );
    final body = extractBodyAfter(iso, 'Future<void> handleBypass(');
    expect(body, contains('final previous = bypass;'));
    expect(body, contains("if (result['rc'] != Status.ok)"));
    expect(body, contains('bypass = previous;'));
    expect(body, contains("if (r['rc'] != Status.ok)"));
  });

  test('L4 APO 插件同步先确认映射可用再求值引擎 FFI', () {
    final apo = stripSourceComments(
      readRepoSource('lib/engine/audio_isolate_apo.dart'),
    );
    expect(apo, contains('bool ensureReady() => _ensure();'));
    final worker = stripSourceComments(
      readRepoSource('lib/engine/isolate/audio_control_worker.dart'),
    );
    final sync = extractBodyAfter(worker, 'void syncApoPlugins()');
    final readyAt = sync.indexOf('if (!apoPluginPublisher.ensureReady()) return;');
    final ffiAt = sync.indexOf('AuraDspLib.pluginChainGetEnabledWrap');
    expect(readyAt, greaterThanOrEqualTo(0));
    expect(ffiAt, greaterThan(readyAt));
  });

  test('L6/L7 choice chip 与 displayValue switch 不声明错误参数绑定', () {
    final cards = stripSourceComments(
      readRepoSource('lib/features/effects/cards_common.dart'),
    );
    expect(cards, contains('traceParam: cur == idx ? null : param.id'));
    expect(cards, contains('traceParam: cur == i ? null : param.id'));
    expect(cards, contains('traceParam: displayValue == null ? param.id : null'));
  });

  test('L8/L21 注释与实现口径一致', () {
    final trace = File('${repoRoot().path}/tools/gen/uitest/ui_trace_collect.py')
        .readAsStringSync();
    expect(trace, contains('状态确实发生变化（不要求等于录制值）'));
    expect(trace, isNot(contains('状态确实变为录制值')));

    final isoRaw = File('${packageRoot().path}/lib/engine/audio_isolate.dart')
        .readAsStringSync();
    expect(isoRaw, contains('补发经 handleLifetime 异步发出'));
    expect(isoRaw, contains('由 worker 串行化'));
    expect(isoRaw, isNot(contains('补发在队列继续派发下一份 pending 之前同步发出')));
  });
}
