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

  // APP3-06 / NEW-15（2026-12-28）：blocking=false 只是「屏障/返回键可关闭」，
  // 不是非模态——弹框在台上时背景照旧不可交互。头注释曾写成「不拦背景、
  // 可先去看别处」，这里把真实行为钉住。探针按钮放在左上角：在屏障之下、
  // 弹框之外（居中的 open 按钮会被弹框盖住，点它测不到屏障）。
  //
  // 关闭有两道闸、各管一路，必须分别钉：屏障点击走 barrierDismissible，
  // 系统返回键／ESC 走 PopScope.canPop（拦截时回调 onBlockedPop，UX-LIB-43）。
  // 只测屏障的话，阻塞模式下放开 canPop 不会被抓到（变异实测）。
  for (final blocking in [false, true]) {
    testWidgets(
        '${blocking ? '阻塞' : '非阻塞'}模式都是模态：背景不可交互，屏障与返回键同口径', (tester) async {
      var probeHits = 0;
      var blockedPops = 0;
      var returned = false;
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: withAuraExtension(
            buildAuraTheme(AuraThemeId.auraDark),
            AuraThemeId.auraDark.palette,
          ),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Stack(
                children: [
                  Positioned(
                    left: 24,
                    top: 24,
                    child: ElevatedButton(
                      onPressed: () => probeHits++,
                      child: const Text('probe'),
                    ),
                  ),
                  Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        result = await showAuraChoiceDialog<bool>(
                          context: ctx,
                          title: 'Modal',
                          actions: const [
                            AuraChoiceAction(label: 'OK', value: true),
                          ],
                          blocking: blocking,
                          onBlockedPop: () => blockedPops++,
                        );
                        returned = true;
                      },
                      child: const Text('open'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final probe = find.text('probe');
      Future<void> open() async {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('Modal'), findsOneWidget);
      }

      await open();

      // 第一道闸：系统返回键／ESC。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      if (blocking) {
        expect(find.text('Modal'), findsOneWidget, reason: '阻塞模式：返回键不关闭');
        expect(blockedPops, 1, reason: '拦截返回时须回调一次 onBlockedPop');
        expect(returned, isFalse, reason: '阻塞模式：返回键后弹框的 Future 不得完成');
      } else {
        expect(find.text('Modal'), findsNothing, reason: '非阻塞模式：返回键关闭');
        expect(returned, isTrue);
        expect(result, isNull);
        expect(blockedPops, 0, reason: '没拦截就不该回调 onBlockedPop');
        returned = false;
        result = null;
        await open();
      }

      // 第二道闸：点背景上的探针按钮——这一下落在模态屏障上，不穿到按钮。
      await tester.tap(probe, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(probeHits, 0, reason: '模态在台上时背景按钮不得被触发');
      if (blocking) {
        expect(find.text('Modal'), findsOneWidget, reason: '阻塞模式：点背景不关闭');
        expect(returned, isFalse, reason: '阻塞模式：点背景后弹框的 Future 不得完成');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(result, isTrue);
      } else {
        expect(find.text('Modal'), findsNothing, reason: '非阻塞模式：点屏障关闭');
        expect(returned, isTrue);
        expect(result, isNull);
      }

      // 弹框关掉后背景恢复可交互。
      await tester.tap(probe);
      await tester.pumpAndSettle();
      expect(probeHits, 1);
    });
  }
}
