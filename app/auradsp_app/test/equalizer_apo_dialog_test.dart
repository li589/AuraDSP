// EqualizerAPO 转换对话框的交互回归（2026-12-19，批 B5）。
//
// L-40：点击底部错误行只设选区，不获焦也不滚动——长文件里错误行仍在视口外，
// 点了看起来「没反应」。这里用 60 行输入把错误放在最后一行，断言点击后
// 该行进入输入框视口、输入框获焦、选区落在对应行。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/equalizer_apo_dialog.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _inputEditableFinder() => find.descendant(
      of: find.byType(TextField),
      matching: find.byType(EditableText),
    );

Future<void> _openDialog(WidgetTester tester, String text) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey<String>('open.apo'),
              onPressed: () => EqualizerApoDialog.show(ctx, initialText: text),
              child: const Text('apo'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey<String>('open.apo')));
  await tester.pumpAndSettle();
}

/// 输入框的 [RenderEditable]（经 EditableTextState 取，绕过组合包装层）。
RenderEditable _inputEditable(WidgetTester tester) =>
    tester.state<EditableTextState>(_inputEditableFinder()).renderEditable;

/// 输入框 TextField 的渲染框（滚动发生在其内部，框即视口）。
RenderBox _inputBox(WidgetTester tester) =>
    tester.renderObject<RenderBox>(find.byType(TextField));

/// [offset] 处的光标中心是否落在输入框框体内。
bool _caretVisible(WidgetTester tester, RenderEditable editable, int offset) {
  final caret = editable.getLocalRectForCaret(TextPosition(offset: offset));
  final center = editable.localToGlobal(caret.center);
  final box = _inputBox(tester);
  final rect = box.localToGlobal(Offset.zero) & box.size;
  return rect.deflate(2).contains(center);
}

void main() {
  test('ApoInputEditingController 内容相同的行集合不触发通知（防重算闭环）', () {
    final ctrl = ApoInputEditingController(text: 'Filter 1: ON PK Fc 1 Hz');
    var notifications = 0;
    ctrl.addListener(() => notifications++);

    // 初始集合是 const {}，赋新的空 Set 内容相等，不得 notify。
    ctrl.errorLines = <int>{};
    ctrl.skippedLines = <int>{};
    expect(notifications, 0,
        reason: '空集合内容相同不应通知，否则会形成重算→notify→重算');

    ctrl.errorLines = <int>{2};
    expect(notifications, 1);
    ctrl.errorLines = <int>{2};
    expect(notifications, 1, reason: '同内容不同实例不得再次通知');

    ctrl.skippedLines = <int>{3};
    expect(notifications, 2);
    ctrl.skippedLines = <int>{3};
    expect(notifications, 2);
    ctrl.dispose();
  });

  testWidgets('滤波器数量超过生成器上限：禁用 Apply 并显示 256KB 提示', (tester) async {
    final lines = [
      "Preamp: 0 dB",
      for (var i = 1; i <= 2050; i++)
        "Filter $i: ON PK Fc ${100 + (i % 1000)} Hz Gain 0 dB Q 1.41",
    ];
    await _openDialog(tester, lines.join('\n'));

    expect(find.textContaining('256 KB'), findsOneWidget);
    final apply = tester.widget<ElevatedButton>(
      find.ancestor(
        of: find.text('填入编辑器'),
        matching: find.byType(ElevatedButton),
      ),
    );
    expect(apply.onPressed, isNull,
        reason: '超过 256KiB/滤波器数量上限时不得允许 Apply');
  });

  testWidgets('L-40 点击错误行：错误行获焦并滚入输入框视口', (tester) async {
    const bad = 'Filter 60: ON PK Fc abc Hz Gain 1 dB Q 1';
    final lines = [
      for (var i = 1; i <= 60; i++)
        if (i == 60)
          bad
        else
          'Filter $i: ON PK Fc ${100 + i} Hz Gain 1 dB Q 1.41',
    ];
    final lineStart =
        lines.take(59).fold<int>(0, (n, l) => n + l.length + 1);
    await _openDialog(tester, lines.join('\n'));

    final editable = _inputEditable(tester);
    expect(_caretVisible(tester, editable, lineStart), isFalse,
        reason: '前提：错误行起初在视口外，否则本用例测不到滚动');
    expect(find.textContaining('语法异常'), findsOneWidget,
        reason: '前提：底部应显示错误行');

    // 先点进输入框让它持有焦点——更难的场景：InkWell 点击不抢焦点，
    // 此时 requestFocus 是空操作、框架不会自己滚动，只有显式
    // showOnScreen 才能把错误行带进视口。
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'equalizer_apo.input');
    expect(_caretVisible(tester, editable, lineStart), isFalse,
        reason: '前提：获焦后错误行仍在视口外');

    await tester.tap(find.textContaining('语法异常'));
    await tester.pumpAndSettle();

    expect(_caretVisible(tester, editable, lineStart), isTrue,
        reason: '点击后错误行应滚入输入框视口');
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'equalizer_apo.input',
        reason: '点击后输入框应获焦（键盘光标随之归位）');
    final selection = tester
        .widget<EditableText>(_inputEditableFinder())
        .controller
        .selection;
    expect(selection.baseOffset <= lineStart, isTrue);
    expect(selection.extentOffset >= lineStart + bad.length, isTrue,
        reason: '选区应覆盖整条错误行');
    expect(tester.takeException(), isNull);
  });

  testWidgets('多条错误先展开全部，再点一次才定位', (tester) async {
    // 两条独立的坏行（第 2、3 行）——作用域指令在 2026-12-21 新口径下只记一条
    // issue（丢弃区间另行登记），故此处用两条坏行验证「展开全部」。
    await _openDialog(
      tester,
      'Filter 1: ON PK Fc 100 Hz Gain 1 dB Q 1.41\n'
      'Filter 2: ON PK Fc abc Hz Gain 1 dB Q 1.41\n'
      'Filter 3: ON PK Fc 200 Hz Gain 1 dB Q xyz\n',
    );
    expect(find.textContaining('第 3 行'), findsNothing,
        reason: '折叠时只显示第一条（第 2 行）');

    await tester.tap(find.textContaining('语法异常'));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 3 行'), findsOneWidget,
        reason: '第一次点击展开全部错误');

    final secondLine =
        'Filter 1: ON PK Fc 100 Hz Gain 1 dB Q 1.41\n'.length;
    await tester.tap(find.textContaining('语法异常'));
    await tester.pumpAndSettle();
    final selection = tester
        .widget<EditableText>(_inputEditableFinder())
        .controller
        .selection;
    expect(selection.baseOffset, secondLine,
        reason: '展开后点击定位到首条错误所在行');
  });
}
