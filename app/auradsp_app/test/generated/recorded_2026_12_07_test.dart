/*
 * recorded_2026_12_07_test.dart — 由录制生成，请勿手改（改动会被下次生成覆盖）。
 *
 * 场景：recorded_2026_12_07
 * 会话：2026-12-28T19:10:44.814177
 * 采集：2026-12-28T11:11:37+00:00
 *
 * 断言口径：先按 ValueKey 确认控件存在（语义），再按相对视口坐标确认它在哪
 * （布局）。相对坐标跨分辨率有效；文案改动不会让本用例失败。
 */
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// 生成器要求被测控件带 ValueKey，命名约定见
// docs/20-执行/UI交互录制与坐标化UI测试体系-设计-2026-12-07.md §6.4
import '../_ui_probe.dart';

void main() {
  testWidgets('recorded_2026_12_07 / 1361x863', (tester) async {
    final model = await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
      locale: 'zh',
      targetPlatform: TargetPlatform.windows,
    );
    setParamValue(model, 'gate.enable', true);
    setParamValue(model, 'filter.enable', false);
    setParamValue(model, 'comp.enable', false);
    setParamValue(model, 'stereo.enable', false);
    setParamValue(model, 'spatial.enable', false);
    setParamValue(model, 'exciter.enable', false);
    await tester.pumpAndSettle();
    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 1: param.gate.enable（auraSwitch）
    final finder0 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder0, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder0,
      const Rect.fromLTWH(0.9317, 0.6971, 0.0294, 0.0463),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 4 次，逐次回放。
    for (var i0 = 0; i0 < 4; i0++) {
      final before0 = readParamValue(model, 'gate.enable');
      await tapControl(tester, finder0, anchor: Offset(0.5, 0.5));
      await tester.pumpAndSettle();
      expectParamChanged(
        model,
        'gate.enable',
        before0,
        reason: '步骤 1 操作后模型参数 gate.enable 未发生变化',
      );
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 1 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      true,
      reason: '步骤 1 操作后模型参数 gate.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 2: 阈值（slider）
    final finder1 = find.byKey(const ValueKey('param.gate.threshold'));
    expect(finder1, findsOneWidget, reason: '控件未出现：param.gate.threshold');
    expectRelRect(
      tester,
      finder1,
      const Rect.fromLTWH(0.3012, 0.7643, 0.5305, 0.051),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 722.0,
      reason: 'param.gate.threshold 位置偏离录制位置',
    );
    // 录制为一次拖动（12 个采样帧），回放拖到同一终点。
    setParamValue(model, 'gate.threshold', -57.0);
    await tester.pumpAndSettle();
    await dragControl(
      tester,
      finder1,
      anchor: Offset(0.5, 0.5),
      valueFrom: -57.0,
      valueTo: -30.5,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 2 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.threshold',
      -30.5,
      reason: '步骤 2 操作后模型参数 gate.threshold 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 3: 滚动 'page.scroll.effects' → 320.6px
    await applyPageScroll(tester, 320.6);
    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 4: bass_shaping.enable（auraSwitch）
    final finder3 = find.byKey(const ValueKey('bass_shaping.enable'));
    expect(finder3, findsOneWidget, reason: '控件未出现：bass_shaping.enable');
    expectRelRect(
      tester,
      finder3,
      const Rect.fromLTWH(0.9361, 0.8667, 0.0294, 0.0463),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'bass_shaping.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder3, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 4 不应引发布局溢出');

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 5: 滚动 'page.scroll.effects' → 737.6px
    await applyPageScroll(tester, 737.6);
    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 6: 增益分频（slider）
    final finder5 = find.byKey(const ValueKey('param.shelf.freq'));
    expect(finder5, findsOneWidget, reason: '控件未出现：param.shelf.freq');
    expectRelRect(
      tester,
      finder5,
      const Rect.fromLTWH(0.3012, 0.5133, 0.5838, 0.051),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 794.5,
      reason: 'param.shelf.freq 位置偏离录制位置',
    );
    // 录制为一次拖动（12 个采样帧），回放拖到同一终点。
    setParamValue(model, 'shelf.freq', 107.0);
    await tester.pumpAndSettle();
    await dragControl(
      tester,
      finder5,
      anchor: Offset(0.5001, 0.5),
      valueFrom: 107.0,
      valueTo: 213.0,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 6 不应引发布局溢出');
    expectParamValue(
      model,
      'shelf.freq',
      213.0,
      reason: '步骤 6 操作后模型参数 shelf.freq 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 7: 滚动 'page.scroll.effects' → 0.0px
    await applyPageScroll(tester, 0.0);
    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 8: param.filter.enable（auraSwitch）
    final finder7 = find.byKey(const ValueKey('param.filter.enable'));
    expect(finder7, findsOneWidget, reason: '控件未出现：param.filter.enable');
    expectRelRect(
      tester,
      finder7,
      const Rect.fromLTWH(0.9361, 0.5001, 0.0294, 0.0463),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.filter.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 4 次，逐次回放。
    for (var i7 = 0; i7 < 4; i7++) {
      final before7 = readParamValue(model, 'filter.enable');
      await tapControl(tester, finder7, anchor: Offset(0.5, 0.5));
      await tester.pumpAndSettle();
      expectParamChanged(
        model,
        'filter.enable',
        before7,
        reason: '步骤 8 操作后模型参数 filter.enable 未发生变化',
      );
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 8 不应引发布局溢出');
    expectParamValue(
      model,
      'filter.enable',
      false,
      reason: '步骤 8 操作后模型参数 filter.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'core',
    );
    // 步骤 9: param.comp.enable（auraSwitch）
    final finder8 = find.byKey(const ValueKey('param.comp.enable'));
    expect(finder8, findsOneWidget, reason: '控件未出现：param.comp.enable');
    expectRelRect(
      tester,
      finder8,
      const Rect.fromLTWH(0.9361, 0.2132, 0.0294, 0.0463),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.comp.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 2 次，逐次回放。
    for (var i8 = 0; i8 < 2; i8++) {
      final before8 = readParamValue(model, 'comp.enable');
      await tapControl(tester, finder8, anchor: Offset(0.5, 0.5));
      await tester.pumpAndSettle();
      expectParamChanged(
        model,
        'comp.enable',
        before8,
        reason: '步骤 9 操作后模型参数 comp.enable 未发生变化',
      );
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 9 不应引发布局溢出');
    expectParamValue(
      model,
      'comp.enable',
      false,
      reason: '步骤 9 操作后模型参数 comp.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'stereo_only',
    );
    // 步骤 10: param.stereo.enable（auraSwitch）
    final finder9 = find.byKey(const ValueKey('param.stereo.enable'));
    expect(finder9, findsOneWidget, reason: '控件未出现：param.stereo.enable');
    expectRelRect(
      tester,
      finder9,
      const Rect.fromLTWH(0.9361, 0.2132, 0.0294, 0.0463),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.stereo.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder9, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 10 不应引发布局溢出');
    expectParamValue(
      model,
      'stereo.enable',
      true,
      reason: '步骤 10 操作后模型参数 stereo.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'stereo_only',
    );
    // 步骤 11: 立体声扩展（slider）
    final finder10 = find.byKey(const ValueKey('param.stereo.mix'));
    expect(finder10, findsOneWidget, reason: '控件未出现：param.stereo.mix');
    expectRelRect(
      tester,
      finder10,
      const Rect.fromLTWH(0.3012, 0.2874, 0.5937, 0.051),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 808.0,
      reason: 'param.stereo.mix 位置偏离录制位置',
    );
    // 录制为一次拖动（2 个采样帧），回放拖到同一终点。
    setParamValue(model, 'stereo.mix', 0.51);
    await tester.pumpAndSettle();
    await dragControl(
      tester,
      finder10,
      anchor: Offset(0.5, 0.5),
      valueFrom: 0.51,
      valueTo: 0.52,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 11 不应引发布局溢出');
    expectParamValue(
      model,
      'stereo.mix',
      0.52,
      reason: '步骤 11 操作后模型参数 stereo.mix 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'stereo_only',
    );
    // 步骤 12: param.stereo.enable（auraSwitch）
    final finder11 = find.byKey(const ValueKey('param.stereo.enable'));
    expect(finder11, findsOneWidget, reason: '控件未出现：param.stereo.enable');
    expectRelRect(
      tester,
      finder11,
      const Rect.fromLTWH(0.9317, 0.2202, 0.0294, 0.0463),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.stereo.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder11, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 12 不应引发布局溢出');
    expectParamValue(
      model,
      'stereo.enable',
      false,
      reason: '步骤 12 操作后模型参数 stereo.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'spatial',
    );
    // 步骤 13: param.spatial.enable（auraSwitch）
    final finder12 = find.byKey(const ValueKey('param.spatial.enable'));
    expect(finder12, findsOneWidget, reason: '控件未出现：param.spatial.enable');
    expectRelRect(
      tester,
      finder12,
      const Rect.fromLTWH(0.9361, 0.2132, 0.0294, 0.0463),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.spatial.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 2 次，逐次回放。
    for (var i12 = 0; i12 < 2; i12++) {
      final before12 = readParamValue(model, 'spatial.enable');
      await tapControl(tester, finder12, anchor: Offset(0.5, 0.5));
      await tester.pumpAndSettle();
      expectParamChanged(
        model,
        'spatial.enable',
        before12,
        reason: '步骤 13 操作后模型参数 spatial.enable 未发生变化',
      );
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 13 不应引发布局溢出');
    expectParamValue(
      model,
      'spatial.enable',
      false,
      reason: '步骤 13 操作后模型参数 spatial.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'late',
    );
    // 步骤 14: param.exciter.enable（auraSwitch）
    final finder13 = find.byKey(const ValueKey('param.exciter.enable'));
    expect(finder13, findsOneWidget, reason: '控件未出现：param.exciter.enable');
    expectRelRect(
      tester,
      finder13,
      const Rect.fromLTWH(0.9361, 0.2132, 0.0294, 0.0463),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.exciter.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 2 次，逐次回放。
    for (var i13 = 0; i13 < 2; i13++) {
      final before13 = readParamValue(model, 'exciter.enable');
      await tapControl(tester, finder13, anchor: Offset(0.5, 0.5));
      await tester.pumpAndSettle();
      expectParamChanged(
        model,
        'exciter.enable',
        before13,
        reason: '步骤 14 操作后模型参数 exciter.enable 未发生变化',
      );
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 14 不应引发布局溢出');
    expectParamValue(
      model,
      'exciter.enable',
      false,
      reason: '步骤 14 操作后模型参数 exciter.enable 未变为录制值',
    );
  });
}
