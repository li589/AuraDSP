/*
 * liveprog_editor_geometry_perf_test.dart — 脚本编辑器专项优化（2026-12-27）。
 *
 * 覆盖四件事：
 *   1. 行号栏几何直接取自编辑器真实段落：默认字号、放大/缩小后、软换行
 *      长行、滚动、编辑之后，行号都与对应正文行严格同顶（此前每次缩放整段
 *      重排 + 超长行采样估算，缩放后行号错位）。
 *   2. Ctrl+滚轮连击缩放合并为一次重排：第一步立即生效，其余等手势停稳。
 *   3. 大脚本仍有语法高亮：数据块型大脚本（真实的大脚本形态）全部着色，
 *      着色量受 token 预算约束而不是 32KiB 字符截断。
 *   4. 查找命中画在文字下面的独立绘制层（只算视口内的命中、不触发
 *      段落重排）；查找定位走二分；行列号走行索引。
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
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

final AppLocalizations _en = lookupAppLocalizations(const Locale('en'));

/// 多种行形态：普通行、空行、中文注释行、一条会软换行多屏的长行。
String _sampleCode() {
  final sb = StringBuffer('@init\n');
  for (var i = 1; i <= 90; i++) {
    sb.writeln('x$i = spl0 * 0.$i + sin(i * 0.1); // 注释 $i');
    if (i % 13 == 0) sb.writeln();
    if (i == 41) sb.writeln('${'wrapped_long_token_' * 110} = 1;');
  }
  sb.write('@sample\nspl0 *= 0.5;\n');
  return sb.toString();
}

/// 代码编辑器本体：按控制器类型找，不受查找栏（树序在编辑器之前）影响。
final _editorFinder = find.byWidgetPredicate(
    (w) => w is SegmentedCodeEditor);

RenderSegmentedEditor _editableOf(WidgetTester tester) {
  RenderSegmentedEditor? found;
  void visit(RenderObject o) {
    if (found != null) return;
    if (o is RenderSegmentedEditor) {
      found = o;
      return;
    }
    o.visitChildren(visit);
  }

  visit(tester.renderObject(_editorFinder));
  return found!;
}

double? _laidOutFontSize(WidgetTester tester) =>
    tester.widget<SegmentedCodeEditor>(_editorFinder).style.fontSize;

/// 行号栏里每个可见行号 Text 的顶边，必须等于编辑器里对应逻辑行的顶边
/// （真值取行首光标矩形的顶边，与行号栏的实现路径无关）。
void _expectGutterAligned(WidgetTester tester, String code) {
  final e = _editableOf(tester);
  final starts = EelLineIndex.build(code);
  final gutter = find.byType(LineNumberGutter);
  var checked = 0;
  for (var i = 0; i < starts.count; i++) {
    final f = find.descendant(of: gutter, matching: find.text('${i + 1}'));
    if (f.evaluate().isEmpty) continue;
    final caret = e.caretRectInContent(starts.starts[i]);
    final lineTop = e.localToGlobal(Offset(0, caret.top)).dy;
    final numTop = tester.getRect(f).top;
    expect((numTop - lineTop).abs(), lessThanOrEqualTo(1.0),
        reason: '第 ${i + 1} 行的行号与正文行顶错位');
    checked++;
  }
  expect(checked, greaterThan(6), reason: '样本必须覆盖到足够多的可见行');
}

Future<void> _pumpPage(WidgetTester tester, AppModel model, String code) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  model.lpDraftCode = code;
  await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
  await tester.pumpAndSettle();
}

/// 把每个字符偏移映射到它所在 span 的样式（平铺 span，文本首尾相接）。
Map<int, T> _styleByOffset<T>(InlineSpan span, T Function(TextStyle?) pick) {
  final out = <int, T>{};
  var offset = 0;
  void walk(InlineSpan s) {
    if (s is! TextSpan) return;
    final text = s.text;
    if (text != null) {
      final v = pick(s.style);
      for (var i = 0; i < text.length; i++) {
        out[offset + i] = v;
      }
      offset += text.length;
    }
    for (final c in s.children ?? const <InlineSpan>[]) {
      walk(c);
    }
  }

  walk(span);
  return out;
}

void main() {
  group('行号栏几何取自编辑器真实段落', () {
    testWidgets('默认字号、放大、缩小、滚动之后行号都与正文行同顶', (tester) async {
      final code = _sampleCode();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      _expectGutterAligned(tester, code);

      // A+ 两次（按钮点按立即重排）。
      await tester.tap(find.byTooltip(_en.libEditorFontBigger).first);
      await tester.pumpAndSettle();
      expect(_laidOutFontSize(tester), 13.0);
      _expectGutterAligned(tester, code);
      await tester.tap(find.byTooltip(_en.libEditorFontBigger).first);
      await tester.pumpAndSettle();
      expect(_laidOutFontSize(tester), 13.5);
      _expectGutterAligned(tester, code);

      // 滚过那条软换行长行，再核对。
      final scroll = tester
          .widget<SegmentedCodeEditor>(_editorFinder)
          .scrollController;
      scroll.jumpTo(240);
      await tester.pumpAndSettle();
      _expectGutterAligned(tester, code);

      // A- 回默认字号。
      await tester.tap(find.byTooltip(_en.libEditorFontSmaller).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(_en.libEditorFontSmaller).first);
      await tester.pumpAndSettle();
      expect(_laidOutFontSize(tester), 12.5);
      _expectGutterAligned(tester, code);
    });

    testWidgets('编辑（插入/删除一行）后行号随即跟上正文', (tester) async {
      final code = _sampleCode();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);
      await tester.tap(_editorFinder);
      await tester.pumpAndSettle();

      // 在第 2 行行首插入换行（输入法路径，与真实回车一致）：下方所有
      // 行号下移一行。
      final ctrl = tester.widget<SegmentedCodeEditor>(_editorFinder).controller;
      final starts = EelLineIndex.build(code);
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text:
            '${code.substring(0, starts.starts[1])}\n${code.substring(starts.starts[1])}',
        selection: TextSelection.collapsed(offset: starts.starts[1] + 1),
      ));
      await tester.pumpAndSettle();
      final edited = ctrl.text;
      expect(edited.length, code.length + 1);
      _expectGutterAligned(tester, edited);

      // 删掉刚插入的换行：行号回到原位。
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: code,
        selection: TextSelection.collapsed(offset: starts.starts[1]),
      ));
      await tester.pumpAndSettle();
      expect(ctrl.text, code);
      _expectGutterAligned(tester, code);
    });

    testWidgets('Ctrl+滚轮连击缩放：第一步立即重排，其余等停稳后一次到位', (tester) async {
      final code = _sampleCode();
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);
      expect(_laidOutFontSize(tester), 12.5);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      final center = tester.getCenter(_editorFinder);
      for (var i = 0; i < 3; i++) {
        await tester.sendEventToBinding(PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: center,
          scrollDelta: const Offset(0, -60),
        ));
      }
      await tester.pump();
      // 连击的三步里只有第一步立即生效；中间档 13.5 从未参与排版。
      expect(_laidOutFontSize(tester), 13.0);

      // 手势停稳后一次性落到目标字号 14.0，行号仍与正文同顶。
      await tester.pump(const Duration(milliseconds: 130));
      await tester.pumpAndSettle();
      expect(_laidOutFontSize(tester), 14.0);
      _expectGutterAligned(tester, code);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });
  });

  group('大脚本语法高亮', () {
    test('数据块型大脚本（卷积/HRTF 形态）全部着色，span 数与 token 数同量级', () {
      // 约 96KB：真实的大脚本几乎都是「几行代码 + 一整条 base64」。
      const base64 = 'QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo=';
      final blob = '@init\n'
          'x = 1;\n'
          's = "${base64 * 2400}";\n'
          '@sample\n'
          'spl0 = x * spl1;\n';
      expect(blob.length, greaterThan(64 * 1024));

      // 旧实现在 32KiB 以上直接放弃着色 → 全文一个 span。
      final span = EelSyntaxHighlighter.build(
        text: blob,
        baseStyle: const TextStyle(color: Colors.white),
        isDark: true,
        errorLines: const {},
      );
      final color =
          _styleByOffset<int>(span, (s) => s?.color?.toARGB32() ?? 0);
      expect(color.length, blob.length);
      // 按颜色归并出各段文本（相邻同色合并）。
      final byColor = <int, String>{};
      final parts = <int, StringBuffer>{};
      var runStart = 0;
      for (var i = 1; i <= blob.length; i++) {
        if (i == blob.length || color[i] != color[runStart]) {
          parts
              .putIfAbsent(color[runStart]!, StringBuffer.new)
              .write(blob.substring(runStart, i));
          runStart = i;
        }
      }
      for (final e in parts.entries) {
        byColor[e.key] = e.value.toString();
      }

      final darkString = const Color(0xFFA5D6FF).toARGB32();
      final darkDirective = const Color(0xFFFF7B72).toARGB32();
      final darkVariable = const Color(0xFF7EE787).toARGB32();
      final darkNumber = const Color(0xFFFFA657).toARGB32();
      expect(byColor[darkDirective], contains('@init'));
      expect(byColor[darkDirective], contains('@sample'));
      expect(byColor[darkNumber], contains('1'));
      expect(byColor[darkVariable], contains('spl0'));
      // 整条 base64 字符串按字符串色着色，而不是被 32KiB 截断放弃。
      expect(byColor[darkString]!.length, base64.length * 2400 + 2);
      final children = span.children ?? const <InlineSpan>[];
      expect(children.length, lessThan(40), reason: '着色 run 数与 token 数同量级');
      // 预算远未用尽：数据块型脚本的 token 很少。
      expect(EelSyntaxHighlighter.tokenize(blob).length,
          lessThan(EelSyntaxHighlighter.tokenBudget(blob.length)));
    });

  });

  group('查找高亮绘制层', () {
    SearchHighlightPainter painterOf(WidgetTester tester) => tester
        .widget<CustomPaint>(find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is SearchHighlightPainter))
        .painter! as SearchHighlightPainter;

    // 200 行、每行两个 alpha：400 条命中，视口里只看得见二十来行。
    final code = '@init\n'
        '${[for (var i = 1; i <= 200; i++) 'alpha$i = alpha + $i;'].join('\n')}\n';

    testWidgets('只画视口内的命中；当前项有标记；命中不进段落', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find & Replace'));
      await tester.pumpAndSettle();
      final findField = find.descendant(
          of: find.byType(FindReplaceBar), matching: find.byType(TextField)).first;
      await tester.enterText(findField, 'alpha');
      await tester.pumpAndSettle();

      final ctrl =
          tester.widget<SegmentedCodeEditor>(_editorFinder).controller;
      expect(ctrl.searchMatches.length, 400);
      final painter = painterOf(tester);
      final rects = painter.visibleRects();
      // 视口 420px、行高 18.75：可见二十来行、每行两个命中。
      expect(rects.length, inInclusiveRange(10, 70),
          reason: '只算视口内的命中，而不是全部 400 条');
      expect(rects.where((r) => r.$2).length, 1, reason: '当前项恰好一条');
      expect(rects.first.$2, isTrue, reason: '当前项是第 1 条（首行）');
      final paintBox = tester.renderObject<RenderBox>(find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is SearchHighlightPainter));
      for (final (r, _) in rects) {
        expect(r.width, greaterThan(0));
        expect(r.height, inInclusiveRange(15.0, 22.0), reason: '命中高度 ≈ 行高');
        // 与视口相交（半露在最下沿的行由绘制层裁掉）。
        expect(r.top, lessThan(paintBox.size.height));
        expect(r.bottom, greaterThan(0));
      }
      // 矩形与真实文字对位：第 1 条命中的左边 = 编辑器里偏移 6 的光标 x。
      final e = _editableOf(tester);
      final caret0 = e.caretRectInContent(6);
      final globalRect0 = e.localToGlobal(caret0.topLeft);
      final local0 = paintBox.globalToLocal(globalRect0);
      expect((rects.first.$1.left - local0.dx).abs(), lessThan(1.5));
      expect((rects.first.$1.top - local0.dy).abs(), lessThan(2.0));

      // 命中样式不进段落：编辑器下一次取 span 仍拿到同一个缓存对象。
      final editable = tester.widget<EditableText>(find.descendant(
          of: _editorFinder, matching: find.byType(EditableText)));
      final ctx = tester.element(find.descendant(
          of: _editorFinder, matching: find.byType(EditableText)));
      final span1 = ctrl.buildTextSpan(
          context: ctx, style: editable.style, withComposing: false);
      ctrl.setSearchHighlights(ctrl.searchMatches, 1);
      final span2 = ctrl.buildTextSpan(
          context: ctx, style: editable.style, withComposing: false);
      expect(identical(span1, span2), isTrue,
          reason: '换当前项不得换 span（否则整段重排）');
    });

    testWidgets('滚动后命中跟着文字走；当前项滚出视口后不再标记', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find & Replace'));
      await tester.pumpAndSettle();
      final findField = find.descendant(
          of: find.byType(FindReplaceBar), matching: find.byType(TextField)).first;
      await tester.enterText(findField, 'alpha');
      await tester.pumpAndSettle();
      final painter = painterOf(tester);
      final before = painter.visibleRects();
      expect(before, isNotEmpty);
      expect(before.where((r) => r.$2).length, 1, reason: '当前项（首行）在视口里');

      final scroll = tester
          .widget<SegmentedCodeEditor>(_editorFinder)
          .scrollController;
      scroll.jumpTo(300);
      await tester.pumpAndSettle();
      final after = painter.visibleRects();
      expect(after, isNotEmpty);
      final paintBox = tester.renderObject<RenderBox>(find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is SearchHighlightPainter));
      // 首个可见命中贴着视口上沿（文字已上滚 ~300px）。
      final firstTopGlobal = paintBox.localToGlobal(Offset(0, after.first.$1.top)).dy;
      expect(firstTopGlobal, lessThan(paintBox.localToGlobal(Offset.zero).dy + 31));
      expect(after.where((r) => r.$2), isEmpty,
          reason: '当前项（首行）已滚出视口');
      // 首个可见命中对位：它所在行的行号文字与命中矩形同顶（同一帧、全局坐标）。
      final gutterNums = find.descendant(
          of: find.byType(LineNumberGutter), matching: find.byType(Text));
      final visibleTops = gutterNums
          .evaluate()
          .map((el) => tester.getRect(find.byWidget(el.widget)).top)
          .toList();
      expect(
        visibleTops.any((t) => (t - firstTopGlobal).abs() < 2.0),
        isTrue,
        reason: '命中矩形必须落在某一行的行顶上',
      );
    });
  });

  group('查找与行列号', () {
    testWidgets('光标在最后一条命中之后：查找从第 1 项开始（二分回绕）', (tester) async {
      final code = '@init\nalpha = 1;\nbeta = alpha;\n@sample\nalpha = 2;\n';
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find & Replace'));
      await tester.pumpAndSettle();
      expect(find.byType(FindReplaceBar), findsOneWidget);

      // 光标放到文末（所有命中之后）。
      final ctrl = tester.widget<SegmentedCodeEditor>(_editorFinder).controller;
      expect(ctrl.text, code);
      ctrl.selection =
          TextSelection.collapsed(offset: ctrl.text.length);
      await tester.pump();
      final findField = find.descendant(
          of: find.byType(FindReplaceBar), matching: find.byType(TextField)).first;
      await tester.enterText(findField, 'alpha');
      await tester.pumpAndSettle();
      // 3 条命中；光标在最后一条之后 → 第 1 项（回绕）。
      expect(find.text(_en.lpMatchCount(1, 3)), findsOneWidget);

      // 光标挪到第 2 条命中之前（第 3 行行首）：二分应落到第 2 项，不是回绕。
      final starts = EelLineIndex.build(ctrl.text);
      ctrl.selection = TextSelection.collapsed(offset: starts.starts[2]);
      await tester.pump();
      await tester.enterText(findField, 'alph');
      await tester.pumpAndSettle();
      await tester.enterText(findField, 'alpha');
      await tester.pumpAndSettle();
      expect(find.text(_en.lpMatchCount(2, 3)), findsOneWidget);
    });

    testWidgets('状态栏 [行, 列] 为 1 基且走行索引：行首列=1', (tester) async {
      const code = '@init\nalpha = 1;\n\nbeta = alpha;\n@sample\n';
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await _pumpPage(tester, model, code);
      final ctrl = tester.widget<SegmentedCodeEditor>(_editorFinder).controller;

      final starts = EelLineIndex.build(code);
      // 第 4 行第 5 列（跳过中间的空行）。
      ctrl.selection =
          TextSelection.collapsed(offset: starts.starts[3] + 4);
      await tester.pump();
      expect(find.text(_en.libLnCol(4, 5)), findsOneWidget);

      // 行首 = 第 1 列。
      ctrl.selection = TextSelection.collapsed(offset: starts.starts[2]);
      await tester.pump();
      expect(find.text(_en.libLnCol(3, 1)), findsOneWidget);
    });
  });
}
