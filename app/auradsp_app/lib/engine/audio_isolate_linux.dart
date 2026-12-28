// part of audio_isolate.dart —— Linux 两模式（ADR-012 D-5）接线，S5a 新增。
//
// 语义与 Windows 的桥模式同构：模式切换命令到达时组建/拆除音频管线，
// 泵本身不感知模式。Linux 两条管线：
//   virtual —— 先经 PulseContextService 确保 auradsp_virtual 虚拟 sink
//              存在，再把它的 monitor 源接为泵的 Source（外部 App 的
//              声音播放进虚拟 sink → 引擎处理 → 选定真实 sink 输出）；
//   driver  —— 采集 snd-aloop 在 PA 侧的源；模块未加载/源不存在时
//              不报错：回推 linuxstatus 事件，由设置页提示用户先加载
//              snd-aloop（方案 S5a 验收口径）。
//
// 2026-12-09 业主裁定取消 system 模式（全局音效器无「不接任何
// 输入」的空档；其代码抽出停放于 app/auradsp_app/parked/）。测试
// 源（波形/文件）改走当下选择：用户源优先于采集——点播即接管
// 输入槽（经当前效果链与当前输出发声），停止后采集自动恢复，
// 见 userSourceStarted/userSourceStopped。
part of 'audio_isolate.dart';

/// 采集型 Source 的统一面（PA 与 ALSA 两种实现）：泵只认 Source，
/// 控制器还要 device/failed/dispose 做状态回推与拆除。
abstract class LinuxCaptureSource implements Source {
  String get device;
  bool get failed;
  void dispose();
}

/// 采集型 Source：把 PulseAudioIn 的阻塞读适配到泵的 fill 契约。
/// 采集失败（源消失/服务端重启）→ 本源失效，后续 fill 恒静音并只记
/// 一次日志；模式重选会重建本对象。
///
/// 多声道（2026-12-09）：开流宽度 >2 时同时实现 RawMultichannelSource，
/// 泵可把真实 N 声道直送引擎（与 Windows 捕获源同契约）；立体声
/// fill 仍恒可用——从 raw 帧取 FL/FR 两声道（与 Windows 捕获源的
/// fold 口径一致，不做下混合成）。
class PulseCaptureSource implements LinuxCaptureSource, RawMultichannelSource {
  PulseCaptureSource(this._input);

  final PulseAudioIn _input;
  bool _failed = false;
  Float32List? _foldScratch;

  /// 首次失败时的一次性回调（控制器据此回推 capture-lost 状态；
  /// 在泵的 fill 内触发，只许做轻量发送，不得阻塞，见控制器注释）。
  void Function()? onFailed;

  @override
  String get device => _input.device;
  @override
  bool get failed => _failed;

  @override
  int get rawCh => _input.channels;
  @override
  bool get hasRaw => rawCh > 2;

  void _fail(Object e, Float32List out, int samples) {
    _failed = true;
    dbgLog('PULSE-IN capture failed (silenced): $e');
    onFailed?.call();
    for (var i = 0; i < samples && i < out.length; i++) {
      out[i] = 0;
    }
  }

  @override
  void fill(Float32List out, int frames, int deviceRate) {
    if (_failed) {
      for (var i = 0; i < frames * 2; i++) {
        out[i] = 0;
      }
      return;
    }
    try {
      if (!hasRaw) {
        _input.read(out, frames);
        return;
      }
      // 多声道流的立体声 fold：整帧读入 scratch 后取 FL/FR。
      final ch = rawCh;
      var scratch = _foldScratch;
      if (scratch == null || scratch.length < frames * ch) {
        scratch = Float32List(frames * ch);
        _foldScratch = scratch;
      }
      _input.read(scratch, frames);
      for (var i = 0; i < frames; i++) {
        out[i * 2] = scratch[i * ch];
        out[i * 2 + 1] = scratch[i * ch + 1];
      }
    } catch (e) {
      _fail(e, out, frames * 2);
    }
  }

  @override
  void fillRaw(Float32List out, int frames, int deviceRate) {
    final ch = rawCh;
    if (_failed) {
      for (var i = 0; i < frames * ch && i < out.length; i++) {
        out[i] = 0;
      }
      return;
    }
    try {
      _input.read(out, frames);
    } catch (e) {
      _fail(e, out, frames * ch);
    }
  }

  @override
  void dispose() {
    _input.close();
  }
}

/// ALSA 直连版采集 Source（专家模式 driver 路径）：语义与
/// PulseCaptureSource 一致（失败置 failed 后恒静音、只记一次）。
class AlsaCaptureSource implements LinuxCaptureSource {
  AlsaCaptureSource(this._input);

  final AlsaAudioIn _input;
  bool _failed = false;

  /// 同 PulseCaptureSource.onFailed。
  void Function()? onFailed;

  @override
  String get device => _input.device;
  @override
  bool get failed => _failed;

  @override
  void fill(Float32List out, int frames, int deviceRate) {
    if (_failed) {
      for (var i = 0; i < frames * 2; i++) {
        out[i] = 0;
      }
      return;
    }
    try {
      _input.read(out, frames);
    } catch (e) {
      _failed = true;
      dbgLog('ALSA-IN capture failed (silenced): $e');
      onFailed?.call();
      for (var i = 0; i < frames * 2; i++) {
        out[i] = 0;
      }
    }
  }

  @override
  void dispose() {
    _input.close();
  }
}

/// Linux 模式管线管理（isolate 侧）。只经构造注入的四个回调触碰
/// isolate 的局部状态（source 槽、事件口、设备率），自身持有 PA 侧
/// 对象。Phase 2a/2b：周期探针与模式重建的 PA 探测/建 sink/拆 sink
/// 走常驻探针 worker；`_attachCapture` 仍留在音频 isolate（用户操作
/// 路径）。同步 `reportStatus`/`applyMode` 保留供测试/兼容。
class LinuxModeController {
  // 注入构造（私有命名 initializing formals；唯一调用点同在本 library）。
  LinuxModeController({
    required this._getSource,
    required this._setSource,
    required this._send,
    required this._deviceRate,
    required this._engineChannels,
    this.alsaExpert = false,
    this.alsaCaptureDevice = '',
    this._probeWorkerFactory,
    PulseContextService? service,
  }) : _service = service ?? PulseContextService();


  final Source? Function() _getSource;
  final void Function(Source?) _setSource;
  final void Function(Map<String, dynamic>) _send;
  final int Function() _deviceRate;

  /// 引擎当前工作声道（isolate 的 engineChCount：用户设置经输出
  /// 能力钳制后的生效值）。virtual sink 与其 monitor 采集按它建宽
  /// （2026-12-09 宽度跟随）；命令路径上宽度变化经
  /// onEngineChannelsChanged 通知本控制器重建。
  final int Function() _engineChannels;

  /// ALSA 专家模式（二期）：driver 模式的采集改走 ALSA 直连。
  /// 后端在 isolate 生成时定死（切换后端会重启 isolate），故为
  /// 普通字段而非回调。
  final bool alsaExpert;
  final String alsaCaptureDevice;

  final PulseContextService _service;
  final LinuxProbeWorker Function()? _probeWorkerFactory;

  // Phase 2a：周期 linuxstatus 的 PA 探测走常驻 worker，单飞避免并发 PA 会话。
  LinuxProbeWorker? _probeWorker;
  bool _probeInFlight = false;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  LinuxProbeWorker _newProbeWorker() =>
      (_probeWorkerFactory ?? LinuxProbeWorker.new)();
  int _virtualSinkChannels = 0;
  bool _rebuildInFlight = false;
  bool _rebuildPending = false;

  /// Phase 2b 复核：applyModeAsync 与宽度重建串行化，避免两条模式命令
  /// 在 PA 探测/建 sink 的 await 窗口内交错。
  Future<void> _modeChain = Future<void>.value();
  Future<T> _serializeMode<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _modeChain = _modeChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  String _mode = 'virtual';
  LinuxCaptureSource? _capture;
  Source? _savedSource;

  /// 采集待挂：用户源正占用输入槽（或刚接管），采集按用户源
  /// 优先口径延后；用户源停止时由 userSourceStopped 补挂。
  bool _captureDeferred = false;

  // 最近一次完整探测的缓存：采集失败回推（_sendCaptureLost）发生在
  // 泵的 fill 路径上，不能在那里再开 PA 会话探测（PA 恰在此时多半
  // 不可用，连接超时会把泵堵住数秒），故用缓存值拼轻量事件。
  bool _lastDriverLoaded = false;
  bool _lastVirtualPresent = false;
  bool _lastDefaultIsVirtual = false;
  String? _lastDefaultSink;
  String? _lastLoopbackSource;
  int _lastSinkChannels = 0;
  // 输出选择器数据源缓存（LNX-REV-02；capture-lost 轻量事件同带，
  // 免状态层名单闪烁）。
  List<String> _lastSinks = const [];
  Map<String, int> _lastSinkChannelsMap = const {};
  Map<String, String> _lastSinkDescriptions = const {};

  String get mode => _mode;

  /// 采集是否真在供数（APP1-65，2026-12-28）：有采集对象，且它没失效。
  ///
  /// 采集失败回推 capture-lost 时不拆链（等模式重选重建），Source 对象
  /// 留在原位；此前状态判据只看 `_capture != null`，下一次 reportStatus
  /// （设置页打开／isolate 就绪）就把状态翻回「已建立」——UI 显示已建立
  /// 却恒静音。失效标志取采集源自己的 `failed`（两种采集源都是先置位
  /// 再回调 onFailed），不另设一份会漂移的标志。
  bool get _captureActive {
    final cap = _capture;
    return cap != null && !cap.failed;
  }

  /// 仅供测试：直接装一个采集对象。真实挂载要开 PA／ALSA 会话，
  /// 测试环境没有；生产代码只经 _attachCapture／_attachAlsaCapture。
  void debugAttachCaptureForTesting(LinuxCaptureSource cap) {
    _capture = cap;
  }

  void _detachCapture({required bool restoreSaved}) {
    final cap = _capture;
    if (cap == null) return;
    _capture = null;
    cap.dispose();
    if (identical(_getSource(), cap)) {
      _setSource(restoreSaved ? _savedSource : null);
    }
    _savedSource = null;
  }

  /// 挂 PA 采集。返回是否真挂上：用户源占用输入槽时不顶替，
  /// 记待挂后返回 false（用户源优先，2026-12-09）。
  /// [channels] 为采集开流宽度（virtual 按 sink 宽度，其余默认 2）。
  bool _attachCapture(String device, {int channels = 2}) {
    final occupying = _getSource();
    if (occupying != null && !identical(occupying, _capture)) {
      _captureDeferred = true;
      dbgLog('LINUXMODE capture deferred: user source active');
      return false;
    }
    _detachCapture(restoreSaved: false);
    final current = _getSource();
    _savedSource = current; // 采集失败回退时恢复（一般为空槽）
    final input = PulseAudioIn();
    input.open(device: device, rate: _deviceRate(), channels: channels);
    final cap = PulseCaptureSource(input)..onFailed = _sendCaptureLost;
    _capture = cap;
    _setSource(cap);
    dbgLog('LINUXMODE capture attached: $device');
    return true;
  }

  /// ALSA 直连版 attach（driver 专家路径）：设备名是 ALSA PCM 名
  /// （默认 hw:Loopback，配置 alsaCaptureDevice 非空时覆盖）。
  /// 返回口径同 _attachCapture（用户源占用时延后、返回 false）。
  bool _attachAlsaCapture() {
    final occupying = _getSource();
    if (occupying != null && !identical(occupying, _capture)) {
      _captureDeferred = true;
      dbgLog('LINUXMODE capture deferred (ALSA): user source active');
      return false;
    }
    _detachCapture(restoreSaved: false);
    final current = _getSource();
    _savedSource = current;
    final device =
        alsaCaptureDevice.trim().isEmpty ? 'hw:Loopback' : alsaCaptureDevice;
    final input = AlsaAudioIn();
    input.open(device: device, rate: _deviceRate());
    // ALSA 无服务端重采样：协商率与泵运行率（输出率）不一致时
    // 按错率消费会变速变调——当场落败（外层给本路径专属 note），
    // 不让错误静默进管线（打磨一期）。
    if (!alsaRateMatches(
        negotiated: input.sampleRate, pumpRate: _deviceRate())) {
      final got = input.sampleRate;
      input.close();
      throw StateError('ALSA capture rate mismatch: $device negotiated '
          '$got Hz but the pump runs at ${_deviceRate()} Hz');
    }
    final cap = AlsaCaptureSource(input)..onFailed = _sendCaptureLost;
    _capture = cap;
    _setSource(cap);
    dbgLog('LINUXMODE capture attached (ALSA): $device');
    return true;
  }

  /// 用户源接管（2026-12-09，测试页走当下选择）：'source' 命令在
  /// 装新源之前调用——拆掉在挂采集并记待恢复，用户源随后经当前
  /// 效果链从当前选定输出发声。与 Windows 捕获链「点测试源 =
  /// 用户显式接管本地链」同口径。
  /// Phase 3 复核：经 _serializeMode 串行，避免与 applyModeAsync 的
  /// worker await 窗口交错；即使调用时 _capture 为空也入队，确保排在
  /// 前面的模式重建挂上的采集链会被随后拆掉。
  Future<void> userSourceStarted() {
    if (_disposed) return Future<void>.value();
    return _serializeMode(() async {
      if (_disposed) return;
      if (_capture == null) return;
      _detachCapture(restoreSaved: false);
      _captureDeferred = true;
      await _sendStatusWithProbe(active: false);
      if (_disposed) return;
      dbgLog('LINUXMODE capture yielded to user source');
    });
  }

  /// 用户源停止：采集待恢复时按当前模式补挂（模式在接管期间被
  /// 切换过也以最新 _mode 为准）。经 _serializeMode 排队，保证在
  /// 在途 userSourceStarted 之后执行；不阻塞 source stop 的 playing
  /// 回执（保持旧时序）。
  void userSourceStopped() {
    if (_disposed) return;
    unawaited(_serializeMode(() async {
      if (_disposed || !_captureDeferred) return;
      _captureDeferred = false;
      await _applyModeInnerAsync(_mode);
      dbgLog('LINUXMODE capture resumed after user source: mode=$_mode');
    }));
  }

  Map<String, dynamic> _statusEvent({
    String? note,
    bool? active,
    Map<String, dynamic>? snapshot,
    bool useCache = false,
  }) {
    bool driverLoaded = _lastDriverLoaded;
    bool virtualPresent = _lastVirtualPresent;
    String? loopbackSource = _lastLoopbackSource;
    String? defaultSink = _lastDefaultSink;
    int sinkChannels = _lastSinkChannels;
    if (snapshot != null) {
      driverLoaded = snapshot['driverLoaded'] == true;
      final sinks =
          (snapshot['sinks'] as List?)?.whereType<String>().toList() ??
              const <String>[];
      final sources =
          (snapshot['sources'] as List?)?.whereType<String>().toList() ??
              const <String>[];
      final sinkChannelsMap = <String, int>{};
      final rawChannels = snapshot['sinkChannels'];
      if (rawChannels is Map) {
        for (final e in rawChannels.entries) {
          if (e.key is String && e.value is num) {
            sinkChannelsMap[e.key as String] = (e.value as num).toInt();
          }
        }
      }
      final sinkDescriptions = <String, String>{};
      final rawDescriptions = snapshot['sinkDescriptions'];
      if (rawDescriptions is Map) {
        for (final e in rawDescriptions.entries) {
          if (e.key is String && e.value is String) {
            sinkDescriptions[e.key as String] = e.value as String;
          }
        }
      }
      defaultSink = snapshot['defaultSink'] as String?;
      sinkChannels = (snapshot['defaultSinkChannels'] as num?)?.toInt() ?? 2;
      _lastSinks = sinks;
      _lastSinkChannelsMap = sinkChannelsMap;
      _lastSinkDescriptions = sinkDescriptions;
      virtualPresent = sinks.contains(PulseContextService.virtualSinkName);
      for (final n in sources) {
        if (isLoopbackSourceName(n)) {
          loopbackSource = n;
          break;
        }
      }
    } else if (!useCache) {
      try {
        driverLoaded = _service.asoundLoopbackLoaded();
      } catch (e, st) {
        swallow(e, st);
      }
      try {
        // sink/source 名单、默认 sink 与其真实声道一次会话取齐
        // （probeAll，2026-12-08 补线：原先多次独立查询各开一条
        // pa_context 会话，服务端异常时超时翻倍）。
        final probe = _service.probeAll();
        defaultSink = probe.defaultSink;
        sinkChannels = probe.defaultSinkChannels;
        _lastSinks = probe.sinks;
        _lastSinkChannelsMap = probe.sinkChannels;
        _lastSinkDescriptions = probe.sinkDescriptions;
        virtualPresent =
            probe.sinks.contains(PulseContextService.virtualSinkName);
        for (final n in probe.sources) {
          if (isLoopbackSourceName(n)) {
            loopbackSource = n;
            break;
          }
        }
      } catch (e, st) {
        swallow(e, st);
      }
    }
    _lastDriverLoaded = driverLoaded;
    _lastVirtualPresent = virtualPresent;
    _lastDefaultSink = defaultSink;
    _lastLoopbackSource = loopbackSource;
    _lastSinkChannels = sinkChannels;
    _lastDefaultIsVirtual =
        defaultSink == PulseContextService.virtualSinkName;
    return {
      'evt': 'linuxstatus',
      'mode': _mode,
      'active': active ?? _captureActive,
      'virtualSink': virtualPresent,
      'driverLoaded': driverLoaded,
      'loopbackSource': loopbackSource,
      // 设备面板展示用：PulseAudio 默认输出与当前采集源（无采集时为空）。
      'defaultSink': defaultSink,
      // 默认 sink 的真实声道宽度（2/4/6/8）——状态层据此算能力并
      // 重派 channels.count，输出流也按同一来源协商，避免把 7.1
      // 文件折成 2 声道（2026-12-08 vm-linux 实报根因）。
      'defaultSinkChannels': sinkChannels,
      // 输出设备选择器数据源（LNX-REV-02）：全 sink 名单与各自
      // 声道/描述；virtualSinkName 供 UI 排除虚拟 sink 本人。
      'sinks': _lastSinks,
      'sinkChannels': _lastSinkChannelsMap,
      'sinkDescriptions': _lastSinkDescriptions,
      'virtualSinkName': PulseContextService.virtualSinkName,
      'captureSource': _capture?.device ?? '',
      // 默认输出就是虚拟 sink 本人（virtual 模式下构成反馈环，
      // UI 据此告警，打磨二期）。
      'defaultIsVirtual': _lastDefaultIsVirtual,
      'note': ?note,
    };
  }

  /// 采集中途失效的回推：状态转「未建立」+ note=capture-lost，
  /// 让 UI 提示用户重选模式恢复（此前失败只置 Source 内部标志，
  /// UI 仍显示已建立、用户面对静音无从下手，打磨二期）。
  /// 只用缓存拼事件：本方法在泵的 fill 里被回调，不能开 PA 会话。
  void _sendCaptureLost() {
    dbgLog('LINUXMODE capture lost (mode=$_mode); pushing capture-lost');
    _send({
      'evt': 'linuxstatus',
      'mode': _mode,
      'active': false,
      'virtualSink': _lastVirtualPresent,
      'driverLoaded': _lastDriverLoaded,
      'loopbackSource': _lastLoopbackSource,
      'defaultSink': _lastDefaultSink,
      'defaultSinkChannels': _lastSinkChannels,
      'sinks': _lastSinks,
      'sinkChannels': _lastSinkChannelsMap,
      'sinkDescriptions': _lastSinkDescriptions,
      'virtualSinkName': PulseContextService.virtualSinkName,
      'captureSource': _capture?.device ?? '',
      'defaultIsVirtual': _lastDefaultIsVirtual,
      'note': 'capture-lost',
    });
  }

  /// 只查询不改管线（设置页打开/isolate 就绪时用）。
  void reportStatus() {
    _send(_statusEvent());
  }

  Future<Map<String, dynamic>?> _probeSnapshot() async {
    if (_disposed) return null;
    final worker =
        _probeWorker ??= _probeWorkerFactory?.call() ?? LinuxProbeWorker();
    final r = await worker.probe();
    final snapshot = r['snapshot'];
    if (r['ok'] == true && snapshot is Map) {
      return Map<String, dynamic>.from(snapshot);
    }
    dbgLog('LINUXMODE probe failed: ${r['error']}');
    return null;
  }

  Future<void> _sendStatusWithProbe({String? note, bool? active}) async {
    if (_disposed) return;
    Map<String, dynamic>? snapshot;
    try {
      snapshot = await _probeSnapshot();
    } catch (e, st) {
      swallow(e, st);
    }
    if (_disposed) return;
    _send(_statusEvent(
      snapshot: snapshot,
      useCache: snapshot == null,
      note: note,
      active: active,
    ));
  }

  /// Phase 2a：周期 linuxstatus 的异步版本——PA 探测在常驻 worker 执行，
  /// 音频 isolate 只应用快照并回推事件；单飞避免并发 PA 会话。
  Future<void> reportStatusAsync() {
    if (_disposed || _probeInFlight) return Future<void>.value();
    _probeInFlight = true;
    return _serializeMode(() async {
      try {
        final snapshot = await _probeSnapshot();
        if (_disposed) return;
        _send(_statusEvent(
          snapshot: snapshot,
          useCache: snapshot == null,
        ));
      } catch (e) {
        if (!_disposed) {
          dbgLog('LINUXMODE probe error: $e');
          _send(_statusEvent(useCache: true));
        }
      } finally {
        _probeInFlight = false;
      }
    });
  }

  /// 引擎工作声道变化通知（isolate 命令路径调用：channels.count
  /// 派发、chcap 能力重派之后）。virtual 管线已建成且新宽度与
  /// sink 在服宽度不一致时整管线重建（sink 卸载重建 + 采集重挂）；
  /// 其余情形（非 virtual / 未建成 / 同宽）恒无操作。不得在泵的
  /// fill 路径调用——重建是阻塞 PA 会话。
  void onEngineChannelsChanged() {
    if (_mode != 'virtual') return;
    final built = _virtualSinkChannels;
    if (built == 0) return;
    final want = normEngineChannels(_engineChannels());
    if (want == built) return;
    dbgLog('LINUXMODE virtual sink width follow: $built -> $want; '
        'rebuilding pipeline');
    unawaited(_rebuildVirtualAsync());
  }

  Future<void> _rebuildVirtualAsync() {
    if (_disposed) return Future<void>.value();
    if (_rebuildInFlight) {
      _rebuildPending = true;
      return Future<void>.value();
    }
    _rebuildInFlight = true;
    return _serializeMode(() async {
      try {
        do {
          _rebuildPending = false;
          await _applyModeInnerAsync('virtual');
          dbgLog('LINUXMODE applied: mode=$_mode capture=${_capture?.device}');
        } while (_rebuildPending && !_disposed);
      } finally {
        _rebuildInFlight = false;
      }
    });
  }

  /// 应用模式（'virtual' | 'driver'；其余值归一为 'virtual'——
  /// 状态层 normalize 已保证合法，isolate 侧只作兜底）。失败不抛：
  /// 以 linuxstatus 事件回推结果，让 UI 决定提示而非红屏。
  void applyMode(String mode) {
    if (_disposed) return;
    _mode = mode == 'driver' ? 'driver' : 'virtual';
    try {
      _applyModeInner(_mode);
      _virtualSinkChannels = _service.virtualSinkChannels;
    } finally {
      // 每条路径（含各早退分支）都留一行结果日志：driver 缺模块这类
      // 「预期内不可用」与真故障在日志上必须可区分（S5a 实测教训）。
      dbgLog('LINUXMODE applied: mode=$_mode capture=${_capture?.device}');
    }
  }

  /// Phase 2b：命令路径异步版本——PA 探测/建 sink/卸 sink 在常驻 worker
  /// 执行；采集流 `_attachCapture` 仍留在音频 isolate（用户操作路径）。
  Future<void> applyModeAsync(String mode) {
    if (_disposed) return Future<void>.value();
    final target = mode == 'driver' ? 'driver' : 'virtual';
    _mode = target;
    return _serializeMode(() async {
      try {
        await _applyModeInnerAsync(target);
      } finally {
        dbgLog('LINUXMODE applied: mode=$_mode capture=${_capture?.device}');
      }
    });
  }

  Future<void> _applyModeInnerAsync(String mode) async {
    if (_disposed) return;
    final worker = _probeWorker ??= _newProbeWorker();
    try {
      switch (mode) {
        case 'driver':
          await worker.unloadVirtualSink();
          if (_disposed) return;
          _virtualSinkChannels = 0;
          final loadedRes = await worker.asoundLoopbackLoaded();
          if (_disposed) return;
          final loaded =
              loadedRes['ok'] == true && loadedRes['loaded'] == true;
          if (!loaded) {
            _detachCapture(restoreSaved: true);
            await _sendStatusWithProbe(
              note: 'snd-aloop-not-loaded',
              active: false,
            );
            return;
          }
          if (alsaExpert) {
            bool attached;
            try {
              attached = _attachAlsaCapture();
            } catch (e) {
              dbgLog('LINUXMODE driver ALSA attach failed: $e');
              _detachCapture(restoreSaved: true);
              await _sendStatusWithProbe(
                note: 'alsa-capture-unavailable',
                active: false,
              );
              return;
            }
            await _sendStatusWithProbe(active: attached);
            break;
          }
          final srcRes = await worker.findLoopbackSource();
          if (_disposed) return;
          final src =
              srcRes['ok'] == true ? srcRes['source'] as String? : null;
          if (src == null) {
            _detachCapture(restoreSaved: true);
            await _sendStatusWithProbe(
              note: 'loopback-source-unavailable',
              active: false,
            );
            return;
          }
          await _sendStatusWithProbe(active: _attachCapture(src));
          break;
        case 'virtual':
        default:
          final width = normEngineChannels(_engineChannels());
          final ensuredRes = await worker.ensureVirtualSink(width);
          if (_disposed) return;
          final ensured =
              ensuredRes['ok'] == true && ensuredRes['ensured'] == true;
          _virtualSinkChannels = ensured
              ? ((ensuredRes['channels'] as num?)?.toInt() ?? width)
              : 0;
          if (!ensured) {
            await worker.unloadVirtualSink();
            if (_disposed) return;
            _virtualSinkChannels = 0;
            _detachCapture(restoreSaved: true);
            await _sendStatusWithProbe(
              note: 'virtual-sink-unavailable',
              active: false,
            );
            return;
          }
          final defRes = await worker.defaultSinkName();
          if (_disposed) return;
          final def =
              defRes['ok'] == true ? defRes['name'] as String? : null;
          if (def == PulseContextService.virtualSinkName) {
            dbgLog('LINUXMODE warning: default sink IS the virtual sink; '
                'output would feed back into capture');
          }
          await _sendStatusWithProbe(
            active: _attachCapture(
              PulseContextService.virtualMonitorName,
              channels: width,
            ),
          );
          break;
      }
    } catch (e) {
      dbgLog('LINUXMODE apply($mode) failed: $e');
      if (_disposed) return;
      if (mode == 'virtual') {
        try {
          await worker.unloadVirtualSink();
        } catch (e, st) {
          swallow(e, st);
        }
        if (_disposed) return;
        _virtualSinkChannels = 0;
      }
      _detachCapture(restoreSaved: true);
      await _sendStatusWithProbe(note: 'pulse-unavailable', active: false);
    }
  }

  void _applyModeInner(String mode) {
    try {
      switch (mode) {
        case 'driver':
          _service.unloadVirtualSink();
          if (!_service.asoundLoopbackLoaded()) {
            _detachCapture(restoreSaved: true);
            _send(_statusEvent(note: 'snd-aloop-not-loaded', active: false));
            return;
          }
          if (alsaExpert) {
            // 专家路径：ALSA 直采 hw:Loopback，绕开 PA 枚举（.monitor
            // 源选择/卡序等一期坑整类不存在于这条路径）。打开失败
            // 落到外层 catch 之前先给本路径专属 note，日志带真实原因。
            bool attached;
            try {
              attached = _attachAlsaCapture();
            } catch (e) {
              dbgLog('LINUXMODE driver ALSA attach failed: $e');
              _detachCapture(restoreSaved: true);
              _send(_statusEvent(
                  note: 'alsa-capture-unavailable', active: false));
              return;
            }
            _send(_statusEvent(active: attached));
            break;
          }
          final src = _service.findLoopbackSource();
          if (src == null) {
            _detachCapture(restoreSaved: true);
            _send(_statusEvent(
                note: 'loopback-source-unavailable', active: false));
            return;
          }
          _send(_statusEvent(active: _attachCapture(src)));
          break;
        case 'virtual':
        default:
          // 宽度跟随：sink 与 monitor 采集都按引擎当前工作声道建，
          // 7.1 输入不再在虚拟设备入口被折成立体声。
          final width = normEngineChannels(_engineChannels());
          final ensured = _service.ensureVirtualSink(channels: width);
          if (!ensured) {
            _service.unloadVirtualSink();
            _detachCapture(restoreSaved: true);
            _send(_statusEvent(note: 'virtual-sink-unavailable', active: false));
            return;
          }
          final def = _service.defaultSinkName();
          if (def == PulseContextService.virtualSinkName) {
            dbgLog('LINUXMODE warning: default sink IS the virtual sink; '
                'output would feed back into capture');
          }
          _send(_statusEvent(
              active: _attachCapture(PulseContextService.virtualMonitorName,
                  channels: width)));
          break;
      }
    } catch (e) {
      dbgLog('LINUXMODE apply($mode) failed: $e');
      if (mode == 'virtual') {
        _service.unloadVirtualSink();
      }
      _detachCapture(restoreSaved: true);
      _send(_statusEvent(note: 'pulse-unavailable', active: false));
    }
  }

  Future<void> dispose() {
    final existing = _disposeFuture;
    if (existing != null) return existing;
    _disposed = true;
    final future = _serializeMode(() async {
      final worker = _probeWorker;
      _probeWorker = null;
      if (worker != null) {
        try {
          await worker.close();
        } catch (e, st) {
          swallow(e, st);
        }
      }
      _detachCapture(restoreSaved: false);
      _service.unloadVirtualSink();
      _virtualSinkChannels = 0;
    });
    _disposeFuture = future;
    return future;
  }
}
