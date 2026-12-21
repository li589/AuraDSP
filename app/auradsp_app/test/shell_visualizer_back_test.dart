// shell_visualizer_back_test.dart — 外壳与可视化页双 PopScope 不叠吞返回键
//（M-14，批 E2，2026-12-21）。
//
// 同根路由上两个 PopScope 都会收到 didPop=false 回调，且外壳的回调先跑。
// 旧实现里可视化页抽屉/菜单/显示档开着时按返回：外壳先把页切回默认页，
// 页面又把抽屉关掉——两级一起退。现在页面经 visualizerInnerBack 声明
// 「仍有内层可退」，外壳只在它为 false 时接管。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/shell.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: AppShell(model: model),
);

Future<AppModel> _openVisualizer(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final model = AppModel(testing: true);
  addTearDown(model.dispose);
  await tester.pumpWidget(_app(model));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(
    find.byKey(const ValueKey<String>('shell.nav.visualizer')),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(model.visiblePage.value, AppPage.visualizer);
  expect(model.visualizerInnerBack.value, isFalse,
      reason: '刚进页：无内层可退');
  return model;
}

Future<void> _pressBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('可视化页抽屉开着：返回键只关抽屉，不切页；再按才由外壳回默认页',
      (tester) async {
    final model = await _openVisualizer(tester);
    // 展开参数抽屉（底栏 tune 图标）。
    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(model.visualizerInnerBack.value, isTrue,
        reason: '抽屉开着：页面必须声明仍有内层可退');

    await _pressBack(tester);
    expect(model.visiblePage.value, AppPage.visualizer,
        reason: '第一下返回只关抽屉；旧实现会被外壳先切回默认页');
    expect(model.visualizerInnerBack.value, isFalse);

    await _pressBack(tester);
    expect(model.visiblePage.value, AppPage.effects,
        reason: '页面无可退层级后由外壳接管：窄屏默认页是 effects');
  });
}
