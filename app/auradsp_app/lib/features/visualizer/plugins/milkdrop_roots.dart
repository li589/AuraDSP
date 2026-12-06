// MilkDrop 内置根定位：找出安装后真正含脚本的 milkdrop/ 目录。
//
// 约定：
//   · 只读探测：清单声明 → 运行目录约定 → 内置脚本落盘处；
//   · 不存在/为空的候选直接跳过，不把空目录交给扫描器；
//   · 内置库的浏览与导入分类由底栏二级列表消费
//     MilkdropPresetScanner.scanDirectory / scanUserDirectory 的结果。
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
}
