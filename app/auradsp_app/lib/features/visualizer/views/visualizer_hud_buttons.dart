import 'package:material_ui/material_ui.dart';

import '../../../core/design.dart';
import '../../../core/theme.dart';
import '../../../core/ui_helpers.dart';
import '../models/visualizer_types.dart';
import '../plugins/milkdrop_preset.dart';

/// 模式下拉选择触发按钮
class VisualizerStyleDropdownButton extends StatelessWidget {
  final VisualizerStyle selectedStyle;
  final String? activeMilkdropPresetName;
  final bool isOpen;
  final VoidCallback onTap;
  final bool dense;

  const VisualizerStyleDropdownButton({
    super.key,
    required this.selectedStyle,
    this.activeMilkdropPresetName,
    required this.isOpen,
    required this.onTap,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);

    var title =
        (selectedStyle == VisualizerStyle.projectM &&
            activeMilkdropPresetName != null &&
            activeMilkdropPresetName!.isNotEmpty)
        ? activeMilkdropPresetName!
        : selectedStyle.labelOf(l);
    // UX-VIZ-11：解析层回退名走 l10n 显示。
    if (title == 'Unknown Preset') title = l.vizUnknownPreset;

    // UX-VIZ-18：长预设名截断时 tooltip 给全名。
    return Semantics(
      button: true,
      expanded: isOpen,
      label: title,
      child: Tooltip(
        message: title,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AuraRadius.sm),
          child: AnimatedContainer(
            duration: AuraDur.fast,
            constraints: BoxConstraints(
              minHeight: dense
                  ? context.compactTouchTargetAtLeast(30)
                  : context.touchTargetAtLeast(30),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 7 : 10,
              vertical: dense ? 3 : 6,
            ),
            decoration: BoxDecoration(
              color: isOpen
                  ? p.accent.withValues(alpha: 0.18)
                  : p.panelRaised.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(AuraRadius.sm),
              border: Border.all(
                color: isOpen
                    ? p.accent.withValues(alpha: 0.8)
                    : p.hairline.withValues(alpha: 0.8),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  selectedStyle == VisualizerStyle.projectM
                      ? Icons.auto_awesome_motion_rounded
                      : selectedStyle.icon,
                  size: dense ? 14 : 16,
                  color: p.accent,
                ),
                SizedBox(width: dense ? 4 : 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: dense ? 100 : 180),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: dense ? 11 : 12,
                      fontWeight: FontWeight.w600,
                      color: p.text,
                    ),
                  ),
                ),
                SizedBox(width: dense ? 3 : 6),
                Icon(
                  isOpen
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: dense ? 14 : 16,
                  color: p.textDim,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 模式菜单项
class VisualizerMenuItem extends StatelessWidget {
  final VisualizerStyle style;
  final bool isSelected;
  final VoidCallback onTap;

  const VisualizerMenuItem({
    super.key,
    required this.style,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);

    return Semantics(
      button: true,
      selected: isSelected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        child: Container(
          constraints: BoxConstraints(
            minHeight: context.touchTargetAtLeast(34),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: isSelected
                ? p.accent.withValues(alpha: 0.16)
                : Colors.transparent,
          ),
          child: Row(
            children: [
              Icon(
                style.icon,
                size: 15,
                color: isSelected ? p.accent : p.textDim,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  style.labelOf(l),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isSelected ? p.accent : p.text,
                  ),
                ),
              ),
              if (isSelected)
                Icon(Icons.check_rounded, size: 15, color: p.accent),
            ],
          ),
        ),
      ),
    );
  }
}

/// 分类选项卡按钮 (原生视效 vs MilkDrop 预设)
class CategoryTabButton extends StatelessWidget {
  final String title;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const CategoryTabButton({
    super.key,
    required this.title,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // A-08：窄屏手机继续压缩浮岛菜单顶部的 Native / MilkDrop 切换条。
    final compactTouch = context.usesTouchInput && context.isMobile;

    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        child: AnimatedContainer(
          duration: AuraDur.fast,
          constraints: BoxConstraints(
            minHeight: compactTouch
                ? context.compactTouchTargetAtLeast(28)
                : context.touchTargetAtLeast(28),
          ),
          padding: EdgeInsets.symmetric(
            vertical: compactTouch ? 3 : 5,
            horizontal: 8,
          ),
          decoration: BoxDecoration(
            color: selected
                ? p.accent.withValues(alpha: 0.18)
                : p.panelRaised.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(AuraRadius.xs),
            border: Border.all(
              color: selected
                  ? p.accent.withValues(alpha: 0.6)
                  : p.hairline.withValues(alpha: 0.5),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: selected ? p.accent : p.textDim,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 0.5,
                ),
                decoration: BoxDecoration(
                  color: selected
                      ? p.accent.withValues(alpha: 0.25)
                      : p.hairline.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: selected ? p.accent : p.textDim,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// MilkDrop 预设分类项（底栏二级列表的第一级）。
///
/// [loose] = 由「直接导入单个 .milk」形成的 Common 分类：文字/图标用
/// 强调色，与真实名为 Common 的文件夹分类区分（user 裁定 2026-12-06）。
class MilkdropCategoryMenuItem extends StatelessWidget {
  final String label;
  final int count;
  final bool loose;
  final VoidCallback onTap;

  /// 当前预设是否属于本分类（2026-12-16 业主裁定：一级菜单也要像二级
  /// 那样有底色，让用户一眼看出「我现在在哪个分类里」）。
  final bool isSelected;

  const MilkdropCategoryMenuItem({
    super.key,
    required this.label,
    required this.count,
    required this.loose,
    required this.onTap,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final color = loose ? p.accent : p.text;

    return Semantics(
      button: true,
      selected: isSelected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        child: Container(
          constraints: BoxConstraints(
            minHeight: context.touchTargetAtLeast(40),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: isSelected
              ? BoxDecoration(
                  color: p.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AuraRadius.sm),
                  border: Border.all(color: p.accent.withValues(alpha: 0.30)),
                )
              : null,
          child: Row(
            children: [
              Icon(
                loose ? Icons.insert_drive_file_rounded : Icons.folder_rounded,
                size: 15,
                color: loose ? p.accent : (isSelected ? p.accent : p.textDim),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isSelected ? p.accent : color,
                  ),
                ),
              ),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 10,
                  color: isSelected
                      ? p.accent.withValues(alpha: 0.9)
                      : (loose ? p.accent.withValues(alpha: 0.8) : p.textDim),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right_rounded,
                size: 15,
                color: isSelected ? p.accent : p.textDim,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// MilkDrop 脚本预设项
class MilkdropPresetMenuItem extends StatelessWidget {
  final MilkdropPreset preset;
  final bool isSelected;
  final VoidCallback onTap;

  const MilkdropPresetMenuItem({
    super.key,
    required this.preset,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final displayName = preset.name == 'Unknown Preset'
        ? l.vizUnknownPreset
        : preset.name;
    final hasAuthor = preset.author != 'Unknown' && preset.author.isNotEmpty;

    // UX-VIZ-18：长名截断时 tooltip 给全名+作者。
    return Semantics(
      button: true,
      selected: isSelected,
      label: displayName,
      child: Tooltip(
        message: hasAuthor ? '$displayName\n${preset.author}' : displayName,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AuraRadius.sm),
          child: Container(
            constraints: BoxConstraints(
              minHeight: context.touchTargetAtLeast(38),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: isSelected
                  ? p.accent.withValues(alpha: 0.16)
                  : Colors.transparent,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.auto_awesome_motion_rounded,
                  size: 15,
                  color: isSelected ? p.accent : p.textDim,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: isSelected ? p.accent : p.text,
                        ),
                      ),
                      if (hasAuthor)
                        Text(
                          preset.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            color: p.textDim.withValues(alpha: 0.8),
                          ),
                        ),
                    ],
                  ),
                ),
                if (isSelected)
                  Icon(Icons.check_rounded, size: 15, color: p.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// HUD 通用动作图标按钮（带精致 Hover 微光与轻弹触觉反馈）
class VisualizerActionButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;
  final bool dense;

  const VisualizerActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.active = false,
    required this.onTap,
    this.dense = false,
  });

  @override
  State<VisualizerActionButton> createState() => _VisualizerActionButtonState();
}

class _VisualizerActionButtonState extends State<VisualizerActionButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);

    final bg = widget.active
        ? p.accent.withValues(alpha: 0.18)
        : (_hovered ? p.accent.withValues(alpha: 0.10) : Colors.transparent);

    final iconColor = widget.active
        ? p.accent
        : (_hovered ? p.text : p.textDim);

    final border = widget.active
        ? Border.all(color: p.accent.withValues(alpha: 0.45), width: 1)
        : (_hovered
              ? Border.all(color: p.accent.withValues(alpha: 0.22), width: 1)
              : Border.all(color: Colors.transparent, width: 1));

    return Semantics(
      button: true,
      selected: widget.active,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: widget.onTap,
            child: AnimatedScale(
              scale: _pressed ? 0.92 : (_hovered ? 1.05 : 1.0),
              duration: AuraDur.fast,
              curve: AuraCurve.standard,
              child: AnimatedContainer(
                duration: AuraDur.fast,
                curve: AuraCurve.standard,
                // 显式宽高：alignment 会让 AnimatedContainer 在 Wrap
                // 里撑满整行宽（底栏折成 4 行、矮舞台溢出）。
                width: widget.dense
                    ? context.compactTouchTargetAtLeast(32)
                    : context.touchTargetAtLeast(32),
                height: widget.dense
                    ? context.compactTouchTargetAtLeast(32)
                    : context.touchTargetAtLeast(32),
                alignment: Alignment.center,
                padding: EdgeInsets.all(widget.dense ? 4 : 7),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(AuraRadius.sm),
                  border: border,
                ),
                child: Icon(widget.icon, size: widget.dense ? 15 : 18,
                    color: iconColor),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 上一个 / 下一个预设的窄长矩形步进按钮（2026-12-16 业主裁定；
/// 2026-12-27 用户反馈改为纵向撑满、横向略窄的圆角矩形）。
///
/// 与「打开 / 导入」并排放在底栏菜单底部：MilkDrop 页跨分类循环预设，
/// 原生页在 VisualizerStyle 内循环。**不跨这两个库**。
/// 禁用时置灰且不响应点击（onPressed == null）。
class VisualizerStepButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool dense;

  const VisualizerStepButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final enabled = onPressed != null;
    // 2026-12-27 用户反馈：上一/下一预设按钮改为纵向撑满、横向略窄的
    // 圆角长条矩形（旧 OutlinedButton 默认 StadiumBorder 呈圆形，占宽大）。
    final height = dense
        ? context.compactTouchTargetAtLeast(32)
        : context.touchTargetAtLeast(32);
    final width = height * 0.78;
    return Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: SizedBox(
          width: width,
          height: height,
          child: OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              fixedSize: Size(width, height),
              minimumSize: Size(width, height),
              maximumSize: Size(width, height),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AuraRadius.sm),
              ),
              foregroundColor: enabled ? p.text : p.textDim,
              side: BorderSide(color: p.hairline),
            ),
            child: Icon(icon, size: dense ? 15 : 16),
          ),
        ),
      ),
    );
  }
}
