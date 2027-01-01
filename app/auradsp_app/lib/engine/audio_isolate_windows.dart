// part of audio_isolate.dart —— Windows 管线本地捕获链（全接线 W2，
// 2026-11-10）。与 audio_isolate_linux.dart 的 LinuxModeController
// 同构：模式命令到达时组建/拆除采集管线，泵本身不感知。
//
// 语义（用户裁定「全接线」）：管线输入 = WASAPI 且输出 =
// WASAPI 时，链路 = 本地链——WasapiCapture（渲染端点回录或
// 捕获端点直采）作 Source 喂本地引擎，WasapiOut 渲染到
// pipelineOutputDevice 指定端点（不再恒绑系统默认端点）。
// 输入 = VAIO/ASIO 时仍走既有桥链，本控制器只负责在桥启动
// 时拆除捕获链（互斥）。
part of 'audio_isolate.dart';

/// 采集型 Source 的 Windows 面（与 LinuxCaptureSource 同形）：
/// 泵只认 Source，控制器还要 failed/dispose 做状态回推与拆除。
abstract class WindowsCaptureSource implements Source {
  bool get failed;
  void dispose();
}

/// 把 WasapiCapture 的推模型（设备成包到达）适配到泵的拉
/// 模型 fill 契约：内部环形 FIFO 承接排包，fill 按需取帧、
/// 不足补零（欠载语义与 Linux 捕获源/FileSource 一致）。
///
/// 采样率：捕获设备优先在 init 时请求引擎率（WASAPI 服务端
/// 转换）；协商率仍与泵率不同时在此做线性重采样（FileSource
/// 同式，分数游标跨调用保留）。
class WasapiCaptureSourceImpl implements WindowsCaptureSource, RawMultichannelSource {
  WasapiCaptureSourceImpl(this._capture)
      : _fifo = Float32List(
            _capFrames * (_capture.mix.channels > 0 ? _capture.mix.channels : 2)),
        _lastBlock = Float32List(
            8192 * (_capture.mix.channels > 0 ? _capture.mix.channels : 2)); // APP1-63 与 maxBlockFrames 上限对齐

  final WasapiCapture _capture;
  bool _failed = false;
  int _consecutiveErrors = 0;
  static const int _maxConsecutiveErrors = 5;

  @override
  bool get failed => _failed;

  @override
  int get rawCh => _capture.mix.channels;

  @override
  bool get hasRaw => rawCh > 2;

  /// 失效一次性回调（控制器回推 capturestatus 用）。
  void Function()? onFailed;

  static const int _capFrames = 16384;
  static const int _highWater = 8192;
  static const int _targetDepth = 4096;
  final ThrottledLog _dropLog =
      ThrottledLog('capture-fifo-drop', head: 3, every: 200);
  final Float32List _fifo;
  final Float32List _lastBlock;
  int _lastBlockFrames = 0;
  int _lastBlockDeviceRate = 0;

  int _r = 0; // 读游标（帧）
  int _n = 0; // 在仓帧数
  double _frac = 0; // 重采样分数游标（输入帧坐标）
  Float32List? _scratch;

  @override
  void fill(Float32List out, int frames, int deviceRate) {
    _lastBlockFrames = 0;
    if (_failed) {
      _zero(out, frames);
      return;
    }
    try {
      _drain();
      _consecutiveErrors = 0;
    } catch (e, st) {
      _consecutiveErrors++;
      if (_consecutiveErrors >= _maxConsecutiveErrors) {
        _failed = true;
        dbgLog('capturemode: capture source failed after $_consecutiveErrors errors: $e');
        onFailed?.call();
      } else {
        dbgLog('capturemode: transient capture drain error ($_consecutiveErrors/$_maxConsecutiveErrors): $e');
      }
      swallow(e, st);
      _zero(out, frames);
      return;
    }
    final ch = rawCh;
    final capRate = _capture.sampleRate;
    final maxBlockCapacity = _lastBlock.length ~/ ch;
    final actualFrames = math.min(frames, maxBlockCapacity);

    if (capRate == deviceRate) {
      final take = math.min(actualFrames, _n);
      for (var i = 0; i < take; i++) {
        final baseFifo = ((_r + i) % _capFrames) * ch;
        final baseBlock = i * ch;
        for (var c = 0; c < ch; c++) {
          _lastBlock[baseBlock + c] = _fifo[baseFifo + c];
        }
        out[i * 2] = _lastBlock[baseBlock];
        out[i * 2 + 1] = _lastBlock[baseBlock + (ch > 1 ? 1 : 0)];
      }
      _r = (_r + take) % _capFrames;
      _n -= take;
      _zeroFrom(out, take, frames);
      _lastBlockFrames = take;
      _lastBlockDeviceRate = deviceRate;
    } else {
      final ratio = capRate / deviceRate;
      var avail = 0;
      if (_n >= 2) {
        avail = ((_n - 1 - _frac) / ratio).floor() + 1;
        if (avail < 0) avail = 0;
      }
      final produce = math.min(actualFrames, avail);
      for (var i = 0; i < produce; i++) {
        final pos = _frac + i * ratio;
        final i0 = pos.floor();
        final f = pos - i0;
        final a = ((_r + i0) % _capFrames) * ch;
        final b = ((_r + i0 + 1) % _capFrames) * ch;
        final baseBlock = i * ch;
        for (var c = 0; c < ch; c++) {
          _lastBlock[baseBlock + c] = _fifo[a + c] * (1 - f) + _fifo[b + c] * f;
        }
        out[i * 2] = _lastBlock[baseBlock];
        out[i * 2 + 1] = _lastBlock[baseBlock + (ch > 1 ? 1 : 0)];
      }
      _zeroFrom(out, produce, frames);
      final consumed = _frac + produce * ratio;
      final (drop, frac) =
          captureResampleDrop(consumed: consumed, inFifo: _n); // APP1-62
      _r = (_r + drop) % _capFrames;
      _n -= drop;
      _frac = frac;
      _lastBlockFrames = produce;
      _lastBlockDeviceRate = deviceRate;
    }
  }

  @override
  void fillRaw(Float32List out, int frames, int deviceRate) {
    if (_failed) {
      out.fillRange(0, frames * rawCh, 0.0);
      return;
    }
    final ch = rawCh;
    // 如果刚刚在同轮调用过 fill，直接复用已转换的 _lastBlock，对齐且不重复消费 FIFO
    if (_lastBlockFrames > 0 && _lastBlockDeviceRate == deviceRate) {
      final copyFrames = math.min(frames, _lastBlockFrames);
      for (var i = 0; i < copyFrames * ch; i++) {
        out[i] = _lastBlock[i];
      }
      if (copyFrames < frames) {
        out.fillRange(copyFrames * ch, frames * ch, 0.0);
      }
      return;
    }
    // 独立调用回退：从 _fifo 提取
    final capRate = _capture.sampleRate;
    if (capRate == deviceRate) {
      final take = math.min(frames, _n);
      for (var i = 0; i < take; i++) {
        final baseFifo = ((_r + i) % _capFrames) * ch;
        final baseOut = i * ch;
        for (var c = 0; c < ch; c++) {
          out[baseOut + c] = _fifo[baseFifo + c];
        }
      }
      _r = (_r + take) % _capFrames;
      _n -= take;
      if (take < frames) {
        out.fillRange(take * ch, frames * ch, 0.0);
      }
    } else {
      final ratio = capRate / deviceRate;
      var avail = 0;
      if (_n >= 2) {
        avail = ((_n - 1 - _frac) / ratio).floor() + 1;
        if (avail < 0) avail = 0;
      }
      final produce = math.min(frames, avail);
      for (var i = 0; i < produce; i++) {
        final pos = _frac + i * ratio;
        final i0 = pos.floor();
        final f = pos - i0;
        final a = ((_r + i0) % _capFrames) * ch;
        final b = ((_r + i0 + 1) % _capFrames) * ch;
        final baseOut = i * ch;
        for (var c = 0; c < ch; c++) {
          out[baseOut + c] = _fifo[a + c] * (1 - f) + _fifo[b + c] * f;
        }
      }
      final consumed = _frac + produce * ratio;
      final (drop, frac) =
          captureResampleDrop(consumed: consumed, inFifo: _n); // APP1-62
      _r = (_r + drop) % _capFrames;
      _n -= drop;
      _frac = frac;
      if (produce < frames) {
        out.fillRange(produce * ch, frames * ch, 0.0);
      }
    }
  }

  void _drain() {
    // 深度管理（细审 R-A M1）：捕获/渲染双设备时钟漂移与
    // 泵停顿会把 FIFO 深度单调推高、延迟永久累积——越过
    // 高水位时丢最旧帧回落到目标深度，宁丢旧帧不攒延迟。
    if (_n > _highWater) {
      final drop = _n - _targetDepth;
      _r = (_r + drop) % _capFrames;
      _n -= drop;
      _frac = 0;
      if (_dropLog.shouldLog) {
        dbgLog('capturemode: fifo drop $drop frames (depth mgmt)');
      }
    }
    final free = _capFrames - _n;
    // 仓满时本轮不排包：drainInto 守整包契约（装不下整包
    // 不读），剩余空间过小时强行排包只会把新包永久留在
    // 设备缓冲里错位——留待消费腾出空间后再排。
    if (free < 2048) return;
    final ch = rawCh;
    _scratch ??=
        Float32List(math.max(8192, _capture.bufferFrames * ch) * 2);
    final maxIn = math.min(free, _scratch!.length ~/ ch);
    final got = _capture.drainInto(_scratch!, maxIn);
    for (var i = 0; i < got; i++) {
      final baseFifo = ((_r + _n + i) % _capFrames) * ch;
      final baseScratch = i * ch;
      for (var c = 0; c < ch; c++) {
        _fifo[baseFifo + c] = _scratch![baseScratch + c];
      }
    }
    _n += got;
  }

  void _zero(Float32List out, int frames) => _zeroFrom(out, 0, frames);

  void _zeroFrom(Float32List out, int from, int frames) {
    for (var i = from; i < frames; i++) {
      out[i * 2] = 0;
      out[i * 2 + 1] = 0;
    }
  }

  @override
  void dispose() {
    try {
      _capture.stop();
      _capture.dispose(); // APP1-75
    } catch (e, st) {
      swallow(e, st);
    }
  }
}

/// Windows 捕获链管理（isolate 侧）。只经构造注入的回调触碰
/// isolate 的局部状态（source 槽、audioOut 槽、事件口、引擎
/// 率），自身持有捕获设备对象。Phase 2c：COM 创建经控制面
/// worker 异步完成，音频 isolate 只做轻量 wrapper 绑定与泵内
/// 调用；attach/detach/reinit 串行排队，不阻塞泵事件循环。
class WindowsCaptureController {
  WindowsCaptureController({
    required this._getSource,
    required this._setSource,
    required this._getAudioOut,
    required this._setAudioOut,
    required this._send,
    required this._engineRate,
  });

  final Source? Function() _getSource;
  final void Function(Source?) _setSource;
  final AudioOut? Function() _getAudioOut;
  final void Function(AudioOut?) _setAudioOut;
  final void Function(Map<String, dynamic>) _send;
  final double Function() _engineRate;

  /// Phase 2c：COM 创建请求通道（控制面 worker）。null = 直接同步创建
  /// （仅测试/无 worker 场景）；生产由 audio_isolate 注入 controlRequest。
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? request;

  WasapiCaptureSourceImpl? _capture;
  Source? _savedSource;

  /// 输出恢复锚（细审 R-A M2）：首次组建捕获链前 isolate
  /// 输出所绑的端点 ID（null = 当时无 WasapiOut/非该类）。
  /// detach 时据此把 audioOut 还回去，防止管线输出端点
  /// 泄漏到直通范式与桥停回升路径。
  String? _preAttachOutputId;
  bool _outputWasRebuilt = false;

  /// 本次组建的镜像端点（2×2 S3）：null = 无镜像；'' = 系统
  /// 默认端点。仅在主输出为 VAIO 端点时由命令层给出（状态层
  /// 按监听开关与选择器裁决），reinitOutput 重建时沿用。
  String? _mirrorEndpoint;

  /// 串行化 attach/detach/reinit：COM 创建在 worker 异步完成，
  /// 期间新命令到达时按到达顺序排队，避免旧结果覆盖新状态。
  Future<void> _opChain = Future<void>.value();

  Future<T> _serialize<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _opChain = _opChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  int _pendingAttach = 0;

  /// 捕获链是否真在供数（APP1-65，2026-12-28）：有采集对象且它没失效。
  /// 失败回推 capture-lost 后对象留在原位等重建，光看 `_capture != null`
  /// 会把已失效的链报成在场（Linux 侧同一判据）。
  ///
  /// [activeOrPending] 没有跟着改：那条口径供 capturerestart／测试源
  /// 接管／VAIO 自愈重试排队或让位，失效链在那里仍算「在场」；改它会
  /// 动到真机上的自愈时序，没有实机验证不动。
  bool get active {
    final cap = _capture;
    return cap != null && !cap.failed;
  }

  /// attach 已入队但尚未完成（COM 创建在 worker 异步进行）时也视为
  /// 捕获链在场：capturerestart/测试源接管/VAIO 自愈重试据此排队或让位。
  bool get activeOrPending => _capture != null || _pendingAttach > 0;

  void _sendStatus(bool activeNow, String note) {
    _send({'evt': 'capturestatus', 'active': activeNow, 'note': note});
  }

  void _sendOutputInfo(AudioOut? out) {
    final primary = out is MirrorAudioOut ? out.primary : out;
    _send({
      'evt': 'outputInfo',
      'deviceRate': primary?.sampleRate ?? 0,
      'deviceCh': primary?.channels ?? 0,
      'bufferFrames': primary?.bufferFrames ?? 0,
      'engineRate': _engineRate(),
    });
  }

  Future<WasapiOut> _createOut({
    required String endpointId,
    int? requestedSampleRate,
  }) async {
    final req = request;
    if (req == null) {
      final out = WasapiOut()..endpointId = endpointId;
      out.init(requestedSampleRate: requestedSampleRate);
      return out;
    }
    final r = await req({
      'op': 'wasapiCreateOut',
      'endpointId': endpointId,
      'requestedSampleRate': requestedSampleRate,
    });
    final rc = (r['rc'] as num?)?.toInt();
    if (rc != Status.ok) {
      throw StateError('wasapiCreateOut failed: ${r['msg'] ?? 'rc=$rc'}');
    }
    final raw = r['raw'];
    if (raw is! Map) throw StateError('wasapiCreateOut: missing raw');
    return WasapiOut.fromRaw(Map<String, dynamic>.from(raw));
  }

  Future<WasapiCapture> _createCapture({
    required String endpointId,
    required bool loopback,
    int? requestedSampleRate,
  }) async {
    final req = request;
    if (req == null) {
      final cap = WasapiCapture();
      cap.init(
        endpointId: endpointId,
        loopback: loopback,
        requestedSampleRate: requestedSampleRate,
      );
      return cap;
    }
    final r = await req({
      'op': 'wasapiCreateCapture',
      'endpointId': endpointId,
      'loopback': loopback,
      'requestedSampleRate': requestedSampleRate,
    });
    final rc = (r['rc'] as num?)?.toInt();
    if (rc != Status.ok) {
      throw StateError('wasapiCreateCapture failed: ${r['msg'] ?? 'rc=$rc'}');
    }
    final raw = r['raw'];
    if (raw is! Map) throw StateError('wasapiCreateCapture: missing raw');
    return WasapiCapture.fromRaw(Map<String, dynamic>.from(raw));
  }

  /// 拆捕获链：存档源按 [restoreSaved] 恢复（显式关链时
  /// 恢复用户先前的测试源；被桥接管/被新源覆盖时不恢复），
  /// 并把组建时重建过的输出端点还回去（_restoreOutputIfRebuilt）。
  Future<void> detach({required bool restoreSaved}) =>
      _serialize(() async {
        _mirrorEndpoint = null;
        _detachCaptureOnly(restoreSaved: restoreSaved);
        await _restoreOutputIfRebuilt();
      });

  void _detachCaptureOnly({required bool restoreSaved}) {
    final cap = _capture;
    if (cap == null) return;
    _capture = null;
    cap.dispose();
    if (identical(_getSource(), cap)) {
      _setSource(restoreSaved ? _savedSource : null);
    }
    _savedSource = null;
    _sendStatus(false, '');
    dbgLog('capturemode: detached');
  }

  /// 组建时重建过输出 → 按锚点重建回去（回滚口径同
  /// _rebuildOutput）。桥接管路径下（start* 首行 detach）
  /// 恢复同样正确：交接会停掉该实例，桥停后 resumeWasapi
  /// 回升的正是用户原默认端点。
  Future<void> _restoreOutputIfRebuilt() async {
    if (!_outputWasRebuilt) return;
    _outputWasRebuilt = false;
    final back = _preAttachOutputId;
    _preAttachOutputId = null;
    await _rebuildOutput(back ?? '', _engineRate());
    dbgLog('capturemode: output restored to '
        '${back == null || back.isEmpty ? "(default)" : back}');
  }

  /// 输出端点失效后的原地重建（第五轮 S2）：当前 WasapiOut 客户
  /// 端被端点栈重启打死（0x88890004）时，泵调用本方法——以当前
  /// 实例的端点 id 为目标走 _rebuildOutput 的回滚链（目标端点 →
  /// 组建前锚点 → 默认端点）。恢复判据 = 新实例已 started（落到
  /// 回滚端点也算恢复：原端点多半已消失）。捕获链在场时同样适
  /// 用：换入经 _setAudioOut 缝，捕获源不受影响。
  Future<bool> reinitOutput() => _serialize(() async {
        final cur = _getAudioOut();
        final primary = cur is MirrorAudioOut ? cur.primary : cur;
        final id = primary is WasapiOut ? primary.endpointId : '';
        await _rebuildOutput(id, _engineRate(),
            rollbackTo: _preAttachOutputId, mirrorEndpoint: _mirrorEndpoint);
        final now = _getAudioOut();
        final ok = now != null && now.started;
        dbgLog('wasapi: out reinit ${ok ? 'recovered' : 'still down'} '
            '(target=${id.isEmpty ? '(default)' : id})');
        return ok;
      });

  /// 组建捕获链：输出端点对齐（必要时重建 WasapiOut 并校验
  /// 协商率 == 引擎率）→ 捕获设备 init/start → 装源。
  /// 任一步失败都回推 capturestatus(active:false, note)，
  /// 不抛（命令处理层无恢复语义，状态以事件为准）。
  Future<void> attach({
    required String captureEndpoint,
    required bool loopback,
    required String outputEndpoint,
    String? mirrorEndpoint,
  }) {
    _pendingAttach++;
    return _serialize(() async {
      try {
        _detachCaptureOnly(restoreSaved: false);
        _mirrorEndpoint = mirrorEndpoint;
        _savedSource = _getSource();
        final engineRate = _engineRate();

        // 输出恢复锚：首次组建时记下当时的输出端点（capturerestart
        // 连环 attach 时锚已在，不覆盖——锚必须是链外原始端点）。
        if (!_outputWasRebuilt) {
          final cur0 = _getAudioOut();
          final prim0 = cur0 is MirrorAudioOut ? cur0.primary : cur0;
          _preAttachOutputId = prim0 is WasapiOut ? prim0.endpointId : null;
        }

        final cur = _getAudioOut();
        final prim = cur is MirrorAudioOut ? cur.primary : cur;
        final curId = prim is WasapiOut ? prim.endpointId : null;
        final curMirror = cur is MirrorAudioOut ? cur.mirror : null;
        final curMirrorId =
            curMirror is WasapiOut ? curMirror.endpointId : null;
        if (cur == null ||
            curId != outputEndpoint ||
            curMirrorId != mirrorEndpoint) {
          _outputWasRebuilt = true;
          if (!await _rebuildOutput(outputEndpoint, engineRate,
              rollbackTo: _preAttachOutputId,
              mirrorEndpoint: mirrorEndpoint)) {
            // _rebuildOutput 已回滚（优先回锚点）：以回滚结果为
            // 新基线，锚点使命结束。
            _outputWasRebuilt = false;
            _preAttachOutputId = null;
            _sendStatus(false, 'output-init-failed');
            return;
          }
        }
        final out = _getAudioOut();
        // 降级态存量实例可能从未 Start（细审 R-A L2）：无重建
        // 路径也要确保渲染侧已启动，否则链报 active 却无声。
        if (out != null && !out.started) {
          try {
            out.start();
          } catch (e) {
            dbgLog('capturemode: existing output start failed: $e');
            await _restoreOutputIfRebuilt();
            _sendStatus(false, 'output-init-failed');
            return;
          }
        }
        if (out != null && engineRate > 0 && out.sampleRate != engineRate) {
          // 设备拒绝以引擎率协商并回落原生混音率：不再拒绝起链/回滚
          // 输出（旧行为让设备选择与实际输出脱节、采样率显示不刷新）。
          // 泵写设备前按引擎率→设备率重采样，界面经 outputInfo 显示
          // 实际设备率。
          dbgLog('capturemode: rate mismatch out=${out.sampleRate} '
              'engine=$engineRate — output resample enabled');
        }

        WasapiCapture? cap;
        try {
          cap = await _createCapture(
            endpointId: captureEndpoint,
            loopback: loopback,
            requestedSampleRate: engineRate > 0 ? engineRate.toInt() : null,
          );
          cap.start();
        } catch (e) {
          dbgLog('capturemode: capture init failed: $e');
          try {
            cap?.dispose();
          } catch (e2, st2) {
            swallow(e2, st2);
          }
          await _restoreOutputIfRebuilt();
          _sendStatus(false, 'capture-init-failed');
          return;
        }
        final c = cap;
        final src = WasapiCaptureSourceImpl(c)..onFailed = _sendCaptureLost;
        _capture = src;
        _setSource(src);
        _sendStatus(true, '');
        dbgLog('capturemode: attached cap='
            '${captureEndpoint.isEmpty ? "(default)" : captureEndpoint} '
            'loopback=$loopback capRate=${c.sampleRate} '
            'outRate=${out?.sampleRate}');
      } finally {
        _pendingAttach--;
      }
    });
  }

  /// 按端点 ID 重建本地输出（新 WasapiOut 实例；旧实例先
  /// stop）。失败时回滚到默认端点实例（尽力保住本地输出），
  /// 回滚也失败则置空（泵的降级路径接管）。
  void _disposeOut(AudioOut? o) {
    if (o is WasapiOut) {
      try {
        o.dispose();
      } catch (e, st) {
        swallow(e, st);
      }
    } else if (o is MirrorAudioOut) {
      _disposeOut(o.primary);
      _disposeOut(o.mirror);
    }
  }

  Future<bool> _rebuildOutput(String endpointId, double engineRate,
      {String? rollbackTo, String? mirrorEndpoint}) async {
    final old = _getAudioOut();
    final oldMirror = old is MirrorAudioOut ? old.mirror : null;
    try {
      old?.stop();
    } catch (e, st) {
      swallow(e, st);
    }
    // 先摘掉 audioOut 再释放旧 COM：_createOut 会 await worker，泵循环
    // 在等待期间仍会跑，不能让它拿到已 dispose 的旧实例。
    _setAudioOut(null);
    _disposeOut(old);
    if (oldMirror != null) _disposeOut(oldMirror);
    final rate = engineRate > 0 ? engineRate.toInt() : null;
    WasapiOut? created;
    try {
      created = await _createOut(
          endpointId: endpointId, requestedSampleRate: rate);
      created.start();
    } catch (e) {
      dbgLog('capturemode: output rebuild failed ($endpointId): $e');
      try {
        created?.dispose();
      } catch (e2, st2) {
        swallow(e2, st2);
      }
      // 回滚优先回组建前锚点，其次默认端点（尽力保住本地
      // 输出，不让一次失败把输出带走）。
      final candidates = <String>[?rollbackTo, ''];
      var restored = false;
      for (final rb in candidates) {
        WasapiOut? back;
        try {
          back = await _createOut(endpointId: rb, requestedSampleRate: rate);
          back.start();
          _setAudioOut(back);
          _sendOutputInfo(back);
          restored = true;
          break;
        } catch (e2, st2) {
          swallow(e2, st2);
          try {
            back?.dispose();
          } catch (e3, st3) {
            swallow(e3, st3);
          }
        }
      }
      if (!restored) {
        _setAudioOut(null);
        _sendOutputInfo(null);
      }
      return false;
    }
    final n = created;
    // 镜像（2×2 S3）：主输出已就绪后尽力挂镜像——挂不上/率不
    // 一致就主路单独跑，绝不因镜像失败回滚主输出。
    AudioOut out = n;
    if (mirrorEndpoint != null && mirrorEndpoint != endpointId) {
      WasapiOut? mir;
      try {
        mir = await _createOut(
            endpointId: mirrorEndpoint, requestedSampleRate: n.sampleRate);
        mir.start();
        if (mir.sampleRate == n.sampleRate) {
          out = MirrorAudioOut(n, mir, onMirrorError: (e, st) {
            swallow(e, st);
            dbgLog('capturemode: mirror dropped after failure: $e');
          });
          dbgLog('capturemode: mirror attached endpoint='
              '${mirrorEndpoint.isEmpty ? "(default)" : mirrorEndpoint}');
        } else {
          dbgLog('capturemode: mirror refused (rate ${mir.sampleRate} '
              '!= main ${n.sampleRate})');
          try {
            mir.stop();
          } catch (e, st) {
            swallow(e, st);
          }
          try {
            mir.dispose();
          } catch (e, st) {
            swallow(e, st);
          }
        }
      } catch (e, st) {
        swallow(e, st);
        dbgLog('capturemode: mirror init failed '
            '(${mirrorEndpoint.isEmpty ? "(default)" : mirrorEndpoint}): $e');
        try {
          mir?.dispose();
        } catch (e2, st2) {
          swallow(e2, st2);
        }
      }
    }
    _setAudioOut(out);
    _sendOutputInfo(out);
    dbgLog('capturemode: output rebuilt endpoint='
        '${endpointId.isEmpty ? "(default)" : endpointId} '
        'rate=${n.sampleRate}');
    return true;
  }

  void _sendCaptureLost() {
    dbgLog('capturemode: capture lost');
    _sendStatus(false, 'capture-lost');
  }
}
