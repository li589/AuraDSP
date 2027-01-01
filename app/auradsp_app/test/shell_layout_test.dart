// shell_layout_test.dart — 响应式外壳回归（2026-11-20 窄屏立项 P1）
//
// 覆盖：
// - 360px（Q2 最小支持宽度）底栏四项 + 中心圆形电源开关，且**没有主页**；
// - 窄屏顶栏：状态徽标左对齐、插件入口在右侧图标组、不出现配色快切；
// - ≥900 保持左栏六项，底栏移出视口；
// - 1200 → 360 跨断点缩放不抛异常，底栏滑入；
// - 平台能力表为空（Android 口径）时，插件页在宽/窄两套导航里都不出现。
//
// 2026-12-03 导航改版：[用户裁定] 窄屏去掉主页、开关下移到底栏中心、
// 插件入口改到顶栏右上角且能力为空时整颗隐藏。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/chain/chain_order_card.dart';
import 'package:auradsp_app/features/chain_page.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/home_page.dart';
import 'package:auradsp_app/features/plugins_page.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/features/shell.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/main.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:auradsp_app/ui/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// 窄屏底栏页序（中心是电源开关，不占项）。
const _narrowPages = <String>['effects', 'liveprog', 'chain', 'visualizer'];

Widget _app(AppModel model) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: AppShell(model: model),
);

Future<AppModel> _pumpAt(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final model = AppModel(testing: true);
  addTearDown(model.dispose);
  await tester.pumpWidget(_app(model));
  // 不用 pumpAndSettle：视效页含持续动画，settle 可能永不返回。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return model;
}

void main() {
  group('AppShell responsive navigation', () {
    testWidgets('360px 底栏四项 + 中心圆形开关，且没有主页', (tester) async {
      final model = await _pumpAt(tester, 360);
      expect(tester.takeException(), isNull);

      // 窄屏底栏只有四项导航 + 一颗圆形开关
      for (final name in _narrowPages) {
        expect(
          find.byKey(ValueKey<String>('shell.nav.$name')),
          findsOneWidget,
          reason: '底栏缺少 $name 项',
        );
      }
      expect(
        find.byKey(const ValueKey<String>('shell.nav.home')),
        findsNothing,
        reason: '窄屏不应再有主页项',
      );
      expect(
        find.byKey(const ValueKey<String>('shell.nav.plugins')),
        findsNothing,
        reason: '插件页不该占窄屏底栏位',
      );
      expect(
        find.byKey(const ValueKey<String>('shell.bottomPower')),
        findsOneWidget,
      );

      final navRect = tester.getRect(
        find.byKey(const ValueKey<String>('shell.bottomNav')),
      );
      expect(navRect.top, closeTo(736, 1), reason: '底栏应贴在 800 高视口底部');

      // 圆形开关居中：中心 x 落在视口中线
      final power = tester.getRect(
        find.byKey(const ValueKey<String>('shell.bottomPower')),
      );
      expect(power.center.dx, closeTo(180, 1), reason: '圆形开关应居中');
      expect(power.width, closeTo(power.height, 0.01), reason: '开关必须是正圆');
      expect(power.width, greaterThanOrEqualTo(48), reason: '触控目标 ≥48');

      // 首屏落到效果页（窄屏没有主页）
      expect(model.visiblePage.value, AppPage.effects);
      expect(find.byType(HomePage, skipOffstage: false), findsNothing);
    });

    testWidgets('360px 圆形开关与主页方形开关同语义（切处理/旁路）', (tester) async {
      final model = await _pumpAt(tester, 360);
      final before = model.bypass;
      await tester.tap(find.byKey(const ValueKey<String>('shell.bottomPower')));
      await tester.pump();
      expect(model.bypass, !before, reason: '圆心开关必须切到同一引擎旁路位');
      await tester.tap(find.byKey(const ValueKey<String>('shell.bottomPower')));
      await tester.pump();
      expect(model.bypass, before);
    });

    testWidgets('360px 底栏随滚动收起、向上滚回来', (tester) async {
      final model = await _pumpAt(tester, 360);
      // 2026-12-04：紧凑输入卡让默认分类在全折叠时接近一屏；底栏只在
      // 收起后仍有滚动余量时隐藏（见 shell._onScroll 保护），这里先展开
      // 一个效果器，保证页面确实可长滚。
      model.setGateEnabled(true);
      await tester.pump();
      // 等折叠卡展开动画完成，让滚动区间先稳定下来。
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(EffectsPage), findsOneWidget);

      final navFinder = find.byKey(const ValueKey<String>('shell.bottomNav'));
      expect(tester.getRect(navFinder).top, closeTo(736, 1));

      // 向上拖（手指上移 = 向下浏览）应把底栏收起。用绝对坐标起手，
      // 避免落到某个卡片控件的命中区。
      await tester.dragFrom(const Offset(180, 520), const Offset(0, -240));
      // 收放要经过「帧后落状态 → 重建 → 隐式动画」三步，逐个 pump。
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester.getRect(navFinder).top,
        greaterThanOrEqualTo(800),
        reason: '向下浏览时底栏应收起',
      );

      // 反向滚回：底栏滑回原位
      await tester.dragFrom(const Offset(180, 520), const Offset(0, 180));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester.getRect(navFinder).top,
        closeTo(736, 1),
        reason: '向上滚时底栏应滑回',
      );
    });

    testWidgets('1200px 保持左栏六项，底栏移出视口', (tester) async {
      await _pumpAt(tester, 1200);
      expect(tester.takeException(), isNull);

      final railRect = tester.getRect(
        find.byKey(const ValueKey<String>('shell.rail')),
      );
      expect(railRect.left, 0, reason: '桌面左栏应贴左');
      expect(railRect.width, greaterThan(200), reason: '桌面左栏应保持展开态');

      for (final page in AppPage.values) {
        expect(
          find.byKey(ValueKey<String>('shell.railNav.${page.name}')),
          findsOneWidget,
          reason: '宽屏左栏缺少 ${page.name} 项',
        );
      }

      final navRect = tester.getRect(
        find.byKey(const ValueKey<String>('shell.bottomNav')),
      );
      expect(navRect.top, greaterThanOrEqualTo(800), reason: '桌面底栏应在视口外');
    });

    testWidgets('1200 → 360 跨断点缩放，底栏滑入且不抛异常', (tester) async {
      await _pumpAt(tester, 1200);
      tester.view.physicalSize = const Size(360, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final navRect = tester.getRect(
        find.byKey(const ValueKey<String>('shell.bottomNav')),
      );
      expect(navRect.top, closeTo(736, 1), reason: '跨断点后底栏应滑入');
    });

    testWidgets('1200 链页效果行箭头真正切到效果页', (tester) async {
      final model = await _pumpAt(tester, 1200);

      await tester.tap(
        find.byKey(const ValueKey<String>('shell.railNav.chain')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ChainPage), findsOneWidget);

      // 切分类 + 真正换页（IndexedStack 非当前页 offstage，
      // 默认 skipOffstage 的 findsOneWidget 即“当前可见”）。
      final gateArrow =
          find.byKey(const ValueKey<String>('chain.open.gate'));
      await tester.scrollUntilVisible(
        gateArrow,
        120,
        scrollable: find.descendant(
          of: find.byType(ReorderableListView),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(gateArrow);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(model.visiblePage.value, AppPage.effects);
      expect(find.byType(EffectsPage), findsOneWidget,
          reason: '点箭头后必须真的切到效果页');
    });

    testWidgets('链行箭头：liveprog 走独立回调而非无响应', (tester) async {
      // 高视口让 19 行全部落在卡片内，避免嵌套滚动干扰命中。
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      final opened = <AppPage>[];
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChainOrderCard(model: model, onOpenPage: opened.add),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final arrow = find.byKey(const ValueKey<String>('chain.open.liveprog'));
      await tester.ensureVisible(arrow);
      await tester.pump();
      await tester.tap(arrow);
      await tester.pump();

      // liveprog 不挂效果卡：没有分类可切，必须直达脚本页。
      expect(opened, [AppPage.liveprog]);
    });

    testWidgets('L-34：触屏拖拽靠近底部自动滚页', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChainOrderCard(model: model),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final pageScrollable = find.descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.byType(Scrollable),
      );
      final pageState = tester.state<ScrollableState>(pageScrollable.first);
      final handle = find.byType(ReorderableDragStartListener).first;
      final start = tester.getCenter(handle);
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.moveTo(Offset(start.dx, 760));
      await tester.pump(const Duration(milliseconds: 250));
      expect(pageState.position.pixels, greaterThan(0),
          reason: '拖拽到视口下缘应自动滚页');
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('1200 停主页 → 缩到 360 自动落到效果页', (tester) async {
      final model = await _pumpAt(tester, 1200);
      expect(model.visiblePage.value, AppPage.home);

      tester.view.physicalSize = const Size(360, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        model.visiblePage.value,
        AppPage.effects,
        reason: '窄屏没有主页，页位必须纠偏到效果页',
      );
    });

    testWidgets('360 打开设置覆盖层不超视口且无溢出', (tester) async {
      await _pumpAt(tester, 360);
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final rect = tester.getRect(find.byType(SettingsPage));
      expect(rect.width, lessThanOrEqualTo(360));
      expect(rect.height, lessThanOrEqualTo(800));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.top, greaterThanOrEqualTo(0));

      // 关闭浮层，避免测试结束时路由内异步/定时器遗留导致 did-not-complete。
      Navigator.of(tester.element(find.byType(SettingsPage))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('360 引擎致命页不超视口且无溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setConn(EngineConn.fatal);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: ShellGate(model: model),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(Scaffold), findsOneWidget);
    });

    testWidgets('360 引擎状态徽标左对齐，插件入口在右上角图标组', (tester) async {
      await _pumpAt(tester, 360);
      expect(tester.takeException(), isNull);

      // [用户裁定 2026-12-03] 窄屏徽标单独左对齐
      expect(find.byType(StateBadge), findsOneWidget);
      expect(find.byType(MasterStatusConsole), findsNothing);

      final badge = tester.getRect(find.byType(StateBadge));
      expect(
        badge.left,
        closeTo(AuraSpace.rowGap, 1),
        reason: '窄屏状态徽标应贴左侧 rowGap，而不是跟操作图标一起右对齐',
      );
      expect(badge.left, lessThan(360 / 2), reason: '徽标必须落在左半屏');

      final settings = tester.getRect(
        find.byKey(const ValueKey<String>('shell.topAction.settings')),
      );
      expect(
        settings.right,
        closeTo(360 - AuraSpace.rowGap, 1),
        reason: '最右操作图标应贴右侧 rowGap',
      );

      // 插件入口在顶栏右侧图标组内（本机 Windows 宿主能力表非空）
      final plugins = tester.getRect(
        find.byKey(const ValueKey<String>('shell.topAction.plugins')),
      );
      expect(plugins.left, greaterThan(360 / 2), reason: '插件入口应在右上角');
      expect(plugins.right, lessThanOrEqualTo(settings.left));
    });

    testWidgets('360 顶栏不再保留配色快切（主题改走设置→外观）', (tester) async {
      await _pumpAt(tester, 360);
      expect(
        find.byKey(const ValueKey<String>('shell.topAction.theme')),
        findsNothing,
        reason: '窄屏按钮太多，配色快切已移除',
      );
    });

    testWidgets('1200 顶栏仍保留配色快切', (tester) async {
      await _pumpAt(tester, 1200);
      expect(
        find.byKey(const ValueKey<String>('shell.topAction.theme')),
        findsOneWidget,
      );
    });

    testWidgets('插件入口可进入插件页；宽屏左栏已有入口、顶栏不再重复', (tester) async {
      final model = await _pumpAt(tester, 360);
      await tester.tap(
        find.byKey(const ValueKey<String>('shell.topAction.plugins')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(model.visiblePage.value, AppPage.plugins);
      expect(find.byType(PluginsPage), findsOneWidget);
    });

    testWidgets('1200 顶栏不出现插件图标（宽屏走左栏）', (tester) async {
      await _pumpAt(tester, 1200);
      expect(
        find.byKey(const ValueKey<String>('shell.topAction.plugins')),
        findsNothing,
      );
    });

    testWidgets('1200 仍由 MasterStatusConsole 右对齐（本次不改宽屏）', (tester) async {
      await _pumpAt(tester, 1200);
      expect(tester.takeException(), isNull);

      expect(find.byType(MasterStatusConsole), findsOneWidget);
      expect(find.byType(StateBadge), findsNothing);

      final console = tester.getRect(find.byType(MasterStatusConsole));
      expect(console.right, lessThan(1200), reason: '宽屏控制台右侧还要留给操作图标');
      expect(console.left, greaterThan(600), reason: '宽屏控制台必须保持右对齐');
    });

    testWidgets('1200 极限高度：左栏导航可纵向滚动且始终无滚动条', (tester) async {
      tester.view.physicalSize = const Size(1200, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);

      final scroll = find.byKey(
        const ValueKey<String>('shell.railNavScroll'),
      );
      expect(scroll, findsOneWidget);
      // ScrollBehavior 自动挂的 Scrollbar 是 ScrollView 的祖先；关掉后必无。
      expect(
        find.ancestor(of: scroll, matching: find.byType(Scrollbar)),
        findsNothing,
        reason: '左栏滚动条必须始终不显示',
      );
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: scroll, matching: find.byType(Scrollable)),
          )
          .position;
      expect(position.maxScrollExtent, greaterThan(0),
          reason: '360 高下六项导航应超出视口、可滚动');
      await tester.drag(scroll, const Offset(0, -120));
      await tester.pump();
      expect(position.pixels, greaterThan(0));
      // UX-SHELL-23：PageScaffold 主滚动区新增可见滚动条（有意行为）；
      // 左栏本身仍无滚动条（上方祖先断言），全树恰一条主滚动条。
      expect(find.byType(Scrollbar), findsOneWidget);
      expect(
        find.ancestor(of: scroll, matching: find.byType(Scrollbar)),
        findsNothing,
        reason: '左栏滚动条必须始终不显示',
      );
    });
  });

  group('插件页按平台能力隐藏（Android 口径）', () {
    setUp(() => PlatformProfile.debugOverridePluginFormats(const []));
    tearDown(() => PlatformProfile.debugOverridePluginFormats(null));

    testWidgets('能力表为空：宽屏左栏无插件项', (tester) async {
      await _pumpAt(tester, 1200);
      expect(
        find.byKey(const ValueKey<String>('shell.railNav.plugins')),
        findsNothing,
      );
      // 其余项照常
      expect(
        find.byKey(const ValueKey<String>('shell.railNav.visualizer')),
        findsOneWidget,
      );
    });

    testWidgets('能力表为空：窄屏顶栏没有插件图标，底栏与桌面窄屏一致', (tester) async {
      final model = await _pumpAt(tester, 360);
      expect(
        find.byKey(const ValueKey<String>('shell.topAction.plugins')),
        findsNothing,
        reason: 'Android 没有插件宿主，入口图标必须整颗消失',
      );
      for (final name in _narrowPages) {
        expect(find.byKey(ValueKey<String>('shell.nav.$name')), findsOneWidget);
      }
      expect(model.visiblePage.value, AppPage.effects);
    });

    testWidgets('能力表非空：宽屏左栏恢复插件项', (tester) async {
      PlatformProfile.debugOverridePluginFormats(const ['vst3', 'clap']);
      await _pumpAt(tester, 1200);
      expect(
        find.byKey(const ValueKey<String>('shell.railNav.plugins')),
        findsOneWidget,
      );
    });
  });

  testWidgets('沉浸可视化：外壳取消 SafeArea 四边内边距，铺满全屏', (tester) async {
    final model = await _pumpAt(tester, 360);
    expect(
      find.byWidgetPredicate(
        (w) => w is SafeArea && !w.top && !w.bottom && !w.left && !w.right,
      ),
      findsNothing,
      reason: '非沉浸档应保留系统栏安全区',
    );
    model.visiblePage.value = AppPage.visualizer;
    model.visualizerImmersive.value = true;
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (w) => w is SafeArea && !w.top && !w.bottom && !w.left && !w.right,
      ),
      findsOneWidget,
      reason: '沉浸档可视化应覆盖状态栏/挖孔与手势区',
    );
  });

}
