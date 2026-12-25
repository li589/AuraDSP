/*
 * my_scenario_test.dart — 由录制生成，请勿手改（改动会被下次生成覆盖）。
 *
 * 场景：my_scenario
 * 会话：2026-12-16T19:08:51.066015
 * 采集：2026-12-16T11:09:47+00:00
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
    );
    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 1: 效果（navRail）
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
    // 步骤 2: param.gate.enable（auraSwitch）
    final finder1 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder1, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder1,
      const Rect.fromLTWH(0.936, 0.5003, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder1, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 2 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      true,
      reason: '步骤 2 操作后模型参数 gate.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 3: param.gate.enable（auraSwitch）
    final finder2 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder2, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder2,
      const Rect.fromLTWH(0.9316, 0.5072, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder2, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 3 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      false,
      reason: '步骤 3 操作后模型参数 gate.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 4: L: 100% · R: 100%（advancedSection）
    final finder3 = find.byKey(const ValueKey('input.advanced'));
    expect(finder3, findsOneWidget, reason: '控件未出现：input.advanced');
    expectRelRect(
      tester,
      finder3,
      const Rect.fromLTWH(0.1985, 0.418, 0.7625, 0.0267),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 1038.0,
      reason: 'input.advanced 位置偏离录制位置',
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
    // 步骤 5: param.gate.enable（auraSwitch）
    final finder4 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder4, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder4,
      const Rect.fromLTWH(0.936, 0.6477, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder4, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 5 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      true,
      reason: '步骤 5 操作后模型参数 gate.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 6: param.gate.enable（auraSwitch）
    final finder5 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder5, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder5,
      const Rect.fromLTWH(0.9316, 0.6547, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder5, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 6 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      false,
      reason: '步骤 6 操作后模型参数 gate.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 7: L: 100% · R: 100%（advancedSection）
    final finder6 = find.byKey(const ValueKey('input.advanced'));
    expect(finder6, findsOneWidget, reason: '控件未出现：input.advanced');
    expectRelRect(
      tester,
      finder6,
      const Rect.fromLTWH(0.1985, 0.418, 0.7625, 0.0267),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 1038.0,
      reason: 'input.advanced 位置偏离录制位置',
    );
    await tapControl(tester, finder6, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 7 不应引发布局溢出');

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 8: param.gate.enable（auraSwitch）
    final finder7 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder7, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder7,
      const Rect.fromLTWH(0.936, 0.5003, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder7, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 8 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      true,
      reason: '步骤 8 操作后模型参数 gate.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 9: param.gate.enable（auraSwitch）
    final finder8 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder8, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder8,
      const Rect.fromLTWH(0.9316, 0.5072, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder8, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 9 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      false,
      reason: '步骤 9 操作后模型参数 gate.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 10: effects.category（dropdown）
    final finder9 = find.byKey(const ValueKey('effects.category'));
    expect(finder9, findsOneWidget, reason: '控件未出现：effects.category');
    expectRelRect(
      tester,
      finder9,
      const Rect.fromLTWH(0.853, 0.1124, 0.1234, 0.0371),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 168.0,
      reason: 'effects.category 位置偏离录制位置',
    );
    await tapControl(tester, finder9, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 10 不应引发布局溢出');

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 11: effects.category（dropdown）
    final finder10 = find.byKey(const ValueKey('effects.category'));
    expect(finder10, findsOneWidget, reason: '控件未出现：effects.category');
    expectRelRect(
      tester,
      finder10,
      const Rect.fromLTWH(0.853, 0.1124, 0.1234, 0.0371),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 168.0,
      reason: 'effects.category 位置偏离录制位置',
    );
    await tapControl(tester, finder10, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 11 不应引发布局溢出');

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
      const Rect.fromLTWH(0.936, 0.5003, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder11, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 12 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      true,
      reason: '步骤 12 操作后模型参数 gate.enable 未变为录制值',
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
      const Rect.fromLTWH(0.9316, 0.5072, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder12, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 13 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      false,
      reason: '步骤 13 操作后模型参数 gate.enable 未变为录制值',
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
    // 步骤 15: param.gate.enable（auraSwitch）
    final finder14 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder14, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder14,
      const Rect.fromLTWH(0.936, 0.6477, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder14, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 15 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      true,
      reason: '步骤 15 操作后模型参数 gate.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 16: param.gate.enable（auraSwitch）
    final finder15 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder15, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder15,
      const Rect.fromLTWH(0.9316, 0.6547, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder15, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 16 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      false,
      reason: '步骤 16 操作后模型参数 gate.enable 未变为录制值',
    );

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

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 18: param.gate.enable（auraSwitch）
    final finder17 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder17, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder17,
      const Rect.fromLTWH(0.936, 0.5003, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder17, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 18 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      true,
      reason: '步骤 18 操作后模型参数 gate.enable 未变为录制值',
    );

    await ensureAuraTestPage(
      tester,
      model,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 19: param.gate.enable（auraSwitch）
    final finder18 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder18, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder18,
      const Rect.fromLTWH(0.9316, 0.5072, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      expectedWidthPx: 40.0,
      reason: 'param.gate.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder18, anchor: Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '步骤 19 不应引发布局溢出');
    expectParamValue(
      model,
      'gate.enable',
      false,
      reason: '步骤 19 操作后模型参数 gate.enable 未变为录制值',
    );
  });
}
