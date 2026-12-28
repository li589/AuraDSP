/*
 * preset_sheet_dismiss_test.dart — 预设面板的关闭入口统一走丢弃确认（M-15，批 E3，
 * 2026-12-21）。
 *
 * 旧实现未设 enableDrag: false：下滑由 BottomSheet 直接 pop，绕过 PopScope
 * 与 _requestClose 的丢弃确认——已输入未保存名字时静默丢失。现在标题栏
 * 关闭按钮是可视关闭入口（点击 = _requestClose），返回键走 PopScope 的
 * 丢弃确认；顶部拖动触条已移除。
 */
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/preset_sheet.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<AppModel> _openSheet(WidgetTester tester) async {
  final model = AppModel(testing: true);
  addTearDown(model.dispose);
  // 面板高度取自 MediaQuery：给足高度让出厂预设行都可见（与 identity 用例同法）。
  tester.view.physicalSize = const Size(2400, 7200);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: withAuraExtension(
        buildAuraTheme(model.themeId),
        model.themeId.palette,
      ),
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showPresetSheet(ctx, model),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(find.byType(PresetSheet), findsOneWidget);
  return model;
}

void main() {
  testWidgets('下滑不关闭面板（enableDrag: false），关闭按钮走丢弃确认', (tester) async {
    await _openSheet(tester);
    final l = lookupAppLocalizations(const Locale('zh'));
    final close = find.byKey(const ValueKey('presetSheet.close'));
    expect(close, findsOneWidget);
    expect(find.byKey(const ValueKey('presetSheet.handle')), findsNothing,
        reason: '顶部拖动触条已移除');
    await tester.enterText(find.byType(TextField), 'Unsaved Name');
    await tester.pump();

    // 下滑：面板必须仍在原位（旧实现 BottomSheet 直接 pop）。
    final sheet = tester.getRect(find.byType(PresetSheet));
    await tester.dragFrom(
      Offset(sheet.center.dx, sheet.top + 16),
      const Offset(0, 600),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PresetSheet), findsOneWidget,
        reason: '下滑不得绕过丢弃确认关闭面板');
    expect(find.text(l.shellPresetDiscardTitle), findsNothing);

    // 点击关闭按钮 → 丢弃确认；取消后输入仍在。
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.text(l.shellPresetDiscardTitle), findsOneWidget,
        reason: '有未保存名字时点击关闭按钮必须弹丢弃确认');
    await tester.tap(find.text(l.dlgCancel));
    await tester.pumpAndSettle();
    expect(find.text(l.shellPresetDiscardTitle), findsNothing);
    expect(find.byType(PresetSheet), findsOneWidget);
    expect(find.text('Unsaved Name'), findsOneWidget, reason: '取消不得丢输入');

    // 再点关闭按钮并确认放弃 → 面板关闭。
    await tester.tap(close);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.shellPresetDiscardAction));
    await tester.pumpAndSettle();
    expect(find.byType(PresetSheet), findsNothing);
  });

  testWidgets('返回键走 PopScope 丢弃确认，而不是静默关闭', (tester) async {
    await _openSheet(tester);
    final l = lookupAppLocalizations(const Locale('zh'));
    await tester.enterText(find.byType(TextField), 'Keep Me');
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(l.shellPresetDiscardTitle), findsOneWidget,
        reason: '返回键有未保存名字时必须先确认');
    expect(find.byType(PresetSheet), findsOneWidget);

    await tester.tap(find.text(l.dlgCancel));
    await tester.pumpAndSettle();
    expect(find.byType(PresetSheet), findsOneWidget);
    expect(find.text('Keep Me'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.shellPresetDiscardAction));
    await tester.pumpAndSettle();
    expect(find.byType(PresetSheet), findsNothing);
  });

  testWidgets('没有未保存输入时：点击关闭按钮立即关闭，无确认', (tester) async {
    await _openSheet(tester);
    final l = lookupAppLocalizations(const Locale('zh'));
    await tester.tap(find.byKey(const ValueKey('presetSheet.close')));
    await tester.pumpAndSettle();
    expect(find.text(l.shellPresetDiscardTitle), findsNothing);
    expect(find.byType(PresetSheet), findsNothing);
  });

  testWidgets('RV22-APP-41：窄屏关闭按钮命中高≥44 且可键盘聚焦激活', (tester) async {
    final semantics = tester.ensureSemantics();
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: withAuraExtension(
          buildAuraTheme(model.themeId),
          model.themeId.palette,
        ),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showPresetSheet(ctx, model),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final close = find.byKey(const ValueKey('presetSheet.close'));
    expect(close, findsOneWidget);
    expect(tester.getSize(close).height, greaterThanOrEqualTo(44),
        reason: '触屏关闭按钮命中高不得低于 44');
    expect(find.bySemanticsLabel('关闭'), findsWidgets);

    // 键盘：聚焦关闭按钮后 Enter 激活关闭（无未保存输入时立即关闭）。
    final focusFinder =
        find.descendant(of: close, matching: find.byType(Focus));
    expect(focusFinder, findsWidgets, reason: '关闭按钮必须可聚焦');
    final icon = find.descendant(
      of: close,
      matching: find.byIcon(Icons.close_rounded),
    );
    Focus.of(tester.element(icon)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(PresetSheet), findsNothing,
        reason: '关闭按钮必须可键盘聚焦并以 Enter 激活');
    semantics.dispose();
  });
}
