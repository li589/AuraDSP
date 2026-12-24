// chain_scifi_flow_panel_test.dart — 科幻信号流面板与实时插件物理拓扑测试
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/chain/chain_scifi_flow_panel.dart';
import 'package:auradsp_app/features/chain_page.dart' show kDefaultCoreOrder;
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  testWidgets('科幻信号流面板触发条正常渲染并支持展开与收起', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    await tester.pumpWidget(_wrap(ChainScifiFlowPanel(
      order: kDefaultCoreOrder,
      model: model,
    )));
    await tester.pumpAndSettle();

    // 1. 验证大号标题渲染（[用户裁定 2026-11-30] 副标题实现细节文案已移除）
    expect(find.text('全局信号流顺序'), findsOneWidget);
    expect(find.text('显示全景'), findsOneWidget);

    // 2. 点击“显示全景”按钮展开面板
    await tester.tap(find.text('显示全景'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));

    // 展开后按钮文字变为“收起面板”
    expect(find.text('收起面板'), findsOneWidget);
    expect(find.text('100% 复位'), findsNothing);
    expect(find.byKey(const ValueKey('shell.flow.reset')), findsOneWidget);

    // 3. 点击复位图标（无百分比文字）
    await tester.tap(find.byKey(const ValueKey('shell.flow.reset')));
    await tester.pump();

    // 4. 点击“收起面板”收起
    await tester.tap(find.text('收起面板'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('显示全景'), findsOneWidget);
  });

  testWidgets('全局信号流右侧操作贴齐卡片内容右边缘', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    await tester.pumpWidget(_wrap(ChainScifiFlowPanel(
      order: kDefaultCoreOrder,
      model: model,
    )));
    await tester.pumpAndSettle();

    final panel = tester.getRect(find.byType(ChainScifiFlowPanel));
    final button = tester.getRect(find.ancestor(
      of: find.text('显示全景'),
      matching: find.byType(AnimatedContainer),
    ).first);
    expect(button.right, closeTo(panel.right - AuraSpace.md, 1.5));
  });

  testWidgets('激活插件插槽在对应 Stage 准确渲染芯片节点', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    // 模拟槽位 0 挂载 Pre-DSP 插件
    model.pluginManager.onPluginSlotStatus(0, {
      'hasActive': true,
      'status': 2,
      'latency': 64,
      'plugin': {
        'name': 'FabFilter Pro-Q 3',
        'vendor': 'FabFilter',
        'format': 'vst3',
        'category': 'EQ',
        'path': 'C:/vst/Pro-Q3.vst3',
      },
    }, PluginInsertStage.preDsp);

    await tester.pumpWidget(_wrap(ChainScifiFlowPanel(
      order: kDefaultCoreOrder,
      model: model,
    )));
    await tester.pump();

    // 展开面板
    await tester.tap(find.text('显示全景'));
    await tester.pump(const Duration(milliseconds: 400));

    // 验证插件节点渲染
    expect(find.textContaining('SLOT 1'), findsOneWidget);
    expect(find.text('FabFilter Pro-Q 3'), findsOneWidget);
    expect(find.text('64spl 延迟'), findsOneWidget);

    // 收起动画
    await tester.tap(find.text('收起面板'));
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('L-42：面板内纵/横拖拽、双指与滚轮缩放不带动页面', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_wrap(Column(children: [
      ChainScifiFlowPanel(order: kDefaultCoreOrder, model: model),
      const SizedBox(height: 1200),
    ])));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示全景'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final scrollable = find.ancestor(
      of: find.byType(ChainScifiFlowPanel),
      matching: find.byType(Scrollable),
    );
    final pageState = tester.state<ScrollableState>(scrollable.first);
    pageState.position.jumpTo(pageState.position.minScrollExtent);
    await tester.pump();
    final pageOffset = pageState.position.pixels;
    final transformFinder =
        find.byKey(const ValueKey('shell.flow.transform'));
    Matrix4 matrix() =>
        tester.widget<Transform>(transformFinder).transform;

    final center = tester.getCenter(transformFinder);
    await tester.dragFrom(center, const Offset(0, -60));
    await tester.pump();
    expect(matrix().getTranslation().y, isNot(0));
    expect(pageState.position.pixels, pageOffset,
        reason: '面板内纵向拖拽不得带动页面');
    final afterVertical = matrix().getTranslation();
    await tester.pump(const Duration(milliseconds: 200));
    expect(matrix().getTranslation(), afterVertical, reason: '拖拽松手后无惯性');

    await tester.dragFrom(center, const Offset(60, 0));
    await tester.pump();
    expect(matrix().getTranslation().x, isNot(0));
    expect(pageState.position.pixels, pageOffset,
        reason: '面板内横向拖拽不得带动页面');

    final beforeScale = matrix().getMaxScaleOnAxis();
    final g1 = await tester.startGesture(center - const Offset(30, 0),
        pointer: 1);
    final g2 = await tester.startGesture(center + const Offset(30, 0),
        pointer: 2);
    await tester.pump();
    await g1.moveBy(const Offset(-30, 0));
    await g2.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(matrix().getMaxScaleOnAxis(), greaterThan(beforeScale),
        reason: '双指缩放应生效');
    await g1.up();
    await g2.up();
    await tester.pump();

    final beforeWheel = matrix().getMaxScaleOnAxis();
    await tester.sendEventToBinding(PointerScrollEvent(
      position: center,
      scrollDelta: const Offset(0, -120),
    ));
    await tester.pump();
    expect(matrix().getMaxScaleOnAxis(), greaterThan(beforeWheel),
        reason: '滚轮缩放应生效');
    expect(pageState.position.pixels, pageOffset,
        reason: '滚轮缩放不得带动页面');

    await tester.tap(find.byKey(const ValueKey('shell.flow.reset')));
    await tester.pump();
    expect(matrix(), Matrix4.identity(), reason: '复位图标应恢复视图');

    await tester.dragFrom(center, const Offset(0, -20));
    await tester.pump();
    expect(matrix(), isNot(Matrix4.identity()));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pump();
    expect(matrix(), Matrix4.identity(), reason: '双击应复位视图');
  });

  testWidgets('L-42：手势提示展开显示片刻后自动隐藏', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_wrap(ChainScifiFlowPanel(
      order: kDefaultCoreOrder,
      model: model,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示全景'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('拖拽平移 · 滚轮缩放 · 双击复位'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('拖拽平移 · 滚轮缩放 · 双击复位'), findsNothing);
  });

  testWidgets('RV22-APP-40：平移钳制到内容包围盒±余量，复位钮有读屏标签',
      (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_wrap(
        ChainScifiFlowPanel(order: kDefaultCoreOrder, model: model)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示全景'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.bySemanticsLabel('复位'), findsOneWidget,
        reason: '复位钮必须有 Semantics label，不只是 Tooltip');

    final transformFinder = find.byKey(const ValueKey('shell.flow.transform'));
    final center = tester.getCenter(transformFinder);
    final g = await tester.startGesture(center);
    await g.moveBy(const Offset(2000, 2000));
    await tester.pump();
    await g.up();
    await tester.pump();
    final t =
        tester.widget<Transform>(transformFinder).transform.getTranslation();
    expect(t.x, lessThanOrEqualTo(64.0 + 0.001),
        reason: '内容不得整体拖出面板右侧');
    expect(t.y, lessThanOrEqualTo(64.0 + 0.001),
        reason: '内容不得整体拖出面板下侧');
    semantics.dispose();
  });
}
