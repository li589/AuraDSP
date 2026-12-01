// R-H05: the per-channel post trim sliders c2..c7 only take effect
// on the discrete multichannel path. In Matrix mode and on the
// binaural fold (both render through the stereo chain, where the
// engine applies only c0/c1) the card must hide them; in discrete
// mode all eight are shown.
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/widgets.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _postApp(AppModel model) {
  model.setEffectsCategory('late');
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: withAuraExtension(ThemeData.dark(), auraDark),
    home: Scaffold(body: EffectsPage(model: model)),
  );
}

Future<void> _openTrimSection(WidgetTester tester) async {
  // 'Post Gain' appears twice in the card (title + master slider
  // label); both share the same SectionCard ancestor.
  final card = find.ancestor(
    of: find.text('Post Gain').first,
    matching: find.byType(SectionCard),
  );
  expect(card, findsOneWidget);
  await tester.scrollUntilVisible(
    find.descendant(of: card, matching: find.text('Advanced')),
    200.0,
    scrollable: find.byType(ListView).first,
  );
  await tester.tap(find.descendant(of: card, matching: find.text('Advanced')));
  await tester.pumpAndSettle();
}

Finder _slider(String label) => find.byWidgetPredicate(
      (w) => w is ValueSlider && w.label == label,
    );

void main() {
  Future<AppModel> pumpCase(
    WidgetTester tester, {
    required int mode,
    bool binaural = false,
  }) async {
    tester.view.physicalSize = const Size(1280, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.channelsCount = 8;
    model.channelsMode = mode;
    if (binaural) {
      model.spatialOn = true;
      model.spatialBinaural = true;
    }
    await tester.pumpWidget(_postApp(model));
    await tester.pumpAndSettle();
    await _openTrimSection(tester);
    return model;
  }

  testWidgets('discrete mode shows all eight trim sliders', (tester) async {
    await pumpCase(tester, mode: 1);
    for (final label in ['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR']) {
      expect(_slider(label), findsOneWidget, reason: 'missing $label');
    }
  });

  testWidgets('matrix mode hides c2..c7 trim sliders', (tester) async {
    await pumpCase(tester, mode: 0);
    expect(_slider('FL'), findsOneWidget);
    expect(_slider('FR'), findsOneWidget);
    for (final label in ['C', 'LFE', 'SL', 'SR', 'BL', 'BR']) {
      expect(_slider(label), findsNothing, reason: '$label must be hidden');
    }
  });

  testWidgets('binaural fold hides c2..c7 trim sliders', (tester) async {
    await pumpCase(tester, mode: 1, binaural: true);
    expect(_slider('FL'), findsOneWidget);
    expect(_slider('FR'), findsOneWidget);
    for (final label in ['C', 'LFE', 'SL', 'SR', 'BL', 'BR']) {
      expect(_slider(label), findsNothing, reason: '$label must be hidden');
    }
  });
}
