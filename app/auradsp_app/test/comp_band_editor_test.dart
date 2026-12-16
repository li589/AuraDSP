import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/comp_band_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _editorApp(
  AppModel model, {
  required bool freeFrequency,
  Size size = const Size(800, 240),
}) => MaterialApp(
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: Scaffold(
    body: SizedBox(
      width: size.width,
      height: size.height,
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

Offset _nodePosition(
  AppModel model,
  int band, {
  Size size = const Size(800, 240),
}) {
  final plotRect = compPlotRect(size);
  return plotRect.topLeft +
      Offset(
        compFreqToX(model.compFreqs[band], plotRect.width),
        compGainToY(model.compGains[band], plotRect.height),
      );
}

Future<void> _dragFrom(WidgetTester tester, Offset start, Offset offset) async {
  await tester.dragFrom(start, offset);
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _dragToFrequency(
  WidgetTester tester,
  AppModel model,
  int band,
  double frequency,
) async {
  const size = Size(800, 240);
  final plotRect = compPlotRect(size);
  final start = _nodePosition(model, band, size: size);
  final targetX = plotRect.left + compFreqToX(frequency, plotRect.width);
  await _dragFrom(tester, start, Offset(targetX - start.dx, 0));
}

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

    test('hit test selects the nearest node only within 24 px', () {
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
        compHitTestNode(const Offset(190, 125), size, frequencies, gains),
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

  for (final freeFrequency in [false, true]) {
    testWidgets(
      'double tap resets only the nearest band (free frequency: $freeFrequency)',
      (tester) async {
        final model = AppModel(testing: true);
        addTearDown(model.dispose);
        const band = 2;
        model.setCompFreq(band, 600);
        model.setCompGain(band, 0.4);
        final frequenciesBefore = List<double>.of(model.compFreqs);
        final gainsBefore = List<double>.of(model.compGains);

        await tester.pumpWidget(
          _editorApp(model, freeFrequency: freeFrequency),
        );
        final node = _nodePosition(model, band);
        final tapPosition = node + const Offset(12, 0);
        await tester.tapAt(tapPosition);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(tapPosition);
        await tester.pump(const Duration(milliseconds: 350));

        expect(model.compFreqs[band], 400);
        expect(model.compGains[band], -0.35);
        for (var i = 0; i < model.compFreqs.length; i++) {
          if (i == band) continue;
          expect(model.compFreqs[i], frequenciesBefore[i]);
          expect(model.compGains[i], gainsBefore[i]);
        }
      },
    );
  }

  testWidgets('drag after a single tap does not trigger a pending reset', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const band = 2;
    model.setCompFreq(band, 600);
    model.setCompGain(band, 0.4);
    final frequenciesBefore = List<double>.of(model.compFreqs);
    final gainsBefore = List<double>.of(model.compGains);

    await tester.pumpWidget(_editorApp(model, freeFrequency: true));
    final node = _nodePosition(model, band);
    await tester.tapAt(node);
    await tester.pump(const Duration(milliseconds: 50));
    await _dragFrom(tester, node, const Offset(0, -30));

    expect(model.compFreqs, equals(frequenciesBefore));
    expect(model.compGains[band], greaterThan(gainsBefore[band]));
    expect(
      model.compGains.sublist(0, band),
      equals(gainsBefore.sublist(0, band)),
    );
    expect(
      model.compGains.sublist(band + 1),
      equals(gainsBefore.sublist(band + 1)),
    );
  });

  testWidgets('reset clamps to a moved lower neighbor without reordering', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    const band = 2;
    model.setCompGain(band, 0.4);

    await tester.pumpWidget(_editorApp(model, freeFrequency: true));
    await _dragToFrequency(tester, model, band, 600);
    expect(model.compFreqs[band], closeTo(600, 1e-9));
    await _dragToFrequency(tester, model, band - 1, 500);
    expect(model.compFreqs[band - 1], closeTo(500, 1e-9));
    expect(model.compFreqs[band - 1], greaterThan(400));

    final frequenciesBefore = List<double>.of(model.compFreqs);
    final gainsBefore = List<double>.of(model.compGains);
    final node = _nodePosition(model, band);
    await tester.tapAt(node);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(node);
    await tester.pump(const Duration(milliseconds: 350));

    expect(model.compFreqs[band], closeTo(501, 1e-9));
    expect(model.compGains[band], -0.35);
    for (var i = 0; i < model.compFreqs.length; i++) {
      if (i == band) continue;
      expect(model.compFreqs[i], frequenciesBefore[i]);
      expect(model.compGains[i], gainsBefore[i]);
    }
  });

  for (final size in [const Size(800, 240), const Size(320, 240)]) {
    testWidgets('axis labels stay inside and never overlap at $size', (
      tester,
    ) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      await tester.pumpWidget(
        _editorApp(model, freeFrequency: false, size: size),
      );
      await tester.pump();
      final editorRect = tester.getRect(find.byType(CompBandEditor));
      const requiredLabels = [
        '20 Hz',
        '1 kHz',
        '20 kHz',
        '+1.2',
        '0.0',
        '-1.2',
      ];
      for (final label in requiredLabels) {
        expect(find.text(label), findsOneWidget, reason: '$label at $size');
      }
      if (size.width == 800) {
        expect(find.text('100 Hz'), findsOneWidget);
        expect(find.text('10 kHz'), findsOneWidget);
      }

      final labels = <String>[
        ...requiredLabels,
        if (find.text('100 Hz').evaluate().isNotEmpty) '100 Hz',
        if (find.text('10 kHz').evaluate().isNotEmpty) '10 kHz',
      ];
      final rectangles = [
        for (final label in labels) tester.getRect(find.text(label)),
      ];
      for (var i = 0; i < rectangles.length; i++) {
        final rect = rectangles[i];
        expect(rect.left, greaterThanOrEqualTo(editorRect.left - 0.01));
        expect(rect.top, greaterThanOrEqualTo(editorRect.top - 0.01));
        expect(rect.right, lessThanOrEqualTo(editorRect.right + 0.01));
        expect(rect.bottom, lessThanOrEqualTo(editorRect.bottom + 0.01));
        for (var j = i + 1; j < rectangles.length; j++) {
          expect(
            rect.overlaps(rectangles[j]),
            isFalse,
            reason:
                '${labels[i]} $rect overlaps ${labels[j]} ${rectangles[j]} at $size',
          );
        }
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('vertical drag changes only gain and horizontal drag is gated', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final gainsBefore = List<double>.of(model.compGains);
    final freqsBefore = List<double>.of(model.compFreqs);

    await tester.pumpWidget(_editorApp(model, freeFrequency: false));
    final start = _nodePosition(model, 0);
    await _dragFrom(tester, start, const Offset(0, -30));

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
    final start = _nodePosition(model, 2);
    await _dragFrom(tester, start, const Offset(80, 0));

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
    final start = _nodePosition(model, band);
    await _dragFrom(tester, start, const Offset(80, 0));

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
    var start = _nodePosition(model, band);
    await _dragFrom(tester, start, const Offset(-2000, 0));
    expect(model.compFreqs[band], closeTo(801, 1e-9));
    expect(model.compFreqs[band - 1], freqsBefore[band - 1]);
    expect(model.compFreqs[band + 1], freqsBefore[band + 1]);

    start = _nodePosition(model, band);
    await _dragFrom(tester, start, const Offset(2000, 0));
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
    final first = _nodePosition(model, 0);
    await _dragFrom(tester, first, const Offset(-2000, 0));
    expect(model.compFreqs.first, closeTo(20, 1e-9));

    final last = _nodePosition(model, model.compFreqs.length - 1);
    await _dragFrom(tester, last, const Offset(2000, 0));
    expect(model.compFreqs.last, closeTo(20000, 1e-9));
  });

  testWidgets('vertical drag clamps gain without changing frequency', (
    tester,
  ) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final frequency = model.compFreqs[0];

    await tester.pumpWidget(_editorApp(model, freeFrequency: false));
    var start = _nodePosition(model, 0);
    await _dragFrom(tester, start, const Offset(0, -500));
    expect(model.compGains[0], closeTo(1.2, 1e-9));

    start = _nodePosition(model, 0);
    await _dragFrom(tester, start, const Offset(0, 500));
    expect(model.compGains[0], closeTo(-1.2, 1e-9));
    expect(model.compFreqs[0], frequency);
  });

  testWidgets('tapped node shows a coefficient readout', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);

    await tester.pumpWidget(_editorApp(model, freeFrequency: false));
    final node = _nodePosition(model, 0);
    await tester.tapAt(node);
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('B1 · 95 Hz · Weight -0.35'), findsOneWidget);
  });
}
