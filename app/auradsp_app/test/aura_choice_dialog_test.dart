// aura_choice_dialog_test.dart — 基础选择框回归（2026-12-10）
//
// 覆盖业主对「预检超时弹框」提的三条硬要求：
// - 居中弹出、需要用户选择；
// - 不自动消失（用户不点按钮，框一直在）；
// - blocking 可选：阻塞时点背景不关闭，非阻塞时点背景关闭（返回 null）。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/ui/aura_choice_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(void Function(BuildContext) onReady) => MaterialApp(
  theme: withAuraExtension(
    buildAuraTheme(AuraThemeId.auraDark),
    AuraThemeId.auraDark.palette,
  ),
  home: Builder(
    builder: (ctx) => Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: () => onReady(ctx),
          child: const Text('open'),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('点击主按钮返回其 value，弹框关闭', (tester) async {
    bool? result;
    await tester.pumpWidget(
      _host((ctx) async {
        result = await showAuraChoiceDialog<bool>(
          context: ctx,
          title: 'T',
          message: 'M',
          actions: const [
            AuraChoiceAction(label: 'No', value: false),
            AuraChoiceAction(label: 'Yes', value: true, primary: true),
          ],
        );
      }),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('T'), findsOneWidget);
    // 不自动消失：多帧后仍在。
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('T'), findsOneWidget);

    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(find.text('T'), findsNothing);
  });

  testWidgets('阻塞模式点背景不关闭', (tester) async {
    await tester.pumpWidget(
      _host((ctx) {
        showAuraChoiceDialog<bool>(
          context: ctx,
          title: 'Blocking',
          actions: const [AuraChoiceAction(label: 'OK', value: true)],
          blocking: true,
        );
      }),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Blocking'), findsOneWidget);
    // 点左上角（在屏障上，不在弹框内）。
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Blocking'), findsOneWidget); // 仍在
  });

  testWidgets('非阻塞模式点背景关闭并返回 null', (tester) async {
    bool? result = true;
    await tester.pumpWidget(
      _host((ctx) async {
        result = await showAuraChoiceDialog<bool>(
          context: ctx,
          title: 'NonBlocking',
          actions: const [AuraChoiceAction(label: 'OK', value: true)],
          blocking: false,
        );
      }),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('NonBlocking'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('NonBlocking'), findsNothing);
    expect(result, isNull);
  });
}
