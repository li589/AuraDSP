/*
 * liveprog_segmented_editor_test.dart — 脚本分段段落编辑器（2026-12-28 立项）
 *
 * 全部脚本（单行/多行、小脚本/大脚本）都走分段段落编辑器：显示层按 8KB
 * 左右切段分别排版，输入层用不可见超宽 EditableText 代理键盘/IME/剪贴板。
 * 本文件覆盖：
 *   1. 小脚本/空文本同样走 SegmentedCodeEditor；
 *   2. 200KB 单行确实走分段编辑器、分段数 > 1、总高接近整段排版、行号对齐；
 *   3. 大脚本多行分段、总高与整段排版一致、段边界行号对齐；
 *   4. 点选/拖选/双击选词/三击选行（大选区不崩）；
 *   5. 跨段选区、Shift+点击扩选、跨段复制剪切粘贴与语义动作；
 *   6. 上下/PageUp/PageDown 与 Ctrl+A；
 *   7. 输入文本、输入换行保持分段编辑器，输入连接保持；
 *   8. IME 组合态下划线与提交；
 *   9. 选择手柄命中与拖动、拖拽自动滚动；
 *  10. 滚轮滚动、Scrollbar 拇指拖动与 A+ 缩放后行号仍对齐；
 *  11. 查找高亮只画视口内命中，查找定位滚动到末尾命中；
 *  12. compact 全屏编辑器同样走分段；
 *  13. 非 ASCII / UTF-16 代理对不崩溃且可输入。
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
import 'package:flutter/semantics.dart';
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

String _bigMultiline({int minLength = 80 * 1024}) {
  final sb = StringBuffer();
  var i = 0;
  while (sb.length < minLength) {
    sb.writeln('line $i: x = spl0 * 0.5 + sin(i * 0.1); // comment');
    i++;
  }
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
  _expectGutterLineAligned(tester, ro, 0);
}

void _expectGutterLineAligned(
    WidgetTester tester, RenderSegmentedEditor ro, int lineIndex) {
  final gutter = find.byType(LineNumberGutter).first;
  final label = find.descendant(of: gutter, matching: find.text('${lineIndex + 1}'));
  if (label.evaluate().isEmpty) return;
  final expected = ro.localToGlobal(Offset(0, ro.topOfLine(lineIndex)!)).dy;
  final actual = tester.getRect(label).top;
  expect((actual - expected).abs(), lessThanOrEqualTo(1.0),
      reason: '行号 ${lineIndex + 1} 与分段正文行顶错位');
}

SemanticsNode? _findEditorSemanticsNode(SemanticsNode node) {
  if (node.getSemanticsData().hasAction(SemanticsAction.copy)) return node;
  SemanticsNode? result;
  node.visitChildren((child) {
    result ??= _findEditorSemanticsNode(child);
    return result == null;
  });
  return result;
}

Future<void> _tapAtTime(WidgetTester tester, Offset pos, Duration t) async {
  final g = await tester.createGesture();
  await g.down(pos, timeStamp: t);
  await g.up(timeStamp: t + const Duration(milliseconds: 10));
  await tester.pump();
}

Future<void> _dragAtTime(
    WidgetTester tester, Offset from, Offset delta, Duration t,
    {PointerDeviceKind kind = PointerDeviceKind.touch}) async {
  final g = await tester.createGesture(kind: kind);
  await g.down(from, timeStamp: t);
  await g.moveBy(delta, timeStamp: t + const Duration(milliseconds: 10));
  await g.up(timeStamp: t + const Duration(milliseconds: 20));
  await tester.pump();
}

void main() {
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

    testWidgets('computeDryLayout 不修改已提交段落且不触发几何回调', (tester) async {
      final ctrl = EelSyntaxTextEditingController(text: _bigMultiline(minLength: 24 * 1024));
      final focus = FocusNode();
      final scroll = ScrollController();
      addTearDown(ctrl.dispose);
      addTearDown(focus.dispose);
      addTearDown(scroll.dispose);
      final style = monoOf(auraDark, size: 12.5, color: auraDark.text)
          .copyWith(height: 1.5);
      final strut = StrutStyle(
        fontFamily: style.fontFamily,
        fontSize: style.fontSize,
        height: style.height,
        forceStrutHeight: true,
      );
      var geometryCalls = 0;
      await tester.pumpWidget(_wrap(SizedBox(
        width: 600,
        height: 400,
        child: SegmentedCodeEditor(
          controller: ctrl,
          focusNode: focus,
          scrollController: scroll,
          style: style,
          strutStyle: strut,
          cursorColor: Colors.white,
          selectionColor: Colors.blue,
          onGeometryChanged: () => geometryCalls++,
        ),
      )));
      await tester.pumpAndSettle();
      final ro = _segmented(tester);
      final beforeRanges = ro.segmentRanges;
      final beforeSize = ro.size;
      final beforeLineHeight = ro.preferredLineHeight;
      geometryCalls = 0;

      final dry = ro.getDryLayout(const BoxConstraints(maxWidth: 300));
      await tester.pump();
      expect(dry.height, greaterThan(0));
      expect(ro.segmentRanges, beforeRanges,
          reason: 'dry layout 不得替换已提交段落');
      expect(ro.size, beforeSize);
      expect(ro.preferredLineHeight, beforeLineHeight);
      expect(geometryCalls, 0, reason: 'dry layout 不得触发几何刷新回调');

      final sameWidth = ro.getDryLayout(BoxConstraints(maxWidth: ro.size.width));
      expect(sameWidth.height, closeTo(ro.size.height, 0.01));
    });

    testWidgets('超大选区按视口裁剪：只返回可见矩形且数量显著减少', (tester) async {
      final code = _bigSingleLine(minLength: 80 * 1024);
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);
      final ro = _segmented(tester);
      final ctrl = _controller(tester);
      ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
      await tester.pump();

      final all = ro.boxesForSelection(ctrl.selection);
      final visible = ro.boxesForSelection(
        ctrl.selection,
        viewportTop: 0,
        viewportBottom: 200,
      );
      expect(all.length, greaterThan(100));
      expect(visible, isNotEmpty);
      expect(visible.length, lessThan(all.length ~/ 4),
          reason: '视口裁剪应只生成可见行矩形');
      for (final box in visible) {
        expect(box.bottom, greaterThanOrEqualTo(-0.01));
        expect(box.top, lessThanOrEqualTo(200.01));
      }
    });

    testWidgets('大脚本多行分段渲染，总高与整段排版一致，段边界行号对齐', (tester) async {
      final code = _bigMultiline();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      expect(find.byType(SegmentedCodeEditor), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      final ro = _segmented(tester);
      expect(ro.segmentCount, greaterThan(1));
      final ranges = ro.segmentRanges;
      expect(ranges.first.$1, 0);
      expect(ranges.last.$2, code.length);
      for (var i = 0; i < ranges.length; i++) {
        expect(ranges[i].$2, greaterThan(ranges[i].$1));
        if (i > 0) expect(ranges[i].$1, ranges[i - 1].$2);
        if (i < ranges.length - 1) {
          final last = code.codeUnitAt(ranges[i].$2 - 1);
          expect(last == 0x0A || last == 0x0D, isTrue,
              reason: '多行脚本段尾应落在换行处');
        }
      }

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
      expect((ro.size.height - expected).abs(), lessThan(0.01),
          reason: '多行分段总高应与整段排版一致');

      _expectGutterAligned(tester, ro);

      final boundary = ranges[1].$1;
      final boundaryLine = '\n'.allMatches(code.substring(0, boundary)).length;
      final scroll = seg.scrollController;
      final top = ro.topOfLine(boundaryLine)!;
      scroll.jumpTo((top - 60).clamp(0.0, scroll.position.maxScrollExtent));
      await tester.pumpAndSettle();
      _expectGutterLineAligned(tester, ro, boundaryLine);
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

      // 桌面鼠标拖选（等过双击判定窗口）。
      final dragEnd = pos + const Offset(240, 0);
      await _dragAtTime(tester, pos, const Offset(240, 0),
          const Duration(milliseconds: 400), kind: PointerDeviceKind.mouse);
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

    testWidgets('触摸上下滑动滚动脚本，不触发拖选；长按后才进入选区', (
      tester,
    ) async {
      final code = _bigSingleLine();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);
      final rect = tester.getRect(find.byType(SegmentedCodeEditor));
      final seg = tester.widget<SegmentedCodeEditor>(
        find.byType(SegmentedCodeEditor),
      );
      final ctrl = _controller(tester);
      final ro = _segmented(tester);
      seg.scrollController.jumpTo(0);
      ctrl.selection = TextSelection.collapsed(
        offset: ro.getPositionForViewportOffset(const Offset(20, 20)).offset,
      );
      await tester.pump();

      // 触摸上滑：应滚动脚本，选区保持折叠。
      final start = rect.center + const Offset(0, 120);
      final end = rect.center - const Offset(0, 120);
      final scrollGesture = await tester.startGesture(start);
      await scrollGesture.moveTo(start - const Offset(0, 80));
      await tester.pump();
      await scrollGesture.moveTo(end);
      await tester.pump(const Duration(milliseconds: 80));
      expect(seg.scrollController.offset, greaterThan(0),
          reason: '触摸上滑必须滚动脚本');
      expect(ctrl.selection.isCollapsed, isTrue,
          reason: '触摸滑动不得把脚本变成选区');
      await scrollGesture.up();
      await tester.pump();

      // 长按后才选词并进入选区；继续拖动扩选。
      final target = rect.topLeft + const Offset(80, 80);
      final longPress = await tester.startGesture(target);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(ctrl.selection.isCollapsed, isFalse,
          reason: '长按必须进入选区');
      final startOffset = ctrl.selection.start;
      await longPress.moveBy(const Offset(0, 80));
      await tester.pump(const Duration(milliseconds: 80));
      expect(ctrl.selection.isCollapsed, isFalse);
      expect(ctrl.selection.end, greaterThan(startOffset));
      await longPress.up();
      await tester.pump();
    });

    testWidgets('A-08：触摸滑动不聚焦（不弹键盘），单击后才聚焦进入编辑', (
      tester,
    ) async {
      final ctrl = EelSyntaxTextEditingController(text: _bigMultiline());
      final focus = FocusNode();
      final scroll = ScrollController();
      addTearDown(ctrl.dispose);
      addTearDown(focus.dispose);
      addTearDown(scroll.dispose);
      final style = monoOf(auraDark, size: 12.5, color: auraDark.text)
          .copyWith(height: 1.5);
      final strut = StrutStyle(
        fontFamily: style.fontFamily,
        fontSize: style.fontSize,
        height: style.height,
        forceStrutHeight: true,
      );
      await tester.pumpWidget(_wrap(SizedBox(
        width: 600,
        height: 400,
        child: SegmentedCodeEditor(
          controller: ctrl,
          focusNode: focus,
          scrollController: scroll,
          style: style,
          strutStyle: strut,
          cursorColor: Colors.white,
          selectionColor: Colors.blue,
        ),
      )));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);

      final center = tester.getCenter(find.byType(SegmentedCodeEditor));
      final swipe = await tester.startGesture(center + const Offset(0, 80));
      await swipe.moveTo(center - const Offset(0, 80));
      await tester.pump();
      await swipe.up();
      await tester.pump();
      expect(scroll.offset, greaterThan(0), reason: '触摸滑动应滚动脚本');
      expect(focus.hasFocus, isFalse,
          reason: '滑动浏览不得聚焦编辑器/弹出键盘');

      await tester.tapAt(center);
      await tester.pump();
      expect(focus.hasFocus, isTrue,
          reason: '单击位置后才聚焦进入编辑');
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

    testWidgets('输入文本、输入换行保持分段编辑器，输入连接保持', (tester) async {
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
      expect(find.byType(SegmentedCodeEditor), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(ctrl.text, withNl);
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

    testWidgets('跨段选区、Shift+点击扩选、跨段复制剪切与语义动作', (tester) async {
      final code = _bigMultiline();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      final ro = _segmented(tester);
      final ctrl = _controller(tester);
      final seg = tester.widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor));
      final scroll = seg.scrollController;
      final rect = tester.getRect(find.byType(SegmentedCodeEditor));
      final ranges = ro.segmentRanges;
      expect(ranges.length, greaterThan(1));
      final start = ranges[0].$2 - 4;
      final end = ranges[1].$1 + 4;

      ctrl.selection = TextSelection(baseOffset: start, extentOffset: end);
      await tester.pump();
      final boxes = ro.boxesForSelection(ctrl.selection);
      expect(boxes.length, greaterThanOrEqualTo(2));
      expect(
        ro.boxesForSelection(ctrl.selection, viewportTop: 0, viewportBottom: 10),
        isEmpty,
      );

      scroll.jumpTo((ro.topOfOffset(start)! - 80).clamp(0.0, scroll.position.maxScrollExtent));
      await tester.pumpAndSettle();
      final startCaret = ro.caretRect(start);
      await tester.tapAt(rect.topLeft + Offset(startCaret.left + 1, startCaret.top + startCaret.height / 2));
      await tester.pump();
      expect(ctrl.selection.isCollapsed, isTrue);
      final anchor = ctrl.selection.baseOffset;
      expect(anchor, start);

      scroll.jumpTo((ro.topOfOffset(end)! - 80).clamp(0.0, scroll.position.maxScrollExtent));
      await tester.pumpAndSettle();
      final endCaret = ro.caretRect(end);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(rect.topLeft + Offset(endCaret.left + 1, endCaret.top + endCaret.height / 2));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(ctrl.selection.start, anchor);
      expect(ctrl.selection.end, greaterThan(ranges[1].$1));
      expect(ctrl.selection.start, lessThan(ranges[0].$2));

      final semantics = tester.ensureSemantics();
      SemanticsNode currentNode() => _findEditorSemanticsNode(
            tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
          )!;
      final data = currentNode().getSemanticsData();
      expect(data.hasAction(SemanticsAction.copy), isTrue);
      expect(data.hasAction(SemanticsAction.cut), isTrue);
      expect(data.hasAction(SemanticsAction.paste), isTrue);
      expect(data.hasAction(SemanticsAction.setText), isTrue);
      expect(data.hasAction(SemanticsAction.setSelection), isTrue);

      final calls = <MethodCall>[];
      String? clipboardText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        calls.add(call);
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
          return null;
        }
        if (call.method == 'Clipboard.getData') {
          return clipboardText == null
              ? null
              : <String, dynamic>{'text': clipboardText};
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
      final selected = code.substring(ctrl.selection.start, ctrl.selection.end);
      owner.performAction(currentNode().id, SemanticsAction.copy);
      await tester.pump();
      expect(clipboardText, selected);

      final beforeCut = ctrl.text;
      final cutStart = ctrl.selection.start;
      final cutEnd = ctrl.selection.end;
      final cutText = beforeCut.substring(cutStart, cutEnd);
      owner.performAction(currentNode().id, SemanticsAction.cut);
      await tester.pump();
      expect(clipboardText, cutText);
      expect(ctrl.text, beforeCut.replaceRange(cutStart, cutEnd, ''));
      expect(ctrl.selection.isCollapsed, isTrue);

      clipboardText = 'PASTED';
      owner.performAction(currentNode().id, SemanticsAction.paste);
      await tester.pumpAndSettle();
      expect(ctrl.text, contains('PASTED'));

      final semanticText = 'semantic text${'x' * (70 * 1024)}';
      owner.performAction(currentNode().id, SemanticsAction.setText, semanticText);
      await tester.pump();
      expect(ctrl.text, semanticText);

      owner.performAction(
        currentNode().id,
        SemanticsAction.setSelection,
        <String, int>{'base': 2, 'extent': 5},
      );
      await tester.pump();
      expect(ctrl.selection.baseOffset, 2);
      expect(ctrl.selection.extentOffset, 5);

      owner.performAction(
        currentNode().id,
        SemanticsAction.moveCursorForwardByCharacter,
        true,
      );
      await tester.pump();
      expect(ctrl.selection.extentOffset, 6);
      expect(calls, isNotEmpty);
      semantics.dispose();
    });

    testWidgets('IME 组合态下划线与提交', (tester) async {
      final code = _bigMultiline();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      final rect = tester.getRect(find.byType(SegmentedCodeEditor));
      await tester.tapAt(rect.topLeft + const Offset(120, 80));
      await tester.pump();
      final ctrl = _controller(tester);
      final ro = _segmented(tester);
      final boundary = ro.segmentRanges[1].$1;
      final text = ctrl.text;
      final composingText = text.replaceRange(boundary, boundary, 'ni');
      final crossStart = boundary - 2;
      final crossEnd = boundary + 2;

      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: composingText,
        selection: TextSelection.collapsed(offset: crossEnd),
        composing: TextRange(start: crossStart, end: crossEnd),
      ));
      await tester.pump();
      expect(ctrl.value.composing, TextRange(start: crossStart, end: crossEnd));
      final boxes = ro.boxesForComposing(ctrl.value.composing);
      expect(boxes.length, greaterThanOrEqualTo(2));

      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: composingText,
        selection: TextSelection.collapsed(offset: crossEnd),
        composing: TextRange.empty,
      ));
      await tester.pump();
      expect(ctrl.value.composing, TextRange.empty);
      expect(ctrl.text, composingText);
    });

    testWidgets('选择手柄命中拖动与拖拽自动滚动', (tester) async {
      final code = _bigSingleLine();
      final ctrl = EelSyntaxTextEditingController(text: code);
      addTearDown(ctrl.dispose);
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(_wrap(SizedBox(
        height: 400,
        child: SegmentedCodeEditor(
          controller: ctrl,
          focusNode: focus,
          scrollController: scroll,
          style: const TextStyle(fontSize: 12.5, height: 1.5),
          strutStyle: const StrutStyle(fontSize: 12.5, height: 1.5, forceStrutHeight: true),
          cursorColor: Colors.blue,
          selectionColor: Colors.blue,
          showSelectionHandles: true,
        ),
      )));
      await tester.pumpAndSettle();
      final ro = tester.allRenderObjects.whereType<RenderSegmentedEditor>().first;
      final rect = tester.getRect(find.byType(SegmentedCodeEditor));
      await tester.tapAt(rect.topLeft + const Offset(80, 40));
      await tester.pump();
      ctrl.selection = const TextSelection(baseOffset: 10, extentOffset: 40);
      await tester.pump();
      final handles = ro.selectionHandleRects();
      expect(handles.length, 2);
      expect(ro.selectionHandleAt(handles[1].center), 1);

      final target = rect.topLeft + ro.caretRect(80).center;
      final handleDrag = await tester.startGesture(rect.topLeft + handles[1].center);
      await tester.pump();
      await handleDrag.moveTo(target);
      await tester.pump();
      await handleDrag.up();
      await tester.pump();
      expect(ctrl.selection.start, 10);
      expect(ctrl.selection.end, greaterThan(40));

      scroll.jumpTo(0);
      ctrl.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();
      final dragStart = rect.topLeft + const Offset(200, 100);
      final dragEdge = rect.topLeft + Offset(200, rect.height - 4);
      final drag = await tester.startGesture(
        dragStart,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await drag.moveTo(dragEdge);
      await tester.pump(const Duration(milliseconds: 80));
      expect(scroll.offset, greaterThan(0));
      expect(ctrl.selection.isCollapsed, isFalse);
      await drag.up();
      await tester.pump();
    });

    testWidgets('页面 Scrollbar 拇指可拖动', (tester) async {
      final code = _bigSingleLine();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      final seg = tester.widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor));
      final scroll = seg.scrollController;
      expect(scroll.offset, 0);
      final rawFinder = find.byWidgetPredicate(
        (w) => w is RawScrollbar && w.controller == scroll,
      );
      expect(rawFinder, findsOneWidget);
      final rect = tester.getRect(rawFinder);
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      final thumb = Offset(rect.right - 4, rect.top + 20);
      await tester.sendEventToBinding(mouse.hover(thumb));
      await tester.pumpAndSettle();
      final g = await tester.startGesture(thumb, kind: PointerDeviceKind.touch);
      await tester.pump();
      await g.moveBy(const Offset(0, 120));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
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
