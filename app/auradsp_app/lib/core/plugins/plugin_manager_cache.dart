// plugin_manager_cache.dart — 本地磁盘缓存持久化（plugin_manager.dart 的 part，2026-10-28 拆分）。
part of 'plugin_manager.dart';

extension PluginManagerCache on PluginManager {
  // --- 本地磁盘缓存持久化 ---

  /// 缓存信封结构版本（B1 专题四）。
  ///
  /// 病史：plugin_cache.json 曾是裸 list、无版本戳，loadCache() 无条件全量
  /// 加载；2026-10-10 缓存被 3 条伪造数据覆盖后长期压制真实扫描结果
  /// （E-5：mtime 2026-10-10、76 条 vendor 全为字面量 "Unknown"、id 全空）。
  /// 现行约定：
  ///   1. 落盘一律写信封 {schema, scannedAt, deep, plugins}；
  ///   2. 读盘校验 schema，不符（旧裸 list / 被篡改）即整份丢弃，
  ///      不呈现陈旧数据，由下一次扫描重建；
  ///   3. 落盘前自检：非空快照若 vendor 全为 Unknown/空则拒绝写回
  ///      （伪造/损坏缓存的签名）；
  ///   4. 条目唯一键 = path + id + format（2026-12-07 修正）。
  ///      旧键只到 path + format，对一包多插件是致命的：同包 N 条共享同一个
  ///      path，落盘与读盘都会被压成 1 条——LSP 的 .clap 有 198 个插件，
  ///      扫描/展开后在磁盘缓存里只剩 `A/B Tester x2 Mono` 一条，重启或
  ///      任何一次 saveCache 都会把包裹打回单条，表现为"加载后依然不显示包裹"。
  static const int kCacheSchemaVersion = 2;

  static File _getCacheFile() => File(
    ConfigManager.dataPath('plugins${Platform.pathSeparator}plugin_cache.json'),
  );

  /// 剔除磁盘路径已不存在的条目，并按 path+id+format 去重，返回被剔除的数量。
  ///
  /// A3/A4：缓存可能被手工改写，或插件在扫描后被卸载/移动。曾出现缓存只剩
  /// 3 条伪造路径（C:\VST3\...，丢失 Program Files\Common Files）而真实扫描
  /// 有 76 个，用户因此看到 3 个永远加载不了的插件。启动路径不在音频线程，
  /// 此处同步 IO 是安全的。
  ///
  /// 一包多插件（2026-12-07）：唯一键必须含 `id`。同包条目共享 path，
  /// 只按 path 去重会把 198 条压成 1 条，包裹连同缓存一起消失。
  int _dropMissingPaths() {
    if (_plugins.isEmpty) return 0;
    final before = _plugins.length;
    final seen = <String>{};
    _plugins = _plugins
        .where(
          (p) =>
              p.path.isNotEmpty &&
              pluginPathExists(p.path) &&
              seen.add(pluginCacheKey(p)),
        )
        .toList();
    return before - _plugins.length;
  }

  /// 加载磁盘缓存（启动时秒级恢复历史扫描结果）。
  /// schema 不符的缓存整份丢弃——宁可重启后为空等重扫，也不展示陈旧数据。
  Future<void> loadCache() async {
    try {
      final read = DocumentStore.readJson(_getCacheFile().path);
      if (!read.ok) {
        // 缺文件 / 坏 JSON / 超大文件：一律等重扫，不呈现陈旧数据。
        return;
      }
      final decoded = read.data!;
      if (decoded['schema'] != kCacheSchemaVersion) {
        dbgLog(
          '[PluginManager] loadCache：缓存 schema 不符或为旧版裸 list，'
          '整份丢弃，等待重新扫描',
        );
        return;
      }
      final list = decoded['plugins'];
      if (list is! List) {
        dbgLog('[PluginManager] loadCache：信封缺少 plugins 数组，丢弃');
        return;
      }
      _plugins = list
          .whereType<Map>()
          .map((m) => PluginMetadata.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final dropped = _dropMissingPaths() + await _dropUntrustedPaths();
      if (dropped > 0) {
        // 回写清理，避免每次启动重复展示失效条目
        await saveCache();
        dbgLog('[PluginManager] loadCache 剔除失效插件条目 $dropped 个');
      }
      if (_plugins.isNotEmpty) {
        _notify();
      }
    } catch (e) {
      dbgLog('[PluginManager] loadCache error: $e');
    }
  }

  /// 缓存里只有路径是「存在」还不够：攻击者/损坏缓存可写入扫描根之外
  /// 的 DLL，用户在列表点击即加载。按已授权扫描根过滤，并缓存同一路径
  /// 的真实路径判定，避免一包多用插件重复解析。
  Future<int> _dropUntrustedPaths() async {
    if (_plugins.isEmpty) return 0;
    final before = _plugins.length;
    final verdicts = <String, bool>{};
    final kept = <PluginMetadata>[];
    for (final p in _plugins) {
      if (p.path.isEmpty) continue;
      final ok = verdicts[p.path] ?? await isTrustedPluginSource(p.path);
      verdicts[p.path] = ok;
      if (ok) kept.add(p);
    }
    _plugins = kept;
    return before - kept.length;
  }

  /// 保存磁盘缓存（信封格式 + 落盘自检）。
  ///
  /// R17（2026-12-06 审查）：两处调用（loadCache 清理回写、扫描完成回调）
  /// 互不等待，可同时通过目录检查并写同一路径——后写者覆盖较新快照，极端
  /// 交错还会让读者看到半写 JSON。这里串行化：同一时刻只有一次落盘，排队
  /// 期间的重复调用合并（快照取自当前 _plugins，落下的必然是最新状态）。
  ///
  /// 串行化状态用 static：PluginManager 共用同一个缓存文件，即便多实例也
  /// 应互斥；extension 不能声明实例字段。
  static Future<void>? _saveChain;
  static bool _saveQueued = false;

  Future<void> saveCache() {
    if (_saveQueued) return _saveChain!;
    _saveQueued = true;
    final next = (_saveChain ?? Future<void>.value()).then((_) async {
      _saveQueued = false;
      await _saveCacheNow();
    });
    _saveChain = next;
    return next;
  }

  Future<void> _saveCacheNow() async {
    try {
      // 自检：非空快照却拿不到任何厂商名，是伪造/损坏缓层的签名，
      // 拒绝写回，避免把坏数据固化成"官方缓存"。
      if (_plugins.isNotEmpty &&
          _plugins.every((p) => p.vendor.isEmpty || p.vendor == 'Unknown')) {
        dbgLog(
          '[PluginManager] saveCache 自检未过'
          '（vendor 全空/Unknown），拒绝写回缓存',
        );
        return;
      }
      final file = _getCacheFile();
      // 父目录可能不存在（全新安装、或被外部清理过）。缺了这步 writeAsString 会
      // 抛 PathNotFoundException 并被下面的 catch 吞掉，表现为扫描结果每次启动都丢。
      final dir = file.parent;
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final seen = <String>{};
      final list = _plugins
          .where((p) => seen.add(pluginCacheKey(p)))
          .map((p) => p.toJson())
          .toList();
      final envelope = <String, dynamic>{
        'schema': kCacheSchemaVersion,
        'scannedAt': DateTime.now().toIso8601String(),
        'deep': _lastScanDeep,
        'plugins': list,
      };
      // 原子写（R17）：先写同目录临时文件再 rename。同目录保证 rename 不跨
      // 文件系统；Dart 的 File.rename 在目标存在时覆盖，读者要么看到旧完整
      // 文件、要么看到新完整文件，不会读到半截 JSON。
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(envelope), flush: true);
      await tmp.rename(file.path);
    } catch (e) {
      dbgLog('[PluginManager] saveCache error: $e');
    }
  }
}

/// 插件缓存条目的唯一键（2026-12-07）。
///
/// 必须含 `id`：一包多插件的条目共享同一个 path，只有 id（VST3 class cid /
/// CLAP descriptor id）不同。旧键 `<path>\0<format>` 会把整包压成一条，
/// 缓存一落盘包裹就消失。快扫的文件级条目 id 为空，与其展开后的包内条目
/// 自然分属不同键——展开时由 `_samePluginSource` 负责替换，不靠本键。
String pluginCacheKey(PluginMetadata p) =>
    '${p.path}\u0000${p.id}\u0000${p.format.label}';
