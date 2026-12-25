// wasapi_com_worker.dart — Phase 3：专用平台 COM worker（WASAPI COM 创建 +
// VAIO 捕获端点格式同步）。
//
// 与 AudioControlWorker 解耦：WASAPI 驱动在 Initialize/GetMixFormat 或 VAIO
// 端点格式同步长时间阻塞时，只占用本 worker，不阻塞引擎控制/桥控制队列。
// worker 懒启动、按 reqId 串行回执；请求超时后放弃当前 isolate（kill + 关闭
// 端口），下一次请求重新启动 worker。注意：Dart Isolate.kill 不能中断正在执行
// 的 native FFI 调用；若驱动真正挂死，旧 isolate 的 native 线程可能残留，但
// 控制面与音频 isolate 不再被其阻塞。
import 'dart:async';
import 'dart:isolate';

import '../auradsp_ffi.dart';
import '../audio_out/audio_in_wasapi.dart';
import '../audio_out/audio_out_wasapi.dart';
import '../audio_vaio_bridge.dart';
import '../debug_log.dart';

class WasapiComWorker {
  WasapiComWorker({
    this.startTimeout = const Duration(seconds: 5),
    this.requestTimeout = const Duration(seconds: 8),
    this.abandonGrace = const Duration(milliseconds: 500),
  });

  final Duration startTimeout;
  final Duration requestTimeout;

  /// 超时/关闭时给在途 worker 的收尾宽限：先发 close 让当前 native 调用
  /// 返回并释放未接管的裸 COM 指针，宽限到期再 kill isolate。
  final Duration abandonGrace;

  Isolate? _isolate;
  SendPort? _toWorker;
  Completer<void>? _readyCompleter;
  Future<void>? _starting;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  final Map<int, _WasapiDrain> _drains = {};
  int _generation = 0;
  int _nextReqId = 1;
  bool _ready = false;
  bool _closed = false;

  /// worker 就绪（含超时/异常后的重启）回调。
  void Function()? onStarted;

  /// 测试 seam：为 true 时不向 worker 发送请求，用于验证超时放弃/重启。
  bool debugDropRequestsForTest = false;

  Future<Map<String, dynamic>> request(Map<String, dynamic> payload) =>
      _request(payload);

  Future<Map<String, dynamic>> _request(Map<String, dynamic> payload) async {
    if (_closed) {
      return {'rc': Status.eState, 'msg': 'worker closed', 'tookMs': 0};
    }
    try {
      await _ensureStarted();
    } catch (e) {
      return {'rc': Status.eState, 'msg': 'wasapi worker start failed: $e'};
    }
    if (_closed) {
      return {'rc': Status.eState, 'msg': 'worker closed', 'tookMs': 0};
    }
    final reqId = _nextReqId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[reqId] = completer;
    try {
      if (!debugDropRequestsForTest) {
        _toWorker!.send({...payload, 'reqId': reqId});
      }
    } catch (e) {
      _pending.remove(reqId);
      _abandonWorker();
      return {'rc': Status.eState, 'msg': 'wasapi worker send failed: $e'};
    }
    try {
      return await completer.future.timeout(requestTimeout);
    } on TimeoutException {
      _pending.remove(reqId);
      _abandonWorker();
      return {
        'rc': Status.eState,
        'msg': 'wasapi worker timeout after ${requestTimeout.inMilliseconds}ms',
      };
    } catch (e) {
      _pending.remove(reqId);
      return {'rc': Status.eState, 'msg': '$e'};
    }
  }

  Future<void> _ensureStarted() {
    if (_ready) return Future<void>.value();
    final starting = _starting;
    if (starting != null) return starting;
    final future = _start();
    _starting = future;
    return future.whenComplete(() {
      if (identical(_starting, future)) _starting = null;
    });
  }

  Future<void> _start() async {
    final gen = ++_generation;
    final fromWorker = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final drain = _WasapiDrain(fromWorker, errorPort, exitPort);
    _drains[gen] = drain;
    final ready = Completer<void>();
    _readyCompleter = ready;
    final readyFuture = ready.future.timeout(startTimeout);
    readyFuture.ignore();

    fromWorker.listen((msg) {
      if (msg is Map && msg['ready'] != null) {
        if (gen != _generation) return;
        if (msg['ready'] == true) {
          _toWorker = msg['port'] as SendPort;
          _ready = true;
          _readyCompleter = null;
          if (!ready.isCompleted) ready.complete();
          onStarted?.call();
        } else if (!ready.isCompleted) {
          ready.completeError(
            StateError('wasapi com worker init failed: ${msg['error']}'),
          );
        }
        return;
      }
      if (msg is Map && msg['reqId'] is int) {
        final completer = _pending.remove(msg['reqId'] as int);
        if (completer != null && !completer.isCompleted) {
          completer.complete(Map<String, dynamic>.from(msg));
        } else {
          _releaseLateRaw(msg);
        }
      }
    });
    errorPort.listen((msg) {
      if (gen == _generation) {
        _failAll(StateError('wasapi com worker error: $msg'));
      } else {
        _drains.remove(gen)?.close();
      }
    });
    exitPort.listen((_) {
      if (gen == _generation) {
        if (!_closed) {
          _failAll(StateError('wasapi com worker exited'));
        } else {
          _drains.remove(gen)?.close();
        }
      } else {
        _drains.remove(gen)?.close();
      }
    });

    try {
      final isolate = await Isolate.spawn<SendPort>(
        _wasapiComWorkerMain,
        fromWorker.sendPort,
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
        errorsAreFatal: true,
      );
      if (_closed) {
        isolate.kill(priority: Isolate.immediate);
        throw StateError('wasapi com worker closed during start');
      }
      _isolate = isolate;
      await readyFuture;
    } catch (e) {
      _failAll(e);
      rethrow;
    }
  }

  void _releaseLateRaw(Map msg) {
    final raw = msg['raw'];
    if (raw is! Map) return;
    final rawMap = Map<String, dynamic>.from(raw);
    final kind = msg['kind'];
    if (kind == 'capture' || rawMap.containsKey('captureClient')) {
      WasapiCapture.releaseRaw(rawMap);
    } else if (kind == 'out' || rawMap.containsKey('renderClient')) {
      WasapiOut.releaseRaw(rawMap);
    }
  }

  void _abandonWorker() {
    final gen = _generation;
    final isolate = _isolate;
    final toWorker = _toWorker;
    final drain = _drains[gen];
    final ready = _readyCompleter;
    _readyCompleter = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(StateError('wasapi com worker abandoned'));
    }
    _ready = false;
    _toWorker = null;
    _isolate = null;
    final pending = Map<int, Completer<Map<String, dynamic>>>.of(_pending);
    _pending.clear();
    for (final completer in pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('wasapi com worker abandoned'));
      }
    }
    if (isolate == null) {
      drain?.close();
      _drains.remove(gen);
      return;
    }
    try {
      toWorker?.send({'op': 'close'});
    } catch (e) {
      // swallow: worker 已退出，下面 kill/close 兜底
    }
    if (drain == null) {
      try {
        isolate.kill(priority: Isolate.immediate);
      } catch (e) {
        // swallow: isolate 已终止，kill 失败不改变收尾结果
      }
      return;
    }
    drain.timer = Timer(abandonGrace, () {
      try {
        isolate.kill(priority: Isolate.immediate);
      } catch (e) {
        // swallow: isolate 已终止，kill 失败不改变收尾结果
      }
      drain.close();
      _drains.remove(gen);
    });
  }

  void _failAll(Object error) {
    final gen = _generation;
    final ready = _readyCompleter;
    _readyCompleter = null;
    if (ready != null && !ready.isCompleted) ready.completeError(error);
    final pending = Map<int, Completer<Map<String, dynamic>>>.of(_pending);
    _pending.clear();
    for (final completer in pending.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _ready = false;
    _toWorker = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _drains.remove(gen)?.close();
  }

  /// 测试注入：模拟 worker 异常退出，验证下次请求重启。
  void debugKillForTest() {
    _isolate?.kill(priority: Isolate.immediate);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final gen = _generation;
    final ready = _readyCompleter;
    _readyCompleter = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(StateError('wasapi com worker closed'));
    }
    final isolate = _isolate;
    final toWorker = _toWorker;
    final drain = _drains[gen];
    _ready = false;
    _toWorker = null;
    _isolate = null;
    final pending = Map<int, Completer<Map<String, dynamic>>>.of(_pending);
    _pending.clear();
    for (final completer in pending.values) {
      if (!completer.isCompleted) {
        completer.complete({
          'rc': Status.eState,
          'msg': 'worker closed',
          'tookMs': 0,
        });
      }
    }
    if (isolate == null) {
      drain?.close();
      _drains.remove(gen);
      return;
    }
    try {
      toWorker?.send({'op': 'close'});
    } catch (e) {
      // swallow: worker 已退出，下面 kill/close 兜底
    }
    if (drain == null) {
      try {
        isolate.kill(priority: Isolate.immediate);
      } catch (e) {
        // swallow: isolate 已终止，kill 失败不改变收尾结果
      }
      return;
    }
    final done = Completer<void>();
    drain.onClosed = () {
      if (!done.isCompleted) done.complete();
    };
    drain.timer = Timer(abandonGrace, () {
      try {
        isolate.kill(priority: Isolate.immediate);
      } catch (e) {
        // swallow: isolate 已终止，kill 失败不改变收尾结果
      }
      drain.close();
      _drains.remove(gen);
    });
    await done.future;
  }
}

class _WasapiDrain {
  _WasapiDrain(this.fromWorker, this.errorPort, this.exitPort);

  final ReceivePort fromWorker;
  final ReceivePort errorPort;
  final ReceivePort exitPort;
  Timer? timer;
  bool closed = false;
  void Function()? onClosed;

  void close() {
    if (closed) return;
    closed = true;
    timer?.cancel();
    timer = null;
    fromWorker.close();
    errorPort.close();
    exitPort.close();
    onClosed?.call();
  }
}

void _wasapiComWorkerMain(SendPort reply) {
  debugLogUseRole('wasapi');
  final port = ReceivePort();
  reply.send({'ready': true, 'port': port.sendPort});
  port.listen((raw) {
    if (raw is! Map) return;
    final m = Map<String, dynamic>.from(raw);
    if (m['op'] == 'close') {
      port.close();
      return;
    }
    final reqId = m['reqId'];
    if (reqId is! int) return;
    try {
      final op = m['op'] as String?;
      if (op == 'wasapiCreateOut') {
        final endpointId = (m['endpointId'] as String?) ?? '';
        final requestedSampleRate =
            (m['requestedSampleRate'] as num?)?.toInt();
        WasapiOut? out;
        Map<String, dynamic>? raw;
        try {
          out = WasapiOut()..endpointId = endpointId;
          out.init(requestedSampleRate: requestedSampleRate);
          raw = out.detachRaw();
          out = null;
          reply.send({
            'reqId': reqId,
            'rc': Status.ok,
            'kind': 'out',
            'raw': raw,
          });
        } catch (e) {
          out?.dispose();
          if (raw != null) WasapiOut.releaseRaw(raw);
          reply.send({
            'reqId': reqId,
            'rc': Status.eState,
            'msg': 'worker-exception: $e',
            'tookMs': 0,
          });
        }
      } else if (op == 'wasapiCreateCapture') {
        final endpointId = (m['endpointId'] as String?) ?? '';
        final loopback = m['loopback'] == true;
        final requestedSampleRate =
            (m['requestedSampleRate'] as num?)?.toInt();
        WasapiCapture? cap;
        Map<String, dynamic>? raw;
        try {
          cap = WasapiCapture();
          cap.init(
            endpointId: endpointId,
            loopback: loopback,
            requestedSampleRate: requestedSampleRate,
          );
          raw = cap.detachRaw();
          cap = null;
          reply.send({
            'reqId': reqId,
            'rc': Status.ok,
            'kind': 'capture',
            'raw': raw,
          });
        } catch (e) {
          cap?.dispose();
          if (raw != null) WasapiCapture.releaseRaw(raw);
          reply.send({
            'reqId': reqId,
            'rc': Status.eState,
            'msg': 'worker-exception: $e',
            'tookMs': 0,
          });
        }
      } else if (op == 'vaioSyncFormats') {
        final rate = (m['rate'] as num).toInt();
        final channels = (m['channels'] as num).toInt();
        final syncRc = AuraVaioBridge.syncFormatsDirect(rate, channels);
        reply.send({'reqId': reqId, 'rc': Status.ok, 'syncRc': syncRc});
      } else {
        reply.send({
          'reqId': reqId,
          'rc': Status.eState,
          'msg': 'unknown op',
          'tookMs': 0,
        });
      }
    } catch (e) {
      reply.send({
        'reqId': reqId,
        'rc': Status.eState,
        'msg': 'worker-exception: $e',
        'tookMs': 0,
      });
    }
  });
}
