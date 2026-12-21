// gain_reduction_meter_test.dart — GR 表画笔的重绘契约（APP2-53，批 D2，2026-12-20）。
//
// shouldRepaint 此前漏比 maxDb：量程变化而其余字段不变时不重绘，刻度与条长按
// 旧量程绘制。这里用真控件取到新旧画笔直接比较。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

CustomPainter _meterPainter(WidgetTester tester) {
  for (final e in find.byType(CustomPaint).evaluate()) {
    final p = (e.widget as CustomPaint).painter;
    if (p != null && p.runtimeType.toString() == '_GainReductionMeterPainter') {
      return p;
    }
  }
  fail('GR meter painter not found');
}

Widget _app(ValueNotifier<double> gr, {required double maxDb}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(
        body: Center(
          child: GainReductionMeter(grListenable: gr, maxDb: maxDb),
        ),
      ),
    );

void main() {
  testWidgets('量程 maxDb 变化触发重绘；其余不变时不重绘', (tester) async {
    final gr = ValueNotifier<double>(6.0);
    addTearDown(gr.dispose);

    await tester.pumpWidget(_app(gr, maxDb: 24));
    await tester.pump();
    final p24 = _meterPainter(tester);
    expect((p24 as dynamic).maxDb, 24.0, reason: '前提：画笔带上了量程');

    await tester.pumpWidget(_app(gr, maxDb: 24));
    final same = _meterPainter(tester);
    expect(identical(same, p24), isFalse, reason: '前提：每次 build 都是新画笔');
    expect(same.shouldRepaint(p24), isFalse, reason: '字段全同不必重绘');

    await tester.pumpWidget(_app(gr, maxDb: 18));
    final p18 = _meterPainter(tester);
    expect((p18 as dynamic).maxDb, 18.0);
    final d18 = p18 as dynamic;
    final d24 = p24 as dynamic;
    expect(d18.currentGr, d24.currentGr, reason: '前提：只有 maxDb 变了');
    expect(d18.peakGr, d24.peakGr);
    expect(d18.horizontal, d24.horizontal);
    expect(d18.textScale, d24.textScale);
    expect(p18.shouldRepaint(p24), isTrue, reason: '量程变了必须重绘');
  });
}
