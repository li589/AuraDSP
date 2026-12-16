import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/design.dart';
import '../../../l10n/gen/app_localizations.dart';
import '../../../core/theme.dart';
import '../../../core/ui_helpers.dart';
import '../models/visualizer_types.dart';
import '../plugins/milkdrop_library.dart';
import '../plugins/milkdrop_preset.dart';
import 'visualizer_hud_buttons.dart';

/// 视效舞台悬浮控制岛 (Floating HUD Dock)
class VisualizerHud extends StatefulWidget {
  final VisualizerConfig config;
  final VisualizerDisplayMode displayMode;
  final bool visible;
  final ValueChanged<VisualizerStyle> onStyleChanged;
  final ValueChanged<VisualizerDisplayMode> onDisplayModeChanged;
  final VoidCallback onToggleLyrics;
  final VoidCallback onOpenDrawer;
  final VoidCallback? onPickMilkdropFile;
  final VoidCallback? onPickMilkdropFolder;
  final List<MilkdropPreset>? milkdropPresets;
  final ValueChanged<MilkdropPreset>? onSelectMilkdropPreset;

  /// 上一个 / 下一个预设（2026-12-16 业主裁定）。
  ///
  /// 作用域是**当前库**：MilkDrop 页只在 MilkDrop 预设内移动（可跨分类），
  /// 原生页只在 `VisualizerStyle` 内移动。**绝不跨这两个库**。
  final VoidCallback? onPrevPreset;
  final VoidCallback? onNextPreset;

  /// 模式菜单开合（页面级受控，UX-VIZ-01/02/08）：返回键、点外关闭、
  /// 底栏隐退暂停都由页面/舞台协调，HUD 不再自持一份。
  final bool menuOpen;
  final ValueChanged<bool>? onMenuOpenChanged;

  const VisualizerHud({
    super.key,
    required this.config,
    this.displayMode = VisualizerDisplayMode.restore,
    required this.visible,
    required this.onStyleChanged,
    required this.onDisplayModeChanged,
    required this.onToggleLyrics,
    required this.onOpenDrawer,
    this.onPickMilkdropFile,
    this.onPickMilkdropFolder,
    this.milkdropPresets,
    this.onSelectMilkdropPreset,
    this.onPrevPreset,
    this.onNextPreset,
    this.menuOpen = false,
    this.onMenuOpenChanged,
  });

  @override
  State<VisualizerHud> createState() => _VisualizerHudState();
}

class _VisualizerHudState extends State<VisualizerHud> {
  int _categoryTab = 0;

  /// 非受控回退：页面未接 onMenuOpenChanged 时 HUD 自持开合
  /// （单独使用/测试直挂仍可开菜单）；页面接线后以 widget.menuOpen 为准。
  bool? _internalMenuOpen;

  bool get _menuOpen => widget.onMenuOpenChanged == null
      ? (_internalMenuOpen ?? widget.menuOpen)
      : widget.menuOpen;

  void _setMenuOpen(bool open) {
    if (widget.onMenuOpenChanged == null) {
      setState(() => _internalMenuOpen = open);
    } else {
      widget.onMenuOpenChanged!.call(open);
    }
  }

  /// MilkDrop 二级列表当前进入的分类键；null = 显示分类列表。
  /// 键由「来源 + 分类名」组成，避免直接导入的 Common 文件分类与
  /// 真实名为 Common 的文件夹分类被合并到同一组。
  String? _milkdropGroupKey;

  @override
  void didUpdateWidget(VisualizerHud oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 菜单打开期间舞台暂停底栏隐退（UX-VIZ-02），正常路径不会出现
    // 「不可见且菜单开」；但外部强制隐藏时仍须关菜单，避免透明菜单
    // 残留在树上拦截/被读屏发现。
    if (!widget.visible && _menuOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _closeMenu());
    }
    // 预设库变化后当前分类可能已消失（换了导入目录/清了单文件），
    // 回到分类列表而不是停在空白二级页。
    if (_milkdropGroupKey != null &&
        !_milkdropGroups().any((g) => g.key == _milkdropGroupKey)) {
      _milkdropGroupKey = null;
    }
  }

  void _toggleMenu() {
    final open = !_menuOpen;
    if (open) {
      setState(() {
        _categoryTab = widget.config.style == VisualizerStyle.projectM ? 1 : 0;
        _milkdropGroupKey = null;
      });
    }
    _setMenuOpen(open);
  }

  void _closeMenu() {
    if (_menuOpen) _setMenuOpen(false);
  }

  String? get _activeMilkdropPresetName {
    final path = widget.config.milkdropPresetPath;
    if (path != null && path.isNotEmpty) {
      // VIZ-3（2026-11-30 增量审查）：显示名走 MilkdropLibrary.labelFor
      // 单一真相（先查登记表声明名、再回退规范文件名派生）。旧实现
      // 在此私自 split+replaceAll 派生：builtin:cosmic_warp 这类伪
      // 路径原样上屏、含 .milk 中段的文件名被截断、.milkdrop 不剥。
      return MilkdropLibrary.labelFor(path, widget.milkdropPresets ?? const []);
    }
    if (widget.milkdropPresets != null && widget.milkdropPresets!.isNotEmpty) {
      return widget.milkdropPresets!.first.name;
    }
    return null;
  }

  /// 按分类聚合预设。分类键区分「文件夹分类」与「单文件导入的
  /// Common」——同名但来源不同必须能分别显示（后者用强调色）。
  List<_MilkdropGroup> _milkdropGroups() {
    final map = <String, _MilkdropGroup>{};
    for (final preset in widget.milkdropPresets ?? const <MilkdropPreset>[]) {
      final category = preset.category.trim();
      final key = '${preset.isLooseFile ? 'file' : 'dir'}:$category';
      final group = map.putIfAbsent(
        key,
        () => _MilkdropGroup(
          key: key,
          // 空分类只属于内置声明项兜底：不得伪装成 Common（Common 仅
          // 表示「直接导入的单文件」，2026-12-06 用户裁定）。显示名在
          // 呈现层走 l10n（UX-VIZ-11），此处只存原始分类。
          category: category,
          label: preset.isLooseFile
              ? category
              : MilkdropLibrary.prettyFolderLabel(category),
          loose: preset.isLooseFile,
        ),
      );
      group.presets.add(preset);
    }
    final groups = map.values.toList();
    for (final group in groups) {
      group.presets.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
    }
    groups.sort((a, b) {
      // 直接导入的单文件（Common）排最前，方便快速找回。
      if (a.loose != b.loose) return a.loose ? -1 : 1;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    return groups;
  }

  /// MilkDrop 页的一级/二级行：一级列出分类，二级列出该分类的预设。
  List<Widget> _milkdropRows() {
    final groups = _milkdropGroups();
    if (groups.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            l10nOf(context).visualizerMilkdropPresetEmpty,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: paletteOf(context).textDim),
          ),
        ),
      ];
    }

    _MilkdropGroup? active;
    for (final group in groups) {
      if (group.key == _milkdropGroupKey) {
        active = group;
        break;
      }
    }
    if (active == null) {
      // 一级菜单（分类列表）：当前预设所属的分类要加底色——与二级菜单
      // 的选中态同口径（2026-12-16 业主裁定）。UX-VIZ-03：按当前预设
      // 反查所属分类，导航键 _milkdropGroupKey 在一级列表恒为 null，
      // 拿它比对高亮永远不亮。
      String? currentKey;
      if (widget.config.style == VisualizerStyle.projectM) {
        final path = widget.config.milkdropPresetPath;
        final presets = widget.milkdropPresets ?? const <MilkdropPreset>[];
        MilkdropPreset? current;
        if (path != null && path.isNotEmpty) {
          for (final p in presets) {
            if (p.matchesReference(path)) {
              current = p;
              break;
            }
          }
        } else if (presets.isNotEmpty) {
          current = presets.first;
        }
        if (current != null) {
          for (final group in groups) {
            if (group.presets.contains(current)) {
              currentKey = group.key;
              break;
            }
          }
        }
      }
      return [
        for (final group in groups)
          MilkdropCategoryMenuItem(
            label: group.displayLabel(l10nOf(context)),
            count: group.presets.length,
            loose: group.loose,
            isSelected: group.key == currentKey,
            onTap: () => setState(() => _milkdropGroupKey = group.key),
          ),
      ];
    }

    final p = paletteOf(context);
    final presets = widget.milkdropPresets ?? const <MilkdropPreset>[];
    final first = presets.isEmpty ? null : presets.first;
    return [
      // 二级页头：返回分类列表，并标出当前分类与数量。
      InkWell(
        key: const ValueKey('milkdrop-back-to-categories'),
        onTap: () => setState(() => _milkdropGroupKey = null),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Icon(Icons.arrow_back_rounded, size: 15, color: p.textDim),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  active.displayLabel(l10nOf(context)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: active.loose ? p.accent : p.text,
                  ),
                ),
              ),
              Text(
                '${active.presets.length}',
                style: TextStyle(fontSize: 10, color: p.textDim),
              ),
            ],
          ),
        ),
      ),
      for (final preset in active.presets)
        MilkdropPresetMenuItem(
          preset: preset,
          isSelected:
              widget.config.style == VisualizerStyle.projectM &&
              (((widget.config.milkdropPresetPath?.isNotEmpty ?? false) &&
                      preset.matchesReference(
                        widget.config.milkdropPresetPath!,
                      )) ||
                  (widget.config.milkdropPresetPath == null &&
                      first != null &&
                      preset == first)),
          onTap: () {
            widget.onSelectMilkdropPreset?.call(preset);
            _closeMenu();
          },
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final milkdropRows = _milkdropRows();

    return AnimatedSlide(
      offset: widget.visible ? Offset.zero : const Offset(0, 0.18),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(
        opacity: widget.visible ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        child: IgnorePointer(
          ignoring: !widget.visible,
          child: LayoutBuilder(
            builder: (context, hudConstraints) {
              // 菜单高上限同时受舞台可用高约束：底栏触屏抬高后，
              // 仅按屏高比例取高会在矮舞台溢出（UX 整合复跑实证）。
              final screenH = MediaQuery.sizeOf(context).height;
              final fracCap = screenH * (screenH < 500 ? 0.7 : 0.44);
              final menuCap = hudConstraints.hasBoundedHeight
                  ? math.min(
                      fracCap,
                      math.max(96.0, hudConstraints.maxHeight - 176),
                    )
                  : fracCap;
              return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 模式选择浮动菜单（直接居中锚定在底栏上方，随底栏自动收放）。
              // Flexible：菜单高度以舞台可用空间为上限收缩——窄屏竖排下
              // 固定按屏幕 44% 取高会把外层 Column 撑破（真机 BOTTOM
              // OVERFLOWED 77px，2026-12-06）。
              Flexible(
                child: AnimatedSwitcher(
                  duration: AuraDur.fast,
                  switchInCurve: AuraCurve.emphasized,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => SizeTransition(
                    sizeFactor: animation,
                    alignment: Alignment.topCenter,
                    child: FadeTransition(opacity: animation, child: child),
                  ),
                  child: _menuOpen
                      ? Padding(
                          key: const ValueKey('visualizer-style-menu'),
                          padding: const EdgeInsets.only(bottom: 6),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              // UX-VIZ-10：横屏矮高时 44% 只剩 1-2 行，
                              // 矮屏放宽到 70%（Flexible 仍兜底不溢出）。
                              maxHeight: menuCap,
                            ),
                            child: _GlassSurface(
                              borderRadius: BorderRadius.circular(
                                AuraRadius.md,
                              ),
                              child: Container(
                                width: math.min(
                                  270.0,
                                  MediaQuery.sizeOf(context).width * 0.92,
                                ),
                                decoration: BoxDecoration(
                                  color: p.panel.withValues(alpha: 0.96),
                                  borderRadius: BorderRadius.circular(
                                    AuraRadius.md,
                                  ),
                                  border: Border.all(
                                    color: p.hairline.withValues(alpha: 0.85),
                                    width: 1,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.5,
                                      ),
                                      blurRadius: 20,
                                      offset: const Offset(0, 8),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // 分类选择器选项卡 (Native vs MilkDrop)
                                    Container(
                                      padding: const EdgeInsets.fromLTRB(
                                        8,
                                        8,
                                        8,
                                        6,
                                      ),
                                      decoration: BoxDecoration(
                                        border: Border(
                                          bottom: BorderSide(
                                            color: p.hairline.withValues(
                                              alpha: 0.6,
                                            ),
                                          ),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: CategoryTabButton(
                                              title: l.visualizerCategoryNative,
                                              count: VisualizerStyle.values
                                                  .where(
                                                    (s) =>
                                                        s !=
                                                        VisualizerStyle
                                                            .projectM,
                                                  )
                                                  .length,
                                              selected: _categoryTab == 0,
                                              onTap: () => setState(
                                                () => _categoryTab = 0,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: CategoryTabButton(
                                              title:
                                                  l.visualizerCategoryMilkdrop,
                                              count:
                                                  widget
                                                      .milkdropPresets
                                                      ?.length ??
                                                  0,
                                              selected: _categoryTab == 1,
                                              onTap: () => setState(() {
                                                _categoryTab = 1;
                                                _milkdropGroupKey = null;
                                              }),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),

                                    // 列表内容：纵向可滚动且不显示滚动条；
                                    // 高度由菜单上限约束，窄屏不再溢出。
                                    Flexible(
                                      child: ScrollConfiguration(
                                        behavior: ScrollConfiguration.of(
                                          context,
                                        ).copyWith(scrollbars: false),
                                        child: SingleChildScrollView(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: _categoryTab == 0
                                                // Tab 0: 原生视效
                                                ? <Widget>[
                                                    for (final style
                                                        in VisualizerStyle
                                                            .values)
                                                      if (style !=
                                                          VisualizerStyle
                                                              .projectM)
                                                        VisualizerMenuItem(
                                                          style: style,
                                                          isSelected:
                                                              widget
                                                                  .config
                                                                  .style ==
                                                              style,
                                                          onTap: () {
                                                            widget
                                                                .onStyleChanged(
                                                                  style,
                                                                );
                                                            _closeMenu();
                                                          },
                                                        ),
                                                  ]
                                                // Tab 1: MilkDrop 预设
                                                : milkdropRows,
                                          ),
                                        ),
                                      ),
                                    ),

                                    // 底部快速操作栏：打开预设 / 导入目录
                                    if (_categoryTab == 1)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          border: Border(
                                            top: BorderSide(
                                              color: p.hairline.withValues(
                                                alpha: 0.6,
                                              ),
                                            ),
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            // ◀ 上一个（2026-12-16 业主裁定）：
                                            // MilkDrop 页跨分类循环；原生页在
                                            // VisualizerStyle 内循环。绝不跨库。
                                            VisualizerStepButton(
                                              icon: Icons.chevron_left_rounded,
                                              tooltip: l.visualizerPrevPreset,
                                              onPressed: widget.onPrevPreset,
                                            ),
                                            const SizedBox(width: 4),
                                            Expanded(
                                              child: OutlinedButton.icon(
                                                icon: const Icon(
                                                  Icons.file_open_rounded,
                                                  size: 13,
                                                ),
                                                label: Text(
                                                  l.visualizerPickMilkdropFile,
                                                  style: const TextStyle(
                                                    fontSize: 10.5,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                style: OutlinedButton.styleFrom(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 4,
                                                        vertical: 6,
                                                      ),
                                                  foregroundColor: p.text,
                                                  side: BorderSide(
                                                    color: p.hairline,
                                                  ),
                                                ),
                                                onPressed: () {
                                                  _closeMenu();
                                                  widget.onPickMilkdropFile
                                                      ?.call();
                                                },
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: OutlinedButton.icon(
                                                icon: const Icon(
                                                  Icons.folder_open_rounded,
                                                  size: 13,
                                                ),
                                                label: Text(
                                                  l.visualizerPickMilkdropFolder,
                                                  style: const TextStyle(
                                                    fontSize: 10.5,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                style: OutlinedButton.styleFrom(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 4,
                                                        vertical: 6,
                                                      ),
                                                  foregroundColor: p.text,
                                                  side: BorderSide(
                                                    color: p.hairline,
                                                  ),
                                                ),
                                                onPressed: () {
                                                  _closeMenu();
                                                  widget.onPickMilkdropFolder
                                                      ?.call();
                                                },
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            // ▶ 下一个
                                            VisualizerStepButton(
                                              icon: Icons.chevron_right_rounded,
                                              tooltip: l.visualizerNextPreset,
                                              onPressed: widget.onNextPreset,
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(
                          key: ValueKey('visualizer-style-menu-closed'),
                        ),
                ),
              ),

              // 主底栏容器（毛玻璃悬浮效果）
              _GlassSurface(
                borderRadius: BorderRadius.circular(AuraRadius.lg),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: p.panel.withValues(alpha: 0.86),
                    borderRadius: BorderRadius.circular(AuraRadius.lg),
                    border: Border.all(
                      color: p.hairline.withValues(alpha: 0.65),
                      width: 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.38),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  // P3：窄屏横排会溢出（360px 下约 479px 内容），改 Wrap 折行，
                  // 全部控件保持可见；桌面仍是单行 Row，观感不变。
                  child: Builder(
                    builder: (ctx) {
                      // mobile 档（<600）折行：整条 HUD 实宽约 480px，
                      // 只按 480 视口判断会低估浮层内边距后的可用宽度。
                      final compact = ctx.isMobile;
                      final sep = Container(
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        height: 20,
                        width: 1,
                        color: p.hairline,
                      );
                      final items = <Widget>[
                        // ◀ ▶ 常驻步进（UX-VIZ-16）：原生/MilkDrop
                        // 都可不打开菜单连切，作用域仍是当前库不跨库；
                        // 菜单底部操作栏的步进保留。
                        VisualizerStepButton(
                          icon: Icons.chevron_left_rounded,
                          tooltip: l.visualizerPrevPreset,
                          onPressed: widget.onPrevPreset,
                        ),
                        const SizedBox(width: 4),
                        // 模式下拉激活按钮
                        VisualizerStyleDropdownButton(
                          selectedStyle: widget.config.style,
                          activeMilkdropPresetName: _activeMilkdropPresetName,
                          isOpen: _menuOpen,
                          onTap: _toggleMenu,
                        ),
                        const SizedBox(width: 4),
                        VisualizerStepButton(
                          icon: Icons.chevron_right_rounded,
                          tooltip: l.visualizerNextPreset,
                          onPressed: widget.onNextPreset,
                        ),
                        if (!compact) sep,
                        // 歌词显示开关
                        VisualizerActionButton(
                          icon: Icons.lyrics_rounded,
                          tooltip: widget.config.showLyrics
                              ? l.visualizerHideLyricsTip
                              : l.visualizerShowLyricsTip,
                          active: widget.config.showLyrics,
                          onTap: () {
                            _closeMenu();
                            widget.onToggleLyrics();
                          },
                        ),
                        if (!compact) const SizedBox(width: 4),
                        // 展开参数抽屉
                        VisualizerActionButton(
                          icon: Icons.tune_rounded,
                          tooltip: l.visualizerSettingsTip,
                          onTap: () {
                            _closeMenu();
                            widget.onOpenDrawer();
                          },
                        ),
                        if (!compact) sep,
                        // 视图档位单按钮三态循环（还原 → 软件全屏 → 仅视效）：
                        // 不点选中色，只用图标表达当前档位（2026-12-04 user 裁定）。
                        VisualizerActionButton(
                          icon: widget.displayMode.icon,
                          // UX-VIZ-14：图标按 user 裁定表当前档，tooltip
                          // 同时说清点击将进入的下一档，消除反语义猜测。
                          tooltip: switch (widget.displayMode) {
                            VisualizerDisplayMode.restore =>
                              '${l.visualizerDisplayRestoreTip} · ${l.vizDisplayGoStage}',
                            VisualizerDisplayMode.stage =>
                              '${l.visualizerDisplayStageTip} · ${l.vizDisplayGoImmersive}',
                            VisualizerDisplayMode.immersive =>
                              '${l.visualizerDisplayImmersiveTip} · ${l.vizDisplayGoRestore}',
                          },
                          onTap: () {
                            _closeMenu();
                            widget.onDisplayModeChanged(
                              switch (widget.displayMode) {
                                VisualizerDisplayMode.restore =>
                                  VisualizerDisplayMode.stage,
                                VisualizerDisplayMode.stage =>
                                  VisualizerDisplayMode.immersive,
                                VisualizerDisplayMode.immersive =>
                                  VisualizerDisplayMode.restore,
                              },
                            );
                          },
                        ),
                      ];
                      if (!compact) {
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: items,
                        );
                      }
                      return Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: items,
                      );
                    },
                  ),
                ),
              ),
            ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 底栏 MilkDrop 页的一个分类组（一级列表项）。
class _MilkdropGroup {
  _MilkdropGroup({
    required this.key,
    required this.category,
    required this.label,
    required this.loose,
  });

  /// 分组键：`file:` 前缀 = 直接导入的单文件 Common，`dir:` = 文件夹分类。
  final String key;

  /// 原始分类名（空 = 内置兜底声明项）。
  final String category;

  /// 文件夹分类的显示名（真实文件夹名，不本地化）。
  final String label;
  final bool loose;

  /// 呈现层显示名：内置兜底与直接导入走 l10n（UX-VIZ-11），
  /// 真实文件夹名原样显示。
  String displayLabel(AppLocalizations l) => category.isEmpty
      ? l.visualizerMilkdropPresetBuiltin
      : (loose ? l.vizMilkdropLooseCategory : label);
  final List<MilkdropPreset> presets = <MilkdropPreset>[];
}

/// 平台自适应磨砂面板容器。
/// P0-3：全平台走无模糊路径。BackdropFilter 每次合成都要对整块背景做
/// sigma=12 的卷积并额外持有离屏纹理（本机实测 HUD 可见时 RSS +77 MB、
/// GPU 3D +16pp）；面板本身 alpha 0.94 已接近不透明，去掉模糊观感差异
/// 很小。Linux 原本就因 llvmpipe 开销走这条路径，此处统一。
class _GlassSurface extends StatelessWidget {
  final BorderRadius borderRadius;
  final Widget child;
  const _GlassSurface({required this.borderRadius, required this.child});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(borderRadius: borderRadius, child: child);
  }
}
