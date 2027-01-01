// channel_routing_selector_test.dart — WP9 (U-6, U-7): 声道路由器拓扑感知与诚实性测试
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child, AppModel model) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Directory? tempDir;
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('routing_test_');
    ConfigManager.baseDirOverride = tempDir!.path;
  });

  tearDown(() {
    ConfigManager.baseDirOverride = null;
    try {
      tempDir?.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('APP2-36 预设只改当前布局位', () {
    test('2ch 点全部保留布局外位', () {
      expect(
          ChannelRoutingSelector.applyPreset(
              currentMask: 0xF0, targetMask: 0x03, layoutMask: 0x03),
          0xF3);
      expect(
          ChannelRoutingSelector.presetIsCurrent(
              currentMask: 0xF3, targetMask: 0x03, layoutMask: 0x03),
          isTrue);
      expect(
          ChannelRoutingSelector.presetIsCurrent(
              currentMask: 0xF1, targetMask: 0x03, layoutMask: 0x03),
          isFalse);
    });
  });

  group('WP9 U-7: layout_for(ch) 声道拓扑与全开掩码映射', () {
    test('channelsFor 与 fullMaskFor 对齐 2/4/6/8 声道布局', () {
      // 2ch: FL, FR
      final ch2 = ChannelRoutingSelector.channelsFor(2);
      expect(ch2.map((c) => c.code).toList(), ['FL', 'FR']);
      expect(ch2.map((c) => c.bit).toList(), [0, 1]);
      expect(ChannelRoutingSelector.fullMaskFor(2), 0x03);

      // 4ch (Quad): FL=0, FR=1, BL=2, BR=3（engine layout_for(4) 同源）
      final ch4 = ChannelRoutingSelector.channelsFor(4);
      expect(ch4.map((c) => c.code).toList(), ['FL', 'FR', 'BL', 'BR']);
      expect(ch4.map((c) => c.bit).toList(), [0, 1, 2, 3]);
      expect(ChannelRoutingSelector.fullMaskFor(4), 0x0F);

      // 6ch (5.1): FL, FR, C, LFE, SL, SR
      final ch6 = ChannelRoutingSelector.channelsFor(6);
      expect(ch6.map((c) => c.code).toList(), ['FL', 'FR', 'C', 'LFE', 'SL', 'SR']);
      expect(ch6.map((c) => c.bit).toList(), [0, 1, 2, 3, 4, 5]);
      expect(ChannelRoutingSelector.fullMaskFor(6), 0x3F);

      // 8ch (7.1): FL, FR, C, LFE, SL, SR, BL, BR
      final ch8 = ChannelRoutingSelector.channelsFor(8);
      expect(ch8.map((c) => c.code).toList(),
          ['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR']);
      expect(ch8.map((c) => c.bit).toList(), [0, 1, 2, 3, 4, 5, 6, 7]);
      expect(ChannelRoutingSelector.fullMaskFor(8), 0xFF);
    });
  });

  group('WP9 U-7: 掩码选择器按实际布局渲染 Chips 与自适应预设', () {
    testWidgets('4 声道模式仅渲染 FL/FR/BL/BR (4 个 chip) 与仅前置/后置预设', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      model.setInt('channels.mode', 1); // 离散模式
      model.setChannelsCountMode(1);
      model.setChannelsCount(4);

      await tester.pumpWidget(_wrap(
        ChannelRoutingSelector(model: model, paramKey: 'eq.channels'),
        model,
      ));
      await tester.pumpAndSettle();

      // 展开路由器
      await tester.tap(find.byType(InkWell).first);
      await tester.pumpAndSettle();

      // 验证仅渲染 4 个 chip
      expect(find.text('FL'), findsOneWidget);
      expect(find.text('FR'), findsOneWidget);
      expect(find.text('BL'), findsOneWidget);
      expect(find.text('BR'), findsOneWidget);
      expect(find.text('C'), findsNothing);
      expect(find.text('LFE'), findsNothing);
      expect(find.text('SL'), findsNothing);
      expect(find.text('SR'), findsNothing);

      // 验证自适应预设
      expect(find.text('全选'), findsOneWidget);
      expect(find.text('仅前置'), findsOneWidget);
      expect(find.text('仅后置'), findsOneWidget);

      // 点选仅后置 (BL/BR: bit2/3 = 0x0C，与 engine layout_for(4) 对齐)
      // APP2-36：预设只改布局位，默认掩码 0xFF 的布局外位 0xF0 保留。
      await tester.tap(find.text('仅后置'));
      await tester.pumpAndSettle();

      expect(model.mirrorInt('eq.channels', 0), 0xFC);
      expect(find.text('可用'), findsOneWidget);

      // 点选全选：布局内四声道全开，布局外位仍保留（APP2-36）→ 0xFF
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();

      expect(model.mirrorInt('eq.channels', 0), 0xFF);
      expect(find.text('可用'), findsOneWidget);

      // 单 chip 切换：FL 关 → 0xFE；再开 → 0xFF（布局外位保留）
      await tester.tap(find.text('FL'));
      await tester.pumpAndSettle();
      expect(model.mirrorInt('eq.channels', 0), 0xFE);
      expect(find.text('可用'), findsOneWidget);

      await tester.tap(find.text('FL'));
      await tester.pumpAndSettle();
      expect(model.mirrorInt('eq.channels', 0), 0xFF);
      expect(find.text('可用'), findsOneWidget);
    });

    testWidgets('6 声道模式仅渲染 6 个 chip 与无超低/仅环绕预设', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      model.setInt('channels.mode', 1); // 离散模式
      model.setChannelsCountMode(1);
      model.setChannelsCount(6);

      await tester.pumpWidget(_wrap(
        ChannelRoutingSelector(model: model, paramKey: 'comp.channels'),
        model,
      ));
      await tester.pumpAndSettle();

      // 展开路由器
      await tester.tap(find.byType(InkWell).first);
      await tester.pumpAndSettle();

      expect(find.text('FL'), findsOneWidget);
      expect(find.text('FR'), findsOneWidget);
      expect(find.text('C'), findsOneWidget);
      expect(find.text('LFE'), findsOneWidget);
      expect(find.text('SL'), findsOneWidget);
      expect(find.text('SR'), findsOneWidget);
      expect(find.text('BL'), findsNothing);
      expect(find.text('BR'), findsNothing);

      // 验证自适应预设
      expect(find.text('全选'), findsOneWidget);
      expect(find.text('立体声'), findsOneWidget);
      expect(find.text('无超低'), findsOneWidget);
      expect(find.text('仅环绕'), findsOneWidget);

      // 点选仅环绕 (SL/SR: 0x30；APP2-36 布局外位 0xC0 保留 → 0xF0)
      await tester.tap(find.text('仅环绕'));
      await tester.pumpAndSettle();

      expect(model.mirrorInt('comp.channels', 0), 0xF0);
      expect(find.text('可用'), findsOneWidget);

      // 点选无超低 (布局内 0x37，布局外 0xC0 保留 → 0xF7)
      await tester.tap(find.text('无超低'));
      await tester.pumpAndSettle();

      expect(model.mirrorInt('comp.channels', 0), 0xF7);
      expect(find.text('可用'), findsOneWidget);
    });
  });

  group('WP9 U-6: 立体声与矩阵下混路径诚实性', () {
    testWidgets('立体声路径 (2ch) 显示禁用状态并置灰声道/快捷选项', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      model.setChannelsCountMode(1);
      model.setChannelsCount(2);
      model.setParamById('limiter.channels', 0xFF);

      await tester.pumpWidget(_wrap(
        ChannelRoutingSelector(model: model, paramKey: 'limiter.channels'),
        model,
      ));
      await tester.pumpAndSettle();

      expect(find.text('禁用（立体声）'), findsOneWidget);
      expect(find.text('直通 (立体声/矩阵路径)'), findsNothing);

      await tester.tap(find.byType(InkWell).first);
      await tester.pumpAndSettle();

      expect(find.text('当前处于立体声或矩阵下混路径，所有声道统一处理，独立声道掩码不生效。'), findsNothing);
      await tester.tap(find.text('FL'));
      await tester.pumpAndSettle();
      expect(model.getParamById('limiter.channels'), 0xFF);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(model.getParamById('limiter.channels'), 0xFF);
    });

    testWidgets('矩阵下混路径 (channelsMode=0 且 6ch) 显示禁用状态并置灰选项', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      model.setInt('channels.mode', 0); // 矩阵模式
      model.setChannelsCountMode(1);
      model.setChannelsCount(6);
      model.setParamById('gate.channels', 0xFF);

      expect(model.isStereoPath, isTrue);

      await tester.pumpWidget(_wrap(
        ChannelRoutingSelector(model: model, paramKey: 'gate.channels'),
        model,
      ));
      await tester.pumpAndSettle();

      expect(find.text('禁用（矩阵下混）'), findsOneWidget);
      expect(find.text('直通 (立体声/矩阵路径)'), findsNothing);

      await tester.tap(find.byType(InkWell).first);
      await tester.pumpAndSettle();

      expect(find.text('当前处于立体声或矩阵下混路径，所有声道统一处理，独立声道掩码不生效。'), findsNothing);
      await tester.tap(find.text('FL'));
      await tester.pumpAndSettle();
      expect(model.getParamById('gate.channels'), 0xFF);
    });

    testWidgets('双耳渲染路径 (spatialBinaural + 6ch) 显示禁用（双耳渲染）', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      model.setInt('channels.mode', 1); // 离散模式
      model.setChannelsCountMode(1);
      model.setChannelsCount(6);
      model.setSpatialEnabled(true);
      model.setSpatialBinaural(true);

      expect(model.isStereoPath, isTrue);

      await tester.pumpWidget(_wrap(
        ChannelRoutingSelector(model: model, paramKey: 'tube.channels'),
        model,
      ));
      await tester.pumpAndSettle();

      expect(find.text('禁用（双耳渲染）'), findsOneWidget);
      expect(find.text('直通 (立体声/矩阵路径)'), findsNothing);
    });
  });
  testWidgets('A-02：手机窄屏声道 chip 纵向收紧到 32 档', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setInt('channels.mode', 1);
    model.setChannelsCountMode(1);
    model.setChannelsCount(6);

    await tester.pumpWidget(_wrap(
      ChannelRoutingSelector(model: model, paramKey: 'eq.channels'),
      model,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InkWell).first);
    await tester.pumpAndSettle();

    final chip = tester.getRect(find.text('FL'));
    expect(chip.height, lessThan(24));
    final box = tester.getRect(
      find.ancestor(
        of: find.text('FL'),
        matching: find.byType(AnimatedContainer),
      ).first,
    );
    expect(box.height, closeTo(32, 2),
        reason: '手机窄屏 FL/FR 等声道按钮应约 32 高，不再 44');
  });

}
