/*
 * page_scroll_trace_test.dart — 页面主滚动录制：offset 0 也记、key 带页面标识
 *（APP-33，批 E11，2026-12-21）。
 *
 * 旧实现只在 pixels > 0.5 时记一条、且所有 PageScaffold 共用 key
 * 'page.scroll'：回顶后回放仍按旧偏移算坐标；多页滚动无法区分。
 */
import 'package:auradsp_app/core/debug/debug_trace.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app({String? pageId}) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(
        body: PageScaffold(
          pageId: pageId,
          title: 'Scroll Trace',
          children: const [
            SizedBox(height: 300),
            SizedBox(height: 2000),
          ],
        ),
      ),
    );

List<DebugEvent> _scrolls() => DebugTrace.instance.lastEvents
    .where((e) => e.cat == 'ui' && e.action == 'scroll')
    .toList();

void main() {
  setUp(() {
    DebugTrace.instance.resetForTesting();
    DebugTrace.instance.enabled = true;
  });
  tearDown(() => DebugTrace.instance.resetForTesting());

  testWidgets('滚动停止即记录，key 含 pageId；滚回顶部（offset 0）也记录',
      (tester) async {
    await tester.pumpWidget(_app(pageId: 'effects'));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    var events = _scrolls();
    expect(events, isNotEmpty, reason: '滚动停止必须产生一条 ui/scroll');
    expect(events.last.data?['id'], 'page.scroll.effects',
        reason: 'key 必须带页面标识，不再共用 page.scroll');
    expect(events.last.data?['offset'], greaterThan(0.5));

    // 滚回顶部：offset == 0 也必须记录（旧实现 >0.5 才记）。
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 800));
    await tester.pumpAndSettle();
    events = _scrolls();
    expect(events.last.data?['id'], 'page.scroll.effects');
    expect(events.last.data?['offset'], 0.0,
        reason: '回顶（offset 0）必须记录，回放才知道坐标已复位');
  });

  testWidgets('未传 pageId 时回退旧 key（兼容）', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    final events = _scrolls();
    expect(events, isNotEmpty);
    expect(events.last.data?['id'], 'page.scroll');
  });
}
