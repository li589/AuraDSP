import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/design.dart';
import '../../../core/theme.dart';
import '../../../core/io/builtin_dirs.dart';
import '../../../core/path_memory.dart';
import '../../../core/selection/resource_picker.dart';
import '../../../platform/platform_profile.dart';
import '../../../core/ui_helpers.dart';
import '../../../platform/adapters.dart';
import '../../effects_page.dart' show ValueSlider;
import '../models/visualizer_types.dart';
import '../plugins/milkdrop_library.dart';
import '../plugins/milkdrop_roots.dart';
import '../plugins/milkdrop_preset.dart';
import 'milkdrop_library_dialog.dart';
import 'visualizer_drawer_widgets.dart';

/// 可视化高级参数调节侧边抽屉面板
///
/// 所有文案经 l10n（zh/en/ja），布局随窗口宽度自适应，底栏出厂复位按钮水平居中。
class VisualizerConfigDrawer extends StatelessWidget {
  final VisualizerConfig config;
  final ValueChanged<VisualizerConfig> onConfigChanged;
  final VoidCallback onClose;
  final VoidCallback onResetToDefaults;
  final VoidCallback? onPickMilkdropFile;
  final VoidCallback? onPickMilkdropFolder;
  final List<MilkdropPreset>? milkdropPresets;
  final ValueChanged<MilkdropPreset>? onSelectMilkdropPreset;
  final bool isProjectMNativeActive;

  /// 桥自报的状态（不可用时是回退原因）。仅用于解释徽标，不参与逻辑。
  final String? projectMStatusText;

  /// 设置范围（2026-11-23）：false = 全局设置，true = 当前预设
  /// （当前风格的单独覆盖）。切换只改写入口，不改当前显示值。
  final bool scopePreset;
  final ValueChanged<bool>? onScopeChanged;
  final bool hasStyleOverride;

  const VisualizerConfigDrawer({
    super.key,
    required this.config,
    required this.onConfigChanged,
    required this.onClose,
    required this.onResetToDefaults,
    this.onPickMilkdropFile,
    this.onPickMilkdropFolder,
    this.milkdropPresets,
    this.onSelectMilkdropPreset,
    this.isProjectMNativeActive = false,
    this.projectMStatusText,
    this.scopePreset = false,
    this.onScopeChanged,
    this.hasStyleOverride = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    // VIZ-4（2026-11-30 增量审查）：DropdownButton 要求 value 恰好
    // 命中一个 item。config 的 milkdropPresetPath 可能不在
    // milkdropPresets 表内（级联库选中只改 config 不入表、会话恢复
    // 的历史路径同理）——旧实现直接拿原路径作 value，打开抽屉即
    // 断言崩溃、release 选中项空白。这里为不在表的当前路径合成
    // 一个置顶项（名字走 labelFor 单一真相），不变量在抽屉本地
    // 闭合，不依赖各生产方维护该表。
    final rawPresetPath = config.milkdropPresetPath;
    final dropdownPath = (rawPresetPath == null || rawPresetPath.isEmpty)
        ? null
        : rawPresetPath;
    final dropdownPresets = <MilkdropPreset>[
      if (dropdownPath != null &&
          milkdropPresets != null &&
          !milkdropPresets!.any((pr) => pr.filePath == dropdownPath))
        MilkdropPreset(
          name: MilkdropLibrary.labelFor(dropdownPath, milkdropPresets!),
          filePath: dropdownPath,
        ),
      ...?milkdropPresets,
    ];
    // 二级菜单分组：分类标题作为不可选的分隔项，预设仍按分类顺序
    // 排列。导入的嵌套目录脚本带 category，扁平目录/历史合成项为空。
    final groupedMilkdrop = <String, List<MilkdropPreset>>{};
    for (final pr in dropdownPresets) {
      groupedMilkdrop
          .putIfAbsent(pr.category.trim(), () => <MilkdropPreset>[])
          .add(pr);
    }
    // 桌面保持 320 逻辑像素；窄屏按 90% 宽度收缩，避免手机端溢出
    final drawerWidth = math.min(320.0, MediaQuery.sizeOf(context).width * 0.9);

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
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                children: [
                  // 0. 设置范围切换（2026-11-23 user 裁定）：全局
                  // 设置 / 当前预设两档分别记忆。预设档编辑写入
                  // 当前风格覆盖表；尚无覆盖时明示沿用全局。
                  Row(
                    children: [
                      Expanded(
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
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onSelectionChanged: (val) =>
                              onScopeChanged?.call(val.first),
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
                  const SizedBox(height: 16),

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
                  const SizedBox(height: 20),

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
                  const SizedBox(height: 20),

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
                  const SizedBox(height: 12),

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
                            InfoBadge(message: l.visualizerBandsDensityInfo),
                          ],
                        ),
                      ),
                      SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 32, label: Text('32')),
                          ButtonSegment(value: 64, label: Text('64')),
                        ],
                        selected: {config.barCount},
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onSelectionChanged: (val) {
                          onConfigChanged(config.copyWith(barCount: val.first));
                        },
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
                  const SizedBox(height: 12),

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
                  const SizedBox(height: 10),
                  // R6（2026-10-31）：在线歌词来源可选（默认自动依次回退）
                  VisualizerLyricsSourcePicker(
                    value: config.lyricsSource,
                    onChanged: (source) =>
                        onConfigChanged(config.copyWith(lyricsSource: source)),
                  ),

                  // 5. MilkDrop 预设 (projectM)
                  if (config.style == VisualizerStyle.projectM) ...[
                    const SizedBox(height: 16),
                    VisualizerDrawerSectionTitle(
                      title: l.visualizerMilkdropSection,
                      info: l.visualizerStyleProjectM,
                    ),
                    const SizedBox(height: 8),
                    // MilkDrop 硬件加速/内置模拟诚实状态徽标
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: (isProjectMNativeActive ? p.accent : p.textDim)
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AuraRadius.xs),
                        border: Border.all(
                          color:
                              (isProjectMNativeActive ? p.accent : p.hairline)
                                  .withValues(alpha: 0.4),
                          width: 0.8,
                        ),
                      ),
                      // 桥自报的原因（缺库/未初始化）跟着徽标一起显示：
                      // 只说"内置模拟"等于让用户自己猜为什么没走 projectM。
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                isProjectMNativeActive
                                    ? Icons.bolt_rounded
                                    : Icons.info_outline_rounded,
                                size: 14,
                                color: isProjectMNativeActive
                                    ? p.accent
                                    : p.textDim,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  isProjectMNativeActive
                                      ? l.visualizerEngineNativeActive
                                      : l.visualizerEngineFallbackActive,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: isProjectMNativeActive
                                        ? p.accent
                                        : p.textDim,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          if (!isProjectMNativeActive &&
                              (projectMStatusText?.isNotEmpty ?? false)) ...[
                            const SizedBox(height: 3),
                            Text(
                              projectMStatusText!,
                              style: TextStyle(
                                fontSize: 10,
                                color: p.textDim,
                                height: 1.25,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: p.panelRaised,
                        borderRadius: BorderRadius.circular(AuraRadius.sm),
                        border: Border.all(color: p.hairline),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.auto_awesome_motion_rounded,
                            size: 16,
                            color: p.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              // 与下拉同源：先在登记表里取声明名，找不到才回退
                              // 文件名；旧写法自己 split + 去 '.milk'，既漏了
                              // .milkdrop，也会把 builtin: 伪路径原样显示。
                              (config.milkdropPresetPath != null &&
                                      config.milkdropPresetPath!.isNotEmpty)
                                  ? MilkdropLibrary.labelFor(
                                      config.milkdropPresetPath,
                                      milkdropPresets ??
                                          const <MilkdropPreset>[],
                                    )
                                  : 'Cosmic Warp (${l.visualizerThemeSystem})',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: p.text,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.file_open_rounded, size: 14),
                            label: Text(
                              l.visualizerPickMilkdropFile,
                              style: const TextStyle(fontSize: 11),
                            ),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 8,
                              ),
                              foregroundColor: p.text,
                              side: BorderSide(color: p.hairline),
                            ),
                            onPressed: onPickMilkdropFile,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(
                              Icons.folder_open_rounded,
                              size: 14,
                            ),
                            label: Text(
                              l.visualizerPickMilkdropFolder,
                              style: const TextStyle(fontSize: 11),
                            ),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 8,
                              ),
                              foregroundColor: p.text,
                              side: BorderSide(color: p.hairline),
                            ),
                            onPressed: onPickMilkdropFolder,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    // 预设库（级联）：按文件夹分类浏览内置 + 用户目录。
                    OutlinedButton.icon(
                      key: const ValueKey('milkdrop-open-library'),
                      icon: const Icon(Icons.account_tree_outlined, size: 14),
                      label: Text(
                        l.milkdropPresetLibrary,
                        style: TextStyle(fontSize: 11),
                      ),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        foregroundColor: p.text,
                        side: BorderSide(color: p.hairline),
                        minimumSize: const Size.fromHeight(32),
                      ),
                      onPressed: () async {
                        final entry = await showDialog<MilkdropEntry>(
                          context: context,
                          builder: (_) => MilkdropLibraryDialog(
                            // 清单（builtin_dirs.json）目前不保证存在，先按运行目录约定找，
                            // 再退回内置脚本落盘处；两者都空时菜单不显示内置根。
                            builtinDir: MilkdropRoots.resolveBuiltinDir(
                              manifestDir: BuiltinDirs.load()['milkdrop'],
                              exeDir: PlatformProfile.executableDir,
                              fallback: MilkdropPreset.builtinDir,
                            ),
                            initialUserDirs: PathMemory.milkdropDirs(),
                            onPick: (_) {},
                            pickDirectory: () =>
                                PlatformAdapters.instance.picker.browse(
                                  ResourcePickRequest(
                                    title: l.milkdropAddPresetDirectory,
                                    mode: ResourcePickMode.directory,
                                  ),
                                ),
                            onUserDirsChanged: PathMemory.setMilkdropDirs,
                          ),
                        );
                        if (entry == null) return;
                        onSelectMilkdropPreset?.call(
                          MilkdropPreset(
                            name: entry.displayName,
                            filePath: entry.path,
                          ),
                        );
                      },
                    ),
                    if (milkdropPresets != null &&
                        milkdropPresets!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: p.panelRaised,
                          borderRadius: BorderRadius.circular(AuraRadius.sm),
                          border: Border.all(color: p.hairline),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            isExpanded: true,
                            isDense: true,
                            value: dropdownPath,
                            hint: Text(
                              '${milkdropPresets!.length} ${l.visualizerCategoryMilkdrop}',
                              style: TextStyle(fontSize: 12, color: p.textDim),
                            ),
                            dropdownColor: p.panelRaised,
                            items: [
                              for (final group in groupedMilkdrop.entries) ...[
                                if (group.key.isNotEmpty)
                                  DropdownMenuItem<String>(
                                    value: '\u0001milkdrop-cat:${group.key}',
                                    enabled: false,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        MilkdropLibrary.prettyFolderLabel(
                                          group.key,
                                        ),
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          color: p.textDim,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ),
                                  ),
                                for (final pr in group.value)
                                  DropdownMenuItem<String>(
                                    value: pr.filePath,
                                    child: Text(
                                      pr.name,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: p.text,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                            ],
                            onChanged: (path) {
                              if (path != null) {
                                onConfigChanged(
                                  config.copyWith(milkdropPresetPath: path),
                                );
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),

            // 抽屉底栏：出厂复位（水平居中）
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      foregroundColor: p.textDim,
                      side: BorderSide(color: p.hairline, width: 1),
                    ),
                    onPressed: onResetToDefaults,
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
