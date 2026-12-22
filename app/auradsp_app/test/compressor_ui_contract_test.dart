import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/compressor_ui_contract.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'TF slider order maps fast to slow without renumbering engine values',
    () {
      expect(kCompTfresEngineOrder, [3, 0, 1, 2]);
      expect(compTfresEngineToUi(1), 2);
      expect(compTfresUiToEngine(0), 3);
      expect(compTfresUiToEngine(3), 2);
    },
  );

  test('canonical gain defaults match the model band count and values', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);

    expect(kCompDefaultGains, hasLength(kCompDefaultFrequencies.length));
    expect(kCompDefaultGains, everyElement(-0.35));
    expect(model.compGains, equals(kCompDefaultGains));
    expect(model.compKnee, 0.0);
    expect(model.compMix, 1.0);
    expect(model.compAttack, 0.14);
    expect(model.compRelease, 0.14);
    expect(model.compScHpf, 0.0);
  });

  test('RV22-APP-48：band weight average is the mean of band gains', () {
    // 2026-12-21（批 E18 / APP-07）：compEffectiveRatio 与 comp_band_editor
    // 成孤儿已删除，旧用例名「effective ratio…」与弱化后的常量断言名实
    // 不符。现守卫 comp_card 摘要实际在用的权重折算（平均）数值语义：
    expect(compBandWeightAverage(const []), 0.0, reason: '空表 = 无压缩方向');
    expect(compBandWeightAverage(kCompDefaultGains), closeTo(-0.35, 1e-12),
        reason: '默认 7 段等权平均 = -0.35（压缩方向）');
    expect(compBandWeightAverage(const [-1.0, 0.0, 0.5]),
        closeTo(-0.5 / 3, 1e-12));
    expect(compBandWeightAverage(const [0.35]), 0.35,
        reason: '正权 = 扩张方向，符号不得被吞');
    // 权重进传输曲线：负权压缩、正权扩张、零权恒等（斜率约定）。
    double out(double w) => compCompressedDb(10,
        threshold: 0, ratio: 4, knee: 0, bandWeight: w);
    expect(out(0), 10);
    expect(out(-0.35), closeTo(10 - 10 * 0.75 * 0.35, 1e-12));
    expect(out(0.35), greaterThan(10));
  });

  test('multiband parameter registry exposes 7×8 ids with exact defaults', () {
    expect(ParamRegistry.compBandSpecs, hasLength(56));
    for (var b = 1; b <= 7; b++) {
      final base = (b - 1) * 8;
      expect(ParamRegistry.compBandSpecs[base].id,
          'comp.band$b.threshold');
      expect(ParamRegistry.compBandSpecs[base].defaultValue, -18.0);
      expect(ParamRegistry.compBandSpecs[base + 1].id,
          'comp.band$b.ratio');
      expect(ParamRegistry.compBandSpecs[base + 1].defaultValue, 4.0);
      expect(ParamRegistry.compBandSpecs[base + 2].id,
          'comp.band$b.knee');
      expect(ParamRegistry.compBandSpecs[base + 2].defaultValue, 0.0);
      expect(ParamRegistry.compBandSpecs[base + 3].id,
          'comp.band$b.attack');
      expect(ParamRegistry.compBandSpecs[base + 3].defaultValue, 0.14);
      expect(ParamRegistry.compBandSpecs[base + 4].id,
          'comp.band$b.release');
      expect(ParamRegistry.compBandSpecs[base + 4].defaultValue, 0.14);
      expect(ParamRegistry.compBandSpecs[base + 5].id,
          'comp.band$b.enable');
      expect(ParamRegistry.compBandSpecs[base + 5].defaultValue, true);
      expect(ParamRegistry.compBandSpecs[base + 6].id,
          'comp.band$b.solo');
      expect(ParamRegistry.compBandSpecs[base + 6].defaultValue, false);
      expect(ParamRegistry.compBandSpecs[base + 7].id,
          'comp.band$b.mute');
      expect(ParamRegistry.compBandSpecs[base + 7].defaultValue, false);
    }
  });

  testWidgets('ValueSlider forwards discrete divisions', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        home: Scaffold(
          body: ValueSlider(
            label: 'Granularity',
            value: 1,
            defaultValue: 1,
            min: 0,
            max: 4,
            divisions: 4,
            unit: '',
            onChanged: (_) {},
          ),
        ),
      ),
    );
    expect(tester.widget<Slider>(find.byType(Slider)).divisions, 4);
  });

  testWidgets('RV22-APP-44：数值输入范围提示小数位与初值同口径、负 scale 交换',
      (tester) async {
    Future<String> hintFor(double editScale) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: Scaffold(
            body: ValueSlider(
              label: 'Freq',
              value: 95,
              defaultValue: 95,
              min: 20,
              max: 20000,
              step: 1,
              unit: 'Hz',
              editScale: editScale,
              editUnit: 'kHz',
              format: (v) => v.toStringAsFixed(0),
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('95 Hz'));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField));
      final hint = field.decoration!.hintText!;
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      return hint;
    }

    // kHz 换算：0.020–20.000（旧实现固定 2 位显示 0.02–20.00，
    // 且范围 <0.01 时会显示误导的 0.00）。
    expect(await hintFor(0.001), 'Range 0.020 – 20.000');
    // 负 scale：提示恒为小–大，不得反序。
    expect(await hintFor(-0.001), 'Range -20.000 – -0.020');
  });
}
