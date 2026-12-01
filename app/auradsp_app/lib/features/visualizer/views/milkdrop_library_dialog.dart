// MilkDrop 预设库对话框：级联菜单 + 用户目录增删。
//
// 三件事：
//   1. 根 = 内置目录（安装后的 milkdrop/，只读）+ 用户目录（记忆里，可删）；
//   2. 目录树由 MilkdropRoots/MilkdropLibrary 扫描，本组件不碰文件系统；
//   3. 选中脚本后关闭并回调，持久化与样式切换由调用方负责。

import 'package:flutter/material.dart';

import '../../../core/ui_helpers.dart';
import '../plugins/milkdrop_library.dart';
import '../plugins/milkdrop_roots.dart';
import 'milkdrop_cascade_menu.dart';

class MilkdropLibraryDialog extends StatefulWidget {
  const MilkdropLibraryDialog({
    super.key,
    this.builtinDir,
    this.initialUserDirs = const [],
    required this.onPick,
    this.pickDirectory,
    this.onUserDirsChanged,
    this.lister = fileSystemLister,
  });

  /// 内置根目录（安装后的 milkdrop/）；为空则不显示该根。
  final String? builtinDir;

  final List<String> initialUserDirs;
  final ValueChanged<MilkdropEntry> onPick;

  /// 返回用户选择的目录；为 null 时不显示"添加目录"按钮。
  final Future<String?> Function()? pickDirectory;

  /// 目录列表变化时回调（调用方写回记忆）。
  final ValueChanged<List<String>>? onUserDirsChanged;

  final MilkdropLister lister;

  @override
  State<MilkdropLibraryDialog> createState() => _MilkdropLibraryDialogState();
}

class _MilkdropLibraryDialogState extends State<MilkdropLibraryDialog> {
  late final List<String> _userDirs =
      List<String>.from(widget.initialUserDirs);
  late List<MilkdropFolder> _roots;

  // _scan 经 l10nOf(context) 读继承部件，禁止在 initState 内调用
  // （框架断言：dependOnInheritedWidgetOfExactType 在 initState
  // 完成前被调用——TST-4 用例实证，2026-12-01 修）。首次扫描放
  // didChangeDependencies：其在 initState 后、build 前执行，
  // 本地化变化时重扫亦无害（数据同源）。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _roots = _scan();
  }

  List<MilkdropFolder> _scan() => MilkdropRoots.build(
        builtinDir: widget.builtinDir,
        userDirs: _userDirs,
        lister: widget.lister,
        builtinRootLabel: l10nOf(context).milkdropBuiltinRoot,
      );

  void _mutateDirs(void Function(List<String> dirs) change) {
    setState(() {
      change(_userDirs);
      _roots = _scan();
    });
    widget.onUserDirsChanged?.call(List<String>.unmodifiable(_userDirs));
  }

  Future<void> _addDirectory() async {
    final picker = widget.pickDirectory;
    if (picker == null) return;
    final dir = await picker();
    if (dir == null || dir.isEmpty) return;
    if (_userDirs.contains(dir)) return;
    _mutateDirs((dirs) => dirs.add(dir));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = l10nOf(context);
    return AlertDialog(
      title: Text(l.milkdropLibraryTitle),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 560,
        height: 360,
        child: _roots.isEmpty
            ? Center(child: Text(l.milkdropEmptyLibrary))
            : MilkdropCascadeMenu(
                roots: _roots,
                onPick: (entry) {
                  Navigator.of(context).pop(entry);
                  widget.onPick(entry);
                },
                onRemoveRoot: (folder) => _mutateDirs(
                  (dirs) => dirs.remove(folder.path),
                ),
              ),
      ),
      actions: [
        if (widget.pickDirectory != null)
          TextButton.icon(
            key: const ValueKey('milkdrop-add-directory'),
            onPressed: _addDirectory,
            icon: const Icon(Icons.create_new_folder_outlined, size: 16),
            label: Text(l.milkdropAddDirectory),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: Text(
            l.milkdropClose,
            style: theme.textTheme.labelLarge,
          ),
        ),
      ],
    );
  }
}
