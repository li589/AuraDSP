import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/comp_band_editor.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/widgets.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
    final granularitySlider = tester.widget<ValueSlider>(
      find.byKey(const ValueKey('compGranularitySlider')),
    );
    expect(granularitySlider.divisions, 4);
    final tfSlider = tester.widget<ValueSlider>(
      find.byKey(const ValueKey('compTfresolutionSlider')),
    );
    expect(tfSlider.divisions, 3);
    tfSlider.onChanged(3);
    await tester.pump();
    expect(model.compTfresolution, 2);
    tfSlider.onChanged(1);
    await tester.pump();
    final transientReadout = find.descendant(
      of: find.byKey(const ValueKey('compTfresolutionSlider')),
      matching: find.text('Transient'),
    );
    expect(transientReadout, findsOneWidget);
    final readoutSlot = find.ancestor(
      of: transientReadout,
      matching: find.byWidgetPredicate(
        (widget) => widget is SizedBox && widget.width == 60,
      ),
    );
    expect(readoutSlot, findsOneWidget);
    expect(tester.getSize(readoutSlot).width, 60);
    final paragraph = tester.renderObject<RenderParagraph>(transientReadout);
    final readoutText = tester.widget<Text>(transientReadout);
    final lineBoxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: readoutText.data!.length),
    );
    expect(
      lineBoxes.map((box) => box.top).toSet(),
      hasLength(1),
      reason: 'Transient must fit the 60px readout without wrapping',
    );
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      tester.getSize(readoutSlot).height,
      lessThanOrEqualTo(paragraph.preferredLineHeight + 0.01),
    );
    expect(find.text('Multiband fine-tuning'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('compResetFrequenciesButton')),
      findsNothing,
    );
    expect(find.byType(CompBandEditor), findsNothing);
    await tester.tap(find.byKey(const ValueKey('compMultibandSwitch')));
    await tester.pumpAndSettle();
    expect(find.byType(CompBandEditor), findsOneWidget);
    final resetButton = find.byKey(
      const ValueKey('compResetFrequenciesButton'),
    );
    final freeFrequencyLabel = find.text('Free frequency adjustment');
    final freeFrequencySwitch = find.byKey(
      const ValueKey('compFreeFrequencySwitch'),
    );
    final resetRect = tester.getRect(resetButton);
    final labelRect = tester.getRect(freeFrequencyLabel);
    final switchRect = tester.getRect(freeFrequencySwitch);
    expect(labelRect.right, lessThan(resetRect.left));
    expect(resetRect.right, lessThanOrEqualTo(switchRect.left));
    expect(switchRect.left - resetRect.right, closeTo(AuraSpace.xs, 0.01));
    expect(tfSlider.format!(0), 'Zero');
    expect(tfSlider.format!(1), 'Transient');
    expect(tfSlider.format!(2), 'Balanced');
    expect(tfSlider.format!(3), 'Fine');
  });
}
