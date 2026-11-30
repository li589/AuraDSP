// MilkDrop 根目录装载：把"内置目录 + 用户目录"变成级联菜单能吃的树。
//
// 约定：
//   · 内置根只读（`builtin == true`），来源是安装后的 milkdrop/ 目录；
//   · 用户根可删（`builtin == false`），来源是记忆里的目录列表；
//   · 不存在/为空的目录直接跳过——菜单里不出现点进去什么都没有的项。
// 文件系统访问集中在这里，扫描规则仍在 MilkdropLibrary（纯函数、可单测）。

import 'dart:io';

import '../../../core/error_sink.dart';
import 'milkdrop_library.dart';

/// 真实文件系统的列目录实现（生产用）。
///
/// VIZ-5（2026-11-30 增量审查）：本函数承诺「不存在/为空的目录
/// 返回空表」——existsSync 通过后 listSync 仍可能抛
/// FileSystemException（无读权限、检查与枚举之间目录被删/被换），
/// 此前异常直接穿透调用方的 build。此处吞为统一降级：返回空表。
List<MilkdropDirItem> fileSystemLister(String dirPath) {
  try {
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
  } catch (e, st) {
    swallow(e, st);
    return const [];
  }
}

/// 根目录装载器。
abstract final class MilkdropRoots {
  /// 内置根的默认显示名（语言中立兜底；UI 调用 build 时传 l10n 文案）。
  static const String builtinLabel = 'Builtin';

  /// 解析内置根目录：清单声明 → 运行目录约定 → 内置脚本落盘处，取第一个
  /// 真正含脚本的。打包后的脚本在 `<exeDir>/resources/milkdrop`，但
  /// `builtin_dirs.json` 目前并不总是存在，所以不能只依赖清单。
  static String? resolveBuiltinDir({
    String? manifestDir,
    String? exeDir,
    String? fallback,
    MilkdropLister lister = fileSystemLister,
  }) {
    final candidates = <String>[
      if (manifestDir != null && manifestDir.isNotEmpty) manifestDir,
      if (exeDir != null && exeDir.isNotEmpty)
        '$exeDir${Platform.pathSeparator}resources'
            '${Platform.pathSeparator}milkdrop',
      if (fallback != null && fallback.isNotEmpty) fallback,
    ];
    for (final dir in candidates) {
      final root = MilkdropLibrary.scanFolder(
        root: dir,
        label: builtinLabel,
        builtin: true,
        list: lister,
      );
      if (!root.isEmpty) return dir;
    }
    return null;
  }

  /// 组装根列表。[userDirs] 里重复/空白的项会被忽略。
  static List<MilkdropFolder> build({
    required String? builtinDir,
    required Iterable<String> userDirs,
    MilkdropLister lister = fileSystemLister,
    String builtinRootLabel = builtinLabel,
  }) {
    final roots = <MilkdropFolder>[];

    if (builtinDir != null && builtinDir.isNotEmpty) {
      final root = MilkdropLibrary.scanFolder(
        root: builtinDir,
        label: builtinRootLabel,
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
