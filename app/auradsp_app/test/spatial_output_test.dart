// spatial_output_test.dart — 空间输出目标（spatial.output）契约
//
// BUG-S01/S12（2026-12-17 空间升级）：输出目标决定 binaural 是否生效。
// 本测试钉住三件事：
//  1. ParamSpec/默认值/范围与引擎参数表一致（0=auto、1=耳机、2=扬声器）；
//  2. 扬声器目标下 spatialBinauralActive 必须为 false（物理多声道不被折叠）；
//  3. 耳机目标 + 工作声道 ≥ 4 时才激活双耳；开关关闭或声道不足时 false。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/ui_helpers.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(AppModel model) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: EffectsPage(model: model)),
    );

// 3D 环绕模式下声场图带持续动画，pumpAndSettle 永不收敛；用固定时长
// 推进帧代替（与 spatial_stage_ui_test 的用法同源）。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Directory? tempDir;
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('spatial_output_');
    ConfigManager.baseDirOverride = tempDir!.path;
  });
  tearDown(() {
    ConfigManager.baseDirOverride = null;
    try {
      tempDir?.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('spatial.output ParamSpec 默认与范围', () {
    final spec = ParamRegistry.spatialOutput;
    expect(spec.id, 'spatial.output');
    expect(spec.section, 'spatial');
    expect(spec.defaultValue, 0);
    expect(spec.min, 0);
    expect(spec.max, 2);
  });

  test('输出目标/声道/开关共同决定 spatialBinauralActive', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setChannelsCountMode(1);
    model.setChannelsCount(6);
    model.setSpatialEnabled(true);
    model.setSpatialBinaural(true);

    // auto（0）：旧行为，允许双耳
    model.setSpatialOutput(0);
    expect(model.spatialBinauralActive, isTrue);

    // 音箱目标：即使 binaural 开关为开也不激活
    model.setSpatialOutput(2);
    expect(model.spatialBinauralActive, isFalse);

    // 耳机目标：6ch 激活
    model.setSpatialOutput(1);
    expect(model.spatialBinauralActive, isTrue);

    // 2ch：无多声道可虚拟化
    model.setChannelsCount(2);
    expect(model.spatialBinauralActive, isFalse);

    // 总开关关闭：不激活
    model.setChannelsCount(6);
    model.setSpatialEnabled(false);
    expect(model.spatialBinauralActive, isFalse);
  });

  test('setSpatialOutput 钳制 0..2', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setSpatialOutput(9);
    expect(model.spatialOutput, 2);
    model.setSpatialOutput(-9);
    expect(model.spatialOutput, 0);
  });

  test('未运行跟踪器时 recenterHeadTracking 清零三轴', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setSpatialHeadAzim(45.0);
    model.setSpatialHeadPitch(20.0);
    model.setSpatialHeadRoll(-15.0);
    model.recenterHeadTracking();
    expect(model.spatialHeadAzim, 0.0);
    expect(model.spatialHeadPitch, 0.0);
    expect(model.spatialHeadRoll, 0.0);
  });

  test('setChannelsLayout(1) 强制 8ch+离散；降宽自动回落 legacy', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setChannelsCountMode(1);
    model.setChannelsCount(8);
    model.setChannelsLayout(1);
    expect(model.channelsLayout, 1);
    expect(model.channelsCount, 8);
    expect(model.channelsMode, 1);
    model.setChannelsLayout(0);
    expect(model.channelsLayout, 0);
    model.setChannelsLayout(1);
    model.setManualChannelsCount(6);
    expect(model.channelsLayout, 0,
        reason: '5.1.2 只存在于 8ch，降到 6ch 时布局必须回落');
  });

  test('声像运动 0/2 清零头部；端口可修改并持久化配置', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setSpatialHeadAzim(45.0);
    model.setSpatialMotion(2);
    expect(model.spatialMotion, 2);
    expect(model.spatialHeadAzim, 0.0);
    model.setSpatialMotion(0);
    expect(model.spatialMotion, 0);
    expect(model.spatialHeadAzim, 0.0);
    model.setHeadTrackerPort(4321);
    expect(model.headTrackerPort, 4321);
    expect(model.config.headTrackerPort, 4321);
    model.setHeadTrackerPort(0);
    expect(model.headTrackerPort, 1, reason: '端口非法值钳到 1');
    model.setSpatialMotionSpeed(999);
    expect(model.spatialMotionSpeed, 180);
    // 2026-12-18：有符号角速度——负值 = 逆时针环绕（旋转方向按钮）。
    model.setSpatialMotionSpeed(-1);
    expect(model.spatialMotionSpeed, -1);
    model.setSpatialMotionSpeed(-999);
    expect(model.spatialMotionSpeed, -180);
  });

  test('5.1.2 下切矩阵走 setInt 也会先清 layout（引擎拒绝顺序）', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setChannelsCountMode(1);
    model.setChannelsCount(8);
    model.setChannelsLayout(1);
    expect(model.channelsLayout, 1);
    model.setInt('channels.mode', 0);
    expect(model.channelsLayout, 0);
    expect(model.channelsMode, 0);
  });

  testWidgets('HRIR 小卡片：标题/导入同行、说明入气泡；3D 环绕方向按钮切换符号',
      (tester) async {
    tester.view.physicalSize = const Size(430, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setEffectsCategory('spatial');
    model.setSpatialEnabled(true);
    model.setSpatialMotion(2);
    model.setSpatialMotionSpeed(45);
    await tester.pumpWidget(_app(model));
    await _settle(tester);

    final card = find.byKey(const ValueKey('spatialHrtfCard'));
    expect(card, findsOneWidget);
    final title = find.descendant(of: card, matching: find.text('用户 HRIR'));
    final importBtn =
        find.descendant(of: card, matching: find.text('导入 HRIR'));
    expect(title, findsOneWidget);
    expect(importBtn, findsOneWidget);
    // 标题与导入按钮同一行；标题靠左、按钮靠右。
    expect((tester.getCenter(title).dy - tester.getCenter(importBtn).dy).abs(),
        lessThan(8.0));
    final cardRect = tester.getRect(card);
    expect(tester.getTopLeft(title).dx - cardRect.left, lessThan(24.0));
    expect(cardRect.right - tester.getTopRight(importBtn).dx, lessThan(32.0));
    // 静态说明不直接铺在正文里；点开标题旁的气泡才显示。
    expect(find.textContaining('仓库不内置任何第三方 HRIR'), findsNothing);
    final badges =
        find.descendant(of: card, matching: find.byType(InfoBadge));
    expect(badges, findsWidgets);
    // 静态说明已并入标题旁的 InfoBadge（点/悬停才弹出，不占正文行）。
    final hintBadge = tester
        .widgetList<InfoBadge>(badges)
        .firstWhere((b) => b.message.contains('manifest.json'));
    expect(hintBadge.message, contains('仓库不内置任何第三方 HRIR'));

    // 3D 环绕方向：逆时针 = 负速度（保留幅度），顺时针 = 正速度。
    final ccw = find.text('逆时针');
    final cw = find.text('顺时针');
    expect(ccw, findsOneWidget);
    expect(cw, findsOneWidget);
    await tester.ensureVisible(ccw);
    await _settle(tester);
    await tester.tap(ccw);
    await _settle(tester);
    expect(model.spatialMotionSpeed, -45.0);
    await tester.tap(cw);
    await _settle(tester);
    expect(model.spatialMotionSpeed, 45.0);
    // 速度为 0 时点方向按钮：取默认 30°/s 并带符号。
    model.setSpatialMotionSpeed(0);
    await _settle(tester);
    await tester.tap(ccw);
    await _settle(tester);
    expect(model.spatialMotionSpeed, -30.0);
  });

  testWidgets('RV18-APP-06 逆时针负速声场图动画在跑（不冻结）', (tester) async {
    tester.view.physicalSize = const Size(430, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setEffectsCategory('spatial');
    model.setSpatialEnabled(true);
    model.setSpatialMotion(2);
    model.setSpatialMotionSpeed(-45);
    await tester.pumpWidget(_app(model));
    await _settle(tester);
    expect(model.spatialMotionSpeed, -45.0);
    expect(tester.binding.hasScheduledFrame || tester.hasRunningAnimations,
        isTrue,
        reason: '负速时 orbit 动画必须运行，旧实现 stop+归零冻结');
    // 速度 0 时方向 chip 均不选中。
    model.setSpatialMotionSpeed(0);
    await _settle(tester);
  });
}
