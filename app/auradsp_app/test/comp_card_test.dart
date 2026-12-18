import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/comp_band_editor.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart';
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

/// 英文环境下的 l10n 取值器：断言用 l10n 实际输出的文本，而不是抄一份
/// 字面量——抄的字面量在 locale 或文案调整后就与页面脱节（2026-12-07）。
AppLocalizations _en(WidgetTester tester) => AppLocalizations.of(
  tester.element(find.byKey(const ValueKey('effect.card.comp'))),
)!;

void main() {
  testWidgets('MB mode hides global threshold/ratio/attack/release on card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setCompMultiband(true);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('param.comp.threshold')), findsNothing);
    expect(find.byKey(const ValueKey('param.comp.ratio')), findsNothing);
    expect(find.byKey(const ValueKey('param.comp.attack')), findsNothing);
    expect(find.byKey(const ValueKey('param.comp.release')), findsNothing);
    expect(find.byKey(const ValueKey('param.comp.knee')), findsOneWidget);
    expect(find.byKey(const ValueKey('param.comp.mix')), findsOneWidget);
  });

  testWidgets('Android hides true-multiband switch and explains why', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effect.comp.advanced')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compMultibandEnableSwitch')),
        findsNothing);
    expect(find.text(_en(tester).compMultibandUnsupported), findsOneWidget);
  });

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
    // 用卡片语义 key 定位（2026-12-07）：此前靠 find.text('Dynamic Compressor')
    // 与 find.text('Advanced')，卡片文案改走 l10n 后必失效——测试耦合文案
    // 而非行为，是这类"测试没红但已无意义"的根源。
    final compCard = find.byKey(const ValueKey('effect.card.comp'));
    expect(compCard, findsOneWidget, reason: '压限卡片必须存在');
    // A：主卡必须把全局 ratio 与 7 段权重缩放后的有效比率讲清楚。
    expect(find.textContaining('Effective ratio'), findsOneWidget);
    final l = _en(tester);
    expect(find.text(l.compQuickHint), findsOneWidget, reason: '主卡需一句人话说明');
    expect(find.text(l.compKnee), findsOneWidget, reason: 'Knee 应在主控区');
    expect(find.text(l.compMix), findsOneWidget, reason: 'Mix 应在主控区');
    expect(find.text(l.compAttack), findsWidgets, reason: 'Attack 应在主控区');
    expect(find.text(l.compRelease), findsWidgets, reason: 'Release 应在主控区');
    expect(find.text(l.compScHpf), findsOneWidget, reason: 'Sidechain HPF 应在 Expert');
    expect(find.text(l.outputGainGate), findsWidgets,
        reason: '输出补偿已移到主控区');
    await tester.tap(find.byKey(const ValueKey('effect.comp.advanced')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compGranularitySlider')), findsOneWidget);
    expect(find.text(l.compExpert), findsOneWidget, reason: '高级区改名为 Expert');
    expect(find.textContaining('Per-band effective ratio'), findsOneWidget);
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
    // UX-FX-04：读数槽改 ConstrainedBox(minWidth: 60) 允许撑宽。
    final readoutSlot = find.ancestor(
      of: transientReadout,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ConstrainedBox && widget.constraints.minWidth == 60,
      ),
    );
    expect(readoutSlot, findsOneWidget);
    expect(tester.getSize(readoutSlot).width, greaterThanOrEqualTo(60));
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
    expect(find.text(_en(tester).compMultibandFineTune), findsOneWidget);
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
    final freeFrequencyLabel = find.text(_en(tester).compFreeFrequency);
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

  testWidgets('flat band weights show honest warning and can be restored', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    // 复现「All Effects Off 后单独开压限」的遗留会话：权重全 0。
    for (var i = 0; i < 7; i++) {
      model.setCompGain(i, 0.0);
    }
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('band weights are 0'),
      findsOneWidget,
      reason: '权重全 0 时必须显式提示压限不产生衰减',
    );

    _CompressorPainterHandle painter() {
      for (final e in find.byType(CustomPaint).evaluate()) {
        final w = e.widget as CustomPaint;
        final p = w.painter;
        if (p != null &&
            p.runtimeType.toString().contains('CompressorPainter')) {
          return _CompressorPainterHandle(p);
        }
      }
      fail('compressor scope painter not found');
    }

    expect(
      painter().bandWeight,
      closeTo(0.0, 1e-9),
      reason: '传输曲线必须按频带权重退化为 1:1 直线',
    );

    await tester.tap(find.byKey(const ValueKey('compBandsRestoreButton')));
    await tester.pumpAndSettle();
    expect(model.compGains, everyElement(-0.35));
    expect(find.textContaining('band weights are 0'), findsNothing);
    expect(painter().bandWeight, closeTo(-0.35, 1e-9));
  });
}

/// 只读访问私有 painter 的公开字段（测试内 dynamic 桥）。
class _CompressorPainterHandle {
  final dynamic painter;
  _CompressorPainterHandle(this.painter);
  double get bandWeight => (painter.bandWeight as num).toDouble();
}
