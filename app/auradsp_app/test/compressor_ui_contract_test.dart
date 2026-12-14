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
