// theme_system_test.dart — 配色方案体系回归（2026-12-27）
// 覆盖：多主题明暗/对比度、浅色 ColorScheme 完整映射、外观页“+”配色方案库、
// 选项选中态字重一致性（不因选中加粗）。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/visualizer_types.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_drawer_widgets.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('主题枚举明暗均衡且与调色板亮度一致', () {
    expect(AuraThemeId.values.length, 8);
    final light = AuraThemeId.values.where((id) => !id.palette.isDark).toList();
    final dark = AuraThemeId.values.where((id) => id.palette.isDark).toList();
    expect(light.length, 4);
    expect(dark.length, 4);
    for (final id in AuraThemeId.values) {
      expect(
        id.brightness,
        id.palette.isDark ? Brightness.dark : Brightness.light,
        reason: id.name,
      );
    }
  });

  test('所有主题 ColorScheme 轮廓/表面/变体色映射到调色板', () {
    for (final id in AuraThemeId.values) {
      final p = id.palette;
      final theme = buildAuraTheme(id);
      expect(theme.brightness, id.brightness, reason: id.name);
      expect(theme.colorScheme.outline, p.hairline, reason: id.name);
      expect(theme.colorScheme.outlineVariant, p.hairline, reason: id.name);
      expect(theme.colorScheme.onSurfaceVariant, p.textDim, reason: id.name);
      expect(theme.colorScheme.surface, p.panel, reason: id.name);
      expect(theme.colorScheme.onSurface, p.text, reason: id.name);
      expect(
        theme.colorScheme.surfaceContainerHighest,
        p.panelRaised,
        reason: id.name,
      );
    }
  });

  testWidgets('外观页“+”打开配色方案库并应用新主题', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    addTearDown(model.dispose);

    await tester.pumpWidget(
      AnimatedBuilder(
        animation: model,
        builder: (_, _) => MaterialApp(
          theme: withAuraExtension(
            buildAuraTheme(model.themeId),
            model.themeId.palette,
          ),
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: SettingsPage(model: model)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    expect(find.text('配色方案'), findsOneWidget);
    final plus = find.byKey(const ValueKey('settings.themeMore'));
    expect(plus, findsOneWidget);
    final titleRect = tester.getRect(find.text('配色方案'));
    final plusRect = tester.getRect(plus);
    expect(plusRect.left, greaterThan(titleRect.right),
        reason: '“+”应位于标题同行右侧');

    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(find.text('配色方案库'), findsOneWidget);
    for (final id in AuraThemeId.values) {
      expect(find.byKey(ValueKey('themeGallery.${id.name}')), findsOneWidget);
    }

    final weights = <FontWeight?>{};
    for (final id in AuraThemeId.values) {
      final card = find.byKey(ValueKey('themeGallery.${id.name}'));
      final style = tester.widget<AnimatedDefaultTextStyle>(
        find.descendant(
          of: card,
          matching: find.byType(AnimatedDefaultTextStyle),
        ),
      );
      weights.add(style.style.fontWeight);
    }
    expect(weights.length, 1, reason: '配色卡片名称字重应一致');

    await tester.tap(find.byKey(const ValueKey('themeGallery.tokyoNight')));
    await tester.pumpAndSettle();
    expect(model.themeId, AuraThemeId.tokyoNight);
    expect(find.text('配色方案库'), findsNothing);
    expect(find.byKey(const ValueKey('themeCard.tokyoNight')), findsOneWidget);
  });

  testWidgets('可视化色彩主题 chip 选中/未选中字重一致', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: withAuraExtension(
          buildAuraTheme(AuraThemeId.auraDark),
          auraDark,
        ),
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: VisualizerThemeChips(
            selectedTheme: VisualizerColorTheme.aurora,
            onSelected: (_) {},
          ),
        ),
      ),
    );
    final weights = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .map((chip) => chip.labelStyle?.fontWeight)
        .toSet();
    expect(weights.length, 1, reason: '主题 chip 字重不得随选中态变化');
  });

  testWidgets('AuraSegmented 选中/未选中字重一致', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: withAuraExtension(
          buildAuraTheme(AuraThemeId.auraDark),
          auraDark,
        ),
        home: Scaffold(
          body: AuraSegmented<String>(
            segments: const [
              AuraSegment('a', 'Alpha'),
              AuraSegment('b', 'Beta'),
            ],
            selected: 'a',
            onChanged: (_) {},
          ),
        ),
      ),
    );
    final weights = tester
        .widgetList<AnimatedDefaultTextStyle>(
          find.descendant(
            of: find.byType(AuraSegmented<String>),
            matching: find.byType(AnimatedDefaultTextStyle),
          ),
        )
        .map((w) => w.style.fontWeight)
        .toSet();
    expect(weights.length, 1, reason: '分段控件字重不得随选中态变化');
  });
}
