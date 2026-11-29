// MilkDrop 根目录装载：把"内置目录 + 用户目录"变成级联菜单能吃的树。
//
// 约定：
//   · 内置根只读（`builtin == true`），来源是安装后的 milkdrop/ 目录；
//   · 用户根可删（`builtin == false`），来源是记忆里的目录列表；
//   · 不存在/为空的目录直接跳过——菜单里不出现点进去什么都没有的项。
// 文件系统访问集中在这里，扫描规则仍在 MilkdropLibrary（纯函数、可单测）。

import 'dart:io';

import 'milkdrop_library.dart';

/// 真实文件系统的列目录实现（生产用）。
List<MilkdropDirItem> fileSystemLister(String dirPath) {
  final dir = Directory(dirPath);
  if (!dir.existsSync()) return const [];
  final items = <MilkdropDirItem>[];
  for (final entity in dir.listSync(followLinks: false)) {
    final name = entity.uri.pathSegments.lastWhere(
          (s) => s.isNotEmpty,
          orElse: () => '',
        );
    if (name.isEmpty) continue;
    items.add(
      MilkdropDirItem(
        name: name,
        isDirectory: entity is Directory,
      ),
    );
  }
  return items;
}

/// 根目录装载器。
abstract final class MilkdropRoots {
  /// 内置根的显示名（菜单第一列）。
  static const String builtinLabel = '内置';

  /// 组装根列表。[userDirs] 里重复/空白的项会被忽略。
  static List<MilkdropFolder> build({
    required String? builtinDir,
    required Iterable<String> userDirs,
    MilkdropLister lister = fileSystemLister,
  }) {
    final roots = <MilkdropFolder>[];

    if (builtinDir != null && builtinDir.isNotEmpty) {
      final root = MilkdropLibrary.scanFolder(
        root: builtinDir,
        label: builtinLabel,
        builtin: true,
        list: lister,
      );
      if (!root.isEmpty) roots.add(root);
    }

    final seen = <String>{};
    for (final raw in userDirs) {
      final dir = raw.trim();
      if (dir.isEmpty || !seen.add(dir)) continue;
      final root = MilkdropLibrary.scanFolder(
        root: dir,
        label: _labelOf(dir),
        builtin: false,
        list: lister,
      );
      if (!root.isEmpty) roots.add(root);
    }
    return roots;
  }

  /// 用户根的标签取目录名，取不到时退回全路径（至少能分辨）。
  static String _labelOf(String dir) {
    final parts = dir
        .split(RegExp(r'[\\/]'))
        .where((s) => s.isNotEmpty)
        .toList();
    return parts.isEmpty ? dir : parts.last;
  }
}
