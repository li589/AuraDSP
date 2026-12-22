// plugin_manager_events.dart — 引擎事件回调与 JSON 解析（plugin_manager.dart 的 part，2026-10-28 拆分）。
part of 'plugin_manager.dart';

extension PluginManagerEvents on PluginManager {
  // --- 底层引擎事件回调处理 ---

  /// A5: 引擎 `auradsp_plugin_slot_load` 只返回 0/1，本身不携带诊断信息，
  /// 旧文案把 rc/slot 抛给用户却永远只能显示 "rc=0"，等于什么都没说。
  String _describeLoadFailure(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    if (!pluginPathExists(path)) {
      return l10n.noticePluginFileMissing(name);
    }
    return l10n.noticePluginLoadFailedDetail(name);
  }

  /// 扫描完成。`aborted` = 中途失败（深扫插件挂死/IPC 超时等）：此时
  /// 引擎可能只回传了残缺列表甚至空表，**保留上一次成功结果**并提示，
  /// 避免「一次坏插件把整个插件库清空」的观感事故。
  void onPluginScanned(int count, dynamic rawJson, {bool aborted = false}) {
    _isScanning = false;
    _scanDone = _scanTotal; // 收尾：进度条走满（避免停在 99% 的观感）
    if (aborted) {
      _lastScanCount = _plugins.length;
      _lastNotice = l10n.noticePluginScanAborted;
      _notify();
      return;
    }
    _lastScanCount = count;
    _parsePluginsJson(rawJson);
    // RV22-APP-08：启用根已被本轮扫描 supersede，其下隐藏条目
    // （旧缓存）不得在 saveCache 里残留复活。
    _hiddenCacheEntries.removeWhere(
        (e) => pluginPathUnderAnyRoot(e.path, _scanDirs));
    saveCache();
    _notify();
  }

  void onPluginList(dynamic rawJson) {
    _parsePluginsJson(rawJson);
    _notify();
  }

  void onPluginSlotLoaded(
    int slot,
    String path,
    int rc,
    dynamic rawStatus,
    int stage, {
    String? errorMessage,
  }) {
    _journalPluginLoaded(path);
    if (slot >= 0 && slot < PluginManager.kMaxSlots) {
      _slotBusy[slot] = false; // C3：任务终态，忙态清除
      clearSlotBusyWatchdog(slot);
      _slotBusyAction.remove(slot);
      _bypassPendingTimers.remove(slot)?.cancel();
      _slotBypassPending.remove(slot); // 挂载即出厂旁路语义，在途标记不残留
      if (rc != 1) {
        // D2：扫描列表里已标记不兼容的插件（当前唯一情形：32 位）直接用
        // 引擎的精确原因，不再让用户看"可能位数不符"的猜测文案。
        // 引擎侧 load() 与 Dart loadPlugin() 都不放行，这里是最后一道兜底。
        PluginMetadata? known;
        for (final p in _plugins) {
          if (p.path == path) {
            known = p;
            break;
          }
        }
        if (errorMessage != null && errorMessage.isNotEmpty) {
          // APO 等中转层已经给出确定原因时优先使用，不能退化为按磁盘
          // 文件猜测的通用加载失败，否则“不支持”永远不会到达用户。
          _lastError = errorMessage;
        } else if (known != null &&
            !known.isCompatible &&
            known.errorMessage.isNotEmpty) {
          _lastError = '${known.name}：${known.errorMessage}';
        } else {
          _lastError = _describeLoadFailure(path);
        }
        _slotStages[slot] = stage;
        _parseStatusJsonForSlot(slot, rawStatus);
      } else {
        _lastError = null;
        // APP1-10：先把新插件 status 落槽，再恢复 A/B——恢复按
        // getSlotPlugin 身份定预设库，先恢复会读到旧/空槽身份，
        // 把旧插件 state 灌入新插件（冷启动空槽则永不恢复）。
        _slotStages[slot] = stage;
        _parseStatusJsonForSlot(slot, rawStatus);
        // P2 边界：挂载成功后自动应用激活 A/B 预设（若有记录）——
        // 模式切换/重挂后插件是出厂态，不恢复会丢调音。
        _restoreAbAfterLoad(slot);
        // 挂载即旁路（P-041，2026-10-28）：引擎 commitInstanceLocked 现在
        // 挂载时恒置旁路（本处旧的 bypass:true 冗余下发已删——它会在会话
        // 回放恢复 bypass=false 的槽之后到达，把用户保存的激活态覆盖成
        // 旁路）。UI 状态直接跟随引擎回读：挂载后 isSlotBypassed==true，
        // 用户手动取消旁路才生效。
      }
      _notify();
    }
  }

  void onPluginSlotUnloaded(int slot, int rc, dynamic rawStatus) {
    if (slot >= 0 && slot < PluginManager.kMaxSlots) {
      _slotBusy[slot] = false; // C3：任务终态，忙态清除
      clearSlotBusyWatchdog(slot);
      _slotBusyAction.remove(slot);
      _bypassPendingTimers.remove(slot)?.cancel();
      _slotBypassPending.remove(slot);
      _parseStatusJsonForSlot(slot, rawStatus);
      _notify();
    }
  }

  /// PLUG-ISO-1：隔离编辑器子进程崩溃后的登记（模式取插件名，
  /// 无名时退路径 stem，与 _autoRegisterFromCrashJournal 同口径）。
  void _registerEditorCrash(PluginHostStatus status) {
    final meta = status.plugin;
    String? pattern;
    if (meta != null && meta.name.trim().isNotEmpty) {
      pattern = meta.name.trim();
    } else if (meta != null && meta.path.trim().isNotEmpty) {
      final stem = meta.path.trim().split(RegExp(r'[\\/]')).last;
      final dot = stem.lastIndexOf('.');
      pattern = dot > 0 ? stem.substring(0, dot) : stem;
    }
    if (pattern == null || pattern.isEmpty) return;
    final lp = pattern.toLowerCase();
    var changed = false;
    if (!_openQuarantine.any((e) => e.toLowerCase() == lp)) {
      _openQuarantine.add(lp);
      changed = true;
    }
    if (!_closeQuarantine.any((e) => e.toLowerCase() == lp)) {
      _closeQuarantine.add(lp);
      changed = true;
    }
    if (changed) {
      _saveQuarantineLists(close: _closeQuarantine, open: _openQuarantine);
      _sendQuarantineToEngine();
    }
    _lastNotice =
        '插件「${meta?.name ?? pattern}」的隔离编辑器进程已崩溃'
        '（音频不受影响），已登记隔离名单。';
  }

  void onPluginSlotBypass(int slot, bool bypass, dynamic rawStatus) {
    if (slot >= 0 && slot < PluginManager.kMaxSlots) {
      _parseStatusJsonForSlot(slot, rawStatus);
      _notify();
    }
  }

  void onPluginSlotStatus(int slot, dynamic rawStatus, int stage) {
    if (slot >= 0 && slot < PluginManager.kMaxSlots) {
      _slotStages[slot] = stage;
      _parseStatusJsonForSlot(slot, rawStatus);
      _notify();
    }
  }

  /// APO telemetry 槽状态合并（Part I Q2/Q3，D5）：sysapo 下
  /// 槽状态以 APO 侧为真相——处理类字段（hasActive/bypassed/
  /// fault/latency/rms/processCalls）取 telemetry，插件元数据
  /// 与总线类字段保留影子状态的（telemetry 不携带）。返回本
  /// 次新出现的故障边沿（false→true）供状态层发一次性通知。
  List<({int slot, String category})> onApoPluginStatuses(
      List<dynamic> rawSlots) {
    final edges = <({int slot, String category})>[];
    for (final raw in rawSlots) {
      if (raw is! Map) continue;
      final slot = (raw['slot'] as num?)?.toInt() ?? -1;
      if (slot < 0 || slot >= PluginManager.kMaxSlots) continue;
      final prev = _slotStatuses[slot];
      final fault = raw['fault'] as bool? ?? false;
      if (fault && !prev.fault) {
        edges.add((
          slot: slot,
          category: raw['faultCategory'] as String? ?? 'load_failed',
        ));
      }
      _slotStatuses[slot] = PluginHostStatus(
        hasActive: raw['hasActive'] as bool? ?? false,
        bypassed: raw['bypassed'] as bool? ?? false,
        latency: (raw['latency'] as num?)?.toInt() ?? 0,
        processCalls: (raw['processCalls'] as num?)?.toInt() ?? 0,
        inRms: (raw['inRms'] as num?)?.toDouble() ?? 0,
        outRms: (raw['outRms'] as num?)?.toDouble() ?? 0,
        maxDiff: prev.maxDiff,
        lastFrames: prev.lastFrames,
        plugin: prev.plugin,
        remoteMode: prev.remoteMode,
        remoteFailed: prev.remoteFailed,
        fault: fault,
        faultStage: raw['faultStage'] as String? ?? 'none',
        faultCategory: raw['faultCategory'] as String? ?? 'none',
        transportLatency: prev.transportLatency,
        inputOverflows: prev.inputOverflows,
        outputOverflows: prev.outputOverflows,
        channels: prev.channels,
        mainInChannels: prev.mainInChannels,
        mainOutChannels: prev.mainOutChannels,
      );
    }
    if (rawSlots.isNotEmpty) _notify();
    return edges;
  }

  /// 处理引擎对插入阶段的回执。
  /// 引擎契约：rc=1 成功，rc=0 拒绝；拒绝时回滚到下发前的值，
  /// 避免「引擎拒绝但 UI 显示成功」。
  void onPluginSlotInsertStage(int slot, int stage, int rc) {
    if (slot < 0 || slot >= PluginManager.kMaxSlots) return;
    if (rc != 1) {
      _slotStages[slot] = _pendingStages.remove(slot) ?? _slotStages[slot];
    } else {
      _pendingStages.remove(slot);
      _slotStages[slot] = stage;
    }
    _notify();
  }

  /// Ch 回执（A4：携带下发路由 [group]，按路归位——旧版恒写
  /// [_slotChannels]，VB 下任一路的 Ch 回执都会污染 -1 路记忆）。
  /// rc != 1 时不改记忆（保留 setSlotChannels 的乐观值）。
  void onPluginSlotChannels(int slot, int mask, int rc, {int group = -1}) {
    if (slot < 0 || slot >= PluginManager.kMaxSlots) return;
    final key = '$slot|$group';
    final prev = _pendingChannels.remove(key);
    if (rc == 1) {
      if (group >= 0 && group < 8) {
        _routeChannels[slot][group] = mask;
      } else {
        _slotChannels[slot] = mask;
      }
    } else if (prev != null) {
      // F-7：引擎拒收 → 回滚乐观写入（否则 UI 显示的 Ch 与实际生效不一致）。
      if (group >= 0 && group < 8) {
        _routeChannels[slot][group] = prev;
      } else {
        _slotChannels[slot] = prev;
      }
    }
    _notify();
  }

  // 向后兼容旧单槽事件
  void onPluginLoaded(String path, int rc, dynamic rawStatus) =>
      onPluginSlotLoaded(
        0,
        path,
        rc,
        rawStatus,
        PluginInsertStage.defaultStage,
      );

  void onPluginUnloaded(int rc, dynamic rawStatus) =>
      onPluginSlotUnloaded(0, rc, rawStatus);

  void onPluginBypass(bool bypass, dynamic rawStatus) =>
      onPluginSlotBypass(0, bypass, rawStatus);

  void onPluginStatus(dynamic rawStatus) =>
      onPluginSlotStatus(0, rawStatus, PluginInsertStage.defaultStage);

  void _parsePluginsJson(dynamic raw) {
    try {
      final List list;
      if (raw is String) {
        list = jsonDecode(raw) as List;
      } else if (raw is List) {
        list = raw;
      } else {
        return;
      }

      _pluginListGen++; // RV22-APP-08：扫描结果落地，作废在途 loadCache
      _plugins = list.whereType<Map>().map((m) {
        final meta = PluginMetadata.fromJson(Map<String, dynamic>.from(m));
        // 厂商表覆盖（预设数据查表，引擎不再硬编码厂商名）：命中即覆盖。
        final v = _vendorLookup(meta);
        return v != null && v != meta.vendor ? meta.copyWith(vendor: v) : meta;
      }).toList();
    } catch (e) {
      dbgLog('[PluginManager] Error parsing plugins JSON: $e');
    }
  }

  /// 取走并清空本地故障边沿队列（全面复审 S1，ENG-1）。
  List<({int slot, String category})> takeLocalFaultEdges() {
    if (_localFaultEdges.isEmpty) return const [];
    final out = List<({int slot, String category})>.from(_localFaultEdges);
    _localFaultEdges.clear();
    return out;
  }

  void _parseStatusJsonForSlot(int slot, dynamic raw) {
    try {
      final Map<String, dynamic> map;
      if (raw is String) {
        map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } else if (raw is Map) {
        map = Map<String, dynamic>.from(raw);
      } else {
        return;
      }
      final status = PluginHostStatus.fromJson(map);
      // 全面复审 S1（ENG-1）：本地/桥路径的故障边沿收集——与
      // onApoPluginStatuses 的 APO 边沿同形，供状态层发一次性通知
      // （此前本地状态摄入只覆盖字段，播放中闩锁无人知晓）。
      final prevStatus = _slotStatuses[slot];
      if (status.fault && !prevStatus.fault) {
        _localFaultEdges.add((
          slot: slot,
          category: status.faultCategory,
        ));
      }
      _slotStatuses[slot] = status;
      // PLUG-ISO-1：隔离编辑器子进程崩溃（引擎一次性标志，读后清）。
      // 主实例与音频不受影响；把该插件登记进 open+close 名单，与
      // journal 认领同一套登记，下次继续走隔离并启用特殊卸载。
      if (map['editorCrash'] == true) {
        _registerEditorCrash(status);
      }
      // 引擎回读确认旁路到位 → 解除在途标记（与请求值一致才算到位）。
      // 调用方（onPluginSlotBypass/onPluginSlotStatus 等）随后 notifyListeners。
      final pending = _slotBypassPending[slot];
      if (pending != null && status.bypassed == pending) {
        _bypassPendingTimers.remove(slot)?.cancel();
        _slotBypassPending.remove(slot);
      }
      if (map.containsKey('channels')) {
        _slotChannels[slot] = (map['channels'] as num?)?.toInt() ?? 0xFF;
      }
    } catch (e) {
      dbgLog(
        '[PluginManager] Error parsing status JSON for slot $slot: $e',
      );
    }
  }
}
