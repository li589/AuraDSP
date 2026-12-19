// chain_groups_test.dart — Phase 2 链组节点回归：
// 6 组头渲染 + 空间行（电平槽 20）+ 整组旁路语义（跳过常驻限幅器）。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/chain_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: ChainPage(model: model)),
    );

void main() {
  testWidgets('flat chain renders with stage category badges and spatial row', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    // 扁平化拖拽列表存在
    expect(find.byType(ReorderableListView), findsOneWidget);

    // 各分类方框标记正常渲染（随主题/语言切换）
    expect(find.text('Input'), findsWidgets);
    expect(find.text('Tone'), findsWidgets);
    expect(find.text('EQ'), findsWidgets);
    expect(find.text('Stereo'), findsWidgets);
    expect(find.text('Output'), findsWidgets);

    // 'Spatial Effects' 为空间分类徽标；'Spatial' 两处出现：效果行标题
    // 与底部信号流节点。列表是懒加载视口，视口外的行只在 offstage 缓存
    // 中——两处都必须存在，计数须包含 offstage（曾因只数可见区而假红）。
    expect(find.text('Spatial Effects'), findsWidgets);
    expect(find.text('Spatial', skipOffstage: false), findsNWidgets(2));

    // 第五十六轮 S3：混响徽标与分组解耦——reverb 行内徽标是
    // Spatial Effects 而非 Output（其注册分组仍是 chOut，
    // 整组旁路语义由下方组测试守，不随徽标变）。
    // UX 命中区抬升后行更高，桌面定高内滚视口（≤900）装不下全链，
    // reverb 行在懒加载缓存外——先滚到它再断言（真实使用路径）。
    final reverbName = find.descendant(
      of: find.byType(ReorderableListView),
      matching: find.text('Spatial Reverb'),
    );
    await tester.scrollUntilVisible(
      reverbName,
      200,
      scrollable: find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(reverbName, findsOneWidget);
    final reverbRow = find
        .ancestor(of: reverbName, matching: find.byType(Row))
        .first;
    expect(
      find.descendant(
          of: reverbRow, matching: find.text('Spatial Effects')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: reverbRow, matching: find.text('Output')),
      findsNothing,
    );

    // 空间行与默认顺序（haas 之后）
    expect(kDefaultCoreOrder.indexOf('spatial'),
        kDefaultCoreOrder.indexOf('haas') + 1);
    expect(model.stageMeterIndex('spatial'), 20);
  });

  testWidgets('discrete MC chain locks every row (order hint removed by ruling)', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true)..channelsMode = 1;
    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.lock_outline_rounded), findsWidgets);
    expect(find.byIcon(Icons.drag_indicator_rounded), findsNothing);
    // [用户裁定 2026-11-30，bb746b1e] 顺序卡下的操作说明小字已
    // 移除——原断言期待 hint 在场，与裁定相悖，2026-12-01 对齐
    // 为「不在场」（锁定行为断言不变）。
    expect(find.textContaining('engine fixes the processing order'), findsNothing);

    model.channelsMode = 0;
    model.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.drag_indicator_rounded), findsWidgets);
  });

  test('chain group table covers every default-order stage', () {
    final grouped = kChainGroups.values.expand((members) => members).toSet();
    for (final id in kDefaultCoreOrder) {
      expect(grouped, contains(id), reason: '$id is missing from kChainGroups');
    }
  });

  test('group bypass toggles members but spares limiter', () {
    final model = AppModel(testing: true);
    // 空间组：开
    model.setChainGroup('chSpatial', true);
    expect(model.spatialOn, isTrue);
    // 输出组：关——exciter/reverb/loudness 全关，限幅器不动
    expect(model.limiterOn, isTrue);
    model.setChainGroup('chOut', false);
    expect(model.limiterOn, isTrue,
        reason: 'limiter stays on under group bypass');
    // 未知组：无操作，不抛
    model.setChainGroup('nope', true);
    // 输入组：开后再关
    model.setChainGroup('chInput', true);
    expect(model.gateOn, isTrue);
    expect(model.filterOn, isTrue);
    expect(model.deesserOn, isTrue);
    model.setChainGroup('chInput', false);
    expect(model.gateOn, isFalse);
    expect(model.filterOn, isFalse);
    expect(model.deesserOn, isFalse);
  });
}
