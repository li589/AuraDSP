// plugin_scan_dirs.dart —— 插件扫描目录管理区（2026-10-28 改版，P-042）。
//
// 独立文件（不再作为 plugins_page 的 part）：目录模型、平台发现、
// 勾选/全选/清除/打开/移除交互全部收敛在这里，plugins_page 只负责挂载。
//
// 布局（用户定案）：
//   [卡片头] 标题 + 说明 + 「添加目录」
//   [列表左上] 全选复选框（三态） + 清除图标按钮
//   [每行] 复选框 | 路径（内置条目带「内置」角标） | 打开文件夹 | 移除该条
// 内置目录不可移除（按钮禁用），但**可以取消勾选**（2026-10-28 修正：
// 只禁止删除，不禁止取消扫描，否则全选/清除无法表达真实全选语义）。
import 'dart:async';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../core/design.dart';
import '../../core/io/resource_gate.dart';
import '../../core/plugins/plugin_scan_dirs.dart';
import '../../core/state.dart';
import '../../core/theme.dart';
import '../../core/ui_helpers.dart';
import '../../platform/adapters.dart';
import '../../ui/aura_choice_dialog.dart';
import '../../ui/wheel_scroll.dart';
import '../widgets.dart';

bool _scanDirExists(String path) => ResourceGate.directoryExists(path);
/// UX-SET-03：保留末两段的中间省略。
String _middleEllipsisPath(String path) {
  final parts = path.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).toList();
  if (parts.length <= 2) return path;
  return '…/${parts[parts.length - 2]}/${parts.last}';
}

class PluginScanDirsSection extends StatefulWidget {
  final AppModel model;
  final VoidCallback onAddDir;
  final VoidCallback onRescan;

  const PluginScanDirsSection({
    super.key,
    required this.model,
    required this.onAddDir,
    required this.onRescan,
  });

  @override
  State<PluginScanDirsSection> createState() => _PluginScanDirsSectionState();
}

class _PluginScanDirsSectionState extends State<PluginScanDirsSection> {
  final ScrollController _scrollCtrl = ScrollController();
  // APP2-74: 存在性异步缓存，build 不做同步 stat；重扫防抖合并。
  final Map<String, bool> _existsCache = {};
  Timer? _rescanTimer;

  void _scheduleRescan() {
    _rescanTimer?.cancel();
    _rescanTimer = Timer(const Duration(milliseconds: 400), () {
      if (mounted) widget.onRescan();
    });
  }

  void _ensureExists(List<PluginScanDirEntry> entries) {
    for (final e in entries) {
      if (_existsCache.containsKey(e.path)) continue;
      _existsCache[e.path] = true; // 占位防重复发起，回来再校正
      compute(_scanDirExists, e.path).then((v) {
        if (mounted && _existsCache[e.path] != v) {
          setState(() => _existsCache[e.path] = v);
        }
      });
    }
  }

  AppModel get model => widget.model;
  VoidCallback get onAddDir => widget.onAddDir;
  VoidCallback get onRescan => widget.onRescan;

  @override
  void dispose() {
    _rescanTimer?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final entries = model.config.pluginScanDirs;
    _ensureExists(entries);

    final allOn = entries.isNotEmpty && entries.every((e) => e.enabled);
    final allOff = entries.every((e) => !e.enabled);

    return SectionCard(
      title: l.plugCustomTitle,
      hint: l.plugCustomHint,
      trailing: AuraTracedAction(
        id: 'plug.scanDirs.add',
        section: 'plugins',
        label: l.plugCustomAdd,
        builder: (_, report) => OutlinedButton.icon(
          onPressed: () {
            report();
            onAddDir();
          },
          icon: const Icon(Icons.create_new_folder_rounded, size: 15),
          label: Text(l.plugCustomAdd),
          style: OutlinedButton.styleFrom(
            foregroundColor: p.accent,
            side: BorderSide(color: p.accent.withValues(alpha: 0.4)),
            visualDensity: VisualDensity.compact,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 列表左上：全选（三态） + 清除
          Row(
            children: [
              SizedBox(
                width: context.touchTargetAtLeast(30),
                height: context.touchTargetAtLeast(30),
                child: AuraTracedAction(
                  id: 'plug.scanDirs.selectAll',
                  section: 'plugins',
                  widget: 'checkbox',
                  label: l.plugScanDirsSelectAll,
                  builder: (_, report) => Checkbox(
                    value: allOn ? true : (allOff ? false : null),
                    tristate: true,
                    onChanged: (_) {
                      // APP2-74: 混合态点击先全选，而非 tristate 循环全清。
                      report(!allOn);
                      model.setAllPluginScanDirsEnabled(!allOn);
                      _scheduleRescan();
                    },
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
              Flexible(
                // UX-SET-14：全选标签可点。
                child: InkWell(
                  onTap: () {
                    model.setAllPluginScanDirsEnabled(!allOn);
                    _scheduleRescan();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      l.plugScanDirsSelectAll,
                      style: captionOf(p),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              AuraTracedAction(
                id: 'plug.scanDirs.clearAll',
                section: 'plugins',
                label: l.plugScanDirsClear,
                builder: (_, report) => IconButton(
                  tooltip: l.plugScanDirsClear,
                  onPressed: allOff
                      ? null
                      : () {
                          report();
                          model.setAllPluginScanDirsEnabled(false);
                          _scheduleRescan();
                        },
                  icon: const Icon(Icons.deselect_rounded, size: 16),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints(
                    minWidth: context.touchTargetAtLeast(26),
                    minHeight: context.touchTargetAtLeast(26),
                  ),
                ),
              ),
              // 计数贴右：末位固定宽度，文本强制右对齐到卡片右边界。
              // 2026-12-15 修正：旧写法 Spacer + Flexible(textAlign.end) 只是
              // 在弹性区间内右对齐，视觉上仍偏左；改为占满剩余宽度并
              // 显式 right 对齐，与卡片右边缘齐平。
              Expanded(
                child: Text(
                  l.plugScanDirsEnabledCount(
                    entries.where((e) => e.enabled).length,
                    entries.length,
                  ),
                  style: captionOf(p, color: p.textDim),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          ),
          const SizedBox(height: AuraSpace.xs),
          if (entries.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: AuraSpace.sm),
              alignment: Alignment.centerLeft,
              child: Text(l.plugCustomEmpty, style: captionOf(p)),
            )
          else
            Container(
              // UX-SET-22：窄屏随页展开。
              constraints: BoxConstraints(
                maxHeight: context.isCompactWidth ? double.infinity : 220,
              ),
              decoration: BoxDecoration(
                color: p.panelRaised,
                borderRadius: BorderRadius.circular(AuraRadius.sm),
                border: Border.all(color: p.hairline),
              ),
              // 内嵌列表：滚轮只在列表内滚（到边不带动整页），
              // 滚动条按系统原控件行为——滚动时出现、停手延时淡出。
              child: ScrollTrap(
                child: Scrollbar(
                  controller: _scrollCtrl,
                  child: ListView.separated(
                    controller: _scrollCtrl,
                    physics: const AuraListScrollPhysics(),
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      thickness: 1,
                      color: p.hairline.withValues(alpha: 0.6),
                    ),
                    itemBuilder: (context, index) {
                      final e = entries[index];
                      return _ScanDirRow(
                        entry: e,
                        // 录制 id 用列表序号而不是目录路径（S2）：路径是用户的
                        // 本机目录，不进调试录制。
                        rowIndex: index,
                        exists: _existsCache[e.path] ?? true,
                        onToggle: (v) {
                          model.setPluginScanDirEnabled(e.path, v);
                          _scheduleRescan();
                        },
                        onOpen: () =>
                            PlatformAdapters.instance.shell.openPath(e.path),
                        // UX-SET-31：长按复制路径。
                        onLongPress: () async {
                          await Clipboard.setData(
                            ClipboardData(text: e.path),
                          );
                          model.postNotice(l.setUxPathCopied);
                        },
                        onRemove: e.builtin
                            ? null
                            : () async {
                                // UX-SET-13：移除前确认，写明不删文件。
                                final choice =
                                    await showAuraChoiceDialog<bool>(
                                  context: context,
                                  icon: Icons.warning_amber_rounded,
                                  title: l.setUxConfirmRemoveDirTitle,
                                  message:
                                      l.setUxConfirmRemoveDirBody(e.path),
                                  blocking: false,
                                  actions: [
                                    AuraChoiceAction(
                                      label: l.dlgCancel,
                                      value: false,
                                    ),
                                    AuraChoiceAction(
                                      label: l.plugScanDirsRemove,
                                      value: true,
                                      primary: true,
                                    ),
                                  ],
                                );
                                if (choice != true) return;
                                model.removePluginScanDir(e.path);
                                _scheduleRescan();
                              },
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ScanDirRow extends StatelessWidget {
  final PluginScanDirEntry entry;

  /// 在列表里的序号，只用来派生本行三个控件的录制 id。
  final int rowIndex;
  final bool exists;
  final ValueChanged<bool> onToggle;
  final VoidCallback onOpen;
  final VoidCallback? onLongPress;
  final VoidCallback? onRemove;

  const _ScanDirRow({
    required this.entry,
    required this.rowIndex,
    required this.exists,
    required this.onToggle,
    required this.onOpen,
    this.onLongPress,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final rowId = 'plug.scanDirs.row#$rowIndex';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: context.touchTargetAtLeast(30),
            height: context.touchTargetAtLeast(30),
            child: AuraTracedAction(
              id: '$rowId.enable',
              section: 'plugins',
              widget: 'checkbox',
              builder: (_, report) => Checkbox(
                value: entry.enabled,
                onChanged: (v) {
                  report(v ?? false);
                  onToggle(v ?? false);
                },
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
          Icon(
            exists ? Icons.folder_rounded : Icons.folder_off_rounded,
            size: 15,
            color: exists ? p.textDim : p.warning,
          ),
          const SizedBox(width: 6),
          Expanded(
            // UX-SET-14/31：路径区点按切换勾选、长按复制路径。
            child: InkWell(
              onTap: () => onToggle(!entry.enabled),
              onLongPress: onLongPress,
              child: Tooltip(
              message: entry.path,
              waitDuration: const Duration(milliseconds: 600),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                _middleEllipsisPath(entry.path),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoOf(p, size: 11, color: exists ? p.text : p.textDim),
                ),
              ),
              ),
            ),
          ),
          if (entry.builtin) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: l.plugScanDirsBuiltinHint,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  l.plugScanDirsBuiltin,
                  style: TextStyle(
                    fontSize: 9,
                    color: p.accent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
          // 失效标记与脚本库统一（资源计划 P2 / Part B3）：此前
          // 只有图标/颜色变化、无文字说明，用户无从知道目录已
          // 失效；现补警告图标 + 气泡，与脚本库三件套对齐。
          if (!exists) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: l.plugScanDirInvalid,
              child: Icon(
                Icons.warning_amber_rounded,
                size: 14,
                color: p.warning,
              ),
            ),
          ],
          AuraTracedAction(
            id: '$rowId.open',
            section: 'plugins',
            label: l.plugOpenFolder,
            builder: (_, report) => IconButton(
              tooltip: l.plugOpenFolder,
              onPressed: exists
                  ? () {
                      report();
                      onOpen();
                    }
                  : null,
              icon: const Icon(Icons.folder_open_rounded, size: 15),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              // UX-SET-13：打开/移除命中触屏抬到 44 并拉开间距。
              constraints: BoxConstraints(
                minWidth: context.touchTargetAtLeast(28),
                minHeight: context.touchTargetAtLeast(28),
              ),
            ),
          ),
          const SizedBox(width: AuraSpace.xs),
          AuraTracedAction(
            id: '$rowId.remove',
            section: 'plugins',
            label: l.plugScanDirsRemove,
            builder: (_, report) => IconButton(
              tooltip: onRemove == null
                  ? l.plugScanDirsBuiltinHint
                  : l.plugScanDirsRemove,
              onPressed: onRemove == null
                  ? null
                  : () {
                      report();
                      onRemove!();
                    },
              icon: const Icon(Icons.remove_circle_outline_rounded, size: 15),
              color: onRemove == null
                  ? p.textDim.withValues(alpha: 0.35)
                  : p.error,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints(
                minWidth: context.touchTargetAtLeast(28),
                minHeight: context.touchTargetAtLeast(28),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
