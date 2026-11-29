import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/comp_band_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _editorApp(AppModel model, {required bool freeFrequency}) => MaterialApp(
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: Scaffold(
    body: SizedBox(
      width: 800,
      height: 240,
      child: CompBandEditor(
        frequencies: model.compFreqs,
        gains: model.compGains,
        freeFrequency: freeFrequency,
        onFrequencyChanged: model.setCompFreq,
        onGainChanged: model.setCompGain,
      ),
    ),
  ),
);

void main() {
  group('compressor editor geometry', () {
    test('frequency axis is logarithmic from 20 Hz to 20 kHz and clamps', () {
      expect(compFreqToX(20, 900), closeTo(0, 1e-9));
      expect(compFreqToX(200, 900), closeTo(300, 1e-9));
      expect(compFreqToX(2000, 900), closeTo(600, 1e-9));
      expect(compFreqToX(20000, 900), closeTo(900, 1e-9));
      expect(compFreqToX(1, 900), closeTo(0, 1e-9));
      expect(compFreqToX(40000, 900), closeTo(900, 1e-9));

      expect(compXToFreq(0, 900), closeTo(20, 1e-9));
      expect(compXToFreq(300, 900), closeTo(200, 1e-9));
      expect(compXToFreq(600, 900), closeTo(2000, 1e-9));
      expect(compXToFreq(900, 900), closeTo(20000, 1e-9));
      expect(compXToFreq(-100, 900), closeTo(20, 1e-9));
      expect(compXToFreq(1000, 900), closeTo(20000, 1e-9));
    });

    test('compressor editor uses coefficient range, not EQ dB range', () {
      expect(compGainToY(1.2, 240), closeTo(0, 1e-9));
      expect(compYToGain(0, 100), closeTo(1.2, 1e-9));
      expect(compYToGain(100, 100), closeTo(-1.2, 1e-9));
      expect(compYToGain(50, 100), closeTo(0.0, 1e-9));
      expect(compGainToY(0, 240), closeTo(120, 1e-9));
      expect(compGainToY(-1.2, 240), closeTo(240, 1e-9));
      expect(compGainToY(2, 240), closeTo(0, 1e-9));
      expect(compYToGain(-20, 240), closeTo(1.2, 1e-9));
      expect(compYToGain(260, 240), closeTo(-1.2, 1e-9));
    });

    test('hit test selects the nearest node only within 16 px', () {
      const size = Size(800, 200);
      const frequencies = [100.0, 1000.0];
      const gains = [0.0, 0.0];

      expect(
        compHitTestNode(const Offset(190, 103), size, frequencies, gains),
        0,
      );
      expect(
        compHitTestNode(const Offset(449, 94), size, frequencies, gains),
        1,
      );
      expect(
        compHitTestNode(const Offset(190, 117), size, frequencies, gains),
        isNull,
      );
      expect(
        compHitTestNode(const Offset(190, 103), size, frequencies, const []),
        isNull,
      );
      expect(
        compHitTestNode(const Offset(190, 103), size, const [], gains),
        isNull,
      );
    });
  });

  testWidgets('vertical drag changes only gain and horizontal drag is gated', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final gainsBefore = List<double>.of(model.compGains);
    final freqsBefore = List<double>.of(model.compFreqs);

    await tester.pumpWidget(_editorApp(model, freeFrequency: false));
    final start = Offset(
      compFreqToX(model.compFreqs[0], 800),
      compGainToY(model.compGains[0], 240),
    );
    await tester.dragFrom(start, const Offset(0, -30));

    expect(model.compGains[0], greaterThan(gainsBefore[0]));
    expect(model.compGains.sublist(1), equals(gainsBefore.sublist(1)));
    expect(model.compFreqs, equals(freqsBefore));
  });

  testWidgets('locked horizontal drag leaves frequency and gain unchanged', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final gainsBefore = List<double>.of(model.compGains);
    final freqsBefore = List<double>.of(model.compFreqs);

    await tester.pumpWidget(_editorApp(model, freeFrequency: false));
    final start = Offset(
      compFreqToX(model.compFreqs[2], 800),
      compGainToY(model.compGains[2], 240),
    );
    await tester.dragFrom(start, const Offset(80, 0));

    expect(model.compFreqs, equals(freqsBefore));
    expect(model.compGains, equals(gainsBefore));
  });

  testWidgets('free-frequency horizontal drag changes only frequency', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final gainsBefore = List<double>.of(model.compGains);
    final freqsBefore = List<double>.of(model.compFreqs);
    const band = 2;

    await tester.pumpWidget(_editorApp(model, freeFrequency: true));
    final start = Offset(
      compFreqToX(model.compFreqs[band], 800),
      compGainToY(model.compGains[band], 240),
    );
    await tester.dragFrom(start, const Offset(80, 0));

    expect(model.compFreqs[band], greaterThan(freqsBefore[band]));
    expect(model.compFreqs[band], lessThan(model.compFreqs[band + 1]));
    expect(model.compFreqs[band - 1], freqsBefore[band - 1]);
    expect(model.compFreqs[band + 1], freqsBefore[band + 1]);
    expect(model.compGains, equals(gainsBefore));
  });

  testWidgets('frequency drag clamps between neighbors with a 1 Hz gap', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final freqsBefore = List<double>.of(model.compFreqs);
    final gainsBefore = List<double>.of(model.compGains);
    const band = 4;

    await tester.pumpWidget(_editorApp(model, freeFrequency: true));
    var start = Offset(
      compFreqToX(model.compFreqs[band], 800),
      compGainToY(model.compGains[band], 240),
    );
    await tester.dragFrom(start, const Offset(-2000, 0));
    expect(model.compFreqs[band], closeTo(801, 1e-9));
    expect(model.compFreqs[band - 1], freqsBefore[band - 1]);
    expect(model.compFreqs[band + 1], freqsBefore[band + 1]);

    start = Offset(
      compFreqToX(model.compFreqs[band], 800),
      compGainToY(model.compGains[band], 240),
    );
    await tester.dragFrom(start, const Offset(2000, 0));
    expect(model.compFreqs[band], closeTo(3399, 1e-9));
    expect(model.compFreqs[band - 1], freqsBefore[band - 1]);
    expect(model.compFreqs[band + 1], freqsBefore[band + 1]);
    expect(model.compGains, equals(gainsBefore));
  });

  testWidgets('frequency drag clamps outer bands to the axis endpoints', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);

    await tester.pumpWidget(_editorApp(model, freeFrequency: true));
    final first = Offset(
      compFreqToX(model.compFreqs.first, 800),
      compGainToY(model.compGains.first, 240),
    );
    await tester.dragFrom(first, const Offset(-2000, 0));
    expect(model.compFreqs.first, closeTo(20, 1e-9));

    final last = Offset(
      compFreqToX(model.compFreqs.last, 800),
      compGainToY(model.compGains.last, 240),
    );
    await tester.dragFrom(last, const Offset(2000, 0));
    expect(model.compFreqs.last, closeTo(20000, 1e-9));
  });

  testWidgets('vertical drag clamps gain without changing frequency', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final frequency = model.compFreqs[0];

    await tester.pumpWidget(_editorApp(model, freeFrequency: false));
    var start = Offset(
      compFreqToX(frequency, 800),
      compGainToY(model.compGains[0], 240),
    );
    await tester.dragFrom(start, const Offset(0, -500));
    expect(model.compGains[0], closeTo(1.2, 1e-9));

    start = Offset(
      compFreqToX(frequency, 800),
      compGainToY(model.compGains[0], 240),
    );
    await tester.dragFrom(start, const Offset(0, 500));
    expect(model.compGains[0], closeTo(-1.2, 1e-9));
    expect(model.compFreqs[0], frequency);
  });

  testWidgets('tapped node shows a coefficient readout', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);

    await tester.pumpWidget(_editorApp(model, freeFrequency: false));
    final node = Offset(
      compFreqToX(model.compFreqs[0], 800),
      compGainToY(model.compGains[0], 240),
    );
    await tester.tapAt(node);
    await tester.pump();

    expect(find.text('B1 · 95 Hz · -0.35'), findsOneWidget);
  });
}
