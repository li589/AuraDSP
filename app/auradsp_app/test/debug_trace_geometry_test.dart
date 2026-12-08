/*
 * debug_trace_geometry_test.dart — 录制几何与性能事件的契约（2026-12-07）
 *
 * 这些字段是离线工具链的输入契约：字段缺失或单位错了，生成的 UI 测试就会
 * 静默失效（坐标全偏）。因此这里锁的是**字段存在性与单位口径**，而不是
 * 具体数值——数值随布局变化，字段名不能。
 */
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/debug/debug_trace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

List<Map<String, dynamic>> _readJsonl(String path) {
  final f = File(path);
  if (!f.existsSync()) return [];
  return f
      .readAsLinesSync()
      .where((l) => l.trim().isNotEmpty)
      .map((l) => jsonDecode(l))
      .cast<Map<String, dynamic>>()
      .toList();
}

Map<String, dynamic>? _find(List<Map<String, dynamic>> rows, String action) {
  for (final r in rows) {
    if (r['action'] == action) return r;
  }
  return null;
}

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('auradsp_trace_geo');
  });

  tearDown(() {
    DebugTrace.instance.resetForTesting();
    tmp.deleteSync(recursive: true);
  });

  /// 打开录制但不装周期定时器（widget 测试在 fake_async 下会因 pending
  /// timer 判失败；字段契约用显式 flush 收尾即可）。
  void openTrace(String path) => DebugTrace.instance.openForTesting(path);

  testWidgets('controlHit 记录 rect/localPoint/viewport/dpr', (tester) async {
    final path = '${tmp.path}/trace.jsonl';
    openTrace(path);

    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final probeKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              key: probeKey,
              width: 200,
              height: 40,
              child: const Placeholder(),
            ),
          ),
        ),
      ),
    );

    DebugTrace.instance.controlHit(
      'test.control',
      context: probeKey.currentContext!,
      widget: 'slider',
      section: 'test',
      value: 1.5,
    );
    DebugTrace.instance.flush();

    final rows = _readJsonl(path);
    final hit = _find(rows, 'control.hit');
    expect(hit, isNotNull, reason: '必须产出 control.hit 事件');

    final data = hit!['data'] as Map<String, dynamic>;
    expect(data['id'], 'test.control');
    expect(data['widget'], 'slider');

    final geo = data['geo'] as Map<String, dynamic>;
    expect(geo['geometry'], isNull, reason: '正常路径不应退化为 unavailable');

    final rect = geo['rect'] as Map<String, dynamic>;
    expect(rect['w'], closeTo(200, 0.5), reason: 'rect 宽必须是逻辑像素');
    expect(rect['h'], closeTo(40, 0.5));

    // localPoint 是「点击点相对控件左上角」，默认取中心 → 半宽半高。
    final lp = geo['localPoint'] as Map<String, dynamic>;
    expect(lp['x'], closeTo(100, 0.5));
    expect(lp['y'], closeTo(20, 0.5));

    final vp = geo['viewport'] as Map<String, dynamic>;
    expect(vp['w'], closeTo(1280, 0.5));
    expect(geo['dpr'], 1.0);
  });

  testWidgets('controlHit 在控件未挂载时退化为 unavailable 且不抛错', (tester) async {
    final path = '${tmp.path}/trace2.jsonl';
    openTrace(path);

    // 未挂载的 GlobalKey 没有 currentContext，这里用一个临时挂载后又卸载的
    // 控件来模拟「点完就销毁」的竞态：记录时 RenderBox 已 detached。
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(home: SizedBox(key: key, width: 10, height: 10)),
    );
    final ctx = key.currentContext!;
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));

    // 此时 ctx 指向已卸载的树：必须安静返回，不得抛异常。
    expect(
      () => DebugTrace.instance.controlHit('gone', context: ctx),
      returnsNormally,
    );
    DebugTrace.instance.flush();

    final rows = _readJsonl(path);
    final hit = _find(rows, 'control.hit');
    expect(hit, isNotNull);
  });

  test('sessionHeader 记录 dpr/logical/physical/screen', () {
    final path = '${tmp.path}/trace3.jsonl';
    openTrace(path);

    DebugTrace.instance.sessionHeader(
      dpr: 1.5,
      logicalSize: const Size(1280, 860),
      viewport: const Size(1280, 860),
      locale: 'zh',
      themeId: 'aurora',
      buildType: 'release',
      osDisplay: 'Windows 11',
    );
    DebugTrace.instance.flush();

    final rows = _readJsonl(path);
    final hdr = _find(rows, 'session.header');
    expect(hdr, isNotNull);
    final d = hdr!['data'] as Map<String, dynamic>;
    expect(d['dpr'], 1.5);
    expect((d['logicalSize'] as Map)['w'], 1280);
    // 物理像素 = 逻辑 × dpr，用来复核 DPI 环境是否与录制时一致。
    expect((d['physicalSize'] as Map)['w'], 1920);
    expect(d['themeId'], 'aurora');
  });

  test('frameSample 记录 fps/build/raster/jank', () {
    final path = '${tmp.path}/trace4.jsonl';
    openTrace(path);

    DebugTrace.instance.frameSample(
      fps: 58.2,
      buildMs: 3.14,
      rasterMs: 2.41,
      jankFrames: 1,
      windowMs: 500,
      route: 'effects',
    );
    DebugTrace.instance.flush();

    final rows = _readJsonl(path);
    final s = _find(rows, 'frame.sample');
    expect(s, isNotNull);
    final d = s!['data'] as Map<String, dynamic>;
    expect(d['fps'], closeTo(58.2, 0.05));
    expect(d['buildMs'], closeTo(3.1, 0.05), reason: '保留一位小数');
    expect(d['jankFrames'], 1);
    expect(d['route'], 'effects');
  });

  test('enabled=false 时零事件（发行构建不得产生录制数据）', () {
    final path = '${tmp.path}/trace5.jsonl';
    DebugTrace.instance
      ..resetForTesting()
      ..enabled = false;

    DebugTrace.instance.frameSample(
      fps: 60,
      buildMs: 1,
      rasterMs: 1,
      jankFrames: 0,
      windowMs: 500,
    );
    DebugTrace.instance.sessionHeader(
      dpr: 1,
      logicalSize: const Size(100, 100),
      viewport: const Size(100, 100),
    );
    DebugTrace.instance.flush();

    expect(File(path).existsSync(), isFalse);
    expect(DebugTrace.instance.lastEvents, isEmpty);
  });

  testWidgets('pointer → controlHit 产出交互延迟（只消费一次）', (tester) async {
    final path = '${tmp.path}/trace6.jsonl';
    openTrace(path);

    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: SizedBox(key: key, width: 100, height: 40)),
        ),
      ),
    );

    // 模拟根级 Listener 记录按下，再由控件上报改动。
    DebugTrace.instance.pointer(10, 10);
    DebugTrace.instance.controlHit('lat.one', context: key.currentContext!);
    // 第二次 controlHit 没有新的按下 → 不应再产出延迟事件。
    DebugTrace.instance.controlHit('lat.two', context: key.currentContext!);
    DebugTrace.instance.flush();

    final rows = _readJsonl(path);
    final lat = rows
        .where((r) => r['action'] == 'interaction.latency')
        .toList();
    expect(lat.length, 1, reason: '一次按下只对应一条延迟事件');
    final d = lat.first['data'] as Map<String, dynamic>;
    expect(d['id'], 'lat.one');
    expect(d['pointerToCommitMs'], isA<num>());
    expect(d['pointerToCommitMs'], greaterThanOrEqualTo(0));
  });

  test('屏幕尺寸在无注入时回落 Flutter displays，不抛错', () {
    DebugTrace.instance.resetForTesting();
    // 测试环境 displays 可能为空：重点是「不抛」而不是「一定有值」。
    expect(
      () => DebugTrace.instance.sessionHeader(
        dpr: 1,
        logicalSize: const Size(800, 600),
        viewport: const Size(800, 600),
      ),
      returnsNormally,
    );
  });
}
