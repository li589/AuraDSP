// part of '../state.dart' —— B2 平台分层：Android 捕获与电源语义。
//
// 纯搬移，零行为变更：方法体逐字保留自 state.dart 主类（2026-12-03，B2）。
// 字段与 getter（captureOn / captureEngaged / powerOn / _captureStarting）
// 是 UI 直读的公开面，留在主类；这里只承载方法。
part of '../state.dart';

/// HAL 命名参数 `session.state` 的 40 字节载荷（定长小端）。
///
/// 契约来源 `core/android/hal/include/registrar/Engine.h:52-83`：
/// ```
/// offset  0  int32   state              0=processing 1=pass_through
///                                       2=degraded   3=rebuilding
/// offset  4  int32   reason             0=none 1=unsupported_width
///                                       2=rate_out_of_range 3=engine_reject
///                                       4=geometry_mismatch 5=replay_failed
/// offset  8  int32   rate               处理采样率（HAL open 值）
/// offset 12  int32   channels           数据面宽度（声道数）
/// offset 16  int32   mode               0=矩阵 1=离散
/// offset 20          （4 字节对齐填充，无字段）
/// offset 24  uint64  pinnedGeneration   会话钉住的代际号（8 字节整体读）
/// offset 32  int32   clampedParamCount  被钳制的参数条数
/// offset 36  int32   replayFailed       回放失败的参数条数
/// ```
///
/// 解析是纯函数（[parse]），与轮询解耦：单测可直接构造 40 字节断言字段，
/// 不必启动 HAL。长度为负/不足 40 / null → null（调用方**保持旧值**，
/// 不清零——一次坏帧不等于会话没了）。
class AndroidSessionState {
  const AndroidSessionState({
    required this.state,
    required this.reason,
    required this.rate,
    required this.channels,
    required this.mode,
    required this.pinnedGeneration,
    required this.clampedParamCount,
    required this.replayFailed,
  });

  /// 载荷定长（HAL 侧固定 40 字节；也是 `getParam` 的 capacity）。
  static const int wireBytes = 40;

  /// 状态码（HAL 侧枚举顺序，不得重排）。
  static const int stateProcessing = 0;
  static const int statePassThrough = 1;
  static const int stateDegraded = 2;
  static const int stateRebuilding = 3;

  /// 原因码（状态为 pass_through / degraded 时有意义）。
  static const int reasonNone = 0;
  static const int reasonUnsupportedWidth = 1;
  static const int reasonRateOutOfRange = 2;
  static const int reasonEngineReject = 3;
  static const int reasonGeometryMismatch = 4;
  static const int reasonReplayFailed = 5;

  final int state;
  final int reason;

  /// 处理采样率（Hz）。0 = 未上报。
  final int rate;

  /// 数据面宽度（声道数）。0 = 未上报。
  final int channels;

  /// 声道模式：0=矩阵 1=离散。
  final int mode;

  /// 会话钉住的代际号（uint64）。超过 2^63 时 Dart int 呈负数，仅作
  /// 相等比较用，不做算术。
  final int pinnedGeneration;

  /// 被钳制的参数条数（HAL 当前恒 0，留作未来扩展）。
  final int clampedParamCount;

  /// 回放失败的参数条数（0 = 全部成功）。
  final int replayFailed;

  bool get isProcessing => state == stateProcessing;

  bool get isPassThrough => state == statePassThrough;

  bool get isDegraded => state == stateDegraded;

  bool get isRebuilding => state == stateRebuilding;

  /// AND-17：degraded 但引擎仍在处理（换率/RESET 后部分参数未回放成功）。
  /// 与「引擎没建成」的 degraded 区分：后者旁通，前者不旁通。
  bool get isReplayDegraded => isDegraded && reason == reasonReplayFailed;

  /// 会话处于「未按会话参数处理」的旁通/降级态——UI 需额外交代原因。
  /// replay_failed 的 degraded 仍在处理，不算旁通。
  bool get isBypassed => isPassThrough || (isDegraded && !isReplayDegraded);

  /// 数据面宽度按显示口径归桶（2/4/6/8），与显示侧 `_normCh` 同源。
  int get displayChannels => normChannels(channels);

  /// 归桶规则（与 state_audio_modes 的 `_normCh` 一致）。
  static int normChannels(int ch) =>
      ch >= 8 ? 8 : (ch >= 6 ? 6 : (ch >= 4 ? 4 : 2));

  /// 解析 HAL 载荷；不可解析（null / 长度 < [wireBytes]）→ null。
  static AndroidSessionState? parse(Uint8List? bytes) {
    if (bytes == null || bytes.length < wireBytes) return null;
    final d = ByteData.sublistView(bytes);
    return AndroidSessionState(
      state: d.getInt32(0, Endian.little),
      reason: d.getInt32(4, Endian.little),
      rate: d.getInt32(8, Endian.little),
      channels: d.getInt32(12, Endian.little),
      mode: d.getInt32(16, Endian.little),
      // 代际号必须整体读 8 字节：拆两个 int32 手工拼会在高位进位时错位
      // （真机上首次跨 2^31 才会现形，最坏是永久失配的假「新会话」）。
      pinnedGeneration: d.getUint64(24, Endian.little),
      clampedParamCount: d.getInt32(32, Endian.little),
      replayFailed: d.getInt32(36, Endian.little),
    );
  }

  @override
  String toString() => 'AndroidSessionState(state: $state, reason: $reason, '
      'rate: $rate, channels: $channels, mode: $mode, '
      'gen: $pinnedGeneration, clamped: $clampedParamCount, '
      'replayFailed: $replayFailed)';
}

/// Android 无 Root 捕获的电源开关语义（其余平台走 toggleBypass）。
/// SystemFx 同步签名（APP1-27，纯函数）：必须覆盖 _systemFxParams
/// 全部字段——旧签名漏 freqs/bassCutoff，单独改动不触发同步。
String systemFxSignature(Map<String, Object?> p) {
  String nums(String k) => ((p[k] as List?) ?? const [])
      .map((e) => (e as num).toStringAsFixed(2))
      .join(',');
  return '${nums('freqs')}|${nums('gains')}|${p['preampDb']}|'
      '${p['bassOn']}|${p['bassGain']}|${p['bassCutoff']}|'
      '${p['compOn']}|${p['compThreshold']}|${p['compRatio']}|'
      '${p['compKnee']}|${p['compAttack']}|${p['compRelease']}|'
      '${p['limiterOn']}|'
      '${p['limiterThreshold']}|${p['limiterReleaseMs']}';
}

extension AudioAndroidState on AppModel {
  /// 电源开关（主页方形按钮与窄屏底栏圆按钮共用）。
  ///
  /// 桌面 = 纯引擎旁路切换，行为与 [toggleBypass] 完全一致。
  /// Android = 起停无 Root 捕获：开关语义统一为「是否在接管声音」——
  /// 捕获起来就把引擎从旁路放出来，停掉捕获就回旁路。否则会出现
  /// 开关是灭的、声音却还在被处理（或者反过来）的自相矛盾。
  ///
  /// 独占（`rootless` 模式）：媒体流压零、处理音走通知/闹钟流（S1 定稿）。
  /// 前置不满足（媒体音量为 0 或通知/闹钟流均不可用）时明确阻止启动并提示。
  ///
  /// 附加（`rootless_attach`）：抓全部应用，逐会话静音原声（系统内置
  /// AudioEffect），处理声走普通媒体流；不依赖 Shizuku。DUMP 权限可经
  /// Shizuku 一次性授予或 ADB 授权；缺权限时仍启动并如实警告。
  ///
  /// Shizuku（`rootless_shizuku`）：按 config.androidCaptureUids 白名单
  /// 捕获并逐会话静音选中应用原声；Shizuku 未就绪时回退为全量附加并提示。
  /// Root 两模式（经典/增强）走效果 attach（B5c/B5d），当前不接捕获。
  Future<void> togglePower() async {
    if (audioMode == AndroidProcessingMode.systemFx.id) {
      await _toggleSystemFx();
      return;
    }
    final rootMode = AndroidProcessingMode.fromId(audioMode);
    if (rootMode != null && rootMode.requiresRoot) {
      // Root 两模式走效果 attach（B5c 经典；增强 B5d 待开放）：
      // DSP 在效果 HAL 进程运行，不依赖本地引擎句柄与捕获管线。
      await _toggleRootEffect(rootMode);
      return;
    }
    if (!audioCapture.supported) {
      toggleBypass();
      return;
    }
    if (captureOn) {
      final op = ++_captureOpGen;
      // 原生随后还会推一次 capturing=false；本地先落地，避免开关抖动
      captureOn = false;
      captureExclusive = false;
      _captureOrphanPending = false;
      _setBypass(true);
      _notifyUi();
      await audioCapture.stop();
      if (_disposed || op != _captureOpGen) return;
      return;
    }
    if (engineHandle == 0) {
      postNotice(l10n.noticeEngineNotReady, level: NoticeLevel.warning);
      return;
    }
    final op = ++_captureOpGen;
    final targetMode = audioMode;
    // 独占仅 rootless；附加/Shizuku 模式逐会话静音原声（输出走媒体流）。
    var output = 'music';
    var mute = false;
    var muteSessions = false;
    var attachNoDump = false;
    String? exclusiveFallback;
    var captureUids = const <int>[];
    if (targetMode == 'rootless') {
      final out = await audioCapture.exclusiveOutput();
      if (_disposed || op != _captureOpGen || audioMode != targetMode) return;
      if (out != null) {
        output = out;
        mute = true;
      } else {
        // 2026-12-04：独占不可用（媒体音量为 0、通知流与闹钟流都不可用）时
        // 不再静默回退混音——那等于原声+处理声重叠（双重音频）。
        // 明确阻止启动并给出可执行的修复指引。
        postNotice(
          l10n.noticeExclusiveUnavailableVolume,
          level: NoticeLevel.warning,
        );
        return;
      }
    } else if (targetMode == 'rootless_attach') {
      // 不强制依赖 Shizuku；若恰好已授权 Shizuku，顺手一次性授予 DUMP，
      // 让会话表直读生效（之后无需 Shizuku 服务继续运行）。
      if (!androidModeProbe.dumpGranted &&
          androidModeProbe.shizukuRunning &&
          androidModeProbe.shizukuGranted) {
        await shizuku.grantSelf();
        if (_disposed || op != _captureOpGen || audioMode != targetMode) return;
        await refreshAndroidModeProbe();
        if (_disposed || op != _captureOpGen || audioMode != targetMode) return;
      }
      attachNoDump = !androidModeProbe.dumpGranted;
      muteSessions = true;
    } else if (targetMode == 'rootless_shizuku') {
      final ready =
          androidModeProbe.shizukuRunning && androidModeProbe.shizukuGranted;
      muteSessions = true;
      if (ready) {
        captureUids = List<int>.from(config.androidCaptureUids);
      } else {
        exclusiveFallback = l10n.noticeExclusiveFallbackShizuku;
      }
    }
    // 授权框一开 App 就进 paused，生命周期侧会去停保活服务；先置位让那边
    // 别停，否则授权回来时服务已被销毁，捕获刚起步就被掐掉。
    _captureStarting = true;
    final r = await audioCapture.start(
      engineHandle,
      frames: kAndroidCaptureFrames,
      sampleRate: kAndroidCaptureRate,
      output: output,
      muteMedia: mute,
      uids: captureUids,
      muteSessions: muteSessions,
    );
    if (_disposed || op != _captureOpGen || audioMode != targetMode) {
      if (op == _captureOpGen) _captureStarting = false;
      if (r.started) {
        if (op != _captureOpGen && _captureStarting) {
          // 新一次 start 在飞：由它结算旧捕获，成功则接管、失败则 stop。
          _captureOrphanPending = true;
        } else if (!captureOn) {
          unawaited(audioCapture.stop());
          _captureOrphanPending = false;
        }
      }
      return;
    }
    _captureStarting = false;
    if (r.started) {
      _captureOrphanPending = false;
      // 服务已受理（授权通过）；泵真正跑起来还会推一次 state 确认。
      // 这里先置位是为了让 UI 立刻有反馈，后续失败由 state 的 error 纠正。
      captureOn = true;
      captureExclusive = mute;
      _setBypass(false);
      final bool warn = exclusiveFallback != null || attachNoDump;
      final String notice;
      if (mute) {
        notice = output == 'alarm'
            ? l10n.noticeExclusiveStartedAlarm
            : l10n.noticeExclusiveStarted;
      } else if (exclusiveFallback != null) {
        notice = exclusiveFallback;
      } else if (targetMode == 'rootless_attach') {
        notice = attachNoDump
            ? l10n.noticeAttachNoDump
            : l10n.noticeAttachStarted;
      } else {
        notice = captureUids.isNotEmpty
            ? l10n.noticeCaptureSelectedApps
            : l10n.noticeCaptureSystemAudio;
      }
      postNotice(
          notice,
          level: warn ? NoticeLevel.warning : NoticeLevel.info);
    } else {
      if (_captureOrphanPending) {
        _captureOrphanPending = false;
        unawaited(audioCapture.stop());
      }
      if (r.error == 'denied') {
        postNotice(l10n.noticeCapturePermissionDenied, level: NoticeLevel.warning);
      } else if (r.error == 'superseded') {
        // 连点电源开关：后一次接管，前一次静默退出，不打扰用户
      } else {
        postNotice(l10n.noticeCaptureStartFailed(r.error ?? ''),
            level: NoticeLevel.warning);
      }
    }
    _notifyUi();
  }

  /// Root 模式电源语义（B5c）：attach = 开，detach = 关。
  ///
  /// 前置（模块在位 + root 可用）不满足时如实提示、保持原声；
  /// attach 失败按短码翻译，绝不留下「开关亮着但没在处理」的假象。
  Future<void> _toggleRootEffect(AndroidProcessingMode mode) async {
    if (rootEffectAttached) {
      final op = ++_rootEffectOpGen;
      _stopRootVizPolling();
      _stopRootEnhancedWatcher();
      rootEffectAttached = false;
      _setBypass(true);
      _notifyUi();
      await rootEffect.detach();
      if (_disposed || op != _rootEffectOpGen) return;
      postNotice(l10n.noticeSystemProcessingStopped, level: NoticeLevel.info);
      return;
    }
    if (mode == AndroidProcessingMode.rootEnhanced) {
      await _startRootEnhanced();
      return;
    }
    final avail =
        AndroidModeResolver(probe: androidModeProbe).availability(mode);
    if (!avail.available) {
      postNotice(_modeUnavailableText(avail.reason),
          level: NoticeLevel.warning);
      return;
    }
    final op = ++_rootEffectOpGen;
    final targetModeId = mode.id;
    final r = await rootEffect.attach(session: 0);
    if (_disposed || op != _rootEffectOpGen || audioMode != targetModeId) {
      if (r.attached && (_disposed || audioMode != targetModeId)) {
        unawaited(rootEffect.detach());
      }
      return;
    }
    if (r.attached) {
      rootEffectAttached = true;
      _setBypass(false);
      // attach 后立刻回放全量会话参数（Root 经典参数通道）：新效果实例
      // 从引擎缺省链起步，不回放就等于「接了效果但全是默认值」。
      // 回放走的 setParam 会经 send() 路由到本效果实例。
      unawaited(replaySessionToEngine());
      _startRootVizPolling();
      postNotice(l10n.noticeRootClassicAttached, level: NoticeLevel.info);
    } else {
      _stopRootVizPolling();
      postNotice(_rootEffectErrorText(r.error), level: NoticeLevel.warning);
    }
    _notifyUi();
  }

  // ---- 增强模式（B5d）：按名单 per-session attach ----
  //
  // 策略（方案 §2.5）：枚举当前活跃会话（跳过 session 0），对名单内 app 的
  // 每个会话各 attach 一个效果实例；名单外会话不 attach = 直通。
  // 名单为空 = 处理全部应用（与 Shizuku 模式同一口径，复用同一份 uid 名单）。
  //
  // 对账在独立 root 守护进程里做（app_process + watch_daemon.dex）：
  // 真机实证 App 退后台约 5s 后整个 UID 的 cgroup 被 OEM 冻结（FGS 在跑、
  // Doze 白名单与悬浮窗权限均不豁免），进程内轮询——Dart 或 Java——都会停；
  // root 进程不在 apps/uid_* 组，不受影响。Dart 这里只负责电源起停、
  // 名单同步，以及前台 2s 读一次守护缓存刷新 UI。

  static const int _rootEnhancedUiRefreshMs = 2000;

  /// 电源开启：启动原生守望（待命态电源亮）。名单内应用出声后自动接入；
  /// 暂无活跃会话时保持待命，不报错。
  Future<void> _startRootEnhanced() async {
    final mode = AndroidProcessingMode.rootEnhanced;
    final avail =
        AndroidModeResolver(probe: androidModeProbe).availability(mode);
    if (!avail.available) {
      postNotice(_modeUnavailableText(avail.reason),
          level: NoticeLevel.warning);
      return;
    }
    final op = ++_rootEffectOpGen;
    final ok = await rootEffect.startWatcher(config.androidCaptureUids);
    if (_disposed || op != _rootEffectOpGen || audioMode != mode.id) {
      // APP1-29：仍在增强模式说明新一轮 start 已接管守望，
      // 旧完成不得 stopWatcher 误杀；仅切离模式才停。
      if (audioMode != mode.id) unawaited(rootEffect.stopWatcher());
      // 起守望的半路被切走：电源没亮起来，显示面同样归零（否则
      // 上一轮attach/上一条链的旧帧会留在这条被作废的链上）。
      if (!_disposed) _clearVizState();
      return;
    }
    if (!ok) {
      postNotice(_rootEffectErrorText('no_module'), level: NoticeLevel.warning);
      return;
    }
    rootEffectAttached = true; // 已启用（待命也算，电源亮）
    _rootEnhancedSessions.clear();
    _setBypass(true);
    // 全量参数先注入一次：原生守望会缓存最近 SET 值并回放到之后才
    // attach 的会话实例（Dart 后台停转时参数链路唯一依靠）。
    unawaited(replaySessionToEngine());
    _startRootEnhancedUiRefresh();
    _startRootVizPolling();
    _notifyUi();
    postNotice(
      config.androidCaptureUids.isEmpty
          ? l10n.noticeEnhancedOnAllApps
          : l10n.noticeEnhancedOnWaiting,
      level: NoticeLevel.info,
    );
  }

  void _startRootEnhancedUiRefresh() {
    _rootEnhancedPollTimer?.cancel();
    _rootEnhancedPollTimer = Timer.periodic(
      const Duration(milliseconds: _rootEnhancedUiRefreshMs),
      (_) {
        if (_rootEnhancedUiTickInFlight) return;
        unawaited(_rootEnhancedUiTick());
      },
    );
    unawaited(_rootEnhancedUiTick());
  }

  /// App 重启后与守护进程对齐：上次电源未关就退出/被杀时，守护进程
  /// 仍在守望并挂着效果——恢复「电源亮 + 已接入计数」，避免界面说
  /// 已停止、声音却还在被处理的自相矛盾。
  Future<void> adoptWatchDaemonIfRunning() async {
    if (_disposed || rootEffectAttached) return;
    if (audioMode != AndroidProcessingMode.rootEnhanced.id) return;
    // APP1-29：等待期切模式/新 start 都会推进代际，旧 adopt
    // 完成不得置 attached/启动轮询。
    final op = _rootEffectOpGen;
    final st = await rootEffect
        .watcherStatus()
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
    if (_disposed ||
        op != _rootEffectOpGen ||
        audioMode != AndroidProcessingMode.rootEnhanced.id ||
        rootEffectAttached ||
        st == null ||
        !st.watching) {
      return;
    }
    rootEffectAttached = true;
    _rootEnhancedSessions
      ..clear()
      ..addAll(st.attached);
    rootSessions = st.sessions;
    _setBypass(_rootEnhancedSessions.isEmpty);
    unawaited(refreshAppIconsForSessions());
    _startRootEnhancedUiRefresh();
    _startRootVizPolling();
    postNotice(l10n.noticeEnhancedStillRunning, level: NoticeLevel.info);
    _notifyUi();
  }

  void _stopRootEnhancedWatcher() {
    _rootEnhancedPollTimer?.cancel();
    _rootEnhancedPollTimer = null;
    _rootEnhancedUiTickSeq++;
    _rootEnhancedUiTickInFlight = false;
    _rootEnhancedSessions.clear();
    rootSessions = const <RootSessionInfo>[];
    // 关电源/切模式即清屏（P3 收尾）：守望一停，HAL 不再产帧，显示面
    // 上残留的旧帧就是「停止后频谱还在动」的假象。清理放在停轮询
    // 之后、返回之前，且 _detachRootEffectQuiet 复用本函数——
    // 一条 detach 链只清一次。dispose 期间跳过（不必再动显示面）。
    if (!_disposed) _clearVizState();
    unawaited(rootEffect.stopWatcher());
  }

  /// 前台状态刷新：读守护进程缓存（attach 真值 + 会话表），不触发 su。
  /// 后台期间本定时器同样会停——不影响对账（在守护进程里），回前台追平。
  @visibleForTesting
  Future<void> debugRootEnhancedUiTick() => _rootEnhancedUiTick();

  Future<void> _rootEnhancedUiTick() async {
    if (_disposed ||
        !rootEffectAttached ||
        audioMode != AndroidProcessingMode.rootEnhanced.id ||
        _rootEnhancedUiTickInFlight) {
      return;
    }
    final seq = ++_rootEnhancedUiTickSeq;
    _rootEnhancedUiTickInFlight = true;
    try {
      final st = await rootEffect
          .watcherStatus()
          .timeout(const Duration(seconds: 8), onTimeout: () => null);
      // 期间 stopWatcher/新 attach 已推进 seq：旧快照不得清空新会话表。
      if (seq != _rootEnhancedUiTickSeq) return;
      if (_disposed ||
          !rootEffectAttached ||
          audioMode != AndroidProcessingMode.rootEnhanced.id) {
        return;
      }
      if (st == null) return; // 通道故障：保持上一次显示
      final hadNone = _rootEnhancedSessions.isEmpty;
      _rootEnhancedSessions
        ..clear()
        ..addAll(st.attached);
      rootSessions = st.sessions;
      _setBypass(_rootEnhancedSessions.isEmpty);
      unawaited(refreshAppIconsForSessions());
      if (hadNone && _rootEnhancedSessions.isNotEmpty) {
        postNotice(
            l10n.noticeEnhancedSessionsJoined(_rootEnhancedSessions.length),
            level: NoticeLevel.info);
      }
      _notifyUi();
    } finally {
      if (seq == _rootEnhancedUiTickSeq) {
        _rootEnhancedUiTickInFlight = false;
      }
    }
  }

  /// 拉一次会话表（Root 增强设置页名单用；su 身份，不依赖 Shizuku）。
  Future<void> refreshRootSessions() async {
    final list = await rootEffect.sessions();
    if (_disposed) return;
    if (list == null) {
      postNotice(l10n.noticeSessionListFailed, level: NoticeLevel.warning);
      return;
    }
    rootSessions = list;
    _notifyUi();
    unawaited(refreshAppIconsForSessions());
  }

  String _modeUnavailableText(ModeUnavailableReason reason) {
    switch (reason) {
      case ModeUnavailableReason.rootMissing:
        return l10n.noticeModeRootMissing;
      case ModeUnavailableReason.moduleMissing:
        return l10n.noticeModeModuleMissing;
      case ModeUnavailableReason.shizukuMissing:
        return l10n.noticeModeShizukuMissing;
      case ModeUnavailableReason.none:
        return '';
    }
  }

  String _rootEffectErrorText(String? code) {
    switch (code) {
      case 'no_module':
        return l10n.noticeModeModuleMissing;
      case 'denied':
        return l10n.noticeRootEffectDenied;
      case 'unsupported':
        return l10n.noticeRootEffectUnsupported;
      default:
        return l10n.noticeRootEffectFailed(code ?? 'unknown');
    }
  }

  /// 静默释放 Root 效果（模式切走时用，不打扰用户）。
  Future<void> _detachRootEffectQuiet() async {
    final op = ++_rootEffectOpGen;
    _stopRootVizPolling();
    // 本函数不另行清屏：_stopRootEnhancedWatcher 已在停轮询之后清一次，
    // 这里再清就是同一条 detach 链清两遍（会白扔一次通道数刷新）。
    _stopRootEnhancedWatcher();
    if (rootEffectAttached) {
      rootEffectAttached = false;
      _setBypass(true);
      _notifyUi();
    }
    await rootEffect.detach();
    if (_disposed || op != _rootEffectOpGen) return;
  }

  /// 静默停捕获（切入 Root / 系统全局模式时用）。
  Future<void> _stopCaptureQuiet() async {
    final op = ++_captureOpGen;
    _captureStarting = false;
    if (captureOn) {
      captureOn = false;
      captureExclusive = false;
      _setBypass(true);
      _notifyUi();
    }
    await audioCapture.stop();
    if (_disposed || op != _captureOpGen) return;
  }

  // ---- Root 经典模式 viz 反向上行（2026-12-04） ----
  //
  // Root 模式 DSP 在效果 HAL 进程运行，本地 isolate 不处理系统音频，
  // 拿不到 viz 帧（表现为电平恒 -∞、频谱/可视化全黑）。attach 期间按
  // 40ms 轮询 HAL 的 `viz.frame`（engine auradsp_viz_frame），投进与
  // isolate 完全相同的 viz 事件路径——显示、看门狗、声道宽零分叉。

  static const int _rootVizPollMs = 40;

  void _startRootVizPolling() {
    _rootVizPollTimer?.cancel();
    _rootSessionPollTick = 0; // 首 tick 立刻读一次会话状态，UI 不空等 0.5s
    _rootVizPollTimer = Timer.periodic(
      const Duration(milliseconds: _rootVizPollMs),
      (_) => unawaited(_pollRootViz()),
    );
  }

  void _stopRootVizPolling() {
    _rootVizPollTimer?.cancel();
    _rootVizPollTimer = null;
    _rootVizPollInFlight = false;
    _rootVizLastSeq = -1; // R5：新一轮 attach 从头计 seq，不沿用上一会话的序号
    _rootSessionPollInFlight = false;
    _rootSessionPollTick = 0;
    // detach / 切模式 / 销毁：会话遥测作废（回到「未知」），否则上一次
    // attach 的采样率会在停下之后继续冒充真值。
    _clearRootSessionTelemetry();
    _rootLpStatusTimer?.cancel();
    _rootLpStatusTimer = null;
  }

  /// LiveProg 编译结果回读（HAL `liveprog.status`）：0=无代码 1=编译成功
  /// <0=语法错误码。两段式（350ms/950ms）——大脚本编译需要一点时间，
  /// 一次读太早会仍拿到 0。
  void _scheduleRootLiveprogStatusProbe({bool mc = false}) {
    _rootLpStatusTimer?.cancel();
    var attempt = 0;
    void tick() {
      if (!rootEffectAttached) return;
      unawaited(_readRootLiveprogStatus(mc: mc));
      attempt++;
      if (attempt < 2) {
        _rootLpStatusTimer = Timer(const Duration(milliseconds: 600), tick);
      }
    }

    _rootLpStatusTimer = Timer(const Duration(milliseconds: 350), tick);
  }

  Future<void> _readRootLiveprogStatus({required bool mc}) async {
    if (!rootEffectAttached) return;
    final bytes = await rootEffect.getParam(
        mc ? 'liveprogmc.status' : 'liveprog.status', 4);
    if (!rootEffectAttached || bytes == null || bytes.length < 4) return;
    final status = ByteData.sublistView(bytes).getInt32(0, Endian.little);
    if (mc) {
      lpMcStatus = status;
      if (status == 1) lpMcError = null;
      // Root HAL 没有逐请求回执：读回状态即收口「编译中」（见
      // LiveprogCompileTracker）。
      lpMcCompile.settle();
    } else {
      lpStatus = status;
      if (status == 1) lpError = null;
      lpCompile.settle();
    }
    _notifyUi();
  }

  Future<void> _pollRootViz() async {
    if (!rootEffectAttached || _rootVizPollInFlight || !window.isVisible) {
      return;
    }
    _rootVizPollInFlight = true;
    try {
      // 会话状态遥测（P3）：搭同一条轮询循环，但按 _rootSessionPollEveryTicks
      // 节流（≈480ms 一次）。跨进程参数读没必要跟 25Hz 的频谱同频，而且
      // HAL 的会话状态本来也不是高频量（换率/重建/旁通都是秒级事件）。
      if (_rootSessionPollTick++ % _rootSessionPollEveryTicks == 0) {
        unawaited(_pollRootSessionState());
      }
      // HAL getNamedParam 读 SPSC 最新帧；未处理/静音时返回 null，
      // 沿用上一帧（与本地泵"无新帧不清屏"口径一致）。
      final bytes = await rootEffect.getParam('viz.frame', 1600);
      if (!rootEffectAttached || bytes == null) return;
      final wire = VizWire.rootFrameToWire(bytes);
      if (wire == null) return;
      // R5（2026-12-06 审查）：HAL 在旁通/重建失败/降级时回静音帧（seq=0），
      // 且不会主动清屏。同一 seq 不重复采纳——否则会话边沿清屏之后，40ms
      // 轮询会把同一帧重新发布，表现为旧频谱/电平"复活"。
      final seq = wire['seq'];
      if (seq is int) {
        if (seq == _rootVizLastSeq) return;
        _rootVizLastSeq = seq;
      }
      wire['evt'] = 'viz';
      wire['backend'] = 'local';
      wire['generation'] = _vizGeneration;
      _onMessage(wire);
    } finally {
      _rootVizPollInFlight = false;
    }
  }

  // ---- Root 会话状态遥测：HAL `session.state` 反向上行（P3，2026-12-06）----
  //
  // 只解决「显示的真实性」：系统会话到底在处理（processing）还是在旁通/
  // 降级/按新率重建，采样率与数据面宽度是多少，参数回放有没有漏。
  // 走的是与 viz.frame 完全相同的通用参数通道（getNamedParam），不需要
  // 任何新的 MethodChannel 协议，也不需要改 Kotlin。

  /// 每多少个 viz tick 读一次 `session.state`（40ms × 12 ≈ 480ms）。
  static const int _rootSessionPollEveryTicks = 12;

  Future<void> _pollRootSessionState() async {
    if (!rootEffectAttached || _rootSessionPollInFlight) return;
    _rootSessionPollInFlight = true;
    try {
      final bytes = await rootEffect.getParam(
          'session.state', AndroidSessionState.wireBytes);
      if (_disposed || !rootEffectAttached) return;
      final s = AndroidSessionState.parse(bytes);
      // 读不到 / 短帧 / 通道故障 → 保持上一次值（不清零）。一次坏帧
      // 不等于会话没了，清成 null 会让界面从「已按 96k 在跑」退回
      // 「假设 48k」再跳回来，比不刷新更糟。
      if (s == null) return;
      _applyRootSessionTelemetry(s);
    } finally {
      _rootSessionPollInFlight = false;
    }
  }

  /// 写入一次已解析的会话遥测；仅在与显示相关的量变化时推 UI
  /// （≈2Hz 的轮询不得制造无谓整页重组）。
  void _applyRootSessionTelemetry(AndroidSessionState s) {
    final prev = _sessionTelemetry;
    _sessionTelemetry = s;
    // 会话状态边沿清屏（P3 收尾）：
    //   · 处理态 → 非处理态（pass_through/degraded/rebuilding）的那一刻，
    //     HAL 在该态下不再产帧，旧帧会冻在界面上冒充仍在处理；
    //   · 换率 / 换宽的边沿（含重建期先报 0 = 未知），旧帧的谱线宽度
    //     与电平口径都不再成立。
    // 同态持续、以及首帧无基线（prev == null）一律**不清**——否则
    // 每 480ms 一次的轮询会把频谱反复擦掉，永远长不起来。上面「进入」
    // 用严格 !=，不用「含非处理态」的宽松判定，避免 degraded→pass_through
    // 这类同族切换重复清屏（那不是新的断流点）。
    if (prev != null) {
      final enteredNonProcessing = s.state != AndroidSessionState.stateProcessing &&
          prev.state == AndroidSessionState.stateProcessing;
      final geometryChanged = s.rate != prev.rate || s.channels != prev.channels;
      if (enteredNonProcessing || geometryChanged) {
        _clearVizState();
      }
    }
    final changed = prev == null ||
        prev.state != s.state ||
        prev.reason != s.reason ||
        prev.rate != s.rate ||
        prev.channels != s.channels ||
        prev.mode != s.mode ||
        prev.replayFailed != s.replayFailed;
    if (!changed) return;
    // 采样率/宽度可能变了：推进显示代际，让 refreshDisplayChannelCount
    // 的「合成不得覆盖外部真值」闸门放行。
    _displayGen++;
    refreshDisplayChannelCount();
    _notifyUi();
  }

  void _clearRootSessionTelemetry() {
    if (_sessionTelemetry == null) return;
    _sessionTelemetry = null;
    if (_disposed) return;
    _displayGen++;
    refreshDisplayChannelCount();
  }

  /// 测试入口：直接注入一次会话遥测（null = 清空）。生产代码不得调用。
  @visibleForTesting
  void applyRootSessionStateForTesting(AndroidSessionState? s) {
    if (s == null) {
      _clearRootSessionTelemetry();
    } else {
      _applyRootSessionTelemetry(s);
    }
  }

  /// 测试入口：跑一次生产用的会话遥测读取（含解析 + 保持旧值语义）。
  @visibleForTesting
  Future<void> pollRootSessionStateForTesting() => _pollRootSessionState();

  /// 测试入口：跑一次生产用的静默 detach（含停轮询 + 清屏）。
  /// 走 setAudioMode 无法隔离断言「只清一次」——模式切换末尾的
  /// applyPipelineChain 也会清一次，计数不可分辨。生产代码不得调用。
  @visibleForTesting
  Future<void> detachRootEffectQuietForTesting() => _detachRootEffectQuiet();

  /// 原生推回的捕获态。error 只在有错时给（成功起/停都是 null）。
  void _onCaptureStatus(CaptureStatus s) {
    if (_disposed) return;
    captureOn = s.capturing;
    captureExclusive = s.exclusive;
    if (!s.capturing) {
      // 捕获停止（通知栏关闭或系统异常撤销）后引擎回到旁路，避免 bypass=false 残留
      _setBypass(true);
    }
    if (s.error != null) {
      postNotice(_captureErrorText(s.error!), level: NoticeLevel.warning);
    }
    _notifyUi();
  }

  String _captureErrorText(String code) {
    if (code == 'projection_stopped') return l10n.noticeCaptureProjectionStopped;
    if (code == 'mic_denied') return l10n.noticeCaptureMicDenied;
    if (code == 'unsupported_api') return l10n.noticeCaptureUnsupportedApi;
    if (code == 'bad_args') return l10n.noticeCaptureBadArgs;
    if (code == 'exclusive_mute_failed') {
      return l10n.noticeExclusiveMuteFailed;
    }
    if (code == 'exclusive_unavailable') {
      return l10n.noticeExclusiveUnavailableMuted;
    }
    if (code == 'exclusive_lost') {
      return l10n.noticeExclusiveLost;
    }
    if (code.startsWith('engine_channels_')) {
      return l10n.noticeCaptureEngineChannels(code);
    }
    if (code.startsWith('audio_device')) return l10n.noticeCaptureAudioDevice(code);
    if (code.startsWith('pump_failed')) return l10n.noticeCapturePumpFailed(code);
    return l10n.noticeCaptureFailed(code);
  }

  // ---- 系统全局效果（session 0 DynamicsProcessing，2026-12-04） ----

  bool get systemFxMode =>
      audioMode == AndroidProcessingMode.systemFx.id;

  /// 卡片在系统全局模式下是否被禁用（开关置灰、值显示为关）。
  bool systemFxCardBlocked(String cardId) =>
      systemFxMode && !AppModel.systemFxSupportedCards.contains(cardId);

  /// 系统全局模式不支持的效果 stage（与 [AppModel.systemFxSupportedCards]
  /// 对应：只保留 输入/低音/压限/均衡/限制器）。低音塑形卡拆成
  /// shelf/bassmono 两个底层开关分别快照与恢复。
  static const List<String> _systemFxBlockedStages = [
    'gate',
    'deesser',
    'filter',
    'shelf',
    'bassmono',
    'dyneq',
    'loudness',
    'arbmag',
    'stereo',
    'crossfeed',
    'haas',
    'convolver',
    'ddc',
    'spatial',
    'reverb',
    'exciter',
    'tube',
    // 2026-12-06 细审 #13：LiveProg 同样不可映射到 DynamicsProcessing，
    // 此前漏列会让进入 system_fx 时脚本继续运行。
    'liveprog',
    'liveprogmc',
  ];

  /// 进入系统全局模式：快照并真正关闭全部不可映射效果。
  /// 此前只把开关置灰（显示为关）而底层仍开着（2026-12-04 user 实报）。
  void _suspendEffectsForSystemFx() {
    if (_systemFxEffectSnapshot != null) return;
    final snap = <String, bool>{
      for (final id in _systemFxBlockedStages) id: isStageEnabled(id),
    };
    _systemFxEffectSnapshot = snap;
    for (final id in _systemFxBlockedStages) {
      if (snap[id] == true) toggleStage(id);
    }
    // A-02：系统全局只消费经典单段压限；进入时自动切回经典，避免模型/
    // 会话里残留的分频态在系统模式中继续生效。
    if (compMultiband) setCompMultiband(false);
    _notifyUi();
  }

  /// 离开系统全局模式：恢复进入前已启用的效果（其余保持关闭）。
  void _resumeEffectsAfterSystemFx() {
    final snap = _systemFxEffectSnapshot;
    _systemFxEffectSnapshot = null;
    if (snap == null) return;
    for (final entry in snap.entries) {
      if (entry.value && !isStageEnabled(entry.key)) toggleStage(entry.key);
    }
    _notifyUi();
  }

  /// 电源开关：attach / detach 系统内置 DynamicsProcessing（就地处理）。
  Future<void> _toggleSystemFx() async {
    if (systemFxAttached) {
      final op = ++_systemFxOpGen;
      _stopSystemFxSync();
      systemFxAttached = false;
      // 本地引擎在该模式从不接线；回到纯旁路显示，避免 detach 后仍标"处理中"。
      _setBypass(true);
      _notifyUi();
      final r = await systemFx.detach();
      if (_disposed || op != _systemFxOpGen) return;
      postNotice(
        r.ok ? l10n.noticeSystemFxStopped : l10n.noticeSystemFxStoppedIgnored,
        level: NoticeLevel.info,
      );
      return;
    }
    final op = ++_systemFxOpGen;
    final targetModeId = AndroidProcessingMode.systemFx.id;
    if (!await systemFx.available()) {
      if (_disposed || op != _systemFxOpGen || audioMode != targetModeId) {
        return;
      }
      postNotice(l10n.noticeSystemFxNeedsApi28,
          level: NoticeLevel.warning);
      return;
    }
    if (_disposed || op != _systemFxOpGen || audioMode != targetModeId) {
      return;
    }
    final r = await systemFx.attach(_systemFxParams());
    if (_disposed || op != _systemFxOpGen || audioMode != targetModeId) {
      if (r.ok && (_disposed || audioMode != targetModeId)) {
        unawaited(systemFx.detach());
      }
      return;
    }
    if (r.ok) {
      if (compMultiband) setCompMultiband(false);
      systemFxAttached = true;
      _setBypass(false);
      _systemFxSignature = _systemFxSignatureOf();
      _startSystemFxSync();
      _notifyUi();
      postNotice(
        l10n.noticeSystemFxEnabled,
        level: NoticeLevel.info,
      );
    } else {
      postNotice(l10n.noticeSystemFxAttachFailed(_systemFxErrorText(r.error)),
          level: NoticeLevel.warning);
    }
  }

  String _systemFxErrorText(String? code) {
    if (code == null || code.isEmpty) return l10n.noticeSystemFxUnknownError;
    if (code == 'unsupported_api') return l10n.noticeSystemFxUnsupportedApi;
    if (code == 'no_control') return l10n.noticeSystemFxNoControl;
    if (code.startsWith('config_invalid')) return l10n.noticeSystemFxConfigInvalid(code);
    if (code.contains('PERMISSION')) return l10n.noticeSystemFxPermission;
    return code;
  }

  /// 系统全局模式的可映射参数快照（DP 只消费这个子集）。
  Map<String, Object?> _systemFxParams() {
    final gains = eqOn
        ? List<double>.of(eqGains)
        : List<double>.filled(eqGains.length, 0.0);
    return <String, Object?>{
      'freqs': List<double>.of(eqFrequencies),
      'gains': gains,
      'preampDb': inputGain + postGain,
      'bassOn': bassOn,
      'bassGain': bassGain,
      'bassCutoff': bassCutoff,
      'compOn': compOn,
      'compThreshold': compThreshold,
      'compRatio': compRatio,
      'compKnee': compKnee,
      // RV18-APP-02：DP 无 mix（平行压缩）/scHpf（侧链高通）对应
      // 能力，显式豁免——不进快照与签名，改它们不触发无谓同步，
      // 也不假装系统处理跟随。knee/attack/release 桥侧真消费。
      'compAttack': compAttack,
      'compRelease': compRelease,
      'limiterOn': limiterOn,
      'limiterThreshold': limiterThreshold,
      'limiterReleaseMs': limiterReleaseMs,
    };
  }

  String _systemFxSignatureOf() => systemFxSignature(_systemFxParams());

  void _startSystemFxSync() {
    systemFxSyncTimer?.cancel();
    systemFxSyncTimer = Timer.periodic(
      const Duration(milliseconds: 700),
      (_) => unawaited(_syncSystemFx()),
    );
  }

  void _stopSystemFxSync() {
    systemFxSyncTimer?.cancel();
    systemFxSyncTimer = null;
    _systemFxSignature = null;
  }

  /// 参数变化（EQ 拖动/低音/压限/限制器）后增量重建 DP Config。
  Future<void> _syncSystemFx() async {
    if (_disposed || !systemFxAttached) return;
    final sig = _systemFxSignatureOf();
    if (sig == _systemFxSignature) return;
    final op = _systemFxOpGen;
    _systemFxSignature = sig;
    final r = await systemFx.update(_systemFxParams());
    if (_disposed || !systemFxAttached || op != _systemFxOpGen) return;
    if (!r.ok) {
      _stopSystemFxSync();
      systemFxAttached = false;
      _setBypass(true);
      _notifyUi();
      postNotice(l10n.noticeSystemFxLost(_systemFxErrorText(r.error)),
          level: NoticeLevel.warning);
    }
  }

  /// 静默释放（切换模式时用，不打扰用户）。
  Future<void> _detachSystemFxQuiet() async {
    final op = ++_systemFxOpGen;
    _stopSystemFxSync();
    if (systemFxAttached) {
      systemFxAttached = false;
      _setBypass(true);
      _notifyUi();
    }
    // 停用即清屏（P3 收尾）：系统全局效果卸载后 session 0 回到直通，
    // 显示面上的旧帧不得继续冒充「还在处理」。
    if (!_disposed) _clearVizState();
    await systemFx.detach();
    if (_disposed || op != _systemFxOpGen) return;
  }

  /// 刷新四模式探测（root 可用 / 模块安装 / Shizuku 三态）。
  /// 失败保持旧值——探测是辅助信息，不该把 UI 打回"全不可用"。
  ///
  /// APP-29（2026-12-20）：设置页多处会并发触发（进页、改模式、授权返回），探测
  /// 耗时不定。按代际（`_androidProbeGen`，声明在 AppModel 本体）只采纳**最新一次**
  /// 的结果——先发慢的那次迟到的旧快照不得覆盖后发快的结果（此前无守卫，
  /// 回写顺序 = 完成顺序）。
  Future<void> refreshAndroidModeProbe() async {
    final gen = ++_androidProbeGen;
    final p = await shizuku.probe();
    if (_disposed || p == null || gen != _androidProbeGen) return;
    androidModeProbe = ModeProbeResult(
      rootAvailable: p.rootAvailable,
      moduleInstalled: p.moduleInstalled,
      shizukuInstalled: p.installed,
      shizukuRunning: p.running,
      shizukuGranted: p.granted,
      dumpGranted: p.dumpGranted,
    );
    _notifyUi();
    unawaited(refreshAppIconPermission());
  }

  /// 跳到 Shizuku App（引导用户启动服务）。
  Future<bool> openShizukuApp() => shizuku.openShizuku();

  /// 请求 Shizuku 授权；拿到后顺手自动补 DUMP/RECORD_AUDIO（借 shell 身份）。
  /// 返回是否已授权。
  Future<bool> requestShizukuPermission() async {
    final ok = await shizuku.requestPermission();
    if (_disposed) return false;
    if (ok) {
      await shizuku.grantSelf();
      if (_disposed) return false;
    }
    await refreshAndroidModeProbe();
    if (_disposed) return false;
    if (ok) {
      postNotice(l10n.noticeShizukuGranted, level: NoticeLevel.info);
    } else {
      postNotice(l10n.noticeShizukuDenied, level: NoticeLevel.warning);
    }
    return ok;
  }

  /// 附加模式授权：借已就绪的 Shizuku 自动补 DUMP/RECORD_AUDIO（一次性，
  /// 授予后附加模式不需要 Shizuku 服务继续运行）。
  Future<bool> grantSessionDump() async {
    final probe = androidModeProbe;
    if (!(probe.shizukuRunning && probe.shizukuGranted)) return false;
    final ok = await shizuku.grantSelf();
    if (_disposed) return false;
    await refreshAndroidModeProbe();
    if (_disposed) return false;
    if (ok && androidModeProbe.dumpGranted) {
      postNotice(l10n.noticeAttachDumpGranted, level: NoticeLevel.info);
      return true;
    }
    postNotice(l10n.noticeAttachDumpGrantFailed, level: NoticeLevel.warning);
    return false;
  }

  /// A-03：刷新 Shizuku 状态（探测三态 + 已就绪时一并拉会话表）。
  /// 设置页「刷新」按钮走这里：授权/服务状态变化后无需退出重进。
  Future<void> refreshShizukuStatus() async {
    await refreshAndroidModeProbe();
    if (_disposed) return;
    final p = androidModeProbe;
    if (p.shizukuRunning && p.shizukuGranted) {
      await refreshShizukuSessions();
    }
  }

  /// 拉一次「当前出声应用」会话表（Shizuku 模式设置页用）。
  Future<void> refreshShizukuSessions() async {
    final list = await shizuku.sessions();
    if (_disposed) return;
    shizukuSessions = list;
    _notifyUi();
    unawaited(refreshAppIconsForSessions());
  }

  /// 刷新「获取应用列表」权限状态（A-05 第 9 轮）；仅权限存在且已授予
  /// 时加载应用图标，无权限保持纯文字现状。
  Future<void> refreshAppIconPermission() async {
    final st = await appIcon.permission();
    if (_disposed) return;
    final changed = appListPermissionAvailable != st.available ||
        appListPermissionGranted != st.granted;
    appListPermissionAvailable = st.available;
    appListPermissionGranted = st.granted;
    if (changed) _notifyUi();
    if (appListPermissionGranted) unawaited(refreshAppIconsForSessions());
  }

  /// 请求「获取应用列表」权限并刷新图标（仅设备定义该权限时可请求）。
  Future<bool> requestAppListPermission() async {
    final ok = await appIcon.requestPermission();
    if (_disposed) return false;
    await refreshAppIconPermission();
    if (_disposed) return false;
    if (ok) {
      postNotice(l10n.noticeAppListPermissionGranted, level: NoticeLevel.info);
      await refreshAppIconsForSessions();
    } else {
      postNotice(l10n.noticeAppListPermissionDenied, level: NoticeLevel.warning);
    }
    return ok;
  }

  /// 为当前 Root/Shizuku 会话列表按需补齐缺失的应用图标（缓存命中不重取）。
  Future<void> refreshAppIconsForSessions() async {
    if (_disposed || !appListPermissionGranted) return;
    final pkgs = <String>{};
    for (final s in rootSessions) {
      if (s.packageName.isNotEmpty) pkgs.add(s.packageName);
    }
    for (final s in shizukuSessions) {
      if (s.packageName.isNotEmpty) pkgs.add(s.packageName);
    }
    pkgs.removeWhere(
        (p) => appIcons.containsKey(p) || _appIconInFlight.contains(p));
    if (pkgs.isEmpty) return;
    final todo = pkgs.toList();
    _appIconInFlight.addAll(todo);
    try {
      final got = await appIcon.icons(todo);
      if (_disposed || got.isEmpty) return;
      appIcons = <String, Uint8List>{...appIcons, ...got};
      _notifyUi();
    } finally {
      _appIconInFlight.removeAll(todo);
    }
  }

  /// 处理名单开关（uid 粒度）。Shizuku 捕获与 Root 增强共用同一份名单：
  /// 名单为空 = 全部应用；Shizuku 改动在下一次开启捕获时生效（重建捕获
  /// 配置），Root 增强守望在跑时即时生效（推给守护进程）。
  void toggleProcessingUid(int uid) {
    final sel = List<int>.from(config.androidCaptureUids);
    if (!sel.remove(uid)) sel.add(uid);
    config.androidCaptureUids = sel;
    persistRoutingChange();
    if (rootEffectAttached &&
        audioMode == AndroidProcessingMode.rootEnhanced.id) {
      unawaited(rootEffect.updateWatcherUids(sel));
    }
    _notifyUi();
  }

  void toggleShizukuUid(int uid) => toggleProcessingUid(uid);
}
