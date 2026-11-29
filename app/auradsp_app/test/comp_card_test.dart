import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/comp_band_editor.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/widgets.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _compApp(AppModel model) {
  model.setCompEnabled(true);
  model.setEffectsCategory('core');
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: withAuraExtension(ThemeData.dark(), auraDark),
    home: Scaffold(body: EffectsPage(model: model)),
  );
}

void main() {
  testWidgets('advanced panel exposes sliders and gates seven-band editor', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    final compCard = find.ancestor(
      of: find.text('Dynamic Compressor'),
      matching: find.byType(SectionCard),
    );
    await tester.tap(
      find.descendant(of: compCard, matching: find.text('Advanced')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compGranularitySlider')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('compTfresolutionSlider')),
      findsOneWidget,
    );
    expect(find.text('Multiband fine-tuning'), findsOneWidget);
    expect(find.byType(CompBandEditor), findsNothing);
    await tester.tap(find.byKey(const ValueKey('compMultibandSwitch')));
    await tester.pumpAndSettle();
    expect(find.byType(CompBandEditor), findsOneWidget);
  });
}
