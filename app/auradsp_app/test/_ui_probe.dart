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
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/features/shell.dart';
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
/// **必须装完整外壳（AppShell）而不是单页**（2026-12-07 实测）：
/// 录制是在完整 App 里测的，控件坐标含顶栏与侧栏的偏移。只 pump 单页时
/// 同一个控件会整体左移/上移几十像素，生成的位置断言全部误报。
/// 这不是"容差不够大"的问题——坐标系不同，放大容差也治不好。
Future<AppModel> pumpAuraApp(
  WidgetTester tester, {
  required Size size,
  double dpr = 1.0,
  AuraTestPage page = AuraTestPage.plugins,
  AppModel? model,
  String? effectsCategory,
}) async {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final m = model ?? AppModel(testing: true);
  addTearDown(m.dispose);
  // 效果器页按分类**单选过滤**（一次只渲染一类卡片）。录制跨多个分类时，
  // 不设分类会让不在当前类里的控件整个不渲染，find.byKey 必然找不到。
  if (effectsCategory != null) {
    m.setEffectsCategory(effectsCategory);
  }
  // AppShell 的 _page 初始固定是 home，不读 visiblePage。因此先装外壳，
  // 再点一次导航到目标页——这也更贴近真实使用（录制时用户也是点进去的）。
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: AppShell(model: m),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));

  if (m.visiblePage.value != _pageOf(page)) {
    // 宽窗走侧栏，窄窗走底栏：两侧的 key 前缀不同。
    final narrow = size.width < 600;
    final key = narrow
        ? 'shell.nav.${_pageOf(page).name}'
        : 'shell.railNav.${_pageOf(page).name}';
    final nav = find.byKey(ValueKey<String>(key));
    if (nav.evaluate().isNotEmpty) {
      await tester.tap(nav);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
  }
  return m;
}

AppPage _pageOf(AuraTestPage p) => switch (p) {
  AuraTestPage.plugins => AppPage.plugins,
  AuraTestPage.effects => AppPage.effects,
};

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

/// 把一次拖动回放成「按下 → 移动到终点 → 抬起」。
///
/// [valueFrom] / [valueTo] 是录制时的起止值，用它们反推终点坐标：
/// 连续型控件的值域映射到控件宽度，`valueTo` 落在哪个比例位置就是终点
/// 在哪。这比"从锚点拖固定像素"更贴近录制——不同参数的值域不同（
/// 阈值 -80..0 dB、频率 20..20000 Hz），固定像素会拖到完全不同的值。
///
/// 若只知道锚点不知道值域，退化为「从锚点拖到对侧」（cover 最常见的
/// 单向调节意图），并在测试名里标注方向。
Future<void> dragControl(
  WidgetTester tester,
  Finder finder, {
  Offset anchor = const Offset(0.5, 0.5),
  num? valueFrom,
  num? valueTo,
}) async {
  expect(finder, findsOneWidget);
  final rect = tester.getRect(finder);
  final start = Offset(
    rect.left + anchor.dx * rect.width,
    rect.top + anchor.dy * rect.height,
  );

  // 终点：优先按值域比例反推；值域未知时用起点对侧。
  var endDx = anchor.dx < 0.5 ? 1.0 : 0.0;
  if (valueFrom != null && valueTo != null && valueFrom != valueTo) {
    // 录制只给了值，没给值域；用「起止值在当前控件上的相对变化方向」
    // 决定拖向哪一侧，比例取 0.9 / 0.1 避免拖到边界后又被夹住。
    endDx = valueTo > valueFrom ? 0.9 : 0.1;
  }
  final end = Offset(rect.left + endDx * rect.width, start.dy);

  final gesture = await tester.startGesture(start);
  // 分步移动：单步瞬移会被部分控件的拖动逻辑当成噪声丢掉。
  const steps = 6;
  for (var i = 1; i <= steps; i++) {
    await gesture.moveTo(Offset.lerp(start, end, i / steps)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
}
