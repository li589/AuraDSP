import 'dart:io';
import 'dart:isolate';

import '../../../core/error_sink.dart';
import '../../../core/io/resource_gate.dart';

/// Structured metadata for a Winamp MilkDrop 2 (.milk) preset
class MilkdropPreset {
  final String name;
  final String filePath;
  final String author;
  final double decay;
  final double zoom;
  final int waveMode;
  final bool hasCustomEquations;

  /// 所属分类（相对根目录的子目录路径，`01_cosmic` / `A/B`）。
  /// 扁平目录或内置声明项为空串；菜单按它分组，显示名不含分类前缀。
  final String category;

  /// 是否为「直接导入单个 .milk」产生的 Common 分类。
  /// UI 用不同文字颜色区分它和真实名为 Common 的文件夹分类。
  final bool isLooseFile;

  /// 是否来自内置库扫描（[scanMilkdropLibrary] 的内置根）。
  /// 内置预设的绝对路径随安装位置/打包形态变化（AppImage 挂载目录
  /// 每次启动都不同），持久化时必须换成可移植引用，见 [portableRefFor]。
  final bool isBuiltin;

  /// 直接导入单个脚本时的分类名（user 裁定 2026-12-06）。
  static const String looseCategory = 'Common';

  const MilkdropPreset({
    required this.name,
    required this.filePath,
    this.author = 'Unknown',
    this.decay = 0.98,
    this.zoom = 1.0,
    this.waveMode = 0,
    this.hasCustomEquations = false,
    this.category = '',
    this.isLooseFile = false,
    this.isBuiltin = false,
  });

  /// Built-in fallback presets shipped with AuraDSP
  ///
  /// 三只历史内置 id 的声明参数（见 assets/milkdrop/01_cosmic 等分类）。
  /// 2026-12-17 全库按视觉族重做后，三者均为 comp shader 场景，
  /// fDecay/zoom/waveMode 与新脚本保持一致。全部 .milk 均为本项目
  /// 自研的程序化构图，不是社区作者原作；作者统一记为 Aura Project。
  /// 分类库中的其余预设由扫描器直接读取文件，不在此维护冗长声明表。
  static const List<MilkdropPreset> builtInPresets = [
    MilkdropPreset(
      name: 'Cosmic Warp',
      filePath: 'builtin:cosmic_warp',
      author: 'Aura Project',
      decay: 0.1,
      zoom: 1.0,
      waveMode: 0,
      hasCustomEquations: true,
    ),
    MilkdropPreset(
      name: 'Bio Pulsar',
      filePath: 'builtin:bio_pulsar',
      author: 'Aura Project',
      decay: 0.1,
      zoom: 1.0,
      waveMode: 0,
      hasCustomEquations: true,
    ),
    MilkdropPreset(
      name: 'Neon Vortex',
      filePath: 'builtin:neon_vortex',
      author: 'Aura Project',
      decay: 0.1,
      zoom: 1.0,
      waveMode: 0,
      hasCustomEquations: true,
    ),
  ];

  /// 落盘目录：内置 .milk 资产在启动时释放到用户数据目录
  /// （MilkdropBuiltinStaging 负责写入并回填此值）。原生桥只接
  /// 真实文件路径，'builtin:' 伪路径在任何文件用途前必须先经
  /// [resolveFilePath] 解析——r64 验收定罪：三只内置预设此前恒
  /// 被桥拒绝、且 parseFile 不认 builtin id 全塌成默认参数。
  static String? builtinDir;
  static final Map<String, MilkdropPreset> _metadataCache = {};

  /// 三只历史内置 id 在分类库中的相对位置（不含扩展名）。
  /// 2026-12-12：分类按视觉形态重建，这三只随之落到新分类下
  /// （由 tools/gen/gen_milkdrop_presets.py 生成，改分类请重跑生成器）。
  static const Map<String, String> _legacyBuiltinRelPaths = {
    'cosmic_warp': '06_particles/cosmic_warp',
    'bio_pulsar': '10_minimal/bio_pulsar',
    'neon_vortex': '09_sunset/neon_vortex',
  };

  static void remember(MilkdropPreset preset) {
    _metadataCache[preset.filePath] = preset;
    final resolved = resolveFilePath(preset.filePath);
    if (resolved != preset.filePath) _metadataCache[resolved] = preset;
  }

  static MilkdropPreset lightweight(String path) {
    final resolved = resolveFilePath(path);
    final cached = _metadataCache[path] ?? _metadataCache[resolved];
    if (cached != null) return cached;
    if (isBuiltinPath(path)) {
      for (final declared in builtInPresets) {
        if (declared.filePath == path) return declared;
      }
    }
    return MilkdropPreset(name: presetStem(path), filePath: resolved);
  }

  /// 文件名去扩展名（`.milk` / `.milkdrop`，大小写不敏感）。
  static String presetStem(String path) {
    final segments = File(path).uri.pathSegments;
    if (segments.isEmpty) return 'Unknown Preset';
    final name = segments.last.trim();
    final lower = name.toLowerCase();
    for (final ext in const ['.milkdrop', '.milk']) {
      if (lower.endsWith(ext)) {
        final stem = name.substring(0, name.length - ext.length).trim();
        return stem.isEmpty ? 'Unknown Preset' : stem;
      }
    }
    return name.isEmpty ? 'Unknown Preset' : name;
  }

  /// 附加分类标签（扫描器为嵌套目录中的脚本补齐分类用）。
  MilkdropPreset withCategory(
    String category, {
    bool isLooseFile = false,
    bool? isBuiltin,
  }) => MilkdropPreset(
    name: name,
    filePath: filePath,
    author: author,
    decay: decay,
    zoom: zoom,
    waveMode: waveMode,
    hasCustomEquations: hasCustomEquations,
    category: category,
    isLooseFile: isLooseFile,
    isBuiltin: isBuiltin ?? this.isBuiltin,
  );

  static bool isBuiltinPath(String path) => path.startsWith('builtin:');

  /// 判断持久化引用 [reference] 是否指向本预设。
  ///
  /// 命中形态：①字面相同（用户文件、或同根的内置脚本）；②引用是
  /// builtin: 伪路径且解析结果相同；③双方都是内置脚本但物理根
  /// 不同——扫描根（包内 resources）与落盘根（milkdrop_builtins）
  /// 是同一套脚本的两个副本，绝对路径天然不同，按相对尾段比对；
  /// 历史三只声明 id 再按 stem 兜底（分类迁移后相对段已变）。
  bool matchesReference(String reference) {
    if (reference.isEmpty) return false;
    if (filePath == reference) return true;
    if (isBuiltinPath(reference)) {
      if (resolveFilePath(reference) == filePath) return true;
      final refRel = reference.substring('builtin:'.length);
      final myRel = builtinRelTail(filePath);
      if (myRel != null && myRel == refRel) return true;
      return presetStem(filePath) == refRel;
    }
    final refRel = builtinRelTail(reference);
    if (refRel != null) {
      final myRel = builtinRelTail(filePath);
      if (myRel != null && myRel == refRel) return true;
    }
    return false;
  }

  /// 若 [path] 位于内置根 [root] 之下，返回可移植引用
  /// `builtin:<相对路径>`（相对路径统一用 `/`、含扩展名）；否则 null。
  ///
  /// 内置脚本的绝对路径不可持久化：AppImage 的 resources 在每次启动
  /// 随机后缀的临时挂载目录里，便携包/安装目录也会被用户搬动——
  /// 存绝对路径下次启动必然指向不存在的文件（2026-12-09 定罪：
  /// 存量配置里的 /tmp/.mount_AuraDS*/.../ion_storm.milk 致首启
  /// 恒报 Native preset load failed (-3)）。
  static String? portableRefFor(String path, String root) {
    if (root.isEmpty) return null;
    final sep = Platform.pathSeparator;
    final prefix = root.endsWith(sep) ? root : '$root$sep';
    if (!path.startsWith(prefix)) return null;
    final rel = path.substring(prefix.length).replaceAll(sep, '/');
    if (rel.isEmpty) return null;
    return 'builtin:$rel';
  }

  /// 从一条（可能已失效的）内置绝对路径提取内置根相对尾段。
  ///
  /// 只认两种真内置容器形态：`.../resources/milkdrop/<rel>`（随包
  /// resources）与 `.../milkdrop_builtins/<rel>`（资产落盘目录）；
  /// 用户自己的 milkdrop 目录不在此列，避免把用户预设误愈合到同名
  /// 内置脚本。不匹配返回 null。
  static String? builtinRelTail(String path) {
    final norm = path.replaceAll('\\', '/');
    for (final marker in const [
      '/resources/milkdrop/',
      '/milkdrop_builtins/',
    ]) {
      final idx = norm.lastIndexOf(marker);
      if (idx >= 0) {
        final rel = norm.substring(idx + marker.length);
        if (rel.isNotEmpty) return rel;
      }
    }
    return null;
  }

  /// `builtin:<id>` → 落盘真实路径；其它路径原样返回。尚未落盘
  /// （builtinDir 为空）时原样返回伪路径，调用方据此延后加载。
  static String resolveFilePath(String path) {
    if (!isBuiltinPath(path)) return path;
    final dir = builtinDir;
    if (dir == null) return path;
    final id = path.substring('builtin:'.length);
    final sep = Platform.pathSeparator;
    // 可移植引用形态（portableRefFor 产出）：id 是分类相对路径且含
    // 扩展名，直接探落盘根下的对应文件。
    if (id.contains('/') ||
        id.toLowerCase().endsWith('.milk') ||
        id.toLowerCase().endsWith('.milkdrop')) {
      final direct = '$dir$sep${id.replaceAll('/', sep)}';
      if (File(direct).existsSync()) return direct;
    }
    // 旧版本把三只预设放在内置根的平铺位置；分类化后实际文件位于
    // 子目录。先查平铺路径，再按文件名在分类目录中定位，使旧会话
    // 恢复的 builtin:cosmic_warp 仍能解析到迁移后的真文件。
    final flat = '$dir$sep$id.milk';
    if (File(flat).existsSync()) return flat;
    final legacyRel = _legacyBuiltinRelPaths[id];
    if (legacyRel != null) {
      final migrated = '$dir$sep${legacyRel.replaceAll('/', sep)}.milk';
      if (File(migrated).existsSync()) return migrated;
    }
    if (Directory(dir).existsSync()) {
      // 相对路径形态再按末段 stem 兜底搜索（分类改名后仍可命中）。
      final wantStem = id
          .split('/')
          .last
          .replaceAll(RegExp(r'\.(milk|milkdrop)$', caseSensitive: false), '');
      for (final entity in Directory(dir).listSync(recursive: true)) {
        if (entity is! File) continue;
        final stem = entity.uri.pathSegments.last.replaceAll(
          RegExp(r'\.(milk|milkdrop)$', caseSensitive: false),
          '',
        );
        if (stem == id || stem == wantStem) return entity.path;
      }
    }
    return flat;
  }

  /// Parse a MilkDrop .milk file
  factory MilkdropPreset.parseFile(String path) {
    if (isBuiltinPath(path)) {
      // 身份与参数以声明表为准；已落盘时再以真文件校准方程标记
      // 等解析量（名称/作者/标称参数不被文件名与文件头覆盖）。
      for (final declared in builtInPresets) {
        if (declared.filePath != path) continue;
        final resolved = resolveFilePath(path);
        if (resolved != path && File(resolved).existsSync()) {
          final read = ResourceGate.readText(resolved);
          if (read.ok) {
            final parsed = parseString(declared.name, path, read.text!);
            return MilkdropPreset(
              name: declared.name,
              filePath: path,
              author: declared.author,
              decay: declared.decay,
              zoom: declared.zoom,
              waveMode: declared.waveMode,
              hasCustomEquations: parsed.hasCustomEquations,
            );
          }
        }
        return declared;
      }
      return MilkdropPreset(name: 'Unknown Preset', filePath: path);
    }
    final file = File(path);
    final name = presetStem(path);

    if (!file.existsSync()) {
      return MilkdropPreset(name: name, filePath: path);
    }

    final read = ResourceGate.readText(path);
    if (!read.ok) {
      // 损坏或不可读的预设文件：回退为默认参数
      return MilkdropPreset(name: name, filePath: path);
    }
    return parseString(name, path, read.text!);
  }

  static Future<MilkdropPreset> parseFileAsync(String path) =>
      Isolate.run(() => MilkdropPreset.parseFile(path));

  /// Parse MilkDrop configuration text
  static MilkdropPreset parseString(String name, String path, String content) {
    var author = 'Unknown';
    var decay = 0.98;
    var zoom = 1.0;
    var waveMode = 0;
    var hasEquations = false;

    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('//')) continue;

      final eqIdx = trimmed.indexOf('=');
      if (eqIdx <= 0) continue;

      final key = trimmed.substring(0, eqIdx).trim().toLowerCase();
      final val = trimmed.substring(eqIdx + 1).trim();

      switch (key) {
        case 'author':
          author = val;
          break;
        case 'decay':
        case 'fdecay':
          decay = double.tryParse(val) ?? 0.98;
          break;
        case 'zoom':
          zoom = double.tryParse(val) ?? 1.0;
          break;
        case 'wave_mode':
        case 'nwavemode':
          waveMode = int.tryParse(val) ?? 0;
          break;
        case 'per_frame_1':
        case 'per_pixel_1':
          hasEquations = true;
          break;
      }
    }

    return MilkdropPreset(
      name: name,
      filePath: path,
      author: author,
      decay: decay,
      zoom: zoom,
      waveMode: waveMode,
      hasCustomEquations: hasEquations,
    );
  }
}

/// Helper scanner for discovering .milk presets in a folder.
///
/// 支持三种导入布局：
///   · `根目录/分类子目录/xxx.milk`（≤2 级，按分类标记）
///   · `根目录/xxx.milk`（扁平）
///   · 直接给单个 `xxx.milk` 文件路径
abstract final class MilkdropPresetScanner {
  static Future<List<MilkdropPreset>> scanDirectoryAsync(String dirPath) =>
      Isolate.run(() => scanDirectory(dirPath));

  static List<MilkdropPreset> scanDirectory(
    String dirPath, {
    int maxDepth = 2,
  }) {
    // 单文件入口：路径选择器返回文件时直接解析，避免误判为空目录。
    if (!Directory(dirPath).existsSync()) {
      final file = File(dirPath);
      if (file.existsSync() && _isPresetFile(file.path)) {
        return [MilkdropPreset.parseFile(file.path)];
      }
      return const [];
    }

    final list = <MilkdropPreset>[];
    void walk(Directory dir, int depth, List<String> relParts) {
      List<FileSystemEntity> entities;
      try {
        entities = dir.listSync(followLinks: false);
      } catch (e, st) {
        // 单个子目录不可读不应中断整次导入。
        swallow(e, st);
        return;
      }
      for (final entity in entities) {
        final name = entity.uri.pathSegments.lastWhere(
          (s) => s.isNotEmpty,
          orElse: () => '',
        );
        if (name.isEmpty) continue;
        if (entity is Directory) {
          if (depth < maxDepth) {
            walk(entity, depth + 1, [...relParts, name]);
          }
        } else if (entity is File &&
            _isPresetFile(name) &&
            list.length < 2000) {
          final parsed = MilkdropPreset.parseFile(entity.path);
          list.add(
            relParts.isEmpty ? parsed : parsed.withCategory(relParts.join('/')),
          );
        }
      }
    }

    walk(Directory(dirPath), 0, const []);
    list.sort((a, b) {
      final byCategory = a.category.toLowerCase().compareTo(
        b.category.toLowerCase(),
      );
      if (byCategory != 0) return byCategory;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  static bool _isPresetFile(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.milk') || lower.endsWith('.milkdrop');
  }

  /// 用户导入目录的分类规则（user 裁定 2026-12-06）。
  ///
  ///   · `{选中文件夹}/{子文件夹}/*.milk` → 子文件夹名作为分类；
  ///   · `{选中文件夹}/*.milk`            → 选中文件夹名作为分类；
  ///   · 直接给单个 `.milk` 文件          → [MilkdropPreset.looseCategory]，
  ///     并带 `isLooseFile` 标记供 UI 用不同颜色区分真实同名文件夹。
  ///
  /// 两种布局并存时各自归类，不互相吞并；深度上限同 [scanDirectory]。
  static List<MilkdropPreset> scanUserDirectory(
    String dirPath, {
    int maxDepth = 2,
  }) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      final file = File(dirPath);
      if (file.existsSync() && _isPresetFile(file.path)) {
        return [
          MilkdropPreset.parseFile(file.path)
              .withCategory(MilkdropPreset.looseCategory, isLooseFile: true),
        ];
      }
      return const [];
    }

    final rootLabel = _baseName(dirPath);
    final list = <MilkdropPreset>[];
    void walk(Directory current, int depth, List<String> relParts) {
      List<FileSystemEntity> entities;
      try {
        entities = current.listSync(followLinks: false);
      } catch (e, st) {
        // 单个子目录不可读不应中断整次导入。
        swallow(e, st);
        return;
      }
      for (final entity in entities) {
        final name = entity.uri.pathSegments.lastWhere(
          (s) => s.isNotEmpty,
          orElse: () => '',
        );
        if (name.isEmpty) continue;
        if (entity is Directory) {
          if (depth < maxDepth) {
            walk(entity, depth + 1, [...relParts, name]);
          }
        } else if (entity is File &&
            _isPresetFile(name) &&
            list.length < 2000) {
          final parsed = MilkdropPreset.parseFile(entity.path);
          // 根下扁平脚本属于「选中文件夹」本身；子目录脚本属于子文件夹。
          list.add(
            parsed.withCategory(
              relParts.isEmpty ? rootLabel : relParts.join('/'),
            ),
          );
        }
      }
    }

    walk(dir, 0, const []);
    list.sort((a, b) {
      final byCategory = a.category.toLowerCase().compareTo(
        b.category.toLowerCase(),
      );
      if (byCategory != 0) return byCategory;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  /// 路径最后一段目录名（同时接受 Windows 反斜杠与 POSIX 斜杠）。
  static String _baseName(String path) {
    final parts = path
        .split(RegExp(r'[\\/]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    return parts.isEmpty ? path : parts.last;
  }

  static Future<List<MilkdropPreset>> scanUserDirectoryAsync(String dirPath) =>
      Isolate.run(() => scanUserDirectory(dirPath));
}

/// MilkDrop 库合并扫描结果。
class MilkdropLibraryScan {
  const MilkdropLibraryScan({required this.presets, required this.aliveFiles});

  final List<MilkdropPreset> presets;

  /// 仍存在于磁盘的单文件登记；调用方据此清理已消失的记忆项。
  final List<String> aliveFiles;
}

/// 合并扫描 MilkDrop 库：内置根 + 用户导入根 + 单文件登记。
///
/// 必须是**顶层函数**（2026-12-06 事故）：此前该逻辑写在
/// `_VisualizerPageState._loadMilkdropLibrary` 的 `Isolate.run` 闭包里，
/// Release AOT 下闭包捕获了 State 实例（含 Future 字段）→
/// "Illegal argument in isolate message: object is unsendable" →
/// 整库扫描抛错回落三只声明项，UI 的 Common 分类里出现三个假预设。
/// 顶层函数没有 `this` 可捕获，[scanMilkdropLibraryAsync] 可安全跨 isolate。
MilkdropLibraryScan scanMilkdropLibrary({
  String? builtin,
  List<String> userDirs = const [],
  List<String> looseFiles = const [],
}) {
  final merged = <String, MilkdropPreset>{};
  if (builtin != null) {
    for (final preset in MilkdropPresetScanner.scanDirectory(builtin)) {
      // 内置根命中的预设打标：持久化时须换成可移植引用（绝对路径
      // 随安装位置/打包形态变化），见 MilkdropPreset.portableRefFor。
      merged.putIfAbsent(
        preset.filePath,
        () => preset.withCategory(preset.category, isBuiltin: true),
      );
    }
  }
  for (final root in userDirs) {
    for (final preset in MilkdropPresetScanner.scanUserDirectory(root)) {
      merged.putIfAbsent(preset.filePath, () => preset);
    }
  }
  final alive = <String>[];
  for (final path in looseFiles) {
    if (!File(path).existsSync()) continue;
    alive.add(path);
    final preset = MilkdropPreset.parseFile(path)
        .withCategory(MilkdropPreset.looseCategory, isLooseFile: true);
    merged.putIfAbsent(preset.filePath, () => preset);
  }
  return MilkdropLibraryScan(
    presets: merged.values.toList(growable: false),
    aliveFiles: List<String>.unmodifiable(alive),
  );
}

/// [scanMilkdropLibrary] 的 isolate 包装（参数经形参显式传递）。
Future<MilkdropLibraryScan> scanMilkdropLibraryAsync({
  String? builtin,
  List<String> userDirs = const [],
  List<String> looseFiles = const [],
}) => Isolate.run(
  () => scanMilkdropLibrary(
    builtin: builtin,
    userDirs: userDirs,
    looseFiles: looseFiles,
  ),
);
