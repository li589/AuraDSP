// 12-25 复审 M17/M18 回归：APO 临时文件唯一化/清理、按槽串行化，
// 以及 apopublish 异步 flush 与孤儿 GC 的先后/在途门。
import 'dart:io';

import 'package:auradsp_app/engine/audio_isolate_apo.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

void main() {
  test('M17 APO harvest/snapshot/restore 使用唯一临时文件并清理', () {
    final iso = stripSourceComments(
      readRepoSource('lib/engine/audio_isolate.dart'),
    );
    final worker = extractBodyAfter(iso, 'Map<String, Object?> _pluginFfiWorker(',);
    expect(worker, contains("_uniqueApoTempFile('harvest', slot)"));
    expect(worker, contains("_uniqueApoTempFile('baseline', slot)"));
    expect(worker, contains("_uniqueApoTempFile('restore', slot)"));
    expect(worker, isNot(contains(r'auradsp_apo_harvest_$slot.bin')));
    expect(worker, isNot(contains(r'auradsp_apo_baseline_$slot.bin')));
    expect(worker, contains('tmp.deleteSync()'));

    final main = extractBodyAfter(iso, 'void audioIsolateMain(');
    expect(main, contains('serializeApoSlot'));
    expect(main, contains("case 'apoHarvestState':"));
    expect(main, contains("case 'apoSnapshotBaseline':"));
    expect(main, contains("case 'apoRestoreBaseline':"));

    final slots = stripSourceComments(
      readRepoSource('lib/core/plugins/plugin_manager_slots.dart'),
    );
    final timer = extractBodyAfter(slots, 'void _syncEditorAutoApplyTimer()');
    // RV27-A-09：在途标记改带时刻的 Map 并超时自愈（原 Set 形态
    // 回执丢失即永久停发）。
    expect(timer, contains('_editorAutoApplyInFlight[s]'));
    expect(timer, contains('editorAutoApplyInFlightTimeoutMs'));
    expect(slots, contains('void onApoPluginStateResult('));
    final events = stripSourceComments(
      readRepoSource('lib/core/state/state_events.dart'),
    );
    expect(events, contains('pluginManager.onApoPluginStateResult('));
  });

  test('M18 apopublish 等 flush 完成后再 GC，并在途转换/中转跳过 GC', () {
    final worker = stripSourceComments(
      readRepoSource('lib/engine/isolate/audio_control_worker.dart'),
    );
    final publish = extractBodyAfter(worker, "op == 'apopublish'");
    expect(publish, contains('final flush = apoPublisher.flushAll();'));
    expect(
      publish,
      contains('unawaited(flush.then((_) => maybeCollectApoOrphans()));'),
    );
    expect(
      publish,
      isNot(contains('syncApoPlugins();\n        maybeCollectApoOrphans();')),
    );

    final gc = extractBodyAfter(worker, 'void maybeCollectApoOrphans()');
    expect(gc, contains('apoPublisher.isFlushing'));
    expect(gc, contains('apoPublisher.hasInFlightFileEffects'));
    expect(gc, contains('apoPluginPublisher.hasInFlightTransit'));

    final apo = stripSourceComments(
      readRepoSource('lib/engine/audio_isolate_apo.dart'),
    );
    expect(apo, contains('Future<void> flushAll()'));
    expect(apo, contains('Completer<void>? _flushCompleter;'));
    final loop = extractBodyAfter(apo, 'Future<void> _runFlushLoop()');
    expect(loop, contains('_flushCompleter'));
    expect(loop, contains('completer.complete()'));
    expect(apo, contains('bool get isFlushing'));
    expect(apo, contains('bool get hasInFlightFileEffects'));
    expect(apo, contains('bool get hasInFlightTransit'));
  });

  test('M18 文件效果异步转换在途标记覆盖整个 await 窗口', () async {
    final temp = Directory.systemTemp.createTempSync('auradsp_apo_inflight_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final source = File('${temp.path}${Platform.pathSeparator}ir.wav')
      ..writeAsBytesSync([1, 2, 3, 4]);
    final transit = Directory('${temp.path}${Platform.pathSeparator}transit');
    final publisher = ApoParamPublisher()..transitRootOverride = transit.path;
    final future = publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      source.path,
    );
    expect(publisher.hasInFlightFileEffects, isTrue);
    final result = await future;
    expect(result, isNotNull);
    expect(publisher.hasInFlightFileEffects, isFalse);
  });
}
