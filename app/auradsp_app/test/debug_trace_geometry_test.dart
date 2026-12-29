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
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '_ui_probe.dart';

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
      maxBuildMs: 9.6,
      maxRasterMs: 7.2,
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
    expect(d['maxBuildMs'], closeTo(9.6, 0.05));
    expect(d['maxRasterMs'], closeTo(7.2, 0.05));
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

  testWidgets('ParamChoiceChips 每个选项上报自身几何而非整个 Wrap', (tester) async {
    final path = '${tmp.path}/trace_choice.jsonl';
    openTrace(path);
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.setParam(ParamRegistry.tubeEnable, true);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        home: Scaffold(
          body: Center(
            child: ParamChoiceChips(
              param: ParamRegistry.tubeStyle,
              model: m,
              labels: const ['A', 'B', 'C'],
            ),
          ),
        ),
      ),
    );

    final expectedRects = <String, Rect>{
      for (var i = 0; i < 3; i++)
        'tube.style#$i': tester.getRect(find.byKey(ValueKey('tube.style#$i'))),
    };
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(ValueKey('tube.style#$i')));
      await tester.pump();
    }
    DebugTrace.instance.flush();

    final rows = _readJsonl(path);
    final hits = rows
        .where((r) => r['action'] == 'control.hit')
        .map((r) => r['data'] as Map<String, dynamic>)
        .where((d) => (d['id'] as String?)?.startsWith('tube.style#') ?? false)
        .toList();
    expect(hits.length, 3);
    for (final hit in hits) {
      final id = hit['id'] as String;
      final geo = hit['geo'] as Map<String, dynamic>;
      final rect = geo['rect'] as Map<String, dynamic>;
      final actual = Rect.fromLTWH(
        (rect['x'] as num).toDouble(),
        (rect['y'] as num).toDouble(),
        (rect['w'] as num).toDouble(),
        (rect['h'] as num).toDouble(),
      );
      final expected = expectedRects[id]!;
      expect(actual.center.dx, closeTo(expected.center.dx, 0.5));
      expect(actual.center.dy, closeTo(expected.center.dy, 0.5));
      expect(actual.width, closeTo(expected.width, 0.5));
      expect(actual.height, closeTo(expected.height, 0.5));
    }
  });

  testWidgets('ParamSlider 只上报一次稳定 id，几何与 Slider key 同源', (tester) async {
    final path = '${tmp.path}/trace_slider.jsonl';
    openTrace(path);
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.setParam(ParamRegistry.tubeEnable, true);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        home: Scaffold(
          body: Center(
            child: ParamSlider(
              param: ParamRegistry.tubeGain,
              model: m,
              customLabel: 'Gain',
            ),
          ),
        ),
      ),
    );

    const id = 'param.tube.gain';
    final finder = find.byKey(const ValueKey(id));
    expect(finder, findsOneWidget);
    final expected = tester.getRect(finder);
    await tester.drag(finder, const Offset(40, 0));
    await tester.pumpAndSettle();
    DebugTrace.instance.flush();

    final rows = _readJsonl(path);
    final hits = rows
        .where((r) => r['action'] == 'control.hit')
        .map((r) => r['data'] as Map<String, dynamic>)
        .where((d) => d['id'] == id)
        .toList();
    expect(hits, isNotEmpty);
    for (final hit in hits) {
      final geo = hit['geo'] as Map<String, dynamic>;
      final rect = geo['rect'] as Map<String, dynamic>;
      final actual = Rect.fromLTWH(
        (rect['x'] as num).toDouble(),
        (rect['y'] as num).toDouble(),
        (rect['w'] as num).toDouble(),
        (rect['h'] as num).toDouble(),
      );
      expect(actual.center.dx, closeTo(expected.center.dx, 0.5));
      expect(actual.center.dy, closeTo(expected.center.dy, 0.5));
      expect(actual.width, closeTo(expected.width, 0.5));
      expect(actual.height, closeTo(expected.height, 0.5));
    }
  });

  testWidgets('外壳导航/顶栏/设置分类使用稳定 key id 与自身几何', (tester) async {
    final path = '${tmp.path}/trace_shell.jsonl';
    openTrace(path);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final model = await pumpAuraApp(tester, size: const Size(1280, 900));
    Future<void> tapAndCheck(String id, Finder finder) async {
      final expected = tester.getRect(finder);
      await tester.tap(finder);
      // 外壳页可能有持续运行的电平/氛围动画，不能用 pumpAndSettle。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      DebugTrace.instance.flush();
      final rows = _readJsonl(path);
      final hits = rows
          .where((r) => r['action'] == 'control.hit')
          .map((r) => r['data'] as Map<String, dynamic>)
          .where((d) => d['id'] == id)
          .toList();
      final hit = hits.isEmpty ? null : hits.last;
      expect(hit, isNotNull, reason: '缺少 $id 的录制事件');
      final geo = hit!['geo'] as Map<String, dynamic>;
      final rect = geo['rect'] as Map<String, dynamic>;
      final actual = Rect.fromLTWH(
        (rect['x'] as num).toDouble(),
        (rect['y'] as num).toDouble(),
        (rect['w'] as num).toDouble(),
        (rect['h'] as num).toDouble(),
      );
      expect(actual.center.dx, closeTo(expected.center.dx, 0.5));
      expect(actual.center.dy, closeTo(expected.center.dy, 0.5));
      expect(actual.width, closeTo(expected.width, 0.5));
      expect(actual.height, closeTo(expected.height, 0.5));
    }

    await tapAndCheck(
      'shell.railNav.chain',
      find.byKey(const ValueKey('shell.railNav.chain')),
    );
    await tapAndCheck(
      'shell.topAction.settings',
      find.byKey(const ValueKey('shell.topAction.settings')),
    );
    await tapAndCheck(
      'settings.cat.1',
      find.byKey(const ValueKey('settings.cat.1')),
    );

    // 先关闭设置对话框，再缩到窄屏。底部导航走另一个 _BottomNavItem
    // 实现，id 也必须来自 key；停在 chain 页时重复点击仍会上报。
    await ensureAuraTestPage(tester, model, page: AuraTestPage.chain);
    tester.view.physicalSize = const Size(360 * 1.5, 800 * 1.5);
    tester.view.devicePixelRatio = 1.5;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tapAndCheck(
      'shell.nav.chain',
      find.byKey(const ValueKey('shell.nav.chain')),
    );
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
