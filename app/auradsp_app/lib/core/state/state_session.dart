// part of state.dart —— P4 按区拆分，extension 包装零逻辑改动。
part of '../state.dart';

/// 会话回放 / 预设脏跟踪 / 防抖自动保存 / 主题本地化 / 自定义目录 / 采样率。
///
/// 方法体逐字保留自 AppModel 类体（notifyListeners() 按 P2 约定改调
/// _notifyUi()）。
extension StateSession on AppModel {
  // ---- 插件扫描目录（2026-10-28 改版，P-042） ----
  //
  // 语义：列表即真值——引擎只扫描 enabled 条目；平台预置目录首次播种后
  // 由用户全权管理（清空不再自动加回）；内置目录（随应用分发的插件）
  // 自动创建、恒启用、不可移除。

  /// 内置插件目录（未来自带开源/自研插件）。subDir 顺手完成创建。
  String get bundledPluginDir => ConfigManager.dataSubDir('plugins').path;

  /// 安装内置目录（打包期 builtin_dirs.json 登记；无登记为 null）。
  String? installBuiltinDir(String kind) => builtinDirs[kind];

  /// 用户级内置目录（运行时数据根下按类子目录）。
  String userBuiltinDir(String kind) => ConfigManager.dataSubDir(kind).path;

  /// 内置目录启动检查（资源计划 P2 / Part B3）：用户级四类目录
  /// 访问即创建（dataSubDir 语义）；安装级登记目录缺失时尝试创
  /// 建一次（便携/用户目录安装通常可写，只读安装则失败留痕），
  /// 结果记入 builtinDirStatus，供各 UI 的失效标记消费。创建不
  /// 了不报错——「内置 + 失效」正是设计内的呈现态。
  void ensureBuiltinDirs() {
    builtinDirStatus.clear();
    for (final kind in BuiltinDirs.kinds) {
      final p = userBuiltinDir(kind);
      builtinDirStatus[p] = Directory(p).existsSync();
    }
    for (final kind in BuiltinDirs.kinds) {
      final p = builtinDirs[kind];
      if (p == null) continue;
      var ok = Directory(p).existsSync();
      if (!ok) {
        try {
          Directory(p).createSync(recursive: true);
          ok = Directory(p).existsSync();
        } catch (e, st) {
          swallow(e, st);
        }
      }
      builtinDirStatus[p] = ok;
      dbgLog('builtin dir [$kind] install: $p -> ${ok ? "ok" : "INVALID"}');
    }
  }

  /// 启动时调用一次：保证内置条目存在（保留其勾选态）+ 平台目录首次播种
  /// + 同步扫描集。内置目录只禁止删除，是否参与扫描由用户勾选决定。
  void ensurePluginScanDirs() {
    final dirs = config.pluginScanDirs;

    // 两级内置归一（资源计划 P2）：安装内置（登记的
    // resources/plugins，随包插件）+ 用户内置（数据根 plugins，
    // 2026-10-28 既有口径）。builtin 条目只允许这两条路径，其
    // 余 builtin 标记一律清除（防配置篡改/旧残留）；缺失则补入
    // 头部（安装内置在前），enabled 尊重用户勾选（只禁止删除，
    // 不禁止取消勾选，否则「全选/清除」无法表达真实语义）。
    final canonical = <String>[];
    final installBuiltin = builtinDirs['plugins'];
    if (installBuiltin != null) canonical.add(installBuiltin);
    canonical.add(bundledPluginDir);
    dirs.removeWhere((e) => e.builtin && !canonical.contains(e.path));
    for (var i = canonical.length - 1; i >= 0; i--) {
      final path = canonical[i];
      final idx = dirs.indexWhere((e) => e.path == path);
      if (idx >= 0) {
        dirs[idx] = dirs[idx].copyWith(builtin: true);
      } else {
        dirs.insert(
          0,
          PluginScanDirEntry(path: path, enabled: true, builtin: true),
        );
      }
    }

    // 平台预置目录：仅首次播种（目录必须真实存在，见 platform/plugins）。
    if (!config.pluginScanDirsSeeded) {
      final known = dirs
          .map((e) => PlatformProfile.pathKey(e.path))
          .toSet();
      for (final p in pluginDirs.discover()) {
        final key = PlatformProfile.pathKey(p);
        if (known.add(key)) {
          dirs.add(PluginScanDirEntry(path: p));
        }
      }
      config.pluginScanDirsSeeded = true;
    }

    ConfigManager.save(config);
    _syncPluginScanDirs();
  }

  void _syncPluginScanDirs() {
    // RV22-APP-08：已知根（含未启用）先同步，缓存隐藏保留分类用。
    pluginManager.setKnownScanDirs(
      config.pluginScanDirs.map((e) => e.path).toList(growable: false),
    );
    pluginManager.setScanDirs(
      config.pluginScanDirs
          .where((e) => e.enabled)
          .map((e) => e.path)
          .toList(growable: false),
    );
  }

  void addPluginScanDir(String dir) {
    final path = dir.trim();
    if (path.isEmpty) return;
    final exists = config.pluginScanDirs.any(
      (e) => PlatformProfile.pathKey(e.path) == PlatformProfile.pathKey(path),
    );
    if (exists) return;
    config.pluginScanDirs.add(PluginScanDirEntry(path: path));
    ConfigManager.save(config);
    _syncPluginScanDirs();
    _notifyUi();
  }

  /// 移除条目；内置目录拒绝移除（返回 false，UI 侧按钮本身也禁用）。
  bool removePluginScanDir(String dir) {
    final i = config.pluginScanDirs.indexWhere((e) => e.path == dir);
    if (i < 0) return false;
    if (config.pluginScanDirs[i].builtin) return false;
    config.pluginScanDirs.removeAt(i);
    ConfigManager.save(config);
    _syncPluginScanDirs();
    _notifyUi();
    return true;
  }

  /// 勾选/取消单个目录（内置目录同样可取消勾选——只禁止删除）。
  void setPluginScanDirEnabled(String dir, bool enabled) {
    final i = config.pluginScanDirs.indexWhere((e) => e.path == dir);
    if (i < 0) return;
    final e = config.pluginScanDirs[i];
    if (e.enabled == enabled) return;
    config.pluginScanDirs[i] = e.copyWith(enabled: enabled);
    ConfigManager.save(config);
    _syncPluginScanDirs();
    _notifyUi();
  }

  /// 全选 / 清除（清除 = 全部取消勾选，含内置目录——与全选严格对称）。
  void setAllPluginScanDirsEnabled(bool enabled) {
    var changed = false;
    for (var i = 0; i < config.pluginScanDirs.length; i++) {
      final e = config.pluginScanDirs[i];
      if (e.enabled != enabled) {
        config.pluginScanDirs[i] = e.copyWith(enabled: enabled);
        changed = true;
      }
    }
    if (!changed) return;
    ConfigManager.save(config);
    _syncPluginScanDirs();
    _notifyUi();
  }

  // ---- 自定义脚本目录 ----

  void addCustomScriptDir(String dir) {
    final path = dir.trim();
    if (path.isNotEmpty && !config.customScriptDirs.contains(path)) {
      config.customScriptDirs.add(path);
      ConfigManager.save(config);
      _notifyUi();
    }
  }

  void removeCustomScriptDir(String dir) {
    if (config.customScriptDirs.remove(dir)) {
      ConfigManager.save(config);
      _notifyUi();
    }
  }

  // ---- 防抖自动保存 / 回读对账 / 脏标记 ----

  /// [userEdit] 为 false 表示回放补存/引擎回执等非用户编辑触发的
  /// autosave：RV22-APP-01 起它不得解除 quarantine hold（原件保护
  /// 只认显式用户编辑），hold 期间也不排防抖落盘。
  void scheduleAutoSave({bool userEdit = true}) {
    // APP1-46：预设 apply 期间 setter 的 autosave 请求全部抑制，
    // 由 loadPreset 在确认完整应用后再排一次；部分应用不落盘。
    if (_isApplyingPreset) return;
    // RV18-APP-04：回放窗口内的真实编辑 autosave 不得被吞——记账，
    // 回放结束补存。回放自身的 setter 调用也会记账，补存一次无害
    // （快照即当前真相）。回放期一律不解除 quarantine hold：补存
    // 时按非用户编辑口径复核（见 replaySessionToEngine finally）。
    if (_isReplayingSession) {
      _autoSavePendingAfterReplay = true;
      return;
    }
    if (userEdit) {
      // 清除会话/恢复默认之后的第一次真实编辑恢复持久化；在此之前
      // 退出保存被抑制，保证「下次启动使用默认设置」。quarantine
      // hold 同样只在此解除。
      _sessionSaveSuppressed = false;
      _sessionQuarantineHold = false;
    } else if (_sessionQuarantineHold) {
      return;
    }
    if (_testing) return;
    _lastEditAt = DateTime.now().millisecondsSinceEpoch;
    _debounceSaveTimer?.cancel();
    _debounceSaveTimer = Timer(
      Duration(milliseconds: config.autoSaveDebounceMs),
      () {
        saveSessionNow();
        // 决策 #4：参数风暴平息后防抖回读引擎，全量 getParams 对账。
        // 与 setParam 同端口 FIFO —— 读到的必含此前全部改动，无同端竞态。
        scheduleReadback();
      },
    );
  }

  /// 会话落盘统一入口：失败不再静默（磁盘满/只读时调试流可见）。
  bool saveSessionNow() {
    // RV22-APP-01：quarantine hold 期间直写同样被拒——persistRouting
    // 等内部路径不得绕过 autosave 的 hold 检查覆盖原件。
    if (_sessionQuarantineHold) return false;
    // RV18-APP-23：关闭自动恢复时 setAutoRestoreSession 已清除会话
    // 文件；autosave/dispose 不得再把会话写回使清除形同虚设。统一
    // 在落盘入口门控（重新开启时 saveSessionNow 立即补存当前状态）。
    // 脏标记重算原搭在 SessionMemory.save 上，门控后仍须执行。
    if (!config.autoRestoreSession) {
      evaluatePresetDirty();
      return false;
    }
    final ok = SessionMemory.save(this);
    if (!ok && !_testing) {
      dbgLog('[session] save failed: $SessionMemory.sessionPath');
    }
    return ok;
  }

  /// 清除会话记忆（UI 入口）：取消防抖写盘并抑制退出保存，直到用户
  /// 下一次真实编辑。仅清静态记忆文件不够——dispose 会把当前状态写回。
  void clearSessionMemory() {
    _debounceSaveTimer?.cancel();
    _debounceSaveTimer = null;
    _sessionSaveSuppressed = true;
    // 用户显式清除会话：原件已删，quarantine hold 无对象，解除。
    _sessionQuarantineHold = false;
    SessionMemory.clear();
    _notifyUi();
  }

  /// 测试探针：清除/恢复默认后的退出保存抑制状态。
  bool get sessionSaveSuppressedForTesting => _sessionSaveSuppressed;

  /// 测试探针：RV22-APP-01 quarantine hold 状态与注入。
  bool get sessionQuarantineHoldForTesting => _sessionQuarantineHold;

  @visibleForTesting
  void debugSetSessionQuarantineHold(bool hold) {
    _sessionQuarantineHold = hold;
  }

  /// 模式/管线类变更的统一落盘（第五轮 S1）：config + 会话快照同刷。
  ///
  /// 教训（真机第五轮项 4/6）：启动恢复以 session 快照为权威并覆盖
  /// config，而模式类 setter 此前只写 config、session 只随参数编辑
  /// 刷新——纯切模式/输入/设备/附加目标的会话，重启后被旧快照回退
  /// （输入变回 WASAPI、APO 目标变空），尽管 config 里存的是对的。
  /// 凡改 config 路由字段的 setter 一律经此落盘，禁止裸调
  /// ConfigManager.save（config_and_presets 源码契约测试钉住）。
  void persistRoutingChange({bool userEdit = true}) {
    ConfigManager.save(config);
    scheduleAutoSave(userEdit: userEdit);
  }

  /// 防抖回读（决策 #4）：拉一次引擎全量 getParams，'params' 事件归来后
  /// 由分支顶部守卫决定采用或丢弃。快速频繁改动时每个 settle 窗口
  /// （autoSaveDebounceMs）只花一次往返，不在 setter 热路径上。
  void scheduleReadback() {
    if (_testing || _isReplayingSession) return;
    // Root 经典模式（2026-12-04 真机实报「打开效果器/脚本约 0.5s 后自动
    // 关闭」）：参数全部改投效果 HAL 进程的引擎，本地 isolate 引擎从未
    // 收到这些参数——照常 getParams 会拿回一份缺省快照，'params' 采纳
    // 把 UI 开关/脚本全部冲刷回关闭。attach 期间模型即真相源，不做本地
    // 引擎回读；detach 后自然恢复。
    if (rootEffectAttached) return;
    /* 复核（2026-12-17）：端口为空（isolate 重启窗口/未就绪）时不得先置
     * pending 再发——那会留下一次没有对应请求的「过期回读」标志，把下一次
     * 连接期全量快照误判为过期而整份丢弃。 */
    final port = _toIso;
    if (port == null) return;
    final requestId = ++_readbackRequestId;
    _readbackPending = true;
    _readbackRequestedAt = DateTime.now().millisecondsSinceEpoch;
    port.send({'cmd': 'getParams', 'rid': requestId});
  }

  /// 测试 seam：构造回读租约状态，验证 rid/过期守卫。
  @visibleForTesting
  void debugSetReadbackLease({
    required bool pending,
    required int requestedAt,
    required int requestId,
  }) {
    _readbackPending = pending;
    _readbackRequestedAt = requestedAt;
    _readbackRequestId = requestId;
  }

  /// 重算「偏离已应用预设」脏标记并按需通知 UI（2026-10-16 决策 #3）。
  /// 生产路径：防抖自动保存回调（SessionMemory.save 内部）统一触发——
  /// 用户快速频繁改动时，每 500ms 只花一次 snapshot 指纹的开销；
  /// 测试（_testing）可直呼。
  bool evaluatePresetDirty() {
    final fp = PresetLibrary.fingerprintOf(this);
    final dirty = presetPartiallyApplied ||
        (appliedPresetFingerprint != null && fp != appliedPresetFingerprint);
    if (dirty != presetDirty) {
      presetDirty = dirty;
      _notifyUi();
    }
    return dirty;
  }

  // ---- 会话回放 ----

  Future<void> replaySessionToEngine() async {
    // RV18-APP-04：代际认领。并发回放时只有最新一代在 await 后
    // 继续下发并负责收尾；旧一代直接退出，不复活旧 profile、
    // 不清新一代的回放标志。
    final gen = ++_replayGeneration;
    _isReplayingSession = true;
    try {
      // 非 setParam 命令与一次性资源：新 isolate/新 HAL 实例都必须重放。
      send({'cmd': 'source51', 'value': source51Mode});

      // 0. 输入级（总增益与声道平衡）
      setFloat(ParamId.inputGain, inputGain);
      setFloat(ParamId.inputBalance(1), inputBalanceL);
      setFloat(ParamId.inputBalance(2), inputBalanceR);
      // F-06：3..8 声道平衡随会话回放（此前只发 1/2，引擎重建即回 1.0）。
      for (var c = 3; c <= 8; c++) {
        setFloat(
            ParamId.inputBalance(c), mirrorFloat(ParamId.inputBalance(c), 1.0));
      }

      // [P-031] 声道模式必须随会话回放下发：它不在任何 ParamSection 里
      // （不预设持久化），此前恢复后 UI 分段控件显示"离散逐声道"，引擎却
      // 停在默认的矩阵模式——多声道策略在重启后静默降级。
      setInt('channels.mode', channelsMode);
      setInt('channels.upmix_fill', channelsUpmixFill);
      setInt('channels.countMode', channelsCountMode);
      // 手动声道数必须随会话回放（layout 恒为 0，不再参与条件）。
      if (channelsCountMode == 1) {
        setInt('channels.count', channelsCount);
      }
      // 布局恒为 0；仍在 count/mode 之后下发一次，覆盖引擎侧残留的旧布局。
      setInt(ParamId.channelsLayout, 0);

      // 1. 下发全量基础开关与数值
      setInt('bass.enable', bassOn ? 1 : 0);
      setFloat('bass.gain', bassGain);
      // [PATCHED-AuraDSP P-032] ViPER 模式（谐波配方宏）必须一并下发：
      // 它在会话快照里被保存，但本方法是手写清单（不遍历 spec）→ 此前
      // 恢复后引擎侧仍是 0，回读把 UI 的模式覆盖成"自然低音"。
      // 用 setInt 而非 setBassMode：引擎 hook 会先应用模式配方，本方法
      // 随后恢复显式 harmonics/harmonicblend，保存的显式值最终获胜。
      setInt('bass.mode', bassMode);
      // 声场走唯一 canonical 写入路径（含 stereo.enable；手写清单此前漏它，
      // 引擎默认 enable=0，重启后扩展开关静默失效并被回读反写）。
      _pushStereoChain();
      // APP1-07：bandUsed 关闭态也要显式下发；只在 true 时发会让
      // 引擎停在默认/旧值，与 UI 镜像分叉。
      setInt('stereo.bandUsed', stereoBandUsed ? 1 : 0);
      setInt('tube.enable', tubeOn ? 1 : 0);
      setFloat('tube.gain', tubeGain);
      // P-011：电子管音色/混合/补偿
      setInt(ParamId.tubeStyle, tubeStyle);
      setFloat(ParamId.tubeMix, tubeMix);
      setFloat(ParamId.tubeCompensation, tubeCompensation);
      setInt(ParamId.tubeOversample, tubeOversample ? 1 : 0);
      setInt('crossfeed.enable', xfeedOn ? 1 : 0);
      setInt(ParamId.xfeedMode, xfeedMode);
      setFloat(ParamId.xfeedFcut, xfeedFcut);
      setFloat(ParamId.xfeedFeed, xfeedFeed);
      setInt('shelf.enable', shelfOn ? 1 : 0);
      setFloat('shelf.freq', shelfFreq);
      setFloat('shelf.gain', shelfGain);
      setInt(ParamId.bassmonoEnable, bassmonoOn ? 1 : 0);
      setFloat(ParamId.bassmonoFreq, bassmonoFreq);
      setInt(ParamId.bassmonoPairs, bassmonoPairs);
      setInt(ParamId.bassmonoMerge, bassmonoMerge);
      setInt(ParamId.haasEnable, haasOn ? 1 : 0);
      setFloat(ParamId.haasDelay, haasDelayMs);
      setFloat(ParamId.haasMix, haasMix);
      setInt(ParamId.haasSide, haasSide);
      setInt(ParamId.spatialEnable, spatialOn ? 1 : 0);
      // spatial.style 必须先于 room/width/center 下发：预设档的规范值由
      // 引擎 style hook 写入；再发三个参数会触发 custom hook 把 style 改成 3。
      // 旧会话曾把自定义态存成 0..2（UI 回读钳制所致）——若值与预设规范
      // 不符，按自定义（3）迁移，避免启动时被预设值覆盖。
      final spatialCustom = spatialStyle == 3 ||
          !_spatialMatchesPreset(
              spatialStyle, spatialRoom, spatialWidth, spatialCenter);
      if (spatialCustom && spatialStyle != 3) {
        spatialStyle = 3;
      }
      setInt(ParamId.spatialStyle, spatialStyle);
      if (spatialCustom) {
        setFloat(ParamId.spatialRoom, spatialRoom);
        setFloat(ParamId.spatialWidth, spatialWidth);
        setFloat(ParamId.spatialCenter, spatialCenter);
      }
      setFloat(ParamId.spatialOutGain, spatialOutGain);
      setInt(ParamId.spatialAutoGain, spatialAutoGain ? 1 : 0);
      setFloat(ParamId.spatialMix, spatialMix);
      setFloat(ParamId.spatialElevation, spatialElevation);
      setInt(ParamId.spatialBinaural, spatialBinaural ? 1 : 0);
      setInt(ParamId.spatialOutput, spatialOutput);
      setFloat(ParamId.spatialDistance, spatialDistance);
      setFloat(ParamId.spatialLateSend, spatialLateSend);
      setFloat(ParamId.spatialMotionSpeed, spatialMotionSpeed);
      setInt(ParamId.spatialMotion, spatialMotion);
      // HRIR profile 是引擎实例资源：isolate 重启/新 HAL 实例必须重新上传，
      // 不能依赖构造期一次性闸门。
      await restoreSavedHrtfProfile(force: true);
      if (gen != _replayGeneration) return;
      setInt(ParamId.spatialHrtf, spatialHrtf ? 1 : 0);
      setFloat(ParamId.spatialHeadAzim, spatialHeadAzim);
      setFloat(ParamId.spatialHeadPitch, spatialHeadPitch);
      setFloat(ParamId.spatialHeadRoll, spatialHeadRoll);
      setInt(ParamId.spatialHeadTrack, spatialHeadTrack ? 1 : 0);
      _syncHeadTracker();
      setInt(ParamId.exciterEnable, exciterOn ? 1 : 0);
      setFloat(ParamId.exciterAmount, exciterAmount);
      setFloat(ParamId.exciterHifreq, exciterHifreq);
      setFloat(ParamId.exciterEven, exciterEven); // APP1-07
      setInt(ParamId.exciterOversample, exciterOversample ? 1 : 0);
      // P-010：每效果输出增益门 + 自动补偿
      setFloat(ParamId.bassOutGain, bassOutputGain);
      setInt(ParamId.bassAutoGain, bassAutoGain ? 1 : 0);
      setFloat(ParamId.eqOutGain, eqOutputGain);
      setInt(ParamId.eqAutoGain, eqAutoGain ? 1 : 0);
      setFloat(ParamId.tubeOutGain, tubeOutputGain);
      setInt(ParamId.tubeAutoGain, tubeAutoGain ? 1 : 0);
      setFloat(ParamId.compOutGain, compOutputGain);
      setInt(ParamId.compAutoGain, compAutoGain ? 1 : 0);
      setInt(ParamId.compMode, compMode);
      setFloat(ParamId.reverbOutGain, reverbOutputGain);
      setInt(ParamId.reverbAutoGain, reverbAutoGain ? 1 : 0);
      // 噪声门 + Deesser
      setInt(ParamId.gateEnable, gateOn ? 1 : 0);
      setFloat(ParamId.gateThreshold, gateThreshold);
      setFloat(ParamId.gateAttack, gateAttackMs);
      setFloat(ParamId.gateRelease, gateReleaseMs);
      setFloat(ParamId.gateHysteresis, gateHysteresis);
      setFloat(ParamId.gateRange, gateRange);
      setFloat(ParamId.gateHoldMs, gateHoldMs);
      setInt(ParamId.gateAutoGain, gateAutoGain ? 1 : 0);
      setInt(ParamId.deesserEnable, deesserOn ? 1 : 0);
      setFloat(ParamId.deesserFreq, deesserFreq);
      setFloat(ParamId.deesserAmount, deesserAmount);
      setFloat(ParamId.deesserThreshold, deesserThreshold);
      setInt(ParamId.deesserChannels,
          mirrorInt(ParamId.deesserChannels, 0xFF));
      // 全参数动态EQ
      setInt(ParamId.dyneqEnable, dyneqOn ? 1 : 0);
      setFloat(ParamId.dyneqAttack, dyneqAttackMs);
      setFloat(ParamId.dyneqRelease, dyneqReleaseMs);
      setFloat(ParamId.dyneqB1Attack, dyneqB1Attack);
      setFloat(ParamId.dyneqB1Release, dyneqB1Release);
      setFloat(ParamId.dyneqB2Attack, dyneqB2Attack);
      setFloat(ParamId.dyneqB2Release, dyneqB2Release);
      setFloat(ParamId.dyneqB3Attack, dyneqB3Attack);
      setFloat(ParamId.dyneqB3Release, dyneqB3Release);
      setInt(ParamId.dyneqLowEnable, dyneqLowOn ? 1 : 0);
      setFloat(ParamId.dyneqLowFreq, dyneqLowFreq);
      setFloat(ParamId.dyneqLowQ, dyneqLowQ);
      setFloat(ParamId.dyneqLowGain, dyneqLowGain);
      setFloat(ParamId.dyneqLowRange, dyneqLowRange);
      setFloat(ParamId.dyneqLowThreshold, dyneqLowThreshold);
      setInt(ParamId.dyneqMidEnable, dyneqMidOn ? 1 : 0);
      setFloat(ParamId.dyneqMidFreq, dyneqMidFreq);
      setFloat(ParamId.dyneqMidQ, dyneqMidQ);
      setFloat(ParamId.dyneqMidGain, dyneqMidGain);
      setFloat(ParamId.dyneqMidRange, dyneqMidRange);
      setFloat(ParamId.dyneqMidThreshold, dyneqMidThreshold);
      setInt(ParamId.dyneqHighEnable, dyneqHighOn ? 1 : 0);
      setFloat(ParamId.dyneqHighFreq, dyneqHighFreq);
      setFloat(ParamId.dyneqHighQ, dyneqHighQ);
      setFloat(ParamId.dyneqHighGain, dyneqHighGain);
      setFloat(ParamId.dyneqHighRange, dyneqHighRange);
      setFloat(ParamId.dyneqHighThreshold, dyneqHighThreshold);
      setInt(ParamId.loudnessEnable, loudnessOn ? 1 : 0);
      setFloat(ParamId.loudnessAmount, loudnessAmount);
      setFloat(ParamId.bassHarmonics, bassHarmonics);
      setFloat(ParamId.bassHarmonicBlend, bassHarmonicBlend);
      setFloat(ParamId.bassSubFreq, bassSubFloor);
      setFloat(ParamId.bassCutoffF, bassCutoff);
      setInt(ParamId.filterEnable, filterOn ? 1 : 0);
      setInt(ParamId.filterType, filterType);
      setFloat(ParamId.filterFreq, filterFreq);
      setFloat(ParamId.filterQ, filterQ);
      setFloat(ParamId.arbmagOutGain, arbmagOutputGain);
      setInt(ParamId.arbmagAutoGain, arbmagAutoGain ? 1 : 0);
      setInt('limiter.enable', limiterOn ? 1 : 0);
      setFloat(ParamId.limiterRelease, limiterReleaseMs);
      setFloat(ParamId.limiterThreshold, limiterThreshold);
      setInt(ParamId.limiterLink, limiterLink ? 1 : 0);
      setInt(ParamId.limiterLookahead, limiterLookahead ? 1 : 0);
      setFloat('post.gain', postGain);
      for (var c = 0; c < 8; c++) {
        setFloat(ParamId.postGainCh(c), mirrorFloat(ParamId.postGainCh(c), 0.0));
      }

      // 动态压限器
      setFloat(ParamId.compThreshold, compThreshold);
      setFloat(ParamId.compRatio, compRatio);
      setFloat(ParamId.compKnee, compKnee);
      setFloat(ParamId.compMix, compMix);
      setFloat(ParamId.compAttack, compAttack);
      setFloat(ParamId.compRelease, compRelease);
      setFloat(ParamId.compScHpf, compScHpf);
      setInt('comp.mb_enable', compMultiband ? 1 : 0);
      for (var b = 0; b < 7; b++) {
        setFloat('comp.band${b + 1}.threshold', compBandThresholds[b]);
        setFloat('comp.band${b + 1}.ratio', compBandRatios[b]);
        setFloat('comp.band${b + 1}.knee', compBandKnees[b]);
        setFloat('comp.band${b + 1}.attack', compBandAttacks[b]);
        setFloat('comp.band${b + 1}.release', compBandReleases[b]);
        setInt('comp.band${b + 1}.enable', compBandEnables[b] ? 1 : 0);
        setInt('comp.band${b + 1}.solo', compBandSolos[b] ? 1 : 0);
        setInt('comp.band${b + 1}.mute', compBandMutes[b] ? 1 : 0);
      }
      setInt(ParamId.compGranularity, compGranularity);
      setInt(ParamId.compTfresolution, compTfresolution);
      for (var i = 0; i < 7; i++) {
        setFloat('comp.freq${i + 1}', compFreqs[i]);
        setFloat('comp.gain${i + 1}', compGains[i]);
      }
      setInt(ParamId.compEnable, compOn ? 1 : 0);

      // 2. 混响（WP1：reverb.preset 是唯一开关；freeverb.* 只是自定义参数）
      setFloat('freeverb.decay', fvDecay);
      setFloat('freeverb.damp', fvDamp);
      setFloat('freeverb.wet', fvWet);
      setFloat('freeverb.dry', fvDry);
      setFloat('freeverb.roomsize', fvRoomSize);
      setFloat('freeverb.width', fvWidth);
      setFloat(ParamId.reverbPredelay, reverbPredelay);
      setInt(ParamId.reverbLfe, reverbLfe ? 1 : 0);
      setReverbPreset(reverbPreset);

      // 3. EQ 状态与曲线
      setInt('eq.enable', eqOn ? 1 : 0);
      _pushEqCurve();

      // 4. 外部文件自校验重载
      final convReady = convIrPath != null &&
          convIrPath!.isNotEmpty &&
          File(convIrPath!).existsSync();
      if (convReady) {
        loadConvolverIr(convIrPath!);
      }
      // APP1-07：资源缺失/关闭态显式下发 0，避免引擎停在默认或旧值。
      setInt(ParamId.convEnable, convReady && convEnabled ? 1 : 0);
      // 干湿比有独立引擎参数，重启后必须重推，否则界面显示的混合比
      // 与引擎默认值不一致（“记忆与滑块打架”的成因之一）。
      setFloat('convolver.mix', convMix);
      final ddcReady = ddcPath != null &&
          ddcPath!.isNotEmpty &&
          File(ddcPath!).existsSync();
      if (ddcReady) {
        loadVdc(ddcPath!);
      }
      setInt(ParamId.ddcEnable, ddcReady && ddcOn ? 1 : 0);
      if (lpCode != null && lpCode!.isNotEmpty) {
        setLiveprogCode(lpCode!);
        if (lpEnabled) setInt(ParamId.lpEnable, 1);
        // 脚本滑块 1..8 有独立引擎参数，重启后必须重推，
        // 否则界面显示的滑块值与引擎归零值不一致（同上）。
        for (var i = 0; i < 8 && i < lpParams.length; i++) {
          setFloat('liveprog.param${i + 1}', lpParams[i]);
        }
      }
      // APP1-07：多声道 LiveProg 与立体声同构回放（旧清单全仓零命中）。
      if (lpMcCode != null && lpMcCode!.isNotEmpty) {
        setLiveprogMcCode(lpMcCode!);
        if (lpMcEnabled) setInt(ParamId.lpMcEnable, 1);
        for (var i = 0; i < 8 && i < lpMcParams.length; i++) {
          setFloat('liveprogmc.param${i + 1}', lpMcParams[i]);
        }
      }
      if (arbmagString.isNotEmpty) {
        setArbmagString(arbmagString);
      }
      setInt(ParamId.arbmagEnable,
          arbmagString.isNotEmpty && arbmagOn ? 1 : 0);
      if (graphOrder != null && graphOrder!.isNotEmpty) {
        setGraphOrder(graphOrder!);
      }

      // 每效果通道掩码：此前手写清单全漏，重启后引擎回 0xFF「全通道」，
      // UI 仍显示用户掩码（无声分叉）。按注册表全量补发，避免再手写漏项。
      for (final spec in ParamRegistry.byId.values) {
        if (!spec.id.endsWith('.channels')) continue;
        if (spec.isSessionOnly) continue;
        final value = spec.read(this);
        if (value is int) setInt(spec.id, value);
      }

      if (savedPluginPdc) {
        send({'cmd': 'pluginSetPdc', 'pdc': true});
      }

      if (savedPluginSlots.isNotEmpty) {
        for (final item in savedPluginSlots) {
          // APP1-08：目录型 bundle（VST3）同样恢复，存在性走 pluginPathExists。
          if (item.path.isNotEmpty && pluginPathExists(item.path)) {
            // RV22-APP-13：信任判定后、加载前重新解析并比较文件 ID，
            // 防止检查通过后 symlink 被换目标（TOCTOU）。
            final trusted = await pluginManager.resolveTrustedPluginSource(
              item.path,
            );
            if (trusted == null ||
                !pluginManager.verifyTrustedPluginSource(item.path, trusted)) {
              continue;
            }
            if (pluginManager.isLoadCrashKnownSlot(item.path, item.id)) {
              dbgLog('[StateSession] 跳过曾导致挂载崩溃的插件恢复: ${item.path}');
              continue;
            }
            send({
              'cmd': 'pluginSlotLoad',
              'slot': item.slot,
              'path': trusted.resolvedPath,
              'id': item.id,
              'trusted': pluginManager.trustedSourcePayload(trusted),
            });
            if (item.channels != 0xFF) {
              send({
                'cmd': 'pluginSlotSetChannels',
                'slot': item.slot,
                'mask': item.channels,
              });
            }
            // F-6（2026-10-23）：VB 各路 Ch 记忆随会话恢复。旧会话无此字段
            // （null）→ 保持原行为（回落 0xFF）。先播种 manager 记忆（UI
            // 立即可见），再对非默认路下发引擎。
            final rcMasks = item.routeChannels;
            if (rcMasks != null) {
              pluginManager.seedRouteChannels(item.slot, rcMasks);
              for (var g = 0; g < 8 && g < rcMasks.length; g++) {
                if (rcMasks[g] != 0xFF) {
                  send({
                    'cmd': 'pluginSlotSetChannels',
                    'slot': item.slot,
                    'mask': rcMasks[g],
                    'group': g,
                  });
                }
              }
            }
            if (item.stage != PluginInsertStage.defaultStage) {
              send({
                'cmd': 'pluginSlotSetInsertStage',
                'slot': item.slot,
                'stage': item.stage,
              });
            }
            // P-041（2026-10-28）：引擎挂载即旁路，回放必须**恒发**保存的
            // 旁路值——旧实现只发 true，保存为激活的槽挂载后被引擎挂载旁路
            // 卡死（无人下发 false）。
            send({
              'cmd': 'pluginSlotSetBypass',
              'slot': item.slot,
              'bypass': item.bypass,
            });
          }
        }
      } else if (savedPluginPath != null &&
          savedPluginPath!.isNotEmpty &&
          pluginPathExists(savedPluginPath!)) {
        // RV22-APP-13：同 savedPluginSlots，加载前重新解析并比较文件 ID。
        final trusted = await pluginManager.resolveTrustedPluginSource(
          savedPluginPath!,
        );
        if (trusted != null &&
            pluginManager.verifyTrustedPluginSource(savedPluginPath!, trusted)) {
          send({
            'cmd': 'pluginSlotLoad',
            'slot': 0,
            'path': trusted.resolvedPath,
            'id': savedPluginId,
            'trusted': pluginManager.trustedSourcePayload(trusted),
          });
          // P-041：恒发保存的旁路值（挂载即旁路，激活槽必须显式解旁路）。
          send({'cmd': 'pluginSlotSetBypass', 'slot': 0, 'bypass': savedPluginBypass});
        }
      }
    } finally {
      if (gen == _replayGeneration) {
        _isReplayingSession = false;
        _toIso?.send({'cmd': 'getParams'});
        if (_autoSavePendingAfterReplay) {
          _autoSavePendingAfterReplay = false;
          // RV22-APP-01：回放补存不是用户编辑，不得解除 quarantine
          // hold——否则启动回放一个防抖窗口就覆盖隔离失败的原件。
          scheduleAutoSave(userEdit: false);
        }
      }
    }
  }

  // ---- 用户预设 / 主题 / 本地化 / 采样率 ----

  /// 返回实际落盘名（与出厂同名时会自动加 `(2)`/`(3)`）；失败返回 null。
  String? saveAsUserPreset(
    String name, {
    String category = 'Custom',
    String description = '',
  }) {
    final resolved = PresetLibrary.resolveSaveName(name);
    final preset = PresetLibrary.snapshot(
      this,
      name: resolved,
      category: category,
      description: description,
    );
    final ok = PresetLibrary.saveUserPreset(preset);
    if (ok) {
      activePresetName = resolved;
      activePresetIsFactory = false; // 落盘到用户目录，阵营恒为用户
      // 保存即锚定（决策 #3）：当前状态 = 该预设内容，脏标记归零。
      appliedPresetFingerprint = PresetLibrary.fingerprintOf(this);
      presetDirty = false;
      presetPartiallyApplied = false;
    }
    _notifyUi();
    scheduleAutoSave();
    return ok ? resolved : null;
  }

  /// A-07：构造含无效参数的测试预设（当前模型快照 + 非法 arbmag 曲线）。
  /// 纯函数，不落盘；供调试卡与测试使用。
  AuraPreset buildInvalidParamTestPreset() {
    final base = PresetLibrary.snapshot(
      this,
      name: PresetLibrary.invalidParamTestPresetName,
      category: 'Test',
      description: 'A-07 replay-failed test: arbmag.string contains an invalid '
          '(non-finite) curve so HAL rejects it and counts it on replay.',
    );
    final params = Map<String, dynamic>.from(base.params);
    final rawArb = params['arbmag'];
    final arbmag = rawArb is Map
        ? Map<String, dynamic>.from(rawArb)
        : <String, dynamic>{};
    arbmag['string'] = PresetLibrary.invalidParamTestCurve;
    params['arbmag'] = arbmag;
    return AuraPreset(
      schemaVersion: base.schemaVersion,
      name: base.name,
      category: base.category,
      description: base.description,
      author: base.author,
      createdAt: base.createdAt,
      isFactory: false,
      params: params,
    );
  }

  /// 调试卡入口：把 A-07 无效参数预设写入用户预设目录，返回预设名；失败 null。
  String? generateInvalidParamTestPreset() {
    final preset = buildInvalidParamTestPreset();
    final ok = PresetLibrary.saveUserPreset(preset);
    if (!ok) return null;
    _notifyUi();
    return preset.name;
  }

  /// 返回被跳过（部分应用）的节数；>0 时面板必须提示而非谎报「已载入」。
  int loadPreset(AuraPreset preset) {
    _isApplyingPreset = true;
    int skipped;
    try {
      skipped = PresetLibrary.apply(this, preset);
    } finally {
      _isApplyingPreset = false;
    }
    if (skipped > 0) {
      // 部分应用不是「干净应用」：保留名字但标记脏，预设面板不高亮。
      // APP1-46：取消此前排队的防抖保存，半应用状态不得被自动固化。
      presetPartiallyApplied = true;
      presetDirty = true;
      _debounceSaveTimer?.cancel();
      _debounceSaveTimer = null;
      _notifyUi();
      return skipped;
    }
    _notifyUi();
    scheduleAutoSave();
    return skipped;
  }

  /// 删除预设成功后清除其活跃身份/锚点；否则会话继续持久化一个已不存在
  /// 的名字，面板也失去「当前应用」语义。身份按（名字+阵营）：删的是用户
  /// 预设，活跃的是同名出厂预设时不清（阵营未知的旧会话维持原行为）。
  void forgetActivePresetIf(String name) {
    if (activePresetName != name || activePresetIsFactory == true) return;
    activePresetName = null;
    activePresetIsFactory = null;
    appliedPresetFingerprint = PresetLibrary.fingerprintOf(this);
    presetDirty = false;
    presetPartiallyApplied = false;
    _notifyUi();
    scheduleAutoSave();
  }

  void setTheme(AuraThemeId id) {
    themeId = id;
    config.themeId = id.name;
    ConfigManager.save(config);
    appearanceTick.value++;
    _notifyUi();
    scheduleAutoSave();
  }

  void setLocale(Locale l) {
    locale = l;
    pluginManager.locale = l; // UX-X-01：插件层通知文案同 locale
    config.locale = l.languageCode;
    ConfigManager.save(config);
    appearanceTick.value++;
    _notifyUi();
    scheduleAutoSave();
  }

  /// 氛围背景开关。关闭时页面直接不构造氛围层 —— 连 spectrum 订阅、
  /// 节流拨钟与衰减 Timer 一并消失，是真正的零开销，而不是画成全透明。
  void setAmbientOn(bool on) {
    if (config.ambientSpectrum == on) return;
    config.ambientSpectrum = on;
    ambientEnabled.value = on;
    if (!_testing) ConfigManager.save(config);
    _notifyUi();
  }

  /// 关窗到托盘开关（第十二轮 A1）：落盘 + 即时下发窗口端口。
  /// 关窗裁定在托盘服务侧（偏好关、或托盘未就绪时点 X 直接退出，
  /// 不留无图标可恢复的隐形进程）。
  void setCloseToTray(bool on) {
    if (config.closeToTray == on) return;
    config.closeToTray = on;
    window.setCloseToTray(on);
    if (!_testing) ConfigManager.save(config);
    _notifyUi();
  }

  void setAutoRestoreSession(bool enable) {
    config.autoRestoreSession = enable;
    if (_testing) {
      // 测试隔离：只改内存开关，不碰磁盘。
      _notifyUi();
      return;
    }
    ConfigManager.save(config);
    if (enable) {
      // 用户显式开启自动恢复 = 显式编辑，解除 quarantine hold。
      _sessionQuarantineHold = false;
      saveSessionNow();
    } else {
      // RV18-APP-23：取消已排防抖，避免关后 500ms 内仍触发一轮保存
      // （saveSessionNow 门控亦会拒绝，双保险且不白跑回读调度）。
      _debounceSaveTimer?.cancel();
      _debounceSaveTimer = null;
      SessionMemory.clear();
    }
    _notifyUi();
  }

  void setSampleRate(int rate) {
    if (rate == config.sampleRate) return;
    config.sampleRate = rate;
    invalidateAllMeasuredLatencies();
    ConfigManager.save(config);
    _rebuildEqGridForSampleRate();
    // Android 引擎与捕获泵硬锁 48 kHz：重启 isolate 只会中断正在跑的
    // MediaProjection 捕获，新引擎仍按 48k 运行（细审 #14）。
    if (PlatformProfile.isAndroid) {
      _notifyUi();
      return;
    }
    // 桥/自协商后端（vb/asio/vaio/sysapo）由对端决定采样率，只落盘不重启；
    // 判定以引擎/可视化归属为准而不是 audioMode 字面量——Windows 捕获链
    // 输出经 VAIO 时 audioMode=='vaio' 但引擎仍在进程内，必须重启（#14）。
    if (expectedVizBackend != 'local') {
      _notifyUi();
      return;
    }
    _pendingRestartPush = true;
    _restartIsolate();
    _notifyUi();
  }
}
