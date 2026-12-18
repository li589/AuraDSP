// spatial_stage_ui_test.dart — 空间卡声场图随路径/布局动态更新（2026-12-18）
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: EffectsPage(model: model)),
    );

String? _stageLabel(WidgetTester tester) {
  final finder = find.byKey(const ValueKey('spatial.stage'));
  if (finder.evaluate().isEmpty) return null;
  return tester.widget<Semantics>(finder).properties.label;
}

void main() {
  testWidgets('5.1.2 双耳/离散声场图与 7.1 切换', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setEffectsCategory('spatial');
    model.setChannelsCountMode(1);
    model.setChannelsCount(8);
    model.channelsMode = 1;
    model.setChannelsLayout(1);
    model.setSpatialOutput(1);
    model.setSpatialEnabled(true);
    model.setSpatialBinaural(true);

    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();
    final binaural = _stageLabel(tester);
    expect(binaural, isNotNull);
    expect(binaural, contains('5.1.2'));
    expect(binaural, contains('TFL/TFR'));
    expect(binaural, contains('Headphones'));

    model.setSpatialBinaural(false);
    await tester.pumpAndSettle();
    final discrete = _stageLabel(tester);
    expect(discrete, contains('Discrete per-channel'));
    expect(discrete, contains('FL/FR only'));

    model.setChannelsLayout(0);
    await tester.pumpAndSettle();
    final legacy = _stageLabel(tester);
    expect(legacy, contains('7.1'));
    expect(legacy, isNot(contains('TFL/TFR')));

    expect(tester.takeException(), isNull);
  });

  testWidgets('声像运动 2 的声场图语义与速度', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setEffectsCategory('spatial');
    model.setSpatialEnabled(true);
    model.setSpatialMotion(2);
    model.setSpatialMotionSpeed(120);

    await tester.pumpWidget(_app(model));
    await tester.pump(const Duration(milliseconds: 50));
    final label = _stageLabel(tester);
    expect(label, isNotNull);
    expect(label, contains('3D orbit'));
    expect(label, contains('120'));
    expect(tester.takeException(), isNull);
  });
}
