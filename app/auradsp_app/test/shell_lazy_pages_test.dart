// shell_lazy_pages_test.dart — IndexedStack 惰性页实例化回归：
// 启动只构建 Home；其余页在首次访问时才 mount，之后照旧保活。
// 目的：守住启动峰值内存/CPU（6 页全量 initState 曾是最主要来源之一）。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/chain_page.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/home_page.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/features/plugins_page.dart';
import 'package:auradsp_app/features/shell.dart';
import 'package:auradsp_app/features/visualizer_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: AppShell(model: model),
);

void main() {
  testWidgets('启动只实例化 Home，首次访问才构建其他页', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_app(model));
    await tester.pump();

    expect(find.byType(HomePage), findsOneWidget);
    // TST2-45：外壳是 IndexedStack，非当前页即使已实例化也处于
    // offstage——默认 finder（skipOffstage:true）对急切实例化零判别力。
    // 五页一律 skipOffstage:false，未访问页必须连 offstage 实例都没有。
    expect(find.byType(EffectsPage, skipOffstage: false), findsNothing);
    expect(find.byType(LiveprogPage, skipOffstage: false), findsNothing);
    expect(find.byType(PluginsPage, skipOffstage: false), findsNothing);
    expect(find.byType(ChainPage, skipOffstage: false), findsNothing);
    expect(find.byType(VisualizerPage, skipOffstage: false), findsNothing);

    // 首次访问 Effects：同一帧内实例化（无占位闪烁）。
    // 用导航 key 而非图标定位：<600 底栏与左栏同时保活时图标会重复。
    await tester.tap(
      find.byKey(const ValueKey<String>('shell.railNav.effects')),
    );
    await tester.pump();
    expect(model.visiblePage.value, AppPage.effects);
    expect(find.byType(EffectsPage), findsOneWidget);
    expect(find.byType(VisualizerPage, skipOffstage: false), findsNothing);
    expect(find.byType(LiveprogPage, skipOffstage: false), findsNothing);
    expect(find.byType(PluginsPage, skipOffstage: false), findsNothing);
    expect(find.byType(ChainPage, skipOffstage: false), findsNothing);

    // 回首页再切回：仍复用同一实例（保活语义不因惰性化而丢失）
    await tester.tap(find.byKey(const ValueKey<String>('shell.railNav.home')));
    await tester.pump();
    // 保活比 Element 身份而非 widget 身份：widget 每帧重建是常态，
    // Element 被销毁重建才是保活失效（滚动位置/编辑草稿全丢）。
    // EffectsPage 本身无状态（StatelessWidget），不能用 tester.state。
    final effectsElement = tester.element(
      find.byType(EffectsPage, skipOffstage: false),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('shell.railNav.effects')),
    );
    await tester.pump();
    expect(
      identical(
        tester.element(find.byType(EffectsPage, skipOffstage: false)),
        effectsElement,
      ),
      isTrue,
      reason: '切页必须复用既有页面 Element，不得销毁重建',
    );
    // 未访问页始终没有实例
    expect(find.byType(VisualizerPage, skipOffstage: false), findsNothing);
  });

  testWidgets('ShellGate 只随连接态计数切换 fatal / shell', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    addTearDown(model.dispose);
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
    expect(find.byType(AppShell), findsOneWidget);

    // 连接态计数是 ShellGate 的唯一触发源（根层不再监听整份 AppModel）。
    model.setConn(EngineConn.fatal);
    await tester.pump();
    expect(find.byType(AppShell), findsNothing);

    model.setConn(EngineConn.connecting);
    await tester.pump();
    expect(find.byType(AppShell), findsOneWidget);
  });
}
