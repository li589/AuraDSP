// narrow_pages_test.dart — 窄屏页内布局回归（2026-11-20 窄屏立项 P3）
//
// 覆盖：Q2 最小支持宽度 360 下，窄屏可达页逐页装载不产生 RenderFlex/裁切异常。
// 断点基础设施（P0）与外壳/浮层（P1/P2）已在各自测试覆盖，本文件只看页内。
//
// 2026-12-03 导航改版：窄屏不再有主页（电源开关下移到底栏中心），插件页
// 也不在窄屏可达集（改由顶栏右上角图标进入，Android 上整颗不出现），
// 因此窄屏巡回集是「效果 / 脚本 / 处理链 / 可视化」四页；宽屏仍是六页。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/shell.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// 窄屏底栏可达页（顺序即底栏从左到右，中心是电源开关不占项）。
const _narrowPages = <AppPage>[
  AppPage.effects,
  AppPage.liveprog,
  AppPage.chain,
  AppPage.visualizer,
];

/// 宽屏左栏巡检页（Windows/Linux 宿主有插件格式，六项齐全）。
const _widePages = <AppPage>[
  AppPage.home,
  AppPage.effects,
  AppPage.liveprog,
  AppPage.plugins,
  AppPage.chain,
  AppPage.visualizer,
];

Future<AppModel> _pumpAt(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final model = AppModel(testing: true);
  // 每个用例一个模型：用完必须释放，否则 7 个用例累计的定时器会拖垮测试
  // isolate（表现为整文件 did-not-complete，与 B13 同型的基建抖动）。
  addTearDown(model.dispose);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: AppShell(model: model),
    ),
  );
  // 视效页含持续动画，禁用 pumpAndSettle。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return model;
}

/// 收尾：切回效果页让视效页转入离屏（TickerMode 关停动画）。
/// 直接卸载整树会更慢且偶发挂起，切页最贴近真实使用路径。
Future<void> _park(WidgetTester tester) async {
  final key = tester.view.physicalSize.width < 600
      ? 'shell.nav.effects'
      : 'shell.railNav.effects';
  await tester.tap(find.byKey(ValueKey<String>(key)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  group('窄屏页内布局', () {
    for (final page in _narrowPages) {
      testWidgets('360x800 ${page.name} 页无布局异常', (tester) async {
        final model = await _pumpAt(tester, const Size(360, 800));
        await tester.tap(
          find.byKey(ValueKey<String>('shell.nav.${page.name}')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(model.visiblePage.value, page);
        expect(
          tester.takeException(),
          isNull,
          reason: '360x800 下 ${page.name} 页出现布局异常',
        );
        await _park(tester);
      });
    }

    testWidgets('480x900 窄屏四页巡回无布局异常', (tester) async {
      final model = await _pumpAt(tester, const Size(480, 900));
      for (final page in _narrowPages) {
        await tester.tap(
          find.byKey(ValueKey<String>('shell.nav.${page.name}')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(model.visiblePage.value, page);
        expect(
          tester.takeException(),
          isNull,
          reason: '480x900 下 ${page.name} 页出现布局异常',
        );
      }
      await _park(tester);
    });

    for (final width in [390.0, 800.0, 1280.0]) {
      testWidgets('${width.toInt()}x800 脚本与处理链页无布局异常', (tester) async {
        final model = await _pumpAt(tester, Size(width, 800));
        final compact = width < 600;
        // The effects page is initially mounted by IndexedStack. Assert that
        // the supported width itself is clean before checking the target pages.
        expect(
          tester.takeException(),
          isNull,
          reason: '${width.toInt()}x800 初始效果页出现布局异常',
        );
        for (final page in [AppPage.liveprog, AppPage.chain]) {
          final key = compact
              ? 'shell.nav.${page.name}'
              : 'shell.railNav.${page.name}';
          await tester.tap(find.byKey(ValueKey<String>(key)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(model.visiblePage.value, page);
          final layoutError = tester.takeException();
          expect(
            layoutError,
            isNull,
            reason: '${width.toInt()}x800 下 ${page.name} 页出现布局异常',
          );
        }
        await _park(tester);
      });
    }

    // P4：桌面结构回归（非像素基线）。页内降级都按宽度分支，必须验证
    // ≥900 仍走宽布局且不因新分支产生溢出。
    testWidgets('1200x900 六页巡回无布局异常（桌面结构回归）', (tester) async {
      final model = await _pumpAt(tester, const Size(1200, 900));
      for (final page in _widePages) {
        await tester.tap(
          find.byKey(ValueKey<String>('shell.railNav.${page.name}')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(model.visiblePage.value, page);
        expect(
          tester.takeException(),
          isNull,
          reason: '1200x900 下 ${page.name} 页出现布局异常',
        );
      }
      await tester.tap(
        find.byKey(const ValueKey<String>('shell.railNav.home')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
