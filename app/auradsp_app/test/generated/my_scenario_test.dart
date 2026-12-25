/*
 * my_scenario_test.dart — 由录制生成，请勿手改（改动会被下次生成覆盖）。
 *
 * 场景：my_scenario
 * 会话：2026-12-25T13:18:57.539728
 * 采集：2026-12-25T05:21:17+00:00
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
  testWidgets('my_scenario / 1361x863', (tester) async {
    final model = await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
      locale: 'en',
      targetPlatform: TargetPlatform.windows,
    );
    setParamValue(model, 'filter.enable', false);
    setParamValue(model, 'deesser.enable', true);
    setParamValue(model, 'gate.enable', false);
    await tester.pumpAndSettle();
    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 1: Effects（navRail）
    final finder0 = find.byKey(const ValueKey('shell.railNav.effects'));
    expect(finder0, findsOneWidget, reason: '控件未出现：shell.railNav.effects');
    expectRelRect(
      tester,
      finder0,
      const Rect.fromLTWH(0.0118, 0.1484, 0.1352, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 184.0,
      reason: 'shell.railNav.effects 位置偏离录制位置',
    );
    await tapControl(tester, finder0, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 1 不应引发布局溢出');

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 2: param.filter.enable（auraSwitch）
    final finder1 = find.byKey(const ValueKey('param.filter.enable'));
    expect(finder1, findsOneWidget, reason: '控件未出现：param.filter.enable');
    expectRelRect(
      tester,
      finder1,
      const Rect.fromLTWH(0.936, 0.5003, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.filter.enable 位置偏离录制位置',
    );
    final before1 = readParamValue(model, 'filter.enable');
    await tapControl(tester, finder1, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 2 不应引发布局溢出');
    expectParamChanged(
      model,
      'filter.enable',
      before1,
      reason: '步骤 2 操作后模型参数 filter.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 3: param.filter.enable（auraSwitch）
    final finder2 = find.byKey(const ValueKey('param.filter.enable'));
    expect(finder2, findsOneWidget, reason: '控件未出现：param.filter.enable');
    expectRelRect(
      tester,
      finder2,
      const Rect.fromLTWH(0.9316, 0.5072, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.filter.enable 位置偏离录制位置',
    );
    final before2 = readParamValue(model, 'filter.enable');
    await tapControl(tester, finder2, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 3 不应引发布局溢出');
    expectParamChanged(
      model,
      'filter.enable',
      before2,
      reason: '步骤 3 操作后模型参数 filter.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 4: param.filter.enable（auraSwitch）
    final finder3 = find.byKey(const ValueKey('param.filter.enable'));
    expect(finder3, findsOneWidget, reason: '控件未出现：param.filter.enable');
    expectRelRect(
      tester,
      finder3,
      const Rect.fromLTWH(0.936, 0.5003, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.filter.enable 位置偏离录制位置',
    );
    final before3 = readParamValue(model, 'filter.enable');
    await tapControl(tester, finder3, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 4 不应引发布局溢出');
    expectParamChanged(
      model,
      'filter.enable',
      before3,
      reason: '步骤 4 操作后模型参数 filter.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 5: param.filter.enable（auraSwitch）
    final finder4 = find.byKey(const ValueKey('param.filter.enable'));
    expect(finder4, findsOneWidget, reason: '控件未出现：param.filter.enable');
    expectRelRect(
      tester,
      finder4,
      const Rect.fromLTWH(0.9316, 0.5072, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.filter.enable 位置偏离录制位置',
    );
    final before4 = readParamValue(model, 'filter.enable');
    await tapControl(tester, finder4, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 5 不应引发布局溢出');
    expectParamChanged(
      model,
      'filter.enable',
      before4,
      reason: '步骤 5 操作后模型参数 filter.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 6: param.deesser.enable（auraSwitch）
    final finder5 = find.byKey(const ValueKey('param.deesser.enable'));
    expect(finder5, findsOneWidget, reason: '控件未出现：param.deesser.enable');
    expectRelRect(
      tester,
      finder5,
      const Rect.fromLTWH(0.9316, 0.6023, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.deesser.enable 位置偏离录制位置',
    );
    final before5 = readParamValue(model, 'deesser.enable');
    await tapControl(tester, finder5, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 6 不应引发布局溢出');
    expectParamChanged(
      model,
      'deesser.enable',
      before5,
      reason: '步骤 6 操作后模型参数 deesser.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 7: param.deesser.enable（auraSwitch）
    final finder6 = find.byKey(const ValueKey('param.deesser.enable'));
    expect(finder6, findsOneWidget, reason: '控件未出现：param.deesser.enable');
    expectRelRect(
      tester,
      finder6,
      const Rect.fromLTWH(0.936, 0.5953, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.deesser.enable 位置偏离录制位置',
    );
    final before6 = readParamValue(model, 'deesser.enable');
    await tapControl(tester, finder6, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 7 不应引发布局溢出');
    expectParamChanged(
      model,
      'deesser.enable',
      before6,
      reason: '步骤 7 操作后模型参数 deesser.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 8: param.deesser.enable（auraSwitch）
    final finder7 = find.byKey(const ValueKey('param.deesser.enable'));
    expect(finder7, findsOneWidget, reason: '控件未出现：param.deesser.enable');
    expectRelRect(
      tester,
      finder7,
      const Rect.fromLTWH(0.9316, 0.6023, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.deesser.enable 位置偏离录制位置',
    );
    final before7 = readParamValue(model, 'deesser.enable');
    await tapControl(tester, finder7, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 8 不应引发布局溢出');
    expectParamChanged(
      model,
      'deesser.enable',
      before7,
      reason: '步骤 8 操作后模型参数 deesser.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 9: param.deesser.enable（auraSwitch）
    final finder8 = find.byKey(const ValueKey('param.deesser.enable'));
    expect(finder8, findsOneWidget, reason: '控件未出现：param.deesser.enable');
    expectRelRect(
      tester,
      finder8,
      const Rect.fromLTWH(0.936, 0.5953, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.deesser.enable 位置偏离录制位置',
    );
    final before8 = readParamValue(model, 'deesser.enable');
    await tapControl(tester, finder8, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 9 不应引发布局溢出');
    expectParamChanged(
      model,
      'deesser.enable',
      before8,
      reason: '步骤 9 操作后模型参数 deesser.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 10: param.gate.enable（auraSwitch）
    final finder9 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder9, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder9,
      const Rect.fromLTWH(0.936, 0.9628, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    final before9 = readParamValue(model, 'gate.enable');
    await tapControl(tester, finder9, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 10 不应引发布局溢出');
    expectParamChanged(
      model,
      'gate.enable',
      before9,
      reason: '步骤 10 操作后模型参数 gate.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 11: param.gate.enable（auraSwitch）
    final finder10 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder10, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder10,
      const Rect.fromLTWH(0.9316, 0.9697, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    final before10 = readParamValue(model, 'gate.enable');
    await tapControl(tester, finder10, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 11 不应引发布局溢出');
    expectParamChanged(
      model,
      'gate.enable',
      before10,
      reason: '步骤 11 操作后模型参数 gate.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 12: param.gate.enable（auraSwitch）
    final finder11 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder11, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder11,
      const Rect.fromLTWH(0.936, 0.9628, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    final before11 = readParamValue(model, 'gate.enable');
    await tapControl(tester, finder11, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 12 不应引发布局溢出');
    expectParamChanged(
      model,
      'gate.enable',
      before11,
      reason: '步骤 12 操作后模型参数 gate.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 13: param.gate.enable（auraSwitch）
    final finder12 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder12, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder12,
      const Rect.fromLTWH(0.9316, 0.9697, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    final before12 = readParamValue(model, 'gate.enable');
    await tapControl(tester, finder12, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 13 不应引发布局溢出');
    expectParamChanged(
      model,
      'gate.enable',
      before12,
      reason: '步骤 13 操作后模型参数 gate.enable 未发生变化',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 14: L: 100% · R: 100%（advancedSection）
    final finder13 = find.byKey(const ValueKey('input.advanced'));
    expect(finder13, findsOneWidget, reason: '控件未出现：input.advanced');
    expectRelRect(
      tester,
      finder13,
      const Rect.fromLTWH(0.1985, 0.418, 0.7625, 0.0267),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 1038.0,
      reason: 'input.advanced 位置偏离录制位置',
    );
    await tapControl(tester, finder13, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 14 不应引发布局溢出');

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 15: L: 100% · R: 100%（advancedSection）
    final finder14 = find.byKey(const ValueKey('input.advanced'));
    expect(finder14, findsOneWidget, reason: '控件未出现：input.advanced');
    expectRelRect(
      tester,
      finder14,
      const Rect.fromLTWH(0.1985, 0.418, 0.7625, 0.0267),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 1038.0,
      reason: 'input.advanced 位置偏离录制位置',
    );
    await tapControl(tester, finder14, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 15 不应引发布局溢出');

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 16: L: 100% · R: 100%（advancedSection）
    final finder15 = find.byKey(const ValueKey('input.advanced'));
    expect(finder15, findsOneWidget, reason: '控件未出现：input.advanced');
    expectRelRect(
      tester,
      finder15,
      const Rect.fromLTWH(0.1985, 0.418, 0.7625, 0.0267),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 1038.0,
      reason: 'input.advanced 位置偏离录制位置',
    );
    await tapControl(tester, finder15, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 16 不应引发布局溢出');

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 17: L: 100% · R: 100%（advancedSection）
    final finder16 = find.byKey(const ValueKey('input.advanced'));
    expect(finder16, findsOneWidget, reason: '控件未出现：input.advanced');
    expectRelRect(
      tester,
      finder16,
      const Rect.fromLTWH(0.1985, 0.418, 0.7625, 0.0267),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 1038.0,
      reason: 'input.advanced 位置偏离录制位置',
    );
    await tapControl(tester, finder16, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 17 不应引发布局溢出');
  });
}
