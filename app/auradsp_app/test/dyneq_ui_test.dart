import 'dart:math' as math;

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart' show SemanticsNode;

import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) {
  model
    ..setDyneqEnabled(true)
    ..setEffectsCategory('core');
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: withAuraExtension(ThemeData.dark(), auraDark),
    home: Scaffold(body: EffectsPage(model: model)),
  );
}

Finder _slider(String id) => find.byWidgetPredicate(
      (w) => w is ValueSlider && w.controlId == id,
    );

void main() {
  testWidgets('dynamic EQ tabs isolate one band and graph tap selects it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    final graph = find.byKey(const ValueKey('dyneqGraph'));
    expect(graph, findsOneWidget);
    for (var b = 0; b < 3; b++) {
      expect(find.byKey(ValueKey('dyneqBandTab$b')), findsOneWidget);
    }
    expect(_slider('param.dyneq.low.freq'), findsOneWidget);
    expect(_slider('param.dyneq.mid.freq'), findsNothing);
    expect(_slider('param.dyneq.high.freq'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('dyneqBandTab1')));
    await tester.pumpAndSettle();
    expect(_slider('param.dyneq.mid.freq'), findsOneWidget);
    expect(_slider('param.dyneq.low.freq'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('dyneqBandTab0')));
    await tester.pumpAndSettle();
    expect(_slider('param.dyneq.low.freq'), findsOneWidget);

    await tester.ensureVisible(graph);
    await tester.pumpAndSettle();
    final rect = tester.getRect(graph);
    const left = 28.0;
    const right = 16.0;
    final plotW = rect.width - left - right;
    final f = model.dyneqMidFreq.clamp(20.0, 20000.0);
    final x = rect.left +
        left +
        plotW *
            (math.log(f) - math.log(20.0)) /
            (math.log(20000.0) - math.log(20.0));
    await tester.tapAt(Offset(x, rect.center.dy));
    await tester.pumpAndSettle();
    expect(_slider('param.dyneq.mid.freq'), findsOneWidget);
    expect(_slider('param.dyneq.low.freq'), findsNothing);
    expect(_slider('param.dyneq.high.freq'), findsNothing);
  });

  testWidgets('动态 EQ 频段行：文字左对齐、开关贴右缘', (tester) async {
    tester.view.physicalSize = const Size(1280, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    final band = find.byKey(const ValueKey('dyneq.band.0'));
    await tester.ensureVisible(band);
    await tester.pumpAndSettle();
    final l = AppLocalizations.of(tester.element(band))!;
    final bandRect = tester.getRect(band);
    final titleRect = tester.getRect(
      find.descendant(of: band, matching: find.text(l.dyneqBandLow)),
    );
    final switchRect = tester.getRect(
      find.byKey(const ValueKey('param.dyneq.low.enable')),
    );
    expect((titleRect.left - bandRect.left).abs(), lessThan(2.5),
        reason: '频段标题应左对齐');
    expect((bandRect.right - switchRect.right).abs(), lessThan(2.5),
        reason: '频段开关应贴频段行右缘');
  });

  testWidgets('RV22-APP-43：频响图有读屏摘要，timing 展开行带 expanded 状态',
      (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(1280, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();
    final l = AppLocalizations.of(
        tester.element(find.byKey(const ValueKey('dyneqGraph'))))!;

    // 图摘要：当前段（默认 Low）+ 频率/增益。
    final graphLabel = find.bySemanticsLabel(RegExp(
        '${RegExp.escape(l.dyneqTitle)}: ${RegExp.escape(l.dyneqBandLow)} '
        r'\d+ Hz, -?\d+\.\d dB'));
    expect(graphLabel, findsOneWidget, reason: '频响图必须有读屏节点');

    // timing 展开行：Semantics expanded 随状态翻转。
    final timing = find.text(l.dqIndepTiming);
    await tester.ensureVisible(timing);
    await tester.pumpAndSettle();
    SemanticsNode nodeOf(Finder f) =>
        tester.getSemantics(find.ancestor(
            of: f, matching: find.byType(Semantics)).first);
    expect(nodeOf(timing).flagsCollection.isExpanded, Tristate.isFalse,
        reason: '未展开时 expanded 状态存在且为假');
    await tester.tap(timing);
    await tester.pumpAndSettle();
    expect(nodeOf(timing).flagsCollection.isExpanded, Tristate.isTrue,
        reason: '展开后 expanded 状态必须为真');
    semantics.dispose();
  });
}
