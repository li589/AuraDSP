import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/compressor_ui_contract.dart';
import 'package:auradsp_app/features/effects_page.dart';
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

  test('effective ratio follows global ratio × band weight', () {
    expect(compEffectiveRatio(4.0, 0.0), closeTo(1.0, 1e-9));
    expect(compEffectiveRatio(4.0, -0.35), closeTo(1 / 0.7375, 1e-9));
    expect(compEffectiveRatio(4.0, -1.0), closeTo(4.0, 1e-9));
    // 正权重是扩展：输出斜率 >1，有效比率 <1。
    expect(compEffectiveRatio(4.0, 0.35), closeTo(1 / 1.2625, 1e-9));
    // 权重过负时斜率 ≤0，按无限强压缩处理。
    expect(compEffectiveRatio(20.0, -1.2), double.infinity);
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
}
