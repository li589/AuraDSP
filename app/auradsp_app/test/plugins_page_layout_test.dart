/*
 * plugins_page_layout_test.dart — 插件页窄宽度布局回归（2026-10-28）。
 *
 * 用户实测：窗口横向拉很窄时，顶部四个插槽的文字溢出插槽边界。
 * 现行为：槽宽 < 150 时退化为「大圈号居中」（不再渲染文字列）。
 * 本测试在窄视口下渲染整页，断言无布局溢出异常。
 */
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/plugins_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: PluginsPage(model: model)),
    );

void main() {
  testWidgets('窄视口（560px）插槽条紧凑化且无溢出', (tester) async {
    tester.view.physicalSize = const Size(560, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: '窄宽度不应出现布局溢出');
  });

  testWidgets('宽视口（1280px）保留完整插槽标签', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // 宽屏仍显示文字标签（Slot 1..4）
    expect(find.textContaining('Slot 1'), findsWidgets);
  });

  testWidgets('加载插件后 Hero 不再因 Wrap 内 Spacer 变灰块', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    model.pluginManager.onPluginSlotLoaded(
      0,
      r'C:\Fake\Auto-Tune EFX+.vst3',
      1,
      {
        'hasActive': true,
        'bypassed': true,
        'latency': 2780,
        'remoteMode': true,
        'plugin': {
          'id': 'fake-vst3',
          'name': 'Auto-Tune EFX+',
          'vendor': 'Antares',
          'version': '10.0.4',
          'category': 'Audio Module Class',
          'format': 'VST3',
          'path': r'C:\Fake\Auto-Tune EFX+.vst3',
          'isCompatible': true,
          'errorMessage': '',
        },
      },
      3,
    );

    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    // 回归：stage 行曾把 Spacer 放进 Wrap，插件加载后触发
    // WrapParentData/FlexParentData 异常，release 下显示为一大块灰。
    expect(tester.takeException(), isNull,
        reason: '加载插件后 Hero 不得因 Wrap 内 Spacer 抛类型错误');
    expect(find.textContaining('Auto-Tune EFX+'), findsWidgets);
    // 布局诉求：stage 组在左，A/B 预设条在右（宽屏 Row）。
    final stageLabel = find.text('Signal-chain insert stage:');
    expect(stageLabel, findsOneWidget);
    expect(tester.getTopLeft(stageLabel).dx, lessThan(250),
        reason: '信号链插入阶段应左对齐');
    final abA = find.text('A');
    expect(abA, findsWidgets);
    expect(tester.getTopLeft(abA.last).dx, greaterThan(800),
        reason: 'A/B 预设条应右对齐');
  });
}
