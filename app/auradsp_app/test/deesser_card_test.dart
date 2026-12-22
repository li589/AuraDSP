// deesser_card_test.dart — 齿音消除独立化回归（2026-12-18）
// 守住两件事：① gate 开关不再联动 deesser；② deesser 在前置整形类第 3 张卡，
// 且自带主开关/频段/强度（不再藏在噪声门高级区）。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/effect_registry.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/widgets.dart';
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

void main() {
  test('gate 关闭不再联动关闭 deesser', () {
    final m = AppModel(testing: true);
    m.setDeesserEnabled(true);
    m.setGateEnabled(true);
    m.setGateEnabled(false);
    expect(m.gateOn, isFalse);
    expect(m.deesserOn, isTrue,
        reason: 'deesser 独立效果，不得被 gate 联动关闭');
  });

  test('deesser 在前置整形类第 3 张卡，stage 计量槽 21', () {
    expect(kEffectCategories['front'], [
      'input',
      'filter',
      'deesser',
      'gate',
      'bass_shaping',
    ]);
    expect(kEffectCardIndex['deesser'], '3');
    expect(kEffectStageById['deesser']!.meterIndex, 21);
    expect(kChainPinnedHead, ['filter', 'deesser', 'gate', 'bassmono']);
  });

  testWidgets('deesser 独立卡渲染主开关/频段/强度', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final m = AppModel(testing: true)..setDeesserEnabled(true);
    await tester.pumpWidget(_app(m));
    await tester.pumpAndSettle();

    expect(find.text('De-esser'), findsWidgets);
    expect(find.text('Sibilance band'), findsOneWidget);
    final deesserCard = find.ancestor(
      of: find.text('Sibilance band'),
      matching: find.byType(SectionCard),
    );
    expect(
      find.descendant(of: deesserCard, matching: find.text('Threshold')),
      findsOneWidget,
    );
    expect(find.text('Reduction'), findsOneWidget);
    // gate 卡的高级区不再出现 deesser 开关。
    final gateCard = find.ancestor(
      of: find.text('Noise Gate'),
      matching: find.byType(SectionCard),
    );
    expect(gateCard, findsOneWidget);
    expect(
      find.descendant(of: gateCard, matching: find.text('De-esser')),
      findsNothing,
    );
  });
}
