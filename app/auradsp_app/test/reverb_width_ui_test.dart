// R-H06：立体声 width UI 上限与引擎/ParamSpec 语义域 [0.2, 2.0] 对齐。
// ENG-2（P-071）已让立体声路径在 width>1 时真加宽（湿声差值 M/S 侧分量
// 放大），但滑块在立体声路径仍钳在 1.0，用户够不到。本测试钉住：
// 两条路径滑块 max 均为 2.0、设 2.0 后模型回读一致、说明文案按路径分支。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/widgets.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _reverbApp(AppModel model, {required bool mc}) {
  if (mc) {
    // 离散多声道路径：channelsMode=1 且双耳未开 → reverbMcPath。
    model.channelsMode = 1;
  }
  model.setReverbPreset(5); // 精选大音乐厅：开启混响（isSpatialReverbOn）
  model.setEffectsCategory('spatial');
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: withAuraExtension(ThemeData.dark(), auraDark),
    home: Scaffold(body: EffectsPage(model: model)),
  );
}

Future<ValueSlider> _openWidthSlider(
  WidgetTester tester,
  AppModel model, {
  required bool mc,
}) async {
  tester.view.physicalSize = const Size(1280, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_reverbApp(model, mc: mc));
  await tester.pumpAndSettle();
  final card = find.ancestor(
    of: find.text('Spatial Reverb'),
    matching: find.byType(SectionCard),
  );
  await tester.tap(find.descendant(of: card, matching: find.text('Advanced')));
  await tester.pumpAndSettle();
  final finder = find.byKey(const ValueKey('reverbWidthSlider'));
  await tester.scrollUntilVisible(finder, 200);
  await tester.pumpAndSettle();
  expect(finder, findsOneWidget);
  return tester.widget<ValueSlider>(finder);
}

void main() {
  testWidgets('stereo path: width slider reaches 2.0 and reads back', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final slider = await _openWidthSlider(tester, model, mc: false);
    expect(model.reverbMcPath, isFalse);
    expect(slider.max, 2.0, reason: '立体声滑块上限须与 ParamSpec 2.0 一致');
    expect(slider.infoMessage, contains('wet'));
    slider.onChanged(2.0);
    await tester.pump();
    expect(model.fvWidth, 2.0);
    final after = tester.widget<ValueSlider>(
      find.byKey(const ValueKey('reverbWidthSlider')),
    );
    expect(after.value, 2.0, reason: '回读一致：滑块显示值须跟随模型');
  });

  testWidgets('MC path: width slider reaches 2.0 and reads back', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final slider = await _openWidthSlider(tester, model, mc: true);
    expect(model.reverbMcPath, isTrue);
    expect(slider.max, 2.0);
    expect(slider.infoMessage, contains('FDN'));
    slider.onChanged(2.0);
    await tester.pump();
    expect(model.fvWidth, 2.0);
    final after = tester.widget<ValueSlider>(
      find.byKey(const ValueKey('reverbWidthSlider')),
    );
    expect(after.value, 2.0);
  });
}
