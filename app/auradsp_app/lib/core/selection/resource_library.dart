// resource_library.dart — 通用「资源库」内核（DDC / 卷积 / 脚本 / MilkDrop 共用）。
//
// 业主口径（2026-12-15）：
//   「DDC 和卷积脉冲文件仅选择对话框，应该将这个选择对话框改成完整的"库"
//    界面以提供完整的多目录管理（内置目录禁止移除，像脚本库一样）和加载
//    能力。」
//
// 本文件是**与具体资源种类无关**的数据层：给一个 ResourceLibrarySpec，
// 它负责
//   * 聚合「内置目录 + 用户添加的多个外部目录」
//   * 单文件大小/可读性门检（走 ResourceGate，与脚本库同口径）
//   * 目录列表的持久化（每 kind 一个 slot，走 DocumentStore）
//   * **内置目录恒在首位且不可移除**
//
// UI 层（ui/resource_library_dialog.dart）与各调用点只与本接口交互。
import 'dart:io';

import '../config.dart';
import '../error_sink.dart';
import '../io/builtin_dirs.dart';
import '../io/document_store.dart';
import '../io/resource_gate.dart';

/// 一条库条目。
class ResourceLibraryEntry {
  const ResourceLibraryEntry({
    required this.name,
    required this.path,
    required this.source,
    required this.bytes,
    required this.modified,
    this.kind = '',
    this.group = 'Common',
  });

  /// 显示名（文件名去扩展名）。
  final String name;

  /// 绝对路径。
  final String path;

  /// 来源：'builtin'（内置，不可移除）/ 'user:<目录下标>'。
  final String source;

  /// 文件字节数。
  final int bytes;

  /// 最后修改时间。
  final DateTime modified;

  /// 预留：子类型（如 milkdrop 的分类目录名）。
  final String kind;

  /// 分组名：一级子目录名；根目录直放的文件为 'Common'。
  final String group;

  bool get isBuiltin => source == 'builtin';
}

/// 一个资源库的规格（描述它是什么，不关心怎么展示）。
class ResourceLibrarySpec {
  const ResourceLibrarySpec({
    required this.kind,
    required this.extensions,
    this.builtinDir,
    this.recursive = false,
    this.maxFileBytes = 64 * 1024 * 1024,
    this.displayName = '',
    this.titleL10nKey = '',
  });

  /// 类别名，同时是持久化 slot 名的后缀：'ddc' / 'convolver' / 'liveprog'。
  final String kind;

  /// 允许的扩展名（小写，带点）。
  final List<String> extensions;

  /// 内置目录（来自 BuiltinDirs）；null 表示无内置。
  final String? builtinDir;

  /// 是否递归扫描（milkdrop 的分类树需要；DDC 不需要）。
  final bool recursive;

  /// 单文件大小上限（走 ResourceGate）。
  final int maxFileBytes;

  /// 展示用名称（UI 标题）。
  final String displayName;

  /// l10n 键（UI 若需要本地化标题）。
  final String titleL10nKey;

  ResourceLibrarySpec copyWith({String? builtinDir}) =>
      ResourceLibrarySpec(
        kind: kind,
        extensions: extensions,
        builtinDir: builtinDir ?? this.builtinDir,
        recursive: recursive,
        maxFileBytes: maxFileBytes,
        displayName: displayName,
        titleL10nKey: titleL10nKey,
      );

  /// 该库是否已配置内置目录。
  bool get hasBuiltin =>
      builtinDir != null && builtinDir!.isNotEmpty;
}

/// 通用资源库：多目录聚合 + 目录管理 + 持久化。
abstract final class ResourceLibrary {
  /// 持久化文件路径（每 kind 一个）：`<dataDir>/library_dirs.<kind>.json`。
  static String _slotPath(String kind) =>
      '${ConfigManager.dataPath('library_dirs')}.$kind.json';

  /// 读取用户自定义目录列表（不含内置）。
  static List<String> customDirs(ResourceLibrarySpec spec) {
    try {
      final list = DocumentStore.readJsonList(_slotPath(spec.kind));
      if (list == null) return const [];
      return list.whereType<String>().toList(growable: false);
    } catch (e, st) {
      swallow(e, st);
      return const [];
    }
  }

  /// 写回自定义目录列表；内部做归一化去重（保序）。
  static void _writeCustomDirs(ResourceLibrarySpec spec, List<String> dirs) {
    final norm = _normalizeDirs(dirs, builtin: spec.builtinDir);
    try {
      DocumentStore.writeJson(_slotPath(spec.kind), norm);
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 归一化：去尾部分隔符、去重、过滤空串、**过滤内置目录**（内置不可被
  /// 当作用户目录管理）。
  static List<String> _normalizeDirs(List<String> dirs,
      {String? builtin}) {
    final out = <String>[];
    final seen = <String>{};
    final sep = Platform.pathSeparator;
    for (final d in dirs) {
      var s = d.trim();
      if (s.isEmpty) continue;
      // 去尾部分隔符（根目录除外）
      while (s.length > 1 && s.endsWith(sep)) {
        s = s.substring(0, s.length - 1);
      }
      if (builtin != null && builtin.isNotEmpty &&
          s.toLowerCase() ==
              builtin.replaceAll('/', sep).toLowerCase()) {
        continue; // 内置目录不进自定义列表
      }
      final k = s.toLowerCase();
      if (seen.add(k)) out.add(s);
    }
    return out;
  }

  /// 添加一个用户目录。返回 true 表示已添加（false = 已存在或无效）。
  static bool addDir(ResourceLibrarySpec spec, String dir) {
    final s = dir.trim();
    if (s.isEmpty) return false;
    final cur = customDirs(spec);
    final merged = _normalizeDirs([...cur, s], builtin: spec.builtinDir);
    if (merged.length == cur.length) return false; // 已存在
    _writeCustomDirs(spec, merged);
    return true;
  }

  /// 移除一个用户目录。**内置目录不可移除**（直接返回 false）。
  static bool removeDir(ResourceLibrarySpec spec, String dir) {
    final sep = Platform.pathSeparator;
    final target = dir.trim().toLowerCase();
    final builtin = (spec.builtinDir ?? '').replaceAll('/', sep).toLowerCase();
    if (builtin.isNotEmpty && target == builtin) return false;

    final cur = customDirs(spec);
    final next =
        cur.where((d) => d.toLowerCase() != target).toList(growable: false);
    if (next.length == cur.length) return false; // 不在列表里
    _writeCustomDirs(spec, next);
    return true;
  }

  /// 扫描全部目录，返回聚合后的条目（内置在前）。
  ///
  /// 2026-12-15 晚（业主要求）：支持「A/{分类}/xxx.irs」二级结构。
  /// 一级子目录名作为分组（group），直接放在根目录下的文件归入
  /// `Common`（由 UI 层用不同颜色区分真正的同名子目录）。
  /// `spec.recursive` 为 true 时仍按递归全扫（milkdrop 分类树语义）。
  static List<ResourceLibraryEntry> scan(ResourceLibrarySpec spec) {
    final out = <ResourceLibraryEntry>[];
    final dirs = <String>[];
    if (spec.hasBuiltin) dirs.add(spec.builtinDir!);
    dirs.addAll(customDirs(spec));

    for (var i = 0; i < dirs.length; i++) {
      final root = dirs[i];
      if (root.isEmpty) continue;
      final isBuiltin = i == 0 && spec.hasBuiltin;
      final source = isBuiltin ? 'builtin' : 'user:${i - (spec.hasBuiltin ? 1 : 0)}';
      _collect(root, spec, source, out);
    }
    return out;
  }

  /// 未分组条目的分组名（与 UI 层 ResourceLibraryItem.commonGroup 同值）。
  static const String commonGroup = 'Common';

  static void _collect(String root, ResourceLibrarySpec spec, String source,
      List<ResourceLibraryEntry> out) {
    final dir = Directory(root);
    if (!dir.existsSync()) return; // 目录失效：不奔溃，只是没有条目
    final sep = Platform.pathSeparator;
    final rootNorm = root.replaceAll('/', sep);

    // 单文件收集：group 由调用方给定。
    void addFile(FileSystemEntity e, String group) {
      if (e is! File) return;
      final p = e.path;
      final lower = p.toLowerCase();
      if (!spec.extensions.any(lower.endsWith)) return;
      int bytes;
      DateTime modified;
      try {
        final st = e.statSync();
        bytes = st.size;
        modified = st.modified;
      } catch (err, st) {
        swallow(err, st);
        return;
      }
      if (bytes > spec.maxFileBytes) return;
      final base = p.replaceAll('\\', '/').split('/').last;
      final dot = base.lastIndexOf('.');
      final name = dot > 0 ? base.substring(0, dot) : base;
      out.add(ResourceLibraryEntry(
        name: name,
        path: p,
        source: source,
        bytes: bytes,
        modified: modified,
        group: group,
      ));
    }

    try {
      if (spec.recursive) {
        // milkdrop 分类树：递归全扫，分组取相对路径首段。
        for (final e in dir.listSync(recursive: true, followLinks: false)) {
          if (e is! File) continue;
          final relSegs = _relativeSegments(rootNorm, e.path);
          addFile(e, relSegs.length > 1 ? relSegs.first : commonGroup);
        }
        return;
      }

      // 非递归：只列根目录文件 + 一级子目录里的文件。
      final items = dir.listSync(recursive: false, followLinks: false);
      for (final e in items) {
        if (e is File) {
          addFile(e, commonGroup);
        } else if (e is Directory) {
          final groupName = e.path
              .replaceAll('\\', '/')
              .split('/')
              .where((s) => s.isNotEmpty)
              .last;
          // 一级子目录内（不可再深，避免把深层结构搅成二级分组）
          for (final sub in e.listSync(recursive: false, followLinks: false)) {
            addFile(sub, groupName);
          }
        }
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 相对 root 的路径分段（用于递归模式取分组名）。
  static List<String> _relativeSegments(String rootNorm, String path) {
    final p = path.replaceAll('\\', '/');
    final r = rootNorm.replaceAll('\\', '/');
    if (!p.startsWith(r)) return const [];
    final rest = p.substring(r.length).replaceAll(RegExp(r'^/+'), '');
    return rest.split('/').where((s) => s.isNotEmpty).toList();
  }

  /// 便捷：从 BuiltinDirs 取内置目录并构造 spec。
  static ResourceLibrarySpec specFor({
    required String kind,
    required List<String> extensions,
    bool recursive = false,
    int maxFileBytes = 64 * 1024 * 1024,
    String displayName = '',
  }) {
    return ResourceLibrarySpec(
      kind: kind,
      extensions: extensions,
      builtinDir: BuiltinDirs.load()[kind],
      recursive: recursive,
      maxFileBytes: maxFileBytes,
      displayName: displayName,
    );
  }
}

/// 让 ResourceGate 的「大小上限」语义与脚本库对齐的常量。
abstract final class ResourceLimits {
  /// 脚本（.eel / liveprog）单文件上限：1MB（与 LiveprogLibrary 一致）。
  static const int scriptBytes = 1024 * 1024;

  /// 卷积脉冲（.irs / .wav / .flac）单文件上限：64MB。
  static const int convolutionBytes = 64 * 1024 * 1024;

  /// DDC 校准文件（.vdc）单文件上限：4MB。
  static const int ddcBytes = 4 * 1024 * 1024;
}

/// 读文件的门检（供 UI 预览用）：返回 null 表示可读，否则是原因码。
String? resourceGateCheck(String path, {required int maxBytes}) {
  final read = ResourceGate.readText(path, maxBytes: maxBytes);
  switch (read.issue) {
    case ResourceIssue.ok:
      return null;
    case ResourceIssue.tooLarge:
      return 'tooLarge';
    default:
      return 'unreadable';
  }
}
