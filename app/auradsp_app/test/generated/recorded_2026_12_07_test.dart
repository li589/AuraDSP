/*
 * recorded_2026_12_07_test.dart — 由录制生成，请勿手改（改动会被下次生成覆盖）。
 *
 * 场景：recorded_2026_12_07
 * 会话：2026-12-07T22:30:01.659468
 * 采集：2026-12-07T14:45:23+00:00
 *
 * 断言口径：先按 ValueKey 确认控件存在（语义），再按相对视口坐标确认它在哪
 * （布局）。相对坐标跨分辨率有效；文案改动不会让本用例失败。
 */
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// 生成器要求被测控件带 ValueKey，命名约定见
// docs/20-执行/UI交互录制与坐标化UI测试体系-设计-2026-12-07.md §6.4
import '../_ui_probe.dart';

void main() {
  testWidgets('recorded_2026_12_07 / 1361x863 / step1', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 1: gate.enable（switch）
    final finder0 = find.byKey(const ValueKey('param.gate.enable'));
    expect(finder0, findsOneWidget, reason: '控件未出现：param.gate.enable');
    expectRelRect(
      tester,
      finder0,
      const Rect.fromLTWH(0.9316, 0.5049, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'gate.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 4 次，合并为一次操作。
    await tapControl(tester, finder0, anchor: Offset(0.5, 0.5));
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });

  testWidgets('recorded_2026_12_07 / 1361x863 / step2', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 2: 阈值（slider）
    final finder1 = find.byKey(const ValueKey('param.gate.threshold'));
    expect(finder1, findsOneWidget, reason: '控件未出现：param.gate.threshold');
    expectRelRect(
      tester,
      finder1,
      const Rect.fromLTWH(0.1427, 0.5698, 0.7272, 0.0417),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'gate.threshold 位置偏离录制位置',
    );
    // 录制为一次拖动（88 个采样帧），回放拖到同一终点。
    await dragControl(
      tester,
      finder1,
      anchor: Offset(0.5, 0.5),
      valueFrom: -59.79395604395604,
      valueTo: -30.39835164835162,
    );
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });

  testWidgets('recorded_2026_12_07 / 1361x863 / step3', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: null,
    );
    // 步骤 3: 增益分频（slider）
    final finder2 = find.byKey(const ValueKey('param.shelf.freq'));
    expect(finder2, findsOneWidget, reason: '控件未出现：param.shelf.freq');
    expectRelRect(
      tester,
      finder2,
      const Rect.fromLTWH(0.1427, 0.5526, 0.7625, 0.0417),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'shelf.freq 位置偏离录制位置',
    );
    // 录制为一次拖动（48 个采样帧），回放拖到同一终点。
    await dragControl(
      tester,
      finder2,
      anchor: Offset(0.5, 0.5),
      valueFrom: 98.06701030927837,
      valueTo: 213.42783505154628,
    );
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });

  testWidgets('recorded_2026_12_07 / 1361x863 / step4', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'front',
    );
    // 步骤 4: filter.enable（switch）
    final finder3 = find.byKey(const ValueKey('param.filter.enable'));
    expect(finder3, findsOneWidget, reason: '控件未出现：param.filter.enable');
    expectRelRect(
      tester,
      finder3,
      const Rect.fromLTWH(0.8758, 0.3486, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'filter.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 4 次，合并为一次操作。
    await tapControl(tester, finder3, anchor: Offset(0.5, 0.5));
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });

  testWidgets('recorded_2026_12_07 / 1361x863 / step5', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'core',
    );
    // 步骤 5: comp.enable（switch）
    final finder4 = find.byKey(const ValueKey('param.comp.enable'));
    expect(finder4, findsOneWidget, reason: '控件未出现：param.comp.enable');
    expectRelRect(
      tester,
      finder4,
      const Rect.fromLTWH(0.8758, 0.2202, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'comp.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 2 次，合并为一次操作。
    await tapControl(tester, finder4, anchor: Offset(0.5, 0.5));
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });

  testWidgets('recorded_2026_12_07 / 1361x863 / step6', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'stereo_only',
    );
    // 步骤 6: stereo.enable（switch）
    final finder5 = find.byKey(const ValueKey('param.stereo.enable'));
    expect(finder5, findsOneWidget, reason: '控件未出现：param.stereo.enable');
    expectRelRect(
      tester,
      finder5,
      const Rect.fromLTWH(0.8802, 0.2133, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'stereo.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder5, anchor: Offset(0.5, 0.5));
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });

  testWidgets('recorded_2026_12_07 / 1361x863 / step7', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'stereo_only',
    );
    // 步骤 7: 立体声扩展（slider）
    final finder6 = find.byKey(const ValueKey('param.stereo.mix'));
    expect(finder6, findsOneWidget, reason: '控件未出现：param.stereo.mix');
    expectRelRect(
      tester,
      finder6,
      const Rect.fromLTWH(0.1427, 0.2852, 0.7625, 0.0417),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'stereo.mix 位置偏离录制位置',
    );
    // 录制为一次拖动（64 个采样帧），回放拖到同一终点。
    await dragControl(
      tester,
      finder6,
      anchor: Offset(0.5, 0.5),
      valueFrom: 0.5066580756013747,
      valueTo: 0.5212628865979381,
    );
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });

  testWidgets('recorded_2026_12_07 / 1361x863 / step8', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'stereo_only',
    );
    // 步骤 8: stereo.enable（switch）
    final finder7 = find.byKey(const ValueKey('param.stereo.enable'));
    expect(finder7, findsOneWidget, reason: '控件未出现：param.stereo.enable');
    expectRelRect(
      tester,
      finder7,
      const Rect.fromLTWH(0.8758, 0.2202, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'stereo.enable 位置偏离录制位置',
    );
    await tapControl(tester, finder7, anchor: Offset(0.5, 0.5));
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });

  testWidgets('recorded_2026_12_07 / 1361x863 / step9', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'spatial',
    );
    // 步骤 9: spatial.enable（switch）
    final finder8 = find.byKey(const ValueKey('param.spatial.enable'));
    expect(finder8, findsOneWidget, reason: '控件未出现：param.spatial.enable');
    expectRelRect(
      tester,
      finder8,
      const Rect.fromLTWH(0.8802, 0.2133, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'spatial.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 2 次，合并为一次操作。
    await tapControl(tester, finder8, anchor: Offset(0.5, 0.5));
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });

  testWidgets('recorded_2026_12_07 / 1361x863 / step10', (tester) async {
    await pumpAuraApp(
      tester,
      size: const Size(1361, 863),
      dpr: 1.5,
      page: AuraTestPage.effects,
      effectsCategory: 'late',
    );
    // 步骤 10: exciter.enable（switch）
    final finder9 = find.byKey(const ValueKey('param.exciter.enable'));
    expect(finder9, findsOneWidget, reason: '控件未出现：param.exciter.enable');
    expectRelRect(
      tester,
      finder9,
      const Rect.fromLTWH(0.8802, 0.2133, 0.0294, 0.0464),
      tolerance: 0.02,
      toleranceKind: 'rel',
      reason: 'exciter.enable 位置偏离录制位置',
    );
    // 录制里该控件连续点击 2 次，合并为一次操作。
    await tapControl(tester, finder9, anchor: Offset(0.5, 0.5));
    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  });
}
