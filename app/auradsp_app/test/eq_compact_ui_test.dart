// eq_compact_ui_test.dart — 窄屏均衡器：纯展示频谱 + 弹窗编辑语义
//
// 用户 2026-12-06 裁定：窄屏卡片只留纯展示频谱，点击打开完整编辑
// 弹窗；弹窗内实时预览，完成保留，取消/点外部回滚。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/ui_helpers.dart';
import 'package:auradsp_app/features/interactive_eq.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel m) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: InteractiveSpectrumEQPanel(model: m),
    ),
  ),
);

void main() {
  testWidgets('窄屏：纯展示频谱点击开弹窗，取消回滚、完成保留', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dir = Directory.systemTemp.createTempSync('auradsp_eq_ui_test');
    ConfigManager.baseDirOverride = dir.path;
    final m = AppModel(testing: true);
    addTearDown(() {
      m.dispose();
      ConfigManager.baseDirOverride = null;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    m.visiblePage.value = AppPage.effects;
    m.setEqBandGain(0, 3.0);
    m.setEqBandQ(0, 2.0);

    await tester.pumpWidget(_app(m));
    await tester.pumpAndSettle();

    // 窄屏控制项与纯展示频谱
    expect(find.text('Tap spectrum to edit'), findsOneWidget);
    expect(find.byKey(const Key('eq-spectrum-display')), findsOneWidget);
    expect(find.text('Preset'), findsOneWidget);

    // 窄屏卡片不再自带复位/旁路按钮（移入弹窗动作栏）
    expect(find.byKey(const ValueKey('eq.flat')), findsNothing);
    expect(find.byKey(const ValueKey('eq.bypass')), findsNothing);

    // 打开弹窗：增益滑块 + Q 滑块；动作栏含复位/旁路 + 取消/完成；
    // 图形左右下角各一枚频段切换箭头。
    await tester.tap(find.byKey(const Key('eq-spectrum-display')));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNWidgets(2));
    expect(find.text('Done'), findsOneWidget);
    expect(find.byKey(const ValueKey('eq.flat')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq.bypass')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq.prevBand')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq.nextBand')), findsOneWidget);

    // 实时预览后取消：增益/Q/预设应回滚
    m.setEqBandGain(0, -9.0);
    m.setEqBandQ(0, 6.0);
    m.applyEqPreset('rock');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(m.eqGains[0], closeTo(3.0, 1e-9));
    expect(m.eqQs[0], closeTo(2.0, 1e-9));
    expect(m.eqPresetName, isNot('rock'));

    // 再次打开，修改后完成：保留修改
    await tester.tap(find.byKey(const Key('eq-spectrum-display')));
    await tester.pumpAndSettle();
    m.setEqBandGain(0, -6.0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(m.eqGains[0], closeTo(-6.0, 1e-9));
  });

  testWidgets('RV22-APP-35 触屏弹窗底部按钮命中高 44、chips 不缩放', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('auradsp_eq_touch_test');
    ConfigManager.baseDirOverride = dir.path;
    final m = AppModel(testing: true);
    addTearDown(() {
      m.dispose();
      ConfigManager.baseDirOverride = null;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    m.visiblePage.value = AppPage.effects;
    await tester.pumpWidget(_app(m));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('eq-spectrum-display')));
    await tester.pumpAndSettle();

    // 400 宽 = mobile = 触屏口径：A-08 后窄屏行内控件命中高下限 36。
    for (final label in ['Cancel', 'Done']) {
      final size = tester.getSize(find.widgetWithText(
        label == 'Cancel' ? TextButton : ElevatedButton,
        label,
      ));
      expect(size.height, greaterThanOrEqualTo(AuraTouchTargets.narrowMin),
          reason: '$label 触屏命中高不足: $size');
    }
    // flat/bypass chips 改 Wrap 换行，不得再被 FittedBox 缩放。
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('eq.flat')),
        matching: find.byType(FittedBox),
      ),
      findsNothing,
      reason: 'chips 不得用 FittedBox 缩小命中区',
    );
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('eq.flat')),
        matching: find.byType(Wrap),
      ),
      findsWidgets,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('eq.flat'))).height,
      greaterThanOrEqualTo(AuraTouchTargets.narrowMin),
    );
  });

  testWidgets('RV22-APP-36 矮屏 640x320 + 大字号弹窗不溢出', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final dir = Directory.systemTemp.createTempSync('auradsp_eq_short_test');
    ConfigManager.baseDirOverride = dir.path;
    final m = AppModel(testing: true);
    addTearDown(() {
      m.dispose();
      ConfigManager.baseDirOverride = null;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    m.visiblePage.value = AppPage.effects;
    await tester.pumpWidget(_app(m));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('eq-spectrum-display')));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);

    // 横屏矮窗：弹窗高度下限必须随屏高收敛，不得 RenderFlex 溢出。
    tester.view.physicalSize = const Size(640, 320);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull,
        reason: '640x320 + textScale 1.3 下弹窗不得溢出');
    // 完成按钮可达（必要时滚动内容区）。
    await tester.ensureVisible(find.text('Done'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsNothing);
  });
}
