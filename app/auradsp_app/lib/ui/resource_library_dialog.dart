// resource_library_dialog.dart — 通用「资源库」选择对话框。
//
// 业主口径（2026-12-15）：
//   「DDC 和卷积脉冲文件仅选择对话框，应该将这个选择对话框改成完整的"库"
//    界面以提供完整的多目录管理（内置目录禁止移除，像脚本库一样）和加载
//    能力。」
//
// 四个资源种类（DDC / 卷积 / 脚本 / MilkDrop）共用这一套 UI：
//   * 左侧：目录行（内置锁死 + 用户可增删）
//   * 右侧：聚合条目列表（搜索、排序、大小/时间）
//   * 底部：选择 / 取消
//
// 内置目录**恒在首位带锁图标**，不可移除——与脚本库一致。
import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/selection/resource_library.dart';
import '../core/selection/resource_picker.dart';
import '../platform/adapters.dart';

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

  Future<void> _addDirectory() async {
    final picked = await PlatformAdapters.instance.picker.browse(
      ResourcePickRequest(
        title: '选择目录',
        mode: ResourcePickMode.directory,
        memorySlot: 'library.${_spec.kind}',
      ),
    );
    if (picked == null || picked.isEmpty) return;
    if (ResourceLibrary.addDir(_spec, picked)) {
      _rescan();
    }
  }

  void _removeDirectory(String dir) {
    // 内置恒不可移除；这里只处理用户目录。
    if (ResourceLibrary.removeDir(_spec, dir)) {
      _rescan();
    }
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
    return AlertDialog(
      backgroundColor: p.panel,
      title: Text(_spec.displayName.isEmpty ? '资源库' : _spec.displayName),
      content: SizedBox(
        width: 640,
        height: 460,
        child: Column(
          children: [
            // ── 目录行：内置（锁） + 用户（可删） ──
            SizedBox(
              height: 96,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  if (_spec.hasBuiltin)
                    _dirChip(label: '内置', path: _spec.builtinDir!,
                        locked: true),
                  for (final d in _userDirs)
                    _dirChip(label: '用户', path: d, locked: false,
                        onRemove: () => _removeDirectory(d)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: OutlinedButton.icon(
                      onPressed: _addDirectory,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('添加目录'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search_rounded, size: 18),
                hintText: '搜索',
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : filtered.isEmpty
                      ? const Center(child: Text('没有可用的资源'))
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
                              title: Text(e.name, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                '${e.isBuiltin ? '内置' : '用户'} · '
                                '${_fmtSize(e.bytes)} · ${_fmtDate(e.modified)}',
                                style: const TextStyle(fontSize: 11),
                              ),
                              onTap: () => setState(() => _selectedPath = e.path),
                            );
                          },
                        ),
            ),
          ],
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

  Widget _dirChip({
    required String label,
    required String path,
    required bool locked,
    VoidCallback? onRemove,
  }) {
    final p = paletteOf(context);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InputChip(
        avatar: Icon(
          locked ? Icons.lock_rounded : Icons.folder_outlined,
          size: 16,
          color: locked ? p.accent : p.textDim,
        ),
        label: Text(
          '$label: $path',
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11),
        ),
        onDeleted: locked ? null : onRemove,
        deleteIcon: locked ? null : const Icon(Icons.close_rounded, size: 14),
        onPressed: null,
      ),
    );
  }
}
