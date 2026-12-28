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

import '../../platform/platform_profile.dart';
import '../config.dart';
import '../error_sink.dart';
import '../io/builtin_dirs.dart';
import '../io/document_store.dart';
import '../io/resource_gate.dart';
import '../io/resource_locator.dart';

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

  /// 自动探测到的非登记资源目录（可能位于用户数据目录），只读但不冒称内置。
  bool get isFallback => source == 'fallback';
}

/// 目录持久化操作的真实结果。
enum ResourceDirMutation { changed, unchanged, failed, invalid, builtin }

/// 一个资源库的规格（描述它是什么，不关心怎么展示）。
class ResourceLibrarySpec {
  const ResourceLibrarySpec({
    required this.kind,
    required this.extensions,
    this.builtinDir,
    this.fallbackDirs = const [],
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

  /// 登记表缺失时由 ResourceLocator 找到的其他只读资源目录。
  final List<String> fallbackDirs;

  /// 是否递归扫描（milkdrop 的分类树需要；DDC/卷积扫描一级分类子目录）。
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
        fallbackDirs: fallbackDirs,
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
  static bool _writeCustomDirs(ResourceLibrarySpec spec, List<String> dirs) {
    final norm = _normalizeDirs(dirs, readOnly: readonlyDirs(spec));
    try {
      return DocumentStore.writeJson(_slotPath(spec.kind), norm);
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 目录比较键：先规范化尾部/分隔符，再复用平台大小写语义。
  ///
  /// RV18-APP-24：词法键认不出同一物理目录的不同写法（相对路径、
  /// `a/../a`、符号链接别名）——候选回退与登记/用户目录同址时
  /// scan 会重复条目、只读锁也会漏判。目录真实存在时先绝对化并
  /// 解析符号链接再取键；不存在（失效目录）退回词法键。
  static String dirKey(String path) {
    final trimmed = _trimTrailingSeparators(path);
    try {
      final dir = Directory(trimmed);
      if (dir.existsSync()) {
        var resolved = dir.resolveSymbolicLinksSync();
        // Windows 解析结果带 \\?\ 长路径前缀，与普通写法同键须剥掉。
        if (resolved.startsWith(r'\\?\')) {
          resolved = resolved.substring(4);
        }
        return PlatformProfile.pathKey(_trimTrailingSeparators(resolved));
      }
      // 不存在也先绝对化：相对候选（assets/ddc 与 ../../assets/ddc）
      // 指向同一失效目录时同键。
      return PlatformProfile.pathKey(
        _trimTrailingSeparators(dir.absolute.path),
      );
    } catch (e, st) {
      swallow(e, st);
      return PlatformProfile.pathKey(trimmed);
    }
  }

  /// 去掉普通目录的尾部分隔符，但保留盘符根（`C:\`）与 UNC 根
  /// （`\\server\share\`）。`C:` 本身是盘符相对目录，不能擅自补成根。
  static String _trimTrailingSeparators(String path) {
    var s = path.trim();
    if (s.isEmpty) return s;
    final isWindows = PlatformProfile.isWindows;
    if (isWindows) s = s.replaceAll('/', Platform.pathSeparator);
    while (s.length > 1 &&
        (s.endsWith(Platform.pathSeparator) ||
            (isWindows && s.endsWith('/')))) {
      // 上面已把 Windows 的 / 统一为 \；保留第二个条件仅作防御。
      if (isWindows) {
        // C:\ 去掉分隔符会变成 C:（当前目录语义），必须停在根形式。
        if (RegExp(r'^[A-Za-z]:\\$').hasMatch(s)) break;
        // \\server\share\ 是 UNC 共享根；再删会留下不完整的 \\server\share。
        if (RegExp(r'^\\\\[^\\]+\\[^\\]+\\$').hasMatch(s)) break;
      } else if (s == '/') {
        break;
      }
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /// 归一化：去尾部分隔符、去重、过滤空串、**过滤内置目录**（内置不可被
  /// 当作用户目录管理）。
  static List<String> normalizeDirsForTesting(
    List<String> dirs, {
    String? builtin,
  }) =>
      _normalizeDirs(
        dirs,
        readOnly: [?builtin],
      );

  static List<String> _normalizeDirs(
    List<String> dirs, {
    List<String> readOnly = const [],
  }) {
    final out = <String>[];
    final seen = <String>{};
    final readOnlyKeys = {
      for (final d in readOnly)
        if (d.trim().isNotEmpty) dirKey(_trimTrailingSeparators(d)),
    };
    for (final d in dirs) {
      final s = _trimTrailingSeparators(d);
      if (s.isEmpty) continue;
      final k = dirKey(s);
      if (readOnlyKeys.contains(k)) continue; // 只读来源不进自定义列表
      if (seen.add(k)) out.add(s);
    }
    return out;
  }

  /// 添加一个用户目录。
  ///
  /// [ResourceDirMutation.changed] 仅在磁盘持久化成功后返回；已存在和
  /// 写入失败分开报告，UI 不会把失败误报成“已添加”。
  static ResourceDirMutation addDir(ResourceLibrarySpec spec, String dir) {
    final s = dir.trim();
    if (s.isEmpty) return ResourceDirMutation.invalid;
    final cur = customDirs(spec);
    final candidateKey = dirKey(_trimTrailingSeparators(s));
    if (cur.any((d) => dirKey(_trimTrailingSeparators(d)) == candidateKey)) {
      return ResourceDirMutation.unchanged;
    }
    if (isReadOnlyDir(spec, s)) return ResourceDirMutation.unchanged;
    final merged = _normalizeDirs([...cur, s], readOnly: readonlyDirs(spec));
    if (!_writeCustomDirs(spec, merged)) return ResourceDirMutation.failed;
    return ResourceDirMutation.changed;
  }

  /// 移除一个用户目录。**内置目录不可移除**。
  static ResourceDirMutation removeDir(ResourceLibrarySpec spec, String dir) {
    final target = dirKey(_trimTrailingSeparators(dir));
    if (isReadOnlyDir(spec, dir)) return ResourceDirMutation.builtin;

    final cur = customDirs(spec);
    final next = cur
        .where((d) => dirKey(_trimTrailingSeparators(d)) != target)
        .toList(growable: false);
    if (next.length == cur.length) return ResourceDirMutation.unchanged;
    if (!_writeCustomDirs(spec, next)) return ResourceDirMutation.failed;
    return ResourceDirMutation.changed;
  }

  /// 只读资源目录：登记内置目录 + 定位器回退（均不可由用户移除）。
  /// 与自定义目录、彼此之间按平台路径键去重。
  static List<String> readonlyDirs(ResourceLibrarySpec spec) {
    final out = <String>[];
    final seen = <String>{};
    void add(String? raw) {
      if (raw == null || raw.trim().isEmpty) return;
      final path = _trimTrailingSeparators(raw);
      if (seen.add(dirKey(path))) out.add(path);
    }

    add(spec.builtinDir);
    for (final d in spec.fallbackDirs) {
      add(d);
    }
    return out;
  }

  static bool isReadOnlyDir(ResourceLibrarySpec spec, String path) {
    final key = dirKey(_trimTrailingSeparators(path));
    return readonlyDirs(spec).any((d) => dirKey(d) == key);
  }

  /// 扫描全部目录，返回聚合后的条目（内置/回退在前）。
  ///
  /// 2026-12-15 晚（业主要求）：支持「A/{分类}/xxx.irs」二级结构。
  /// 一级子目录名作为分组（group），直接放在根目录下的文件归入
  /// `Common`（由 UI 层用不同颜色区分真正的同名子目录）。
  /// `spec.recursive` 为 true 时仍按递归全扫（milkdrop 分类树语义）。
  /// [onlyDir] 非空时只扫描该目录（目录单选筛选语义）；目录按平台路径键
  /// 匹配，未命中任何根目录时返回空列表。
  static List<ResourceLibraryEntry> scan(
    ResourceLibrarySpec spec, {
    String? onlyDir,
  }) {
    final out = <ResourceLibraryEntry>[];
    final seen = <String>{};
    final roots = <({String path, String source})>[];
    void addRoot(String? raw, {required String source}) {
      if (raw == null || raw.trim().isEmpty) return;
      final path = _trimTrailingSeparators(raw);
      if (!seen.add(dirKey(path))) return;
      roots.add((path: path, source: source));
    }

    addRoot(spec.builtinDir, source: 'builtin');
    for (final d in spec.fallbackDirs) {
      addRoot(d, source: 'fallback');
    }
    for (final d in customDirs(spec)) {
      // 已作为只读来源扫描过的同一路径不再以用户来源重复收集。
      addRoot(d, source: 'user');
    }

    if (onlyDir != null && onlyDir.trim().isNotEmpty) {
      final targetKey = dirKey(_trimTrailingSeparators(onlyDir));
      roots.removeWhere((r) => dirKey(r.path) != targetKey);
    }

    var userIndex = 0;
    for (final root in roots) {
      var source = root.source;
      if (source == 'user') source = 'user:${userIndex++}';
      final start = out.length;
      _collect(root.path, spec, source, out);
      // 目录枚举顺序是平台事实（NTFS 按名、ext4 哈希序），UI 只按分组名
      // 排序、组内沿用扫描顺序：不排序时 Windows 上看着有序，Linux 上
      // 资源库条目是乱序的。每个根目录内按名排，根目录之间保持
      // 内置 → 回退 → 用户的先后（2026-12-27，J6 resource_library_dialog 红）。
      sortEntries(out, start);
    }
    return out;
  }

  /// 对 [entries] 自下标 [start] 起的部分按 [compareEntries] 原地排序。
  ///
  /// 单独成函数便于单测直接喂乱序输入；默认整表排序。
  static void sortEntries(List<ResourceLibraryEntry> entries, [int start = 0]) {
    final tail = entries.sublist(start)..sort(compareEntries);
    entries.replaceRange(start, entries.length, tail);
  }

  /// 条目定序：显示名大小写不敏感优先，同名按路径。
  ///
  /// Dart 的 `List.sort` 不保证稳定，同名条目必须用路径定序，结果才与
  /// 平台和枚举顺序都无关。
  static int compareEntries(ResourceLibraryEntry a, ResourceLibraryEntry b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName != 0 ? byName : a.path.compareTo(b.path);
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
      final entry = entryForFile(
        e,
        spec: spec,
        source: source,
        group: group,
      );
      if (entry != null) out.add(entry);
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

  /// 单路径入口（供 UI 导入后复核），同样走 [entryForFile] 门检。
  static ResourceLibraryEntry? entryForPath(
    String path, {
    required ResourceLibrarySpec spec,
    required String source,
  }) =>
      entryForFile(File(path), spec: spec, source: source);

  /// 为扫描条目或 SAF 导入的缓存文件做统一门检。扩展名按路径大小写
  /// 不敏感处理（文件后缀不是平台路径身份）。
  static ResourceLibraryEntry? entryForFile(
    FileSystemEntity e, {
    required ResourceLibrarySpec spec,
    required String source,
    String group = commonGroup,
  }) {
    if (e is! File) return null;
    final p = e.path;
    final lower = p.toLowerCase();
    if (!spec.extensions.any(lower.endsWith)) return null;
    int bytes;
    DateTime modified;
    try {
      final st = e.statSync();
      bytes = st.size;
      modified = st.modified;
    } catch (err, st) {
      swallow(err, st);
      return null;
    }
    if (bytes > spec.maxFileBytes) return null;
    final base = p.replaceAll('\\', '/').split('/').last;
    final dot = base.lastIndexOf('.');
    final name = dot > 0 ? base.substring(0, dot) : base;
    return ResourceLibraryEntry(
      name: name,
      path: p,
      source: source,
      bytes: bytes,
      modified: modified,
      group: group,
    );
  }

  /// 相对 root 的路径分段（用于递归模式取分组名）。
  static List<String> _relativeSegments(String rootNorm, String path) {
    final p = path.replaceAll('\\', '/');
    final r = rootNorm.replaceAll('\\', '/');
    if (!p.startsWith(r)) return const [];
    final rest = p.substring(r.length).replaceAll(RegExp(r'^/+'), '');
    return rest.split('/').where((s) => s.isNotEmpty).toList();
  }

  /// 便捷：从 BuiltinDirs 取内置目录，并复用 ResourceLocator 的非标准
  /// 布局候选作为只读回退。
  static ResourceLibrarySpec specFor({
    required String kind,
    required List<String> extensions,
    bool recursive = false,
    int maxFileBytes = ResourceLimits.defaultMediaBytes,
    String displayName = '',
  }) {
    final registered = BuiltinDirs.load()[kind];
    final located = ResourceLocator.existingDirectories(
      ResourceLocator.candidateDirs(kind),
    );
    // RV18-APP-24：全候选聚合是有意设计（非标准布局 + 用户投放目录
    // 都进库，platform_profile_test 钉住），但同一物理目录的多种
    // 写法只保留首个，避免重复条目与只读锁重复登记。
    final seenFallback = <String>{};
    final fallback = <String>[
      for (final dir in located)
        if (!isSameDir(registered, dir) && seenFallback.add(dirKey(dir))) dir,
    ];
    return ResourceLibrarySpec(
      kind: kind,
      extensions: extensions,
      builtinDir: registered,
      fallbackDirs: fallback,
      recursive: recursive,
      maxFileBytes: maxFileBytes,
      displayName: displayName,
    );
  }

  static bool isSameDir(String? a, String? b) {
    if (a == null || b == null || a.isEmpty || b.isEmpty) return false;
    return dirKey(_trimTrailingSeparators(a)) ==
        dirKey(_trimTrailingSeparators(b));
  }
}

/// 资源库大小上限。媒体文件不再按 DDC / 卷积另设口径，统一使用
/// AppConfig.maxFileSizeMb（即下发给引擎的 gate.maxFileMb）。
abstract final class ResourceLimits {
  /// 脚本（.eel / liveprog）单文件上限：1MB（与 LiveprogLibrary 一致）。
  static const int scriptBytes = 1024 * 1024;

  /// 引擎 FileGate 的默认值与允许范围（engine_param_table.h）。
  static const int defaultMediaBytes = 64 * 1024 * 1024;
  static const double minGateFileMb = 1;
  static const double maxGateFileMb = 4096;

  /// 与 `set_gate_max_file_mb` 同口径：有限值钳到 [1,4096] MiB。
  /// null/非有限值不是合法 AppConfig 输入，这里用代码默认 64MiB。
  static int fileGateBytes(double? maxFileMb) {
    if (maxFileMb == null || !maxFileMb.isFinite) {
      return defaultMediaBytes;
    }
    final mb = maxFileMb
        .clamp(minGateFileMb, maxGateFileMb)
        .toDouble();
    return (mb * 1024 * 1024).toInt();
  }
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
