import 'dart:io';
import 'dart:isolate';

import '../../../core/error_sink.dart';
import '../../../core/io/resource_gate.dart';
import '../../../platform/platform_profile.dart';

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
  static String? _builtinDir;

  /// L-19（2026-12-21）：解析缓存与 builtinDir 绑定——根目录变化（首次落盘 /
  /// 测试换目录）即全部作废，避免把旧根下的负结果带给新根。
  static String? get builtinDir => _builtinDir;
  static set builtinDir(String? dir) {
    if (dir == _builtinDir) return;
    _builtinDir = dir;
    _legacyMigrationCache.clear();
    _uniqueMigrationCache.clear();
    _uniqueMigrationCacheStamp.clear();
    _stemSearchCache.clear();
    _stemSearchCacheStamp.clear();
    // RV22-APP-38：metadataCache 同步清理——lightweight 的 direct-key
    // 直查会把旧根的 preset 对象直接返回，换根后串根。
    _metadataCache.clear();
  }

  /// 当前发布资产清单（相对内置根、`/` 分隔）。由
  /// [MilkdropBuiltinStaging] 在落盘时按 Flutter AssetManifest 写入，
  /// 供扫描/解析过滤旧安装目录里残留的已下架脚本。null = 未提供清单。
  static Set<String>? builtinAssetAllowlist;

  static void setBuiltinAssetAllowlist(Set<String>? allowlist) {
    if (setEquals(allowlist, builtinAssetAllowlist)) return;
    builtinAssetAllowlist = allowlist == null ? null : Set.unmodifiable(allowlist);
    _legacyMigrationCache.clear();
    _uniqueMigrationCache.clear();
    _uniqueMigrationCacheStamp.clear();
    _stemSearchCache.clear();
    _stemSearchCacheStamp.clear();
    _metadataCache.clear();
  }

  static bool setEquals(Set<String>? a, Set<String>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    return a.containsAll(b);
  }

  static final Map<String, MilkdropPreset> _metadataCache = {};
  static final Map<String, String> _legacyMigrationCache = {};

  /// L-19：唯一迁移目标查表缓存（键 = 根 + stem；null 也缓存——失效引用
  /// 每帧都会被 HUD 解析，旧实现每次 listSync(recursive)）。命中前核对
  /// 根目录 mtime 哑印：目录内容变化（新文件出现）即作废重查。
  static final Map<String, String?> _uniqueMigrationCache = {};
  static final Map<String, String> _uniqueMigrationCacheStamp = {};

  /// L-19：末段 stem 兜底搜索缓存（同上；值为唯一命中路径或 null）。
  static final Map<String, String?> _stemSearchCache = {};
  static final Map<String, String> _stemSearchCacheStamp = {};

  /// 目录哑印：根 + 一层子目录的 mtime 微秒（RV22-APP-38）。预设文件
  /// 增删发生在分类子目录时只更新子目录 mtime、根 mtime 不变，只看根
  /// 会让负缓存长期粘住（文件后落盘仍解析不到）。分类树为一层子目录
  /// 形态，故纳一层即可；更深层变化不在哑印内。
  static String _dirStamp(String dir) {
    try {
      final root = Directory(dir);
      final buf =
          StringBuffer('${root.statSync().modified.microsecondsSinceEpoch}');
      final subs = root
          .listSync(followLinks: false)
          .whereType<Directory>()
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final sub in subs) {
        try {
          buf.write(
              '|${sub.path}:${sub.statSync().modified.microsecondsSinceEpoch}');
        } catch (e) {
          // swallow: 子目录 stat 失败以占位符参与哑印，避免中断扫描
          buf.write('|${sub.path}:x');
        }
      }
      return buf.toString();
    } catch (e, st) {
      swallow(e, st);
      return 'x';
    }
  }

  static String? _cachedLookup(
    Map<String, String?> cache,
    Map<String, String> stamps,
    String dir,
    String key,
    String? Function() compute,
  ) {
    final fullKey = '$dir\n$key';
    final stamp = _dirStamp(dir);
    if (cache.containsKey(fullKey) && stamps[fullKey] == stamp) {
      return cache[fullKey];
    }
    final value = compute();
    cache[fullKey] = value;
    stamps[fullKey] = stamp;
    return value;
  }

  /// 三只历史内置 id 在分类库中的相对位置（不含扩展名）。
  /// 2026-12-12：分类按视觉形态重建，这三只随之落到新分类下
  /// （由 tools/gen/gen_milkdrop_presets.py 生成，改分类请重跑生成器）。
  static const Map<String, String> _legacyBuiltinRelPaths = {
    'cosmic_warp': '07_particles/cosmic_warp',
    'bio_pulsar': '11_minimal/bio_pulsar',
    'neon_vortex': '10_sunset/neon_vortex',
  };

  /// 重分类前的顶层目录。仅用于识别旧引用并寻找迁移目标，**不用于删除**：
  /// 这些目录可能仍含已下架预设或用户手工放入的脚本。
  static const Set<String> _obsoleteBuiltinCategories = {
    '01_cosmic',
    '02_beat',
    '03_neon',
    '04_geometry',
    '05_fluid',
    '06_aurora',
    '07_fractal',
    '08_minimal',
    '09_particles',
    '10_retro',
    '11_dream',
    '12_mono',
    // 2026-12-12 至 2026-12-15 的中间分类名（其中 07_fractal 已在上方）。
    '05_grid',
    '06_particles',
    '08_curtain',
    '09_sunset',
    '10_minimal',
  };

  /// 当前发布资产的顶层分类（与 tools/gen/milkdrop_spec.json 的
  /// CATEGORY_OF 对应）。只有这些目录中的同名文件才作为迁移/去重目标；
  /// 用户在受控根中新建的其它目录不参与，避免隐藏两个不同的同名脚本。
  static const Set<String> _currentBuiltinCategories = {
    '01_flow',
    '02_ripple',
    '03_ring',
    '04_spectrum',
    '05_radial',
    '06_grid',
    '07_particles',
    '08_fractal',
    '09_curtain',
    '10_sunset',
    '11_minimal',
    '12_mandala',
    '13_tunnel',
    '14_moire',
    '15_crystal',
    '16_vortex',
    '17_glyph',
    '18_bokeh',
    '19_lattice',
    '20_strata',
    '21_pulse',
    '22_weave',
  };

  /// tools/gen/milkdrop_spec.json 中 `old_category` 明确登记的历史路径。
  /// 只有这些相对路径可能是升级残留；旧目录里未登记的新文件（即使与
  /// 当前内置脚本同名）一律按用户文件保留，不参与扫描去重。
  static const Set<String> _legacyManagedAssetPaths = {
    '01_cosmic/andromeda_drift.milk',
    '01_cosmic/asteroid_belt.milk',
    '01_cosmic/cosmic_warp.milk',
    '01_cosmic/nebula_ring.milk',
    '01_cosmic/quasar_jet.milk',
    '02_beat/bass_heartbeat.milk',
    '02_beat/bio_pulsar.milk',
    '02_beat/drop_vortex.milk',
    '02_beat/snare_fracture.milk',
    '02_beat/tempo_pulses.milk',
    '03_neon/chrome_pulse.milk',
    '03_neon/electric_bloom.milk',
    '03_neon/neon_vortex.milk',
    '04_geometry/crystal_lattice.milk',
    '04_geometry/kaleidoscope.milk',
    '05_fluid/deep_currents.milk',
    '05_fluid/ink_current.milk',
    '05_fluid/silk_waves.milk',
    '06_aurora/aurora_curtain.milk',
    '06_aurora/moonlight_tide.milk',
    '06_aurora/polar_dawn.milk',
    '07_fractal/dragon_spiral.milk',
    '07_fractal/fractal_lace.milk',
    '07_fractal/hyperbolic_web.milk',
    '07_fractal/infinite_corridor.milk',
    '07_fractal/julia_echo.milk',
    '07_fractal/julia_web.milk',
    '07_fractal/mandelbrot_lace.milk',
    '07_fractal/recursive_bloom.milk',
    '08_minimal/horizon.milk',
    '08_minimal/monochrome_line.milk',
    '09_particles/confetti_burst.milk',
    '09_particles/cosmic_rays.milk',
    '09_particles/ember_field.milk',
    '09_particles/firefly_dance.milk',
    '10_retro/analog_sunset.milk',
    '10_retro/canyon_sunset.milk',
    '10_retro/crt_dreams.milk',
    '10_retro/dune_horizon.milk',
    '10_retro/harbor_dusk.milk',
    '11_dream/floating_city.milk',
    '11_dream/hypnos.milk',
    '11_dream/liquid_dream.milk',
    '11_dream/lucid_tunnel.milk',
    '12_mono/chalk_dust.milk',
    '12_mono/graphite.milk',
    '12_mono/lunar_eclipse.milk',
    '12_mono/mono_ink.milk',
  };

  static String _presetStem(String name) =>
      name.replaceAll(RegExp(r'\.(milk|milkdrop)$', caseSensitive: false), '');

  static String _localRelPath(String rel) =>
      rel.replaceAll('\\', '/').replaceAll('/', Platform.pathSeparator);

  /// `builtin:` 之后的 id 是否可能越出落盘根（APP-28，2026-12-21）：内置引用
  /// 只认根内的相对路径。含 `..` / `.` 段、绝对、盘符或 UNC 形态的引用来自
  /// 可被手改的持久化配置与他人分享的预设，不参与解析——否则
  /// `builtin:../x` 会被拼成根外路径并交给桥去加载。
  static bool escapesBuiltinRoot(String id) {
    final norm = id.replaceAll('\\', '/');
    if (norm.startsWith('/')) return true;
    if (RegExp(r'^[A-Za-z]:').hasMatch(norm)) return true;
    for (final part in norm.split('/')) {
      if (part == '..' || part == '.') return true;
    }
    return false;
  }

  /// 是否为历次重分类使用过的旧顶层目录。只用于识别/迁移引用，
  /// 不代表目录中的每个文件都是受管资产。
  static bool _isObsoleteBuiltinCategory(String category) =>
      _obsoleteBuiltinCategories.contains(category);

  /// 内置根中的旧分类顶层目录：历次重分类遗留，不再属于当前发布资产。
  static bool isObsoleteBuiltinCategory(String category) =>
      _obsoleteBuiltinCategories.contains(category);

  static bool isCurrentBuiltinCategory(String category) =>
      _currentBuiltinCategories.contains(category);

  static String _normalizedRel(String rel) =>
      rel.replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');

  /// 给定内置根相对路径是否属于当前发布资产清单；清单未提供时按 true
  /// （兼容测试/旧调用方）。
  static bool isAllowedBuiltinRel(String rel) {
    final allowlist = builtinAssetAllowlist;
    if (allowlist == null) return true;
    return allowlist.contains(_normalizedRel(rel));
  }

  static bool _isObsoleteCategorizedRef(String rel) {
    final parts = rel.replaceAll('\\', '/').split('/');
    return parts.length > 1 && _isObsoleteBuiltinCategory(parts.first);
  }

  /// 在当前分类树中按文件名寻找唯一迁移目标。旧目录与扁平副本不参与
  /// 候选；若还有其它同名分类（可能是用户自建），宁可保持旧引用，也不
  /// 猜测或覆盖用户选择。
  static String? _findUniqueCurrentMigration(String rel) {
    final dir = builtinDir;
    if (dir == null || !Directory(dir).existsSync()) return null;
    final normalizedRel = rel.replaceAll('\\', '/');
    final wantStem = _presetStem(normalizedRel.split('/').last).toLowerCase();
    // L-19（2026-12-21）：结果（含 null）缓存，根变化或目录 mtime 变化即重查。
    return _cachedLookup(
      _uniqueMigrationCache,
      _uniqueMigrationCacheStamp,
      dir,
      wantStem,
      () {
        final matches = <File>[];
        for (final entity in Directory(dir).listSync(recursive: true)) {
          if (entity is! File) continue;
          final candidateRel = _relativeToRoot(entity.path, dir);
          if (candidateRel == null) continue;
          final fileName = entity.uri.pathSegments.lastWhere(
            (s) => s.isNotEmpty,
            orElse: () => '',
          );
          if (_presetStem(fileName).toLowerCase() != wantStem) continue;
          final parts = candidateRel.split('/');
          if (parts.length < 2 ||
              !_currentBuiltinCategories.contains(parts.first)) {
            continue;
          }
          if (!isAllowedBuiltinRel(candidateRel)) continue;
          matches.add(entity);
        }
        return matches.length == 1 ? matches.single.path : null;
      },
    );
  }

  static void remember(MilkdropPreset preset) {
    _metadataCache[preset.filePath] = preset;
    final resolved = resolveFilePath(preset.filePath);
    if (resolved != preset.filePath) _metadataCache[resolved] = preset;
  }

  static MilkdropPreset lightweight(String path) {
    // L-19（2026-12-21）：先查直接键再解析——此前先 resolveFilePath（失效
    // builtin 引用会触发目录递归扫描）再查缓存。
    final direct = _metadataCache[path];
    if (direct != null) return direct;
    final resolved = resolveFilePath(path);
    final cached = _metadataCache[resolved];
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
    final segments = path.split(RegExp(r'[\\/]'));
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
      // Android 首启资源包解到 <filesDir>/auradsp_resources/milkdrop：
      // 不含 `/resources/` 前缀，缺此标记时内置预设 matchesReference
      // 恒 false（当前分类/预设不标注、步进按钮永远跳回第一个）。
      '/auradsp_resources/milkdrop/',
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
    // APP-28（2026-12-21）：越根引用原样返回伪路径——调用方对「解析结果仍是
    // builtin: 伪路径」已有延后/跳过处理，不会拿它去撞原生层。
    if (escapesBuiltinRoot(id)) return path;
    final sep = Platform.pathSeparator;
    final hasExtension =
        id.toLowerCase().endsWith('.milk') ||
        id.toLowerCase().endsWith('.milkdrop');
    // 可移植引用形态（portableRefFor 产出）：id 是分类相对路径且含
    // 扩展名，直接探落盘根下的对应文件。**已知旧分类除外**：旧目录可能
    // 残留同名脚本，直接路径存在并不代表它是当前内置版本，必须优先迁移
    // 到当前分类中的唯一同名资产。
    final categorized = id.contains('/') || id.contains('\\');
    final obsoleteRef = _isObsoleteCategorizedRef(id);
    if ((categorized || hasExtension) && !obsoleteRef) {
      final direct = '$dir$sep${_localRelPath(id)}';
      if (isAllowedBuiltinRel(id) && File(direct).existsSync()) return direct;
      if (!categorized) {
        // 扁平旧布局：继续走下方平铺/迁移解析。
      } else if (!isAllowedBuiltinRel(id)) {
        final migrated = _findUniqueCurrentMigration(id);
        if (migrated != null) return migrated;
        return path;
      }
    }
    if (obsoleteRef) {
      final cacheKey = '$dir\n$id';
      final cached = _legacyMigrationCache[cacheKey];
      if (cached != null && File(cached).existsSync()) return cached;
      final migrated = _findUniqueCurrentMigration(id);
      if (migrated != null) {
        _legacyMigrationCache[cacheKey] = migrated;
        return migrated;
      }
      // 找不到唯一当前目标时返回伪路径：旧分类脚本可能来自旧版
      // 安装残留/已下架，不能拿它去喂 projectM（会加载失败回退原生）。
      // 页面扫描会把失效引用自愈到当前库中的有效预设。
      return path;
    }
    // 旧版本把三只预设放在内置根的平铺位置；分类化后实际文件位于
    // 子目录。先查平铺路径，再按文件名在分类目录中定位，使旧会话
    // 恢复的 builtin:cosmic_warp 仍能解析到迁移后的真文件。
    final fileName = id.split(RegExp(r'[\\/]')).last;
    final bareId = _presetStem(fileName);
    final flat = '$dir$sep${hasExtension ? fileName : '$bareId.milk'}';
    final legacyRel = categorized ? null : _legacyBuiltinRelPaths[bareId];
    if (legacyRel != null) {
      final migrated = '$dir$sep${legacyRel.replaceAll('/', sep)}.milk';
      if (File(migrated).existsSync()) return migrated;
    }
    if (!categorized) {
      final current = _findUniqueCurrentMigration(fileName);
      if (current != null) return current;
    }
    final flatRel = hasExtension ? fileName : '$bareId.milk';
    if (!categorized &&
        isAllowedBuiltinRel(flatRel) &&
        File(flat).existsSync()) {
      return flat;
    }
    // RV18-APP-28：带分类的非旧分类引用直达不存在即如实失效，不得按
    // 末段 stem 兜底到同名内置（如任意分类 cosmic_warp 被劫持到内置
    // 07_particles 版）。stem 迁移只限裸 id；旧分类已在上面处理。
    if (!categorized && Directory(dir).existsSync()) {
      // 裸 id 引用失效时按末段 stem 兜底搜索；旧分类引用已在
      // 上面用「唯一当前目标」处理，不能让旧目录再次赢得先到先得。
      // L-19（2026-12-21）：负结果缓存（HUD 每帧对失效引用都走这里）。
      final wantStem = _presetStem(id.split(RegExp(r'[\\/]')).last);
      final stemHit = _cachedLookup(
        _stemSearchCache,
        _stemSearchCacheStamp,
        dir,
        wantStem,
        () {
          final matches = <String>[];
          for (final entity in Directory(dir).listSync(recursive: true)) {
            if (entity is! File) continue;
            final candidateRel = _relativeToRoot(entity.path, dir);
            if (candidateRel == null ||
                !isAllowedBuiltinRel(candidateRel)) {
              continue;
            }
            final fileName = entity.uri.pathSegments.lastWhere(
              (s) => s.isNotEmpty,
              orElse: () => '',
            );
            if (_presetStem(fileName) == wantStem) matches.add(entity.path);
          }
          return matches.length == 1 ? matches.single : null;
        },
      );
      if (stemHit != null) return stemHit;
    }
    if (categorized) {
      return isAllowedBuiltinRel(id) ? '$dir$sep${_localRelPath(id)}' : path;
    }
    return isAllowedBuiltinRel(flatRel) ? flat : path;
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
  const MilkdropLibraryScan({
    required this.presets,
    required this.aliveFiles,
    this.supersededFiles = const <String>{},
  });

  final List<MilkdropPreset> presets;

  /// 仍存在于磁盘的单文件登记；调用方据此清理已消失的记忆项。
  final List<String> aliveFiles;

  /// 可唯一映射到当前内置资产、因而不再重复展示的旧分类物理副本。
  /// 仅用于 UI 合并去重；文件本身仍保留在磁盘上。
  final Set<String> supersededFiles;
}

String _comparisonPath(String path) {
  var normalized = path.replaceAll('\\', '/');
  if (PlatformProfile.isWindows) normalized = normalized.toLowerCase();
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  return normalized;
}

bool _isWithinRoot(String path, String root) {
  final candidate = _comparisonPath(path);
  final base = _comparisonPath(root);
  final prefix = base.endsWith('/') ? base : '$base/';
  return candidate.startsWith(prefix);
}

String? _relativeToRoot(String path, String root) {
  if (!_isWithinRoot(path, root)) return null;
  final normalizedPath = path.replaceAll('\\', '/');
  final normalizedRoot = root.replaceAll('\\', '/');
  final isFilesystemRoot =
      normalizedRoot == '/' || RegExp(r'^[A-Za-z]:/$').hasMatch(normalizedRoot);
  var rootLength = normalizedRoot.length;
  if (rootLength > 1 && normalizedRoot.endsWith('/') && !isFilesystemRoot) {
    rootLength--;
  }
  final prefixLength = rootLength + (isFilesystemRoot ? 0 : 1);
  if (normalizedPath.length <= prefixLength) return null;
  return normalizedPath.substring(prefixLength);
}

/// 返回内置根中可唯一映射到当前同名资产的旧分类副本。
///
/// 只比较本次内置扫描实际看到的当前文件，不依赖另一运行时的
/// `builtinDir`，因此 isolate 与 resources/落盘根都适用。旧目录中的
/// 未知名称、已下架脚本、多个同名候选以及根外用户文件均不标记。
Set<String> _findSupersededLegacyCopies(
  String root,
  List<MilkdropPreset> builtin,
) {
  final currentByName = <String, List<MilkdropPreset>>{};
  final legacyByName = <String, List<MilkdropPreset>>{};
  for (final preset in builtin) {
    final rel = _relativeToRoot(preset.filePath, root);
    if (rel == null) continue;
    final parts = rel.split('/');
    final hasCategory = parts.length > 1;
    var legacyKey = rel;
    if (PlatformProfile.isWindows) legacyKey = legacyKey.toLowerCase();
    final isManagedLegacy =
        hasCategory &&
        MilkdropPreset._legacyManagedAssetPaths.contains(legacyKey);
    final isCurrentCategory =
        hasCategory &&
        MilkdropPreset._currentBuiltinCategories.contains(parts.first);
    if (!isManagedLegacy && !isCurrentCategory) continue;
    final byName = isManagedLegacy ? legacyByName : currentByName;
    final stem = MilkdropPreset.presetStem(preset.filePath).toLowerCase();
    byName.putIfAbsent(stem, () => []).add(preset);
  }

  final superseded = <String>{};
  for (final entry in legacyByName.entries) {
    final current = currentByName[entry.key] ?? const [];
    // 当前目标与旧来源都必须唯一：多个旧同名文件可能是用户自己的
    // 不同脚本，不能因为它们都叫某个内置名就全部隐藏。
    if (entry.value.length == 1 && current.length == 1) {
      superseded.add(entry.value.single.filePath);
    }
  }
  return superseded;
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
  List<String>? builtinAllowlist,
}) {
  final previousAllowlist = MilkdropPreset.builtinAssetAllowlist;
  if (builtinAllowlist != null) {
    MilkdropPreset.setBuiltinAssetAllowlist(builtinAllowlist.toSet());
  }
  final merged = <String, MilkdropPreset>{};
  var superseded = const <String>{};
  if (builtin != null) {
    final builtinPresets = MilkdropPresetScanner.scanDirectory(builtin);
    final legacyCopies = _findSupersededLegacyCopies(builtin, builtinPresets);
    final hidden = Set<String>.of(legacyCopies);
    for (final preset in builtinPresets) {
      final rel = _relativeToRoot(preset.filePath, builtin);
      if (rel == null) continue;
      final normalized = MilkdropPreset._normalizedRel(rel);
      final top = normalized.split('/').first;
      // 旧顶层分类（历次重分类遗留）整目录不展示：它们会与当前分类
      // 显示成同名文件夹，且旧脚本在 projectM 里多半无效/黑屏。
      if (MilkdropPreset.isObsoleteBuiltinCategory(top) ||
          !MilkdropPreset.isAllowedBuiltinRel(normalized)) {
        hidden.add(preset.filePath);
      }
    }
    superseded = Set.unmodifiable(hidden);
    for (final preset in builtinPresets) {
      if (hidden.contains(preset.filePath)) continue;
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
  if (builtinAllowlist != null) {
    MilkdropPreset.setBuiltinAssetAllowlist(previousAllowlist);
  }
  return MilkdropLibraryScan(
    presets: merged.values.toList(growable: false),
    aliveFiles: List<String>.unmodifiable(alive),
    supersededFiles: superseded,
  );
}

/// [scanMilkdropLibrary] 的 isolate 包装（参数经形参显式传递）。
Future<MilkdropLibraryScan> scanMilkdropLibraryAsync({
  String? builtin,
  List<String> userDirs = const [],
  List<String> looseFiles = const [],
  List<String>? builtinAllowlist,
}) => Isolate.run(
  () => scanMilkdropLibrary(
    builtin: builtin,
    userDirs: userDirs,
    looseFiles: looseFiles,
    builtinAllowlist: builtinAllowlist,
  ),
);
