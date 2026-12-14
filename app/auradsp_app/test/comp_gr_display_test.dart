// R-H02: the compressor transfer scope must display ONLY the
// engine-measured GR. With a hot input level but engine GR = 0 the
// shown GR stays 0 (an earlier client-side estimate fabricated a
// reading from the input level); when the engine reports GR, the
// scope follows it. 2026-12-04 用户裁定：图示下方说明文字已删除，
// 本测试只钉 GR 语义，不再断言 caption。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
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

/// Finds the compressor scope painter and reads its public fields
/// via dynamic dispatch (the painter class itself is private).
({double inDb, double grDb}) _scopeValues(WidgetTester tester) {
  for (final e in find.byType(CustomPaint).evaluate()) {
    final w = e.widget as CustomPaint;
    final p = w.painter;
    if (p != null && p.runtimeType.toString().contains('CompressorPainter')) {
      final d = p as dynamic;
      return (inDb: (d.inDb as num).toDouble(), grDb: (d.grDb as num).toDouble());
    }
  }
  fail('compressor scope painter not found');
}

void main() {
  testWidgets('hot input with engine GR 0 shows GR 0; engine GR is followed',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_compApp(model));
    await tester.pump();

    // Hot input on FL/FR, engine reports no gain reduction.
    model.vizHub.levelL.value = -3.0;
    model.vizHub.levelR.value = -6.0;
    model.vizHub.grComp.value = 0.0;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    var v = _scopeValues(tester);
    expect(v.inDb, greaterThan(-10.0),
        reason: 'input ball must register the hot FL/FR level');
    expect(v.grDb, 0.0,
        reason: 'GR must stay 0 when the engine reports 0 (no fabrication)');

    // Engine reports real GR: the scope follows it.
    model.vizHub.grComp.value = 6.0;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    v = _scopeValues(tester);
    expect(v.grDb, greaterThan(5.0),
        reason: 'scope must follow the engine-measured GR');
  });
}
