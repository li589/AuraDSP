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
import 'package:auradsp_app/features/chain_page.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/features/plugins_page.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/features/shell.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// 被测页面标识。settings 不是 AppPage：它由顶栏按钮以对话框打开。
enum AuraTestPage { plugins, effects, liveprog, chain, settings }

/// 把被测应用铺到指定视口与 dpr，只在场景开始时调用一次。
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
  String locale = 'zh',
  TargetPlatform? targetPlatform,
}) async {
  if (targetPlatform != null) {
    debugDefaultTargetPlatformOverride = targetPlatform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  }
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final m = model ?? AppModel(testing: true);
  addTearDown(m.dispose);
  // AppShell 的 _page 初始固定是 home，不读 visiblePage。因此先装外壳，
  // 再由 ensureAuraTestPage 点导航到目标页。
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: Locale(locale),
      theme: withAuraExtension(buildAuraTheme(AuraThemeId.auraDark), auraDark),
      home: AppShell(model: m),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await ensureAuraTestPage(
    tester,
    m,
    page: page,
    effectsCategory: effectsCategory,
  );
  return m;
}

/// 完整 switch；settings 没有对应的 AppPage，必须走对话框分支。
AppPage _pageOf(AuraTestPage p) => switch (p) {
  AuraTestPage.plugins => AppPage.plugins,
  AuraTestPage.effects => AppPage.effects,
  AuraTestPage.liveprog => AppPage.liveprog,
  AuraTestPage.chain => AppPage.chain,
  AuraTestPage.settings => throw ArgumentError.value(
    p,
    'page',
    'settings 是对话框而非 AppPage，请使用 ensureAuraTestPage',
  ),
};

Type _pageTypeOf(AuraTestPage p) => switch (p) {
  AuraTestPage.plugins => PluginsPage,
  AuraTestPage.effects => EffectsPage,
  AuraTestPage.liveprog => LiveprogPage,
  AuraTestPage.chain => ChainPage,
  AuraTestPage.settings => SettingsPage,
};

/// 在同一个 App 内切换到步骤所需页面，并设置效果器分类。
///
/// 不重建 AppModel、不重复注册 tearDown，因此前序步骤打开的开关等状态会
/// 保留。导航全部使用生产代码已有的稳定 ValueKey；入口不存在时显式失败，
/// 绝不静默停在原页让后续 finder 给出误导性的“控件不存在”。
Future<void> ensureAuraTestPage(
  WidgetTester tester,
  AppModel model, {
  required AuraTestPage page,
  String? effectsCategory,
}) async {
  // 分类是纯视图过滤；即使目标不是 effects 也允许按步骤值预设，返回 effects
  // 时即为正确状态。null 表示该步骤不指定分类，保持前序选择。
  if (effectsCategory != null && model.effectsCategory != effectsCategory) {
    model.setEffectsCategory(effectsCategory);
    await tester.pumpAndSettle();
  }

  if (page == AuraTestPage.settings) {
    if (find.byType(SettingsPage).evaluate().isEmpty) {
      final action = find.byKey(
        const ValueKey<String>('shell.topAction.settings'),
      );
      expect(
        action,
        findsOneWidget,
        reason: '设置入口 shell.topAction.settings 必须存在',
      );
      await tester.tap(action);
      await tester.pump();
      await tester.pumpAndSettle();
    }
    expect(
      find.byType(SettingsPage),
      findsOneWidget,
      reason: '点击设置后必须出现 SettingsPage',
    );
    return;
  }

  // 从设置对话框切到普通页前先关闭它；点击 barrier 比寻找不存在的关闭
  // 按钮更贴近真实操作，也不要求为测试修改生产 UI。
  if (find.byType(SettingsPage).evaluate().isNotEmpty) {
    await tester.tapAt(const Offset(2, 2));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsNothing);
  }

  final appPage = _pageOf(page);
  if (model.visiblePage.value != appPage) {
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    final narrow = width < 600;
    final candidates = <Finder>[
      if (narrow) ...[
        find.byKey(ValueKey<String>('shell.nav.${appPage.name}')),
        // 插件在窄屏不占底栏，只在顶栏提供入口。
        if (page == AuraTestPage.plugins)
          find.byKey(const ValueKey<String>('shell.topAction.plugins')),
      ] else
        find.byKey(ValueKey<String>('shell.railNav.${appPage.name}')),
    ];

    Finder? target;
    for (final candidate in candidates) {
      if (candidate.evaluate().isNotEmpty) {
        target = candidate;
        break;
      }
    }
    expect(
      target,
      isNotNull,
      reason:
          '找不到 ${appPage.name} 的导航入口（窄屏底栏/宽屏侧栏/'
          '插件顶栏均已尝试）',
    );
    await tester.ensureVisible(target!);
    await tester.tap(target);
    await tester.pump();
    await tester.pumpAndSettle();
  }

  // IndexedStack 会保留已访问页面，所以这里只断言目标 Stateful/Stateless
  // 页存在且当前可见页标记正确；离屏缓存本身也是树的一部分。
  expect(model.visiblePage.value, appPage, reason: '导航后 visiblePage 不匹配');
  expect(find.byType(_pageTypeOf(page)), findsOneWidget);
}

/// 断言控件相对视口的位置与录制值一致。
///
/// [expected] 是录制归一化后的比例矩形（0~1）。两种容差口径：
/// - `toleranceKind == 'rel'`：中心点误差 ≤ tolerance × 视口宽（跨分辨率）；
/// - `toleranceKind == 'px'`：中心点误差 ≤ tolerance 像素（同分辨率严格）。
///
/// 只比中心点与宽高，不逐边比较：布局的左右留白会随尺寸变化，逐边比
/// 会过度约束。中心 + 尺寸足以发现「控件挪到别处」或「被压扁」。
///
/// [expectedWidthPx] —— 录制当时控件的**绝对像素宽度**（2026-12-16 新增）。
///
/// 为什么需要它：控件几何可能随**前序步骤改变的状态**变化。典型例子是
/// 导航轨折叠（`shell.railToggle`）：折叠前 `railNav.effects` 宽 184px，
/// 折叠后只有 64px，中心点也随之左移。采集器记录的 `rel` 是「录制那一刻
/// 的比例值」，回放时如果状态已变，中心点断言会给出「横向偏移超限」这种
/// 误导性错误。传入 `expectedWidthPx` 后，先比对宽度：宽度明显不符即视为
/// 「布局状态与录制不同」，改用宽度相符的提示，避免把状态差异报成错位。
void expectRelRect(
  WidgetTester tester,
  Finder finder,
  Rect expected, {
  double tolerance = 0.02,
  String toleranceKind = 'rel',
  double? expectedWidthPx,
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

  // 2026-12-16：先用录制的绝对宽度判断「布局状态是否与录制一致」。
  // 宽度对不上说明前序步骤把布局改了（如导航轨折叠），此时中心点断言
  // 报「偏移超限」是误导——按更清晰的理由失败。
  if (expectedWidthPx != null && expectedWidthPx > 0) {
    final widthGap = (actual.width - expectedWidthPx).abs();
    if (widthGap > allowed * 2) {
      final suffix = reason == null ? '' : '（$reason）';
      fail('控件宽度与录制不符（布局状态被前序步骤改变）：'
          '录制宽 ${expectedWidthPx.toStringAsFixed(1)}px / 实测宽 '
          '${actual.width.toStringAsFixed(1)}px，差 '
          '${widthGap.toStringAsFixed(1)}px > 容差 '
          '${(allowed * 2).toStringAsFixed(1)}px。$suffix');
    }
  }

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

/// 读取参数绑定控件的当前模型值。
///
/// 生成测试只 import `_ui_probe.dart`；`getParamById` 是 `state.dart` 的
/// extension 成员，直接调用会因扩展不在作用域而编译失败，故由本库转出。
Object? readParamValue(AppModel model, String paramId) =>
    model.getParamById(paramId);

/// 设置参数绑定控件的模型值（生成测试回放录制初始状态用）。
void setParamValue(AppModel model, String paramId, Object? value) {
  model.setParamById(paramId, value);
}

/// 断言参数绑定控件操作后的模型值等于录制值。
///
/// 录制 `control.hit` 的 `value` 是操作后的值（开关是 `!value`，滑块是拖动
/// 终点值）。生成器只在步骤带 `param` 且录到值时产出本断言：点空/点错
/// 控件时模型值不会变，断言会失败，而不是只靠 `takeException()==null`。
/// 数值用 1e-6 容差比较（滑块经 step 吸附后为 6 位小数）。
void expectParamValue(
  AppModel model,
  String paramId,
  Object? expected, {
  String? reason,
}) {
  final actual = model.getParamById(paramId);
  if (expected is num) {
    expect(actual, isA<num>(), reason: reason);
    expect(
      (actual as num).toDouble(),
      closeTo(expected.toDouble(), 1e-6),
      reason: reason,
    );
  } else {
    expect(actual, expected, reason: reason);
  }
}

/// 断言参数绑定控件操作后模型值确实发生变化。
///
/// 用于没有录制值可比的步骤（例如滑块点击只录到命中值、没有可映射的终点，
/// 或旧录制缺 valueFrom/lastValue）：点空/点错控件时模型值不变，断言会失败。
void expectParamChanged(
  AppModel model,
  String paramId,
  Object? before, {
  String? reason,
}) {
  final after = model.getParamById(paramId);
  expect(after, isNot(equals(before)), reason: reason);
}

/// 按控件内的相对锚点点击。
///
/// 把页面主滚动设到 [offset] 像素（2026-12-16 滚动回放）。
///
/// 为什么需要：`DebugTrace.scroll` 记录了每次滚动停止时的 offset——
/// 滚动后所有控件的 `geo.rect` 都变成「滚动后的坐标」。回放时若不先
/// 重现这个滚动，后续每个 `expectRelRect` 都会错位那个滚动量。
///
/// 找的是 **PageScaffold 的页面主滚动**：垂直、`maxScrollExtent > 0` 的
/// `Scrollable`（跳过横向的与嵌套的 ScrollTrap 列表）。找不到就静默
/// 跳过（该页可能内容不足一屏、本来就滚不动）。
Future<void> applyPageScroll(WidgetTester tester, double offset) async {
  final scrollables = find.byType(Scrollable);
  for (final e in scrollables.evaluate()) {
    final state = (e as StatefulElement).state;
    if (state is! ScrollableState) continue;
    final pos = state.position;
    if (pos.axisDirection != AxisDirection.down &&
        pos.axisDirection != AxisDirection.up) {
      continue;
    }
    if (pos.maxScrollExtent <= 0) continue;
    pos.jumpTo(offset.clamp(0.0, pos.maxScrollExtent));
    await tester.pumpAndSettle();
    return;
  }
  // 页面没有可滚动的 Scrollable：记录说滚了，但当前没得滚（内容变了）。
  // 不抛错——滚动本身是“附加状态”，不该让整套回放红掉。
}

/// 按控件内的相对锚点点击（不走 `tapControl` 的中心）。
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
/// [valueFrom] / [valueTo] 是录制时的起止值，用它们反推起止坐标：
/// 找到真实 `Slider` 的轨道矩形（与 `_RenderSlider._trackRect` 同口径），
/// 再按 `ValueSlider.fractionForValue`（线性/对数）把值映射到轨道位置。
/// 这比"从锚点拖固定像素"更贴近录制——不同参数的值域不同（阈值
/// -80..0 dB、频率 20..20000 Hz），固定像素会拖到完全不同的值。
///
/// 若控件不是 `Slider` 或值域未知，退化为「从锚点拖到对侧」（cover 最常见
/// 的单向调节意图）。
Future<void> dragControl(
  WidgetTester tester,
  Finder finder, {
  Offset anchor = const Offset(0.5, 0.5),
  num? valueFrom,
  num? valueTo,
}) async {
  expect(finder, findsOneWidget);
  final rect = tester.getRect(finder);
  final sliderFinder = find.descendant(
    of: finder,
    matching: find.byType(Slider),
    matchRoot: true,
  );
  Offset start;
  Offset end;
  double? targetFraction;
  double Function()? currentFraction;
  double Function()? currentTrackWidth;
  double Function()? currentTrackLeft;
  double Function()? currentTrackRight;
  if (sliderFinder.evaluate().isNotEmpty) {
    final slider = tester.widget<Slider>(sliderFinder.first);
    final box = tester.renderObject<RenderBox>(sliderFinder.first);
    final context = tester.element(sliderFinder.first);
    final theme = SliderTheme.of(context);
    final trackShape = theme.trackShape ?? const RoundedRectSliderTrackShape();
    Rect trackRectNow() {
      final b = tester.renderObject<RenderBox>(sliderFinder.first);
      return trackShape.getPreferredRect(
        parentBox: b,
        sliderTheme: theme,
        isEnabled: false,
        isDiscrete: false,
      );
    }

    final trackRect = trackRectNow();
    final trackOrigin = box.localToGlobal(trackRect.topLeft);
    final trackCenterY = box.localToGlobal(trackRect.center).dy;
    final vsFinder = find.ancestor(
      of: sliderFinder,
      matching: find.byType(ValueSlider),
    );
    final valueSlider = vsFinder.evaluate().isEmpty
        ? null
        : tester.widget<ValueSlider>(vsFinder.first);
    double? fractionOf(num v) {
      if (valueSlider != null) {
        return valueSlider.fractionForValue(v.toDouble());
      }
      if (slider.max > slider.min) {
        return ((v.toDouble() - slider.min) / (slider.max - slider.min))
            .clamp(0.0, 1.0);
      }
      return null;
    }

    Offset pointAt(double f) => Offset(
      trackOrigin.dx + f * trackRect.width,
      trackCenterY,
    );

    final startFraction = valueFrom == null ? null : fractionOf(valueFrom);
    final endFraction = valueTo == null ? null : fractionOf(valueTo);
    start = startFraction != null
        ? pointAt(startFraction)
        : Offset(
            rect.left + anchor.dx * rect.width,
            rect.top + anchor.dy * rect.height,
          );
    if (endFraction != null) {
      end = pointAt(endFraction);
      targetFraction = endFraction;
      currentFraction = () {
        final s = tester.widget<Slider>(sliderFinder.first);
        if (s.max > s.min) {
          return ((s.value - s.min) / (s.max - s.min)).clamp(0.0, 1.0);
        }
        return 0.0;
      };
      currentTrackWidth = () => trackRectNow().width;
      currentTrackLeft = () {
        final b = tester.renderObject<RenderBox>(sliderFinder.first);
        return b.localToGlobal(trackRectNow().topLeft).dx;
      };
      currentTrackRight = () {
        final b = tester.renderObject<RenderBox>(sliderFinder.first);
        return b.localToGlobal(trackRectNow().topRight).dx;
      };
    } else {
      var endDx = anchor.dx < 0.5 ? 1.0 : 0.0;
      if (valueFrom != null && valueTo != null && valueFrom != valueTo) {
        endDx = valueTo > valueFrom ? 0.9 : 0.1;
      }
      end = Offset(rect.left + endDx * rect.width, start.dy);
    }
  } else {
    start = Offset(
      rect.left + anchor.dx * rect.width,
      rect.top + anchor.dy * rect.height,
    );
    var endDx = anchor.dx < 0.5 ? 1.0 : 0.0;
    if (valueFrom != null && valueTo != null && valueFrom != valueTo) {
      endDx = valueTo > valueFrom ? 0.9 : 0.1;
    }
    end = Offset(rect.left + endDx * rect.width, start.dy);
  }

  final gesture = await tester.startGesture(start);
  if (targetFraction != null &&
      currentFraction != null &&
      currentTrackWidth != null &&
      currentTrackLeft != null &&
      currentTrackRight != null) {
    // 目标值已知：按当前轨道宽度闭环修正。滑块读数宽度可能随数值变化
    // （如 "80 Hz" → "100 Hz"），轨道宽度在拖动中途会变，固定终点会偏。
    var pointer = start;
    final width0 = currentTrackWidth();
    final delta0 = (targetFraction - currentFraction()) * width0;
    if (delta0.abs() < 20.0) {
      final dir = targetFraction >= currentFraction() ? 1.0 : -1.0;
      final nextX = (pointer.dx + dir * 20.0)
          .clamp(currentTrackLeft(), currentTrackRight());
      if ((nextX - pointer.dx).abs() > 0.01) {
        pointer = Offset(nextX, pointer.dy);
        await gesture.moveTo(pointer);
        await tester.pump(const Duration(milliseconds: 16));
      }
    }
    for (var i = 0; i < 4; i++) {
      final width = currentTrackWidth();
      final remaining = targetFraction - currentFraction();
      if (remaining.abs() * width < 0.25) break;
      final nextX = (pointer.dx + remaining * width)
          .clamp(currentTrackLeft(), currentTrackRight());
      if ((nextX - pointer.dx).abs() < 0.01) break;
      pointer = Offset(nextX, pointer.dy);
      await gesture.moveTo(pointer);
      await tester.pump(const Duration(milliseconds: 16));
    }
  } else {
    // 分步移动：单步瞬移会被部分控件的拖动逻辑当成噪声丢掉。
    const steps = 6;
    for (var i = 1; i <= steps; i++) {
      await gesture.moveTo(Offset.lerp(start, end, i / steps)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
  }
  await gesture.up();
  await tester.pumpAndSettle();
}
