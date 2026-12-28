/*
 * liveprog_editor_ime_context_menu_test.dart — 分段编辑器输入层回归（2026-12-28）
 *
 * 覆盖：隐藏输入代理的 IME 候选窗定位（setMarkedTextRect + transform）、
 * 桌面右键上下文菜单、小脚本全量切换后的基础交互。
 */
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/eel_editor_support.dart';
import 'package:auradsp_app/features/liveprog/segmented_editor.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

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

Map<String, dynamic>? _lastCall(WidgetTester tester, String method) {
  for (final call in tester.testTextInput.log.reversed) {
    if (call.method == method) {
      return Map<String, dynamic>.from(call.arguments as Map);
    }
  }
  return null;
}

Offset _transformedOrigin(Map<String, dynamic> rect, Map<String, dynamic> transform) {
  final x = (rect['x'] as num).toDouble();
  final y = (rect['y'] as num).toDouble();
  final m = (transform['transform'] as List).cast<num>().map((e) => e.toDouble()).toList();
  return Offset(
    x * m[0] + y * m[4] + m[12],
    x * m[1] + y * m[5] + m[13],
  );
}

Future<void> _pumpFrame(WidgetTester tester) async {
  tester.binding.scheduleFrame();
  await tester.pump();
}

void main() {
  testWidgets('IME 代理：光标矩形经 transform 映射到可见位置', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const code = 'a = 1;\nb = 2;\nc = 3;\n';
    await _pumpPage(tester, model, code);

    tester.testTextInput.log.clear();
    final rect = tester.getRect(find.byType(SegmentedCodeEditor));
    await tester.tapAt(rect.center);
    await tester.pump();
    final ctrl = _controller(tester);
    final ro = _segmented(tester);
    ctrl.selection = const TextSelection.collapsed(offset: 0);
    await tester.pump();
    await _pumpFrame(tester);
    await _pumpFrame(tester);

    final marked = _lastCall(tester, 'TextInput.setMarkedTextRect');
    final transform = _lastCall(tester, 'TextInput.setEditableSizeAndTransform');
    expect(marked, isNotNull, reason: '应发送 setMarkedTextRect');
    expect(transform, isNotNull, reason: '应发送 setEditableSizeAndTransform');
    final transformed = _transformedOrigin(marked!, transform!);
    final visible = ro.localToGlobal(ro.caretRectInContent(0).topLeft);
    expect((transformed.dx - visible.dx).abs(), lessThan(2.0),
        reason: 'IME 光标 X 应映射到可见光标');
    expect((transformed.dy - visible.dy).abs(), lessThan(2.0),
        reason: 'IME 光标 Y 应映射到可见光标');
  });

  testWidgets('IME 代理：组合态矩形经 transform 映射到可见组合态', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const code = 'a = 1;\nb = 2;\nc = 3;\n';
    await _pumpPage(tester, model, code);

    tester.testTextInput.log.clear();
    final rect = tester.getRect(find.byType(SegmentedCodeEditor));
    await tester.tapAt(rect.center);
    await tester.pump();
    final ctrl = _controller(tester);
    final ro = _segmented(tester);
    const composing = TextRange(start: 6, end: 9);
    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: code,
      selection: const TextSelection.collapsed(offset: 9),
      composing: composing,
    ));
    await tester.pump();
    await _pumpFrame(tester);
    await _pumpFrame(tester);
    expect(ctrl.value.composing, composing);

    final marked = _lastCall(tester, 'TextInput.setMarkedTextRect');
    final transform = _lastCall(tester, 'TextInput.setEditableSizeAndTransform');
    expect(marked, isNotNull, reason: '组合态应发送 setMarkedTextRect');
    expect(transform, isNotNull, reason: '组合态应发送 transform');
    final transformed = _transformedOrigin(marked!, transform!);
    final visible = ro.localToGlobal(ro.composingRectInContent(composing)!.topLeft);
    expect((transformed.dx - visible.dx).abs(), lessThan(2.0),
        reason: 'IME 组合态 X 应映射到可见组合态');
    expect((transformed.dy - visible.dy).abs(), lessThan(2.0),
        reason: 'IME 组合态 Y 应映射到可见组合态');
  });

  testWidgets('桌面右键菜单：选区外折叠光标并弹出菜单，菜单项可复制', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const code = 'alpha = 1;\nbeta = 2;\n';
    await _pumpPage(tester, model, code);
    final ctrl = _controller(tester);
    final ro = _segmented(tester);
    ctrl.selection = const TextSelection.collapsed(offset: 0);
    await tester.pump();

    final target = ro.localToGlobal(ro.caretRectInContent(8).center);
    final gesture = await tester.startGesture(
      target,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.up();
    await tester.pumpAndSettle();

    expect(ctrl.selection.isCollapsed, isTrue);
    expect(ctrl.selection.baseOffset, greaterThan(0));
    expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Paste'), findsOneWidget);
    expect(find.text('Select all'), findsOneWidget);

    ctrl.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await tester.pump();
    final inside = ro.localToGlobal(ro.caretRectInContent(2).center);
    final g2 = await tester.startGesture(
      inside,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await g2.up();
    await tester.pumpAndSettle();
    expect(ctrl.selection.start, 0);
    expect(ctrl.selection.end, 5);

    String? clipboardText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(clipboardText, 'alpha');
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  });

  testWidgets('桌面右键菜单：工具栏在编辑器外时点击菜单项不误失焦', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const code = 'alpha = 1;\nbeta = 2;\n';
    await _pumpPage(tester, model, code);
    final ctrl = _controller(tester);
    final ro = _segmented(tester);
    ctrl.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await tester.pump();
    final target = ro.localToGlobal(ro.caretRectInContent(2).center);
    final g = await tester.startGesture(
      target,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    String? clipboardText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(clipboardText, 'alpha');
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  });

  testWidgets('桌面右键菜单：点击外部/Escape/滚动关闭', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const code = 'alpha = 1;\nbeta = 2;\n';
    await _pumpPage(tester, model, code);
    final ro = _segmented(tester);
    final target = ro.localToGlobal(ro.caretRectInContent(2).center);

    Future<void> openMenu() async {
      final g = await tester.startGesture(
        target,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await g.up();
      await tester.pumpAndSettle();
      expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
    }

    await openMenu();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);

    await openMenu();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);

    await openMenu();
    tester.widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor)).scrollController.jumpTo(1);
    await tester.pumpAndSettle();
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  });


  testWidgets('桌面右键菜单：剪切/粘贴/全选动作与隐藏输入代理一致', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const code = '''alpha = 1;
beta = 2;
''';
    await _pumpPage(tester, model, code);
    final ctrl = _controller(tester);
    final ro = _segmented(tester);
    String? clipboardText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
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

    ctrl.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await tester.pump();
    final inside = ro.localToGlobal(ro.caretRectInContent(2).center);
    final g1 = await tester.startGesture(
      inside,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await g1.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cut'));
    await tester.pumpAndSettle();
    expect(clipboardText, 'alpha');
    expect(ctrl.text, ' = 1;\nbeta = 2;\n');

    clipboardText = 'ZZ';
    final caret = ro.localToGlobal(ro.caretRectInContent(0).center);
    final g2 = await tester.startGesture(
      caret,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await g2.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(ctrl.text, contains('ZZ'));

    final g3 = await tester.startGesture(
      caret,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await g3.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(ctrl.selection.start, 0);
    expect(ctrl.selection.end, ctrl.text.length);
  });

  testWidgets('移动端长按选词并弹出工具栏', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const code = '''alpha beta gamma
''';
    await _pumpPage(tester, model, code);
    final ro = _segmented(tester);
    final ctrl = _controller(tester);
    final target = ro.localToGlobal(ro.caretRectInContent(2).center);
    final gesture = await tester.startGesture(
      target,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(ctrl.selection.isCollapsed, isFalse);
    expect(ctrl.selection.start, 0);
    expect(ctrl.selection.end, 5);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('小脚本全量切换：空文本/单行/多行均走分段编辑器', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const code = '''a = 1;
b = 2;
''';
    await _pumpPage(tester, model, code);
    expect(find.byType(SegmentedCodeEditor), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(_controller(tester).text, code);

    final ctrl = EelSyntaxTextEditingController();
    addTearDown(ctrl.dispose);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_wrap(Scaffold(
      body: SizedBox(
        height: 400,
        child: SegmentedCodeEditor(
          controller: ctrl,
          focusNode: focus,
          scrollController: scroll,
          style: const TextStyle(fontSize: 12.5, height: 1.5),
          strutStyle: const StrutStyle(
            fontSize: 12.5,
            height: 1.5,
            forceStrutHeight: true,
          ),
          cursorColor: Colors.white,
          selectionColor: Colors.blue,
        ),
      ),
    )));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final rect = tester.getRect(find.byType(SegmentedCodeEditor));
    await tester.tapAt(rect.center);
    await tester.pump();
    expect(ctrl.selection.isValid, isTrue);
    tester.testTextInput.updateEditingValue(const TextEditingValue(
      text: 'x',
      selection: TextSelection.collapsed(offset: 1),
    ));
    await tester.pump();
    expect(ctrl.text, 'x');
  });

  testWidgets('光标自动揭示：选区跳到文末后视口滚动到光标可见', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final code = List.generate(120, (i) => 'line$i = $i;').join('\n');
    await _pumpPage(tester, model, code);
    final ctrl = _controller(tester);
    final ro = _segmented(tester);
    final rect = tester.getRect(find.byType(SegmentedCodeEditor));
    await tester.tapAt(rect.center);
    await tester.pump();
    ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
    await tester.pump();
    await _pumpFrame(tester);
    await _pumpFrame(tester);
    final scroll = tester
        .widget<SegmentedCodeEditor>(find.byType(SegmentedCodeEditor))
        .scrollController;
    expect(scroll.offset, greaterThan(0));
    final caret = ro.localToGlobal(ro.caretRectInContent(ctrl.text.length).topLeft);
    expect(caret.dy, greaterThanOrEqualTo(rect.top - 1));
    expect(caret.dy, lessThanOrEqualTo(rect.bottom + 1));
  });

  testWidgets('IME 代理：大单行选区/滚动后 transform 仍映射到可见光标', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final code = List.generate(3000, (i) => 'x').join();
    await _pumpPage(tester, model, code);
    final ctrl = _controller(tester);
    final ro = _segmented(tester);
    final rect = tester.getRect(find.byType(SegmentedCodeEditor));
    await tester.tapAt(rect.center);
    await tester.pump();
    tester.testTextInput.log.clear();
    ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
    await tester.pump();
    await _pumpFrame(tester);
    await _pumpFrame(tester);
    final marked = _lastCall(tester, 'TextInput.setMarkedTextRect');
    final transform = _lastCall(tester, 'TextInput.setEditableSizeAndTransform');
    expect(marked, isNotNull);
    expect(transform, isNotNull);
    final transformed = _transformedOrigin(marked!, transform!);
    final visible = ro.localToGlobal(ro.caretRectInContent(ctrl.text.length).topLeft);
    expect((transformed.dx - visible.dx).abs(), lessThan(2.0));
    expect((transformed.dy - visible.dy).abs(), lessThan(2.0));

    const composing = TextRange(start: 2998, end: 3000);
    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: code,
      selection: const TextSelection.collapsed(offset: 3000),
      composing: composing,
    ));
    await tester.pump();
    await _pumpFrame(tester);
    await _pumpFrame(tester);
    final marked2 = _lastCall(tester, 'TextInput.setMarkedTextRect');
    final transform2 = _lastCall(tester, 'TextInput.setEditableSizeAndTransform');
    expect(marked2, isNotNull);
    expect(transform2, isNotNull);
    final transformed2 = _transformedOrigin(marked2!, transform2!);
    final visible2 = ro.localToGlobal(ro.composingRectInContent(composing)!.topLeft);
    expect((transformed2.dx - visible2.dx).abs(), lessThan(2.0));
    expect((transformed2.dy - visible2.dy).abs(), lessThan(2.0));
  });

  testWidgets('IME 代理：macOS setCaretRect 经 transform 映射到可见光标', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const code = 'alpha = 1;\nbeta = 2;\n';
    await _pumpPage(tester, model, code);
    final ctrl = _controller(tester);
    final ro = _segmented(tester);
    final rect = tester.getRect(find.byType(SegmentedCodeEditor));
    tester.testTextInput.log.clear();
    await tester.tapAt(rect.center);
    await tester.pump();
    ctrl.selection = const TextSelection.collapsed(offset: 10);
    await tester.pump();
    await _pumpFrame(tester);
    await _pumpFrame(tester);
    final caret = _lastCall(tester, 'TextInput.setCaretRect');
    final transform = _lastCall(tester, 'TextInput.setEditableSizeAndTransform');
    expect(caret, isNotNull);
    expect(transform, isNotNull);
    final transformed = _transformedOrigin(caret!, transform!);
    final visible = ro.localToGlobal(ro.caretRectInContent(10).topLeft);
    expect((transformed.dx - visible.dx).abs(), lessThan(2.0));
    expect((transformed.dy - visible.dy).abs(), lessThan(2.0));
  });

  testWidgets('点击编辑器外部失焦，点击内部保持焦点', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await _pumpPage(tester, model, 'a = 1;');
    final editor = find.byType(SegmentedCodeEditor);
    final focus = tester.widget<SegmentedCodeEditor>(editor).focusNode;
    await tester.tapAt(tester.getCenter(editor));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    expect(focus.hasFocus, isFalse);
  });

}
