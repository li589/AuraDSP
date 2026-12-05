// MilkDrop 级联预设菜单（Windows 菜单式并排展开）。
//
// 数据由 MilkdropLibrary.scanFolder 产出（≤2 级、空目录已剔除），本组件只负责
// "怎么展开、怎么选"：
//   root 列 → 子目录列 → 第二级子目录列 → 脚本列，点目录在右侧展开，
//   点脚本回调选中。（VIZ-2：扫描深度是 2，菜单列数必须跟得上——旧版
//   只展开到第一级子目录，第二级文件夹与其预设在 UI 上不存在。）
// 内置根不带删除按钮；用户根带一个 × （只移除登记，不删磁盘文件）。

import 'package:flutter/material.dart';

import '../../../core/ui_helpers.dart';
import '../plugins/milkdrop_library.dart';

class MilkdropCascadeMenu extends StatefulWidget {
  const MilkdropCascadeMenu({
    super.key,
    required this.roots,
    required this.onPick,
    this.onRemoveRoot,
    this.width = 190,
  });

  final List<MilkdropFolder> roots;
  final ValueChanged<MilkdropEntry> onPick;

  /// 仅对 `builtin == false` 的根生效；为 null 时不显示删除按钮。
  final ValueChanged<MilkdropFolder>? onRemoveRoot;

  /// 单列宽度。各列并排时调用方给容器留够宽度。
  final double width;

  @override
  State<MilkdropCascadeMenu> createState() => _MilkdropCascadeMenuState();
}

class _MilkdropCascadeMenuState extends State<MilkdropCascadeMenu> {
  int _rootIndex = 0;
  int _subIndex = -1;
  int _subSubIndex = -1;

  MilkdropFolder? get _root =>
      (_rootIndex >= 0 && _rootIndex < widget.roots.length)
      ? widget.roots[_rootIndex]
      : null;

  MilkdropFolder? get _sub {
    final root = _root;
    if (root == null || _subIndex < 0 || _subIndex >= root.folders.length) {
      return null;
    }
    return root.folders[_subIndex];
  }

  MilkdropFolder? get _subSub {
    final sub = _sub;
    if (sub == null || _subSubIndex < 0 || _subSubIndex >= sub.folders.length) {
      return null;
    }
    return sub.folders[_subSubIndex];
  }

  @override
  void didUpdateWidget(covariant MilkdropCascadeMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_rootIndex >= widget.roots.length) _rootIndex = 0;
    _subIndex = -1;
    _subSubIndex = -1;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final root = _root;
    final sub = _sub;
    final subSub = _subSub;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        // 各列等高，列内列表独立滚动；高度由对话框内容区约束。
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _column(
            theme,
            header: l10nOf(context).milkdropFolderColumn,
            children: [
              for (var i = 0; i < widget.roots.length; i++)
                _rootRow(theme, widget.roots[i], i),
            ],
          ),
          if (root != null) ...[
            const VerticalDivider(width: 1),
            _column(
              theme,
              header: root.label,
              trailing: '${_totalPresets(root)}',
              children: [
                for (var i = 0; i < root.folders.length; i++)
                  _folderRow(
                    theme,
                    root.folders[i],
                    selected: i == _subIndex,
                    onTap: () => setState(() {
                      _subIndex = i;
                      _subSubIndex = -1;
                    }),
                  ),
                for (final preset in root.presets) _presetRow(theme, preset),
                if (root.folders.isEmpty && root.presets.isEmpty)
                  _emptyRow(theme, l10nOf(context).milkdropEmptyColumn),
              ],
            ),
          ],
          if (sub != null) ...[
            const VerticalDivider(width: 1),
            _column(
              theme,
              header: MilkdropLibrary.prettyFolderLabel(sub.label),
              trailing: '${_totalPresets(sub)}',
              children: [
                for (var i = 0; i < sub.folders.length; i++)
                  _folderRow(
                    theme,
                    sub.folders[i],
                    selected: i == _subSubIndex,
                    onTap: () => setState(() => _subSubIndex = i),
                  ),
                for (final preset in sub.presets) _presetRow(theme, preset),
                if (sub.folders.isEmpty && sub.presets.isEmpty)
                  _emptyRow(theme, l10nOf(context).milkdropEmptyColumn),
              ],
            ),
          ],
          if (subSub != null) ...[
            const VerticalDivider(width: 1),
            _column(
              theme,
              header: MilkdropLibrary.prettyFolderLabel(subSub.label),
              trailing: '${_totalPresets(subSub)}',
              children: [
                // 扫描深度到此为止（maxFolderDepth=2）：本列只有预设。
                for (final preset in subSub.presets) _presetRow(theme, preset),
                if (subSub.presets.isEmpty)
                  _emptyRow(theme, l10nOf(context).milkdropEmptyColumn),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 单列：固定列头 + 内部可滚动列表。
  ///
  /// 旧实现把所有行直接堆进 Column，12 个分类时整列高于对话框，
  /// 末尾分类被裁切、操作按钮压在内容上。现在高度由外层约束，
  /// 列表独立滚动，任意数量分类/预设都不会溢出。
  Widget _column(
    ThemeData theme, {
    required String header,
    String? trailing,
    required List<Widget> children,
  }) {
    return SizedBox(
      width: widget.width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 36,
            padding: const EdgeInsets.fromLTRB(10, 0, 8, 0),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.35),
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    header,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (trailing != null)
                  Text(
                    trailing,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.7,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.only(top: 4, bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 分类下（含子分类）的脚本总数：列头右侧的轻量计数。
  int _totalPresets(MilkdropFolder folder) {
    var total = folder.presets.length;
    for (final child in folder.folders) {
      total += _totalPresets(child);
    }
    return total;
  }

  Widget _rootRow(ThemeData theme, MilkdropFolder folder, int index) {
    final selected = index == _rootIndex;
    final canRemove = !folder.builtin && widget.onRemoveRoot != null;
    return InkWell(
      onTap: () => setState(() {
        _rootIndex = index;
        _subIndex = -1;
        _subSubIndex = -1;
      }),
      child: Container(
        color: selected
            ? theme.colorScheme.primary.withValues(alpha: 0.10)
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            Icon(
              folder.builtin
                  ? Icons.folder_special_rounded
                  : Icons.folder_rounded,
              size: 15,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                folder.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (canRemove)
              IconButton(
                key: ValueKey('milkdrop-remove-${folder.path}'),
                onPressed: () => widget.onRemoveRoot!(folder),
                icon: const Icon(Icons.close_rounded, size: 14),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 24,
                  height: 24,
                ),
                padding: EdgeInsets.zero,
                tooltip: null,
              ),
          ],
        ),
      ),
    );
  }

  Widget _folderRow(
    ThemeData theme,
    MilkdropFolder folder, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        color: selected
            ? theme.colorScheme.primary.withValues(alpha: 0.10)
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            Icon(
              Icons.folder_open_rounded,
              size: 14,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                MilkdropLibrary.prettyFolderLabel(folder.label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ),
            if (folder.folders.isNotEmpty)
              Icon(
                Icons.chevron_right_rounded,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              )
            else
              Text(
                '${folder.presets.length}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _presetRow(ThemeData theme, MilkdropEntry preset) {
    return InkWell(
      key: ValueKey('milkdrop-pick-${preset.relPath}'),
      onTap: () => widget.onPick(preset),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            Icon(
              Icons.auto_awesome_rounded,
              size: 13,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                preset.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyRow(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
