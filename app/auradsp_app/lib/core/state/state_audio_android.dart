// part of '../state.dart' —— B2 平台分层：Android 捕获与电源语义。
//
// 纯搬移，零行为变更：方法体逐字保留自 state.dart 主类（2026-12-03，B2）。
// 字段与 getter（captureOn / captureEngaged / powerOn / _captureStarting）
// 是 UI 直读的公开面，留在主类；这里只承载方法。
part of '../state.dart';

/// Android 无 Root 捕获的电源开关语义（其余平台走 toggleBypass）。
extension AudioAndroidState on AppModel {
  /// 电源开关（主页方形按钮与窄屏底栏圆按钮共用）。
  ///
  /// 桌面 = 纯引擎旁路切换，行为与 [toggleBypass] 完全一致。
  /// Android = 起停无 Root 捕获：开关语义统一为「是否在接管声音」——
  /// 捕获起来就把引擎从旁路放出来，停掉捕获就回旁路。否则会出现
  /// 开关是灭的、声音却还在被处理（或者反过来）的自相矛盾。
  ///
  /// 独占（`rootless` 模式）：媒体流压零、处理音走通知流（S1 定稿）。
  /// 前置不满足（铃声静音/振动或通知音量为 0）时不压音量，按混音启动
  /// 并如实提示——绝不留下「模式写着独占、实际有重叠」的静默假象。
  ///
  /// Shizuku（`rootless_shizuku`）：按 config.androidCaptureUids 白名单
  /// 捕获；Shizuku 未就绪时回退为全量 Rootless 并如实提示。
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
      _setBypass(true);
      _notifyUi();
      await audioCapture.stop();
      if (_disposed || op != _captureOpGen) return;
      return;
    }
    if (engineHandle == 0) {
      postNotice('引擎尚未就绪，稍候再试', level: NoticeLevel.warning);
      return;
    }
    final op = ++_captureOpGen;
    final targetMode = audioMode;
    // 独占仅 rootless；Shizuku 模式按白名单捕获（shell 身份静音不了原声，
    // 定位「选择性处理」，重叠由低延迟缓解）。
    var output = 'music';
    var mute = false;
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
          '独占不可用：媒体音量为 0，或通知/闹钟流均被系统静音。'
          '请确认媒体音量>0、关闭静音/振动后重试',
          level: NoticeLevel.warning,
        );
        return;
      }
    } else if (targetMode == 'rootless_shizuku') {
      final ready =
          androidModeProbe.shizukuRunning && androidModeProbe.shizukuGranted;
      if (ready) {
        captureUids = List<int>.from(config.androidCaptureUids);
      } else {
        exclusiveFallback = 'Shizuku 未就绪，已按普通 Rootless 处理全部应用';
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
    );
    if (_disposed || op != _captureOpGen || audioMode != targetMode) {
      if (op == _captureOpGen) _captureStarting = false;
      if (r.started && (_disposed || audioMode != targetMode)) {
        unawaited(audioCapture.stop());
      }
      return;
    }
    _captureStarting = false;
    if (r.started) {
      // 服务已受理（授权通过）；泵真正跑起来还会推一次 state 确认。
      // 这里先置位是为了让 UI 立刻有反馈，后续失败由 state 的 error 纠正。
      captureOn = true;
      captureExclusive = mute;
      _setBypass(false);
      postNotice(
          mute
              ? (output == 'alarm'
                  ? '已开始独占处理（通知流受 DND/静音限制，处理音走闹钟流）'
                  : '已开始独占处理系统音频')
              : (exclusiveFallback ??
                  (captureUids.isNotEmpty ? '已开始处理选中应用（Shizuku）' : '已开始处理系统音频')),
          level: exclusiveFallback != null ? NoticeLevel.warning : NoticeLevel.info);
    } else if (r.error == 'denied') {
      postNotice('未授予捕获权限，保持旁路', level: NoticeLevel.warning);
    } else if (r.error == 'superseded') {
      // 连点电源开关：后一次接管，前一次静默退出，不打扰用户
    } else {
      postNotice('无法开始捕获：${r.error}', level: NoticeLevel.warning);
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
      postNotice('已停止系统级处理，恢复原声', level: NoticeLevel.info);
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
      postNotice('已接管系统全局音频（Root 经典模式）', level: NoticeLevel.info);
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
      unawaited(rootEffect.stopWatcher());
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
          ? '增强模式已开启：未设置名单，将处理全部应用；勾选应用可只处理名单内'
          : '增强模式已开启：等待名单内应用播放',
      level: NoticeLevel.info,
    );
  }

  void _startRootEnhancedUiRefresh() {
    _rootEnhancedPollTimer?.cancel();
    _rootEnhancedPollTimer = Timer.periodic(
      const Duration(milliseconds: _rootEnhancedUiRefreshMs),
      (_) => unawaited(_rootEnhancedUiTick()),
    );
    unawaited(_rootEnhancedUiTick());
  }

  /// App 重启后与守护进程对齐：上次电源未关就退出/被杀时，守护进程
  /// 仍在守望并挂着效果——恢复「电源亮 + 已接入计数」，避免界面说
  /// 已停止、声音却还在被处理的自相矛盾。
  Future<void> adoptWatchDaemonIfRunning() async {
    if (_disposed || rootEffectAttached) return;
    if (audioMode != AndroidProcessingMode.rootEnhanced.id) return;
    final st = await rootEffect
        .watcherStatus()
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
    if (_disposed || st == null || !st.watching) return;
    rootEffectAttached = true;
    _rootEnhancedSessions
      ..clear()
      ..addAll(st.attached);
    rootSessions = st.sessions;
    _setBypass(_rootEnhancedSessions.isEmpty);
    _startRootEnhancedUiRefresh();
    _startRootVizPolling();
    postNotice('增强模式仍在运行（守护进程）', level: NoticeLevel.info);
    _notifyUi();
  }

  void _stopRootEnhancedWatcher() {
    _rootEnhancedPollTimer?.cancel();
    _rootEnhancedPollTimer = null;
    _rootEnhancedSessions.clear();
    rootSessions = const <RootSessionInfo>[];
    unawaited(rootEffect.stopWatcher());
  }

  /// 前台状态刷新：读守护进程缓存（attach 真值 + 会话表），不触发 su。
  /// 后台期间本定时器同样会停——不影响对账（在守护进程里），回前台追平。
  Future<void> _rootEnhancedUiTick() async {
    if (_disposed ||
        !rootEffectAttached ||
        audioMode != AndroidProcessingMode.rootEnhanced.id) {
      return;
    }
    final st = await rootEffect
        .watcherStatus()
        .timeout(const Duration(seconds: 8), onTimeout: () => null);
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
    if (hadNone && _rootEnhancedSessions.isNotEmpty) {
      postNotice('增强模式：已接入 ${_rootEnhancedSessions.length} 个应用会话',
          level: NoticeLevel.info);
    }
    _notifyUi();
  }

  /// 拉一次会话表（Root 增强设置页名单用；su 身份，不依赖 Shizuku）。
  Future<void> refreshRootSessions() async {
    final list = await rootEffect.sessions();
    if (_disposed) return;
    if (list == null) {
      postNotice('获取会话列表失败（su 无响应）', level: NoticeLevel.warning);
      return;
    }
    rootSessions = list;
    _notifyUi();
  }

  String _modeUnavailableText(ModeUnavailableReason reason) {
    switch (reason) {
      case ModeUnavailableReason.rootMissing:
        return '未检测到 Root 授权：请先在 Root 管理器中允许 AuraDSP 获得 su';
      case ModeUnavailableReason.moduleMissing:
        return '未检测到系统效果模块：请安装 AuraDSP Engine（Magisk / KSU）模块';
      case ModeUnavailableReason.shizukuMissing:
        return 'Shizuku 未就绪，Shizuku 模式不可用';
      case ModeUnavailableReason.none:
        return '';
    }
  }

  String _rootEffectErrorText(String? code) {
    switch (code) {
      case 'no_module':
        return '未检测到系统效果模块：请安装 AuraDSP Engine（Magisk / KSU）模块';
      case 'denied':
        return '系统拒绝了效果挂载请求，保持原声';
      case 'unsupported':
        return '当前系统不支持该效果挂载方式，保持原声';
      default:
        return '无法挂载系统效果（${code ?? 'unknown'}），保持原声';
    }
  }

  /// 静默释放 Root 效果（模式切走时用，不打扰用户）。
  Future<void> _detachRootEffectQuiet() async {
    final op = ++_rootEffectOpGen;
    _stopRootVizPolling();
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
    _rootVizPollTimer = Timer.periodic(
      const Duration(milliseconds: _rootVizPollMs),
      (_) => unawaited(_pollRootViz()),
    );
  }

  void _stopRootVizPolling() {
    _rootVizPollTimer?.cancel();
    _rootVizPollTimer = null;
    _rootVizPollInFlight = false;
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
    } else {
      lpStatus = status;
      if (status == 1) lpError = null;
    }
    _notifyUi();
  }

  Future<void> _pollRootViz() async {
    if (!rootEffectAttached || _rootVizPollInFlight || !window.isVisible) {
      return;
    }
    _rootVizPollInFlight = true;
    try {
      // HAL getNamedParam 读 SPSC 最新帧；未处理/静音时返回 null，
      // 沿用上一帧（与本地泵"无新帧不清屏"口径一致）。
      final bytes = await rootEffect.getParam('viz.frame', 1600);
      if (!rootEffectAttached || bytes == null) return;
      final wire = VizWire.rootFrameToWire(bytes);
      if (wire == null) return;
      wire['evt'] = 'viz';
      wire['backend'] = 'local';
      wire['generation'] = _vizGeneration;
      _onMessage(wire);
    } finally {
      _rootVizPollInFlight = false;
    }
  }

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
    if (code == 'projection_stopped') return '系统已撤销捕获，处理已停止';
    if (code == 'mic_denied') return '未授予录音权限，无法捕获系统音频';
    if (code == 'unsupported_api') return '系统版本过低，不支持应用内捕获（需 Android 10 及以上）';
    if (code == 'bad_args') return '捕获参数异常，已中止';
    if (code == 'exclusive_mute_failed') {
      return '独占失败：无法压零媒体音量，已停止（避免双重音频）';
    }
    if (code == 'exclusive_unavailable') {
      return '独占不可用（通知/闹钟流被系统静音），已停止以避免双重音频';
    }
    if (code == 'exclusive_lost') {
      return '独占已失效（输出流被系统静音），已停止处理并恢复原声（避免双重音频）';
    }
    if (code.startsWith('engine_channels_')) {
      return '引擎声道数不是立体声（$code），无法接入捕获';
    }
    if (code.startsWith('audio_device')) return '无法打开系统音频设备：$code';
    if (code.startsWith('pump_failed')) return '音频泵异常，已停止：$code';
    return '捕获失败：$code';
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
        r.ok ? '已停止系统全局效果，恢复原声' : '已停止系统全局效果（释放异常已忽略）',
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
      postNotice('系统全局模式不可用：需要 Android 9（API 28）及以上',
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
      systemFxAttached = true;
      _setBypass(false);
      _systemFxSignature = _systemFxSignatureOf();
      _startSystemFxSync();
      _notifyUi();
      postNotice(
        '已启用系统全局效果（就地处理，无双重音频）。'
        '仅均衡/低音/压限/限制器生效；与 Poweramp EQ、Wavelet 等全局效果应用互斥',
        level: NoticeLevel.info,
      );
    } else {
      postNotice('无法挂载系统全局效果：${_systemFxErrorText(r.error)}',
          level: NoticeLevel.warning);
    }
  }

  String _systemFxErrorText(String? code) {
    if (code == null || code.isEmpty) return '未知错误';
    if (code == 'unsupported_api') return '系统版本过低（需 Android 9+）';
    if (code == 'no_control') return '系统未授予效果控制权（可能被其他效果应用占用）';
    if (code.startsWith('config_invalid')) return '参数配置被系统拒绝：$code';
    if (code.contains('PERMISSION')) return '系统拒绝挂载（该机型不允许普通应用挂全局效果）';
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
      'compTimeconstant': compTimeconstant,
      'limiterOn': limiterOn,
      'limiterThreshold': limiterThreshold,
      'limiterReleaseMs': limiterReleaseMs,
    };
  }

  String _systemFxSignatureOf() {
    final p = _systemFxParams();
    final gains = (p['gains'] as List<double>)
        .map((g) => g.toStringAsFixed(2))
        .join(',');
    return '$gains|${p['preampDb']}|${p['bassOn']}|${p['bassGain']}|'
        '${p['compOn']}|${p['compThreshold']}|${p['compRatio']}|'
        '${p['compTimeconstant']}|${p['limiterOn']}|${p['limiterThreshold']}|'
        '${p['limiterReleaseMs']}';
  }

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
      postNotice('系统全局效果已失效：${_systemFxErrorText(r.error)}',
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
    await systemFx.detach();
    if (_disposed || op != _systemFxOpGen) return;
  }

  /// 刷新四模式探测（root 可用 / 模块安装 / Shizuku 三态）。
  /// 失败保持旧值——探测是辅助信息，不该把 UI 打回"全不可用"。
  Future<void> refreshAndroidModeProbe() async {
    final p = await shizuku.probe();
    if (_disposed || p == null) return;
    androidModeProbe = ModeProbeResult(
      rootAvailable: p.rootAvailable,
      moduleInstalled: p.moduleInstalled,
      shizukuInstalled: p.installed,
      shizukuRunning: p.running,
      shizukuGranted: p.granted,
    );
    _notifyUi();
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
      postNotice('Shizuku 已授权', level: NoticeLevel.info);
    } else {
      postNotice('Shizuku 授权未通过，Shizuku 模式不可用', level: NoticeLevel.warning);
    }
    return ok;
  }

  /// 拉一次「当前出声应用」会话表（Shizuku 模式设置页用）。
  Future<void> refreshShizukuSessions() async {
    final list = await shizuku.sessions();
    if (_disposed) return;
    shizukuSessions = list;
    _notifyUi();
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
