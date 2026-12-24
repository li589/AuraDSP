import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/debug/debug_trace.dart';
import 'package:auradsp_app/engine/debug_log.dart';
import 'package:auradsp_app/features/debug/debug_hud.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('--debug-log 生成 JSONL，ui/param/engine 事件同流', () {
    final dir = Directory.systemTemp.createTempSync('aura_dbg_test_');
    final path = '${dir.path}/trace.jsonl';
    final t = DebugTrace.instance;
    t.resetForTesting();
    t.initFromArgs(['--debug', '--debug-log=$path']);
    expect(t.enabled, isTrue);
    // 未接 key 的控件退化为 tap：有 ui 事件，但不登记（不进覆盖率）。
    t.tap('switch', 'eq.enable');
    t.paramSent('eq.enable', 1, kind: 'int');
    t.paramAck('eq.enable', 0, 12, value: 1);
    t.flush();
    final lines = File(path)
        .readAsLinesSync()
        .where((l) => l.trim().isNotEmpty)
        .toList();
    expect(lines, isNotEmpty);
    final rows = lines
        .map((l) => jsonDecode(l) as Map<String, dynamic>)
        .toList();
    expect(rows.any((r) => r['cat'] == 'ui' && r['action'] == 'tap'), isTrue);
    // 旧通道 uiControl 已删（2026-12-13 ui 事件合并成单通道）：不得再出现。
    expect(
      rows.any((r) => r['cat'] == 'ui' && r['action'] == 'control'),
      isFalse,
    );
    expect(
      rows.any((r) => r['cat'] == 'param' && r['action'] == 'send'),
      isTrue,
    );
    expect(
      rows.any((r) => r['cat'] == 'engine' && r['action'] == 'ack'),
      isTrue,
    );
    expect(t.controlCount, 0, reason: 'tap 不是可录控件，不登记');
    t.registerControl('param.eq.enable', kind: 'switch');
    expect(t.controlCount, 1);
    t.registerControl('param.eq.enable', kind: 'switch');
    expect(t.controlCount, 1, reason: '同一 id 只登记一次');
    expect(t.hitCount, 0);
    expect(t.ackCount, greaterThanOrEqualTo(1));
    // HUD 单行摘要：回执必须写成 rc=0，不能落成 “id = 0”（会被误读成参数值）。
    final ackEv = t.lastEvents.lastWhere((e) => e.cat == 'engine');
    expect(ackEv.oneLine, contains('val=1'));
    expect(ackEv.oneLine, contains('rc=0'));
    expect(ackEv.oneLine, contains('took=12ms'));
    expect(ackEv.oneLine, isNot(contains(' = 0')));
    final sendEv = t.lastEvents.lastWhere((e) => e.cat == 'param');
    expect(sendEv.oneLine, contains('= 1'));
    t.resetForTesting();
    dir.deleteSync(recursive: true);
  });

  testWidgets('HUD 自动跟随新事件（无需点标题），回执显示 rc=0', (tester) async {
    final dir = Directory.systemTemp.createTempSync('aura_dbg_hud_');
    final path = '${dir.path}/trace.jsonl';
    final t = DebugTrace.instance;
    t.resetForTesting();
    t.initFromArgs(['--debug', '--debug-log=$path']);

    final probeKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              const Positioned(right: 12, bottom: 12, child: DebugTraceHud()),
              Positioned(
                left: 12,
                top: 12,
                child: SizedBox(
                  key: probeKey,
                  width: 120,
                  height: 30,
                  child: const Placeholder(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    t.tap('switch', 'eq.enable');
    t.paramSent('eq.enable', 1, kind: 'int');
    t.paramAck('eq.enable', 0, 5, value: 1);
    t.registerControl('param.eq.enable', kind: 'switch');
    // 面板靠 150ms 轮询采样；事件里发生在 build 阶段也不影响显示。
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.textContaining('ack eq.enable val=1 rc=0 took=5ms'),
      findsOneWidget,
    );
    expect(find.textContaining('send eq.enable = 1'), findsOneWidget);
    expect(find.textContaining('ACK 1'), findsOneWidget);
    // HUD 头部是录制覆盖率：已点过的可录控件 / 构建期登记的可录控件。
    expect(find.textContaining('UI 0/1'), findsOneWidget);
    t.controlHit(
      'param.eq.enable',
      context: probeKey.currentContext!,
      widget: 'switch',
      section: 'eq',
      param: 'eq.enable',
      value: true,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('UI 1/1'), findsOneWidget);

    t.resetForTesting();
    dir.deleteSync(recursive: true);
  });

  testWidgets('窄屏 HUD 不溢出，运行时开关立即挂载/卸下', (tester) async {
    final t = DebugTrace.instance;
    t.resetForTesting();
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DebugHudOverlay(child: const SizedBox.expand()),
        ),
      ),
    );
    expect(find.byType(DebugTraceHud), findsNothing);

    t.enabled = true;
    await tester.pump();
    expect(find.byType(DebugTraceHud), findsOneWidget);
    expect(tester.takeException(), isNull);
    final size = tester.getSize(find.byType(DebugTraceHud));
    expect(size.width, lessThanOrEqualTo(320 - 24));
    final bottom = tester.getBottomLeft(find.byType(DebugTraceHud)).dy;
    expect(bottom, lessThanOrEqualTo(640 - 76 + 0.1),
        reason: '窄屏 HUD 应抬到底栏上方');

    t.enabled = false;
    await tester.pump();
    expect(find.byType(DebugTraceHud), findsNothing);
    t.resetForTesting();
  });

  testWidgets('单通道：一次命中只出一条 control.hit，登记 id ≡ 命中 id', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              key: key,
              width: 120,
              height: 30,
              child: const Placeholder(),
            ),
          ),
        ),
      ),
    );
    final t = DebugTrace.instance
      ..resetForTesting()
      ..enabled = true;
    // 构建期登记（可录控件的分母）。
    t.registerControl('param.eq.enable', kind: 'switch');
    // 参数绑定控件带引擎参数 id；非参数控件不带。
    t.controlHit(
      'param.eq.enable',
      context: key.currentContext!,
      widget: 'switch',
      section: 'eq',
      param: 'eq.enable',
      value: true,
    );
    t.controlHit(
      'convolver.openIr',
      context: key.currentContext!,
      widget: 'chip',
      section: 'convolver',
      label: 'open',
    );
    final ui = t.lastEvents.where((e) => e.cat == 'ui').toList();
    expect(ui.map((e) => e.action).toList(), <String>[
      'control.register', // 构建期登记
      'control.hit',
      'control.register', // 没在构建期登记的控件，命中时兜底登记（恰好一次）
      'control.hit',
    ], reason: 'ui 类事件只有登记与命中两种，一次交互一条');
    expect(ui[1].data?['param'], 'eq.enable');
    expect(ui[1].data?['id'], 'param.eq.enable', reason: '录制 id 与登记 id 逐字相同');
    expect(ui[3].data, isNot(contains('param')), reason: '没传 param 就不写这个字段');
    expect(t.controlCount, 2);
    expect(t.hitCount, 2);
    t.resetForTesting();
    expect(t.controlCount, 0);
    expect(t.hitCount, 0);
  });

  test('未传 --debug 时零文件、零事件', () {
    final t = DebugTrace.instance;
    t.resetForTesting();
    t.initFromArgs(const []);
    expect(t.enabled, isFalse);
    t.tap('switch', 'eq.enable');
    t.registerControl('param.eq.enable', kind: 'switch');
    t.flush();
    expect(t.lastEvents, isEmpty);
  });

  test('既有日志超轮转上限时打开即轮转（2026-11-08 审计·调试低4）', () {
    final dir = Directory.systemTemp.createTempSync('aura_dbg_rot_');
    final path = '${dir.path}/trace.jsonl';
    File(path).writeAsStringSync('x' * (kLogRotateCapBytes + 1));
    final t = DebugTrace.instance;
    t.resetForTesting();
    t.initFromArgs(['--debug', '--debug-log=$path']);
    expect(t.enabled, isTrue);
    final bak = File('$path.1');
    expect(bak.existsSync(), isTrue, reason: '旧日志应改名 .1 留证');
    expect(bak.lengthSync(), kLogRotateCapBytes + 1);
    t.event('debug', 'after.rotate');
    t.flush();
    final first = File(path).readAsLinesSync().first;
    expect(
      (jsonDecode(first) as Map)['action'],
      'session.start',
      reason: '新文件应从本会话的 session.start 开始',
    );
    t.resetForTesting();
    dir.deleteSync(recursive: true);
  });

  test('长字符串事件被截断，避免把脚本源码写满日志', () {
    final dir = Directory.systemTemp.createTempSync('aura_dbg_trunc_');
    final path = '${dir.path}/trace.jsonl';
    final t = DebugTrace.instance;
    t.resetForTesting();
    t.initFromArgs(['--debug', '--debug-log=$path']);
    t.paramSent('liveprog.code', 'x' * 5000, kind: 'string');
    t.flush();
    final rows = File(path)
        .readAsLinesSync()
        .where((l) => l.trim().isNotEmpty)
        .map((l) => jsonDecode(l) as Map<String, dynamic>)
        .toList();
    final send = rows.firstWhere(
      (r) => r['action'] == 'send' && r['cat'] == 'param',
    );
    final value = (send['data'] as Map)['value'] as String;
    expect(value.length, lessThan(300), reason: '长文本必须截断');
    t.resetForTesting();
    dir.deleteSync(recursive: true);
  });
}
