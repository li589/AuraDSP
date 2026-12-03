// shell_layout_test.dart — 响应式外壳回归（2026-11-20 窄屏立项 P1）
//
// 覆盖：
// - 360px（Q2 最小支持宽度）显示底部六项导航，切页无布局异常；
// - ≥900 保持左栏，底栏移出视口；
// - 1200 → 360 跨断点缩放不抛异常，底栏滑入。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/features/shell.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/main.dart';
import 'package:auradsp_app/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: AppShell(model: model),
);

Future<AppModel> _pumpAt(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final model = AppModel(testing: true);
  await tester.pumpWidget(_app(model));
  // 不用 pumpAndSettle：视效页含持续动画，settle 可能永不返回。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return model;
}

void main() {
  group('AppShell responsive navigation', () {
    testWidgets('360px 显示底栏，六项等分且选中态生效', (tester) async {
      final model = await _pumpAt(tester, 360);
      expect(tester.takeException(), isNull);

      for (var i = 0; i < 6; i++) {
        expect(
          find.byKey(ValueKey<String>('shell.nav.$i')),
          findsOneWidget,
          reason: '底栏第 $i 项缺失',
        );
      }
      final navRect = tester.getRect(
        find.byKey(const ValueKey<String>('shell.bottomNav')),
      );
      expect(navRect.top, closeTo(740, 1), reason: '底栏应贴在 800 高视口底部');

      await tester.tap(find.byKey(const ValueKey<String>('shell.nav.0')));
      await tester.pump();
      expect(model.visiblePage.value, AppPage.home);
    });

    testWidgets('1200px 保持左栏，底栏移出视口', (tester) async {
      await _pumpAt(tester, 1200);
      expect(tester.takeException(), isNull);

      final railRect = tester.getRect(
        find.byKey(const ValueKey<String>('shell.rail')),
      );
      expect(railRect.left, 0, reason: '桌面左栏应贴左');
      expect(railRect.width, greaterThan(200), reason: '桌面左栏应保持展开态');

      final navRect = tester.getRect(
        find.byKey(const ValueKey<String>('shell.bottomNav')),
      );
      expect(navRect.top, greaterThanOrEqualTo(800), reason: '桌面底栏应在视口外');
    });

    testWidgets('1200 → 360 跨断点缩放，底栏滑入且不抛异常', (tester) async {
      await _pumpAt(tester, 1200);
      tester.view.physicalSize = const Size(360, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final navRect = tester.getRect(
        find.byKey(const ValueKey<String>('shell.bottomNav')),
      );
      expect(navRect.top, closeTo(740, 1), reason: '跨断点后底栏应滑入');
    });

    testWidgets('360 打开设置覆盖层不超视口且无溢出', (tester) async {
      await _pumpAt(tester, 360);
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final rect = tester.getRect(find.byType(SettingsPage));
      expect(rect.width, lessThanOrEqualTo(360));
      expect(rect.height, lessThanOrEqualTo(800));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.top, greaterThanOrEqualTo(0));

      // 关闭浮层，避免测试结束时路由内异步/定时器遗留导致 did-not-complete。
      Navigator.of(tester.element(find.byType(SettingsPage))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('360 引擎致命页不超视口且无溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setConn(EngineConn.fatal);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: ShellGate(model: model),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(Scaffold), findsOneWidget);
    });
    testWidgets('360 引擎状态徽标左对齐，操作图标留在右侧', (tester) async {
      await _pumpAt(tester, 360);
      expect(tester.takeException(), isNull);

      // [用户裁定 2026-12-03] 窄屏徽标单独左对齐
      expect(find.byType(StateBadge), findsOneWidget);
      expect(find.byType(MasterStatusConsole), findsNothing);

      final badge = tester.getRect(find.byType(StateBadge));
      expect(
        badge.left,
        closeTo(AuraSpace.rowGap, 1),
        reason: '窄屏状态徽标应贴左侧 rowGap，而不是跟操作图标一起右对齐',
      );
      expect(badge.left, lessThan(360 / 2), reason: '徽标必须落在左半屏');

      final settings = tester.getRect(
        find.byKey(const ValueKey<String>('shell.topAction.settings')),
      );
      expect(
        settings.right,
        closeTo(360 - AuraSpace.rowGap, 1),
        reason: '最右操作图标应贴右侧 rowGap',
      );
    });

    testWidgets('1200 仍由 MasterStatusConsole 右对齐（本次不改宽屏）', (tester) async {
      await _pumpAt(tester, 1200);
      expect(tester.takeException(), isNull);

      expect(find.byType(MasterStatusConsole), findsOneWidget);
      expect(find.byType(StateBadge), findsNothing);

      final console = tester.getRect(find.byType(MasterStatusConsole));
      expect(
        console.right,
        lessThan(1200),
        reason: '宽屏控制台右侧还要留给操作图标',
      );
      expect(console.left, greaterThan(600), reason: '宽屏控制台必须保持右对齐');
    });
  });
}
