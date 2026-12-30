import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/ui_helpers.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/ui/widgets.dart' show AuraChoiceChip;
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _compApp(AppModel model, {Locale locale = const Locale('en')}) {
  model.setCompEnabled(true);
  model.setEffectsCategory('core');
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: locale,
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
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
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
    expect(find.byKey(const ValueKey('param.comp.knee')), findsNothing);
    expect(find.byKey(const ValueKey('param.comp.mix')), findsOneWidget);
    expect(find.byKey(const ValueKey('param.comp.sc_hpf')), findsOneWidget);
  });

  testWidgets('Android 系统全局：true-multiband is gated off with a stated reason', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.audioMode = 'system_fx';
    // APP-35（2026-12-20）：此前断言 `find.text(compMultibandUnsupported)`
    // findsNothing——说明文案在 InfoBadge 的提示串里，从来不是独立 Text，
    // 断言恒真。现在分别钉住「门控生效」「选择器禁用」「原因可见」。
    // 模型侧置成分频（会话恢复可能带来）：卡片仍必须按经典模式呈现。
    model.setCompMultiband(true);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    expect(model.compMultiband, isTrue, reason: '前提：模型侧处于分频');

    // 门控：全局参数照常显示，分频段编辑器不出现
    expect(find.byKey(const ValueKey('param.comp.threshold')), findsOneWidget);
    expect(find.byKey(const ValueKey('param.comp.ratio')), findsOneWidget);
    expect(find.byKey(const ValueKey('param.comp.attack')), findsOneWidget);
    expect(find.byKey(const ValueKey('param.comp.release')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('param.comp.band1.threshold')),
      findsNothing,
    );

    // 禁用态：模式选择器不可切换，选中态停在「经典」
    final selector = tester.widget<SegmentedButton<bool>>(
      find.byKey(const ValueKey('compModeSelector')),
    );
    expect(selector.onSelectionChanged, isNull,
        reason: 'Android 上模式选择器必须禁用');
    expect(selector.selected, {false});

    // 原因：模式提示里写明为什么
    final info = tester.widget<InfoBadge>(
      find.byKey(const ValueKey('compModeInfo')),
    );
    expect(info.message, contains(_en(tester).compMultibandUnsupported));
  });

  testWidgets('crossover mode exposes 1-7 tabs and per-band group controls', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1280, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('compModeSelector')));
    await tester.pumpAndSettle();
    // SegmentedButton 的第二个分段是“分频”。
    await tester.tap(find.text('Crossover'));
    await tester.pumpAndSettle();
    expect(model.compMultiband, isTrue);
    expect(find.byKey(const ValueKey('compBandTab1')), findsOneWidget);
    expect(find.byKey(const ValueKey('compBandTab7')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('effect.comp.advanced')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compBandGroup')), findsOneWidget);
    expect(find.byKey(const ValueKey('compOutputGainFrame')), findsOneWidget);
    expect(find.byKey(const ValueKey('compChannelRoutingCard')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('compChannelModeSelector')),
      findsOneWidget,
    );
    for (final id in [
      'param.comp.band1.threshold',
      'param.comp.band1.ratio',
      'param.comp.band1.knee',
      'param.comp.band1.attack',
      'param.comp.band1.release',
      'param.comp.freq1',
    ]) {
      expect(find.byKey(ValueKey(id)), findsOneWidget, reason: id);
    }
    // RV18-APP-18：曲线下常驻标注选中段号与状态（高级区折叠时亦然）。
    expect(find.byKey(const ValueKey('compCurveBandLabel')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('compCurveBandLabel'))).data,
      contains('1'),
    );
    await tester.tap(find.byKey(const ValueKey('comp.band1.solo')));
    await tester.pump();
    expect(model.compBandSolos[0], isTrue);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('compCurveBandLabel'))).data,
      contains(_en(tester).compBandSolo),
    );
    await tester.tap(find.byKey(const ValueKey('compBandTab2')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('param.comp.band2.knee')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('param.comp.band1.knee')),
      findsNothing,
    );
  });

  testWidgets('Android 系统全局：分频态可显式退出（不锁死）', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.audioMode = 'system_fx';
    model.setCompMultiband(true);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    expect(model.compMultiband, isTrue, reason: '前提：会话/预设带入分频');
    expect(find.byKey(const ValueKey('compMultibandReset')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('compMultibandReset')));
    await tester.pumpAndSettle();
    expect(model.compMultiband, isFalse);
    expect(
      find.byKey(const ValueKey('param.comp.band1.threshold')),
      findsNothing,
    );
  });

  testWidgets('Android Rootless/Root 可切换到分频模式（仅系统全局门控）', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final mode in ['rootless', 'rootless_shizuku', 'root', 'root_enhanced']) {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.audioMode = mode;
      await tester.pumpWidget(_compApp(model));
      await tester.pumpAndSettle();
      final selector = tester.widget<SegmentedButton<bool>>(
        find.byKey(const ValueKey('compModeSelector')),
      );
      expect(selector.onSelectionChanged, isNotNull,
          reason: '$mode 下模式选择器必须可用');
      await tester.tap(find.text('Crossover'));
      await tester.pumpAndSettle();
      expect(model.compMultiband, isTrue, reason: '$mode 必须能切到分频');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Android 360 中文：模式标签与选择器同一行', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_compApp(model, locale: const Locale('zh')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final l = AppLocalizations.of(
      tester.element(find.byKey(const ValueKey('effect.card.comp'))),
    )!;
    final labelRect = tester.getRect(find.text(l.compMode));
    final selectorRect =
        tester.getRect(find.byKey(const ValueKey('compModeSelector')));
    expect(
      (labelRect.center.dy - selectorRect.center.dy).abs(),
      lessThan(4),
      reason: '模式标签与选择器应在同一行',
    );
  });

  testWidgets('switching band resets stale GR meter', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1280, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setCompMultiband(true);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effect.comp.advanced')));
    await tester.pumpAndSettle();

    model.grCompBands.value = <double>[8.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    await tester.pump();
    expect(_compPainter(tester).grDb, closeTo(8.0, 0.01));

    await tester.tap(find.byKey(const ValueKey('compBandTab2')));
    await tester.pumpAndSettle();
    expect(_compPainter(tester).grDb, 0.0,
        reason: '新选中段不能继承上一段的 GR 平滑尾巴');
  });

  testWidgets('advanced panel exposes sliders and gates seven-band editor', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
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
    final l = _en(tester);
    expect(find.text(l.compMix), findsOneWidget, reason: 'Mix 应在主控区');
    expect(find.text(l.compScHpf), findsOneWidget, reason: 'Sidechain HPF 应在普通区');
    expect(find.text(l.outputGainGate), findsWidgets,
        reason: '输出补偿在卡末输出门内常驻可见');
    expect(
      find.descendant(of: compCard, matching: find.textContaining('Off Hz')),
      findsNothing,
    );
    expect(
      find.descendant(of: compCard, matching: find.text('0 Hz')),
      findsWidgets,
    );
    await tester.tap(find.byKey(const ValueKey('effect.comp.advanced')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compGranularitySlider')), findsOneWidget);
    expect(
      find.descendant(of: compCard, matching: find.text(l.compAdvanced)),
      findsOneWidget,
      reason: '高级区标题',
    );
    expect(find.byKey(const ValueKey('compGlobalGroup')), findsOneWidget);
    // RV18-APP-19：输出门（自动补偿+输出增益）入 OutputGainFrame 置卡末，
    // 在高级区（含声道路由）之后。
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('compOutputGainFrame'))).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('compChannelRoutingCard'))).dy,
      ),
    );
    final routingCard = find.byKey(const ValueKey('compChannelRoutingCard'));
    final routingTitleY = tester
        .getCenter(
          find.descendant(
            of: routingCard,
            matching: find.text(l.compChannelRoutingCard),
          ).first,
        )
        .dy;
    final routingSelectorY = tester
        .getCenter(
          find.descendant(
            of: routingCard,
            matching: find.byKey(const ValueKey('compChannelModeSelector')),
          ),
        )
        .dy;
    expect((routingTitleY - routingSelectorY).abs(), lessThan(4));
    expect(
      find.descendant(of: compCard, matching: find.text(l.compThreshold)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: compCard, matching: find.text(l.compRatio)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: compCard, matching: find.text(l.compKnee)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: compCard, matching: find.text(l.compAttack)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: compCard, matching: find.text(l.compRelease)),
      findsOneWidget,
    );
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
    expect(tfSlider.format!(0), 'Zero');
    expect(tfSlider.format!(1), 'Transient');
    expect(tfSlider.format!(2), 'Balanced');
    expect(tfSlider.format!(3), 'Fine');
  });

  testWidgets(
    'classic comp ignores legacy band weights (no zero-weight warning)',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      for (var i = 0; i < 7; i++) {
        model.setCompGain(i, 0.0);
      }
      await tester.pumpWidget(_compApp(model));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('compBandsFlatWarningRow')), findsNothing);
      expect(find.byKey(const ValueKey('compBandsRestoreButton')), findsNothing);
      expect(model.compGains, everyElement(0.0),
          reason: '旧会话/预设的 compGains 仍保留兼容，但不再驱动 UI 告警');
    },
  );

  testWidgets('system-FX Android disables unmapped compressor controls', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.systemFxAttached = true;
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    expect(find.text(_en(tester).compSystemFxPartialHint), findsOneWidget);
    expect(
      tester.widget<Slider>(find.byKey(const ValueKey('param.comp.mix'))).onChanged,
      isNull,
    );
    expect(
      tester.widget<Slider>(find.byKey(const ValueKey('param.comp.outgain'))).onChanged,
      isNull,
    );
  });

  testWidgets('numeric input uses display units for attack', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effect.comp.advanced')));
    await tester.pumpAndSettle();
    final attack = find.ancestor(
      of: find.byKey(const ValueKey('param.comp.attack')),
      matching: find.byWidgetPredicate(
        (w) => w is ValueSlider && w.controlId == 'param.comp.attack',
      ),
    );
    await tester.tap(
      find.descendant(of: attack, matching: find.text('140 ms')).first,
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '140',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(_en(tester).fxApply),
      ),
    );
    await tester.pumpAndSettle();
    expect(model.compAttack, closeTo(0.14, 1e-6));
  });

  testWidgets('numeric input uses kHz for band frequency (reciprocal scale)',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setCompMultiband(true);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effect.comp.advanced')));
    await tester.pumpAndSettle();
    final freqSlider = find.byWidgetPredicate(
      (w) => w is ValueSlider && w.editUnit == 'kHz',
    );
    expect(freqSlider, findsOneWidget);
    final l = _en(tester);
    // 默认 95 Hz 读数 → 弹窗初值应为 0.095 kHz（不是 95000）
    await tester.tap(
      find.descendant(of: freqSlider, matching: find.text('95 Hz')),
    );
    await tester.pumpAndSettle();
    final editable = tester.widget<EditableText>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(EditableText),
      ),
    );
    expect(editable.controller.text, '0.095');
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '1.6',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l.fxApply),
      ),
    );
    await tester.pumpAndSettle();
    // 1.6 kHz → 1600 Hz（旧 editScale=1000 会钳成 20 Hz）
    expect(model.compFreqs[0], closeTo(1600.0, 1e-6));
  });

  testWidgets('模式与声道路由分段控件贴卡片内容右缘', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effect.comp.advanced')));
    await tester.pumpAndSettle();

    final cardRect =
        tester.getRect(find.byKey(const ValueKey('effect.card.comp')));
    final contentRight = cardRect.right - AuraSpace.cardPad;
    final modeRect =
        tester.getRect(find.byKey(const ValueKey('compModeSelector')));
    expect((contentRight - modeRect.right).abs(), lessThan(2.5),
        reason: '模式分段必须贴卡片内容右缘');
    final routingRect =
        tester.getRect(find.byKey(const ValueKey('compChannelRoutingCard')));
    final channelRect = tester.getRect(
      find.byKey(const ValueKey('compChannelModeSelector')),
    );
    expect(
      (routingRect.right - AuraSpace.sm - 2 - channelRect.right).abs(),
      lessThan(3),
      reason: '声道路由分段必须贴嵌套路由卡片内容右缘',
    );
  });
  testWidgets('RV22-APP-33 sysFx + 分频模式：分频组整体禁用', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1280, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setCompMultiband(true);
    model.systemFxAttached = true;
    await tester.pumpWidget(_compApp(model));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effect.comp.advanced')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('compBandGroup')), findsOneWidget);
    // 频段页签不可切换
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('compBandTab2')))
          .onSelected,
      isNull,
      reason: 'sysFx 下分频页签必须禁用',
    );
    // solo/mute 不可点
    for (final key in ['comp.band1.solo', 'comp.band1.mute']) {
      expect(
        tester.widget<AuraChoiceChip>(find.byKey(ValueKey(key))).onTap,
        isNull,
        reason: 'sysFx 下 $key 必须禁用',
      );
    }
    // 逐段滑块 + 频率滑块禁用
    for (final id in [
      'param.comp.band1.threshold',
      'param.comp.band1.ratio',
      'param.comp.band1.knee',
      'param.comp.band1.attack',
      'param.comp.band1.release',
      'param.comp.freq1',
    ]) {
      final slider = tester.widget<ParamSlider>(
        find.ancestor(
          of: find.byKey(ValueKey(id)),
          matching: find.byType(ParamSlider),
        ),
      );
      expect(slider.enabled, isFalse, reason: 'sysFx 下 $id 必须禁用');
    }
    // 逐段 enable 开关禁用
    final bandSwitch = tester.widget<ParamSwitch>(
      find.descendant(
        of: find.byKey(const ValueKey('compBandGroup')),
        matching: find.byType(ParamSwitch),
      ),
    );
    expect(bandSwitch.enabled, isFalse, reason: 'sysFx 下逐段开关必须禁用');
  });
  testWidgets('RV22-APP-42：320/360 窄屏 en/ja 频段页签不溢出', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final w in [320.0, 360.0]) {
      for (final locale in [const Locale('en'), const Locale('ja')]) {
        tester.view.physicalSize = Size(w, 3000);
        tester.view.devicePixelRatio = 1.0;
        final model = AppModel(testing: true);
        model.setCompMultiband(true);
        await tester.pumpWidget(_compApp(model, locale: locale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull,
            reason: '宽 $w locale $locale 频段页签行不得溢出');
        for (var b = 1; b <= 7; b++) {
          final rect = tester.getRect(find.byKey(ValueKey('compBandTab$b')));
          expect(rect.right, lessThanOrEqualTo(w + 0.5),
              reason: '页签 $b 不得越出 $w 宽视口（$locale）');
        }
        await tester.pumpWidget(const SizedBox());
        model.dispose();
      }
    }
  });
}

dynamic _compPainter(WidgetTester tester) {
  for (final e in find.byType(CustomPaint).evaluate()) {
    final w = e.widget as CustomPaint;
    final p = w.painter;
    if (p != null && p.runtimeType.toString().contains('CompressorPainter')) {
      return p;
    }
  }
  fail('compressor painter not found');
}
