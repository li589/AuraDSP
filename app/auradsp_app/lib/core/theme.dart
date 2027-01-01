/*
 * theme.dart — AuraDSP 多主题（真相源：app/auradsp_app/design/tokens/aura.tokens.json）
 *
 * 设计原则（docs/APP-架构与设计方案.md §7）：
 *   - 扁平但有不平：层次靠明度阶梯 + 1px hairline，禁用阴影堆叠
 *   - 小圆角 6/10/14，禁止全胶囊
 *   - Display 中文用得意黑（AuraDisplayCJK），拉丁用 Bricolage Grotesque（AuraDisplay）
 *   - 正文/控件用系统黑体（雅黑/Noto），**绝不**用得意黑——斜切海报体只服务标题
 *   - 数值读数一律 AuraMono + tabular figures
 */
import 'package:material_ui/material_ui.dart';

import '../l10n/gen/app_localizations.dart';
import 'tokens.g.dart';

class AuraPalette {
  final Color bg, panel, panelRaised, hairline, text, textDim;
  final Color accent, accentContrast, accent2;
  final Color success, warning, error;
  final Color vizSpectrum, vizGrid;

  const AuraPalette({
    required this.bg,
    required this.panel,
    required this.panelRaised,
    required this.hairline,
    required this.text,
    required this.textDim,
    required this.accent,
    required this.accentContrast,
    required this.accent2,
    required this.success,
    required this.warning,
    required this.error,
    required this.vizSpectrum,
    required this.vizGrid,
  });

  /// 深色底主题（用于判断氛围层强度）
  bool get isDark => bg.computeLuminance() < 0.2;
}

const auraDark = AuraPalette(
  bg: TokColor.auraDarkBg,
  panel: TokColor.auraDarkPanel,
  panelRaised: TokColor.auraDarkPanelRaised,
  hairline: TokColor.auraDarkHairline,
  text: TokColor.auraDarkText,
  textDim: TokColor.auraDarkTextDim,
  accent: TokColor.auraDarkAccent, // 强调：选中/激活/频谱（深色底荧光绿；与 error 正红系色相分离）
  accentContrast: TokColor.auraDarkAccentContrast,
  accent2: TokColor.auraDarkAccent2,
  success: TokColor.auraDarkSuccess,
  warning: TokColor.auraDarkWarning,
  error: TokColor.auraDarkError,
  vizSpectrum: TokColor.auraDarkVizSpectrum,
  vizGrid: TokColor.auraDarkVizGrid,
);

const auraLight = AuraPalette(
  bg: TokColor.auraLightBg,
  panel: TokColor.auraLightPanel,
  panelRaised: TokColor.auraLightPanelRaised,
  hairline: TokColor.auraLightHairline,
  text: TokColor.auraLightText,
  textDim: TokColor.auraLightTextDim,
  accent: TokColor.auraLightAccent, // 强调：选中/激活（浅色底深橄榄石灰，与 error 暗红跨色相分离；白底对比 4.97，同系深色主题荧光绿的明度适配）
  accentContrast: TokColor.auraLightAccentContrast,
  accent2: TokColor.auraLightAccent2,
  success: TokColor.auraLightSuccess,
  warning: TokColor.auraLightWarning,
  error: TokColor.auraLightError,
  vizSpectrum: TokColor.auraLightVizSpectrum,
  vizGrid: TokColor.auraLightVizGrid,
);

const aurora = AuraPalette(
  bg: TokColor.auroraBg,
  panel: TokColor.auroraPanel,
  panelRaised: TokColor.auroraPanelRaised,
  hairline: TokColor.auroraHairline,
  text: TokColor.auroraText,
  textDim: TokColor.auroraTextDim,
  accent: TokColor.auroraAccent, // 强调：选中/激活/频谱（深海底青；accent2 品红仅作第二点缀，不承载状态语义）
  accentContrast: TokColor.auroraAccentContrast,
  accent2: TokColor.auroraAccent2,
  success: TokColor.auroraSuccess,
  warning: TokColor.auroraWarning,
  error: TokColor.auroraError,
  vizSpectrum: TokColor.auroraVizSpectrum,
  vizGrid: TokColor.auroraVizGrid,
);

const mist = AuraPalette(
  bg: TokColor.mistBg,
  panel: TokColor.mistPanel,
  panelRaised: TokColor.mistPanelRaised,
  hairline: TokColor.mistHairline,
  text: TokColor.mistText,
  textDim: TokColor.mistTextDim,
  accent: TokColor.mistAccent,
  accentContrast: TokColor.mistAccentContrast,
  accent2: TokColor.mistAccent2,
  success: TokColor.mistSuccess,
  warning: TokColor.mistWarning,
  error: TokColor.mistError,
  vizSpectrum: TokColor.mistVizSpectrum,
  vizGrid: TokColor.mistVizGrid,
);

const paper = AuraPalette(
  bg: TokColor.paperBg,
  panel: TokColor.paperPanel,
  panelRaised: TokColor.paperPanelRaised,
  hairline: TokColor.paperHairline,
  text: TokColor.paperText,
  textDim: TokColor.paperTextDim,
  accent: TokColor.paperAccent,
  accentContrast: TokColor.paperAccentContrast,
  accent2: TokColor.paperAccent2,
  success: TokColor.paperSuccess,
  warning: TokColor.paperWarning,
  error: TokColor.paperError,
  vizSpectrum: TokColor.paperVizSpectrum,
  vizGrid: TokColor.paperVizGrid,
);

const nord = AuraPalette(
  bg: TokColor.nordBg,
  panel: TokColor.nordPanel,
  panelRaised: TokColor.nordPanelRaised,
  hairline: TokColor.nordHairline,
  text: TokColor.nordText,
  textDim: TokColor.nordTextDim,
  accent: TokColor.nordAccent,
  accentContrast: TokColor.nordAccentContrast,
  accent2: TokColor.nordAccent2,
  success: TokColor.nordSuccess,
  warning: TokColor.nordWarning,
  error: TokColor.nordError,
  vizSpectrum: TokColor.nordVizSpectrum,
  vizGrid: TokColor.nordVizGrid,
);

const tokyoNight = AuraPalette(
  bg: TokColor.tokyoNightBg,
  panel: TokColor.tokyoNightPanel,
  panelRaised: TokColor.tokyoNightPanelRaised,
  hairline: TokColor.tokyoNightHairline,
  text: TokColor.tokyoNightText,
  textDim: TokColor.tokyoNightTextDim,
  accent: TokColor.tokyoNightAccent,
  accentContrast: TokColor.tokyoNightAccentContrast,
  accent2: TokColor.tokyoNightAccent2,
  success: TokColor.tokyoNightSuccess,
  warning: TokColor.tokyoNightWarning,
  error: TokColor.tokyoNightError,
  vizSpectrum: TokColor.tokyoNightVizSpectrum,
  vizGrid: TokColor.tokyoNightVizGrid,
);

const rosePine = AuraPalette(
  bg: TokColor.rosePineBg,
  panel: TokColor.rosePinePanel,
  panelRaised: TokColor.rosePinePanelRaised,
  hairline: TokColor.rosePineHairline,
  text: TokColor.rosePineText,
  textDim: TokColor.rosePineTextDim,
  accent: TokColor.rosePineAccent,
  accentContrast: TokColor.rosePineAccentContrast,
  accent2: TokColor.rosePineAccent2,
  success: TokColor.rosePineSuccess,
  warning: TokColor.rosePineWarning,
  error: TokColor.rosePineError,
  vizSpectrum: TokColor.rosePineVizSpectrum,
  vizGrid: TokColor.rosePineVizGrid,
);

enum AuraThemeId {
  auraDark,
  auraLight,
  aurora,
  mist,
  paper,
  nord,
  tokyoNight,
  rosePine,
}

extension AuraThemeIdX on AuraThemeId {
  AuraPalette get palette {
    switch (this) {
      case AuraThemeId.auraDark:
        return auraDark;
      case AuraThemeId.auraLight:
        return auraLight;
      case AuraThemeId.aurora:
        return aurora;
      case AuraThemeId.mist:
        return mist;
      case AuraThemeId.paper:
        return paper;
      case AuraThemeId.nord:
        return nord;
      case AuraThemeId.tokyoNight:
        return tokyoNight;
      case AuraThemeId.rosePine:
        return rosePine;
    }
  }

  Brightness get brightness =>
      palette.isDark ? Brightness.dark : Brightness.light;
}

extension AuraThemeIdL10n on AuraThemeId {
  String labelOf(AppLocalizations l) => switch (this) {
    AuraThemeId.auraDark => l.themeAuraDark,
    AuraThemeId.auraLight => l.themeAuraLight,
    AuraThemeId.aurora => l.themeAurora,
    AuraThemeId.mist => l.themeMist,
    AuraThemeId.paper => l.themePaper,
    AuraThemeId.nord => l.themeNord,
    AuraThemeId.tokyoNight => l.themeTokyoNight,
    AuraThemeId.rosePine => l.themeRosePine,
  };
}

class AuraRadius {
  static const xs = TokRadius.xs, sm = TokRadius.sm,
      md = TokRadius.md, lg = TokRadius.lg;
}

/* ---- 字体族分工 ---- */

/// 正文/控件的中文回退：系统黑体，可读性优先
const kBodyCjkFallback = <String>[
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'Noto Sans SC',
  'PingFang SC',
  'Segoe UI',
];

/// 标题/品牌的中文回退：得意黑（斜切海报体）
const kDisplayCjkFallback = <String>['AuraDisplayCJK', 'Microsoft YaHei UI'];

/// 等宽回退
const kMonoFallback = <String>['AuraMono', 'Consolas', 'Cascadia Mono'];

ThemeData buildAuraTheme(AuraThemeId id) {
  final p = id.palette;

  TextStyle display({double size = 26, double? height, double spacing = -0.2}) =>
      TextStyle(
        fontFamily: 'AuraDisplay',
        fontFamilyFallback: kDisplayCjkFallback,
        fontSize: size,
        height: height,
        fontWeight: FontWeight.w700,
        letterSpacing: spacing,
        color: p.text,
      );

  TextStyle text(double size, {FontWeight w = FontWeight.w400, Color? color, double? height}) =>
      TextStyle(
        fontSize: size,
        fontWeight: w,
        height: height,
        color: color ?? p.text,
      );

  return ThemeData(
    useMaterial3: true,
    brightness: id.brightness,
    scaffoldBackgroundColor: p.bg,
    canvasColor: p.bg,
    splashFactory: InkRipple.splashFactory,
    // 全局默认字体走「拉丁 Bricolage + 中文系统黑体」，保证正文可读
    fontFamily: 'AuraDisplay',
    fontFamilyFallback: kBodyCjkFallback,
    colorScheme: ColorScheme(
      brightness: id.brightness,
      primary: p.accent,
      onPrimary: p.accentContrast,
      primaryContainer: Color.alphaBlend(
        p.accent.withValues(alpha: 0.16),
        p.panel,
      ),
      onPrimaryContainer: p.text,
      secondary: p.accent2,
      onSecondary: p.accentContrast,
      secondaryContainer: Color.alphaBlend(
        p.accent2.withValues(alpha: 0.16),
        p.panel,
      ),
      onSecondaryContainer: p.text,
      tertiary: p.success,
      onTertiary: p.accentContrast,
      error: p.error,
      onError: p.accentContrast,
      errorContainer: Color.alphaBlend(
        p.error.withValues(alpha: 0.16),
        p.panel,
      ),
      onErrorContainer: p.text,
      surface: p.panel,
      onSurface: p.text,
      surfaceDim: p.bg,
      surfaceBright: p.panelRaised,
      surfaceContainerLowest: p.panel,
      surfaceContainerLow: p.panel,
      surfaceContainer: p.panel,
      surfaceContainerHigh: p.panelRaised,
      surfaceContainerHighest: p.panelRaised,
      onSurfaceVariant: p.textDim,
      outline: p.hairline,
      outlineVariant: p.hairline,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: p.text,
      onInverseSurface: p.panel,
      inversePrimary: p.accent,
      surfaceTint: p.accent,
    ),
    dividerColor: p.hairline,
    dividerTheme: DividerThemeData(color: p.hairline, thickness: 1, space: 1),
    textTheme: TextTheme(
      displayLarge: display(size: 40, height: 1.05, spacing: -0.6),
      displayMedium: display(size: 32, height: 1.08, spacing: -0.4),
      displaySmall: display(size: 26, height: 1.1),
      headlineMedium: display(size: 22, height: 1.15),
      titleLarge: text(17, w: FontWeight.w600),
      titleMedium: text(15, w: FontWeight.w600),
      titleSmall: text(13, w: FontWeight.w600),
      bodyLarge: text(14, height: 1.45),
      bodyMedium: text(13, height: 1.45),
      bodySmall: text(12, color: p.textDim, height: 1.5),
      labelLarge: text(13, w: FontWeight.w600, height: 1.2),
      labelMedium: text(12, w: FontWeight.w500, height: 1.2),
      labelSmall: TextStyle(
        fontFamily: 'AuraMono',
        fontFamilyFallback: kMonoFallback,
        fontSize: 11,
        letterSpacing: 1.6,
        fontWeight: FontWeight.w500,
        color: p.textDim,
      ),
    ),
    cardTheme: CardThemeData(
      color: p.panel,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AuraRadius.md),
        side: BorderSide(color: p.hairline, width: 1),
      ),
      margin: EdgeInsets.zero,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: p.accent,
      inactiveTrackColor: p.hairline,
      secondaryActiveTrackColor: p.accent.withValues(alpha: 0.3),
      thumbColor: p.accent,
      overlayColor: p.accent.withValues(alpha: 0.12),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      // UX-X-09：overlay 即拖拽命中半径，22 → 直径 44 达触控标准（视觉 thumb 不变）。
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
      trackShape: const RoundedRectSliderTrackShape(),
      showValueIndicator: ShowValueIndicator.never,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? p.accentContrast : p.textDim),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? p.accent : p.hairline),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.transparent,
      selectedColor: p.accent,
      side: BorderSide(color: p.hairline),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AuraRadius.sm)),
      labelStyle: text(12.5),
      secondaryLabelStyle: text(12.5, color: p.accentContrast,
          w: FontWeight.w600),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      showCheckmark: false,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: p.bg,
      indicatorColor: p.accent.withValues(alpha: 0.14),
      selectedIconTheme: IconThemeData(color: p.accent),
      unselectedIconTheme: IconThemeData(color: p.textDim),
      selectedLabelTextStyle: TextStyle(color: p.text, fontWeight: FontWeight.w500),
      unselectedLabelTextStyle: TextStyle(color: p.textDim, fontWeight: FontWeight.w500),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraRadius.sm))),
        side: WidgetStatePropertyAll(BorderSide(color: p.hairline)),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
        backgroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? p.accent : Colors.transparent),
        foregroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? p.accentContrast : p.textDim),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        elevation: const WidgetStatePropertyAll(0),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraRadius.md))),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 18, vertical: 14)),
        textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, letterSpacing: 0.3)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraRadius.sm))),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraRadius.sm))),
        iconSize: const WidgetStatePropertyAll(18),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(8),
      radius: const Radius.circular(4),
      crossAxisMargin: 2,
      mainAxisMargin: 2,
      thumbColor: WidgetStateProperty.resolveWith((s) => s
              .contains(WidgetState.hovered)
          ? p.textDim.withValues(alpha: 0.55)
          : p.textDim.withValues(alpha: 0.26)),
      trackColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.panelRaised,
      contentTextStyle: text(13, height: 1.5),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AuraRadius.md),
        side: BorderSide(color: p.hairline),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 420),
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline),
      ),
      textStyle: text(12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
  );
}

/// A-08（2026-12-30）：手机窄屏（<600）Material 控件紧凑档。
///
/// 真机反馈窄屏控件纵向过大：主题层统一收紧 Material 按钮/图标按钮的
/// 垂直内边距与最小高度，并启用 compact 密度 + shrinkWrap 命中盒；
/// 自定义 Aura 控件由 [AuraTouchTargets.narrowMin] 单独收口。
ThemeData withAuraCompactDensity(ThemeData base) {
  const btnPad = WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  );
  const btnMin = WidgetStatePropertyAll(Size(0, 34));
  const outlinedPad = WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 10, vertical: 7),
  );
  const outlinedMin = WidgetStatePropertyAll(Size(0, 34));
  const textPad = WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  );
  const textMin = WidgetStatePropertyAll(Size(0, 32));
  const iconMin = WidgetStatePropertyAll(Size(40, 40));
  const iconPad = WidgetStatePropertyAll(EdgeInsets.all(8));
  return base.copyWith(
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    filledButtonTheme: FilledButtonThemeData(
      style: (base.filledButtonTheme.style ?? const ButtonStyle()).copyWith(
        padding: btnPad,
        minimumSize: btnMin,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: (base.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
        padding: outlinedPad,
        minimumSize: outlinedMin,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: (base.textButtonTheme.style ?? const ButtonStyle()).copyWith(
        padding: textPad,
        minimumSize: textMin,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: (base.iconButtonTheme.style ?? const ButtonStyle()).copyWith(
        minimumSize: iconMin,
        padding: iconPad,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: (base.segmentedButtonTheme.style ?? const ButtonStyle())
          .copyWith(
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            ),
          ),
    ),
  );
}

/* 等宽数值读数样式（tabular figures 对齐网格） */
TextStyle monoOf(AuraPalette p, {double size = 13, Color? color}) => TextStyle(
      fontFamily: 'AuraMono',
      fontFamilyFallback: kMonoFallback,
      fontSize: size,
      color: color ?? p.text,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
