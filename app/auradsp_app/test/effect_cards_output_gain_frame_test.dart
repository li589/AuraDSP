// effect_cards_output_gain_frame_test.dart — AGENT.md「OutputGainFrame 固定置
// 卡片最末尾」对 eq / arbmag / tube 三张卡片的钉死（2026-12-27）。
//
// 规则：凡带输出增益/补偿门的效果器，必须用 OutputGainFrame 包裹并固定置于
// 卡片最末尾。comp / spatial 已合规（见 comp_card_test 与 M-23），gate 见 F-11；
// 这三张卡片的声道路由行自 2026-10-18 起一直留在外框之后，规则成文时没跟上。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pumpEffects(WidgetTester tester, AppModel model,
    {required String category, required void Function() enable}) async {
  // 视口拉到足够高：效果页是惰性列表，矮视口下排在后面的卡片不会构建。
  tester.view.physicalSize = const Size(1280, 9000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  // 未启用的效果器卡片是收起的（只有标题行和开关），先启用。
  enable();
  model.setEffectsCategory(category);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: EffectsPage(model: model)),
    ),
  );
  await tester.pumpAndSettle();
}

/// 断言：以声道路由行（[routingParamKey]）定位卡片的那一列——路由行在输出门
/// 外框之前，且外框是这一列的最后一个子节点（之后不再有任何内容）。
void _expectFrameLast(WidgetTester tester, String routingParamKey) {
  final routing = find.byWidgetPredicate(
      (w) => w is ChannelRoutingSelector && w.paramKey == routingParamKey);
  expect(routing, findsOneWidget, reason: '找不到声道路由行 $routingParamKey');
  final routingWidget = tester.widget<ChannelRoutingSelector>(routing);
  final column =
      tester.element(routing).findAncestorWidgetOfExactType<Column>();
  expect(column, isNotNull, reason: '$routingParamKey 的路由行应直接位于一列里');
  final children = column!.children;
  final routingIndex = children.indexOf(routingWidget);
  expect(routingIndex, greaterThanOrEqualTo(0));
  final frameIndex = children.indexWhere((w) => w is OutputGainFrame);
  expect(frameIndex, greaterThan(routingIndex),
      reason: '$routingParamKey：声道路由应在输出门外框之前');
  expect(frameIndex, children.length - 1,
      reason: '$routingParamKey：输出门外框之后还有内容（规则：固定置卡末）');
  expect(
    tester.getBottomLeft(routing).dy,
    lessThanOrEqualTo(
        tester.getTopLeft(find.byWidgetPredicate((w) => identical(w, children[frameIndex]))).dy),
    reason: '$routingParamKey：渲染位置上路由行也应在外框之前',
  );
}

void main() {
  testWidgets('eq 与 arbmag：声道路由在输出门外框之前，外框置卡末', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await _pumpEffects(tester, model, category: 'core', enable: () {
      model.setInt('eq.enable', 1);
      model.setArbmagEnabled(true);
    });
    // 两张卡的路由行与外框都在折叠的高级区内。
    Future<void> expand(String advancedTraceId) async {
      await tester.tap(find.byKey(ValueKey(advancedTraceId)));
      await tester.pumpAndSettle();
    }

    await expand('eq.advanced');
    _expectFrameLast(tester, 'eq.channels');
    await expand('arbmag.advanced');
    _expectFrameLast(tester, 'arbmag.channels');
  });

  testWidgets('tube：高级区内声道路由在输出门外框之前，外框置区末', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await _pumpEffects(tester, model, category: 'late',
        enable: () => model.setTubeEnabled(true));
    await tester.tap(find.byKey(const ValueKey('tube.advanced')));
    await tester.pumpAndSettle();
    _expectFrameLast(tester, 'tube.channels');
  });
}
