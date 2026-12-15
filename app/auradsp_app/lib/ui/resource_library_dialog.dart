// resource_library_dialog.dart — 通用「资源库」选择对话框。
//
// 业主口径（2026-12-15）：
//   「DDC 和卷积脉冲文件仅选择对话框，应该将这个选择对话框改成完整的"库"
//    界面以提供完整的多目录管理（内置目录禁止移除，像脚本库一样）和加载
//    能力。」
//
// 2026-12-15 第二轮返工（业主截图三处问题）：
//   * 目录区把整条绝对路径塞进 chip → 宽度失控、窄屏挤爆。改为「目录行列表」：
//     每行左侧锁/文件夹图标 + 名称（目录末段）+ 灰色缩略路径，右侧移除按钮，
//     垂直排列，宽度自适应，窄屏不再溢出。
//   * 对话框固定 640×460 → 窄屏被裁。改为按可用空间取 min(640, 可用宽),
//     min(460, 可用高)，并给内容加最小可用尺寸兜底。
//   * Android 点「添加目录」无反应：SAF 的目录树拿不到真实路径，
//     AndroidSafDialog.selectDirectory 直接返回 null，旧实现静默 return，
//     用户以为按钮坏了。改为统一走 AuraPathPickerDialog（可手动输入 + 原生
//     选择器双通道），Android 上手动输入可用；取消/失败均有明确反馈。
//
// 四个资源种类（DDC / 卷积 / 脚本 / MilkDrop）共用这一套 UI：
//   * 上部：目录管理（内置锁死 + 用户可增删）
//   * 中部：聚合条目列表（搜索）
//   * 底部：选择 / 取消
//
// 内置目录**恒在首位带锁图标**，不可移除——与脚本库一致。
import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/selection/resource_library.dart';
import '../core/theme.dart';
import 'aura_dialog.dart';
import 'path_picker_dialog.dart';
/// 打开资源库对话框，返回选中的条目（取消返回 null）。
Future<ResourceLibraryEntry?> showResourceLibraryDialog({
  required BuildContext context,
  required ResourceLibrarySpec spec,
  String? initialPath,
}) {
  return showDialog<ResourceLibraryEntry>(
    context: context,
    builder: (_) => ResourceLibraryDialog(
      spec: spec,
      initialPath: initialPath,
    ),
  );
}

class ResourceLibraryDialog extends StatefulWidget {
  const ResourceLibraryDialog({
    super.key,
    required this.spec,
    this.initialPath,
  });

  final ResourceLibrarySpec spec;
  final String? initialPath;

  @override
  State<ResourceLibraryDialog> createState() => _ResourceLibraryDialogState();
}

class _ResourceLibraryDialogState extends State<ResourceLibraryDialog> {
  List<ResourceLibraryEntry> _entries = const [];
  List<String> _userDirs = const [];
  String _query = '';
  String? _selectedPath;
  bool _loading = true;

  ResourceLibrarySpec get _spec => widget.spec;

  @override
  void initState() {
    super.initState();
    _selectedPath = widget.initialPath;
    _rescan();
  }

  void _rescan() {
    setState(() => _loading = true);
    try {
      _userDirs = ResourceLibrary.customDirs(_spec);
      _entries = ResourceLibrary.scan(_spec);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 添加目录：统一走 AuraPathPickerDialog（手输 + 原生选择器双通道）。
  /// Android 上原生目录选择不可用（SAF 无真实路径），手输仍可用；
  /// 用户取消/无效路径都不会静默——AuraPathPickerDialog 自带错误提示。
  Future<void> _addDirectory() async {
    final picked = await AuraPathPickerDialog.show(
      context,
      title: '添加目录',
      mode: ResourcePickMode.directory,
      memorySlot: 'library.${_spec.kind}',
    );
    if (!mounted) return;
    final trimmed = (picked ?? '').trim();
    if (trimmed.isEmpty) return;
    if (ResourceLibrary.addDir(_spec, trimmed)) {
      _rescan();
    } else {
      _toast('该目录已在列表中');
    }
  }

  void _removeDirectory(String dir) {
    // 内置恒不可移除；这里只处理用户目录。
    if (ResourceLibrary.removeDir(_spec, dir)) {
      _rescan();
    }
  }

  void _toast(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  List<ResourceLibraryEntry> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    return _entries
        .where((e) => e.name.toLowerCase().contains(q))
        .toList(growable: false);
  }

  String _fmtSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _fmtDate(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final filtered = _filtered;

    // 窄屏自适应：沿用项目统一浮层约束（设计上限 ∩ 视口可用空间）。
    // 显式尺寸供 AlertDialog 取 intrinsic，外层 AuraDialogConstraints
    // 会在窄屏把它收窄到视口内，不再被裁。
    return AlertDialog(
      backgroundColor: p.panel,
      title: Text(_spec.displayName.isEmpty ? '资源库' : _spec.displayName),
      content: AuraDialogConstraints(
        maxWidth: 640,
        maxHeight: 460,
        child: SizedBox(
          width: 640,
          height: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── 目录管理：垂直列表（窄屏不溢出） ──
              _DirList(
                spec: _spec,
                userDirs: _userDirs,
                onRemove: _removeDirectory,
              ),
              const SizedBox(height: AuraSpace.xs),
              OutlinedButton.icon(
                onPressed: _addDirectory,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('添加目录'),
              ),
              const SizedBox(height: AuraSpace.sm),
              TextField(
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search_rounded, size: 18),
                  hintText: '搜索',
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: AuraSpace.sm),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : filtered.isEmpty
                        ? Center(
                            child: Text(
                              _entries.isEmpty ? '没有可用的资源' : '没有匹配的资源',
                              style: captionOf(p, color: p.textDim),
                            ),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final e = filtered[i];
                              final sel = e.path == _selectedPath;
                              return ListTile(
                                dense: true,
                                selected: sel,
                                leading: Icon(
                                  e.isBuiltin
                                      ? Icons.lock_outline_rounded
                                      : Icons.insert_drive_file_outlined,
                                  size: 18,
                                ),
                                title: Text(
                                  e.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${e.isBuiltin ? '内置' : '用户'} · '
                                  '${_fmtSize(e.bytes)} · ${_fmtDate(e.modified)}',
                                  style: const TextStyle(fontSize: 11),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () =>
                                    setState(() => _selectedPath = e.path),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _selectedPath == null
              ? null
              : () {
                  final hit = _entries
                      .where((e) => e.path == _selectedPath)
                      .cast<ResourceLibraryEntry?>()
                      .firstWhere((e) => true, orElse: () => null);
                  Navigator.of(context).pop(hit);
                },
          child: const Text('选择'),
        ),
      ],
    );
  }
}

/// 目录列表：内置恒在首位（锁，不可移除）+ 用户目录（可移除）。
/// 每行「图标 + 名称 + 缩略路径 + （移除按钮）」，垂直排列，宽度自适应。
class _DirList extends StatelessWidget {
  const _DirList({
    required this.spec,
    required this.userDirs,
    required this.onRemove,
  });

  final ResourceLibrarySpec spec;
  final List<String> userDirs;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final hasBuiltin = spec.hasBuiltin;
    if (!hasBuiltin && userDirs.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text('尚未配置目录', style: captionOf(p, color: p.textDim)),
      );
    }
    return Container(
      constraints: const BoxConstraints(maxHeight: 132),
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline),
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 2),
        children: [
          if (hasBuiltin)
            _DirRow(
              icon: Icons.lock_rounded,
              iconColor: p.accent,
              label: '内置',
              path: spec.builtinDir!,
              onRemove: null,
            ),
          for (final d in userDirs)
            _DirRow(
              icon: Icons.folder_outlined,
              iconColor: p.textDim,
              label: '用户',
              path: d,
              onRemove: () => onRemove(d),
            ),
        ],
      ),
    );
  }
}

class _DirRow extends StatelessWidget {
  const _DirRow({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.path,
    required this.onRemove,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String path;
  final VoidCallback? onRemove;

  static String _leaf(String path) {
    final norm = path.replaceAll('\\', '/');
    final parts = norm.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return path;
    return parts.last;
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 15, color: iconColor),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 9,
                color: iconColor,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 6),
          // 名称：末段目录名，权重高
          Flexible(
            child: Text(
              _leaf(path),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: labelOf(p),
            ),
          ),
          const SizedBox(width: 8),
          // 路径：缩略显示，视觉从属
          Flexible(
            flex: 2,
            child: Tooltip(
              message: path,
              waitDuration: const Duration(milliseconds: 600),
              child: Text(
                path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoOf(p, size: 10, color: p.textDim),
              ),
            ),
          ),
          if (onRemove != null)
            IconButton(
              tooltip: '移除该目录',
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded, size: 14),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            )
          else
            const SizedBox(width: 26),
        ],
      ),
    );
  }
}
