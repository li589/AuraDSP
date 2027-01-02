// part of state.dart —— P3 按区拆分，extension 包装零逻辑改动。
part of '../state.dart';

/// isolate 事件路由（_onMessage 全量 case）+ 同因事件去重 + 延迟探测。
///
/// 方法体逐字保留自 AppModel 类体（notifyListeners() 按 P2 约定改调
/// _notifyUi()；类 static 引用加 AppModel. 限定——extension 作用域
/// 不含被扩展类型的 static 成员）。

/// 同因事件去重窗口（ms）。原为 AppModel 类 static const，随 _admitEngineEvent
/// 迁入本文件顶层——extension 方法体不能非限定引用类 static；仅去重逻辑使用，
/// 无外部调用者。
const int _kEventDedupWindowMs = 5000;

/// 测试 seam：延迟探针的真实隔离进程执行器；生产路径为 null（走 Isolate.run）。
Future<Map<String, int>> Function()? latencyProbeExecutorForTesting;

extension StateEvents on AppModel {
  /// 旧 isolate/旧 source 的回执不得覆盖当前源。缺 id 的事件来自旧
  /// isolate 或既有测试夹具，保持兼容；带 id 的事件严格匹配。
  bool sourceEventIsCurrent(Map<dynamic, dynamic> raw) {
    final id = (raw['sourceReqId'] as num?)?.toInt();
    return id == null || id == _sourceReqId;
  }

  /// viz 显示面全清零：频谱/输入谱/双声道电平/分级电平/GR 四表/
  /// 输入级四表/逐声道规范形一并回落。第二十三轮抽出统一实现
  /// ——桥上升沿清零与数据源切换清零共用；旧实现三处上升沿口径
  /// 不一（VAIO 漏清 GR、三处都漏清逐声道与输入级表），本次
  /// 一并补齐。电平地板与旧上升沿一致（-90），逐声道回「无帧」
  /// 态（count=0，UI 回退 L/R 两柱）。
  void _clearVizState() {
    // 数据面清零统一由 VizHub 完成（与旧逐字段实现等价）；声道数
    // 回填仍走显示合成，保证布局在清屏瞬间不闪空。
    _vizClearCount++;
    projectmPcmSnapshot.value = const <double>[];
    vizHub.clear();
    _vizDisplayCleared = true;
    refreshDisplayChannelCount();
  }

  /// 推进 active pipeline 代际并立即清理所有 viz 消费面。新代际由实际
  /// source/mode/restart 命令携带，isolate 在处理该命令、拆装生产者时同步
  /// 更新；不得提前独立同步而给旧生产者帧盖新代际。
  void _advanceVizGeneration() {
    _vizGeneration++;
    vizSource = null;
    _vizLastFrameAt = null;
    _vizSilentSince = null;
    _clearVizState();
  }

  void _sendVizProducerCommand(
    Map<String, dynamic> command, {
    bool advance = true,
  }) {
    if (advance) _advanceVizGeneration();
    send({...command, 'generation': _vizGeneration});
  }

  /// 可视化清屏看门狗（第四十九轮 S4，user 定案的统一机制）：
  /// 1 秒一拍——数据断流（>3s 无被接受的新帧）或持续全静默
  /// （>3s 帧帧无声）即 _clearVizState 清屏，治「切换/停播后
  /// 频谱冻在旧帧不归零」。与切换清屏（_syncVizSourceOnSwitch）
  /// 共用同一清屏实现，全平台全后端一致。已清零态直接返回，
  /// 不重复通知。[now] 供单测注入时钟。
  void vizWatchdogTick([DateTime? now]) {
    if (_disposed) return;
    if (_vizDisplayCleared) return;
    final t = now ?? DateTime.now();
    final last = _vizLastFrameAt;
    final stale =
        last == null || t.difference(last) > const Duration(seconds: 3);
    final silentSince = _vizSilentSince;
    final silent =
        silentSince != null &&
        t.difference(silentSince) > const Duration(seconds: 3);
    if (stale || silent) _clearVizState();
  }

  void _onMessage(dynamic raw) {
    if (_disposed || raw is! Map) return;
    if (raw['evt'] == '_isoExit') {
      _onIsolateExit((raw['token'] as num?)?.toInt() ?? -1);
      return;
    }
    /* 复核（2026-12-17）：事件体逐字段硬转换；单条坏事件（字段缺失/类型
     * 漂移）此前会抛出监听回调，被 runZonedGuarded 只记日志，且异常点之前
     * 的字段已被写入、之后的 _paramValues 同步与 _notifyUi 全部跳过——UI
     * 静默停在半更新态。这里在分发器兜底：留痕后丢弃该事件，监听不中断。 */
    try {
    switch (raw['evt'] as String) {
      case 'isoReady': _onIsoLifecycle(raw); break;
      case 'linuxstatus': _onIsoLifecycle(raw); break;
      case 'ready': _onIsoLifecycle(raw); break;
      case 'params': _onParams(raw); break;
      case 'hrtfStatus': _onHrtfStatus(raw); break;
      case 'arbmag': _onMiscEvent(raw); break;
      case 'liveprog': _onMiscEvent(raw); break;
      case 'fatal': _onIsoLifecycle(raw); break;
      case 'wasapiLost': _onBackendStatus(raw); break;
      case 'wasapiError': _onBackendStatus(raw); break;
      case 'localBackendState': _onIsoLifecycle(raw); break;
      case 'state': _onIsoLifecycle(raw); break;
      case 'playing': _onIsoLifecycle(raw); break;
      case 'sourceStartFailed': _onIsoLifecycle(raw); break;
      case 'sourcepos': _onIsoLifecycle(raw); break;
      case 'paramResult': _onParamResult(raw); break;
      case 'paramPartialFailure': _onParamResult(raw); break;
      case 'apotelemetry': _onTelemetry(raw); break;
      case 'enginevalues': _onTelemetry(raw); break;
      case 'viz': _onViz(raw); break;
      case 'error': _onIsoLifecycle(raw); break;
      case 'vbstatus': _onBackendStatus(raw); break;
      case 'asiostatus': _onBackendStatus(raw); break;
      case 'capturestatus': _onBackendStatus(raw); break;
      case 'outputInfo': _onBackendStatus(raw); break;
      case 'vaiostatus': _onBackendStatus(raw); break;
      case 'vaiodetect': _onBackendStatus(raw); break;
      case 'asiodrivers': _onBackendStatus(raw); break;
      case 'pluginScanProgress': _onPluginEvent(raw); break;
      case 'pluginScanned': _onPluginEvent(raw); break;
      case 'pluginList': _onPluginEvent(raw); break;
      case 'pluginLoaded': _onPluginEvent(raw); break;
      case 'pluginUnloaded': _onPluginEvent(raw); break;
      case 'pluginBypass': _onPluginEvent(raw); break;
      case 'pluginPdc': _onPluginEvent(raw); break;
      case 'pluginPdcSync': _onPluginEvent(raw); break;
      case 'pluginStatus': _onPluginEvent(raw); break;
      case 'pluginSlotLoaded': _onPluginEvent(raw); break;
      case 'pluginSlotBusy': _onPluginEvent(raw); break;
      case 'pluginProbeCrashed': _onPluginEvent(raw); break;
      case 'pluginProbeTimeout': _onPluginEvent(raw); break;
      case 'pluginProbeExpanded': _onPluginEvent(raw); break;
      case 'pluginSlotUnloaded': _onPluginEvent(raw); break;
      case 'pluginSlotBypass': _onPluginEvent(raw); break;
      case 'pluginSlotStatus': _onPluginEvent(raw); break;
      case 'apoPluginStatus': _onPluginEvent(raw); break;
      case 'apoPluginStateResult': _onPluginEvent(raw); break;
      case 'apoBaselineResult': _onPluginEvent(raw); break;
      case 'apoRestoreResult': _onPluginEvent(raw); break;
      case 'pluginSlotInsertStage': _onPluginEvent(raw); break;
      case 'pluginSlotChannels': _onPluginEvent(raw); break;
      case 'pluginSlotEditorResult': _onPluginEvent(raw); break;
      case 'componentLatency': _onPluginEvent(raw); break;
      case 'latencyTable': _onLatencyTable(raw); break;
      case 'pluginSlotPresetSaved': _onPluginEvent(raw); break;
      case 'pluginSlotPresetLoaded': _onPluginEvent(raw); break;
      case 'outRecovering': _onBackendStatus(raw); break;
      case 'outRecovered': _onBackendStatus(raw); break;
      case 'wasapiPerf': _onWasapiPerf(raw); break;
      case 'asioPayloadTruncated': _onBackendStatus(raw); break;
      default:
        // 兜底：未知事件至少留痕，避免再次出现「发了但静默丢弃」。
        // 绝不 notifyListeners()，未知事件不应引发 UI 重建。
        dbgLog('state_events: unhandled evt=${raw['evt']}');
        break;
    }
    } catch (e, st) {
      dbgLog('state_events: dispatch failed evt=${raw['evt']}: $e\n$st');
    }
  }

/// E1（2026-12-16）拆分：原 `_onMessage` 里的事件族分支，逐字搬运（按 evt 内层分发）。
  void _onMiscEvent(Map raw) {
    switch (raw['evt'] as String) {
      case 'arbmag':
        arbmagNodeCount = (raw['nodes'] as int?) ?? 0;
        final wasArbmagReady = arbmagReady;
        arbmagReady = (raw['ready'] as int?) == 1;
        if (wasArbmagReady != arbmagReady) {
          _invalidateLatencyMeasurements('arbmag.enable');
        }
        if (arbmagReady && arbmagOn) {
          _markSent(ParamId.arbmagEnable);
          send({
            'cmd': 'setParam',
            'id': ParamId.arbmagEnable,
            'value': 1,
            'isFloat': false,
          });
        }
        _notifyUi();
      case 'liveprog':
        lpStatus = raw['status'] as int;
        if (lpStatus == 1) lpError = null;
        if (lpEnabled && lpStatus == 1) {
          scheduleLiveprogProbe(multichannel: false, immediate: true);
        }
        _notifyUi();
      default:
        break;
    }
  }

  /// E1（2026-12-16）拆分：原 `_onMessage` 里的事件族分支，逐字搬运（按 evt 内层分发）。
  void _onParamResult(Map raw) {
    switch (raw['evt'] as String) {
      case 'paramPartialFailure':
        // RV27-A-03：桥补发最终失败的分侧提示（与 paramResult 的
        // bridgeFailed 共用同因抑制键，不重复刷屏）。
        final id = raw['id'] as String;
        if (!_admitEngineEvent('partial|$id|bridge')) return;
        postNotice(
          l10n.noticeParamBridgePartial(id),
          level: NoticeLevel.warning,
        );
        _notifyUi();
      case 'paramResult':
        final rc = raw['rc'] as int;
        final id = raw['id'] as String;
        final superseded = raw['superseded'] == true;
        // 1A superseded 回执对应旧请求：保留 _pendingSentAt 给仍在途的最新请求。
        final t0 = superseded ? null : _pendingSentAt.remove(id);
        final tookMs = t0 == null
            ? -1
            : DateTime.now().millisecondsSinceEpoch - t0;
        if (t0 != null) {
          // 点击 → 引擎确认 的回环耗时（定位"生效慢"到底慢在哪一段）
          dbgLog('rt $id = ${tookMs}ms rc=$rc');
        }
        // 调试总线：DSP 层实际接收/拒绝的回执，与 ui/param 事件按 id 对齐。
        // value 是音频 isolate 回显的“已接收值”（字符串回长度），
        // 让 HUD 能直接对照“发出去的值 / DSP 收到的值 / rc”。
        DebugTrace.instance.paramAck(
          id,
          rc,
          tookMs,
          value: raw['value'],
          msg: (raw['msg'] as String?) ?? '',
        );
        // 2026-12-27：编译回执认领（见 LiveprogCompileTracker）。superseded
        // 回执也必须销在途账，否则「编译中」永远不结束。
        final compileTracker = switch (id) {
          ParamId.lpCode => lpCompile,
          ParamId.lpMcCode => lpMcCompile,
          _ => null,
        };
        if (compileTracker != null) {
          compileTracker.onResult(
            seq: raw['reqSeq'] as int?,
            superseded: superseded,
            ok: rc == 0,
            tookMs: raw['tookMs'] is int ? raw['tookMs'] as int : -1,
            timedOut: raw['timedOut'] == true,
          );
        }
        // APP1-20 修法二（1A）：被更新请求顶替的编译不是失败，不写
        // lpError，也不触发 getParams 回读。
        if (superseded) {
          if (compileTracker != null) _notifyUi();
          return;
        }
        if (compileTracker != null) {
          // 这次编译成功 → 上一份代码的报错作废。
          if (rc == 0) {
            if (id == ParamId.lpCode) {
              lpError = null;
            } else {
              lpMcError = null;
            }
          }
          // 界面据此刻结束「编译中」或切换成败。
          _notifyUi();
        }
        final pendingLoads = _pendingResourcePathLoads[id];
        if (pendingLoads != null && pendingLoads.isNotEmpty) {
          if (rc != 0) {
            pendingLoads.removeAt(0);
          } else {
            final request = pendingLoads.first;
            pendingLoads.first = (
              path: request.path,
              remember: request.remember,
              acked: true,
            );
          }
          if (pendingLoads.isEmpty) _pendingResourcePathLoads.remove(id);
        }
        if (rc != 0) {
          final msg = (raw['msg'] as String?) ?? 'engine rc=$rc';
          dbgLog('engine reject id=$id rc=$rc raw=$msg'); // B-2：原始串只进 dbgLog
          // 引擎拒绝 → 回读引擎真相，抹掉 _mirror 的乐观假象
          // （否则界面会一直显示"已选中"，但引擎里根本没生效）。
          // 回写与提示解耦：被同因抑制时依然要回读。
          _toIso?.send({'cmd': 'getParams'});
          // Liveprog 脚本编译报错必须直达状态模型与 IDE，不能被 SnackBar 同因抑制吞掉
          // 2026-12-27：多声道目标（liveprogmc.*）同样落 lpMcError——此前只有
          // 立体声落 lpError，MC 编译失败在编辑页无任何呈现。
          final isMc = id == ParamId.lpMcCode || id.startsWith('liveprogmc.');
          if (id == ParamId.lpCode ||
              isMc ||
              id.startsWith('liveprog.')) {
            lastGuard = GuardRejection(id, msg, rc);
            if (isMc) {
              lpMcError = lastGuard!.message;
            } else {
              lpError = lastGuard!.message;
            }
            eventSeq.value = ++_guardSeq;
            _notifyUi();
            return;
          }
          // 同因抑制（见 _admitEngineEvent）：批量路径下同一拒绝会连成
          // 串 SnackBar；窗口内只提示第一次。
          if (!_admitEngineEvent('guard|$id|$msg')) return;
          lastGuard = GuardRejection(id, msg, rc);
          eventSeq.value = ++_guardSeq;
          _notifyUi();
        } else if (id == ParamId.convIrPath) {
          // IR 加载成功 → 回读 meta（frames/channels/srcRate/peak）
          _toIso?.send({'cmd': 'getParams'});
        }
        // RV27-A-03：分侧呈现。rc=ok 只代表任一侧生效（M8 独立
        // 应用）；单侧失败必须提示，不得显示为完全生效。桥侧失败
        // 已有补发在途、本地侧失败退桥时重放，提示说明当前真相。
        if (rc == 0 && raw['bridgeFailed'] == true) {
          if (_admitEngineEvent('partial|$id|bridge')) {
            postNotice(
              l10n.noticeParamBridgePartial(id),
              level: NoticeLevel.warning,
            );
            _notifyUi();
          }
        } else if (rc == 0 && raw['localOk'] == false) {
          if (_admitEngineEvent('partial|$id|local')) {
            postNotice(
              l10n.noticeParamLocalPartial(id),
              level: NoticeLevel.warning,
            );
            _notifyUi();
          }
        }
      default:
        break;
    }
  }

  /// 批 I（2026-12-24）：WASAPI 泵卡顿诊断快照 → 调试总线 perf/wasapi.stats。
  /// 只记录不判定；DebugTrace 关闭时零开销。
  void _onWasapiPerf(Map raw) {
    final stats = raw['stats'];
    if (stats is Map) {
      DebugTrace.instance.wasapiStats(Map<String, Object?>.from(stats));
    }
  }

  /// E1（2026-12-16）拆分：原 `_onMessage` 里的事件族分支，逐字搬运（按 evt 内层分发）。
  void _onTelemetry(Map raw) {
    switch (raw['evt'] as String) {
      case 'apotelemetry':
        // 分端点过滤（第四十一轮）：只消费当前选中端点的事件；
        // 切换跟随后旧端点的迟到事件（含缺席上报）一律丢弃。
        if ((raw['endpointId']?.toString() ?? '') != selectedApoEndpointId) {
          return;
        }
        if (raw['transitFileError'] == true) {
          // Partial publisher patch on the existing telemetry route. Transit
          // failures happen before the host has an engine error (its explicit
          // empty unload succeeds), so they must not be erased by that empty
          // host error or overwrite unrelated seat/rate/geometry state.
          final previous = raw['previousTransitFileError']?.toString() ?? '';
          final error = raw['lastFileError']?.toString() ?? '';
          var changed = false;
          if (error.isNotEmpty && error != apoLastFileError) {
            postNotice(l10n.noticeApoFileTransitFailed(error), level: NoticeLevel.error,);
            apoLastFileError = error;
            lastApoError = error;
            changed = true;
          } else if (error.isEmpty &&
              previous.isNotEmpty &&
              apoLastFileError == previous) {
            apoLastFileError = '';
            if (lastApoError == previous) lastApoError = null;
            changed = true;
          }
          if (!apoFileStatusValid && raw['fileStatusValid'] == true) {
            apoFileStatusValid = true;
            changed = true;
          }
          if (raw['convReady'] is bool) {
            final ready = raw['convReady'] as bool;
            if (convReady != ready) {
              convReady = ready;
              _invalidateLatencyMeasurements('convolver.enable');
              changed = true;
            }
          }
          if (raw['ddcReady'] is bool) {
            final ready = raw['ddcReady'] as bool;
            if (ddcReady != ready) {
              ddcReady = ready;
              _invalidateLatencyMeasurements('ddc.enable');
              changed = true;
            }
          }
          if (changed) _notifyUi();
          return;
        }
        // 遥测缺席监督（第十二轮 B2）：读者侧块缺席满 30s 上报。
        // 已附加却无遥测 = audiodg 内 APO 未在运行（静默无处理），
        // 每缺席周期通知一次；措辞带条件（若未播放，块本就不会
        // 创建），避免把「没放声音」误报成故障。
        if (raw['absent'] == true) {
          if (!_apoAbsentNotified && audioMode == 'sysapo' && apoAnyAttached) {
            _apoAbsentNotified = true;
            postNotice(
              l10n.noticeApoTelemetryAbsent,
              level: NoticeLevel.warning,
            );
          }
          return;
        }
        _apoAbsentNotified = false;
        // APO 真处理回传（立项 P3）：座位在位/故障闩锁/引擎率与
        // 声道/已应用参数数——变化才刷新 UI（读者侧已节流）。
        final seatOn = raw['seat'] == true;
        final faultOn = raw['fault'] == true;
        final appliedN = (raw['applied'] as num?)?.toInt() ?? 0;
        final loadStageN = (raw['loadStage'] as num?)?.toInt() ?? 0;
        final loadErrN = (raw['loadErr'] as num?)?.toInt() ?? 0;
        final fileStatusValidN = raw['fileStatusValid'] == true;
        final enginePathHashN = (raw['enginePathHash'] as num?)?.toInt() ?? 0;
        final engineLoadGenN = (raw['engineLoadGen'] as num?)?.toInt() ?? 0;
        final stopStatusN = (raw['stopStatus'] as num?)?.toInt() ?? 0;
        final fileErrorN = raw['lastFileError']?.toString() ?? '';
        final convReadyN = fileStatusValidN
            ? raw['convReady'] == true
            : convReady;
        final ddcReadyN = fileStatusValidN ? raw['ddcReady'] == true : ddcReady;
        final effModeN = (raw['effMode'] as num?)?.toInt() ?? -1;
        final effFillN = (raw['effFill'] as num?)?.toInt() ?? -1;
        // 声道决议回显（第四十七轮 S3）：引擎回读优先、宿主
        // 决议兜底；参数块所见 count 单独留痕（断链定位）。
        final engChEngineN = (raw['engChEngine'] as num?)?.toInt() ?? 0;
        final engChHostN = (raw['engChHost'] as num?)?.toInt() ?? 0;
        final effCountN = engChEngineN > 0 ? engChEngineN : engChHostN;
        final userChSeenN = (raw['userChSeen'] as num?)?.toInt() ?? 0;
        if (apoEngineActive != seatOn ||
            apoEngineFault != faultOn ||
            apoParamsApplied != appliedN ||
            apoLoadStage != loadStageN ||
            apoEffMode != effModeN ||
            apoEffFill != effFillN ||
            apoEffCount != effCountN ||
            apoUserChSeen != userChSeenN ||
            apoLoadErr != loadErrN ||
            apoFileStatusValid != fileStatusValidN ||
            apoEnginePathHash != enginePathHashN ||
            apoEngineLoadGen != engineLoadGenN ||
            apoStopStatus != stopStatusN ||
            apoLastFileError != fileErrorN ||
            convReady != convReadyN ||
            ddcReady != ddcReadyN) {
          // 全面复审 S1（APO-4）：引擎故障闩锁/加载失败此前只有设
          // 置面板一行小字，不在设置页完全无感——边沿各通知一次
          // （与 APO 插件故障通知同口径）。
          if (faultOn && !apoEngineFault) {
            postNotice(
              l10n.noticeApoEngineFaultPassthrough,
              level: NoticeLevel.warning,
            );
          }
          if (loadStageN >= 1 &&
              loadStageN <= 4 &&
              loadStageN != apoLoadStage) {
            postNotice(
              l10n.noticeApoEngineLoadFailed(loadStageN, loadErrN),
              level: NoticeLevel.error,
            );
          }
          if (fileStatusValidN &&
              fileErrorN.isNotEmpty &&
              fileErrorN != apoLastFileError) {
            postNotice(
              l10n.noticeApoFileEffectLoadFailed(fileErrorN),
              level: NoticeLevel.error,
            );
          }
          if (fileStatusValidN && stopStatusN != 0 && apoStopStatus == 0) {
            postNotice(
              l10n.noticeApoWorkerStuck,
              level: NoticeLevel.warning
            );
          }
          // The existing inline APO error row is shared with attach/detach
          // failures. Clear only the exact file error this telemetry wrote;
          // never erase an unrelated operation failure.
          if (fileStatusValidN && fileErrorN.isNotEmpty) {
            lastApoError = fileErrorN;
          } else if (fileStatusValidN &&
              fileErrorN.isEmpty &&
              lastApoError == apoLastFileError) {
            lastApoError = null;
          }
          apoEngineActive = seatOn;
          apoEngineFault = faultOn;
          apoEngineRate = (raw['rate'] as num?)?.toInt() ?? 0;
          apoEngineChannels = (raw['channels'] as num?)?.toInt() ?? 0;
          apoParamsApplied = appliedN;
          apoLoadStage = loadStageN;
          apoLoadErr = loadErrN;
          apoFileStatusValid = fileStatusValidN;
          apoEnginePathHash = enginePathHashN;
          apoEngineLoadGen = engineLoadGenN;
          apoStopStatus = stopStatusN;
          apoLastFileError = fileErrorN;
          if (convReady != convReadyN) {
            _invalidateLatencyMeasurements('convolver.enable');
          }
          if (ddcReady != ddcReadyN) {
            _invalidateLatencyMeasurements('ddc.enable');
          }
          convReady = convReadyN;
          ddcReady = ddcReadyN;
          apoEffMode = effModeN;
          apoEffFill = effFillN;
          apoEffCount = effCountN;
          apoUserChSeen = userChSeenN;
          _notifyUi();
        }
      case 'enginevalues':
        // 本机/桥引擎生效值应答（第三十五轮）：面板展开时由
        // requestEngineValues 触发，值经 isolate 回读引擎。
        Map<String, int>? pick(String key) {
          final m = raw[key];
          if (m is! Map) return null;
          // 值由本机 isolate 自产（恒为 int），仍按防御口径取：
          // 非 num 一律记 -1（未知），不让一条坏值打断事件分发
          // （第三十六轮代码审查 F2）。
          return {
            for (final e in m.entries)
              e.key.toString(): e.value is num ? (e.value as num).toInt() : -1,
          };
        }

        localEffValues = pick('local');
        bridgeEffValues = pick('bridge');
        effValuesAt = DateTime.now();
        _notifyUi();
      default:
        break;
    }
  }

  /// E1（2026-12-16）拆分：原 `_onMessage` 里的事件族分支，逐字搬运（按 evt 内层分发）。
  void _onIsoLifecycle(Map raw) {
    switch (raw['evt'] as String) {
      case 'isoReady':
        _toIso = raw['port'] as SendPort;
        // 2026-12-27：旧 isolate 里在途的编译回执随重启丢失——不再宣称
        // 在编译，结果按「未载入 + 中断」记（见 LiveprogCompileTracker。
        // markLost）。只动确有在途编译的追踪器：空闲时 markLost 会把
        // 「从未编译」写成「编译失败」。就绪前被暂存、马上要由
        // _flushPreReadyParams 补发的前台编译不在此列。
        var compileLost = false;
        if (lpCompile.pending &&
            _preReadyParamQueue[ParamId.lpCode]?['reqSeq'] == null) {
          lpCompile.markLost();
          compileLost = true;
        }
        if (lpMcCompile.pending &&
            _preReadyParamQueue[ParamId.lpMcCode]?['reqSeq'] == null) {
          lpMcCompile.markLost();
          compileLost = true;
        }
        // 新 isolate 的 AsioParamPublisher._requestSeq 从 0 重置；先重放
        // AppModel 当前有效 token（含已确认请求），后续 ready/asiomode
        // 才能激活并落块。
        _replayAsioVirtualChannelRequest();
        send({'cmd': 'setVizGeneration', 'value': _vizGeneration});
        if (!window.isVisible) {
          send({'cmd': 'setVizSuspended', 'value': true});
        }
        if (PlatformProfile.isLinux) {
          // Linux：isolate 就绪即按当前模式组建管线（virtual/driver 的
          // 采集侧在 isolate 启动时不存在，必须由模式面补建）。
          _sendVizProducerCommand({'cmd': 'linuxmode', 'mode': audioMode});
        }
        // 就绪前被丢的参数在这里补发（2026-12-07）：端口已通，命令能进
        // isolate 由引擎自行排队。放在分支末尾以保住「asio 请求先于
        // asiomode」的顺序。队列清空，故 ready 分支的再次调用是空操作。
  _flushPreReadyParams();
  // 在途编译被判丢失：立刻通知界面（本分支末尾没有统一 _notifyUi，
  // 否则胶囊会停在「编译中」直到下一个无关事件到来）。
  if (compileLost) _notifyUi();
  // HRIR profile 在会话回放（新引擎实例）里按 force=true 上传；
  // 这里不再做一次性上传，避免与 ready 回放重复/时序错位。
      case 'linuxstatus':
        linuxCaptureActive = (raw['active'] as bool?) ?? false;
        linuxVirtualSink = (raw['virtualSink'] as bool?) ?? false;
        linuxDriverLoaded = (raw['driverLoaded'] as bool?) ?? false;
        linuxModeNote = (raw['note'] as String?) ?? '';
        linuxDefaultIsVirtual = (raw['defaultIsVirtual'] as bool?) ?? false;
        // 生效输出（LNX-REV-02）：写入新探测前先记旧生效值——
        // 变化判定以「生效 sink / 生效宽度」为准，用户选定的
        // sink 消失自动回落默认也是一次生效变化。
        final effSinkBefore = linuxEffectiveOutputSink;
        final effChBefore = linuxEffectiveSinkChannels;
        linuxDefaultSink = (raw['defaultSink'] as String?) ?? '';
        linuxCaptureSource = (raw['captureSource'] as String?) ?? '';
        if (raw['sinks'] is List) {
          linuxSinks =
              (raw['sinks'] as List).whereType<String>().toList();
        }
        if (raw['sinkChannels'] is Map) {
          linuxSinkChannels = (raw['sinkChannels'] as Map).map(
              (k, v) => MapEntry(k.toString(), (v as num).toInt()),);
        }
        if (raw['sinkDescriptions'] is Map) {
          linuxSinkDescriptions = (raw['sinkDescriptions'] as Map).map(
              (k, v) => MapEntry(k.toString(), v.toString()),);
        }
        linuxVirtualSinkName =
            (raw['virtualSinkName'] as String?) ?? linuxVirtualSinkName;
        // 默认 sink 真实声道（2026-12-08 补线）：变化即重派能力，让
        // 用户在系统音频设置里改布局后 App 无需重启即可跟随。
        final sinkCh = (raw['defaultSinkChannels'] as num?)?.toInt() ?? 0;
        if (PlatformProfile.isLinux) {
          linuxDefaultSinkChannels = sinkCh;
          final effCh = linuxEffectiveSinkChannels;
          if (effChBefore != effCh) {
            _sendChCap();
            dbgLog('linux eff sink channels: $effChBefore -> $effCh');
          }
          // LNX-REV-01/05：生效 sink 本体或其布局变化时，光重派
          // 能力不够——Pulse 输出流在打开时静态绑定旧 sink/旧
          // 宽度，泵又会以旧流宽把能力盖回。让 isolate 重开输
          // 出流才真跟随。首份快照（生效值为空）不触发：流刚
          // 按当时探测开好，重开纯属浪费。
          // 2026-12-09 修订：生效 sink 就是虚拟 sink 本人时不走
          // 本路——其宽度变化是 App 自己重建 sink 造成的，快照
          // 会与重建赛跑读到旧宽、把输出流重开到错误宽度（7.1
          // 走带实测钳死 6ch）；此形态下输出流宽由 isolate 侧
          // 随引擎宽跟随（followPulseOutputWidth）负责。
          if (effSinkBefore.isNotEmpty &&
              linuxEffectiveOutputSink != linuxVirtualSinkName &&
              (effSinkBefore != linuxEffectiveOutputSink ||
                  effChBefore != effCh)) {
            _toIso?.send({
              'cmd': 'linuxreopen',
              'device': linuxEffectiveOutputSink == linuxDefaultSink
                  ? ''
                  : linuxEffectiveOutputSink,
              if (effCh > 0) 'sinkCh': effCh,
            });
            dbgLog('linux out reopen: $effSinkBefore -> '
                '$linuxEffectiveOutputSink, ch $effChBefore -> $effCh',);
          }
        }
        // S5：新真值同步 Linux 监听基线（避免下一轮重复分类）。
        _linuxSysMonitor?.noteExternalSnapshot(
          LinuxAudioSnapshot(
            defaultSink: linuxDefaultSink,
            captureSource: linuxCaptureSource,
            virtualSinkPresent: linuxVirtualSink,
            captureActive: linuxCaptureActive,
            driverLoaded: linuxDriverLoaded,
          ),
        );
        _notifyUi();
      case 'ready':
        info = EngineInfo(
          raw['abi'] as int,
          raw['version'] as String,
          raw['deviceRate'] as int,
          raw['deviceCh'] as int,
          raw['bufferFrames'] as int,
          engineRate: (raw['engineRate'] as num?)?.toInt(),
        );
        // 协商采样率可能与请求值不同：EQ 网格必须按实际引擎采样率重建，
        // 否则曲线、响应和生产链使用三套不同的频率假设。
        _rebuildEqGridForSampleRate(notify: false);
        engineCoreLatencyMs = (raw['latencyMs'] as num).toDouble();
        _mergeEngineComponentLatency(raw['componentLatencyMs']);
        // 真实设备缓冲段（一个 endpoint buffer 的上界）；引擎值不再冒充路径。
        pathLatencyMs = deviceBufferLatencyMs;
        setConn(EngineConn.ready);
        _onConnectReady();
        // 第四十五轮 S2：新 isolate 的钳制器从缺省 8 起步——把
        // 当前分模式能力补发一遍（重启恢复口径，幂等）。
        _sendChCap();
        engineState = 1;
        _fatalRetries = 0; // 活过来了，backoff 计数清零
        // Android 捕获泵要借引擎地址（M-A3）：地址随 isolate 换代而变，
        // 每次 ready 都要更新，否则捕获会对着已销毁的旧句柄处理。
        engineHandle = (raw['handle'] as num?)?.toInt() ?? 0;
        // 输出恢复即清除降级标记（deviceRate>0 = 真有设备）。
        if ((raw['deviceRate'] as num?)?.toInt() != 0) wasapiError = '';
        _notifyUi();
        if (!config.autoRestoreSession) {
          _toIso?.send({'cmd': 'getParams'});
        }
        // 持久化的是 VB 模式：就绪后自动进桥（与用户上次状态一致）。
        if (audioMode == 'vbcallback') {
          _sendVizProducerCommand({
            'cmd': 'vbmode',
            'on': true,
            'channels': _vbDesiredChannels(),
          });
        }
        // 插件级预设数据：厂商表 + 编辑器隔离名单（引擎跳过 removed()），
        // 就绪后加载并下发 close 名单；同时检查上一进程崩溃日志做自动登记。
        pluginManager.loadPluginTables();
        // 持久化的是 ASIO 模式：就绪后自动进桥（isolate 内部自带 detect）。
        // 第七轮 S2：开关总闸同样压过就绪恢复（见 _pipelineIoSuppressed）。
        if (audioMode == 'asio' && !_pipelineIoSuppressed) {
          _sendVizProducerCommand({
            'cmd': 'asiomode',
            'on': true,
            'driver': config.asioDriver,
            'bufSize': config.asioBufSize,
            'outPair': config.asioOutPair,
            'flavor': config.asioFlavor,
            'muted': _asioVirtualMuted,
          });
        }
        // 持久化的是 AuraVAIO 模式：就绪后自动进桥。
        // 全接线门控：合成链为捕获链/ASIO 输入链时不起 VAIO
        // 桥（链路对账在下方统一补发正确命令）。
        // 崩溃断路器（第六轮用户裁定）：上一会话带着在跑的桥
        // 非正常结束时，本次跳过自动起桥一次并通知，防崩溃
        // 循环把软件锁死；用户手动选 VAIO 即解除（setAudioMode）。
        // 2026-12-02 口径补齐：跳过只对已装驱动生效——未装时
        // 桥从未真正运行，照常尝试启动（失败有桥 note 诚实呈
        // 现）；布防改在 vaiostatus 上升沿（桥真跑起来才落
        // 标记），此处不再布防。
        if (audioMode == 'vaio' &&
            !_pipelineIoSuppressed &&
            pipelineChain != PipelineChain.capture &&
            pipelineChain != PipelineChain.asio) {
          if (vaioBootGuardTripped && vaioDetectInfo['found'] == true) {
            dbgLog('vaio-guard: skip VAIO autostart once (breaker)');
            if (!_vaioGuardNoticeShown) {
              _vaioGuardNoticeShown = true;
              postNotice(
                l10n.noticeVaioGuardSkipped,
                level: NoticeLevel.warning,
              );
            }
          } else {
            _sendVizProducerCommand({
              'cmd': 'vaiomode',
              'on': true,
              'outputEndpoint': config.vaioOutputEndpoint,
              'monitorMirror': config.monitorMirroring,
              'outputVaio': vaioBridgeOutputVaio,
            });
          }
        }
        // 持久化的是 System APO 模式：就绪后开 telemetry 回传
        // 并全量重发参数块（立项 P1/P3；非 Windows 侧静默）。
        if (audioMode == 'sysapo') {
          applyApoFileEffectPolicy();
          _sendVizProducerCommand({
            'cmd': 'apotelemetry',
            'on': true,
            'endpointId': selectedApoEndpointId,
          });
          _toIso?.send({'cmd': 'apopublish'});
        }
        // 模式恢复取证（2026-11-09）：与 isolate 侧
        // 'vaiomode: start requested' 的时间戳对齐，可判「桥是
        // 就绪时起的还是用户点出来的」这一分支。
        dbgLog('ready-restore: audioMode=$audioMode');
        // 全接线：捕获链/ASIO 输入链的恢复（模式簿记仍是
        // vaio，必须按链路合成补发，见上门控）。
        if (pipelineChain == PipelineChain.capture) {
          // 枚举先行（细审 R-A M3）：ready 时 wasapiDevices
          // 尚空，loopback 标志（麦克风 vs 回录）与按名存值
          // 都无从解析——刷新完成后按最新枚举对账起链。
          refreshAudioDevices().then((_) {
            if (pipelineChain == PipelineChain.capture) {
              applyPipelineChain();
            }
          });
        } else if (pipelineChain == PipelineChain.asio) {
          applyPipelineChain();
        }
        // V-01：VAIO 检测此前只有手动按钮触发，启动后 vaioDetectInfo
        // 恒为空 map、驱动行恒显「未检测到」（真机误报根因 A）。就绪后
        // 自动探测一次；isolate 重启（采样率切换等）再 ready 时同样
        // 刷新，保证检测状态与桥现状一致。
        if (PlatformProfile.supportsBridges) {
          refreshVaioDetect();
        }
        // 设备签名看守（2026-11-14）→ 统一系统监听（第四十二
        // 轮 S5）：就绪后启动，系统侧设备变化（改默认/插拔/改
        // 格式/服务重启/APO 拓扑）数秒内自动刷新+调和，不再
        // 依赖手动刷新按钮。幂等，isolate 重启再 ready 不重建。
        startDeviceWatch();
        startLinuxSystemMonitor();
        // 会话回放必须落在音频后端就绪之后：VB/ASIO/VAIO 模式下桥引擎才是
        // 真正的处理路径，提前回放会把插件装到本地引擎、随后建桥时镜像为空
        // （表现为重启后插件未挂载）。
        if (config.autoRestoreSession) {
          replaySessionToEngine();
        }
        // 补发就绪前被丢的参数（2026-12-07）：见 _preReadyParamQueue 注释。
        //
        // 位置很重要：必须排在 asio 请求重放与 session 回放之后。
        //  - 排在最前会插进 asio 请求与 asiomode 之间，破坏「请求先于
        //    asiomode」的顺序约定（asio_virtual_channels_test 已锁死）。
        //  - 排在回放之后，用户就绪前的改动才是最后写下的值——回放清单
        //    是出厂顺序，用户改动理应覆盖它。
        _flushPreReadyParams();
        // 全局旁路必须无条件重放：新 isolate 的局部 bypass 从缺省 false 起，
        // 只有采样率切换才置 _pendingRestartPush——Linux 后端/ALSA 设备、
        // WASAPI retry/fatal 等普通重启若走 pending 门控，UI 显示旁路而
        // 新 isolate 照常处理，听觉与显示相反。模型值是真相源，显式 false
        // 也发（幂等）；桥/APO 发布者由 isolate 在同一命令内同步。
        send({'cmd': 'bypass', 'value': bypass});
        // isolate 重启（采样率切换）：标准 session 回放只管参数，不管音源选择
        // ——这里补推（model 级状态是真相源）。
        if (_pendingRestartPush) {
          _pendingRestartPush = false;
          send({'cmd': 'source51', 'value': source51Mode});
          if (sourceKind.isNotEmpty) {
            // _restartIsolate 开始时已推进 id 并作废旧 isolate 回执；
            // 这里沿用同一 id 重推，新 isolate 以此初始化。
            _sendVizProducerCommand({
              'cmd': 'source',
              'kind': sourceKind,
              'path': sourcePath.isEmpty ? null : sourcePath,
              'sourceReqId': _sourceReqId,
              if (sourceKind == 'tone') 'wave': waveShape,
              if (sourceKind == 'tone') 'freq': waveFreq,
              if (sourceKind == 'tone') 'sweep': waveSweep,
            });
            playing = true;
          } else {
            playing = false;
          }
          _notifyUi();
        }
      case 'fatal':
        engineCoreLatencyMs = 0.0;
        engineComponentLatencyMs.clear();
        setConn(EngineConn.fatal);
        _resetConnectWatchdog();
        fatalMsg = raw['msg'] as String;
        _notifyUi();
        // 设备被占是持续态（对端独占释放前不会好）：backoff 重起，
        // 5 次约 10s 还起不来才认命留 fatal 屏。其它错误直接留屏。
        if (fatalMsg?.contains('0x8889000a') == true ||
            fatalMsg?.contains('0x88890004') == true) {
          _scheduleFatalRetry();
        }
      case 'localBackendState':
        // 非桌面输出平台（Android Batch 1 等）仅记录引擎本地状态，不写 wasapiError。
        androidBackendState = (raw['state'] as String?) ?? '';
        _notifyUi();
      case 'state':
        engineState = raw['state'] as int;
        // 引擎核心链延迟；不覆写设备缓冲路径。
        engineCoreLatencyMs = (raw['latencyMs'] as num).toDouble();
        _mergeEngineComponentLatency(raw['componentLatencyMs']);
        _notifyUi();
      case 'playing':
        if (!sourceEventIsCurrent(raw)) return;
        playing = raw['playing'] as bool;
        if (raw['srcCh'] is int) {
          fileChannels = (raw['srcCh'] as int).clamp(1, 8);
        }
        _notifyUi();
        // 测试源停止后恢复被让位的捕获链（2026-12-29 owner 第一批反馈）。
        if (!playing && sourceKind.isEmpty) {
          restoreCaptureChainAfterSource();
        }
      case 'sourceStartFailed':
        // 只回滚仍属于该请求的乐观状态。用户已切到新源/停止时，
        // 旧请求失败既不能清 sourceKind，也不能改 playing。
        if (!sourceEventIsCurrent(raw)) return;
        playing = false;
        sourceKind = '';
        sourcePaused = false;
        sourcePosRatio = (raw['ratio'] as num?)?.toDouble() ?? 0;
        _notifyUi();
        restoreCaptureChainAfterSource();
      case 'sourcepos':
        // 测试源位置回执（第四十四轮 S4）：驱动文件进度条与
        // 暂停态呈现（本地真游标/桥墙钟估算，isolate 侧节流）。
        if (!sourceEventIsCurrent(raw)) return;
        if (raw['ratio'] is num) {
          sourcePosRatio = (raw['ratio'] as num)
              .toDouble()
              .clamp(0.0, 1.0)
              .toDouble();
        }
        if (raw['paused'] is bool) sourcePaused = raw['paused'] as bool;
        _notifyUi();
      case 'error':
        final msg = raw['msg'] as String;
        dbgLog('engine error raw=$msg'); // B-2：原始串只进 dbgLog
        // 同因抑制：与 guard 拒绝共用一套窗口（isolate 侧 pump 错误已有
        // 3s 节流，但 paramResult 拒绝没有任何节流，UI 侧必须兜底）。
        if (!_admitEngineEvent('error|$msg')) return;
        lastEngineError = msg;
        eventSeq.value = ++_guardSeq;
        _notifyUi();
      default:
        break;
    }
  }

  /// isolate 回执里的机器码 → 本地化文案（M-17，2026-12-20）：isolate 没有文案
  /// 上下文，只回 `hrtf_*` 码；其余 error（引擎原文）原样透出。
  /// 返回 null = 没有错误（非字符串 / 空串）。
  String? _hrtfErrorText(Map raw) {
    final error = raw['error'];
    if (error is! String || error.isEmpty) return null;
    switch (error) {
      case 'hrtf_local_only':
        return l10n.spatialHrtfLocalOnly;
      case 'hrtf_root_failed':
        return l10n.spatialHrtfRootFailed;
      case 'hrtf_shape':
        final detail = raw['detail'];
        return l10n.spatialHrtfShapeError(
            detail is String && detail.isNotEmpty ? detail : l10n.spatialHrtfError,);
      default:
        return error;
    }
  }

  /// E1（2026-12-16）拆分：原 `_onMessage` 里的事件族分支，逐字搬运（按 evt 内层分发）。
  void _onHrtfStatus(Map raw) {
    // RV18-APP-03：回执带上传代际，过期回执（已被 clear/新上传取代）
    // 不得改字段或提交待导入。无 gen 的旧回执按当前代际处理（兼容）。
    final gen = raw['gen'];
    if (gen is num && gen.toInt() != _hrtfUploadGen) return;
    final ackGen = gen is num ? gen.toInt() : _hrtfUploadGen;
    final error = _hrtfErrorText(raw);
    if (error != null) {
      hrtfError = error;
      if (_pendingHrtfImport != null) {
        failPendingHrtfImport(ackGen);
      } else {
        // 恢复路径被引擎拒绝：字段不得谎报已生效（保存文件保留，
        // 切回本地引擎后 replay 仍可恢复）。RV22-APP-05：name 与
        // count/taps 一并清，不得残留「Saved HRIR」。
        hrtfName = '';
        hrtfCount = 0;
        hrtfTaps = 0;
      }
    } else {
      hrtfError = null;
      final count = raw['count'];
      if (count is num) hrtfCount = count.toInt();
      final taps = raw['taps'];
      if (taps is num) hrtfTaps = taps.toInt();
      commitPendingHrtfImport(ackGen);
    }
    _notifyUi();
  }

void _onBackendStatus(Map raw) {
    switch (raw['evt'] as String) {
      case 'wasapiLost':
        // 运行中端点被独占（旧 client 在对端释放前永好不了）：只有还在进程内
        // 模式才重起；用户若已切走（桥模式），忽略（桥侧自有重建/状态）。
        // 第五轮 S2：sysapo 同样忽略——附加模式下本地输出无职责，
        // APO 通道（发布器/telemetry）不随本地输出生死；为它重启
        // isolate 反而把 APO 链路一起陪葬（真机第五轮项 6 实测）。
        if (audioMode != 'vbcallback' &&
            audioMode != 'asio' &&
            audioMode != 'sysapo') {
          _fatalRetries = 0;
          _restartIsolate();
          _notifyUi();
        }
      case 'wasapiError':
        // 输出缺失但引擎正常：不清 fatal、不红屏，设备卡展示原因 + 重试。
        wasapiError = (raw['msg'] as String?) ?? 'output unavailable';
        _notifyUi();
      case 'vbstatus':
        final was = vbActive;
        vbActive = (raw['running'] as bool?) ?? false;
        vbInfo = Map<String, dynamic>.from(raw);
        // 第四十五轮 S3：VB 协商面（系统监听同级事实）——桥
        // status 的 negNbo 折算每组能力（总线恒 8 宽：有整
        // 总线即 8；不足一总线按实数）。变化才重算能力并刷
        // 显示合成（心跳每秒到达，不变即零成本）。
        final negNbo = (raw['negNbo'] as num?)?.toInt() ?? 0;
        final negCh = negNbo >= 8 ? 8 : (negNbo > 0 ? negNbo : null);
        if (negCh != vbNegotiatedCh) {
          vbNegotiatedCh = negCh;
          if (audioMode == 'vbcallback') {
            _displayGen++;
            _sendChCap();
            refreshDisplayChannelCount();
          }
        }
        // 路开关在途收尾（2026-11-07 异步化）：心跳确认目标达成才解除
        // "加载中/释放中"标注与开关禁点；桥停则直接清空，不让界面等到超时。
        if (vbActive) {
          vbReconcileRoutePending();
        } else {
          vbClearRoutePending();
        }
        if (vbActive && !was) {
          // VB 上升沿：清掉上一会话的残留帧，基线归零，活数据随后流入。
          // A5（2026-10-22 审查）：进 VB 时编辑器目标路可能还是上一会话
          // 的 -2 哨兵或已失效路——回落最低有效路，避免插件页落入
          // 「无路可操作」态（A/B 与 Ch 曾被 group=-1 拖活）。
          _fallbackVbPluginEditorGroup();
          _clearVizState();
        }
        // P0-2：1s 心跳只推 hbTick（高频读数组件），粗通知仅在 running
        // 翻转等结构变化时发——避免 IndexedStack 保活后离屏页每秒重建。
        hbTick.value++;
        if (was != vbActive) _notifyUi();
      case 'asiostatus':
        final wasA = asioActive;
        final prevSink = (asioInfo['dawSinkEndpoint'] as String?) ?? '';
        final prevDawCh = (asioInfo['dawCh'] as num?)?.toInt() ?? 0;
        final prevAsioWorkCh = _asioVirtualWorkCh();
        asioActive = (raw['running'] as bool?) ?? false;
        asioInfo = Map<String, dynamic>.from(raw);
        final dawCh = (raw['dawCh'] as num?)?.toInt() ?? 0;
        final telemetryVersion = (raw['version'] as num?)?.toInt() ?? 0;
        final requestSeq = telemetryVersion >= 4
            ? (raw['requestSeq'] as num?)?.toInt()
            : null;
        final writerPid = telemetryVersion >= 4
            ? (raw['writerPid'] as num?)?.toInt()
            : null;
        _observeAsioVirtualTelemetry(
          running: asioActive,
          driverRunning: (raw['driverRunning'] as bool?) ?? asioActive,
          telemetryVersion: telemetryVersion,
          requestSeq: requestSeq,
          writerPid: writerPid,
          dawCh: dawCh,
        );
        final asioWorkCh = _asioVirtualWorkCh();
        // 全面复审 S1（ASIO-3）：起桥失败 note 此前无任何用户可见
        // 面——同 VAIO-5 口径按 note 去重通知一次。
        final asioNote = (raw['note'] as String?) ?? '';
        if (!asioActive && asioNote.isNotEmpty) {
          if (asioNote != lastAsioFailNote) {
            lastAsioFailNote = asioNote;
            postNotice(
              wasA
                  ? l10n.noticeAsioBridgeStopped(asioNote)
                  : l10n.noticeAsioBridgeStartFailed(asioNote),
              level: NoticeLevel.error,
            );
          }
        } else if (asioActive) {
          lastAsioFailNote = '';
        }
        if (asioActive && !wasA) {
          // ASIO 上升沿：同 VB——清残留帧，基线归零。
          _clearVizState();
        }
        // Phase 4：驱动请求重置（kAsioResetRequest，采样率/设备变化等）→
        // 复用热切换（stop→start 新参数；C++ 侧 start 时清标志，不会循环）。
        // 全面复审 S4（ASIO-6）：加在飞去重——桥清标志前心跳连报
        // 多帧，此前每帧重发 restart 令桥反复 stop/start；在飞期
        // 间只发一次，状态回到 resetPending=0 或桥停后才再允许。
        if (asioActive && (raw['resetPending'] as int? ?? 0) == 1) {
          if (!asioResetRestartInFlight) {
            asioResetRestartInFlight = true;
            _sendAsioRestart();
          }
        } else {
          asioResetRestartInFlight = false;
        }
        // 声道面（真机 2026-11-21）：虚拟形态的引擎宽度由 DAW 协商
        // 值决定，App 自身镜像不作数。只有有效宽度真变时才刷显示；
        // 新实例确认或后续协商变化还必须同步能力钳制器。
        if (dawCh != prevDawCh || asioWorkCh != prevAsioWorkCh) {
          _displayGen++;
          if (asioWorkCh != prevAsioWorkCh) _sendChCap();
          refreshDisplayChannelCount();
        }
        // 端点面：汇实际端点 id 变化而本地设备表认不出它 → 主动重扫
        // 一次设备表（同一 id 只扫一次），让「实际生效端点」立刻显示
        // 友好名而不是裸 GUID（此前要等 DAW 重开触发系统事件才有名字）。
        final sinkId = (raw['dawSinkEndpoint'] as String?) ?? '';
        if (sinkId.isNotEmpty &&
            sinkId != prevSink &&
            !_knownEndpointId(sinkId) &&
            sinkId != asioSinkRefreshedFor) {
          asioSinkRefreshedFor = sinkId;
          refreshAudioDevices();
        }
        hbTick.value++;
        if (wasA != asioActive) _notifyUi();
      case 'outputInfo':
        final devRate = (raw['deviceRate'] as num?)?.toInt() ?? 0;
        final devCh = (raw['deviceCh'] as num?)?.toInt() ?? 0;
        final bufFrames = (raw['bufferFrames'] as num?)?.toInt() ?? 0;
        final cur = info;
        final engRate = (raw['engineRate'] as num?)?.toInt() ??
            cur?.engineRate ??
            devRate;
        info = EngineInfo(
          cur?.abi ?? 0,
          cur?.version ?? '',
          devRate,
          devCh,
          bufFrames,
          engineRate: engRate,
        );
        pathLatencyMs = deviceBufferLatencyMs;
        if (devRate > 0) wasapiError = '';
        _notifyUi();
      case 'capturestatus':
        final wasCap = captureActive;
        captureActive = (raw['active'] as bool?) ?? false;
        if (!captureActive) _lastCapturePayloadSig = null; // APP1-23
        captureNote = (raw['note'] as String?) ?? '';
        if (!captureActive) {
          if (captureNote == 'capture-lost') {
            postNotice(l10n.noticeCaptureInterrupted, level: NoticeLevel.warning,);
          } else if (captureNote == 'rate-mismatch') {
            postNotice(l10n.noticeCaptureRateMismatch, level: NoticeLevel.warning,);
          } else if (captureNote == 'output-init-failed') {
            postNotice(l10n.noticeOutputOpenFailed, level: NoticeLevel.error);
          } else if (captureNote == 'capture-init-failed') {
            postNotice(l10n.noticeCaptureDeviceOpenFailed, level: NoticeLevel.error,);
          }
        }
        hbTick.value++;
        if (wasCap != captureActive) _notifyUi();
      case 'vaiostatus':
        final wasV = vaioActive;
        final prevVaioSr = (vaioInfo['sr'] as num?)?.toInt() ?? 0;
        vaioActive = (raw['running'] as bool?) ?? false;
        vaioInfo = Map<String, dynamic>.from(raw);
        final newVaioSr = (raw['sr'] as num?)?.toInt() ?? 0;
        final vaioOutCh = (raw['outCh'] as num?)?.toInt() ?? 0;
        if (vaioActive && newVaioSr > 0 && newVaioSr != prevVaioSr) {
          final cur = info;
          info = EngineInfo(
            cur?.abi ?? 0,
            cur?.version ?? '',
            newVaioSr,
            vaioOutCh > 0 ? vaioOutCh : (cur?.deviceCh ?? 0),
            cur?.bufferFrames ?? 0,
            engineRate: newVaioSr,
          );
          _rebuildEqGridForSampleRate(notify: false);
          pathLatencyMs = deviceBufferLatencyMs;
          _notifyUi();
        }
        // WIN-41（2026-12-28）：解析桥的端点回落状态；回落时底部
        // 提示一次（按请求/实际/原因去重），实际端点仍以桥为准。
        vaioEndpointFallback = raw['fallback'] == true;
        vaioRequestedEndpoint = (raw['requestedEndpoint'] as String?) ?? '';
        vaioFallbackReason = (raw['fallbackReason'] as String?) ?? '';
        // 全面复审 S1（VAIO-5）：起桥失败/泵端点死亡此前只落面板
        // note 行，不在面板就无感——与 capturestatus 的通知口径对
        // 齐：未运行且 note 非空（桥 note 恒为失败形字符串，干净
        // 停止时为空）时按 note 去重通知一次。
        final vaioNote = (raw['note'] as String?) ?? '';
        if (!vaioActive && vaioNote.isNotEmpty) {
          if (vaioNote != lastVaioFailNote) {
            lastVaioFailNote = vaioNote;
            // 端点被占用（0x8889000A）只给一句人话（第四十七
            // 轮 S4，user 裁定）；桥在 isolate 侧有 5s 自愈重
            // 试，占用释放后自动恢复，此通知只报一次现状。
            final shownNote = vaioNote.toUpperCase().contains('0X8889000A')
                ? '该设备正在被另一个人使用'
                : vaioNote;
            postNotice(
              wasV
                  ? l10n.noticeVaioBridgeStopped(shownNote)
                  : l10n.noticeVaioBridgeStartFailed(shownNote),
              level: NoticeLevel.error,
            );
          }
        } else if (vaioActive) {
          lastVaioFailNote = '';
          if (vaioEndpointFallback) {
            final actual = (raw['outputEndpoint'] as String?) ?? '';
            final key =
                '$vaioRequestedEndpoint|$actual|$vaioFallbackReason';
            if (key != lastVaioFallbackKey) {
              lastVaioFallbackKey = key;
              postNotice(
                l10n.noticeVaioEndpointFallback(
                    vaioRequestedEndpoint, actual),
                level: NoticeLevel.warning,
              );
            }
          } else {
            lastVaioFallbackKey = '';
          }
        } else {
          lastVaioFallbackKey = '';
        }
        // APP1-22：自动档桥宽不回写 channelsCount 手动镜像
        // （定案：手动镜像保持用户上次手动值，切回手动按它恢复；
        // 生效宽由 autoEffectiveChannelCount/_sendChCap 派发）。
        if (vaioActive && !wasV) {
          // VAIO 上升沿：清残留帧，基线归零（统一实现另含 GR/
          // 逐声道/输入级——旧 VAIO 块漏清 GR，本次补齐）。
          _clearVizState();
          // 崩溃断路器布防点（2026-12-02 移位）：桥真跑起来
          // 才落标记。此前在四个下发处布防，驱动未装/启动必
          // 失败时也布防，App 被外力杀掉后下次启动凭空跳闸
          // 弹横幅（真机实报）；失败的启动从不布防即无此患。
          _armVaioGuard();
        }
        hbTick.value++;
        if (wasV != vaioActive) _notifyUi();
      case 'vaiodetect':
        // 回程面包屑（第四轮项 5）：detect 的 send/begin/done 三点
        // 已钉，补 UI 收到事件这一点，往返链才闭合——下次闪退若
        // 四点齐全而进程仍死，即可把嫌疑移出 detect 全链路。
        final epsRecv = raw['endpoints'];
        dbgLog(
          'vaiodetect: ui received endpoints=${epsRecv is List ? epsRecv.length : '?'}',
          sync: true,
        );
        vaioDetectInfo = Map<String, dynamic>.from(raw);
        _reconcileVaioRebootPending(vaioDetectInfo);
        deviceScanInFlight = false; // S4：本轮枚举已回
        deviceScanDone = true;
        final waiter = vaioDetectWaiter;
        if (waiter != null && !waiter.isCompleted) waiter.complete();
        vaioDetectWaiter = null;
        _notifyUi();
        // 第五轮 S5 分层钉点：第五轮实测四点（send/begin/done/
        // received）全齐进程仍死——再钉 handler 出口与重建帧两
        // 点。下次闪退：handled 缺失 = 死在 handler 内；handled
        // 有而 settled 缺失 = 死在随后的重建帧；两点全有 = 死因
        // 与本次 detect 往返无关（另查并行原生面）。
        dbgLog('vaiodetect: ui handled', sync: true);
        SchedulerBinding.instance.addPostFrameCallback((_) {
          dbgLog('vaiodetect: frame settled', sync: true);
        });
      case 'asiodrivers':
        // 驱动清单（isolate 内 asio_detect 的结果；桥缺失/无驱动时 note 有原因）。
        asioDrivers = [
          for (final d in (raw['drivers'] as List?) ?? [])
            Map<String, String>.from(d as Map),
        ];
        asioDriversNote = (raw['note'] as String?) ?? '';
        _notifyUi();
      case 'outRecovering':
        // 全面复审 S1（ENG-9）：WASAPI 失效进 30s 恢复窗此前全
        // 静默（界面仍显正常播放）——进窗通知一次。
        postNotice(l10n.noticeOutputDeviceRecovering, level: NoticeLevel.warning,);
      case 'outRecovered':
        postNotice(l10n.noticeOutputDeviceRecovered, level: NoticeLevel.info);
      case 'asioPayloadTruncated':
        // APP1-64：虚拟 ASIO 参数块装不下，载荷尾部的参数没下发到 DAW
        // 侧引擎（DAW 侧停在旧值）。isolate 每段超限只报一次。
        postNotice(
          l10n.noticeAsioParamsTruncated(
              (raw['count'] as num?)?.toInt() ?? 0),
          level: NoticeLevel.warning,
        );
      default:
        break;
    }
  }

  /// E1（2026-12-16）拆分：原 `_onMessage` 里的事件族分支，逐字搬运（按 evt 内层分发）。
  void _onPluginEvent(Map raw) {
    switch (raw['evt'] as String) {
      case 'pluginScanProgress':
        // C2：扫描分块推进中的进度回执（已处理候选 / 候选总数 / 已发现插件）。
        pluginManager.onPluginScanProgress(
          raw['done'] as int? ?? 0,
          raw['total'] as int? ?? 0,
          raw['found'] as int? ?? 0,
        );
        // 不 notifyListeners 由被监听对象自身触发（见 onPluginScanProgress），
        // 这里仅保证 UI 至少刷新一次。
        _notifyUi();
      case 'pluginScanned':
        pluginManager.onPluginScanned(
          raw['count'] as int,
          raw['json'],
          aborted: raw['aborted'] == true,
        );
        _notifyUi();
      case 'pluginList':
        pluginManager.onPluginList(raw['json']);
        _notifyUi();
      case 'pluginLoaded':
        pluginManager.onPluginLoaded(
          raw['path'] as String,
          raw['rc'] as int,
          raw['status'],
        );
        scheduleAutoSave(userEdit: false);
        _notifyUi();
      case 'pluginUnloaded':
        pluginManager.onPluginUnloaded(raw['rc'] as int, raw['status']);
        scheduleAutoSave(userEdit: false);
        _notifyUi();
      case 'pluginBypass':
        pluginManager.onPluginBypass(raw['bypass'] as bool, raw['status']);
        scheduleAutoSave(userEdit: false);
        _notifyUi();
      case 'pluginPdc':
        pluginManager.onPluginPdc(raw['pdc'] as bool, raw['rc'] as int);
        scheduleAutoSave(userEdit: false);
        _notifyUi();
      case 'pluginPdcSync':
        // F2：加载后引擎 PDC 真值同步。引擎侧 setPdc(false) 只有两类
        // 触发：用户命令（走 pluginPdc 回执）与延迟线分配失败的自动
        // 降级——此处 UI 曾为开、引擎为关，只可能是后者：同步开关
        // 显示为关，并经通用通知告知用户（owner 裁定口径）。
        final pdcActual = raw['pdc'] as bool;
        final pdcWas = pluginManager.pdcEnabled;
        pluginManager.syncPdcFromEngine(pdcActual);
        if (pdcWas != pdcActual) scheduleAutoSave(userEdit: false);
        if (pdcWas && !pdcActual) {
          postNotice(l10n.noticePdcAutoOff, level: NoticeLevel.warning);
        }
        _notifyUi();
      case 'pluginStatus':
        pluginManager.onPluginStatus(raw['status']);
        _notifyUi();
      case 'pluginSlotLoaded':
        pluginManager.onPluginSlotLoaded(
          raw['slot'] as int,
          raw['path'] as String,
          raw['rc'] as int,
          raw['status'],
          (raw['stage'] as num).toInt(),
          errorMessage: raw['errorMessage'] as String?,
        );
        scheduleAutoSave(userEdit: false);
        _notifyUi();
      case 'pluginSlotBusy':
        pluginManager.onPluginSlotBusy(raw['slot'] as int, raw['busy'] as bool);
      case 'pluginProbeCrashed':
        // P1（2026-12-07）：挂载前预检期间宿主崩溃。本次加载已被隔离区拦下，
        // 这里登记名单并给出可读原因（下次挂载前直接拦住，不再撞同一个崩溃）。
        pluginManager.onPluginProbeCrashed(
          raw['path'] as String? ?? '',
          raw['id'] as String? ?? '',
          raw['err'] as String? ?? 'host-crashed',
          (raw['exitCode'] as num?)?.toInt() ?? 0,
        );
        _notifyUi();
      case 'pluginProbeTimeout':
        // 2026-12-10：预检超时（宿主仍存活、查询 3s 没回）。不登记崩溃隔离，
        // 记作待决请求，由 UI 页（plugins_page）弹基础选择框问「仍要尝试/取消」。
        // 用户选「仍要尝试」时以 skipProbe=true 重发 pluginSlotLoad。
        pluginManager.onPluginProbeTimeout(
          (raw['slot'] as num?)?.toInt() ?? 0,
          raw['path'] as String? ?? '',
          raw['id'] as String? ?? '',
        );
        _notifyUi();
      case 'pluginProbeExpanded':
        // P1：预检展开出一包多插件的全部条目（P2 据此替换成包裹）。
        // loadedId 是本次实际加载的那一条：状态层要把插槽元数据同步过去，
        // 否则列表里那条会显示成未挂载（path 同、id 不同）。
        pluginManager.onPluginProbeExpanded(
          raw['path'] as String? ?? '',
          raw['plugins'],
          loadedId: raw['loadedId'] as String? ?? '',
        );
        _notifyUi();
      case 'pluginSlotUnloaded':
        pluginManager.onPluginSlotUnloaded(
          raw['slot'] as int,
          raw['rc'] as int,
          raw['status'],
        );
        scheduleAutoSave(userEdit: false);
        _notifyUi();
      case 'pluginSlotBypass':
        pluginManager.onPluginSlotBypass(
          raw['slot'] as int,
          raw['bypass'] as bool,
          raw['status'],
        );
        scheduleAutoSave(userEdit: false);
        _notifyUi();
      case 'pluginSlotStatus':
        // sysapo 下本地句柄只是影子：其处理状态不作数（APO
        // telemetry 才是真相，见 apoPluginStatus）；编辑器打开
        // 态是影子的真实状态，仍照常同步（P1-1 路由锁定）。
        if (modeCaps.pluginProcessing != PluginProcessing.apo) {
          pluginManager.onPluginSlotStatus(
            raw['slot'] as int,
            raw['status'],
            (raw['stage'] as num).toInt(),
          );
          // 全面复审 S1（ENG-1）：本地/桥模式的插件故障边沿此前无
          // 离开插件页的呈现——与 apoPluginStatus 同口径通知。
          for (final e in pluginManager.takeLocalFaultEdges()) {
            postNotice(
              l10n.noticePluginFaultBypassed(
                  e.slot + 1, pluginFaultCategoryText(l10n, e.category),),
              level: NoticeLevel.warning,
            );
          }
        }
        // P1-1 路由锁定轮询兜底：编辑器打开态随 status 回执同步。
        final eoSlot = (raw['slot'] as num?)?.toInt() ?? 0;
        if (raw['editorOpen'] is bool) {
          pluginManager.onSlotEditorOpenPolled(
            eoSlot,
            raw['editorOpen'] as bool,
          );
        }
        // PLG-04：隔离编辑器状态推送失败而被拒开（原生侧一次性标志，
        // 读后清）。底栏 notice 告知用户——重点是「参数未被改动」，
        // 避免用户以为打开失败是因为插件坏了。
        if (raw['editorPushFailed'] == true) {
          postNotice(
            l10n.noticeIsolatedEditorFailed(eoSlot + 1),
            level: NoticeLevel.warning,
          );
        }
        _notifyUi();
      case 'apoPluginStatus':
        {
          // Part I Q2/Q3（D5）：APO 侧槽状态（telemetry 合成）——
          // 合并进槽状态并对新故障边沿发一次性通知（文案口径与
          // 故障呈现裁定一致：已自动旁路、点击旁路重试）。
          final edges = pluginManager.onApoPluginStatuses(
            (raw['slots'] as List?) ?? const [],
          );
          for (final e in edges) {
            postNotice(
              l10n.noticePluginFaultBypassed(
                  e.slot + 1, pluginFaultCategoryText(l10n, e.category),),
              level: NoticeLevel.warning,
            );
          }
          _notifyUi();
        }
      case 'apoPluginStateResult':
        // 影子状态收获结果：仅超限值得打扰用户（其余失败已在
        // isolate 日志留痕，状态保持 APO 侧旧值不致命）。
        pluginManager.onApoPluginStateResult(
          (raw['slot'] as num?)?.toInt() ?? 0,
          raw['auto'] == true,
        );
        if (raw['tooLarge'] == true) {
          postNotice(
            l10n.noticePluginStateTooLargeApo,
            level: NoticeLevel.warning,
          );
        }
      case 'apoBaselineResult':
        // 三动作引擎：基线快照就绪回执（恢复动作可用性）。
        pluginManager.onApoBaselineResult(
          (raw['slot'] as num).toInt(),
          raw['ok'] == true,
        );
      case 'apoRestoreResult':
        // 三动作引擎：恢复回执（失败由管理器出提示）。
        pluginManager.onApoRestoreResult(
          (raw['slot'] as num).toInt(),
          raw['ok'] == true,
          raw['noBaseline'] == true,
        );
      case 'pluginSlotInsertStage':
        pluginManager.onPluginSlotInsertStage(
          raw['slot'] as int,
          (raw['stage'] as num).toInt(),
          raw['rc'] as int,
        );
        scheduleAutoSave(userEdit: false);
        _notifyUi();
      case 'pluginSlotChannels':
        pluginManager.onPluginSlotChannels(
          raw['slot'] as int,
          (raw['mask'] as num).toInt(),
          raw['rc'] as int,
          // A4（2026-10-22 审查）：回执携带下发路由，Dart 按路归位
          // （旧版恒写 _slotChannels，VB 任一路回执即污染 -1 路记忆）。
          group: (raw['group'] as num?)?.toInt() ?? -1,
        );
        scheduleAutoSave(userEdit: false);
        _notifyUi();
      case 'pluginSlotEditorResult':
        // 此前该事件被发出却无人处理：插件原生 GUI 打开失败对用户完全静默。
        final slot = (raw['slot'] as num?)?.toInt() ?? 0;
        final isShow = raw['action'] == 'show';
        final ok = (raw['rc'] as num?)?.toInt() != 0;
        // P1-1：路由锁定状态同步（编辑器开/关回执）。
        pluginManager.onPluginSlotEditorResult(
          slot,
          isShow ? 'show' : 'close',
          ok,
        );
        if (ok) {
          lastInfo = isShow ? '插件 ${slot + 1} 界面已打开' : '插件 ${slot + 1} 界面已关闭';
        } else {
          lastEngineError = isShow
              ? '插件 ${slot + 1} 未能打开界面（该插件可能不提供 GUI，或初始化失败）'
              : '插件 ${slot + 1} 关闭界面失败';
        }
        eventSeq.value = ++_guardSeq;
        _notifyUi();
      case 'componentLatency':
        final comp = raw['comp'] as String? ?? '';
        final rc = (raw['rc'] as num?)?.toInt() ?? -2;
        final samples = (raw['samples'] as num?)?.toInt() ?? 0;
        _onComponentLatencyResult(comp, rc, samples);
      case 'pluginSlotPresetSaved':
        // 全面复审 S1（ENG-3）：预置保存/加载回执此前无消费者，
        // 失败被静默丢弃。rc 契约 1=成功 0=失败（引擎 ABI）。
        if (((raw['rc'] as num?)?.toInt() ?? 0) != 1) {
          postNotice(
            l10n.noticePluginPresetSaveFailed(
                  ((raw['slot'] as num?)?.toInt() ?? 0) + 1,),
            level: NoticeLevel.error,
          );
        }
      case 'pluginSlotPresetLoaded':
        if (((raw['rc'] as num?)?.toInt() ?? 0) != 1) {
          postNotice(
            l10n.noticePluginPresetLoadFailed(
                  ((raw['slot'] as num?)?.toInt() ?? 0) + 1,),
            level: NoticeLevel.error,
          );
        }
      default:
        break;
    }
  }

  /// E1（2026-12-16）拆分：原 `case 'viz':` 分支，逐字搬运。
  void _onViz(Map raw) {
    if (!window.isVisible) {
      // 不可见丢弃此前完全静默，排「帧已发出但界面全黑」时没有
      // 任何证据（2026-12-03 Android 真机复现即卡在这一层没有
      // 日志可看）。按被拒帧计数采样，不以帧率刷屏。
      vizHub.noteFrameRejected();
      if (vizHub.rejectedFrames <= 3 || vizHub.rejectedFrames % 300 == 0) {
        dbgLog(
          'viz: skip (window invisible) '
          'rejected=${vizHub.rejectedFrames}',
        );
      }
      return;
    }
    // active pipeline 代际是主过滤键；来源标签仍负责拒绝同代际的
    // 非预期后端。旧代际必须再清一次，覆盖「清屏通知之后才落地
    // 的旧帧」以及 stop/dispose 边界；未来代际只丢弃，等待控制面对账。
    final rawGeneration = raw['generation'];
    if (rawGeneration is! num) return;
    final frameGeneration = rawGeneration.toInt();
    if (frameGeneration != _vizGeneration) {
      // VIZ-8（2026-11-30 增量审查）：防御性清屏加幂等与
      // 已发布守卫——显示已清零（_vizDisplayCleared）时不
      // 重复清；当前代际已有帧被接受（_vizLastFrameAt 非空，
      // 仅在代际推进/来源对账时置空）时不得擦掉刚 publish
      // 的新帧。此前无条件清屏：迟到旧帧连发会把新帧擦掉
      // 并逐帧重复整套清零+通道数刷新。
      if (frameGeneration < _vizGeneration &&
          !_vizDisplayCleared &&
          _vizLastFrameAt == null) {
        _clearVizState();
      }
      vizHub.noteFrameRejected();
      dbgLog(
        'viz: dropped generation $frameGeneration '
        '(active $_vizGeneration)',
      );
      return;
    }
    // 第二十三轮（按数据来源治理）：只收当前模式预期来源的
    // 帧。切换后旧源的迟到帧（含其断流补帧）不得把已清零的
    // 显示面重新涂回；进程内泵帧无 backend 键，按 'local'。
    // APP1-136：backend 只认字符串，类型不对按「没说」处理（同 VizWire.decode）；
    // 此前 `as String?` 遇非字符串整帧处理抛 TypeError。
    final rawBackend = raw['backend'];
    final vizBackend = rawBackend is String ? rawBackend : 'local';
    if (vizBackend != expectedVizBackend) {
      if (_lastDroppedVizBackend != vizBackend) {
        _lastDroppedVizBackend = vizBackend;
        dbgLog(
          'viz: dropped $vizBackend frame '
          '(expected $expectedVizBackend)',
        );
      }
      vizHub.noteFrameRejected();
      return;
    }
    // 分端点过滤（第四十一轮）：sysapo 帧只收当前选中端点
    // 的（主页声道/频谱跟随选中端点）；切换后的迟到帧丢弃。
    if (vizBackend == 'sysapo' &&
        (raw['endpointId']?.toString() ?? '') != selectedApoEndpointId) {
      vizHub.noteFrameRejected();
      return;
    }
    vizSource = vizBackend;
    // S4 看门狗记账：被接受帧的到达时刻与全静默连续段
    // （电平双表低于 -89 且频谱近零 = 无声帧）。
    // 解析统一走 VizWire（唯一解码点）：缺列补地板值、短列补零、
    // 非数值丢弃，四套后端共用同一口径。解析失败即丢帧，绝不用
    // 空帧污染显示面。
    final frame = VizWire.decode(raw);
    if (frame == null) {
      vizHub.noteFrameRejected();
      if (vizHub.rejectedFrames <= 3 || vizHub.rejectedFrames % 300 == 0) {
        dbgLog(
          'viz: decode-null backend=$vizBackend '
          'keys=${raw.keys.join(",")} '
          'rejected=${vizHub.rejectedFrames}',
        );
      }
      return;
    }
    vizHub.noteFrameAccepted();
    /* 复核（2026-12-17）：S4 看门狗只认「被接受帧」的到达时刻；此前在
     * decode 之前刷新，解码失败帧也会把 stale 计时清零，看门狗永久失明。 */
    _vizLastFrameAt = DateTime.now();
    if (vizHub.acceptedFrames <= 5 || vizHub.acceptedFrames % 300 == 0) {
      dbgLog(
        'viz: ok #${vizHub.acceptedFrames} backend=$vizBackend '
        'l=${frame.levelL.toStringAsFixed(1)} '
        'r=${frame.levelR.toStringAsFixed(1)} '
        'gr=${frame.hasGr ? frame.stageL[25].toStringAsFixed(2) : "-"} '
        'sp0=${frame.spectrum.isEmpty ? "-" : frame.spectrum[0].toStringAsFixed(3)}',
      );
    }
    final frameSilent = frame.silent;
    if (frameSilent) {
      _vizSilentSince ??= _vizLastFrameAt;
    } else {
      _vizSilentSince = null;
      _vizDisplayCleared = false;
    }
    final pcm = raw['pcm'];
    // [W5 ASIO PCM tap] 'engine' 是引擎处理后 PCM 的逐字抽头：
    // local 泵与 ASIO 桥（Client 形态，引擎在 DAW 进程内）都产
    // 这种来源，故不按 vizBackend 限死。'source' 仍是本地输入
    // 原始快照，只允许 local——桥模式没有真实源输入，放行等于
    // 给 projectM 喂伪造 PCM。
    final pcmFromEngine = raw['pcmSource'] == 'engine';
    final pcmFromLocalSource =
        vizBackend == 'local' && raw['pcmSource'] == 'source';
    if ((pcmFromEngine || pcmFromLocalSource) && pcm is List) {
      if (pcm.length <= 1024 && pcm.length.isEven) {
        final samples = <double>[];
        var valid = true;
        // 'engine' snapshots are post-processing PCM tapped
        // verbatim: a hot chain can legitimately exceed +-1.0,
        // and discarding the whole snapshot for one hot sample
        // would keep the projectM session dark forever. Clamp
        // per sample instead (visualization data; the bridge
        // contract range is [-1, 1]). 'source' snapshots keep
        // the strict whole-snapshot validation.
        final fromEngine = raw['pcmSource'] == 'engine';
        for (final value in pcm) {
          if (value is! num) {
            valid = false;
            break;
          }
          var sample = value.toDouble();
          if (fromEngine) {
            if (!sample.isFinite) sample = 0.0;
            if (sample > 1.0) sample = 1.0;
            if (sample < -1.0) sample = -1.0;
          } else if (!sample.isFinite || sample < -1.0 || sample > 1.0) {
            valid = false;
            break;
          }
          samples.add(sample);
        }
        projectmPcmSnapshot.value = valid ? samples : const <double>[];
      } else {
        projectmPcmSnapshot.value = const <double>[];
      }
    } else {
      projectmPcmSnapshot.value = const <double>[];
    }
    // [Phase B 多声道电平] 声道数准入：S3 登记流真值与到达时刻，
    // 显示宽按生效宽钳制；形态切换前生成的迟到帧只更新电平，
    // 不重建已失效的流宽 epoch，因此显示宽沿用现值。
    var displayCh = vizChannelCount.value;
    if (raw['chCount'] != null) {
      final streamAccepted = noteStreamChannelCount(
        frame.channelCount,
        eventTimestampMs: raw['ts'] is num
            ? (raw['ts'] as num).toInt()
            : null,
      );
      if (streamAccepted) {
        displayCh = clampStreamChForDisplay(frame.channelCount);
      }
    }
    // VB 多总线：桥在原生侧把各总线组的逐声道峰值跨组取最大，
    // 并置 vizMerge 标记——此时这组柱描述"系统全声道"，不再
    // 只描述当前最热那条总线的声道。
    final merged = raw['vizMerge'] == true || raw['vizMerge'] == 1;
    vizHub.publish(
      frame,
      displayChannelCount: displayCh,
      mergedChannels: merged,
    );
  }

  /// E1（2026-12-16）拆分：原 `case 'params':` 分支，逐字搬运。
  void _onParams(Map raw) {
    if (raw['failed'] == true) {
      if (_readbackPending) {
        final rid = raw['rid'];
        // RV27-A-04：无 rid 回包（仓内多处 getParams 不带 rid）同样
        // 不得消费当前租约——只认 rid 恰为当前租约的回执。
        if (rid is! num || rid.toInt() != _readbackRequestId) {
          return; // 旧/无 rid 请求的失败回执：不得清掉当前回读租约
        }
        _readbackPending = false;
      }
      return;
    }
    // Root 经典模式：参数全走效果 HAL，本地 isolate 引擎停在缺省链；
    // 采纳它的回读会把 UI 的效果/脚本冲刷回关闭（2026-12-04 真机
    // 实报「打开约 0.5s 后自动关闭」）。attach 期间模型即真相源，
    // 连同 attach 前在途的 getParams 回包一并丢弃。
    if (rootEffectAttached) return;
    // 决策 #4 对账守卫：用户触发（防抖）的回读若在发出后又有新编辑，
    // 则该轮回读已过期——采用会把最新改动回滚成旧值，直接丢弃。
    // 连接期/重放期回读（_readbackPending=false）不设防，照常全量采用。
    if (_readbackPending) {
      final rid = raw['rid'];
      // RV27-A-04：无 rid 回包不得消费租约、也不得绕过过期判定
      // 全量采纳——否则无 rid 回包先清租约，真正的 rid 回包到达时
      // pending 已为 false，过期快照按连接期口径回滚新编辑。
      if (rid is! num || rid.toInt() != _readbackRequestId) {
        return; // 旧/无 rid 请求的迟到回包：不得消费当前租约
      }
      _readbackPending = false;
      if (_lastEditAt > _readbackRequestedAt) return;
    }
    bassOn = (raw['bassEnable'] as int) != 0;
    bassGain = (raw['bassGain'] as num).toDouble();
    // [PATCHED-AuraDSP P-032] 自定义态(-2) 是设计内的合法值
    // （拖滑块后 setReverbCustomParam 置 -2；引擎只认 0..18，故 -2
    // 从不下发）。此前无条件覆盖 → 回读把 -2 改回引擎旧 preset，
    // "自定义"芯片跳回预设芯片。现在本地已是自定义态时保持不动；
    // 本地为显式选择时仍采纳引擎真值（两者本应一致）。
    final rbPreset = raw['reverbPreset'] as int;
    if (reverbPreset != -2) {
      reverbPreset = (rbPreset == 0)
          ? kReverbCuratedPresets.first
          : rbPreset;
    }
    if (raw['reverbEngine'] != null) {
      reverbEngine = (raw['reverbEngine'] as int).clamp(-1, 1);
    }
    if (raw['reverbPredelay'] != null) {
      reverbPredelay = (raw['reverbPredelay'] as num).toDouble().clamp(
        0.0,
        100.0,
      );
    }
    if (raw['reverbLfe'] != null) {
      reverbLfe = (raw['reverbLfe'] as int) != 0;
    }
    // 引擎真相是 0..stereoWidenMax，换算回 UI 显示刻度 0..1。
    // 开关关闭时引擎侧是"静音语义"的 0（_pushStereoChain 的 k=0 直发），
    // 不代表用户滑块记忆——2026-10-19 修复：旧实现无条件回写，用户
    // 关着开关退出后，下次启动回放推 0 → readback 把 UI 滑块清零 →
    // autoSave 再把 0 存回会话（会话记忆被静默销毁；用户打开开关时
    // 又被 setStereoEnabled 的兜底拉回 0.5，表现为"滑块自己跑到 50%"）。
    if (raw['stereoEnable'] != null) {
      stereoOn = (raw['stereoEnable'] as int) != 0;
    }
    if (stereoOn && raw['stereoMix'] != null) {
      stereoMix = ((raw['stereoMix'] as num).toDouble() / stereoWidenMax)
          .clamp(0.0, 1.0,);
    }
    eqOn = (raw['eqEnable'] as int) != 0;
    // [P-031] 声道模式回读此前无人消费：引擎已回读 channelsMode
    // （audio_isolate.dart:931），但 params 事件里没有这一行 → 镜像与
    // 引擎真值永久失联，UI 显示的永远是本地乐观值。此处补上，使
    // "镜像即引擎真相"的注释成立。
    if (raw['channelsMode'] != null) {
      channelsMode = (raw['channelsMode'] as int).clamp(0, 1);
    }
    if (raw['channelsCountMode'] != null) {
      channelsCountMode = (raw['channelsCountMode'] as int).clamp(0, 1);
    }
    if (raw['channelsCount'] != null) {
      final c = raw['channelsCount'] as int;
      if (c == 2 || c == 4 || c == 6 || c == 8) {
        // 虚拟 ASIO 的新档位请求确认前，旧引擎的 2ch 基线回读
        // 不得把两个 UI 控件拉回旧宽度。
        if (_pendingAsioVirtualRequestCh == null) channelsCount = c;
      }
    }
    // X-6 修复配套：dyneq/exciter 的 no-LFE 默认掩码随 channels.count
    // 按布局平移（引擎侧 set_channels_count 完成）。UI 无本地乐观写入
    // 时镜像一直是 fallback 0xF7，必须采纳引擎回读，否则 4ch 下选择器
    // 显示 BR 未选而引擎实际已处理。
    if (raw['dyneqChannels'] != null) {
      _paramValues['dyneq.channels'] = raw['dyneqChannels'];
    }
    if (raw['exciterChannels'] != null) {
      _paramValues['exciter.channels'] = raw['exciterChannels'];
    }
    postGain = (raw['postGain'] as num).toDouble();
    limiterOn = (raw['limiterEnable'] as int) != 0;
    lpEnabled = (raw['lpEnable'] as int) != 0;
    lpStatus = raw['lpStatus'] as int;
    if (raw['lpMcEnable'] != null) {
      lpMcEnabled = (raw['lpMcEnable'] as int) != 0;
    }
    if (raw['lpMcStatus'] != null) {
      lpMcStatus = raw['lpMcStatus'] as int;
      if (lpMcStatus == 1) lpMcError = null;
    }
    if ((lpEnabled && lpStatus == 1) || (lpMcEnabled && lpMcStatus == 1)) {
      scheduleLiveprogProbe(immediate: true);
    }
    convEnabled = (raw['convEnable'] as int) != 0;
    final wasConvReady = convReady;
    convReady = (raw['convReady'] as int) != 0;
    if (wasConvReady != convReady) {
      _invalidateLatencyMeasurements('convolver.enable');
    }
    confirmResourcePathReady(ParamId.convIrPath, convReady);
    // auto-bypass 的另一半：资源在此刻就绪且用户开关为开 → 立即生效，
    // 无需用户再拨一次开关。
    if (convReady && convEnabled) {
      _markSent(ParamId.convEnable);
      send({
        'cmd': 'setParam',
        'id': ParamId.convEnable,
        'value': 1,
        'isFloat': false,
      });
    }
    convFrames = raw['convFrames'] as int;
    convChannels = raw['convChannels'] as int;
    convSrcRate = raw['convSrcRate'] as int;
    convPeak = (raw['convPeak'] as num).toDouble();
    if (raw['convSpectrum'] != null) {
      convSpectrum = (raw['convSpectrum'] as List)
          .map((e) => (e as List).cast<double>().toList())
          .toList();
    } else if (!convReady) {
      convSpectrum = [];
    }
    tubeOn = (raw['tubeEnable'] as int) != 0;
    // P-011：电子管音色/混合/补偿回读
    if (raw['tubeStyle'] != null) {
      tubeStyle = (raw['tubeStyle'] as int).clamp(0, 2);
    }
    if (raw['tubeMix'] != null) {
      tubeMix = (raw['tubeMix'] as num).toDouble().clamp(0.0, 1.0);
    }
    if (raw['tubeCompensation'] != null) {
      tubeCompensation = (raw['tubeCompensation'] as num).toDouble().clamp(
        -12.0,
        12.0,
      );
    }
    xfeedOn = (raw['xfeedEnable'] as int) != 0;
    if (raw['xfeedMode'] != null) xfeedMode = raw['xfeedMode'] as int;
    if (raw['xfeedFcut'] != null) {
      xfeedFcut = (raw['xfeedFcut'] as num).toDouble();
    }
    if (raw['xfeedFeed'] != null) {
      xfeedFeed = (raw['xfeedFeed'] as num).toDouble();
    }
    stereoBandUsed = (raw['stereoBandUsed'] as int) != 0;
    convMix = (raw['convMix'] as num).toDouble();
    // APP1-05：params 回读必须采纳 ddcReady（isolate 已下发），
    // 否则本地/桥模式恒为旧值、自动重开永不触发（仅 APO
    // telemetry 能置位）。与 convReady 同口径。
    final ddcReadyRaw = raw['ddcReady'];
    final wasDdcReady = ddcReady;
    if (ddcReadyRaw is num) {
      ddcReady = ddcReadyRaw != 0;
    } else if (ddcReadyRaw is bool) {
      ddcReady = ddcReadyRaw;
    }
    if (wasDdcReady != ddcReady) {
      _invalidateLatencyMeasurements('ddc.enable');
    }
    confirmResourcePathReady(ParamId.ddcLoad, ddcReady);
    // auto-bypass 的另一半：资源此刻就绪且用户开关为开 → 立即生效。
    // 同样必须直接 send，绕开 _mirror 对 ddcOn 的回写（否则开关被翻回）。
    if (ddcReady && ddcOn && (raw['ddcEnable'] as int) == 0) {
      _markSent(ParamId.ddcEnable);
      send({
        'cmd': 'setParam',
        'id': ParamId.ddcEnable,
        'value': 1,
        'isFloat': false,
      });
    }
    shelfOn = (raw['shelfEnable'] as int) != 0;
    shelfFreq = (raw['shelfFreq'] as num).toDouble().clamp(40.0, 400.0);
    shelfGain = (raw['shelfGain'] as num).toDouble();
    if (raw['shelfChannels'] != null) {
      _paramValues['shelf.channels'] = raw['shelfChannels'] as int;
    }
    if (raw['bassmonoEnable'] != null) {
      bassmonoOn = (raw['bassmonoEnable'] as int) != 0;
    }
    if (raw['bassmonoFreq'] != null) {
      bassmonoFreq = (raw['bassmonoFreq'] as num).toDouble();
    }
    if (raw['bassmonoPairs'] != null) {
      bassmonoPairs = (raw['bassmonoPairs'] as int).clamp(0, 15);
    }
    if (raw['bassmonoMerge'] != null) {
      bassmonoMerge = (raw['bassmonoMerge'] as int).clamp(0, 1);
    }
    if (raw['haasEnable'] != null) {
      haasOn = (raw['haasEnable'] as int) != 0;
    }
    if (raw['haasDelay'] != null) {
      haasDelayMs = (raw['haasDelay'] as num).toDouble();
    }
    if (raw['haasMix'] != null) {
      haasMix = (raw['haasMix'] as num).toDouble();
    }
    if (raw['haasSide'] != null) {
      haasSide = (raw['haasSide'] as int) != 0 ? 1 : 0;
    }
    if (raw['spatialEnable'] != null) {
      spatialOn = (raw['spatialEnable'] as int) != 0;
    }
    if (raw['spatialStyle'] != null) {
      spatialStyle = (raw['spatialStyle'] as int).clamp(0, 3);
    }
    if (raw['spatialRoom'] != null) {
      final v = (raw['spatialRoom'] as num).toDouble();
      spatialRoom = (v * 10000.0).round() / 10000.0;
    }
    if (raw['spatialWidth'] != null) {
      final v = (raw['spatialWidth'] as num).toDouble();
      spatialWidth = (v * 10000.0).round() / 10000.0;
    }
    if (raw['spatialCenter'] != null) {
      final v = (raw['spatialCenter'] as num).toDouble();
      spatialCenter = (v * 10000.0).round() / 10000.0;
    }
    if (raw['spatialOutGain'] != null) {
      spatialOutGain = (raw['spatialOutGain'] as num).toDouble();
    }
    if (raw['spatialAutoGain'] != null) {
      spatialAutoGain = (raw['spatialAutoGain'] as int) != 0;
    }
    if (raw['spatialMix'] != null) {
      spatialMix = (raw['spatialMix'] as num).toDouble();
    }
    if (raw['spatialElevation'] != null) {
      spatialElevation = (raw['spatialElevation'] as num).toDouble();
    }
    if (raw['spatialBinaural'] != null) {
      spatialBinaural = (raw['spatialBinaural'] as int) != 0;
    }
    if (raw['spatialOutput'] != null) {
      spatialOutput = (raw['spatialOutput'] as int).clamp(0, 2);
    }
    if (raw['spatialHeadAzim'] != null) {
      spatialHeadAzim = (raw['spatialHeadAzim'] as num).toDouble();
    }
    if (raw['spatialHeadPitch'] != null) {
      spatialHeadPitch = (raw['spatialHeadPitch'] as num).toDouble();
    }
    if (raw['spatialHeadRoll'] != null) {
      spatialHeadRoll = (raw['spatialHeadRoll'] as num).toDouble();
    }
    if (raw['spatialDistance'] != null) {
      spatialDistance = (raw['spatialDistance'] as num).toDouble();
    }
    if (raw['spatialLateSend'] != null) {
      spatialLateSend = (raw['spatialLateSend'] as num).toDouble();
    }
    if (raw['spatialHrtf'] != null) {
      spatialHrtf = (raw['spatialHrtf'] as int) != 0;
    }
    if (raw['spatialMotion'] != null) {
      spatialMotion = (raw['spatialMotion'] as int).clamp(0, 2);
    }
    if (raw['spatialMotionSpeed'] != null) {
      spatialMotionSpeed = (raw['spatialMotionSpeed'] as num).toDouble();
    }
    if (raw['channelsLayout'] != null) {
      // 5.1.2 已移除：旧引擎回报的 layout=1 不得把 UI 拉回已下线的布局。
      channelsLayout = 0;
    }
    if (raw['spatialHeadTrack'] != null) {
      final nextTrack = (raw['spatialHeadTrack'] as int) != 0;
      if (nextTrack != spatialHeadTrack) {
        spatialHeadTrack = nextTrack;
        // APP-1（2026-11-30 增量审查）：回读翻转必须同步跟踪器
        // 启停——此前只写字段，出现 UI 显示关而 UDP 4242 仍在
        // 监听回写方位（或反之）。只同步不回发 setInt：这是
        // 引擎实况的镜像，不是用户指令。
        _syncHeadTracker();
      }
    }
    if (raw['exciterEnable'] != null) {
      exciterOn = (raw['exciterEnable'] as int) != 0;
    }
    if (raw['exciterAmount'] != null) {
      exciterAmount = (raw['exciterAmount'] as num).toDouble();
    }
    if (raw['exciterHifreq'] != null) {
      exciterHifreq = (raw['exciterHifreq'] as num).toDouble();
    }
    if (raw['exciterEven'] != null) {
      exciterEven = (raw['exciterEven'] as num).toDouble();
    }
    // P-010：每效果输出增益门 + 自动补偿
    if (raw['bassOutGain'] != null) {
      bassOutputGain = (raw['bassOutGain'] as num).toDouble();
    }
    if (raw['bassAutoGain'] != null) {
      bassAutoGain = (raw['bassAutoGain'] as int) != 0;
    }
    if (raw['eqOutGain'] != null) {
      eqOutputGain = (raw['eqOutGain'] as num).toDouble();
    }
    if (raw['eqAutoGain'] != null) {
      eqAutoGain = (raw['eqAutoGain'] as int) != 0;
    }
    if (raw['tubeOutGain'] != null) {
      tubeOutputGain = (raw['tubeOutGain'] as num).toDouble();
    }
    if (raw['tubeAutoGain'] != null) {
      tubeAutoGain = (raw['tubeAutoGain'] as int) != 0;
    }
    if (raw['compOutGain'] != null) {
      compOutputGain = (raw['compOutGain'] as num).toDouble();
    }
    if (raw['compAutoGain'] != null) {
      compAutoGain = (raw['compAutoGain'] as int) != 0;
    }
    if (raw['reverbOutGain'] != null) {
      reverbOutputGain = (raw['reverbOutGain'] as num).toDouble();
    }
    if (raw['reverbAutoGain'] != null) {
      reverbAutoGain = (raw['reverbAutoGain'] as int) != 0;
    }
    if (raw['exciterOversample'] != null) {
      exciterOversample = (raw['exciterOversample'] as int) != 0;
    }
    if (raw['tubeOversample'] != null) {
      tubeOversample = (raw['tubeOversample'] as int) != 0;
    }
    if (raw['limiterRelease'] != null) {
      limiterReleaseMs = (raw['limiterRelease'] as num).toDouble();
    }
    if (raw['limiterThreshold'] != null) {
      limiterThreshold = (raw['limiterThreshold'] as num).toDouble();
    }
    if (raw['limiterLink'] != null) {
      limiterLink = (raw['limiterLink'] as int) != 0;
    }
    if (raw['limiterLookahead'] != null) {
      limiterLookahead = (raw['limiterLookahead'] as int) != 0;
    }
    if (raw['gateHysteresis'] != null) {
      gateHysteresis = (raw['gateHysteresis'] as num).toDouble();
    }
    if (raw['gateRange'] != null) {
      gateRange = (raw['gateRange'] as num).toDouble();
    }
    if (raw['gateHoldMs'] != null) {
      gateHoldMs = (raw['gateHoldMs'] as num).toDouble();
    }
    if (raw['gateEnable'] != null) gateOn = (raw['gateEnable'] as int) != 0;
    if (raw['gateChannels'] != null) {
      _paramValues['gate.channels'] = raw['gateChannels'] as int;
    }
    if (raw['gateThreshold'] != null) {
      gateThreshold = (raw['gateThreshold'] as num).toDouble();
    }
    if (raw['gateAttack'] != null) {
      gateAttackMs = (raw['gateAttack'] as num).toDouble();
    }
    if (raw['gateRelease'] != null) {
      gateReleaseMs = (raw['gateRelease'] as num).toDouble();
    }
    if (raw['gateAutoGain'] != null) {
      gateAutoGain = (raw['gateAutoGain'] as int) != 0;
    }
    if (raw['deesserEnable'] != null) {
      deesserOn = (raw['deesserEnable'] as int) != 0;
    }
    if (raw['deesserFreq'] != null) {
      deesserFreq = (raw['deesserFreq'] as num).toDouble();
    }
    if (raw['deesserAmount'] != null) {
      deesserAmount = (raw['deesserAmount'] as num).toDouble();
    }
    if (raw['deesserThreshold'] != null) {
      deesserThreshold = (raw['deesserThreshold'] as num).toDouble();
    }
    if (raw['deesserChannels'] != null) {
      _paramValues['deesser.channels'] = raw['deesserChannels'] as int;
    }
    if (raw['dyneqEnable'] != null) {
      dyneqOn = (raw['dyneqEnable'] as int) != 0;
    }
    if (raw['dyneqAttack'] != null) {
      dyneqAttackMs = (raw['dyneqAttack'] as num).toDouble();
    }
    if (raw['dyneqRelease'] != null) {
      dyneqReleaseMs = (raw['dyneqRelease'] as num).toDouble();
    }
    if (raw['dyneqB1Attack'] != null) {
      dyneqB1Attack = (raw['dyneqB1Attack'] as num).toDouble();
    }
    if (raw['dyneqB1Release'] != null) {
      dyneqB1Release = (raw['dyneqB1Release'] as num).toDouble();
    }
    if (raw['dyneqB2Attack'] != null) {
      dyneqB2Attack = (raw['dyneqB2Attack'] as num).toDouble();
    }
    if (raw['dyneqB2Release'] != null) {
      dyneqB2Release = (raw['dyneqB2Release'] as num).toDouble();
    }
    if (raw['dyneqB3Attack'] != null) {
      dyneqB3Attack = (raw['dyneqB3Attack'] as num).toDouble();
    }
    if (raw['dyneqB3Release'] != null) {
      dyneqB3Release = (raw['dyneqB3Release'] as num).toDouble();
    }
    if (raw['dyneqLowEnable'] != null) {
      dyneqLowOn = (raw['dyneqLowEnable'] as int) != 0;
    }
    if (raw['dyneqLowFreq'] != null) {
      dyneqLowFreq = (raw['dyneqLowFreq'] as num).toDouble();
    }
    if (raw['dyneqLowQ'] != null) {
      dyneqLowQ = (raw['dyneqLowQ'] as num).toDouble();
    }
    if (raw['dyneqLowGain'] != null) {
      dyneqLowGain = (raw['dyneqLowGain'] as num).toDouble();
    }
    if (raw['dyneqLowRange'] != null) {
      dyneqLowRange = (raw['dyneqLowRange'] as num).toDouble();
    }
    if (raw['dyneqLowThreshold'] != null) {
      dyneqLowThreshold = (raw['dyneqLowThreshold'] as num).toDouble();
    }
    if (raw['dyneqMidEnable'] != null) {
      dyneqMidOn = (raw['dyneqMidEnable'] as int) != 0;
    }
    if (raw['dyneqMidFreq'] != null) {
      dyneqMidFreq = (raw['dyneqMidFreq'] as num).toDouble();
    }
    if (raw['dyneqMidQ'] != null) {
      dyneqMidQ = (raw['dyneqMidQ'] as num).toDouble();
    }
    if (raw['dyneqMidGain'] != null) {
      dyneqMidGain = (raw['dyneqMidGain'] as num).toDouble();
    }
    if (raw['dyneqMidRange'] != null) {
      dyneqMidRange = (raw['dyneqMidRange'] as num).toDouble();
    }
    if (raw['dyneqMidThreshold'] != null) {
      dyneqMidThreshold = (raw['dyneqMidThreshold'] as num).toDouble();
    }
    if (raw['dyneqHighEnable'] != null) {
      dyneqHighOn = (raw['dyneqHighEnable'] as int) != 0;
    }
    if (raw['dyneqHighFreq'] != null) {
      dyneqHighFreq = (raw['dyneqHighFreq'] as num).toDouble();
    }
    if (raw['dyneqHighQ'] != null) {
      dyneqHighQ = (raw['dyneqHighQ'] as num).toDouble();
    }
    if (raw['dyneqHighGain'] != null) {
      dyneqHighGain = (raw['dyneqHighGain'] as num).toDouble();
    }
    if (raw['dyneqHighRange'] != null) {
      dyneqHighRange = (raw['dyneqHighRange'] as num).toDouble();
    }
    if (raw['dyneqHighThreshold'] != null) {
      dyneqHighThreshold = (raw['dyneqHighThreshold'] as num).toDouble();
    }
    if (raw['loudnessEnable'] != null) {
      loudnessOn = (raw['loudnessEnable'] as int) != 0;
    }
    if (raw['loudnessAmount'] != null) {
      loudnessAmount = (raw['loudnessAmount'] as num).toDouble();
    }
    if (raw['bassHarmonics'] != null) {
      bassHarmonics = (raw['bassHarmonics'] as num).toDouble();
    }
    if (raw['bassHarmonicBlend'] != null) {
      bassHarmonicBlend = (raw['bassHarmonicBlend'] as num).toDouble();
    }
    if (raw['bassSubFreq'] != null) {
      bassSubFloor = (raw['bassSubFreq'] as num).toDouble();
    }
    if (raw['bassCutoffF'] != null) {
      bassCutoff = (raw['bassCutoffF'] as num).toDouble();
    }
    if (raw['filterEnable'] != null) {
      filterOn = (raw['filterEnable'] as int) != 0;
    }
    if (raw['filterChannels'] != null) {
      _paramValues['filter.channels'] = raw['filterChannels'] as int;
    }
    if (raw['filterType'] != null) {
      filterType = (raw['filterType'] as int).clamp(0, 2);
    }
    if (raw['filterFreq'] != null) {
      filterFreq = (raw['filterFreq'] as num).toDouble();
    }
    if (raw['filterQ'] != null) {
      filterQ = (raw['filterQ'] as num).toDouble();
    }
    // 预设模式下 fv* 只是 3D 可视化本地值，引擎保留的是自定义参数；
    // 无条件回读会让预设切完后 3D 图“跳两次”，故仅自定义态对账。
    if (reverbPreset == -2) {
      if (raw['fvDecay'] != null) {
        fvDecay = (raw['fvDecay'] as num).toDouble();
      }
      if (raw['fvDamp'] != null) fvDamp = (raw['fvDamp'] as num).toDouble();
      if (raw['fvWet'] != null) fvWet = (raw['fvWet'] as num).toDouble();
      if (raw['fvDry'] != null) fvDry = (raw['fvDry'] as num).toDouble();
    }
    if (raw['compEnable'] != null) compOn = (raw['compEnable'] as int) != 0;
    if (raw['compThreshold'] != null) {
      compThreshold = (raw['compThreshold'] as num).toDouble();
    }
    if (raw['compRatio'] != null) {
      compRatio = (raw['compRatio'] as num).toDouble();
    }
    if (raw['compKnee'] != null) {
      compKnee = (raw['compKnee'] as num).toDouble();
    }
    if (raw['compMix'] != null) {
      compMix = (raw['compMix'] as num).toDouble();
    }
    if (raw['compAttack'] != null) {
      compAttack = (raw['compAttack'] as num).toDouble();
    }
    if (raw['compRelease'] != null) {
      compRelease = (raw['compRelease'] as num).toDouble();
    }
    if (raw['compScHpf'] != null) {
      compScHpf = (raw['compScHpf'] as num).toDouble();
    }
    if (raw['compGranularity'] != null) {
      compGranularity = raw['compGranularity'] as int;
    }
    if (raw['compTfresolution'] != null) {
      compTfresolution = raw['compTfresolution'] as int;
    }
    if (raw['compFreqs'] is List) {
      final list = (raw['compFreqs'] as List)
          .map((e) => (e as num).toDouble())
          .toList();
      for (var i = 0; i < math.min(list.length, compFreqs.length); i++) {
        compFreqs[i] = list[i];
      }
    }
    if (raw['compGains'] is List) {
      final list = (raw['compGains'] as List)
          .map((e) => (e as num).toDouble())
          .toList();
      for (var i = 0; i < math.min(list.length, compGains.length); i++) {
        compGains[i] = list[i];
      }
    }
    /* 2026-12-18（审查 M-5）：多段压限 9 个键此前只发不收——引擎拒绝/钳位
     * 后的真值永远回不到模型（Expert 面板与引擎静默分叉）。回读直接写字段
     * （不经 setter，避免回声下发），区间与 state_effects 的 setter 一致。 */
    if (raw['compMultiband'] != null) {
      compMultiband = (raw['compMultiband'] as int) != 0;
    }
    void readBandDoubles(Object? source, List<double> target, double min,
        double max,) {
      if (source is! List) return;
      for (var i = 0; i < source.length && i < target.length; i++) {
        final v = source[i];
        if (v is num) target[i] = v.toDouble().clamp(min, max);
      }
    }
    void readBandBools(Object? source, List<bool> target) {
      if (source is! List) return;
      for (var i = 0; i < source.length && i < target.length; i++) {
        final v = source[i];
        if (v is bool) {
          target[i] = v;
        } else if (v is num) {
          target[i] = v != 0;
        }
      }
    }
    readBandDoubles(raw['compBandThresholds'], compBandThresholds, -48.0, 0.0);
    readBandDoubles(raw['compBandRatios'], compBandRatios, 1.0, 20.0);
    readBandDoubles(raw['compBandKnees'], compBandKnees, 0.0, 18.0);
    readBandDoubles(raw['compBandAttacks'], compBandAttacks, 0.001, 0.5);
    readBandDoubles(raw['compBandReleases'], compBandReleases, 0.02, 0.5);
    readBandBools(raw['compBandEnables'], compBandEnables);
    readBandBools(raw['compBandSolos'], compBandSolos);
    readBandBools(raw['compBandMutes'], compBandMutes);
    if (raw['arbmagReady'] != null) {
      arbmagReady = (raw['arbmagReady'] as int) != 0;
    }
    if (raw['arbmagNodeCount'] != null) {
      arbmagNodeCount = raw['arbmagNodeCount'] as int;
    }
    /* 字符串回读对账（预设 §8.1 / 调研 §1.2-1.3；null=引擎无副本或超 cap）：
     * - lpCode：编辑器内容即真相（v2 铁律）——只在本地为空时补位，
     *   绝不覆盖用户正在编辑的文本；用于引擎重起后回填与分叉检测。
     * - arbmagString：引擎是已应用曲线的真相源（可能被解析器钳位/规范化），
     *   非空即采纳，m 副本与之对齐。
     * - eqCurve：引擎回显的是下发原串（引擎存原串副本，不重序列化）——
     *   存独立对账字段，不回灌 eqGains/eqFreqs（避免 toStringAsFixed(1)
     *   舍入漂移与用户拖拽打架）。 */
    final rbLp = raw['lpCode'];
    if (rbLp is String &&
        rbLp.isNotEmpty &&
        (lpCode == null || lpCode!.isEmpty)) {
      lpCode = rbLp;
      if (lpEnabled) {
        scheduleLiveprogProbe(multichannel: false, immediate: true);
      }
    }
    final rbArb = raw['arbmagString'];
    if (rbArb is String && rbArb.isNotEmpty && rbArb != arbmagString) {
      arbmagString = rbArb;
    }
    final rbEq = raw['eqCurve'];
    if (rbEq is String) engineEqCurve = rbEq.isEmpty ? null : rbEq;
    if (raw['arbmagEnable'] != null) {
      final en = (raw['arbmagEnable'] as int) != 0;
      if (arbmagReady && arbmagOn && !en) {
        _markSent(ParamId.arbmagEnable);
        send({
          'cmd': 'setParam',
          'id': ParamId.arbmagEnable,
          'value': 1,
          'isFloat': false,
        });
      } else if (!arbmagOn || arbmagReady) {
        arbmagOn = en;
      }
    }

    // P3: 全量回读补齐此前遗漏的 14 类参数（输入/增益/分带/混响/EQ/EEL2/链顺序等）
    if (raw['inputGain'] != null) {
      inputGain = (raw['inputGain'] as num).toDouble();
    }
    if (raw['inputBalanceL'] != null) {
      inputBalanceL = (raw['inputBalanceL'] as num).toDouble();
    }
    if (raw['inputBalanceR'] != null) {
      inputBalanceR = (raw['inputBalanceR'] as num).toDouble();
    }
    // F-06：3..8 声道平衡回读（镜像型参数，写入 _paramValues 供 UI 读取）。
    if (raw['inputBalanceCh'] is List) {
      final list = raw['inputBalanceCh'] as List;
      for (var i = 0; i < list.length && i < 6; i++) {
        _paramValues['input.balance.${i + 3}'] = (list[i] as num).toDouble();
      }
    }
    if (raw['tubeGain'] != null) {
      tubeGain = (raw['tubeGain'] as num).toDouble();
    }
    if (raw['stereoEnable'] != null) {
      stereoOn = (raw['stereoEnable'] as int) != 0;
    }
    if (raw['stereoBands'] is List) {
      final bands = (raw['stereoBands'] as List);
      // B4 对账（D-2）：引擎 raw 值 = (band*stereoMix*2).clamp(0,1)*stereoWidenMax*k，
      // 逆换算回 UI 刻度；stereo 关闭（k=0）或 mix=0 时引擎侧恒 0，跳过对账保留 UI 记忆值。
      if (stereoOn && stereoMix > 0.0 && stereoWidenMax > 0.0) {
        final denom = stereoMix * 2.0;
        for (var i = 0; i < bands.length && i < 5; i++) {
          final eff = (bands[i] as num).toDouble();
          final norm = (eff / stereoWidenMax).clamp(0.0, 1.0);
          stereoBands[i] = (norm / denom).clamp(0.0, 1.0);
        }
      }
    }
    if (reverbPreset == -2 && raw['fvRoomSize'] != null) {
      fvRoomSize = (raw['fvRoomSize'] as num).toDouble();
    }
    if (reverbPreset == -2 && raw['fvWidth'] != null) {
      fvWidth = (raw['fvWidth'] as num).toDouble();
    }
    if (raw['eqBandsCount'] != null) {
      eqBandsCount = raw['eqBandsCount'] as int;
    }
    if (raw['eqFilter'] != null) eqFilter = raw['eqFilter'] as int;
    if (raw['eqInterp'] != null) eqInterp = raw['eqInterp'] as int;
    if (raw['eqQ'] != null) eqQ = (raw['eqQ'] as num).toDouble();
    if (raw['bassMode'] != null) bassMode = raw['bassMode'] as int;
    if (raw['bassIntensity'] != null) {
      bassIntensity = (raw['bassIntensity'] as num).toDouble();
    }
    if (raw['lpParams'] is List) {
      final lpp = (raw['lpParams'] as List);
      for (var i = 0; i < lpp.length && i < 8; i++) {
        lpParams[i] = (lpp[i] as num).toDouble();
      }
    }
    if (raw['chainOrder'] is String &&
        (raw['chainOrder'] as String).isNotEmpty) {
      graphOrder = raw['chainOrder'] as String;
    }

    // P3: 全量同步至通用字典 _paramValues，保证 SSOT 与引擎状态绝对一致
    for (final spec in ParamRegistry.allParams) {
      _paramValues[spec.id] = spec.read(this);
    }

    _notifyUi();
  }

  // ---- 同因事件去重 ----

  /// 同因放行判定。true = 应提示；false = 抑制。
  bool _admitEngineEvent(String key) {
    final now = debugNowOverride ?? DateTime.now().millisecondsSinceEpoch;
    if (key == _lastEventKey && now - _lastEventAt < _kEventDedupWindowMs) {
      _lastEventAt = now;
      _lastEventSuppressed++;
      return false;
    }
    _lastEventKey = key;
    _lastEventAt = now;
    return true;
  }

  // ---- 底层异常信息清除 ----

  void clearAudioError() {
    lastAudioError = null;
    _notifyUi();
  }

  void clearVaioError() {
    lastVaioError = null;
    _notifyUi();
  }

  void clearAsioError() {
    lastAsioError = null;
    _notifyUi();
  }

  void clearApoError() {
    lastApoError = null;
    _notifyUi();
  }

  // ---- 组件延迟实测 ----

  /// 2026-12-21（A 路线）：引擎分组件延迟表（ready/state/手动刷新）。
  void _onLatencyTable(Map raw) {
    _mergeEngineComponentLatency(raw['componentLatencyMs']);
    _notifyUi();
  }

  void _mergeEngineComponentLatency(Object? raw) {
    if (raw is! Map) return;
    // RV22-APP-17：空表/全非法表不覆盖既有引擎表（读表异常回 {}
    // 不得清整表）；NaN/负值过滤，不进徽标与总延迟。
    final entries = raw.entries
        .where((e) => e.key is String && e.value is num)
        .map((e) => MapEntry(e.key as String, (e.value as num).toDouble()))
        .where((e) => e.value.isFinite && e.value >= 0)
        .toList();
    if (entries.isEmpty) return;
    engineComponentLatencyMs
      ..clear()
      ..addEntries(entries);
  }

  void _onComponentLatencyResult(String comp, int rc, int samples) {
    _probing.remove(comp);
    // deviceRate 守卫：采样率未知/为 0 时 samples/deviceRate → NaN/Inf，
    // 会把徽标刷成 "NaN ms"（历史事故）。此时与失败同处理——清除旧值，
    // 卡片 Badge 静默保持「未测量」与 Tooltip 说明。
    if (rc == 0 && deviceRate > 0) {
      _measuredLatencyMs[comp] = samplesToMs(samples, deviceRate);
    } else {
      _measuredLatencyMs.remove(comp);
    }
    _notifyUi();
  }

  /// 触发一次真实脉冲探测。
  /// 关键架构优化：采用独立后台 Isolate.run 异步执行，绝不塞进 audio_isolate 实时音频泵，
  /// 彻底消除测量时因阻塞音频泵循环引发的 WASAPI 缓冲区欠载爆音与声音卡顿。
  ///
  /// 2026-10-18：删除 haas / bass_shaping 两处「假测量」分支（延时 100~120ms
  /// 后把标称值写进 _measuredLatencyMs，冒充实测）。引擎 probe_is_supported
  /// 明确不支持这两者（haas 探针结构性失明，必测出 0ms；bass_shaping 在引擎
  /// 侧的探针名是 shelf，无此 id）。伪造「实测」比报「不可测」更危险，
  /// 现统一由 componentLatency 的 ≈ 标称态如实展示。
  /// APP-12（2026-12-21）：串行队列状态。旧实现每个徽标各自起 400ms 定时器、
  /// 模型侧只有 `_probing.contains(compId)` 去重：不同组件的 Isolate.run+FFI
  /// 探针并发跑，同组件相撞时后发请求直接 return（徽标 `_autoAttempted` 已置位，
  /// 那一轮自动探测就此丢失）。现在所有请求入一条队列，单一 drain 串行执行；
  /// 同组件重复请求重排到队尾；失败按有界次数重排。
  static const int _kLatencyProbeMaxRetries = 2;

  Future<void> refreshComponentLatency(String compId) {
    // RV22-APP-17：手动刷新同时发 latencyRefresh，让引擎表也刷新
    // （此前命令无人发送，手动刷新只跑探针不刷引擎表）。
    _toIso?.send({'cmd': 'latencyRefresh'});
    // 同组件去重并重排到队尾（相撞的请求不丢，等当前这轮跑完一起收敛）。
    // RV22-APP-17：future 绑本组件任务（含重试终态）——drain 已在
    // 运行时不再立即返回，调用方 await 到的必须是自己那一轮完成。
    final existing =
        _latencyProbeQueue.where((e) => e.compId == compId).toList();
    _latencyProbeQueue.removeWhere((e) => e.compId == compId);
    final done = existing.isEmpty ? Completer<void>() : existing.first.done;
    _latencyProbeQueue.add((compId: compId, attempt: 0, done: done));
    unawaited(_drainLatencyProbeQueue());
    return done.future;
  }

  Future<void> _drainLatencyProbeQueue() async {
    if (_latencyProbeRunning) return;
    _latencyProbeRunning = true;
    try {
      while (_latencyProbeQueue.isNotEmpty) {
        final job = _latencyProbeQueue.removeAt(0);
        var ok = false;
        try {
          ok = await _runComponentLatencyProbe(job.compId);
        } catch (e, st) {
          swallowThrottled(e, st, 'latency-probe'); // 异常按失败重排，completer 不得悬挂
        }
        if (!ok && job.attempt < _kLatencyProbeMaxRetries) {
          // 失败重排：排到队尾再试（有界，避免引擎故障时死循环）。
          _latencyProbeQueue.add((
            compId: job.compId,
            attempt: job.attempt + 1,
            done: job.done,
          ));
        } else if (!job.done.isCompleted) {
          job.done.complete();
        }
      }
    } finally {
      _latencyProbeRunning = false;
    }
  }

  /// 单次探针（队列 drain 内串行调用）；返回 false 表示失败、由队列重排。
  Future<bool> _runComponentLatencyProbe(String compId) async {
    // 2026-10-19：haas / spatial 探针已支持，全部组件均可真实测——「三档
    // 口径」的档位 3（结构性不可测）已不存在，全部走引擎脉冲实测。
    if (!AppModel.isLatencyProbeSupported(compId) &&
        !kLatencyProbeAliases.containsKey(compId)) {
      _latencyRefreshTicks[compId] = DateTime.now().millisecondsSinceEpoch;
      _notifyUi();
      return true;
    }

    _latencyEpoch.putIfAbsent(compId, () => 0);
    final epoch = _latencyEpoch[compId]!;
    _probing.add(compId);
    _latencyRefreshTicks[compId] = DateTime.now().millisecondsSinceEpoch;
    _notifyUi();

    // 别名探针——合并卡映射到引擎实名，逐段实测求和。
    final alias = kLatencyProbeAliases[compId];
    final res = latencyProbeResource(compId) ?? '';
    final rate = info?.deviceRate.toDouble() ?? 48000.0;
    final enginePath = AuraDspLib.loadedPath;
    // haas 是纯延迟线，其"算法延迟"= 用户当前设定值。把 live 值传给引擎
    // 的 auradsp_probe_component_current，测出的才是当前口径——否则引擎
    // 会用出厂默认 12ms，与 compute_latency 动态上报脱节。
    // Limiter/post 同理：lookahead=1 才有 1.5ms 延迟线，探针必须按当前
    // 开关设置（2026-12-04：否则刷新实测恒 0.0ms，与标称 1.5ms 打架）。
    final isHaas = compId == 'haas';
    final isLimiter = compId == 'limiter' || compId == 'post';
    final isComp = compId == 'comp';
    final probeArg = isHaas
        ? haasDelayMs
        : (isLimiter
            ? (limiterLookahead ? 1.5 : 0.0)
            : (isComp ? compTfresolution.toDouble() : 0.0));
    final probeChannels = effectiveChannelCount;
    final probeMode = channelsMode;
    final probeBinaural = spatialBinauralActive;

    try {
      final future = latencyProbeExecutorForTesting != null
          ? latencyProbeExecutorForTesting!()
          : Isolate.run(() {
              final l = AuraDspLib.load(enginePath);
              int probeOne(String name) {
                final out = malloc<Uint32>();
                final compPtr = name.toNativeUtf8();
                try {
                  out.value = 0;
                  final p = res.isEmpty ? nullptr : res.toNativeUtf8();
                  try {
                    final rc = l.probeComponentTopology(
                      compPtr,
                      p,
                      probeArg,
                      rate,
                      probeChannels,
                      probeMode,
                      probeBinaural ? 1 : 0,
                      out,
                    );
                    return rc == 0 ? out.value.toInt() : -1;
                  } finally {
                    if (p != nullptr) malloc.free(p);
                  }
                } finally {
                  malloc.free(out);
                  malloc.free(compPtr);
                }
              }

              // 单名直测；别名列表逐段求和（任一段失败即整体失败，不拼凑数字）。
              if (alias == null) {
                final s = probeOne(compId);
                return {'rc': s < 0 ? -1 : 0, 'samples': s < 0 ? 0 : s};
              }
              var total = 0;
              for (final name in alias) {
                final s = probeOne(name);
                if (s < 0) return {'rc': -1, 'samples': 0};
                total += s;
              }
              return {'rc': 0, 'samples': total};
            });
      final result = await future;
      final rc = result['rc'] as int;
      final samples = result['samples'] as int;
      if (_latencyEpoch[compId] != epoch) {
        // 探针在飞期间参数/资源代际已变化：丢弃旧测量并让队列重测新设置。
        _probing.remove(compId);
        return false;
      }
      _onComponentLatencyResult(compId, rc, samples);
      // rc!=0 或采样率未知（deviceRate<=0 时结果被丢弃）都算失败：重排重试。
      return rc == 0 && deviceRate > 0;
    } catch (e, st) {
      swallow(e, st);
      if (_latencyEpoch[compId] == epoch) {
        _onComponentLatencyResult(compId, -2, 0);
      } else {
        _probing.remove(compId);
      }
      return false;
    }
  }

  /// 该组件实测所需的外部资源路径；无则返回 null（走无资源探针）。
  String? latencyProbeResource(String compId) {
    switch (compId) {
      case 'convolver':
        final p = convIrPath;
        return (p != null && p.isNotEmpty && File(p).existsSync()) ? p : null;
      case 'ddc':
        final p = ddcPath;
        return (p != null && p.isNotEmpty && File(p).existsSync()) ? p : null;
      default:
        return null;
    }
  }

  // ---- 探测状态查询 ----

  /// 探测进行中
  bool isProbingLatency(String compId) => _probing.contains(compId);

  /// 统一延迟测量主干路径：异步测试所有已启用的效果器组件并反哺刷新全链路总延迟
  Future<void> refreshAllComponentLatencies() async {
    final activeTargets = <String>[];
    for (final id in kLatencyProbeIds) {
      if (isStageEnabled(id) ||
          (id == 'limiter' && limiterOn)) {
        activeTargets.add(id);
      }
    }

    for (final id in activeTargets) {
      await refreshComponentLatency(id);
    }

    // 测定结果落在各组件的实测延迟表，fullChainLatencyMs 与
    // 端到端 latencyMs 均为派生值、自动同源（第四十四轮 S3），
    // 不再回写任何延迟字段。
  }
}
