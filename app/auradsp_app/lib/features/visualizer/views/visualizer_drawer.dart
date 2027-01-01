import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/design.dart';
import '../../../core/theme.dart';
import '../../../core/ui_helpers.dart';
import '../../../ui/aura_choice_dialog.dart';
import '../../effects_page.dart' show ValueSlider;
import '../models/visualizer_types.dart';
import 'visualizer_drawer_widgets.dart';

/// 可视化高级参数调节侧边抽屉面板
///
/// 所有文案经 l10n（zh/en/ja），布局随窗口宽度自适应，底栏出厂复位按钮水平居中。
class VisualizerConfigDrawer extends StatelessWidget {
  final VisualizerConfig config;
  final ValueChanged<VisualizerConfig> onConfigChanged;
  final VoidCallback onClose;
  final VoidCallback onResetToDefaults;

  /// 设置范围（2026-11-23）：false = 全局设置，true = 当前预设
  /// （当前风格的单独覆盖）。切换只改写入口，不改当前显示值。
  final bool scopePreset;
  final ValueChanged<bool>? onScopeChanged;
  final bool hasStyleOverride;

  /// 2026-12-17：阻塞选择框拦截返回键时的轻提示（经宿主 postNotice →
  /// NoticeHost，不再对话框内自 showSnackBar）。
  final void Function()? onBlockedPop;

  const VisualizerConfigDrawer({
    super.key,
    required this.config,
    required this.onConfigChanged,
    required this.onClose,
    required this.onResetToDefaults,
    this.scopePreset = false,
    this.onScopeChanged,
    this.hasStyleOverride = false,
    this.onBlockedPop,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    // 桌面保持 320 逻辑像素；窄屏按 90% 宽度收缩，避免手机端溢出
    final drawerWidth = math.min(320.0, MediaQuery.sizeOf(context).width * 0.9);
    // A-08：手机窄屏压缩抽屉按钮/选项/开关纵向尺寸与间距。
    final compactTouch = context.usesTouchInput && context.isMobile;

    return Container(
      width: drawerWidth,
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: const BorderRadius.horizontal(
          left: Radius.circular(AuraRadius.lg),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 28,
            offset: const Offset(-8, 0),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        left: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 抽屉顶栏
            Container(
              padding: EdgeInsets.fromLTRB(
                16,
                compactTouch ? 10 : 14,
                12,
                compactTouch ? 10 : 14,
              ),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: p.hairline, width: 1)),
              ),
              child: Row(
                children: [
                  Icon(Icons.tune_rounded, size: 18, color: p.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l.visualizerDrawerTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: p.text,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    color: p.textDim,
                    visualDensity: VisualDensity.compact,
                    tooltip: l.visualizerDrawerCloseTip,
                    onPressed: onClose,
                  ),
                ],
              ),
            ),

            // 参数列表
            Expanded(
              child: ListView(
                padding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: compactTouch ? 8 : 12,
                ),
                children: [
                  // 0. 设置范围切换（2026-11-23 user 裁定）：全局
                  // 设置 / 当前预设两档分别记忆。预设档编辑写入
                  // 当前风格覆盖表；尚无覆盖时明示沿用全局。
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: compactTouch ? 32 : null,
                          child: SegmentedButton<bool>(
                          segments: [
                            ButtonSegment(
                              value: false,
                              label: Text(l.visualizerScopeGlobal),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text(l.visualizerScopePreset),
                            ),
                          ],
                          selected: {scopePreset},
                          // UX-VIZ-09：触屏恢复标准密度/命中区；A-08 手机
                          // 窄屏用 compact/shrinkWrap 收紧纵向。
                          style: ButtonStyle(
                            visualDensity: compactTouch
                                ? VisualDensity.compact
                                : (context.usesTouchInput
                                    ? VisualDensity.standard
                                    : VisualDensity.compact),
                            tapTargetSize:
                                (compactTouch || !context.usesTouchInput)
                                    ? MaterialTapTargetSize.shrinkWrap
                                    : MaterialTapTargetSize.padded,
                            minimumSize: compactTouch
                                ? WidgetStateProperty.all(
                                    const Size(0, 32))
                                : null,
                            padding: compactTouch
                                ? WidgetStateProperty.all(
                                    const EdgeInsets.symmetric(horizontal: 8))
                                : null,
                          ),
                          onSelectionChanged: (val) =>
                              onScopeChanged?.call(val.first),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (scopePreset) ...[
                    const SizedBox(height: 8),
                    Text(
                      hasStyleOverride
                          ? l.visualizerScopePresetActive
                          : l.visualizerScopePresetInherit,
                      style: labelOf(p, size: 11, color: p.textDim),
                    ),
                  ],
                  SizedBox(height: compactTouch ? 10 : 16),

                  // 1. 色彩主题选择
                  VisualizerDrawerSectionTitle(
                    title: l.visualizerSectionPalette,
                    info: l.visualizerSectionPaletteInfo,
                  ),
                  const SizedBox(height: 8),
                  VisualizerThemeChips(
                    selectedTheme: config.colorTheme,
                    onSelected: (theme) =>
                        onConfigChanged(config.copyWith(colorTheme: theme)),
                  ),
                  SizedBox(height: compactTouch ? 12 : 20),

                  // 2. 核心动态调节
                  VisualizerDrawerSectionTitle(
                    title: l.visualizerSectionDynamics,
                    info: l.visualizerSectionDynamicsInfo,
                  ),
                  const SizedBox(height: 6),
                  ValueSlider(
                    label: l.visualizerSensitivity,
                    value: config.sensitivity,
                    defaultValue: 1.0,
                    onResetToDefault: () =>
                        onConfigChanged(config.copyWith(sensitivity: 1.0)),
                    min: 0.2,
                    max: 3.0,
                    unit: 'x',
                    format: (v) => v.toStringAsFixed(1),
                    infoMessage: l.visualizerSensitivityInfo,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(sensitivity: v)),
                    onChangedEnd: (v) =>
                        onConfigChanged(config.copyWith(sensitivity: v)),
                  ),
                  const SizedBox(height: 8),
                  ValueSlider(
                    label: l.visualizerDecay,
                    value: config.decayRate,
                    defaultValue: 0.6,
                    onResetToDefault: () =>
                        onConfigChanged(config.copyWith(decayRate: 0.6)),
                    min: 0.1,
                    max: 0.95,
                    format: (v) => (v * 100).toStringAsFixed(0),
                    unit: '%',
                    infoMessage: l.visualizerDecayInfo,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(decayRate: v)),
                    onChangedEnd: (v) =>
                        onConfigChanged(config.copyWith(decayRate: v)),
                  ),
                  const SizedBox(height: 8),
                  ValueSlider(
                    label: l.visualizerGravity,
                    value: config.gravity,
                    defaultValue: 1.8,
                    onResetToDefault: () =>
                        onConfigChanged(config.copyWith(gravity: 1.8)),
                    min: 0.5,
                    max: 4.0,
                    unit: 'G',
                    format: (v) => v.toStringAsFixed(1),
                    infoMessage: l.visualizerGravityInfo,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(gravity: v)),
                    onChangedEnd: (v) =>
                        onConfigChanged(config.copyWith(gravity: v)),
                  ),
                  SizedBox(height: compactTouch ? 12 : 20),

                  // 3. 画面细节与辉光
                  VisualizerDrawerSectionTitle(
                    title: l.visualizerSectionVisuals,
                    info: l.visualizerSectionVisualsInfo,
                  ),
                  const SizedBox(height: 6),
                  ValueSlider(
                    label: l.visualizerBloom,
                    value: config.bloom,
                    defaultValue: 0.5,
                    onResetToDefault: () =>
                        onConfigChanged(config.copyWith(bloom: 0.5)),
                    min: 0.0,
                    max: 1.0,
                    format: (v) => (v * 100).toStringAsFixed(0),
                    unit: '%',
                    infoMessage: l.visualizerBloomInfo,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(bloom: v)),
                    onChangedEnd: (v) =>
                        onConfigChanged(config.copyWith(bloom: v)),
                  ),
                  const SizedBox(height: 8),
                  ValueSlider(
                    label: l.visualizerLineWidth,
                    value: config.lineWidth,
                    defaultValue: 1.5,
                    onResetToDefault: () =>
                        onConfigChanged(config.copyWith(lineWidth: 1.5)),
                    min: 0.8,
                    max: 3.5,
                    format: (v) => v.toStringAsFixed(1),
                    unit: 'px',
                    infoMessage: l.visualizerLineWidthInfo,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(lineWidth: v)),
                    onChangedEnd: (v) =>
                        onConfigChanged(config.copyWith(lineWidth: v)),
                  ),
                  SizedBox(height: compactTouch ? 8 : 12),

                  // 频段分度选择
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                l.visualizerBandsDensity,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: labelOf(p, color: p.text),
                              ),
                            ),
                            const SizedBox(width: 6),
                            InfoBadge(message: l.visualizerBandsDensityInfo, compact: true),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: compactTouch ? 32 : null,
                        child: SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 32, label: Text('32')),
                          ButtonSegment(value: 64, label: Text('64')),
                        ],
                        selected: {config.barCount},
                        style: ButtonStyle(
                          visualDensity: compactTouch
                              ? VisualDensity.compact
                              : (context.usesTouchInput
                                  ? VisualDensity.standard
                                  : VisualDensity.compact),
                          tapTargetSize:
                              (compactTouch || !context.usesTouchInput)
                                  ? MaterialTapTargetSize.shrinkWrap
                                  : MaterialTapTargetSize.padded,
                          minimumSize: compactTouch
                              ? WidgetStateProperty.all(const Size(0, 32))
                              : null,
                          padding: compactTouch
                              ? WidgetStateProperty.all(
                                  const EdgeInsets.symmetric(horizontal: 8))
                              : null,
                        ),
                        onSelectionChanged: (val) {
                          onConfigChanged(config.copyWith(barCount: val.first));
                        },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 辅助线开关
                  VisualizerDrawerToggleRow(
                    label: l.visualizerToggleGrid,
                    value: config.showGrid,
                    info: l.visualizerToggleGridInfo,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(showGrid: v)),
                  ),
                  VisualizerDrawerToggleRow(
                    label: l.visualizerTogglePeaks,
                    value: config.showPeaks,
                    info: l.visualizerTogglePeaksInfo,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(showPeaks: v)),
                  ),
                  VisualizerDrawerToggleRow(
                    label: l.visualizerToggleDbScale,
                    value: config.showDbScale,
                    info: l.visualizerToggleDbScaleInfo,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(showDbScale: v)),
                  ),
                  SizedBox(height: compactTouch ? 8 : 12),

                  // 4. 歌词与字幕选项
                  VisualizerDrawerSectionTitle(
                    title: l.visualizerSectionLyrics,
                    info: l.visualizerSectionLyricsInfo,
                  ),
                  const SizedBox(height: 6),
                  VisualizerDrawerToggleRow(
                    label: l.visualizerToggleLyrics,
                    value: config.showLyrics,
                    info: l.visualizerToggleLyricsInfo,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(showLyrics: v)),
                  ),
                  VisualizerDrawerToggleRow(
                    label: l.visualizerToggleTranslation,
                    value: config.showTranslation,
                    info: l.visualizerToggleTranslationInfo,
                    // 依赖歌词叠加，未开启歌词时置灰，避免无意义的空开关
                    enabled: config.showLyrics,
                    onChanged: (v) =>
                        onConfigChanged(config.copyWith(showTranslation: v)),
                  ),
                  SizedBox(height: compactTouch ? 6 : 10),
                  // R6（2026-10-31）：在线歌词来源可选（默认自动依次回退）
                  VisualizerLyricsSourcePicker(
                    // UX-VIZ-20：与双语翻译同口径，歌词关闭时置灰。
                    enabled: config.showLyrics,
                    value: config.lyricsSource,
                    onChanged: (source) =>
                        onConfigChanged(config.copyWith(lyricsSource: source)),
                  ),

                  // 5. MilkDrop 预设浏览/导入已统一收进底栏下拉的
                  // MilkDrop 选项卡（2026-12-06 user 裁定：抽屉里与
                  // 底栏重复的面板和「预设库」入口全部移除）。
                ],
              ),
            ),

            // 抽屉底栏：出厂复位（水平居中）
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: compactTouch ? 6 : 10,
              ),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: p.hairline, width: 1)),
              ),
              child: Align(
                alignment: Alignment.center,
                child: Tooltip(
                  message: scopePreset
                      ? l.visualizerScopeFollowGlobal
                      : l.visualizerResetDefaultsTip,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.restore_rounded, size: 16),
                    label: Text(
                      scopePreset
                          ? l.visualizerScopeFollowGlobal
                          : l.visualizerResetDefaults,
                    ),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: compactTouch ? const Size(0, 32) : null,
                      padding: EdgeInsets.symmetric(
                        horizontal: compactTouch ? 12 : 14,
                        vertical: compactTouch ? 5 : 8,
                      ),
                      foregroundColor: p.textDim,
                      side: BorderSide(color: p.hairline, width: 1),
                    ),
                    onPressed: () async {
                      // UX-VIZ-19：复位一键生效且不可撤销，先确认。
                      final ok = await showAuraChoiceDialog<bool>(
                        context: context,
                        title: l.vizResetConfirmTitle,
                        message: scopePreset
                            ? l.vizResetFollowGlobalBody
                            : l.vizResetConfirmBody,
                        icon: Icons.restore_rounded,
                        actions: [
                          AuraChoiceAction(label: l.dlgCancel, value: false),
                          AuraChoiceAction(
                            label: scopePreset
                                ? l.visualizerScopeFollowGlobal
                                : l.visualizerResetDefaults,
                            value: true,
                            primary: true,
                          ),
                        ],
                        onBlockedPop: onBlockedPop,
                      );
                      if (ok == true) onResetToDefaults();
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
