// MilkDrop 库：显示名与目录扫描的唯一裁决点。
//
// 背景（2026-11-29 方案 §3.3）：
//   · 下拉与底栏各自派生名字——下拉取声明名、底栏直接取文件名——同一个预设
//     会显示成两个名字。"叫什么"必须只有一个函数。
//   · 预设按文件夹分类（最多两级，a/b/xxx.milk），内置目录只读；
//     浏览入口统一在底栏下拉的 MilkDrop 二级列表，本文件只提供
//     名称裁决与目录树扫描（内置根探测用）。

import '../../../core/error_sink.dart';
import 'milkdrop_preset.dart';

/// 目录项（扫描回调的最小单位，不含 IO 实现）。
class MilkdropDirItem {
  const MilkdropDirItem({required this.name, required this.isDirectory});

  final String name;
  final bool isDirectory;
}

/// 列目录的回调：测试注入内存树，生产注入真实文件系统。
/// 只返回直接子项的名字与类型，扫描器自己决定递归与排序。
typedef MilkdropLister = List<MilkdropDirItem> Function(String dirPath);

/// 一个可播放的预设。
class MilkdropEntry {
  const MilkdropEntry({
    required this.path,
    required this.relPath,
    required this.displayName,
  });

  /// 绝对路径（交给引擎加载）。
  final String path;

  /// 相对根目录的路径（`A/B/x.milk`），用于记忆与去重；换根目录不失效。
  final String relPath;

  /// 唯一显示名（下拉、底栏、提示共用）。
  final String displayName;
}

/// 扫描出的目录节点。
class MilkdropFolder {
  const MilkdropFolder({
    required this.path,
    required this.label,
    required this.builtin,
    required this.folders,
    required this.presets,
  });

  final String path;
  final String label;

  /// 内置目录禁止删除；用户目录可删（只移除登记，不删磁盘）。
  final bool builtin;

  final List<MilkdropFolder> folders;
  final List<MilkdropEntry> presets;

  bool get isEmpty => folders.isEmpty && presets.isEmpty;
}

/// MilkDrop 预设库的纯函数集合（无 IO，便于单测）。
abstract final class MilkdropLibrary {
  /// 可识别的脚本扩展名（小写，含点）。
  static const List<String> extensions = <String>['.milk', '.milkdrop'];

  /// 允许的最深文件夹层数（a/b/xxx.milk → 2）。
  static const int maxFolderDepth = 2;

  /// 单个目录最多收录的条目数：防超大目录把菜单拖垮。
  static const int maxPerDir = 200;

  /// APP2-147: 整棵树总量帽，单目录帽之外再封顶。
  static const int maxTotal = 2000;

  /// 预设显示名，唯一裁决点。
  ///
  /// 优先级：文件内声明名 → 文件名（去扩展名）→ "Unnamed"（文件名为空的
  /// 病理边角，语言中立兜底，不走 l10n）。
  /// 声明名会 trim，纯空白视为未声明——否则 UI 会出现一行看不见的空标签。
  static String displayName(String filePath, {String? declared}) {
    final trimmed = declared?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;

    final name = filePath.split(RegExp(r'[\\/]')).last.trim();
    for (final ext in extensions) {
      if (name.toLowerCase().endsWith(ext)) {
        final stem = name.substring(0, name.length - ext.length).trim();
        if (stem.isNotEmpty) return stem;
      }
    }
    return name.isNotEmpty ? name : 'Unnamed';
  }

  /// 判断文件名是否是 MilkDrop 脚本（大小写不敏感）。
  static bool isPresetFile(String name) {
    final lower = name.toLowerCase();
    return extensions.any(lower.endsWith);
  }

  /// 当前选中预设的标签：先在已登记的预设里按路径找声明名，找不到才回退
  /// 文件名。`builtin:cosmic_warp` 这类伪路径只有登记表认识，直接派生会
  /// 显示成 `builtin:cosmic_warp`。
  static String labelFor(String? path, Iterable<MilkdropPreset> presets) {
    if (path == null || path.isEmpty) return '';
    for (final preset in presets) {
      if (preset.matchesReference(path)) return preset.name;
    }
    // 旧会话恢复的 builtin:id 不在扫描表内（表里是真实文件路径），
    // 但仍要显示声明名，而不是把伪路径原样上屏。
    if (MilkdropPreset.isBuiltinPath(path)) {
      for (final legacy in MilkdropPreset.builtInPresets) {
        if (legacy.filePath == path) return legacy.name;
      }
    }
    return displayName(path);
  }

  /// 预设分组键：直接导入的单文件 Common 用 `file:` 前缀，文件夹
  /// 分类用 `dir:` 前缀（与 HUD 菜单的 _MilkdropGroup.key 同构）。
  static String presetGroupKey({
    required String category,
    required bool isLooseFile,
  }) => '${isLooseFile ? 'file' : 'dir'}:${category.trim()}';

  /// 预设分组的唯一排序口径：单文件 Common 最前，其余按原始文件夹名
  /// （保留 `01_` 等排序前缀）不区分大小写排序。菜单列表与底栏左右
  /// 切换必须共用本函数，否则左右切换顺序会与预设库文件夹顺序脱节。
  static int comparePresetGroupKeys(String a, String b) {
    final aLoose = a.startsWith('file:');
    final bLoose = b.startsWith('file:');
    if (aLoose != bLoose) return aLoose ? -1 : 1;
    final aCat = a.substring(a.indexOf(':') + 1).trim().toLowerCase();
    final bCat = b.substring(b.indexOf(':') + 1).trim().toLowerCase();
    final byCat = aCat.compareTo(bCat);
    if (byCat != 0) return byCat;
    return a.toLowerCase().compareTo(b.toLowerCase());
  }

  /// 文件夹显示名：去掉 `01_` 这类排序前缀、下划线/连字符转空格并
  /// 首字母大写。只影响显示，路径与持久化仍用原始目录名。
  static String prettyFolderLabel(String raw) {
    final parts = raw
        .split(RegExp(r'[\\/]'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty);
    final labels = <String>[];
    for (final part in parts) {
      var s = part.replaceFirst(RegExp(r'^\d+[_\-\s]+'), '');
      if (s.isEmpty) s = part;
      s = s.replaceAll(RegExp(r'[_-]+'), ' ').trim();
      if (s.isEmpty) {
        labels.add(part);
        continue;
      }
      labels.add(
        s
            .split(' ')
            .where((w) => w.isNotEmpty)
            .map((w) => w[0].toUpperCase() + w.substring(1))
            .join(' '),
      );
    }
    return labels.isEmpty ? raw : labels.join(' / ');
  }

  /// 扫描一棵目录树。[depth] 从 0 起，达到 [maxFolderDepth] 后不再进入子目录。
  ///
  /// 规则：目录在前、文件在后，各自按小写名字排序；空目录被丢弃（菜单里不留
  /// 死项）；单目录最多 [maxPerDir] 项。
  static MilkdropFolder scanFolder({
    required String root,
    required String label,
    required bool builtin,
    required MilkdropLister list,
    String relPrefix = '',
    int depth = 0,
    int maxTotalEntries = maxTotal,
    List<int>? budget,
  }) {
    final remaining = budget ?? [maxTotalEntries];
    // VIZ-5（2026-11-30 增量审查）：lister 抛错（目录不可读/枚举
    // 中消失）按空目录处理，不得穿透到 UI build——resolveBuiltinDir
    // 的候选回退也依赖这一点（首候选抛错时继续试下一候选）。
    List<MilkdropDirItem> items;
    try {
      items = list(root);
    } catch (e, st) {
      swallow(e, st);
      items = const [];
    }

    final presets = <MilkdropEntry>[];
    final folderNames = <String>[];
    for (final item in items) {
      if (item.isDirectory) {
        folderNames.add(item.name);
      } else if (isPresetFile(item.name)) {
        final rel = relPrefix.isEmpty ? item.name : '$relPrefix/${item.name}';
        presets.add(
          MilkdropEntry(
            path: '$root/${item.name}',
            relPath: rel,
            displayName: displayName(item.name),
          ),
        );
      }
    }

    presets.sort(
      (a, b) =>
          a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
    );
    final cap = remaining[0] < maxPerDir ? remaining[0] : maxPerDir;
    if (presets.length > cap) {
      presets.removeRange(cap < 0 ? 0 : cap, presets.length);
    }
    remaining[0] -= presets.length;

    folderNames.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final folders = <MilkdropFolder>[];
    if (depth < maxFolderDepth) {
      for (final name in folderNames) {
        final childRel = relPrefix.isEmpty ? name : '$relPrefix/$name';
        if (remaining[0] <= 0) break;
        final child = scanFolder(
          root: '$root/$name',
          label: name,
          builtin: builtin,
          list: list,
          relPrefix: childRel,
          depth: depth + 1,
          budget: remaining,
        );
        // 空目录不进菜单：点进去什么都没有，比不显示更糟。
        if (!child.isEmpty) folders.add(child);
      }
    }

    return MilkdropFolder(
      path: root,
      label: label,
      builtin: builtin,
      folders: folders,
      presets: presets,
    );
  }
}
