// part of state.dart —— P4 按区拆分，extension 包装零逻辑改动。
part of '../state.dart';

/// 处理链 stage/组/顺序 + 立体声链 + Liveprog + 卷积/DDC + 低音斜坡。
///
/// 方法体逐字保留自 AppModel 类体（notifyListeners() 按 P2 约定改调
/// _notifyUi()；setGraphOrder 内对留类 static filterVendorOrder 的调用加
/// AppModel. 限定——extension 作用域不含被扩展类型的 static 成员）。

// 链组表已下沉 effect_registry.dart（kChainGroups，由阶段契约派生）。

extension StateChain on AppModel {

  // ---- 立体声链 ----

  /// 声场链统一推送：开关关闭时引擎侧一律收 0（静默），
  /// UI 滑块值不动。直发 bypass _mirror，避免回写冲掉 UI 位置。
  void _pushStereoChain() {
    final k = stereoOn ? 1.0 : 0.0;
    _markSent('stereo.enable');
    send({
      'cmd': 'setParam',
      'id': 'stereo.enable',
      'value': stereoOn ? 1 : 0,
      'isFloat': false,
    });
    _markSent('stereo.mix');
    send({
      'cmd': 'setParam',
      'id': 'stereo.mix',
      'value': stereoMix * stereoWidenMax * k,
      'isFloat': true,
    });
    final macroMultiplier = stereoMix * 2.0;
    for (var i = 0; i < 5; i++) {
      final id = 'stereo.band${i + 1}';
      final eff =
          (stereoBands[i] * macroMultiplier).clamp(0.0, 1.0) *
          stereoWidenMax *
          k;
      _markSent(id);
      send({'cmd': 'setParam', 'id': id, 'value': eff, 'isFloat': true});
    }
    scheduleAutoSave();
  }

  void setStereoMix(double v) {
    stereoMix = v.clamp(0.0, 1.0);
    // 保持旧 setFloat 路径的 _mirror 副作用：5 个分带推送曾把 bandUsed 置 true。
    stereoBandUsed = true;
    _pushStereoChain();
    _notifyUi();
  }

  void setStereoBand(int index, double baseVal) {
    if (index < 0 || index >= 5) return;
    stereoBands[index] = baseVal.clamp(0.0, 1.0);
    // 同上：旧 _mirror 分带分支置 bandUsed = true。
    stereoBandUsed = true;
    _pushStereoChain();
    _notifyUi();
  }

  void resetStereoBand(int index) {
    setStereoBand(index, ParamDefaults.stereoBand);
  }

  /// 双击主滑块时重置立体声扩展并恢复 5 个子带为 0.5 中性（不关闭开关）
  void resetStereoWiden() {
    stereoMix = ParamDefaults.stereoMix;
    for (var i = 0; i < 5; i++) {
      stereoBands[i] = ParamDefaults.stereoBand;
    }
    stereoBandUsed = false;
    _pushStereoChain();
    _notifyUi();
  }

  void resetStereoBandsToGlobal() {
    for (var i = 0; i < 5; i++) {
      stereoBands[i] = ParamDefaults.stereoBand;
    }
    stereoBandUsed = false;
    _pushStereoChain();
    _notifyUi();
  }

  void setStereoEnabled(bool on) {
    stereoOn = on;
    if (on && stereoMix <= 0.0) {
      stereoMix = _lastStereoMix > 0.0
          ? _lastStereoMix
          : ParamDefaults.stereoMix;
    }
    if (!on && stereoMix > 0.0) {
      _lastStereoMix = stereoMix;
    }
    _pushStereoChain();
    _notifyUi();
  }

  // ---- 处理链顺序 / stage 索引 / 组开关 ----

  void setGraphOrder(String order) {
    // SES-4：入口统一规范化（重复/未知/残缺/超长串收敛为引擎可
    // 接受的 12 id 恰好各一次），存储与下发同值，不再出现 UI 按
    // 收敛序展示、引擎却拒收保持旧序的不一致。
    graphOrder = AppModel.normalizeChainOrder(order);
    send({
      'cmd': 'setParamStr',
      'id': 'graph.order',
      'text': AppModel.filterVendorOrder(graphOrder!),
    });
    // chainOrder 在 snapshot/会话 schema 内，必须持久化，
    // 否则处理链重排重启即丢（此前唯一漏掉的大类用户动作）。
    scheduleAutoSave();
    // 第七轮 S1：改序必须广播 UI——此前缺通知，链卡只在 initState
    // 同步本地序，预设/会话等路径改序后列表与信号流双双陈旧。
    _notifyUi();
  }

  /// chain 行电平表映射：返回该 stage 在 AURADSP_STAGE_MAX (32) 中的固定槽位索引。
  /// 引擎 stagePeak 按效果 id 落槽，不跟 graph.order 走——重排后
  /// 灯位不动才是对的；跟实时 order 走反而会在重排后全错位。
  /// 0..11: vendor 12 stages
  /// 12: gate in (内部前测点)
  /// 13: gate stage out
  /// 14: dyneq stage out
  /// 15: filter stage out
  /// 16: bassmono stage out
  /// 17: haas stage out
  /// 18: exciter stage out
  /// 19: loudness stage out
  /// 20: spatial stage out（Phase 2 接入链页）
  /// 21..31: 预留/扩展插件槽
  int stageMeterIndex(String id) => kEffectStageById[id]?.meterIndex ?? -1;

  /// 整组旁路/启用：把组内成员逐个拨到目标态（复用 toggleStage，含 reverb
  /// 特殊语义）。output（限幅器）常驻，跳过——整组旁路不得静音整机。
  void setChainGroup(String group, bool on) {
    final members = kChainGroups[group];
    if (members == null) return;
    for (final id in members) {
      if (id == 'output') continue;
      if (isStageEnabled(id) != on) toggleStage(id);
    }
  }

  /// 获取某个处理链 stage 的启用状态
  bool isStageEnabled(String stageId) {
    return switch (stageId) {
      'tube' => tubeOn,
      'comp' => compOn,
      'shelf' => shelfOn,
      'bassmono' => bassmonoOn,
      'bass_shaping' => bassShapingOn,
      'gate' => gateOn,
      'dyneq' => dyneqOn,
      'filter' => filterOn,
      'deesser' => deesserOn,
      'loudness' => loudnessOn,
      'haas' => haasOn,
      'spatial' => spatialOn,
      'exciter' => exciterOn,
      'bass' => bassOn,
      'eq' => eqOn,
      'arbmag' => arbmagOn,
      'convolver' => convEnabled,
      'ddc' => ddcOn,
      'liveprog' => lpEnabled,
      'liveprogmc' => lpMcEnabled,
      'crossfeed' => xfeedOn,
      'stereo' => stereoOn,
      'reverb' => reverbPreset != -1,
      'output' => limiterOn,
      _ => false,
    };
  }

  /// 切换某个处理链 stage 的启用/旁路状态
  void toggleStage(String stageId) {
    // system_fx：不可映射的 stage 已快照关闭，链序卡片不得把它们重新开启
    // （细审 #13）。关闭方向放行——进入模式时的批量 suspend 依赖它。
    if (systemFxMode &&
        AudioAndroidState._systemFxBlockedStages.contains(stageId) &&
        !isStageEnabled(stageId)) {
      return;
    }
    switch (stageId) {
      case 'tube':
        setInt('tube.enable', tubeOn ? 0 : 1);
      case 'shelf':
        setShelfEnabled(!shelfOn);
      case 'bassmono':
        setBassmonoEnabled(!bassmonoOn);
      case 'bass_shaping':
        setBassShapingEnabled(!bassShapingOn);
      case 'gate':
        setGateEnabled(!gateOn);
      case 'dyneq':
        setDyneqEnabled(!dyneqOn);
      case 'filter':
        setFilterEnabled(!filterOn);
      case 'deesser':
        setDeesserEnabled(!deesserOn);
      case 'loudness':
        setLoudnessEnabled(!loudnessOn);
      case 'haas':
        setHaasEnabled(!haasOn);
      case 'spatial':
        setSpatialEnabled(!spatialOn);
      case 'exciter':
        setExciterEnabled(!exciterOn);
      case 'comp':
        setCompEnabled(!compOn);
      case 'bass':
        setInt('bass.enable', bassOn ? 0 : 1);
      case 'eq':
        setInt('eq.enable', eqOn ? 0 : 1);
      case 'arbmag':
        setArbmagEnabled(!arbmagOn);
      case 'convolver':
        // 走专用 setter 而非裸 setInt：convEnabled 本地镜像随开关即时更新
        // （否则要等一次引擎回读，systemFx 快照/恢复会在回读前读到旧值）。
        setConvolverEnabled(!convEnabled);
      case 'ddc':
        setDdcEnabled(!ddcOn);
      case 'liveprog':
        setLiveprogEnabled(!lpEnabled);
      case 'liveprogmc':
        setLiveprogMcEnabled(!lpMcEnabled);
      case 'crossfeed':
        setInt('crossfeed.enable', xfeedOn ? 0 : 1);
      case 'stereo':
        setStereoEnabled(!stereoOn);
      case 'reverb':
        if (reverbPreset != -1) {
          selectReverbPreset(-1);
        } else {
          selectReverbPreset(_lastReverbPreset);
        }
      case 'output':
        setInt('limiter.enable', limiterOn ? 0 : 1);
    }
  }

  // ---- Liveprog 脚本 ----

  void setLiveprogCode(String text) {
    lpError = null;
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    lpPresetCodeMismatch = false;

    // 单一默认值源（v2 §3.2）：脚本内 sliderN: 声明优先。
    // 引擎 LoadCode 已把滑块清零，这里全量回推对齐；声明签名不变时
    // 保留用户已调值（只做回推），声明变化才采纳新默认值。
    final metas = EelSliderParser.parse(normalized);
    lpSliderMetas.clear();
    lpSliderMetas.addAll(metas);

    final sig = StringBuffer();
    for (final meta in metas.values) {
      sig.write('${meta.index}:${meta.defaultVal}:${meta.minVal}:${meta.maxVal};');
    }
    if (sig.toString() != _lpDeclSig) {
      _lpDeclSig = sig.toString();
      for (final meta in metas.values) {
        var d = meta.defaultVal;
        if (meta.minVal <= meta.maxVal) {
          d = d.clamp(meta.minVal, meta.maxVal);
        }
        lpSliderValues[meta.index] = d;
        if (meta.index >= 1 && meta.index <= 8) {
          lpParams[meta.index - 1] = d;
        }
      }
    }

    // 将代码中的变量赋值同 lpSliderValues / metas 全量对齐
    // 杜绝首次编译时代码中旧硬编码值与界面滑块默认值不一致（如 dPreset=18 与 界面预设 0）
    final alignedCode = EelSliderParser.alignCodeWithSliders(normalized, lpSliderValues, metas);
    lpCode = alignedCode;
    lpDraftCode = alignedCode;

    // APP1-20：取消挂起的节流补发。补发只会把这份刚下发的新代码再送一次
    // （音频 isolate 里多一次同步编译），没有任何待送达的值。
    _lpCodeReloadTimer?.cancel();
    _lpCodeReloadTimer = null;
    // 2026-12-27：登记在途并带上提交序号——完成与否只认这次请求自己的
    // 回执（见 LiveprogCompileTracker）。看门狗兜底传输失联：到期仍未
    // 回执就解除「编译中」，但结果保持未知，不伪造成功。
    final lpSeq = _submitLiveprogCompile(mc: false);
    send({
      'cmd': 'setParamStr',
      'id': ParamId.lpCode,
      'text': alignedCode,
      'reqSeq': lpSeq,
    });

    for (final meta in metas.values) {
      final v = lpSliderValues[meta.index] ?? meta.defaultVal;
      if (meta.index >= 1 && meta.index <= 64) {
        setFloat('liveprog.param${meta.index}', v);
      }
    }
    for (var i = 0; i < 8; i++) {
      setLiveprogParam(i, lpParams[i]);
    }
    _notifyUi();
    scheduleLiveprogProbe(multichannel: false, immediate: true);
    scheduleAutoSave();
  }

  void setLiveprogEnabled(bool on) {
    // system_fx 不映射 LiveProg：页面开关与预设回放都不得把它重新打开
    // （细审 #13）。预设 postApply 会先写字段再调本方法，这里统一矫正并下发 0。
    if (on && systemFxMode) {
      on = false;
      postNotice(l10n.noticeLiveProgUnsupportedSystemFx,
          level: NoticeLevel.warning);
    }
    lpEnabled = on;
    _notifyUi();
    _markSent(ParamId.lpEnable);
    send({
      'cmd': 'setParam',
      'id': ParamId.lpEnable,
      'value': on ? 1 : 0,
      'isFloat': false,
    });
    if (on) {
      scheduleLiveprogProbe(multichannel: false, immediate: true);
    }
    scheduleAutoSave();
  }

  void unloadLiveprog() {
    lpEnabled = false;
    lpStatus = 0;
    lpError = null;
    lpPresetCodeMismatch = false;
    lpCompile.reset();
    _lpCompileWatchdog?.cancel();
    // v2 §3.2：不再清 lpCode——编辑器内容即真相，卸载只关使能；
    // 下次应用同签名代码时滑块值予以保留（见 setLiveprogCode）。
    _notifyUi();
    _markSent(ParamId.lpUnload);
    send({
      'cmd': 'setParam',
      'id': ParamId.lpUnload,
      'value': 0,
      'isFloat': false,
    });
    scheduleAutoSave();
  }

  // ---- 多声道 Liveprog（liveprog.mc，方案 B） ----

  void setLiveprogMcEnabled(bool on) {
    if (on && systemFxMode) {
      on = false;
      postNotice(l10n.noticeLiveProgMcUnsupportedSystemFx,
          level: NoticeLevel.warning);
    }
    lpMcEnabled = on;
    _notifyUi();
    _markSent(ParamId.lpMcEnable);
    send({
      'cmd': 'setParam',
      'id': ParamId.lpMcEnable,
      'value': on ? 1 : 0,
      'isFloat': false,
    });
    if (on) {
      scheduleLiveprogProbe(multichannel: true, immediate: true);
    }
    scheduleAutoSave();
  }

  void unloadLiveprogMc() {
    lpMcEnabled = false;
    lpMcStatus = 0;
    lpMcError = null;
    lpMcPresetCodeMismatch = false;
    lpMcCompile.reset();
    _lpMcCompileWatchdog?.cancel();
    _notifyUi();
    _markSent(ParamId.lpMcUnload);
    send({
      'cmd': 'setParam',
      'id': ParamId.lpMcUnload,
      'value': 0,
      'isFloat': false,
    });
    scheduleAutoSave();
  }

  void setLiveprogMcParam(int index, double v) {
    if (index >= 0 && index < 8) {
      lpMcSliderValues[index + 1] = v;
      lpMcParams[index] = v;
    }
    setFloat('liveprogmc.param${index + 1}', v);
    _notifyUi();
    scheduleLiveprogProbe(multichannel: true);
  }

  void setLiveprogMcCode(String text) {
    lpMcError = null;
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    lpMcPresetCodeMismatch = false;
    // 与立体声同口径：脚本内 sliderN: 声明为默认值单一来源——首次
    // 出现（或声明变化）时采纳声明默认，用户已调值保留。
    final metas = EelSliderParser.parse(normalized);
    lpMcSliderMetas.clear();
    lpMcSliderMetas.addAll(metas);
    for (final meta in metas.values) {
      if (!lpMcSliderValues.containsKey(meta.index)) {
        var d = meta.defaultVal;
        if (meta.minVal <= meta.maxVal) {
          d = d.clamp(meta.minVal, meta.maxVal);
        }
        lpMcSliderValues[meta.index] = d;
        if (meta.index >= 1 && meta.index <= 8) {
          lpMcParams[meta.index - 1] = d;
        }
      }
    }
    lpMcCode = normalized;
    lpMcDraftCode = normalized;
    final mcSeq = _submitLiveprogCompile(mc: true);
    send({
      'cmd': 'setParamStr',
      'id': ParamId.lpMcCode,
      'text': normalized,
      'reqSeq': mcSeq,
    });
    _notifyUi();
    scheduleLiveprogProbe(multichannel: true, immediate: true);
    scheduleAutoSave();
  }

  /// 前台编译下发前的在途登记 + 看门狗（立体声 / 多声道共用）。
  /// 看门狗上限覆盖 worker 启动（10s）与单请求（10s）两段超时之和。
  /// testing 模式默认不挂定时器（widget 测试结束时不得留挂起 Timer），
  /// [liveprogCompileWatchdogForTesting] 供单测显式打开。
  int _submitLiveprogCompile({required bool mc}) {
    final tracker = mc ? lpMcCompile : lpCompile;
    final seq = tracker.submit();
    if (_testing && !liveprogCompileWatchdogForTesting) return seq;
    final watchdog = Timer(const Duration(seconds: 30), () {
      if (_disposed || !tracker.pending) return;
      // 到期仍无回执：不再宣称在编译，记「未载入 + 超时」而非留未知
      // （未知会让页面退回看引擎全局状态，把上一份代码的成功当成本次）。
      tracker.markLost(timedOut: true);
      _notifyUi();
    });
    if (mc) {
      _lpMcCompileWatchdog?.cancel();
      _lpMcCompileWatchdog = watchdog;
    } else {
      _lpCompileWatchdog?.cancel();
      _lpCompileWatchdog = watchdog;
    }
    return seq;
  }

  void setLiveprogParam(int index, double v) {
    /* 2026-10-28：同步 lpSliderValues——10-27 滑块重构后本方法只下发
     * setFloat，用户调过的值不进 lpSliderValues；同签名代码重应用时
     * setLiveprogCode 从 lpSliderValues 取“当前值”，取不到就回落到声明
     * 默认值，表现为「只改注释重应用 → 用户旋钮值被默认值覆盖」
     * （config_and_presets Liveprog v2 用例抓到）。 */
    if (index >= 0 && index < 8) {
      lpSliderValues[index + 1] = v;
      lpParams[index] = v;
    }
    setFloat('liveprog.param${index + 1}', v);
    _notifyUi();
    scheduleLiveprogProbe(multichannel: false);
  }

  static int _lpProbeChannelIndex(
    String spectrumChannel, {
    required bool multichannel,
  }) {
    if (multichannel) {
      return switch (spectrumChannel) {
        'FL' => 0,
        'FR' => 1,
        'C' => 2,
        'LFE' => 3,
        'SL' => 4,
        'SR' => 5,
        'BL' => 6,
        'BR' => 7,
        _ => -1,
      };
    }
    return switch (spectrumChannel) {
      'FL' => 0,
      'FR' => 1,
      _ => -1,
    };
  }

  List<double> effectiveLiveprogParams({required bool multichannel}) {
    final values = multichannel ? lpMcSliderValues : lpSliderValues;
    final legacy = multichannel ? lpMcParams : lpParams;
    final metas = multichannel ? lpMcSliderMetas : lpSliderMetas;
    var maxIdx = 8;
    for (final k in values.keys) {
      if (k > maxIdx && k <= 64) maxIdx = k;
    }
    for (final k in metas.keys) {
      if (k > maxIdx && k <= 64) maxIdx = k;
    }
    return List<double>.generate(maxIdx, (i) {
      final idx = i + 1;
      if (values.containsKey(idx)) return values[idx]!;
      if (i < legacy.length) return legacy[i];
      return metas[idx]?.defaultVal ?? 0.0;
    }, growable: false);
  }

  static String _lpCodeDigest(String code) {
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (var i = 0; i < code.length; i++) {
      final c = code.codeUnitAt(i);
      h1 = ((h1 ^ c) * 0x01000193) & 0xffffffff;
      h2 = (((h2 << 5) - h2) ^ (c + i)) & 0xffffffff;
    }
    return '${code.length}:${h1.toRadixString(16)}:${h2.toRadixString(16)}';
  }

  static String liveprogProbeKey({
    required bool multichannel,
    required int probeChannel,
    required String code,
    required int sampleRate,
    required List<double> params,
  }) {
    final sb = StringBuffer()
      ..write(multichannel ? 'mc' : 'st')
      ..write('|')
      ..write(sampleRate)
      ..write('|')
      ..write(probeChannel)
      ..write('|')
      ..write(_lpCodeDigest(code))
      ..write('|');
    for (var i = 0; i < params.length; i++) {
      if (i > 0) sb.write(',');
      sb.write(params[i].toStringAsFixed(4));
    }
    return sb.toString();
  }

  ({double fMax, List<double> gainsDb})? cachedLiveprogResponse({
    required bool multichannel,
    required String spectrumChannel,
  }) {
    final code = (multichannel ? lpMcCode : lpCode)?.trim() ?? '';
    if (code.isEmpty) return null;
    final rawRate = engineRate > 0 ? engineRate : 48000;
    final sr = multichannel ? rawRate : eqWorkingRateFor(rawRate);
    final chIdx = _lpProbeChannelIndex(
      spectrumChannel,
      multichannel: multichannel,
    );
    final params = effectiveLiveprogParams(multichannel: multichannel);
    final key = liveprogProbeKey(
      multichannel: multichannel,
      probeChannel: chIdx,
      code: code,
      sampleRate: sr,
      params: params,
    );
    return (multichannel ? lpMcResponseCache : lpResponseCache)[key];
  }

  Future<void> _probeLiveprogNow({
    required bool multichannel,
    required String spectrumChannel,
    bool force = false,
  }) async {
    if (_testing || _disposed) return;
    final code = (multichannel ? lpMcCode : lpCode)?.trim() ?? '';
    if (code.isEmpty) return;
    final rawRate = engineRate > 0 ? engineRate : 48000;
    final sr = multichannel ? rawRate : eqWorkingRateFor(rawRate);
    final chIdx = _lpProbeChannelIndex(
      spectrumChannel,
      multichannel: multichannel,
    );
    final params = effectiveLiveprogParams(multichannel: multichannel);
    final key = liveprogProbeKey(
      multichannel: multichannel,
      probeChannel: chIdx,
      code: code,
      sampleRate: sr,
      params: params,
    );
    final cache = multichannel ? lpMcResponseCache : lpResponseCache;
    if (force) {
      cache.remove(key);
      _lpProbeFailedKeys.remove(key);
    }
    if (cache.containsKey(key) ||
        _lpProbeInFlight.contains(key) ||
        _lpProbeFailedKeys.contains(key)) {
      return;
    }
    final lib = _probeLib;
    if (lib == null) return;
    final enginePath = AuraDspLib.loadedPath;
    final fMax = math.min(
      AuraDspLib.responseFMax(sampleRate: sr),
      AuraDspLib.responseFMax(sampleRate: rawRate),
    );
    _lpProbeInFlight.add(key);
    try {
      final db = await Isolate.run(() {
        final l = AuraDspLib.load(enginePath);
        return l.measureLiveprogResponse(
          code,
          sr,
          params: params,
          channel: chIdx,
          multichannel: multichannel,
          nPoints: AppModel.lpResponsePoints,
          fMax: fMax,
        );
      });
      if (_disposed) return;
      if (db == null) {
        if (_lpProbeFailedKeys.length >= 64) {
          _lpProbeFailedKeys.remove(_lpProbeFailedKeys.first);
        }
        _lpProbeFailedKeys.add(key);
      } else {
        if (cache.length >= 24) {
          cache.remove(cache.keys.first);
        }
        cache[key] = (fMax: fMax, gainsDb: db);
        _notifyUi();
      }
    } catch (e, st) {
      swallow(e, st);
      if (_lpProbeFailedKeys.length >= 64) {
        _lpProbeFailedKeys.remove(_lpProbeFailedKeys.first);
      }
      _lpProbeFailedKeys.add(key);
    } finally {
      _lpProbeInFlight.remove(key);
    }
  }

  void ensureLiveprogResponse(String spectrumChannel) {
    _lpActiveSpectrumChannel = spectrumChannel;
    if (_testing || _disposed) return;
    if (lpEnabled && (lpCode?.trim().isNotEmpty ?? false)) {
      unawaited(
        _probeLiveprogNow(
          multichannel: false,
          spectrumChannel: spectrumChannel,
        ),
      );
    }
    if (lpMcEnabled &&
        effectiveChannelCount > 2 &&
        (lpMcCode?.trim().isNotEmpty ?? false)) {
      unawaited(
        _probeLiveprogNow(
          multichannel: true,
          spectrumChannel: spectrumChannel,
        ),
      );
    }
  }

  Future<void> refreshLiveprogResponseNow(String spectrumChannel) async {
    _lpActiveSpectrumChannel = spectrumChannel;
    if (_testing || _disposed) return;
    final tasks = <Future<void>>[];
    if (lpEnabled && (lpCode?.trim().isNotEmpty ?? false)) {
      tasks.add(
        _probeLiveprogNow(
          multichannel: false,
          spectrumChannel: spectrumChannel,
          force: true,
        ),
      );
    }
    if (lpMcEnabled &&
        effectiveChannelCount > 2 &&
        (lpMcCode?.trim().isNotEmpty ?? false)) {
      tasks.add(
        _probeLiveprogNow(
          multichannel: true,
          spectrumChannel: spectrumChannel,
          force: true,
        ),
      );
    }
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }
  }

  void scheduleLiveprogProbe({bool? multichannel, bool immediate = false}) {
    _lpResponseTimer?.cancel();
    if (_testing || _disposed) return;
    final ch = _lpActiveSpectrumChannel;
    void kick() {
      _lpResponseTimer = null;
      if (_testing || _disposed) return;
      if (multichannel != true &&
          lpEnabled &&
          (lpCode?.trim().isNotEmpty ?? false)) {
        unawaited(_probeLiveprogNow(multichannel: false, spectrumChannel: ch));
      }
      if (multichannel != false &&
          lpMcEnabled &&
          effectiveChannelCount > 2 &&
          (lpMcCode?.trim().isNotEmpty ?? false)) {
        unawaited(_probeLiveprogNow(multichannel: true, spectrumChannel: ch));
      }
    }

    if (immediate) {
      scheduleMicrotask(kick);
    } else {
      _lpResponseTimer = Timer(const Duration(milliseconds: 80), kick);
    }
  }

  // ---- 卷积 / VDC / DDC ----

  /// 卷积使能：废除品质档拦截限制，无条件自由放行
  void setConvolverEnabled(bool on, {String? autoQualityMsg}) {
    // 全面复审 S3（UI-1）：APO 模式文件型拦截下沉到本汇聚点。
    if (fileEffectGateBlocks(ParamId.convEnable, on)) {
      _notifyUi();
      return;
    }
    convEnabled = on;
    if (on && !convReady) {
      if (convIrPath != null &&
          convIrPath!.isNotEmpty &&
          File(convIrPath!).existsSync()) {
        loadConvolverIr(convIrPath!);
      }
    }
    _notifyUi();
    _markSent(ParamId.convEnable);
    // Auto-bypass：即使无 IR 文件，也如实下发 enable 状态。
    // 底层引擎在 ir_ready=0 时自动内部直通 (Convolver1DDisable)，
    // 回读也能如实反映 convEnable=1，避免无文件开启后被回读冲刷关闭。
    send({
      'cmd': 'setParam',
      'id': ParamId.convEnable,
      'value': on ? 1 : 0,
      'isFloat': false,
    });
    scheduleAutoSave();
  }

  void _trackResourcePathLoad(
    String id,
    String path, {
    required bool remember,
  }) {
    // Root HAL 没有这里的 paramResult；APO 遥测没有逐文件代际。两者都
    // 不登记“成功后记忆”，避免把接收成功或旧文件 ready 当成加载成功。
    if (rootEffectAttached || audioMode == 'sysapo') return;
    final queue = _pendingResourcePathLoads[id];
    if (_toIso == null) {
      // send() 在就绪前按 id 合并为最后一条，因此这里也只保留对应请求，
      // 避免补发一个回执后留下一串永远等不到的旧队列项。
      if (remember || (queue != null && queue.isNotEmpty)) {
        _pendingResourcePathLoads[id] = [
          (path: path, remember: remember, acked: false),
        ];
      }
      return;
    }
    if (queue == null && !remember) return;
    final list = queue ?? <({String path, bool remember, bool acked})>[];
    list.add((path: path, remember: remember, acked: false));
    _pendingResourcePathLoads[id] = list;
  }

  /// 本地/桥引擎 getParams 的 ready 确认。ack 之前的 true 可能是上一份
  /// 文件的陈旧状态，不能用来确认本次选择；false 不动队列。APO 遥测
  /// 没有逐文件代际，不在此调用，避免把旧文件 ready 误记为新选择成功。
  void confirmResourcePathReady(String id, bool ready) {
    if (!ready) return;
    final queue = _pendingResourcePathLoads[id];
    if (queue == null || queue.isEmpty || !queue.first.acked) return;
    final request = queue.removeAt(0);
    if (queue.isEmpty) _pendingResourcePathLoads.remove(id);
    final currentPath = switch (id) {
      ParamId.convIrPath => convIrPath,
      ParamId.ddcLoad => ddcPath,
      _ => null,
    };
    if (request.remember && request.path == currentPath) {
      final slot = id == ParamId.convIrPath
          ? PathMemory.slotConvolverIr
          : PathMemory.slotDdcVdc;
      PathMemory.recordPick(slot, request.path);
    }
  }

  void loadConvolverIr(String path, {bool rememberOnSuccess = false}) {
    convIrPath = path;
    _trackResourcePathLoad(
      ParamId.convIrPath,
      path,
      remember: rememberOnSuccess,
    );
    // 字符串参数复用 setParamStr 通道；meta 由 paramResult→getParams 回读
    send({'cmd': 'setParamStr', 'id': ParamId.convIrPath, 'text': path});
    scheduleAutoSave();
  }

  void clearConvolver() {
    _trackResourcePathLoad(ParamId.convIrPath, '', remember: false);
    // [PATCHED-AuraDSP P-032] 清除 IR **不再关掉效果器开关**。此前的行为
    // 是"点清除 → 开关自动关闭 → 卡片收起"，用户无法"先备着、等文件就位再
    // 用"。用户明确要求：无文件时回到"未加载"界面、效果内部直通
    // （引擎侧 apply_convolver 在 conv_enable=1 且 ir_ready=false 时已走
    // Convolver1DDisable 直通，语义正确）。
    convReady = false;
    convIrPath = null;
    convFrames = convChannels = convSrcRate = 0;
    convPeak = 0;
    convSpectrum = [];
    _notifyUi();
    _markSent(ParamId.convClear);
    send({
      'cmd': 'setParam',
      'id': ParamId.convClear,
      'value': 0,
      'isFloat': false,
    });
    // [用户实测 2026-11-29] convolver.clear 数值参数不在 APO 参数表里，
    // 宿主直接丢弃——清除后 APO 引擎继续处理旧 IR，getParams 回读把
    // ready/文件名镜像回来，UI 上"文件又回来了"。空路径串两条通道都
    // 认识（主引擎 set_convolver_ir_path('') 与 APO str 槽卸载）。
    send({'cmd': 'setParamStr', 'id': ParamId.convIrPath, 'text': ''});
    scheduleAutoSave();
  }

  void parseVdcMetadata(String path) {
    try {
      final read = ResourceGate.readText(path);
      if (!read.ok) return;
      ddcFileName = path.split(RegExp(r'[\\/]')).last;
      final lines = read.text!.split(RegExp(r'\r?\n'));
      // VDC 文件可为多个采样率各带一组系数（SR_44100/SR_48000/…），
      // 引擎按设备率选组。UI 只展示与本机设备率匹配的那组；
      // 文件不含设备率时列出可选组，不再向用户暴露阶数等实现细节
      // （[用户裁定 2026-11-30]）。
      final rates = <int>[];
      for (final line in lines) {
        if (line.startsWith('SR_')) {
          final parts = line.split(':');
          if (parts.isNotEmpty) {
            final sr = int.tryParse(parts[0].replaceAll('SR_', ''));
            if (sr != null && sr > 0) rates.add(sr);
          }
        }
      }
      if (rates.isEmpty) {
        ddcDetails = null;
      } else {
        final device = engineRate > 0 ? engineRate : 48000;
        final matched = rates.contains(device) ? device : null;
        ddcDetails = matched != null
            ? '$matched Hz'
            : rates.map((r) => '$r Hz').join(' / ');
      }
    } catch (e, st) {
      swallow(e, st);
      ddcFileName = path.split(RegExp(r'[\\/]')).last;
      ddcDetails = l10n.noticeDdcLoaded;
    }
  }

  void clearVdc() {
    _trackResourcePathLoad(ParamId.ddcLoad, '', remember: false);
    // [用户实测 2026-11-29] DDC 此前没有任何清除入口。空路径串两条通道
    // 都会卸载（主引擎 set_ddc_load('') → DDCClear；APO str 槽 → 同），
    // 引擎卸载后回读自然把 ready/文件名镜像回「未加载」。
    ddcPath = null;
    ddcFileName = null;
    ddcDetails = null;
    ddcReady = false;
    _notifyUi();
    send({'cmd': 'setParamStr', 'id': ParamId.ddcLoad, 'text': ''});
    // D3 同款：字符串参数走 meta 通道，主动 getParams 让 ddcReady 立即翻转。
    _toIso?.send({'cmd': 'getParams'});
    scheduleAutoSave();
  }

  void loadVdc(String path, {bool rememberOnSuccess = false}) {
    ddcPath = path;
    _trackResourcePathLoad(
      ParamId.ddcLoad,
      path,
      remember: rememberOnSuccess,
    );
    parseVdcMetadata(path);
    send({'cmd': 'setParamStr', 'id': ParamId.ddcLoad, 'text': path});
    // D3：字符串参数走 meta 通道，不主动 getParams 的话 ddcReady 永远不会
    // 翻转，卡片就一直停在「未加载」且 ddcReady 驱动的 UI 不刷新。
    _toIso?.send({'cmd': 'getParams'});
    scheduleAutoSave();
    _notifyUi();
  }

  void setDdcEnabled(bool on) {
    // 全面复审 S3（UI-1）：同 setConvolverEnabled，拦截下沉。
    if (fileEffectGateBlocks(ParamId.ddcEnable, on)) {
      _notifyUi();
      return;
    }
    ddcOn = on;
    if (on && !ddcReady) {
      if (ddcPath != null &&
          ddcPath!.isNotEmpty &&
          File(ddcPath!).existsSync()) {
        loadVdc(ddcPath!);
      }
    }
    // 同卷积：auto-bypass，UI 开关与引擎生效状态解耦。
    // 必须直接 send 而不能用 setInt —— _mirror 会把 ddcEnable 镜像回 ddcOn
    // (state.dart:760)，下发 0 会把刚打开的开关立刻翻回关闭态。
    _markSent(ParamId.ddcEnable);
    send({
      'cmd': 'setParam',
      'id': ParamId.ddcEnable,
      'value': (on && ddcReady) ? 1 : 0,
      'isFloat': false,
    });
    // 绕过 setInt 后原本由它代劳的 UI 刷新没了，必须自己通知。
    // 漏掉这行会导致「关不掉」——模型已改但界面不重绘，直到别处触发刷新才生效。
    _notifyUi();
    scheduleAutoSave();
  }
}
