/*
 * _ui_probe.dart — 生成式 UI 测试的运行时辅助（2026-12-07）
 *
 * 生成的用例只调用这里的函数，不直接拼装测试环境。这样：
 *   1. 断言口径（容差怎么算、坐标怎么归一）集中在一处，改口径不用重生成；
 *   2. 生成的 dart 保持声明式、易读；
 *   3. 生成器不必知道视口与 dpr 的换算细节。
 *
 * 这是**库文件**，不是测试：`flutter test` 不会把它当用例跑。
 */
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/plugins_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 被测页面标识。录制时的 `section` 决定用哪个页面，缺省回落到插件页。
enum AuraTestPage { plugins, effects }

/// 把被测应用铺到指定视口与 dpr，并等待稳定。
///
/// [size] 是**逻辑**像素。Flutter 测试的 `physicalSize` 是物理像素，
/// 因此按 dpr 换算——与录制时 §5.1 的换算口径保持一致。
///
/// [page] 决定加载哪一页；[model] 可注入预制数据（如插件列表）。
Future<AppModel> pumpAuraApp(
  WidgetTester tester, {
  required Size size,
  double dpr = 1.0,
  AuraTestPage page = AuraTestPage.plugins,
  AppModel? model,
}) async {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final m = model ?? AppModel(testing: true);
  final pageWidget = switch (page) {
    AuraTestPage.plugins => PluginsPage(model: m),
    AuraTestPage.effects => EffectsPage(model: m),
  };

  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: pageWidget),
    ),
  );
  await tester.pumpAndSettle();
  return m;
}

/// 断言控件相对视口的位置与录制值一致。
///
/// [expected] 是录制归一化后的比例矩形（0~1）。两种容差口径：
/// - `toleranceKind == 'rel'`：中心点误差 ≤ tolerance × 视口宽（跨分辨率）；
/// - `toleranceKind == 'px'`：中心点误差 ≤ tolerance 像素（同分辨率严格）。
///
/// 只比中心点与宽高，不逐边比较：布局的左右留白会随尺寸变化，逐边比
/// 会过度约束。中心 + 尺寸足以发现「控件挪到别处」或「被压扁」。
void expectRelRect(
  WidgetTester tester,
  Finder finder,
  Rect expected, {
  double tolerance = 0.02,
  String toleranceKind = 'rel',
  String? reason,
}) {
  expect(finder, findsOneWidget, reason: reason);
  final actual = tester.getRect(finder);
  final vp = tester.view.physicalSize / tester.view.devicePixelRatio;

  final expLeft = expected.left * vp.width;
  final expTop = expected.top * vp.height;
  final expW = expected.width * vp.width;
  final expH = expected.height * vp.height;
  final expCenter = Offset(expLeft + expW / 2, expTop + expH / 2);

  final allowed = toleranceKind == 'px' ? tolerance : tolerance * vp.width;
  final dx = (actual.center.dx - expCenter.dx).abs();
  final dy = (actual.center.dy - expCenter.dy).abs();
  final dw = (actual.width - expW).abs();
  final dh = (actual.height - expH).abs();

  final detail =
      '期望中心 (${expCenter.dx.toStringAsFixed(1)}, '
      '${expCenter.dy.toStringAsFixed(1)}) / 实测 '
      '(${actual.center.dx.toStringAsFixed(1)}, '
      '${actual.center.dy.toStringAsFixed(1)})，'
      '容差 ${allowed.toStringAsFixed(1)}';

  expect(dx, lessThanOrEqualTo(allowed), reason: '横向偏移超限：$detail');
  expect(dy, lessThanOrEqualTo(allowed), reason: '纵向偏移超限：$detail');
  // 尺寸容差放宽一倍：文字变化会让控件自然伸缩，不该判为错位。
  expect(dw, lessThanOrEqualTo(allowed * 2), reason: '宽度偏离：$detail');
  expect(dh, lessThanOrEqualTo(allowed * 2), reason: '高度偏离：$detail');
}

/// 按控件内的相对锚点点击。
///
/// 为什么不用 `tester.tap(finder)`：那个点中心。滑块、进度条这类控件，
/// 点左侧还是右侧得到的值完全不同——录制时点哪就要点哪，否则回放产生
/// 的参数值与录制不一致。
Future<void> tapControl(
  WidgetTester tester,
  Finder finder, {
  Offset? anchor,
}) async {
  expect(finder, findsOneWidget);
  final rect = tester.getRect(finder);
  final point = anchor == null
      ? rect.center
      : Offset(
          rect.left + anchor.dx * rect.width,
          rect.top + anchor.dy * rect.height,
        );
  await tester.tapAt(point);
  await tester.pumpAndSettle();
}
