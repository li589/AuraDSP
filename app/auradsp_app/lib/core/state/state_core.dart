// part of state.dart —— P2 按区拆分，extension 包装零逻辑改动。
part of '../state.dart';

/// 引擎命令原语 + 强类型参数访问 + 乐观镜像 + isolate 生命周期。
///
/// 方法体逐字保留自 AppModel 类体；extension 成员与类内成员同库作用域，
/// 原有调用点（实例调用、tear-off、跨 part 互调）解析不变。
/// APO 文件型效果的参数 id（卷积 IR / DDC 文件）：sysapo 下
/// APO 侧引擎读不到用户目录文件，这两节恒不可用（2026-11-10
/// 用户裁定：进模式自动关闭 + 尝试开启时拦截并通知）。
const kApoFileEffectEnables = {'convolver.enable', 'ddc.enable'};

extension StateCore on AppModel {
  void send(Map<String, dynamic> m) {
    // [PATCHED-AuraDSP P-032] testing 模式记录已下发的 setParam 载荷。
    // 此前"参数有没有真的发到引擎"无法在单测里断言（_toIso 为 null 时
    // send 静默丢弃）——P-032 的三处修复（bass.mode 下发、freeverb
    // roomsize/width 下发）正属此类"下发了才算数"的缺陷，需要可观测。
    if (_testing && m['cmd'] == 'setParam') {
      sentParamsForTesting.add(Map<String, dynamic>.from(m));
    }
    if (_testing && m['cmd'] == 'setParamStr') {
      sentStrParamsForTesting.add({
        'id': m['id'],
        'len': (m['text'] as String?)?.length ?? 0,
      });
    }
    if (_testing &&
        (m['cmd'] == 'source' ||
            m['cmd'] == 'sourcepause' ||
            m['cmd'] == 'sourceseek')) {
      sentSourceCommandsForTesting.add(Map<String, dynamic>.from(m));
    }
    if (_testing &&
        (m['cmd'] == 'capturemode' ||
            m['cmd'] == 'capturerestart' ||
            m['cmd'] == 'vaiomode' ||
            m['cmd'] == 'vaiorestart' ||
            m['cmd'] == 'asiomode' ||
            m['cmd'] == 'vbmode')) {
      sentPipelineCommandsForTesting.add(Map<String, dynamic>.from(m));
    }
    // 调试总线：所有真正发往音频 isolate 的命令都留痕。setParam 单独成类，
    // 便于和 state_events 的 paramResult 回执按 id 对齐；长文本已截断。
    final cmd = m['cmd'];
    // Root 经典参数通道（v1，2026-12-04）：效果 attach 期间参数/旁路改投
    // HAL 内引擎（AudioEffect），不再进本地 isolate——本地引擎在 Root
    // 模式不接线，发过去只会制造"已下发"的假象。attach 成功时的
    // replaySessionToEngine 走同一路由，全量快照由此补齐。
    // A-04/A-05：Root 模式 HRIR profile 不走本地 isolate（DSP 在 HAL），
    // 序列化为二进制命名参数下发；清除发 0 字节。
    if (rootEffectAttached && (cmd == 'hrtfUpload' || cmd == 'hrtfClear')) {
      unawaited(_routeHrtfToRootEffect(m));
      return;
    }
    if (rootEffectAttached &&
        (cmd == 'setParam' || cmd == 'setParamStr' || cmd == 'bypass')) {
      if (cmd == 'bypass') {
        final enabled = m['value'] != true;
        DebugTrace.instance.event(
          'command',
          'root.bypass',
          data: {'enabled': enabled},
        );
        unawaited(rootEffect.setEnabled(enabled));
      } else {
        _routeParamToRootEffect(m);
      }
      return;
    }
    final port = _toIso;
    if (port == null) {
      // 音频 isolate 尚未连接：命令实际被丢弃，不能记成“已下发”而制造
      // 永远等不到 ack 的假阳性。单独记 send.dropped 供启动期排障。
      if (cmd == 'setParam' || cmd == 'setParamStr') {
        // 暂存待补发（2026-12-07）：实测启动后 223ms 内 179 个参数全被丢，
        // 其中 23 个（bass.enable / convolver.enable / ddc.enable …）在
        // isolate 就绪后的自动回放里也没有——因为回放用的是另一份手写清单。
        // 用户的设置就这样静默丢失。就绪后 flushPreReadyParams() 补发。
        //
        // 只存参数类命令：bypass/mode 这类由就绪流程自己重放，重复发反而
        // 可能与建桥时序打架。
        _preReadyParamQueue[m['id'] as String] = Map<String, dynamic>.from(m);
        DebugTrace.instance.event(
          'param',
          'send.dropped',
          data: {'id': m['id'], 'cmd': cmd, 'queued': true},
        );
      } else if (cmd is String && cmd.startsWith('plugin')) {
        // APP1-17：插件命令就绪前 FIFO 暂存（load/unload/编辑器/
        // 预设等），就绪后按序补发；上限 64 防失控。
        if (_preReadyCommandQueue.length < 64) {
          _preReadyCommandQueue.add(Map<String, dynamic>.from(m));
        }
        DebugTrace.instance.event(
          'command',
          'send.queued',
          data: {'cmd': cmd, 'queued': true},
        );
      } else if (cmd is String) {
        DebugTrace.instance.event(
          'command',
          'send.dropped',
          data: {'cmd': cmd},
        );
      }
      return;
    }
    // 成功走到这里说明端口已通：该 id 的旧暂存项已过时——本次这条才是
    // 最新值，若还留在队列里，补发会把它重复发一遍（asio_virtual_channels
    // 的 channels.count 就因此被发两次）。
    if (cmd == 'setParam' || cmd == 'setParamStr') {
      _preReadyParamQueue.remove(m['id']);
    }
    if (cmd == 'setParam') {
      DebugTrace.instance.paramSent(
        (m['id'] as String?) ?? '?',
        m['value'],
        kind: (m['isFloat'] as bool?) == true ? 'float' : 'int',
      );
    } else if (cmd == 'setParamStr') {
      final text = (m['text'] as String?) ?? '';
      DebugTrace.instance.paramSent(
        (m['id'] as String?) ?? '?',
        'len=${text.length}',
        kind: 'string',
      );
    } else if (cmd is String) {
      DebugTrace.instance.command(cmd, m);
    }
    port.send(m);
  }

  /// Root 经典参数通道的编码：数值参数 4 字节 LE（int/float），字符串
  /// UTF-8 原文。失败不打断 UI——model 仍是真相源，下一条参数或
  /// 下次 attach 的会话回放会覆盖。
  void _routeParamToRootEffect(Map<String, dynamic> m) {
    final id = m['id'] as String? ?? '';
    if (id.isEmpty) return;
    final List<int> value;
    if (m['cmd'] == 'setParamStr') {
      value = utf8.encode((m['text'] as String?) ?? '');
    } else {
      final bd = ByteData(4);
      if (m['isFloat'] == true) {
        bd.setFloat32(0, (m['value'] as num?)?.toDouble() ?? 0, Endian.little);
      } else {
        bd.setInt32(0, (m['value'] as num?)?.toInt() ?? 0, Endian.little);
      }
      value = bd.buffer.asUint8List();
    }
    DebugTrace.instance.event(
      'param',
      'root.route',
      data: {'id': id, 'cmd': m['cmd']},
    );
    unawaited(rootEffect.setParam(id, value).then((ok) {
      if (_disposed) return;
      if (!ok && (id == 'convolver.ir.path' || id == 'ddc.load')) {
        if (id == 'convolver.ir.path') convReady = false;
        if (id == 'ddc.load') ddcReady = false;
        postNotice(l10n.noticeRootFileStageFailed, level: NoticeLevel.warning);
        _notifyUi();
        return;
      }
      if (id == 'convolver.ir.path' ||
          id == 'convolver.clear' ||
          id == 'ddc.load' ||
          id == 'convolver.enable' ||
          id == 'ddc.enable') {
        unawaited(_probeRootFileReady());
      }
    }));
    // LiveProg 编译结果在 HAL 进程内产生：编/删脚本后回读 status，
    // 否则 UI 永远停在「编译中/未应用」（本地引擎不编译 Root 脚本）。
    if (id == 'liveprog.code' ||
        id == 'liveprogmc.code' ||
        id == 'liveprog.enable' ||
        id == 'liveprogmc.enable') {
      _scheduleRootLiveprogStatusProbe(mc: id.startsWith('liveprogmc.'));
    }
  }

  /// A-04/A-05：Root 模式 HRIR profile 下发（序列化格式见
  /// [HrtfProfile.toRootPayload] 与 HAL AuradspEngine::setNamedParam）。
  Future<void> _routeHrtfToRootEffect(Map m) async {
    final gen = m['gen'];
    if (m['cmd'] == 'hrtfClear') {
      final ok = await rootEffect.setParam(
          'spatial.hrtf.profile', const <int>[]);
      if (_disposed) return;
      _onHrtfStatus({
        'gen': gen,
        'count': 0,
        'taps': 0,
        'error': ok ? '' : 'hrtf_root_failed',
      });
      return;
    }
    final dirs = m['dirs'];
    final left = m['left'];
    final right = m['right'];
    final count = (m['count'] as num?)?.toInt() ?? 0;
    final taps = (m['taps'] as num?)?.toInt() ?? 0;
    final rate = (m['rate'] as num?)?.toInt() ?? 0;
    if (dirs is! Float32List ||
        left is! Float32List ||
        right is! Float32List ||
        hrtfPayloadShapeError(
              dirs: dirs,
              left: left,
              right: right,
              count: count,
              taps: taps,
            ) !=
            null) {
      _onHrtfStatus({
        'gen': gen,
        'error': 'hrtf_shape',
        'detail': 'root payload shape mismatch',
      });
      return;
    }
    final profile = HrtfProfile(
      name: '',
      sampleRate: rate,
      taps: taps,
      dirs: dirs,
      left: left,
      right: right,
    );
    final ok = await rootEffect.setParam(
        'spatial.hrtf.profile', profile.toRootPayload());
    if (_disposed) return;
    _onHrtfStatus({
      'gen': gen,
      'count': count,
      'taps': taps,
      'error': ok ? '' : 'hrtf_root_failed',
    });
  }

  /// A-04/A-05：Root 模式文件型效果没有 isolate 的 paramResult/getParams
  /// 回读，直接向 HAL 读引擎 `convolver.ready` / `ddc.ready`，避免卡片
  /// 永远停在「未加载」或谎报就绪。
  Future<void> _probeRootFileReady() async {
    if (!rootEffectAttached) return;
    final conv = await rootEffect.getParam('convolver.ready', 4);
    final ddc = await rootEffect.getParam('ddc.ready', 4);
    if (_disposed || !rootEffectAttached) return;
    var changed = false;
    if (conv != null && conv.length >= 4) {
      final ready =
          ByteData.sublistView(conv).getInt32(0, Endian.little) != 0;
      if (convReady != ready) {
        convReady = ready;
        changed = true;
      }
    }
    if (ddc != null && ddc.length >= 4) {
      final ready = ByteData.sublistView(ddc).getInt32(0, Endian.little) != 0;
      if (ddcReady != ready) {
        ddcReady = ready;
        changed = true;
      }
    }
    if (changed) _notifyUi();
  }

  // ---- 命令下发 ----

  /// 2026-12-21（延迟修复）：这些参数会改变组件延迟；变化时清掉该组件的
  /// “实测值”，让卡片徽标重新测（总延迟不依赖实测，见 state.dart）。
  /// 只登记真正影响算法延迟的 id，避免拖动无关滑块触发重测。
  static const Map<String, Set<String>> kLatencyInvalidationByParam = {
    'comp.enable': {'comp'},
    'comp.tfresolution': {'comp'},
    'comp.mode': {'comp'},
    'haas.enable': {'haas'},
    'haas.delay': {'haas'},
    'limiter.enable': {'limiter'},
    'limiter.lookahead': {'limiter'},
    'convolver.enable': {'convolver'},
    'convolver.ir.path': {'convolver'},
    'convolver.clear': {'convolver'},
    'ddc.enable': {'ddc'},
    'ddc.load': {'ddc'},
    'arbmag.enable': {'arbmag'},
    'arbmag.string': {'arbmag'},
    'tube.enable': {'tube'},
    'tube.oversample': {'tube'},
    'tube.mix': {'tube'},
    'tube.channels': {'tube'},
    'bass.enable': {'bass'},
    'bass.oversample': {'bass'},
    'bass.harmonics': {'bass'},
    'bass.harmonicblend': {'bass'},
    'exciter.enable': {'exciter'},
    'exciter.oversample': {'exciter'},
    'exciter.amount': {'exciter'},
    'exciter.channels': {'exciter'},
    'reverb.preset': {'reverb'},
    'freeverb.enable': {'reverb'},
    // RV22-APP-10：spatial 三参改变 comp/tube 工作率，失效须连带；
    // crossfeed.enable 与 comp.channels 此前缺映射，实测长期覆盖
    // 引擎表（关 crossfeed 仍显旧实测）。
    'spatial.enable': {'spatial', 'comp', 'tube'},
    'spatial.binaural': {'spatial', 'comp', 'tube'},
    'spatial.output': {'spatial', 'comp', 'tube'},
    'crossfeed.enable': {'crossfeed'},
    'comp.channels': {'comp'},
    'channels.mode': {'comp', 'tube', 'spatial', 'reverb'},
    'channels.count': {'comp', 'tube', 'spatial', 'reverb'},
    'channels.layout': {'comp', 'tube', 'spatial', 'reverb'},
    'shelf.enable': {'bass_shaping'},
    'bassmono.enable': {'bass_shaping'},
  };

  /// 清掉受影响组件的 measured；返回是否真的清过（供调用方合并通知）。
  bool _invalidateLatencyMeasurements(String id) {
    final comps = kLatencyInvalidationByParam[id];
    if (comps == null) return false;
    var changed = false;
    for (final c in comps) {
      _latencyEpoch[c] = (_latencyEpoch[c] ?? 0) + 1;
      if (_measuredLatencyMs.remove(c) != null) changed = true;
    }
    return changed;
  }

  void setInt(String id, int v) {
    // 全面复审 S3（UI-1）：链页 stage 开关经 setInt 开卷积的路径
    // 同样受文件型拦截（仅开启方向、仅两 id 命中）。
    if (v != 0 && fileEffectGateBlocks(id, true)) {
      _notifyUi();
      return;
    }
    if (id == 'channels.mode') {
      // X-8：引擎 channels.mode 仅接受 0..1，下发前先 clamp，防非法值下发与淤积
      v = v.clamp(0, 1);
      // 布局恒为 0（5.1.2 已移除）：任何入口（含 UI 分段控件直接 setInt）
      // 都不得让 layout 停在非 0，否则会留下 UI 与引擎的布局分叉。
      if (channelsLayout != 0) {
        setChannelsLayout(0);
      }
    } else if (id == 'channels.countMode') {
      v = v.clamp(0, 1);
    }
    _mirror(id, v.toDouble());
    _markSent(id);
    _invalidateLatencyMeasurements(id);
    _notifyUi();
    send({'cmd': 'setParam', 'id': id, 'value': v, 'isFloat': false});
    scheduleAutoSave();
  }

  void setFloat(String id, double v) {
    _mirror(id, v);
    _markSent(id);
    _invalidateLatencyMeasurements(id);
    _notifyUi();
    send({'cmd': 'setParam', 'id': id, 'value': v, 'isFloat': true});
    scheduleAutoSave();
  }

  void setStringParam(String id, String text) {
    send({'cmd': 'setParamStr', 'id': id, 'text': text});
    if (_invalidateLatencyMeasurements(id)) _notifyUi();
    scheduleAutoSave();
  }

  // ---- 强类型参数访问 ----

  /// 强类型通用参数读取
  ///
  /// 2026-10-19 修复：**getter（model 字段）是唯一真相**。旧实现先查
  /// `_paramValues` 自填充缓存——但会话恢复（PresetLibrary.postApply）、
  /// readback 对账、resetStereoBand 等路径全是**字段直写**，不经过缓存，
  /// 于是 UI（ParamSlider→getParam）在字段已更新后仍读到陈旧缓存值
  /// （用户实测：立体声分带滑块显示 0%，而"归位默认"按钮走 setParam
  /// 恰好同步刷缓存才显示正确——同一数值两条显示链路互相打架）。
  /// 缓存仅保留镜像写入（供 getParamById 未注册回退与诊断），不再参与读取。
  T getParam<T>(ParamSpec<T> spec) {
    final current = spec.read(this);
    _paramValues[spec.id] = current;
    return current;
  }

  /// 当前模式能力（Part I ModeCaps）：功能层只问能力。
  ModeCaps get modeCaps => AudioModes.capsFor(audioMode);

  /// 文件型效果在 APO 模式的拦截守卫（全面复审 S3，UI-1）：
  /// setParam 的内联拦截只覆盖走 setParam 的入口，卡片开关与链页
  /// stage 开关直调强类型 setter / setInt 曾全部绕过——sysapo 下
  /// 点开卷积/DDC 不弹拦截、开关照常亮起、影子引擎照常加载文件，
  /// 而 APO 实际处理毫无变化（违业主裁定）。汇聚点共用本守卫：
  /// 仅拦截「开启」方向，关闭恒放行（进 APO 模式的自动关闭走
  /// setter 关方向，不受影响）。
  bool fileEffectGateBlocks(String id, bool turningOn) {
    if (!turningOn) return false;
    if (modeCaps.fileEffects) return false;
    if (!kApoFileEffectEnables.contains(id)) return false;
    postNotice(
      l10n.noticeFileEffectUnavailableApo,
      level: NoticeLevel.warning
    );
    return true;
  }

  /// 强类型通用参数设值
  void setParam<T>(ParamSpec<T> spec, T value, {bool notify = true}) {
    if (!modeCaps.fileEffects &&
        kApoFileEffectEnables.contains(spec.id) &&
        (value == true || (value is num && value != 0))) {
      postNotice(
        l10n.noticeFileEffectUnavailableApo,
        level: NoticeLevel.warning,
      );
      if (notify) _notifyUi();
      return;
    }
    final clamped = spec.clamp(value);
    _paramValues[spec.id] = clamped;
    spec.write(this, clamped);
    if (notify) _notifyUi();
  }

  /// 按参数 ID 通用读取
  dynamic getParamById(String id) {
    final spec = ParamRegistry.byId[id];
    if (spec != null) return getParam(spec);
    return _paramValues[id];
  }

  /// B-3（B1）：未建模的镜像型参数读取（channels spec.getter 用）。
  /// 引擎为唯一真相；所有写路径（setInt/preset/session）都同步 _paramValues。
  int mirrorInt(String id, int fallback) {
    final v = _paramValues[id];
    if (v is int) return v;
    if (v is num) return v.toInt();
    return fallback;
  }

  /// 浮点镜像型参数读取（未在 ParamRegistry 单独建模的逐声道补偿等用）
  double mirrorFloat(String id, double fallback) {
    final v = _paramValues[id];
    if (v is double) return v;
    if (v is num) return v.toDouble();
    return fallback;
  }

  /// 按参数 ID 通用设值
  void setParamById(String id, dynamic value, {bool notify = true}) {
    final spec = ParamRegistry.byId[id];
    if (spec != null) {
      setParam(spec, spec.cast(value), notify: notify);
    } else {
      _paramValues[id] = value;
      if (value is num) {
        setFloat(id, value.toDouble());
      } else if (value is bool) {
        setInt(id, value ? 1 : 0);
      } else if (value is String) {
        send({'cmd': 'setParamStr', 'id': id, 'text': value});
      }
      if (notify) _notifyUi();
    }
  }

  /// 检查某处理节是否处于激活状态（用于自绑定组件 enabled 联动）
  bool isSectionEnabled(String section) {
    if (section == 'input' || section == 'routing') return true;
    if (section == 'post') return true;
    if (section == 'shelf') return shelfOn;
    if (section == 'bassmono') return bassmonoOn;
    if (section == 'bass_shaping') return bassShapingOn;
    return isStageEnabled(section);
  }

  /// 就绪后补发暂存的参数（2026-12-07）。
  ///
  /// 逐条走 [send]：此时 `_toIso` 已就绪，会正常进入 paramSent 并等待 ack。
  /// 补发后清空队列——isolate 重启会重新走一遍 isoReady，届时的队列是
  /// 重启期间新产生的丢包，不含本批。
  void _flushPreReadyParams() {
    // APP1-17：插件命令先按 FIFO 补发（与参数暂存相互独立，
    // 参数队列为空时也要发）。
    if (_preReadyCommandQueue.isNotEmpty) {
      final cmds = List<Map<String, dynamic>>.from(_preReadyCommandQueue);
      _preReadyCommandQueue.clear();
      for (final c in cmds) {
        send(c);
      }
    }
    if (_preReadyParamQueue.isEmpty) return;
    final pending = Map<String, Map<String, dynamic>>.from(_preReadyParamQueue);
    _preReadyParamQueue.clear();
    DebugTrace.instance.event(
      'param',
      'flush.pre_ready',
      data: {'count': pending.length},
    );
    var skipped = 0;
    for (final entry in pending.entries) {
      // 跳过就绪流程自己会重放的 id：再发一次就是重复（实测
      // channels.count 被发两遍，asio_virtual_channels 断言当场红）。
      if (isReplayedOnReady(
        entry.key,
        autoRestoreSession: config.autoRestoreSession,
      )) {
        skipped++;
        continue;
      }
      send(entry.value);
    }
    if (skipped > 0) {
      DebugTrace.instance.event(
        'param',
        'flush.pre_ready.skip',
        data: {'count': skipped},
      );
    }
  }

  /// 该参数是否已由就绪流程自己重放（不该再补发）。
  ///
  /// 清单对应 state_events 的 isoReady / ready 分支：channels.* 由
  /// _sendChCap 按模式能力重发，viz.* 由 setVizGeneration / setVizSuspended
  /// 重放。其余（bass / convolver / ddc / eq / crossfeed …）没有任何其他
  /// 重放路径——正是这次静默丢失的那批，必须补发。
  bool isReplayedOnReady(String id, {required bool autoRestoreSession}) {
    if (id == 'channels.count' ||
        id == 'channels.upmix_fill' ||
        id == 'channels.countMode' ||
        id == 'channels.layout') {
      // 自动恢复关闭时 ready 不调用 replaySessionToEngine；若仍跳过，
      // 这些项在启动窗口内的手动修改就没有任何补发路径。
      return autoRestoreSession;
    }
    return id.startsWith('viz.');
  }

  void _markSent(String id) {
    _pendingSentAt[id] = DateTime.now().millisecondsSinceEpoch;
  }

  // ---- 乐观镜像 ----

  /// 乐观镜像；被守卫拒绝时由 EventBanner 明示，引擎 params/state 纠正
  void _mirror(String id, double v) {
    _paramValues[id] = v;
    switch (id) {
      case 'bass.enable':
        bassOn = v != 0;
        break;
      case 'bass.gain':
        bassGain = v;
        break;
      case 'reverb.preset':
        final p = v.toInt();
        reverbPreset = (p == 0) ? kReverbCuratedPresets.first : p;
        break;
      case 'reverb.predelay':
        reverbPredelay = v;
        break;
      case 'reverb.lfe':
        reverbLfe = v != 0;
        break;
      case 'reverb.engine':
        reverbEngine = v.toInt();
        break;
      case 'stereo.mix':
        // UI 刻度 0..1 → 存显示值；引擎侧收到 v * stereoWidenMax
        stereoMix = (v / stereoWidenMax).clamp(0.0, 1.0);
        // 总滑块语义 = 回统一模式（引擎侧同时清 vendor bandMixUsed），
        // UI 镜像必须同步清，否则会一直显示"分带生效中"而造成与主滑块冲突
        stereoBandUsed = false;
        break;
      case 'eq.enable':
        eqOn = v != 0;
        break;
      case 'post.gain':
        postGain = v;
        break;
      case 'input.gain':
        inputGain = v;
        break;
      case 'input.balance.1':
        inputBalanceL = v;
        break;
      case 'input.balance.2':
        inputBalanceR = v;
        break;
      case 'limiter.enable':
        limiterOn = v != 0;
        break;
      case 'channels.mode':
        // 引擎只接受 0=矩阵下混 / 1=离散逐声道（set_channels_mode 拒收其它值，
        // 且 setInt 的乐观镜像不回滚）。历史 UI 曾有非法的 2（"7.1"）档位，
        // 会淤积在镜像与自动保存里——此处 clamp 保证镜像即引擎真相。
        channelsMode = v.toInt().clamp(0, 1);
        break;
      case 'channels.upmix_fill':
        channelsUpmixFill = v.toInt().clamp(0, 1);
        break;
      case 'channels.countMode':
        channelsCountMode = v.toInt().clamp(0, 1);
        break;
      case 'channels.count':
        final c = v.toInt();
        if (c == 2 || c == 4 || c == 6 || c == 8) {
          channelsCount = c;
        }
        break;
      case 'tube.enable':
        tubeOn = v != 0;
        break;
      case 'tube.style':
        tubeStyle = v.toInt().clamp(0, 2);
        break;
      case 'tube.mix':
        tubeMix = v.clamp(0.0, 1.0);
        break;
      case 'tube.compensation':
        tubeCompensation = v.clamp(-12.0, 12.0);
        break;
      case 'crossfeed.enable':
        xfeedOn = v != 0;
        break;
      case 'crossfeed.mode':
        xfeedMode = v.toInt();
        if (xfeedMode == 0) {
          xfeedFcut = 700.0;
          xfeedFeed = 4.5;
        } else if (xfeedMode == 1) {
          xfeedFcut = 700.0;
          xfeedFeed = 6.0;
        } else if (xfeedMode == 2) {
          xfeedFcut = 650.0;
          xfeedFeed = 9.5;
        }
        break;
      case 'crossfeed.fcut':
        xfeedFcut = v;
        break;
      case 'crossfeed.feed':
        xfeedFeed = v;
        break;
      default:
        // 注意：这里必须用 raw string 里的裸 $ 收尾。写成 r'...\$' 是
        // 反斜杠+美元，在 ECMAScript 正则里是 IdentityEscape，匹配**字面 $ 字符**，
        // 于是 'stereo.band1' 永远不匹配 → 分带镜像与 stereoBandUsed 全程失效
        // （下方 liveprog.param 同类写法即为正确示范）。
        final mb = RegExp(r'^stereo\.band([1-5])$').firstMatch(id);
        if (mb != null) {
          stereoBands[int.parse(mb.group(1)!) - 1] = v.clamp(0.0, 1.0);
          stereoBandUsed = true;
          break;
        }
        if (id == ParamId.convMix) {
          convMix = v;
          break;
        }
        if (id == ParamId.ddcEnable) {
          ddcOn = v != 0;
          break;
        }
        if (id == ParamId.ddcReady) {
          ddcReady = v != 0;
          break;
        }
        if (id == ParamId.shelfEnable) {
          shelfOn = v != 0;
          break;
        }
        if (id == ParamId.shelfFreq) {
          shelfFreq = v.clamp(40.0, 400.0);
          break;
        }
        if (id == ParamId.shelfGain) {
          shelfGain = v;
          break;
        }
        if (id == ParamId.bassmonoEnable) {
          bassmonoOn = v != 0;
          break;
        }
        if (id == ParamId.bassmonoFreq) {
          bassmonoFreq = v;
          break;
        }
        if (id == ParamId.bassmonoPairs) {
          bassmonoPairs = v.toInt().clamp(0, 15);
          break;
        }
        if (id == ParamId.bassmonoMerge) {
          bassmonoMerge = v.toInt().clamp(0, 1);
          break;
        }
        if (id == ParamId.haasEnable) {
          haasOn = v != 0;
          break;
        }
        if (id == ParamId.haasDelay) {
          haasDelayMs = v;
          break;
        }
        if (id == ParamId.haasMix) {
          haasMix = v;
          break;
        }
        if (id == ParamId.haasSide) {
          haasSide = v != 0 ? 1 : 0;
          break;
        }
        if (id == ParamId.spatialEnable) {
          spatialOn = v != 0;
          break;
        }
        if (id == ParamId.spatialStyle) {
          spatialStyle = v.toInt().clamp(0, 3);
          break;
        }
        if (id == ParamId.spatialRoom) {
          spatialRoom = (v * 10000.0).round() / 10000.0;
          break;
        }
        if (id == ParamId.spatialWidth) {
          spatialWidth = (v * 10000.0).round() / 10000.0;
          break;
        }
        if (id == ParamId.spatialCenter) {
          spatialCenter = (v * 10000.0).round() / 10000.0;
          break;
        }
        if (id == ParamId.spatialOutGain) {
          spatialOutGain = v;
          break;
        }
        if (id == ParamId.spatialAutoGain) {
          spatialAutoGain = v != 0;
          break;
        }
        if (id == ParamId.spatialMix) {
          spatialMix = v;
          break;
        }
        if (id == ParamId.spatialElevation) {
          spatialElevation = v;
          break;
        }
        if (id == ParamId.spatialBinaural) {
          spatialBinaural = v != 0;
          break;
        }
        if (id == ParamId.spatialOutput) {
          spatialOutput = v.toInt().clamp(0, 2);
          break;
        }
        if (id == ParamId.spatialHeadAzim) {
          spatialHeadAzim = v;
          break;
        }
        if (id == ParamId.spatialHeadTrack) {
          spatialHeadTrack = v != 0;
          break;
        }
        if (id == ParamId.spatialHeadPitch) {
          spatialHeadPitch = v;
          break;
        }
        if (id == ParamId.spatialHeadRoll) {
          spatialHeadRoll = v;
          break;
        }
        if (id == ParamId.spatialDistance) {
          spatialDistance = v;
          break;
        }
        if (id == ParamId.spatialLateSend) {
          spatialLateSend = v;
          break;
        }
        if (id == ParamId.spatialHrtf) {
          spatialHrtf = v != 0;
          break;
        }
        if (id == ParamId.spatialMotion) {
          spatialMotion = v.toInt().clamp(0, 2);
          break;
        }
        if (id == ParamId.spatialMotionSpeed) {
          spatialMotionSpeed = v;
          break;
        }
        if (id == ParamId.channelsLayout) {
          // 5.1.2 已移除：任何写入都归一到 legacy 7.1。
          channelsLayout = 0;
          break;
        }
        if (id == ParamId.exciterEnable) {
          exciterOn = v != 0;
          break;
        }
        if (id == ParamId.exciterAmount) {
          exciterAmount = v;
          break;
        }
        if (id == ParamId.exciterHifreq) {
          exciterHifreq = v;
          break;
        }
        if (id == ParamId.bassOutGain) {
          bassOutputGain = v;
          break;
        }
        if (id == ParamId.bassAutoGain) {
          bassAutoGain = v != 0;
          break;
        }
        if (id == ParamId.eqOutGain) {
          eqOutputGain = v;
          break;
        }
        if (id == ParamId.eqAutoGain) {
          eqAutoGain = v != 0;
          break;
        }
        if (id == ParamId.tubeOutGain) {
          tubeOutputGain = v;
          break;
        }
        if (id == ParamId.tubeAutoGain) {
          tubeAutoGain = v != 0;
          break;
        }
        if (id == ParamId.compOutGain) {
          compOutputGain = v;
          break;
        }
        if (id == ParamId.compAutoGain) {
          compAutoGain = v != 0;
          break;
        }
        if (id == ParamId.compMode) {
          compMode = v.toInt();
          break;
        }
        if (id == ParamId.reverbOutGain) {
          reverbOutputGain = v;
          break;
        }
        if (id == ParamId.reverbAutoGain) {
          reverbAutoGain = v != 0;
          break;
        }
        if (id == ParamId.gateEnable) {
          gateOn = v != 0;
          break;
        }
        if (id == ParamId.gateThreshold) {
          gateThreshold = v;
          break;
        }
        if (id == ParamId.gateAttack) {
          gateAttackMs = v;
          break;
        }
        if (id == ParamId.gateRelease) {
          gateReleaseMs = v;
          break;
        }
        if (id == ParamId.gateAutoGain) {
          gateAutoGain = v != 0;
          break;
        }
        if (id == ParamId.deesserEnable) {
          deesserOn = v != 0;
          break;
        }
        if (id == ParamId.deesserFreq) {
          deesserFreq = v;
          break;
        }
        if (id == ParamId.deesserThreshold) {
          deesserThreshold = v;
          break;
        }
        if (id == ParamId.loudnessEnable) {
          loudnessOn = v != 0;
          break;
        }
        if (id == ParamId.loudnessAmount) {
          loudnessAmount = v;
          break;
        }
        if (id == ParamId.bassHarmonics) {
          bassHarmonics = v;
          break;
        }
        if (id == ParamId.bassHarmonicBlend) {
          bassHarmonicBlend = v;
          break;
        }
        if (id == ParamId.bassSubFreq) {
          bassSubFloor = v;
          break;
        }
        if (id == ParamId.bassCutoffF) {
          bassCutoff = v;
          break;
        }
        if (id == ParamId.filterEnable) {
          filterOn = v != 0;
          break;
        }
        if (id == ParamId.filterType) {
          filterType = v.toInt().clamp(0, 2);
          break;
        }
        if (id == ParamId.filterFreq) {
          filterFreq = v;
          break;
        }
        if (id == ParamId.filterQ) {
          filterQ = v;
          break;
        }
        if (id == ParamId.deesserAmount) {
          deesserAmount = v;
          break;
        }
        if (id == ParamId.dyneqEnable) {
          dyneqOn = v != 0;
          break;
        }
        if (id == ParamId.dyneqAttack) {
          dyneqAttackMs = v;
          break;
        }
        if (id == ParamId.dyneqRelease) {
          dyneqReleaseMs = v;
          break;
        }
        if (id == ParamId.dyneqLowEnable) {
          dyneqLowOn = v != 0;
          break;
        }
        if (id == ParamId.dyneqLowFreq) {
          dyneqLowFreq = v;
          break;
        }
        if (id == ParamId.dyneqLowQ) {
          dyneqLowQ = v;
          break;
        }
        if (id == ParamId.dyneqLowGain) {
          dyneqLowGain = v;
          break;
        }
        if (id == ParamId.dyneqLowRange) {
          dyneqLowRange = v;
          break;
        }
        if (id == ParamId.dyneqLowThreshold) {
          dyneqLowThreshold = v;
          break;
        }
        if (id == ParamId.dyneqMidEnable) {
          dyneqMidOn = v != 0;
          break;
        }
        if (id == ParamId.dyneqMidFreq) {
          dyneqMidFreq = v;
          break;
        }
        if (id == ParamId.dyneqMidQ) {
          dyneqMidQ = v;
          break;
        }
        if (id == ParamId.dyneqMidGain) {
          dyneqMidGain = v;
          break;
        }
        if (id == ParamId.dyneqMidRange) {
          dyneqMidRange = v;
          break;
        }
        if (id == ParamId.dyneqMidThreshold) {
          dyneqMidThreshold = v;
          break;
        }
        if (id == ParamId.dyneqHighEnable) {
          dyneqHighOn = v != 0;
          break;
        }
        if (id == ParamId.dyneqHighFreq) {
          dyneqHighFreq = v;
          break;
        }
        if (id == ParamId.dyneqHighQ) {
          dyneqHighQ = v;
          break;
        }
        if (id == ParamId.dyneqHighGain) {
          dyneqHighGain = v;
          break;
        }
        if (id == ParamId.dyneqHighRange) {
          dyneqHighRange = v;
          break;
        }
        if (id == ParamId.gateHysteresis) {
          gateHysteresis = v;
          break;
        }
        if (id == ParamId.gateRange) {
          gateRange = v;
          break;
        }
        if (id == ParamId.gateHoldMs) {
          gateHoldMs = v;
          break;
        }
        if (id == ParamId.exciterOversample) {
          exciterOversample = v != 0;
          break;
        }
        if (id == ParamId.tubeOversample) {
          tubeOversample = v != 0;
          break;
        }
        if (id == ParamId.limiterRelease) {
          limiterReleaseMs = v;
          break;
        }
        if (id == ParamId.limiterThreshold) {
          limiterThreshold = v;
          break;
        }
        if (id == ParamId.limiterLink) {
          limiterLink = v != 0;
          break;
        }
        if (id == ParamId.limiterLookahead) {
          limiterLookahead = v != 0;
          invalidateMeasuredLatency('limiter');
          break;
        }
        if (id == ParamId.dyneqB1Attack) {
          dyneqB1Attack = v;
          break;
        }
        if (id == ParamId.dyneqB1Release) {
          dyneqB1Release = v;
          break;
        }
        if (id == ParamId.dyneqB2Attack) {
          dyneqB2Attack = v;
          break;
        }
        if (id == ParamId.dyneqB2Release) {
          dyneqB2Release = v;
          break;
        }
        if (id == ParamId.dyneqB3Attack) {
          dyneqB3Attack = v;
          break;
        }
        if (id == ParamId.dyneqB3Release) {
          dyneqB3Release = v;
          break;
        }
        if (id == ParamId.fvDecay) {
          fvDecay = v;
          break;
        }
        if (id == ParamId.fvDamp) {
          fvDamp = v;
          break;
        }
        if (id == ParamId.fvWet) {
          fvWet = v;
          break;
        }
        if (id == ParamId.fvDry) {
          fvDry = v;
          break;
        }
        // [PATCHED-AuraDSP P-032] 补 freeverb.roomsize / width 的镜像：
        // 这两个参数此前既没在 _mirror 里登记、也没在 selectReverbPreset
        // 里下发 → 模型字段与 _paramValues 缓存、引擎真值三者脱节。
        if (id == 'freeverb.roomsize') {
          fvRoomSize = v;
          break;
        }
        if (id == 'freeverb.width') {
          fvWidth = v;
          break;
        }
        // [PATCHED-AuraDSP P-032] bass.mode 镜像：引擎 hook 会应用模式配方；
        // 会话/预设回放先发 mode，再发显式谐波值，保存值最终获胜。
        if (id == 'bass.mode') {
          bassMode = v.round();
          break;
        }
        if (id == ParamId.compEnable) {
          compOn = v != 0;
          break;
        }
        if (id == ParamId.compGranularity) {
          compGranularity = v.toInt();
          break;
        }
        if (id == ParamId.compTfresolution) {
          compTfresolution = v.toInt();
          invalidateMeasuredLatency('comp');
          break;
        }
        if (id == ParamId.compThreshold) {
          compThreshold = v;
          break;
        }
        if (id == ParamId.compRatio) {
          compRatio = v;
          break;
        }
        if (id == ParamId.compKnee) {
          compKnee = v;
          break;
        }
        if (id == ParamId.compMix) {
          compMix = v;
          break;
        }
        if (id == ParamId.compAttack) {
          compAttack = v;
          break;
        }
        if (id == ParamId.compRelease) {
          compRelease = v;
          break;
        }
        if (id == ParamId.compScHpf) {
          compScHpf = v;
          break;
        }
        if (id.startsWith('comp.freq')) {
          final idx = int.tryParse(id.replaceFirst('comp.freq', ''));
          if (idx != null && idx >= 1 && idx <= 7) {
            compFreqs[idx - 1] = v;
            break;
          }
        }
        if (id.startsWith('comp.gain')) {
          final idx = int.tryParse(id.replaceFirst('comp.gain', ''));
          if (idx != null && idx >= 1 && idx <= 7) {
            compGains[idx - 1] = v;
            break;
          }
        }
        if (id == ParamId.arbmagEnable) {
          arbmagOn = v != 0;
          break;
        }
        if (id == ParamId.arbmagReady) {
          arbmagReady = v != 0;
          break;
        }
        if (id == ParamId.arbmagOutGain) {
          arbmagOutputGain = v;
          break;
        }
        if (id == ParamId.arbmagAutoGain) {
          arbmagAutoGain = v != 0;
          break;
        }
        final m = RegExp(r'^liveprog\.param([1-9]|[1-5][0-9]|6[0-4])$')
            .firstMatch(id);
        if (m != null) {
          final idx = int.parse(m.group(1)!);
          lpSliderValues[idx] = v;
          if (idx <= 8) lpParams[idx - 1] = v;
          break;
        }
        final mmc = RegExp(r'^liveprogmc\.param([1-9]|[1-5][0-9]|6[0-4])$')
            .firstMatch(id);
        if (mmc != null) {
          final idx = int.parse(mmc.group(1)!);
          lpMcSliderValues[idx] = v;
          if (idx <= 8) lpMcParams[idx - 1] = v;
        }
    }
  }

  // ---- isolate 生命周期 ----

  void _cancelConnectTimers() {
    _connectTimer?.cancel();
    _connectTimer = null;
    _connectRetryTimer?.cancel();
    _connectRetryTimer = null;
  }

  void _resetConnectWatchdog() {
    _cancelConnectTimers();
    _connectRetry.reset();
  }

  /// RV27-A-05：ready 到达只停连接计时并记时刻，不清零退避计数——
  /// ready 后稳定窗口内崩溃仍属同一失败链，计数继续累积直至耗尽
  /// 转 fatal；稳定满窗口后的崩溃由 noteExitAfterReady 清零重计。
  void _onConnectReady() {
    _cancelConnectTimers();
    _connectRetry.noteReady(DateTime.now());
  }

  void _armConnectWatchdog(int token) {
    _connectTimer?.cancel();
    _connectTimer = Timer(EngineConnectRetry.timeout, () {
      _connectTimer = null;
      _onConnectTimeout(token);
    });
  }

  void _onConnectTimeout(int token) {
    if (_disposed || token != _spawnSeq || conn != EngineConn.connecting) {
      return;
    }
    _handleConnectFailure(
      token,
      'timeout after ${EngineConnectRetry.timeout.inSeconds}s',
    );
  }

  void _handleConnectFailure(int token, String reason) {
    if (_disposed || token != _spawnSeq || conn != EngineConn.connecting) {
      return;
    }
    _connectTimer?.cancel();
    _connectTimer = null;
    final delay = _connectRetry.nextDelay();
    if (delay == null) {
      _connectRetryTimer?.cancel();
      _connectRetryTimer = null;
      fatalMsg =
          'engine connect failed after '
          '${EngineConnectRetry.retryDelays.length} retries: $reason';
      setConn(EngineConn.fatal);
      _cleanupIsolateHandles(invalidateSpawn: true);
      _notifyUi();
      dbgLog('isolate connect failed permanently: $reason');
      return;
    }
    dbgLog(
      'isolate connect failed ($reason); retry '
      '${_connectRetry.attempts}/${EngineConnectRetry.retryDelays.length} '
      'in ${delay.inSeconds}s',
    );
    _connectRetryTimer?.cancel();
    _connectRetryTimer = Timer(delay, () {
      _connectRetryTimer = null;
      if (_disposed || token != _spawnSeq || conn != EngineConn.connecting) {
        return;
      }
      _restartIsolate(resetConnectRetry: false);
    });
  }

  void _cleanupIsolateHandles({bool invalidateSpawn = false}) {
    final iso = _iso;
    final from = _fromIso;
    _iso = null;
    _toIso = null;
    _fromIso = null;
    _spawnSettled = null;
    if (invalidateSpawn) _spawnSeq++;
    try {
      from?.close();
    } catch (e, st) {
      swallow(e, st);
    }
    if (iso != null) {
      try {
        iso.kill(priority: Isolate.immediate);
      } catch (e, st) {
        swallow(e, st);
      }
    }
  }

  void _onIsolateExit(int token) {
    if (_disposed || token != _spawnSeq) return;
    if (conn == EngineConn.connecting) {
      _cleanupIsolateHandles();
      _handleConnectFailure(token, 'isolate exited before ready');
      return;
    }
    dbgLog('audio isolate exited unexpectedly (conn=$conn)');
    if (conn == EngineConn.ready) {
      _cleanupIsolateHandles();
      setConn(EngineConn.connecting);
      // RV27-A-05：稳定窗口内崩溃保留退避计数，防 ready 清零绕过上限。
      _connectRetry.noteExitAfterReady(DateTime.now());
      _handleConnectFailure(token, 'isolate exited after ready');
      return;
    }
    _cancelConnectTimers();
    _cleanupIsolateHandles(invalidateSpawn: true);
  }

  void _spawn() {
    if (_disposed) return;
    _cancelConnectTimers();
    setConn(EngineConn.connecting);
    isolateSpawnSampleRate = config.sampleRate; // ENG-2：生成率锚点
    _notifyUi();
    final port = ReceivePort();
    _fromIso = port;
    // R8（2026-12-06 审查）：spawn 是异步的，回调必须核对代际。旧实现只查
    // _disposed，重启窗口里迟到的实例会直接覆盖 _iso——旧实例仍持有引擎与
    // 音频泵继续跑，后续 stop/消息却指向新实例。
    // 把 config 里真正被引擎消费的字段随 isolate 一起传下去。
    // 此前这些字段只被序列化到 config.json，生产代码从不读取（改配置零效果）。
    final token = ++_spawnSeq;
    _armConnectWatchdog(token);
    final spawned = Isolate.spawn(audioIsolateMain, {
      'toMain': port.sendPort,
      'maxBlockFrames': config.maxBlockFrames,
      'vizFps': config.vizFps,
      'sampleRate': config.sampleRate,
      'vizFftSize': config.vizFftSize,
      'maxIrDurationSeconds': config.maxIrDurationSeconds,
      'maxFileSizeMb': config.maxFileSizeMb,
      'linuxAudioBackend': config.linuxAudioBackend,
      'alsaOutputDevice': config.alsaOutputDevice,
      'alsaCaptureDevice': config.alsaCaptureDevice,
      // LNX-REV-02：用户选定的 Pulse 输出 sink（'' = 跟随默认）；
      // isolate 生成时定死初始绑定，运行中改选走 linuxreopen。
      'linuxOutputSink': config.linuxOutputSink,
      'debugMode': config.debugMode,
      // Linux 输出流初始协商宽（状态层能力值，与 _capabilityChForMode
      // 同一口径）。isolate 生成时定死（改它须重启 isolate，与后端切换
      // 同路径）；0 = 未指定（跟随默认/未选定），PulseAudioOut 先探
      // 默认 sink 开流，管线建成后输出流随引擎宽跟随重开（2026-12-09）。
      'channelsCapability': _capabilityChForMode() ?? 0,
    });
    _spawnSettled = spawned
        .then((iso) {
          // dispose 之后、或已有更新一代 spawn：立即杀掉，绝不写 _iso。
          // 每个实例有自己的 ReceivePort，旧端口的消息不会串到新会话。
          if (_disposed || token != _spawnSeq) {
            iso.kill(priority: Isolate.immediate);
            return;
          }
          _iso = iso;
          try {
            iso.addOnExitListener(
              port.sendPort,
              response: {'evt': '_isoExit', 'token': token},
            );
          } catch (e, st) {
            swallow(e, st);
          }
        })
        .catchError((Object e, StackTrace st) {
          // spawn 失败不得变成未处理异步错误；交给连接看门狗退避重试。
          swallow(e, st);
          _handleConnectFailure(token, 'spawn failed: $e');
        });
    port.listen(_onMessage);
    if (!_trayVisibilitySubscribed) {
      _trayVisibilitySubscribed = true;
      window.visibleListenable.addListener(_onWindowVisibilityChanged);
    }
  }

  void _onWindowVisibilityChanged() {
    send({'cmd': 'setVizSuspended', 'value': !window.isVisible});
  }

  @visibleForTesting
  void handleMessageForTesting(dynamic raw) {
    // 旧测试夹具在 generation 字段引入前只伪造显示载荷；给缺字段的
    // fake viz 补当前代际，显式带代际的矩阵用例仍走生产严格过滤。
    if (raw is Map && raw['evt'] == 'viz' && raw['generation'] == null) {
      raw = Map<String, dynamic>.from(raw)..['generation'] = _vizGeneration;
    }
    _onMessage(raw);
  }

  void _restartIsolate({bool resetConnectRetry = true}) {
    if (resetConnectRetry) {
      _resetConnectWatchdog();
    } else {
      _cancelConnectTimers();
    }
    _advanceVizGeneration();
    // 立即作废旧 isolate 的 source 回执；不能等到 ready 再递增，否则
    // 停止/重启等待窗口里的旧失败仍可能回滚当前主状态。
    _sourceReqId++;
    final token = ++_restartToken;
    unawaited(_restartIsolateAsync(token));
  }

  Future<void> _restartIsolateAsync(int token) async {
    if (_disposed || token != _restartToken) return;
    // Android 捕获泵在 Kotlin 侧持有旧引擎句柄：isolate 换代后新引擎
    // 不会被喂音频（viz 恒空、效果器/可视化页全黑），旧引擎却仍被
    // 泵驱动出声——UI 与处理声彻底脱钩（2026-12-03 ACE6T 真机实报：
    // 引擎重启后节点仍显示"处理中"而无任何可视化）。捕获生命周期与
    // isolate 绑定：重启即以可解释的停止收尾，用户点电源重新授权即可。
    if (captureEngaged) {
      try {
        await audioCapture.stop();
      } catch (e, st) {
        swallow(e, st);
      }
      if (_disposed || token != _restartToken) return;
      captureOn = false;
      _setBypass(true);
      postNotice(l10n.noticeEngineRestarted, level: NoticeLevel.warning);
    }
    // R8：spawn 可能尚在途（首启或连接期重启）。先等它落定再决定停谁——
    // 旧实现此时读到 _iso==null 就直接再 spawn，迟到的首实例从此无人回收，
    // 两个 isolate 各持一份引擎与音频泵并行存活。
    final pending = _spawnSettled;
    if (pending != null) {
      await pending;
      if (_disposed || token != _restartToken) return;
    }
    final oldIso = _iso;
    final oldPort = _toIso;
    final oldFrom = _fromIso;
    _iso = null;
    _toIso = null;
    _fromIso = null;
    // 回读租约属于旧 isolate：重启后清 pending 并推进 rid，避免旧回包
    // 或旧 requestedAt 把新实例的 ready 全量快照误判为过期。
    _readbackPending = false;
    _readbackRequestedAt = 0;
    _readbackRequestId++;
    // 桥/链 Active 旗标随 isolate 一起复位（细审 R-D M1）：
    // 新 isolate 无任何链路，旗标陈旧会让 ready 的增量对账
    // （applyPipelineChain 以 !active 为发送条件）跳过重发，
    // 捕获链/ASIO 输入链在采样率切换、wasapiLost 自愈、
    // fatal 重试后静默死亡且 UI 仍显示 active。
    vaioActive = false;
    asioActive = false;
    vbActive = false;
    captureActive = false;
    captureNote = '';
    try {
      oldFrom?.close();
    } catch (e, st) {
      swallow(e, st);
    }
    if (oldIso != null) {
      await _stopAudioIsolate(oldIso, oldPort);
    }
    if (_disposed || token != _restartToken) return;
    setConn(EngineConn.connecting);
    playing = false; // 就绪前不画频谱；重推音源后由 setSource 恢复
    _spawn();
  }

  Future<void> _stopAudioIsolate(Isolate iso, SendPort? port) async {
    final done = Completer<void>();
    final exitPort = ReceivePort();
    exitPort.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    try {
      iso.addOnExitListener(exitPort.sendPort);
    } catch (e, st) {
      swallow(e, st);
    }
    try {
      port?.send({'cmd': 'shutdown'});
    } catch (e, st) {
      swallow(e, st);
    }
    try {
      await done.future.timeout(const Duration(milliseconds: 800));
    } catch (e, st) {
      swallow(e, st);
      try {
        iso.kill(priority: Isolate.immediate);
      } catch (e, st) {
        swallow(e, st);
      }
    } finally {
      try {
        iso.removeOnExitListener(exitPort.sendPort);
      } catch (e, st) {
        swallow(e, st);
      }
      exitPort.close();
    }
  }

  /// fatal 屏退避重启：对端独占释放前重起多少次都没用，但 VB 侧切设备/重启引擎
  /// 会顺手释放，2s 间隔探 5 次能覆盖大多数窗口；10s 还不行就留屏（用户改对端）。
  void _scheduleFatalRetry() {
    if (_fatalRetries >= 5) return;
    _fatalRetries++;
    Future.delayed(const Duration(seconds: 2), () {
      if (_disposed) return;
      if (conn != EngineConn.ready &&
          audioMode != 'vbcallback' &&
          audioMode != 'asio') {
        _restartIsolate();
        _notifyUi();
      }
    });
  }

  /// WASAPI 输出重试（降级态用户手动触发）：本质是重启 isolate 再协商一次。
  void retryWasapi() {
    wasapiError = '';
    _fatalRetries = 0;
    _restartIsolate();
    _notifyUi();
  }

  // ---- 测试钩子 / 音源 ----

  void setSource(String kind, {String? path}) {
    // ASIO 链路下测试源一律无效（第四十九轮 S3，user 裁
    // 定）：输入或输出任一端经 ASIO 时软件注入不被接受
    // （实测无声且无可视化），源起播在唯一互斥点拦截，
    // stop 永远放行。谓词以合成链为准（asioInChain，第
    // 五十轮 S2 订正——旧 audioMode 判定在输入 ASIO 拓
    // 扑下合成模式仍为 vaio、拦截落空）。
    if (kind != 'stop' && asioInChain) {
      postNotice(
        l10n.noticeAsioTestSignalInvalid,
        level: NoticeLevel.warning
      );
      return;
    }
    // Android 本地引擎没有输出设备：测试源走系统播放器直通试听
    // （2026-12-04 user 裁定）。桌面端仍走 isolate 本地渲染。
    if (_androidTestActive) {
      _setAndroidTestSource(kind, path);
      return;
    }
    // 停止/换源与后端切换同口径：source 命令携带新代际，isolate 在
    // 拆装源时同步更新；旧泵已经入队的迟到帧不得恢复频谱、PCM 或电平。
    final requestId = ++_sourceReqId;
    sourceKind = kind == 'stop' ? '' : kind;
    // 文件源记住扩展名（isolate 侧按扩展名选解码器）。
    // 第四十四轮 S4：路径跨源保留——切到波形源/停止不卸载
    // 已选文件（测试页可切回续播），仅新选文件才替换。
    if (kind == 'file' && path != null) {
      sourcePath = path;
      sourceExt = '';
      final dot = path.lastIndexOf('.');
      if (dot >= 0 && dot < path.length - 1) {
        sourceExt = path.substring(dot + 1).toLowerCase();
      }
    }
    playing = kind != 'stop';
    sourcePaused = false;
    if (kind != 'file') sourcePosRatio = 0;
    _notifyUi();
    _sendVizProducerCommand({
      'cmd': 'source',
      'kind': kind,
      'path': path,
      'sourceReqId': requestId,
      if (kind == 'tone') 'wave': waveShape,
      if (kind == 'tone') 'freq': waveFreq,
      if (kind == 'tone') 'sweep': waveSweep,
    }, advance: true);
  }

  /// Android 直通试听是否可用（其余平台 false → 走原 isolate 路径）。
  bool get _androidTestActive =>
      PlatformProfile.isAndroid && testSource.supported;

  /// Android 直通测试源的状态落地 + 原生起播（桌面 isolate 路径的等价物）。
  void _setAndroidTestSource(String kind, String? path) {
    _testSourceGen++;
    final gen = _testSourceGen;
    _testSourcePollTimer?.cancel();
    _testSourcePollTimer = null;
    if (kind == 'stop') {
      unawaited(testSource.stop());
      sourceKind = '';
      playing = false;
      sourcePaused = false;
      sourcePosRatio = 0;
      _notifyUi();
      return;
    }
    if (kind == 'file') {
      final p = path ?? '';
      if (p.isEmpty) return;
      sourcePath = p;
      sourceExt = '';
      final dot = p.lastIndexOf('.');
      if (dot >= 0 && dot < p.length - 1) {
        sourceExt = p.substring(dot + 1).toLowerCase();
      }
      sourceKind = 'file';
      playing = true;
      sourcePaused = false;
      sourcePosRatio = 0;
      _notifyUi();
      unawaited(_startAndroidTestFile(p, gen));
      return;
    }
    sourceKind = kind;
    playing = true;
    sourcePaused = false;
    sourcePosRatio = 0;
    _notifyUi();
    unawaited(_startAndroidTestTone(gen));
  }

  Future<void> _startAndroidTestTone(int gen) async {
    final err = await testSource.startTone(
      shape: sourceKind == 'pink' ? 'pink' : waveShape,
      freq: waveFreq,
      sweep: waveSweep,
    );
    if (_disposed || gen != _testSourceGen) return;
    if (err != null) {
      sourceKind = '';
      playing = false;
      _notifyUi();
      postNotice(l10n.noticeAndroidPreviewFailed(err), level: NoticeLevel.warning,);
    }
  }

  Future<void> _startAndroidTestFile(String path, int gen) async {
    final err = await testSource.startFile(path);
    if (_disposed || gen != _testSourceGen) return;
    if (err != null) {
      sourceKind = '';
      playing = false;
      _notifyUi();
      postNotice(l10n.noticeAndroidPreviewFailed(err), level: NoticeLevel.warning,);
      return;
    }
    _startAndroidTestPoll();
  }

  /// 文件直通进度轮询（250ms）：只在数值变化时通知 UI，避免空转重建。
  void _startAndroidTestPoll() {
    _testSourcePollTimer?.cancel();
    _testSourcePollTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => unawaited(_pollAndroidTestSource()),
    );
  }

  Future<void> _pollAndroidTestSource() async {
    final st = await testSource.status();
    if (_disposed || st == null || sourceKind != 'file') return;
    var changed = false;
    if ((st.ratio - sourcePosRatio).abs() > 0.001) {
      sourcePosRatio = st.ratio;
      changed = true;
    }
    final paused = !st.playing;
    if (sourcePaused != paused) {
      sourcePaused = paused;
      changed = true;
    }
    if (paused && st.ratio >= 0.999) {
      // 播放到结尾：回到起点等待用户再次播放。
      sourcePosRatio = 0;
      _testSourcePollTimer?.cancel();
      _testSourcePollTimer = null;
      changed = true;
    }
    if (changed) _notifyUi();
  }

  /// Android 波形参数热改（与 isolate sourceparam 等价）。
  Future<void> _updateAndroidTone() async {
    if (!waveActive) return;
    await testSource.updateTone(
      shape: sourceKind == 'pink' ? 'pink' : waveShape,
      freq: waveFreq,
      sweep: waveSweep,
    );
  }

  /// 波形源是否在播（波形卡播放/停止键口径）。
  bool get waveActive => sourceKind == 'tone' || sourceKind == 'pink';

  /// 选波形（第四十四轮 S4）：粉噪与 tone 在 isolate 侧是
  /// 不同源类型，跨类切换走整源重发；tone 内部换形走
  /// sourceparam 热改（相位连续）。
  void setWaveShape(String shape) {
    final wasPink = sourceKind == 'pink';
    final isPink = shape == 'pink';
    waveShape = shape;
    if (waveActive) {
      if (wasPink != isPink) {
        setSource(isPink ? 'pink' : 'tone');
        return;
      }
      if (_androidTestActive) {
        unawaited(_updateAndroidTone());
      } else if (!isPink) {
        send({'cmd': 'sourceparam', 'wave': shape});
      }
    }
    _notifyUi();
  }

  /// 波形播放/停止。与文件源互斥——setSource 即唯一互斥点，
  /// 任一源起播都替换当前源（isolate 同刻只有一个 source）。
  void toggleWave() {
    if (waveActive) {
      setSource('stop');
    } else {
      setSource(waveShape == 'pink' ? 'pink' : 'tone');
    }
  }

  /// 频率热改（20–20000 Hz）：播放中经 sourceparam 下发
  /// （本地相位连续、桥侧去抖重渲染）；未播只存值。
  void setWaveFreq(double hz) {
    waveFreq = hz.clamp(20, 20000).toDouble();
    if (sourceKind == 'tone') {
      if (_androidTestActive) {
        unawaited(_updateAndroidTone());
      } else {
        send({'cmd': 'sourceparam', 'freq': waveFreq});
      }
    }
    _notifyUi();
  }

  /// 扫频开关（20→20k 对数扫、20 秒循环）：开时频率手调停用。
  void setWaveSweep(bool on) {
    waveSweep = on;
    if (sourceKind == 'tone') {
      if (_androidTestActive) {
        unawaited(_updateAndroidTone());
      } else {
        send({'cmd': 'sourceparam', 'sweep': on});
      }
    }
    _notifyUi();
  }

  /// 文件源播放/暂停：未装载（切走后）以保留路径重新起播；
  /// 已装载走 sourcepause（本地游标冻结/桥偏移重注入）。
  void toggleFilePlay() {
    if (sourceKind != 'file') {
      if (sourcePath.isNotEmpty) setSource('file', path: sourcePath);
      return;
    }
    if (_androidTestActive) {
      final next = !sourcePaused;
      sourcePaused = next;
      _notifyUi();
      unawaited(testSource.setPaused(next));
      if (!next) _startAndroidTestPoll();
      return;
    }
    setSourcePaused(!sourcePaused);
  }

  void setSourcePaused(bool paused) {
    sourcePaused = paused;
    if (_androidTestActive) {
      unawaited(testSource.setPaused(paused));
      if (!paused) _startAndroidTestPoll();
    } else {
      send({
        'cmd': 'sourcepause',
        'paused': paused,
        'sourceReqId': _sourceReqId,
      });
    }
    _notifyUi();
  }

  /// 文件定位（0..1，比率口径、无时间显示）：拖动结束才发
  /// （桥侧每次定位都重注入，不逐帧打扰）。
  void seekSource(double ratio) {
    sourcePosRatio = ratio.clamp(0.0, 1.0).toDouble();
    if (_androidTestActive) {
      unawaited(testSource.seek(sourcePosRatio));
      return;
    }
    send({
      'cmd': 'sourceseek',
      'ratio': sourcePosRatio,
      'sourceReqId': _sourceReqId,
    });
    _notifyUi();
  }

  /// 调试模式开关（第四十四轮 S4）：落盘 + 运行时启停结构化
  /// 调试流（DebugTrace）。仅接既有设施，不动 isolate 侧
  /// dbgLog 取证文件。
  void setDebugMode(bool on) {
    if (config.debugMode == on) return;
    config.debugMode = on;
    send({'cmd': 'setDebugMode', 'value': on});
    if (!_testing) {
      ConfigManager.save(config);
      DebugTrace.instance.setEnabledRuntime(on);
    }
    _notifyUi();
  }

  /// 设置工作声道模式（0=自动, 1=手动）
  void setChannelsCountMode(int mode) {
    final m = mode.clamp(0, 1);
    _displayGen++; // S3：显示合成代际（refresh 覆盖门据此放行）
    channelsCountMode = m;
    config.channelsCountMode = m;
    ConfigManager.save(config);
    setInt('channels.countMode', m);
    // 切档即对齐工作宽（2026-12-03）：只有管线 capture/vaio 链在
    // 自动档期间由统一生效值 eff 驱动过 channels.count；切回手动
    // 时对这类链路按存量手动值重派（否则引擎停在 eff 而界面显示
    // 手动值）。虚拟 ASIO 等形态由各自真源控制，不得在切档时误派发
    // channels.count 或覆盖驱动注册表档位。
    if (m == 1) {
      final virtualAsio =
          audioMode == 'asio' && config.asioFlavor == AudioModes.asioVirtual;
      final chain = AudioModes.composeChain(
        input: config.pipelineInput,
        output: config.pipelineOutput,
      );
      final pipelineEff =
          modeCategory == AudioModes.categoryPipeline &&
          (chain == PipelineChain.capture || chain == PipelineChain.vaio);
      if (!virtualAsio && (_autoEffChSent != 0 || pipelineEff)) {
        setChannelsCount(channelsCount);
      } else {
        _sendChCap();
      }
    } else {
      _sendChCap();
    }
  }

  /// 设置手动工作声道数（2, 4, 6, 8）
  void setChannelsCount(int count) {
    if (count == 2 || count == 4 || count == 6 || count == 8) {
      _applyChannelsCount(count, syncAsioRegistry: true);
    }
  }

  /// 手动声道档位 + 数值一次落地（APP2-90，审查登记 2026-12-12）。
  ///
  /// 此前面板顺序调 [setChannelsCountMode](1) 与 [setChannelsCount]：
  /// 切回手动时前者会先按**存量旧手动值**重派一次工作宽（见其
  /// pipelineEff 分支），后者再派新值——中间宽度被真实下发到引擎。
  /// 这里档位先落、不重派，直接按目标值走唯一写入口。
  void setManualChannelsCount(int count) {
    if (count != 2 && count != 4 && count != 6 && count != 8) return;
    _displayGen++; // S3：显示合成代际（与 setChannelsCountMode 同口径）
    channelsCountMode = 1;
    config.channelsCountMode = 1;
    setInt('channels.countMode', 1);
    // 虚拟 ASIO 形态：驱动注册表是档位真源，切档只发能力、不动工作宽
    // （与 setChannelsCountMode 的 virtualAsio 分支一致）。
    if (audioMode == 'asio' && config.asioFlavor == AudioModes.asioVirtual) {
      _sendChCap();
    }
    // 落盘、能力发布、typed channels.count 派发都在这一步内，只发生一次。
    _applyChannelsCount(count, syncAsioRegistry: true);
    // 注册表写失败时上一步整体不动（数值保持旧值）：档位已切，照旧落盘。
    if (channelsCount != count) ConfigManager.save(config);
  }

  /// 8ch 声道布局：只支持 legacy 7.1。5.1.2 天空声道已移除，本入口保留
  /// 仅为 `channels.layout` 的 ParamSpec setter 兼容——实参被忽略，
  /// 顺带把引擎侧可能残留的旧布局压回 0。
  void setChannelsLayout(int layout) {
    channelsLayout = 0;
    setInt(ParamId.channelsLayout, 0);
  }

  /// 声道宽度唯一写入口：虚拟 ASIO 档位与手动工作声道共用同一套
  /// config/UI/typed channels.count/能力发布路径，且不递归调用 setter。
  void _applyChannelsCount(int count, {required bool syncAsioRegistry}) {
    if (count != 2 && count != 4 && count != 6 && count != 8) return;
    final virtualAsio =
        audioMode == 'asio' && config.asioFlavor == AudioModes.asioVirtual;
    if (syncAsioRegistry && virtualAsio) {
      // 注册表是虚拟驱动档位真源；失败时保持 config/UI/param 不变。
      if (!_writeAsioDriverChannels(count)) return;
      asioDriverChannels = count;
    }
    if (!syncAsioRegistry && !virtualAsio) {
      // 驱动档位 setter 的 Client/非 ASIO 调用只更新驱动镜像与显示，
      // 不得顺带改写工作宽度或派发 channels.count（保留既有行为）。
      _displayGen++;
      _sendChCap();
      refreshDisplayChannelCount();
      _notifyUi();
      return;
    }
    if (virtualAsio) {
      asioDriverChannels = count;
      _requestAsioVirtualChannels(count);
    }
    _displayGen++;
    channelsCount = count;
    config.channelsCount = count;
    ConfigManager.save(config);
    _sendChCap();
    // setInt 负责 typed 派发、乐观镜像与 UI/display 刷新。
    setInt('channels.count', count);
  }
}
