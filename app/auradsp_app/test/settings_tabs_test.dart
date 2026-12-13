// settings_tabs_test.dart — 五大分类标签页独立性与卡片归位验证
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SettingsPage(model: model)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('设置页五页切换、卡片归位与去偏好小字验证', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    addTearDown(model.dispose);

    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    // 1. 验证去“偏好”小字，仅显示页面主标题“设置”
    expect(find.text('偏好'), findsNothing);
    expect(find.text('设置'), findsOneWidget);

    // 2. 默认在“音频”页 (tab 1)（r44 版式：设备卡为输入与输出、
    // 声道数量+声道模式合并为声道卡、驱动卡置末）
    expect(find.text('处理方式'), findsOneWidget);
    expect(find.text('输入与输出'), findsOneWidget);
    expect(find.text('采样率'), findsOneWidget);
    expect(find.text('声道'), findsOneWidget);
    expect(find.text('驱动'), findsOneWidget);

    // 3. 切换到“外观”页 (tab 0)
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    expect(find.text('配色方案'), findsOneWidget);
    expect(find.text('语言'), findsOneWidget);
    expect(find.text('采样率'), findsNothing);
    expect(find.text('波形生成'), findsNothing);

    // 4. 切换到“系统”页 (tab 2)
    await tester.tap(find.text('系统'));
    await tester.pumpAndSettle();

    expect(find.text('引擎'), findsOneWidget);
    expect(find.text('会话与配置'), findsOneWidget);
    // 第三十六轮：引擎卡改出即时状态行，含一行只读「采样率」
    // （协商真值）；采样率设置卡本体仍只在音频页（声道数量/
    // 声道模式等设置项不出现在系统页）。
    expect(find.text('采样率'), findsOneWidget);
    expect(find.text('声道数量'), findsNothing);
    expect(find.text('波形生成'), findsNothing);

    // 5. 切换到“测试”页 (tab 3)
    await tester.tap(find.text('测试'));
    await tester.pumpAndSettle();

    // r44 测试页三段：波形生成 / 使用源测试 / 调试
    expect(find.text('波形生成'), findsOneWidget);
    expect(find.text('使用源测试'), findsOneWidget);
    expect(find.text('调试'), findsOneWidget);
    expect(find.text('正弦波'), findsOneWidget);
    expect(find.text('粉噪'), findsOneWidget);
    expect(find.text('未选择测试音频源'), findsOneWidget);
    expect(find.text('打开音频'), findsOneWidget);
    expect(find.text('调试模式（需重启）'), findsOneWidget);
    // 引擎信息不在测试页
    expect(find.text('引擎'), findsNothing);

    // 6. 切换到“关于”页 (tab 4，2026-11-09 新增)
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();

    expect(find.text('v0.1.0'), findsOneWidget);
    expect(find.text('AuraDSP Project'), findsOneWidget);
    expect(find.text('开源协议'), findsOneWidget);
    // 2026-12-04：参考项目首行改为「用途: 项目名」。
    expect(find.text('核心算法: JamesDSP (libjamesdsp)'), findsOneWidget);
    expect(find.text('波形生成'), findsNothing);
  });
}
