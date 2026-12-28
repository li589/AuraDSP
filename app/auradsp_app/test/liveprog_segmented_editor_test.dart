/*
 * liveprog_segmented_editor_test.dart — 大单行脚本分段段落编辑器（2026-12-28 立项）
 *
 * 首期只接管「无换行且 >= 64KB」的脚本：显示层按 8KB 左右切段分别排版，
 * 输入层用不可见超宽 EditableText 代理键盘/IME/剪贴板。本文件覆盖：
 *   1. 阈值与单行判定；
 *   2. 200KB 单行确实走分段编辑器、分段数 > 1、总高接近整段排版、行号对齐；
 *   3. 点选/拖选/双击选词/三击选行（大选区不崩）；
 *   4. 上下/PageUp/PageDown 与 Ctrl+A；
 *   5. 输入文本、输入换行切回 TextField、删换行切回分段，输入连接保持；
 *   6. 滚轮滚动与 A+ 缩放后行号仍对齐；
 *   7. 查找高亮只画视口内命中，查找定位滚动到末尾命中；
 *   8. compact 全屏编辑器同样走分段；
 *   9. 非 ASCII / UTF-16 代理对不崩溃且可输入。
 */
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/editor_search_overlay.dart';
import 'package:auradsp_app/features/liveprog/eel_editor_support.dart';
import 'package:auradsp_app/features/liveprog/find_replace_bar.dart';
import 'package:auradsp_app/features/liveprog/line_number_gutter.dart';
import 'package:auradsp_app/features/liveprog/segmented_editor.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final AppLocalizations _en = lookupAppLocalizations(const Locale('en'));

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

String _bigSingleLine({int minLength = 200 * 1024, String prefix = '', String suffix = ''}) {
  final base = 'x = spl0 * 0.5 + sin(i * 0.1); // comment ';
  final sb = StringBuffer(prefix);
  while (sb.length < minLength) {
    sb.write(base);
  }
  sb.write(suffix);
  return sb.toString();
}

Future<void> _pumpPage(
  WidgetTester tester,
  AppModel model,
  String code, {
  Size size = const Size(1280, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  model.lpDraftCode = code;
  await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
  await tester.pumpAndSettle();
}

RenderSegmentedEditor _segmented(WidgetTester tester) =>
    tester.allRenderObjects.whereType<RenderSegmentedEditor>().first;

EelSyntaxTextEditingController _controller(WidgetTester tester) =>
    tester.widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor).first).controller;

SearchHighlightPainter _searchPainter(WidgetTester tester) {
  final cp = tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .firstWhere((w) => w.painter is SearchHighlightPainter);
  return cp.painter as SearchHighlightPainter;
}

void _expectGutterAligned(WidgetTester tester, RenderSegmentedEditor ro) {
  final gutter = find.byType(LineNumberGutter).first;
  final line1 = find.descendant(of: gutter, matching: find.text('1'));
  if (line1.evaluate().isEmpty) return;
  final expected = ro.localToGlobal(Offset(0, ro.topOfLine(0)!)).dy;
  final actual = tester.getRect(line1).top;
  expect((actual - expected).abs(), lessThanOrEqualTo(1.0),
      reason: '行号 1 与分段正文行顶错位');
}

Future<void> _tapAtTime(WidgetTester tester, Offset pos, Duration t) async {
  final g = await tester.createGesture();
  await g.down(pos, timeStamp: t);
  await g.up(timeStamp: t + const Duration(milliseconds: 10));
  await tester.pump();
}

Future<void> _dragAtTime(
    WidgetTester tester, Offset from, Offset delta, Duration t) async {
  final g = await tester.createGesture();
  await g.down(from, timeStamp: t);
  await g.moveBy(delta, timeStamp: t + const Duration(milliseconds: 10));
  await g.up(timeStamp: t + const Duration(milliseconds: 20));
  await tester.pump();
}

void main() {
  group('shouldUseSegmentedEditor', () {
    test('阈值与单行条件', () {
      expect(shouldUseSegmentedEditor(''), isFalse);
      expect(shouldUseSegmentedEditor('x' * (kSegmentedEditorThreshold - 1)), isFalse);
      expect(shouldUseSegmentedEditor('x' * kSegmentedEditorThreshold), isTrue);
      expect(shouldUseSegmentedEditor('${'x' * kSegmentedEditorThreshold}\n'), isFalse);
      expect(shouldUseSegmentedEditor('${'x' * (kSegmentedEditorThreshold + 10)}\n'), isFalse);
    });
  });

  group('大单行脚本分段渲染', () {
    testWidgets('200KB 单行走 SegmentedCodeEditor，分段数 > 1，总高接近整段排版，行号对齐', (tester) async {
      final code = _bigSingleLine();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      expect(find.byType(SegmentedCodeEditor), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      final ro = _segmented(tester);
      expect(ro.segmentCount, greaterThan(1));
      expect(ro.segmentCount, greaterThanOrEqualTo(20));
      expect(ro.preferredLineHeight, greaterThan(0));

      final seg = tester.widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor));
      final fullSpan = EelSyntaxHighlighter.build(
        text: code,
        baseStyle: seg.style,
        isDark: true,
        errorLines: const {},
      );
      final tp = TextPainter(
        text: fullSpan,
        strutStyle: seg.strutStyle,
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
        maxLines: null,
      )..layout(maxWidth: ro.size.width - seg.padding.horizontal);
      final expected = tp.height + seg.padding.vertical;
      tp.dispose();
      expect((ro.size.height - expected).abs() / expected, lessThan(0.03),
          reason: '分段边界只应引入少量额外换行');

      _expectGutterAligned(tester, ro);
    });

    testWidgets('点选、拖选、双击选词、三击选行', (tester) async {
      final code = _bigSingleLine();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      final rect = tester.getRect(find.byType(SegmentedCodeEditor));
      final pos = rect.topLeft + const Offset(120, 80);
      final ro = _segmented(tester);
      final ctrl = _controller(tester);
      Offset viewportLocal(Offset global) => global - rect.topLeft;

      // 点选。
      await _tapAtTime(tester, pos, Duration.zero);
      final tapOffset = ro.getPositionForViewportOffset(viewportLocal(pos)).offset;
      expect(ctrl.selection.isValid, isTrue);
      expect(ctrl.selection.isCollapsed, isTrue);
      expect(ctrl.selection.baseOffset, tapOffset);
      expect(tapOffset, greaterThan(0));

      // 拖选（等过双击判定窗口）。
      final dragEnd = pos + const Offset(240, 0);
      await _dragAtTime(tester, pos, const Offset(240, 0),
          const Duration(milliseconds: 400));
      final dragEndOffset =
          ro.getPositionForViewportOffset(viewportLocal(dragEnd)).offset;
      expect(ctrl.selection.isCollapsed, isFalse);
      expect(ctrl.selection.baseOffset, tapOffset);
      expect(ctrl.selection.extentOffset, dragEndOffset);

      // 双击选词。
      await _tapAtTime(tester, pos, const Duration(milliseconds: 800));
      await _tapAtTime(tester, pos, const Duration(milliseconds: 850));
      final word = ro.wordBoundaryAt(tapOffset);
      expect(ctrl.selection.start, word.start);
      expect(ctrl.selection.end, word.end);

      // 三击选行：单行脚本即整行（大选区只画视口内段，不崩）。
      await _tapAtTime(tester, pos, const Duration(milliseconds: 1200));
      await _tapAtTime(tester, pos, const Duration(milliseconds: 1250));
      await _tapAtTime(tester, pos, const Duration(milliseconds: 1300));
      final line = ro.lineRangeAt(tapOffset);
      expect(ctrl.selection.start, line.start);
      expect(ctrl.selection.end, line.end);
      expect(ctrl.selection.start, 0);
      expect(ctrl.selection.end, code.length);
    });

    testWidgets('键盘上下、PageUp/PageDown 与 Ctrl+A', (tester) async {
      final code = _bigSingleLine();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      final rect = tester.getRect(find.byType(SegmentedCodeEditor));
      await tester.tapAt(rect.topLeft + const Offset(120, 80));
      await tester.pump();
      final ctrl = _controller(tester);
      final start = ctrl.selection.baseOffset;

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final down = ctrl.selection.baseOffset;
      expect(down, greaterThan(start));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(ctrl.selection.baseOffset, lessThan(down));

      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      final pageDown = ctrl.selection.baseOffset;
      expect(pageDown, greaterThan(down));

      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.pump();
      expect(ctrl.selection.baseOffset, lessThan(pageDown));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(ctrl.selection.start, 0);
      expect(ctrl.selection.end, code.length);
    });

    testWidgets('输入文本、输入换行切到 TextField、删换行切回分段，输入连接保持', (tester) async {
      final code = _bigSingleLine();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      final rect = tester.getRect(find.byType(SegmentedCodeEditor));
      await tester.tapAt(rect.topLeft + const Offset(120, 80));
      await tester.pump();
      final ctrl = _controller(tester);

      final withX = '${ctrl.text}x';
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: withX,
        selection: TextSelection.collapsed(offset: withX.length),
      ));
      await tester.pump();
      expect(ctrl.text, withX);

      final withNl = '${ctrl.text}\n';
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: withNl,
        selection: TextSelection.collapsed(offset: withNl.length),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(SegmentedCodeEditor), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.testTextInput.hasAnyClients, isTrue);

      final withY = '${ctrl.text}y';
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: withY,
        selection: TextSelection.collapsed(offset: withY.length),
      ));
      await tester.pump();
      expect(ctrl.text.endsWith('y'), isTrue);

      final single = ctrl.text.replaceAll('\n', '');
      ctrl.value = TextEditingValue(
        text: single,
        selection: TextSelection.collapsed(offset: single.length),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SegmentedCodeEditor), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.testTextInput.hasAnyClients, isTrue);

      final withZ = '${ctrl.text}z';
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: withZ,
        selection: TextSelection.collapsed(offset: withZ.length),
      ));
      await tester.pump();
      expect(ctrl.text.endsWith('z'), isTrue);
    });

    testWidgets('滚轮滚动与 A+ 缩放后行号仍对齐', (tester) async {
      final code = _bigSingleLine();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      final seg = tester.widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor));
      final scroll = seg.scrollController;
      expect(scroll.offset, 0);

      final center = tester.getCenter(find.byType(SegmentedCodeEditor));
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(center));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 300)));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));

      await tester.tap(find.byTooltip(_en.libEditorFontBigger).first);
      await tester.pumpAndSettle();
      final zoomed = tester.widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor));
      expect(zoomed.style.fontSize, greaterThan(seg.style.fontSize!));

      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      _expectGutterAligned(tester, _segmented(tester));
    });

    testWidgets('查找高亮只画视口内命中，查找定位滚动到末尾命中', (tester) async {
      final code = _bigSingleLine(prefix: 'NEEDLE_START ', suffix: ' NEEDLE_END');
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      await tester.tap(find.text(_en.lpMenuEdit));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_en.lpEditFindReplace));
      await tester.pumpAndSettle();
      expect(find.byType(FindReplaceBar), findsOneWidget);
      final findField = find
          .descendant(of: find.byType(FindReplaceBar), matching: find.byType(TextField))
          .first;

      await tester.enterText(findField, 'spl0');
      await tester.pumpAndSettle();
      final ctrl = _controller(tester);
      expect(ctrl.searchMatches.length, greaterThan(1000));
      final visible = _searchPainter(tester).visibleRects();
      expect(visible.length, greaterThan(0));
      expect(visible.length, lessThan(100));
      expect(visible.length, lessThan(ctrl.searchMatches.length ~/ 10));

      ctrl.selection = const TextSelection.collapsed(offset: 0);
      await tester.enterText(findField, 'NEEDLE');
      await tester.pumpAndSettle();
      expect(ctrl.searchMatches.length, 2);
      expect(ctrl.selection.start, 0);

      await tester.tap(find.byTooltip(_en.lpFindNext).first);
      await tester.pumpAndSettle();
      final needle = code.indexOf('NEEDLE_END');
      expect(ctrl.selection.start, needle);
      final scroll = tester.widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor)).scrollController;
      expect(scroll.offset, greaterThan(1000));

      final ro = _segmented(tester);
      final viewportHeight = tester.getSize(find.byType(SegmentedCodeEditor)).height;
      final localTop = ro.topOfOffset(needle)! - scroll.offset;
      expect(localTop, greaterThanOrEqualTo(0));
      expect(localTop, lessThanOrEqualTo(viewportHeight));
      expect(_searchPainter(tester).visibleRects().length, 1);
    });

    testWidgets('compact 全屏编辑器同样使用分段编辑器', (tester) async {
      final code = _bigSingleLine();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code, size: const Size(500, 900));

      expect(find.byType(SegmentedCodeEditor), findsOneWidget);
      await tester.tap(find.byTooltip(_en.lpExpandEditor).first);
      await tester.pumpAndSettle();
      expect(find.byType(SegmentedCodeEditor), findsNWidgets(2));
      final ros = tester.allRenderObjects.whereType<RenderSegmentedEditor>().toSet().toList();
      expect(ros.length, 2);
      for (final ro in ros) {
        expect(ro.segmentCount, greaterThan(1));
      }

      await tester.tap(find.byTooltip(_en.lpCollapseEditor).first);
      await tester.pumpAndSettle();
      expect(find.byType(SegmentedCodeEditor), findsOneWidget);
    });

    testWidgets('非 ASCII 与 UTF-16 代理对单行脚本可渲染、可定位、可输入', (tester) async {
      final base = '中文😀x = 1; ';
      final sb = StringBuffer();
      while (sb.length < 70 * 1024) {
        sb.write(base);
      }
      final code = sb.toString();
      expect(shouldUseSegmentedEditor(code), isTrue);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      expect(find.byType(SegmentedCodeEditor), findsOneWidget);
      final ro = _segmented(tester);
      expect(ro.segmentCount, greaterThan(1));

      final rect = tester.getRect(find.byType(SegmentedCodeEditor));
      await tester.tapAt(rect.center);
      await tester.pump();
      final ctrl = _controller(tester);
      expect(ctrl.selection.isValid, isTrue);
      expect(ctrl.selection.baseOffset, inInclusiveRange(0, code.length));

      final withEmoji = '${ctrl.text}😀';
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: withEmoji,
        selection: TextSelection.collapsed(offset: withEmoji.length),
      ));
      await tester.pump();
      expect(ctrl.text.endsWith('😀'), isTrue);
      expect(ctrl.text.length, code.length + 2);
    });
  });
}
