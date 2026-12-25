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
  });

  final Duration startTimeout;
  final Duration requestTimeout;

  Isolate? _isolate;
  SendPort? _toWorker;
  ReceivePort? _fromWorker;
  ReceivePort? _errorPort;
  ReceivePort? _exitPort;
  Completer<void>? _readyCompleter;
  Future<void>? _starting;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  int _nextReqId = 1;
  bool _ready = false;
  bool _closed = false;

  /// worker 就绪（含超时/异常后的重启）回调。
  void Function()? onStarted;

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
      _toWorker!.send({...payload, 'reqId': reqId});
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
    final fromWorker = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    _fromWorker = fromWorker;
    _errorPort = errorPort;
    _exitPort = exitPort;
    final ready = Completer<void>();
    _readyCompleter = ready;

    fromWorker.listen((msg) {
      if (msg is Map && msg['ready'] != null) {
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
        }
      }
    });
    errorPort.listen((msg) {
      _failAll(StateError('wasapi com worker error: $msg'));
    });
    exitPort.listen((_) {
      if (!_closed) _failAll(StateError('wasapi com worker exited'));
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
      await ready.future.timeout(startTimeout);
    } catch (e) {
      _failAll(e);
      rethrow;
    }
  }

  void _abandonWorker() {
    _failAll(StateError('wasapi com worker abandoned'));
  }

  void _failAll(Object error) {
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
    _fromWorker?.close();
    _fromWorker = null;
    _errorPort?.close();
    _errorPort = null;
    _exitPort?.close();
    _exitPort = null;
  }

  /// 测试注入：模拟 worker 异常退出，验证下次请求重启。
  void debugKillForTest() {
    _isolate?.kill(priority: Isolate.immediate);
  }

  Future<void> close() async {
    _closed = true;
    final ready = _readyCompleter;
    _readyCompleter = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(StateError('wasapi com worker closed'));
    }
    final toWorker = _toWorker;
    if (toWorker != null) {
      try {
        toWorker.send({'op': 'close'});
      } catch (e) {
        // swallow: worker 已退出，下面 kill/close 兜底
      }
    }
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _toWorker = null;
    _ready = false;
    _fromWorker?.close();
    _fromWorker = null;
    _errorPort?.close();
    _errorPort = null;
    _exitPort?.close();
    _exitPort = null;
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
        final out = WasapiOut()..endpointId = endpointId;
        out.init(requestedSampleRate: requestedSampleRate);
        reply.send({
          'reqId': reqId,
          'rc': Status.ok,
          'raw': out.detachRaw(),
        });
      } else if (op == 'wasapiCreateCapture') {
        final endpointId = (m['endpointId'] as String?) ?? '';
        final loopback = m['loopback'] == true;
        final requestedSampleRate =
            (m['requestedSampleRate'] as num?)?.toInt();
        final cap = WasapiCapture();
        cap.init(
          endpointId: endpointId,
          loopback: loopback,
          requestedSampleRate: requestedSampleRate,
        );
        reply.send({
          'reqId': reqId,
          'rc': Status.ok,
          'raw': cap.detachRaw(),
        });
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
