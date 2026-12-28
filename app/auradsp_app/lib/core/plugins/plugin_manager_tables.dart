// plugin_manager_tables.dart — 厂商表/编辑器隔离名单/崩溃日志（plugin_manager.dart 的 part，2026-10-28 拆分）。
part of 'plugin_manager.dart';

/// 挂载崩溃隔离名单的条目（P3，2026-12-07）。
///
/// 病史：名单原本是 `List<String>`（小写子串，匹配 name 或 path）。对一包多
/// 插件这是**整包级**语义——包里某个子插件崩了会把同包其它插件一起拦掉。
/// 现在扩展为条目：带 [path] 时按 `path + id` 精确匹配（[id] 为空表示该
/// path 下任意条目），只有旧的纯子串条目才退回原来语义。
///
/// **向后兼容是硬要求**：旧 JSON 里的字符串条目必须能读、能继续拦，不能被
/// 当成脏数据丢掉——那等于把用户已经踩过的崩溃重新放开一次。
///
/// 粒度能做到多细取决于崩溃时手里有什么：加载崩溃能从 journal 拿到
/// `path + id`；预检崩溃时插件还没展开，只能拿到 `path`（整包）。
/// 这处差异是数据本身决定的，不是实现偷懒。
class LoadQuarantineEntry {
  /// 旧格式口径：小写子串，匹配插件 name 或 path。新格式下为空。
  final String pattern;

  /// 精确 path；为空表示按 [pattern] 子串匹配（旧语义）。
  final String path;

  /// 精确 id（VST3 class cid / CLAP descriptor id）；为空表示该 path 下任意。
  final String id;

  /// 来源：legacy / probe-crash / load-crash。
  final String reason;

  /// 宿主/进程退出码；0 表示未知（旧数据或非崩溃来源）。
  final int exitCode;

  /// 累计命中次数（同一条目重复崩溃时累加，便于将来做"屡犯"特调）。
  final int count;

  /// 最后一次命中时间（UTC ISO8601）。
  final String lastSeen;

  /// 面向名单的特调占位：P3 只持久化、不消费任何规则。
  final Map<String, dynamic> tuning;

  const LoadQuarantineEntry({
    this.pattern = '',
    this.path = '',
    this.id = '',
    this.reason = '',
    this.exitCode = 0,
    this.count = 1,
    this.lastSeen = '',
    this.tuning = const {},
  });

  bool get isEmpty => pattern.isEmpty && path.isEmpty;

  /// 是否拦截该插件。精确条目优先：同 path 下不同 id 互不牵连。
  bool matches(PluginMetadata m) {
    if (path.isNotEmpty) {
      if (m.path != path) return false;
      return id.isEmpty || m.id == id;
    }
    if (pattern.isEmpty) return false;
    return m.path.toLowerCase().contains(pattern) ||
        m.name.toLowerCase().contains(pattern);
  }

  Map<String, dynamic> toJson() => {
    if (pattern.isNotEmpty) 'pattern': pattern,
    if (path.isNotEmpty) 'path': path,
    if (id.isNotEmpty) 'id': id,
    'reason': reason,
    'exitCode': exitCode,
    'count': count,
    if (lastSeen.isNotEmpty) 'lastSeen': lastSeen,
    if (tuning.isNotEmpty) 'tuning': tuning,
  };

  factory LoadQuarantineEntry.fromJson(dynamic json) {
    if (json is String) {
      // 旧格式：一个裸字符串就是一个子串条目。
      return LoadQuarantineEntry(pattern: json.toLowerCase(), reason: 'legacy');
    }
    if (json is Map) {
      return LoadQuarantineEntry(
        pattern: (json['pattern'] as String? ?? '').toLowerCase(),
        path: json['path'] as String? ?? '',
        id: json['id'] as String? ?? '',
        reason: json['reason'] as String? ?? '',
        exitCode: (json['exitCode'] as num?)?.toInt() ?? 0,
        count: (json['count'] as num?)?.toInt() ?? 1,
        lastSeen: json['lastSeen'] as String? ?? '',
        tuning: (json['tuning'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
    }
    return const LoadQuarantineEntry();
  }
}

/// 一次待用户决定的「预检超时」请求（2026-12-10）。
///
/// 宿主仍存活、只是元数据查询 3s 没回（多因插件卡在初始化）。不登记隔离，
/// 由 UI 弹基础选择框问「仍要尝试/取消」。slot/path/id 用于「仍要尝试」时
/// 以 skipProbe=true 原样重发 pluginSlotLoad。
class ProbeTimeoutRequest {
  final int slot;
  final String path;
  final String id;
  const ProbeTimeoutRequest({
    required this.slot,
    required this.path,
    required this.id,
  });
}

extension PluginManagerTables on PluginManager {
  // --- 插件级预设数据：厂商表 + 编辑器隔离名单 + 崩溃自动登记 ---

  /// 一次性加载 assets/presets/plugin_tables.json 的厂商表与隔离名单默认值，
  /// 与 config 增量合并后：把 close 名单推给引擎（跳过 removed()），
  /// 并检查上一进程的崩溃日志做自动登记。
  Future<void> loadPluginTables() async {
    if (_tablesLoaded) return;
    Map<String, dynamic>? defaults;
    try {
      final raw = await rootBundle.loadString(
        'assets/presets/plugin_tables.json',
      );
      final decoded = jsonDecode(raw);
      defaults = decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (e, st) {
      swallow(e, st);
      defaults = null;
    }
    // APP1-38：资产失败不播种空名单、不置已加载——下次调用重试，
    // 出厂隔离（zebra2 等）不因一次资产抖动永久丢失。
    if (defaults == null) {
      dbgLog('[PluginManager] plugin tables asset unavailable; will retry');
      return;
    }
    try {
      final vt = defaults['vendorTable'];
      _vendorTable = vt is Map
          ? {
              for (final e in vt.entries)
                if (e.value is String) '${e.key}': e.value as String,
            }
          : {};
      final defQRaw = defaults['editorQuarantine'];
      final defQ = defQRaw is Map ? defQRaw : const {};
      // 隔离名单：config 持久化优先；首次运行从资产默认值播种。
      if (!PluginManager._quarantineConfigFile().existsSync()) {
        _saveQuarantineLists(
          close: _normPatterns(defQ['close']),
          open: _normPatterns(defQ['open']),
          load: (defQ['load'] is List ? defQ['load'] as List : const [])
              .map(LoadQuarantineEntry.fromJson)
              .where((e) => !e.isEmpty)
              .toList(),
        );
      }
      final cfg = _readQuarantineConfig();
      // APP1-37（残余，2026-12-28）：读入即规范化（trim／小写／去空／去重）。
      // 引擎按小写子串匹配、多个模式以逗号拼接下发：空串在引擎侧匹配
      // 一切（等于隔离全部插件的编辑器），带空白或大写的模式永不命中。
      // 此前只有保存侧去了空串，手改过的配置文件原样进内存。
      _closeQuarantine
        ..clear()
        ..addAll(_normPatterns(cfg['close']));
      _openQuarantine
        ..clear()
        ..addAll(_normPatterns(cfg['open']));
      _loadQuarantine
        ..clear()
        ..addAll(
          (cfg['load'] ?? const [])
              .map(LoadQuarantineEntry.fromJson)
              .where((e) => !e.isEmpty),
        );
      _autoRegisterFromCrashJournal();
      _sendQuarantineToEngine();
      if (PluginManager._editorJournalFile().existsSync()) {
        _startJournalTimerIfNeeded();
      }
      _tablesLoaded = true; // APP1-38 全流程成功才置位
      _notify();
    } catch (e, st) {
      swallow(e, st);
      _tablesLoaded = false; // 失败可重试
    }
  }

  /// 当前生效的编辑器关闭隔离名单（引擎跳过 removed()），小写子串。
  List<String> get closeQuarantine => List.unmodifiable(_closeQuarantine);

  /// 当前生效的编辑器打开隔离名单（应用阻止打开），小写子串。
  List<String> get openQuarantine => List.unmodifiable(_openQuarantine);

  /// 当前生效的挂载崩溃隔离名单（P3：条目化，可精确到 path + id）。
  List<LoadQuarantineEntry> get loadQuarantine =>
      List.unmodifiable(_loadQuarantine);

  /// 插件是否曾导致挂载崩溃。精确条目按 path + id 判定，同包其它插件不受牵连。
  bool isLoadCrashKnown(PluginMetadata meta) =>
      _loadQuarantine.any((e) => e.matches(meta));

  /// 只有 path + id、没有完整元数据的场景（会话回放）。
  ///
  /// 旧子串条目在这里只能按 path 判断（name 不知情），保持"保守拦住"——
  /// 宁可少恢复一次，也不把用户踩过的崩溃重新放开。
  bool isLoadCrashKnownSlot(String path, String id) {
    if (path.isEmpty) return false;
    final lp = path.toLowerCase();
    for (final e in _loadQuarantine) {
      if (e.path.isNotEmpty) {
        if (e.path == path && (e.id.isEmpty || e.id == id)) return true;
        continue;
      }
      if (e.pattern.isNotEmpty && lp.contains(e.pattern)) return true;
    }
    return false;
  }

  /// 插件是否曾导致编辑器打开崩溃（仅用于提示，不阻止操作）。
  bool isEditorCrashKnown(PluginMetadata meta) {
    final ln = meta.name.toLowerCase();
    final lp = meta.path.toLowerCase();
    for (final p in _openQuarantine) {
      if (ln.contains(p)) return true;
      if (lp.contains(p)) return true;
    }
    return false;
  }

  void _sendQuarantineToEngine() {
    _commandSender?.call({
      'cmd': 'setEditorQuarantineList',
      'patterns': _closeQuarantine.join(','),
    });
    // PLUG-ISO-1：隔离名单 = open ∪ close——任一名单认定该插件
    // 编辑器危险（打开崩过或关闭崩过），其编辑器都走子宿主隔离。
    final iso = <String>{..._closeQuarantine, ..._openQuarantine}.join(',');
    _commandSender?.call({'cmd': 'setEditorIsolationList', 'patterns': iso});
  }

  Map<String, List<dynamic>> _readQuarantineConfig() {
    try {
      final read = DocumentStore.readJson(
        PluginManager._quarantineConfigFile().path,
      );
      if (!read.ok) return {'close': const [], 'open': const []};
      final j = read.data!;
      return {
        'close': (j['close'] as List?)?.cast<dynamic>() ?? const [],
        'open': (j['open'] as List?)?.cast<dynamic>() ?? const [],
        // P3：load 段可能是旧格式（裸字符串）或新格式（条目对象），
        // 统一交给 LoadQuarantineEntry.fromJson 归一化。
        'load': (j['load'] as List?)?.cast<dynamic>() ?? const [],
      };
    } catch (e, st) {
      swallow(e, st);
      return {'close': const [], 'open': const [], 'load': const []};
    }
  }

  /// 隔离模式规范化：trim、转小写、去空、去重（保持原序）。只认字符串——
  /// 配置里的数字等其它类型不是模式，丢弃。含逗号的模式原样保留：
  /// 引擎按逗号拆分模式，这种模式会被拆开（转义还是拒绝属裁定，未动）。
  static List<String> _normPatterns(dynamic raw) => raw is List
      ? {
          for (final e in raw)
            if (e is String && e.trim().isNotEmpty) e.trim().toLowerCase(),
        }.toList()
      : const [];

  void _saveQuarantineLists({
    required List<String> close,
    required List<String> open,
    List<LoadQuarantineEntry>? load,
  }) {
    try {
      ConfigManager.writeJsonFile(PluginManager._quarantineConfigFile().path, {
        'close': _normPatterns(close),
        'open': _normPatterns(open),
        // P3：load 段统一写条目对象；旧字符串条目由 fromJson 归一化后
        // 在这里自然升级为新格式（读旧写新，不丢数据）。
        'load': (load ?? _loadQuarantine)
            .where((e) => !e.isEmpty)
            .map((e) => e.toJson())
            .toList(),
      });
    } catch (e) {
      dbgLog('[PluginManager] quarantine config save failed: $e');
    }
  }

  /// 记录挂载在途日志（防硬崩溃闪退死循环）
  void _journalPluginLoading(PluginMetadata meta) {
    try {
      final path = PluginManager._loadJournalFile().path;
      final now = DateTime.now().millisecondsSinceEpoch;
      final entry = {
        'path': meta.path,
        // P3：记下 id，崩溃后登记才能精确到"包里的哪一个"，而不是整包。
        'id': meta.id,
        'name': meta.name,
        'loadedAt': now,
        // 归属标记（2026-12-09）：journal 是全机共享文件，双开时另一个
        // 实例启动会把「正在正常加载」的条目误认领成崩溃。pid+beat 让
        // 认领方能区分「活进程的在途日志」与「死进程的残留」。
        'pid': pid,
        'beat': now,
      };
      DocumentStore.writeJson(
          path,
          journalAppend(
              DocumentStore.readJsonList(path) ?? const [], entry));
      _startJournalBeatTimerIfNeeded();
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 挂载前预检发现宿主崩溃（P1/P3，2026-12-07）。
  ///
  /// 与崩溃日记的区别：日记要等下次启动才知道"上次崩了"，这里当场就能归因，
  /// 且能带退出码。登记进**同一份** `_loadQuarantine`——挂载前拦截、可在设置里
  /// 清空，语义与既有隔离完全一致（不新造一套名单）。
  ///
  /// 粒度：预检失败时插件还没展开，通常拿不到 `id`，只能记到整包（`id` 为空）；
  /// 若调用方恰好知道 id（例如带 id 的加载失败），会精确到 `path + id`，
  /// 同包其它插件不受牵连。
  void onPluginProbeCrashed(String path, String id, String err, int exitCode) {
    if (path.isEmpty) return;
    // APP1-11：预检中止是正常终态，清 load journal，免得正常
    // 退出被下次启动误登记 load-crash（隔离已由本函数登记）。
    _journalPluginLoaded(path);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final idx = _loadQuarantine.indexWhere((e) => e.path == path && e.id == id);
    if (idx >= 0) {
      final old = _loadQuarantine[idx];
      _loadQuarantine[idx] = LoadQuarantineEntry(
        path: old.path,
        id: old.id,
        reason: 'probe-crash',
        exitCode: exitCode,
        count: old.count + 1,
        lastSeen: nowIso,
        tuning: old.tuning,
      );
    } else {
      _loadQuarantine.add(
        LoadQuarantineEntry(
          path: path,
          id: id,
          reason: 'probe-crash',
          exitCode: exitCode,
          count: 1,
          lastSeen: nowIso,
        ),
      );
    }
    _saveQuarantineLists(
      close: _closeQuarantine,
      open: _openQuarantine,
      load: _loadQuarantine,
    );
    _lastError = l10n.noticePluginProbeCrashQuarantine(err);
    _notify();
  }

  /// 待用户决定的「预检超时」请求（2026-12-10）。
  ///
  /// 与崩溃不同：宿主仍活着，只是这条查询 3s 没回（多因插件卡在初始化）。
  /// 不登记隔离名单——改由 UI 弹基础选择框问「仍要尝试/取消」。状态层收到
  /// isolate 的 `pluginProbeTimeout` 事件后存这里并 _notify；UI 页（plugins_page）
  /// 监听后弹框：选「仍要尝试」→ 发 skipProbe=true 重载；选「取消」→ 清掉。
  /// 存储字段（pendingProbeTimeout）在主类，extension 不能加实例字段。
  void onPluginProbeTimeout(int slot, String path, String id) {
    if (path.isEmpty) return;
    _journalPluginLoaded(path); // APP1-11 预检中止清 journal
    // APP1-35：已有待决请求时不被后到者覆盖（身份保留先到者）。
    final pending = pendingProbeTimeout;
    if (pending != null &&
        (pending.slot != slot || pending.path != path)) {
      dbgLog('[PluginManager] probe timeout ignored, another pending: '
          '${pending.path}');
      return;
    }
    pendingProbeTimeout = ProbeTimeoutRequest(slot: slot, path: path, id: id);
    _notify();
  }

  /// 清除待决请求（用户已做决定或关闭弹框）。
  void clearPendingProbeTimeout() {
    if (pendingProbeTimeout == null) return;
    pendingProbeTimeout = null;
    _notify();
  }

  /// 按 path+id 在已扫描条目里查插件（「预检超时→仍要尝试」重发加载时用）。
  /// id 为空时退回该 path 下第一条。
  PluginMetadata? findScannedPlugin(String path, [String id = '']) {
    for (final p in plugins) {
      if (p.path != path) continue;
      if (id.isEmpty || p.id == id) return p;
    }
    return null;
  }

  /// 挂载前预检展开出的条目（P1，2026-12-07）。
  ///
  /// 一包多插件在快扫下只有一条，预检当场拿到全部条目。P2 会把列表就地换成
  /// 包裹；本轮先给出可感知反馈（多插件时提示已按第一个加载）。
  void onPluginProbeExpanded(
    String path,
    dynamic plugins, {
    String loadedId = '',
  }) {
    if (path.isEmpty || plugins is! List) return;
    final metas = <PluginMetadata>[];
    for (final p in plugins) {
      if (p is! Map) continue;
      try {
        metas.add(PluginMetadata.fromJson(Map<String, dynamic>.from(p)));
      } catch (e, st) {
        swallow(e, st);
      }
    }
    if (metas.isEmpty) return;

    /* 包级厂商归一（2026-12-07）：同包条目共享同一个二进制，厂商必然一致。
     * 深扫已能给出真值（LSP 实测 198 条全是 "LSP CLAP"），但个别条目可能
     * 落到目录名兜底（例如 `assets`），于是同一包裹里出现两套厂商、被拆到
     * 两个分组。这里取包内出现次数最多的非退化厂商，统一覆盖同包条目。 */
    final vendors = <String, int>{};
    for (final m in metas) {
      final v = m.vendor.trim();
      if (v.isEmpty || v == 'Unknown') continue;
      vendors[v] = (vendors[v] ?? 0) + 1;
    }
    if (vendors.length > 1) {
      final dominant = vendors.entries
          .reduce((a, b) => a.value >= b.value ? a : b)
          .key;
      for (var i = 0; i < metas.length; i++) {
        if (metas[i].vendor != dominant) {
          metas[i] = metas[i].copyWith(vendor: dominant);
        }
      }
    }

    /* 用预检结果替换该 bundle 的旧条目：快扫只产出文件级一条，替换后
     * 列表就地展开成包裹（P2，2026-12-07）。
     *
     * 匹配不能只做字符串相等：预检回传的是宿主解析后的真实路径，与快扫
     * 条目可能差在盘符大小写、斜杠方向，或一个是 bundle 目录、一个是其
     * 内部二进制。精确比较会让旧条目残留，列表里同时出现「文件条目 +
     * 包裹」两份，看起来就像"还是只有一个插件"。
     *
     * 2026-12-07 修正：预检结果是**包的完整真相**，无条件整包替换——连
     * 「同 path 但 id 为空」的旧文件条目一起清掉。旧实现只在 id 集合不同
     * 时才替换，而快扫文件条目 id 为空、`_samePluginSource` 又把它算作
     * 同一来源，于是缓存里那条 `assets` 厂商的文件条目永远留在列表里，
     * 既显不出真实厂商（LSP CLAP），也让包裹看起来"没展开"。 */
    final existing = _plugins
        .where((p) => _samePluginSource(p.path, path))
        .toList();
    // 幂等：已是同一份展开结果（条目数与 id 集合都一致）就不再动列表，
    // 避免每次挂载都触发一次无意义的整表重建。
    final metaIds = metas.map((e) => e.id).toSet();
    final existingExpanded = existing.where((e) => e.id.isNotEmpty);
    if (existingExpanded.length == metas.length &&
        existingExpanded.map((e) => e.id).toSet().length == metaIds.length &&
        existingExpanded.every((e) => metaIds.contains(e.id))) {
      return;
    }

    _plugins.removeWhere((p) => _samePluginSource(p.path, path));
    _plugins.addAll(metas);

    /* 插槽元数据同步（2026-12-07）：列表已换成包内条目，但插槽状态里还存着
     * 快扫的文件级元数据（id 为空）。`getSlotPlugin == plugin` 用的是
     * path+id 相等性，于是「刚挂上」的那条在列表里显示为未挂载——业主看到
     * 的就是"加载了但列表没变化"。这里把插槽里的元数据换成包内同 id 的条目。 */
    if (loadedId.isNotEmpty) {
      for (var s = 0; s < PluginManager.kMaxSlots; s++) {
        final st = getSlotStatus(s);
        final cur = st.plugin;
        if (cur == null || !_samePluginSource(cur.path, path)) continue;
        // 同一路径可能是一包多插件：只补本次实际加载的条目。别的槽若已挂
        // 同包的另一条，不能被 loadedId 覆盖，否则会话保存会记错插件。
        if (cur.id.isNotEmpty && cur.id != loadedId) continue;
        final match = metas.where((m) => m.id == loadedId);
        if (match.isEmpty) continue;
        _slotStatuses[s] = PluginHostStatus.fromJson({
          ...st.toJson(),
          'plugin': match.first.toJson(),
        });
      }
    }
    if (metas.length > 1) {
      _lastNotice =
          l10n.noticePluginPackageExpanded(
              _probePackageName(metas), metas.length);
    }
    _notify();
  }

  /// 挂载完成（成功或返回错误码）：清除在途挂载日志。
  /// 只删自己写的条目：双开时另一实例的在途日志不归本进程收尾。
  void _journalPluginLoaded(String path) {
    try {
      final jPath = PluginManager._loadJournalFile().path;
      final j = DocumentStore.readJsonList(jPath);
      if (j == null) return;
      // APP1-33：只删本进程匹配 path 的条目，其余（多槽并发/
      // 外国实例）保留。
      final rest = journalRemoveOwn(j, pid: pid, path: path);
      if (rest.isEmpty) {
        DocumentStore.delete(jPath);
      } else {
        DocumentStore.writeJson(jPath, rest);
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 记录卸载在途日志（卸载崩溃学习环，2026-12-09）：卸载前落盘，
  /// 卸载终态回执时清除（[_journalPluginUnloaded]）；若进程在卸载期
  /// 暴毙，残留条目下次启动被认领、插件登记进 open+close 名单——
  /// 此后其卸载在引擎侧走弃置路线、编辑器走进程隔离。与挂载日志
  /// 同构：pid+beat 区分活进程在途与死进程残留。
  void _journalPluginUnloading(PluginMetadata meta) {
    try {
      final path = PluginManager._unloadJournalFile().path;
      final now = DateTime.now().millisecondsSinceEpoch;
      final entry = {
        'path': meta.path,
        'id': meta.id,
        'name': meta.name,
        'unloadedAt': now,
        'pid': pid,
        'beat': now,
      };
      DocumentStore.writeJson(
          path,
          journalAppend(
              DocumentStore.readJsonList(path) ?? const [], entry));
      _startJournalBeatTimerIfNeeded();
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 卸载完成：清除在途卸载日志（只删自己写的，口径同挂载版）。
  void _journalPluginUnloaded([String? path]) {
    try {
      final jPath = PluginManager._unloadJournalFile().path;
      final j = DocumentStore.readJsonList(jPath);
      if (j == null) return;
      final rest = journalRemoveOwn(j, pid: pid, path: path);
      if (rest.isEmpty) {
        DocumentStore.delete(jPath);
      } else {
        DocumentStore.writeJson(jPath, rest);
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// journal 条目是否属于「另一个还活着的进程」：pid 不是本进程且
  /// 心跳新鲜（<10s）。无 pid/beat 的旧格式条目一律按死进程残留处理，
  /// 保持旧行为（真崩溃残留必须能被认领）。
  bool _journalEntryForeignLive(Map e) {
    final p = e['pid'];
    final b = e['beat'];
    if (p is! int || p == pid || b is! int) return false;
    return DateTime.now().millisecondsSinceEpoch - b < 10000;
  }

  /// 心跳定时器：在途/打开日志存在期间每 2s 刷新自己条目的 beat，
  /// 让并发实例的启动认领能把本进程认作活进程。两份日志都无本进程
  /// 条目时自停。
  void _startJournalBeatTimerIfNeeded() {
    if (_journalBeatTimer != null) return;
    _journalBeatTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      var anyOwn = false;
      anyOwn =
          _beatJournalFile(PluginManager._loadJournalFile().path) || anyOwn;
      anyOwn =
          _beatJournalFile(PluginManager._editorJournalFile().path) || anyOwn;
      anyOwn =
          _beatJournalFile(PluginManager._unloadJournalFile().path) || anyOwn;
      if (!anyOwn) {
        _journalBeatTimer?.cancel();
        _journalBeatTimer = null;
      }
    });
  }

  /// 刷新一份 journal 文件里本进程条目的 beat；返回是否还有本进程条目。
  bool _beatJournalFile(String path) {
    try {
      final j = DocumentStore.readJsonList(path);
      if (j == null) return false;
      final now = DateTime.now().millisecondsSinceEpoch;
      var own = false;
      var changed = false;
      for (final e in j) {
        if (e is Map && e['pid'] == pid) {
          own = true;
          if (e['beat'] != now) {
            e['beat'] = now;
            changed = true;
          }
        }
      }
      if (changed) DocumentStore.writeJson(path, j);
      return own;
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 厂商表填充：命中即覆盖引擎 vendor 字段（数据驱动，引擎不硬编码厂商名）。
  String? _vendorLookup(PluginMetadata meta) =>
      matchVendorIn(_vendorTable, meta.name, meta.path);

  /// 崩溃日志：记录「正在打开该插件编辑器」。进程若在健康期内退出
  /// （未及 sweep 移除），下次启动自动登记。
  void _journalEditorOpened(PluginMetadata meta) {
    try {
      final path = PluginManager._editorJournalFile().path;
      final existing = List<dynamic>.from(
        DocumentStore.readJsonList(path) ?? const <dynamic>[],
      );
      existing.removeWhere((e) => e is Map && e['path'] == meta.path);
      final now = DateTime.now().millisecondsSinceEpoch;
      existing.add({
        'path': meta.path,
        'name': meta.name,
        'openedAt': now,
        // 归属标记：同 load journal，防并发实例误认领（见 _journalPluginLoading）。
        'pid': pid,
        'beat': now,
      });
      DocumentStore.writeJson(path, existing);
      // 写入日志后确保清扫定时器已激活
      _startJournalTimerIfNeeded();
      _startJournalBeatTimerIfNeeded();
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 周期清扫：打开超过 PluginManager.kOpenHealthyMs 的条目视为「打开成功」，从日志移除。
  void sweepEditorJournal() {
    try {
      final path = PluginManager._editorJournalFile().path;
      final j = DocumentStore.readJsonList(path);
      if (j == null) {
        // 缺失/坏格式：坏文件直接清掉，等待下次重建
        DocumentStore.delete(path);
        return;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final alive = j.where((e) {
        if (e is! Map) return false;
        // 并发实例的在途条目（心跳新鲜）不归本进程清扫，哪怕已过健康期。
        if (_journalEntryForeignLive(e)) return true;
        final t = e['openedAt'];
        return t is int && (now - t) < PluginManager.kOpenHealthyMs;
      }).toList();
      if (alive.isEmpty) {
        DocumentStore.delete(path);
      } else {
        DocumentStore.writeJson(path, alive);
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 编辑器正常关闭：立即移除本进程的 editor journal 条目
  /// （APP1-11，不等 15s sweep，免得正常退出被误登记）。
  void journalEditorClosed(String? path) {
    try {
      final jPath = PluginManager._editorJournalFile().path;
      final j = DocumentStore.readJsonList(jPath);
      if (j == null) return;
      final rest = journalRemoveOwn(j, pid: pid, path: path);
      if (rest.isEmpty) {
        DocumentStore.delete(jPath);
      } else {
        DocumentStore.writeJson(jPath, rest);
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 启动时检查崩溃日志：上一进程在编辑器打开后未健康化前退出（打开即崩溃）
  /// → 自动把该插件登记进 open 名单并持久化。登记后清空日志。
  void _autoRegisterFromCrashJournal() {
    // 1. 检查挂载崩溃日志（若上一进程在 load 期暴毙退出，在此登记隔离）
    final loadCrashed = <LoadQuarantineEntry>[];
    final nowIso = DateTime.now().toUtc().toIso8601String();
    try {
      final loadPath = PluginManager._loadJournalFile().path;
      final j = DocumentStore.readJsonList(loadPath);
      if (j != null) {
        final liveRemainder = <dynamic>[];
        for (final e in j) {
          if (e is! Map) continue;
          // 并发活进程的在途加载不是崩溃：不认领、原样留档给其主人。
          if (_journalEntryForeignLive(e)) {
            liveRemainder.add(e);
            continue;
          }
          final jPath = (e['path'] as String?)?.trim() ?? '';
          if (jPath.isNotEmpty) {
            // P3：journal 有 path（新记录还带 id）→ 记精确条目，
            // 同包其它插件不再被连坐；老 journal 没 id，退化为整包语义。
            loadCrashed.add(
              LoadQuarantineEntry(
                path: jPath,
                id: (e['id'] as String?)?.trim() ?? '',
                reason: 'load-crash',
                lastSeen: nowIso,
              ),
            );
            continue;
          }
          final p = _crashPattern(e['name'] as String?, e['path'] as String?);
          if (p != null && p.isNotEmpty) {
            loadCrashed.add(
              LoadQuarantineEntry(
                pattern: p.toLowerCase(),
                reason: 'load-crash',
                lastSeen: nowIso,
              ),
            );
          }
        }
        if (liveRemainder.isNotEmpty) {
          DocumentStore.writeJson(loadPath, liveRemainder);
        } else {
          DocumentStore.delete(loadPath);
        }
      }
    } catch (e, st) {
      swallow(e, st);
    }

    if (loadCrashed.isNotEmpty) {
      var loadChanged = false;
      for (final c in loadCrashed) {
        final exists = _loadQuarantine.any(
          (e) => e.path.isNotEmpty
              ? (e.path == c.path && e.id == c.id)
              : (c.pattern.isNotEmpty && e.pattern == c.pattern),
        );
        if (!exists) {
          _loadQuarantine.add(c);
          loadChanged = true;
        }
      }
      if (loadChanged) {
        _saveQuarantineLists(
          close: _closeQuarantine,
          open: _openQuarantine,
          load: _loadQuarantine,
        );
        _lastNotice = l10n.noticePluginCrashQuarantined;
        _notify();
      }
    }

    // 2. 检查编辑器打开崩溃日志
    List<String> crashed = [];
    try {
      final path = PluginManager._editorJournalFile().path;
      final j = DocumentStore.readJsonList(path);
      if (j == null) {
        DocumentStore.delete(path);
        return;
      }
      final liveRemainder = <dynamic>[];
      for (final e in j) {
        if (e is! Map) continue;
        // 并发活进程正开着的编辑器不是崩溃：不认领、原样留档。
        if (_journalEntryForeignLive(e)) {
          liveRemainder.add(e);
          continue;
        }
        final p = _crashPattern(e['name'] as String?, e['path'] as String?);
        if (p != null && p.isNotEmpty) crashed.add(p);
      }
      if (liveRemainder.isNotEmpty) {
        DocumentStore.writeJson(path, liveRemainder);
      } else {
        DocumentStore.delete(path);
      }
    } catch (e, st) {
      swallow(e, st);
    }
    if (crashed.isNotEmpty) {
      var changed = false;
      for (final c in crashed) {
        final lp = c.toLowerCase();
        if (!_openQuarantine.any((e) => e.toLowerCase() == lp)) {
          _openQuarantine.add(lp);
          changed = true;
        }
        // 崩溃历史同时进入 close 名单：下次关闭该插件时跳过其自身 teardown。
        if (!_closeQuarantine.any((e) => e.toLowerCase() == lp)) {
          _closeQuarantine.add(lp);
          changed = true;
        }
      }
      if (changed) {
        _saveQuarantineLists(close: _closeQuarantine, open: _openQuarantine);
        _lastNotice =
            l10n.noticePluginEditorCrashQuarantined(crashed.length);
        _notify();
      }
    }

    // 3. 检查卸载崩溃日志（2026-12-09 卸载学习环）：上一进程在卸载期
    // 暴毙 → 登记进 open+close 名单：此后编辑器走进程隔离、卸载在
    // 引擎侧走弃置路线（跳过 teardown），与编辑器崩溃同处置。
    final unloadCrashed = <String>[];
    try {
      final uPath = PluginManager._unloadJournalFile().path;
      final j = DocumentStore.readJsonList(uPath);
      if (j != null) {
        final liveRemainder = <dynamic>[];
        for (final e in j) {
          if (e is! Map) continue;
          if (_journalEntryForeignLive(e)) {
            liveRemainder.add(e);
            continue;
          }
          final p = _crashPattern(e['name'] as String?, e['path'] as String?);
          if (p != null && p.isNotEmpty) unloadCrashed.add(p);
        }
        if (liveRemainder.isNotEmpty) {
          DocumentStore.writeJson(uPath, liveRemainder);
        } else {
          DocumentStore.delete(uPath);
        }
      }
    } catch (e, st) {
      swallow(e, st);
    }
    if (unloadCrashed.isNotEmpty) {
      var changed = false;
      for (final c in unloadCrashed) {
        final lp = c.toLowerCase();
        if (!_openQuarantine.any((e) => e.toLowerCase() == lp)) {
          _openQuarantine.add(lp);
          changed = true;
        }
        if (!_closeQuarantine.any((e) => e.toLowerCase() == lp)) {
          _closeQuarantine.add(lp);
          changed = true;
        }
      }
      if (changed) {
        _saveQuarantineLists(close: _closeQuarantine, open: _openQuarantine);
        _sendQuarantineToEngine();
        _lastNotice =
            l10n.noticePluginUnloadCrashQuarantined(unloadCrashed.length);
        _notify();
      }
    }
  }

  static String? _crashPattern(String? name, String? path) {
    if (name != null && name.trim().isNotEmpty) return name.trim();
    if (path != null && path.trim().isNotEmpty) {
      final stem = path.trim().split(RegExp(r'[\\/]')).last;
      final dot = stem.lastIndexOf('.');
      return dot > 0 ? stem.substring(0, dot) : stem;
    }
    return null;
  }

  /// 按需启动崩溃日志清扫定时器（若尚未运行）。
  /// 仅在有日志文件需要清扫时才持有 Timer，以避免无谓的后台轮询。
  void _startJournalTimerIfNeeded() {
    if (_journalTimer != null) return; // 已在运行
    _journalTimer = Timer.periodic(
      const Duration(milliseconds: PluginManager.kOpenHealthyMs),
      (_) {
        sweepEditorJournal();
        // 若日志文件已不存在，则停止定时器，减少资源占用
        if (!PluginManager._editorJournalFile().existsSync()) {
          _journalTimer?.cancel();
          _journalTimer = null;
        }
      },
    );
  }
}

/// 厂商表匹配（纯函数，2026-10-28 加固 —— 替代裸子串）。
///
/// 规则：
/// 1. 名称**整体前缀**命中（`KV-Element` ← `kv-element`，保留连字符键）；
/// 2. 名称按非字母数字切词后**词首前缀**命中（`Zebra2` ← `zebra`）；
/// 3. 路径按目录段前缀命中（`...\u-he\Zebra2.vst3` ← `u-he`）；
/// 4. 多个 key 同时命中取**最长**者（等长按字典序），消除对 JSON 键序的
///    隐式依赖。
///
/// 为什么废弃裸子串：`hive` ⊂ `archive`、`element` ⊂ `Elements` 这类误归厂商
/// 无法从代码层拦，而厂商名会直接显示在插件列表里。
String? matchVendorIn(Map<String, String> table, String name, String path) {
  if (table.isEmpty) return null;
  final ln = name.toLowerCase();
  final lp = path.toLowerCase();
  final nameTokens = ln
      .split(RegExp(r'[^a-z0-9]+'))
      .where((t) => t.isNotEmpty)
      .toList();
  final pathSegments = lp
      .split(RegExp(r'[\\/]+'))
      .where((s) => s.isNotEmpty)
      .toList();

  String? bestKey;
  String? bestVendor;
  for (final e in table.entries) {
    final k = e.key.toLowerCase();
    if (k.isEmpty) continue;
    final hit =
        ln.startsWith(k) ||
        nameTokens.any((t) => t.startsWith(k)) ||
        pathSegments.any((s) => s.startsWith(k));
    if (!hit) continue;
    if (bestKey == null ||
        k.length > bestKey.length ||
        (k.length == bestKey.length && k.compareTo(bestKey) < 0)) {
      bestKey = k;
      bestVendor = e.value;
    }
  }
  return bestVendor;
}

/// 同一个插件来源的归一化比较（2026-12-07）。
///
/// 三件事要抹平：Windows 路径大小写、斜杠方向、以及「bundle 目录」与
/// 「bundle 内部二进制」的层级差。预检回传的 path 来自宿主，快扫 entry
/// 的 path 可能停在目录层；只做字符串相等会让旧条目残留。
bool _samePluginSource(String a, String b) {
  final na = a.replaceAll('\\', '/').toLowerCase();
  final nb = b.replaceAll('\\', '/').toLowerCase();
  if (na.isEmpty || nb.isEmpty) return false;
  if (na == nb) return true;
  return na.startsWith('$nb/') || nb.startsWith('$na/');
}

/// 包裹展示名：优先包内条目一致声明的 `bundleName`，否则用第一条的名称。
String _probePackageName(List<PluginMetadata> metas) {
  for (final m in metas) {
    final n = m.bundleName.trim();
    if (n.isNotEmpty) return n;
  }
  return metas.isEmpty ? '' : metas.first.name;
}
