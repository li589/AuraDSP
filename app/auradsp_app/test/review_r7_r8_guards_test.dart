// 全库审查 R7/R8 回归守卫（2026-12-07）。
//
// R7（Dart 原生内存泄漏）：getParams 全量回读每个 idBytes 都是一次原生小
// 分配，旧实现靠 finally 里的手工"白名单"释放，实测 146 次分配只释放 85
// 个指针（数组 id 另计 7+7）。现在所有 id 经 NativeIdArena 分配、dispose
// 统一释放，恰好一次。
//
// R8（isolate 代际）：旧 spawn 回调只查 _disposed，重启窗口里迟到的实例会
// 覆盖 _iso 且无人回收；_restartIsolateAsync 在首实例未 spawn 完成时读到
// _iso==null 就直接再 spawn。现在 spawn 回调核对单调代际、重启先等 spawn
// 落定再停旧实例。
//
// 运行时断言覆盖 NativeIdArena（纯 Dart + package:ffi，无需引擎库）；
// spawn/restart 的行为依赖真实 isolate 与引擎，按本仓既有惯例做源码审计
// （同 config_and_presets_test.dart 的 P-032 守卫模式）。
import 'dart:convert';
import 'dart:ffi';

import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

void main() {
  group('NativeIdArena（R7）', () {
    test('分配即登记：dispose 恰好释放一次且幂等', () {
      final freed = <Pointer<Uint8>>{};
      var frees = 0;
      final arena = NativeIdArena(free: (p) {
        frees++;
        freed.add(p);
      });
      final a = arena.id('bass.enable');
      final b = arena.id('channels.mode');
      final comp = List.generate(7, (i) => arena.id('comp.freq${i + 1}'));
      expect(arena.length, 9);
      expect({a, b, ...comp}.length, 9, reason: '每个 id 都是独立分配');
      arena.dispose();
      expect(frees, 9, reason: '每个登记的缓冲区恰好释放一次');
      expect(freed.length, 9);
      expect(arena.length, 0);
      arena.dispose();
      expect(frees, 9, reason: '重复 dispose 不得二次释放');
    });

    test('id 缓冲区内容正确且 NUL 结尾', () {
      final arena = NativeIdArena();
      try {
        final p = arena.id('bass.gain');
        final bytes = p.asTypedList(10).toList();
        expect(utf8.decode(bytes.sublist(0, 9)), 'bass.gain');
        expect(bytes[9], 0, reason: 'C 侧按 NUL 结尾解析参数 id');
      } finally {
        arena.dispose();
      }
    });

    test('getParams 不再维护手工释放白名单（源码审计）', () {
      final iso = readRepoSource('lib/engine/audio_isolate.dart');
      expect(iso.contains('for (final q in ['), isFalse,
          reason: '白名单式释放已由所有权容器取代（R7 的结构性根因）');
      final src = readRepoSource('lib/engine/isolate/audio_control_ops.dart');
      expect(src.contains('final idArena = NativeIdArena();'), isTrue);
      expect(src.contains('idArena.dispose();'), isTrue);
    });
  });

  group('isolate spawn 代际（R8，源码审计）', () {
    test('spawn 回调核对代际；重启先等 spawn 落定再停旧实例', () {
      final stateCore = readRepoSource('lib/core/state/state_core.dart');
      final state = readRepoSource('lib/core/state.dart');

      expect(state.contains('int _spawnSeq = 0;'), isTrue);
      expect(state.contains('Future<void>? _spawnSettled;'), isTrue);

      final spawnMatch =
          RegExp(r'_spawnSettled\s*=\s*spawned\s*\.then\(\(iso\)')
              .firstMatch(stateCore);
      expect(spawnMatch, isNotNull, reason: 'spawn 落定 future 必须被记录');
      final spawnIdx = spawnMatch!.start;
      // 回调体按括号配对提取，不用固定 800 字符窗口（TST2-16）。
      final spawnOpen = stateCore.indexOf('{', spawnIdx);
      final (sb, se) = matchDelimiter(stateCore, spawnOpen, '{', '}');
      final spawnBody = stateCore.substring(sb, se);
      expect(spawnBody.contains('token != _spawnSeq'), isTrue,
          reason: '迟到的 spawn 回调必须核对代际');
      expect(spawnBody.contains('iso.kill(priority: Isolate.immediate)'),
          isTrue,
          reason: '代际过期/已 dispose 的实例必须立即回收');
      expect(spawnBody.contains('_iso = iso;'), isTrue);

      final awaitIdx = stateCore.indexOf('await pending;');
      final oldIsoIdx = stateCore.indexOf('final oldIso = _iso;');
      expect(awaitIdx, greaterThan(0), reason: '重启必须先等 spawn 落定');
      expect(oldIsoIdx, greaterThan(awaitIdx),
          reason: '先落定再取旧实例——否则首启未完成时再 spawn 会遗留旧 isolate');
    });
  });
}
