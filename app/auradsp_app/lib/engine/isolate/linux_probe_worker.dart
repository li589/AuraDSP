// linux_probe_worker.dart — Phase 2a：Linux 周期状态探针离线程。
//
// 音频 isolate 的 linuxstatus 命令不再同步调用 PulseContextService.probeAll()/
// asoundLoopbackLoaded()；改由本常驻 worker 串行执行 PA 会话探测，回传可序列化
// 快照。worker 懒启动，异常/退出时在途请求以结构化错误完成，下次请求可重启。
import 'dart:async';
import 'dart:isolate';

import '../audio_out/pulse_context.dart';
import '../debug_log.dart';

class LinuxProbeWorker {
  LinuxProbeWorker({
    this.startTimeout = const Duration(seconds: 5),
    this.probeTimeout = const Duration(seconds: 10),
  });

  final Duration startTimeout;
  final Duration probeTimeout;

  /// 测试 seam：绕过真实 PA 探测，直接返回快照/错误。
  Future<Map<String, dynamic>> Function()? debugProbe;

  /// 测试 seam：绕过真实 worker，直接返回任意 op 的回执。
  Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
      debugRequest;

  /// 测试 seam：为 true 时不向 worker 发送请求，用于验证超时放弃/重启。
  bool debugDropRequestsForTest = false;

  /// 测试 seam：替代真实 isolate 启动；参数为父侧回执端口，返回 worker 侧接收端口。
  Future<SendPort> Function(SendPort replyPort)? debugStart;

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

  Future<Map<String, dynamic>> probe() async {
    if (_closed) {
      return {'ok': false, 'error': 'worker closed'};
    }
    final override = debugProbe;
    if (override != null) return override();
    return _request({'op': 'probe'});
  }

  Future<Map<String, dynamic>> ensureVirtualSink(int channels) =>
      _request({'op': 'ensureVirtualSink', 'channels': channels});

  Future<Map<String, dynamic>> unloadVirtualSink() =>
      _request({'op': 'unloadVirtualSink'});

  Future<Map<String, dynamic>> defaultSinkName() =>
      _request({'op': 'defaultSinkName'});

  Future<Map<String, dynamic>> findLoopbackSource() =>
      _request({'op': 'findLoopbackSource'});

  Future<Map<String, dynamic>> asoundLoopbackLoaded() =>
      _request({'op': 'asoundLoopbackLoaded'});

  Future<Map<String, dynamic>> _request(Map<String, dynamic> payload) async {
    if (_closed) {
      return {'ok': false, 'error': 'worker closed'};
    }
    final override = debugRequest;
    if (override != null) return override(payload);
    try {
      await _ensureStarted();
    } catch (e) {
      if (_closed) return {'ok': false, 'error': 'worker closed'};
      return {'ok': false, 'error': 'linux probe worker start failed: $e'};
    }
    if (_closed) {
      return {'ok': false, 'error': 'worker closed'};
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
      return {'ok': false, 'error': '$e'};
    }
    try {
      return await completer.future.timeout(probeTimeout);
    } on TimeoutException {
      _pending.remove(reqId);
      _abandonWorker();
      return {'ok': false, 'error': 'probe timeout'};
    } catch (e) {
      _pending.remove(reqId);
      return {'ok': false, 'error': '$e'};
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

  void _abandonWorker() {
    _failAll(StateError('linux probe worker abandoned'));
  }

  Future<void> _start() async {
    final debug = debugStart;
    if (debug != null) {
      final fromWorker = ReceivePort();
      _fromWorker = fromWorker;
      fromWorker.listen((msg) {
        if (msg is Map && msg['reqId'] is int) {
          final completer = _pending.remove(msg['reqId'] as int);
          if (completer != null && !completer.isCompleted) {
            completer.complete(Map<String, dynamic>.from(msg));
          }
        }
      });
      try {
        final toWorker = await debug(fromWorker.sendPort);
        if (_closed) {
          fromWorker.close();
          throw StateError('linux probe worker closed during start');
        }
        _toWorker = toWorker;
        _ready = true;
      } catch (e) {
        _failAll(e);
        rethrow;
      }
      return;
    }
    final fromWorker = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    _fromWorker = fromWorker;
    _errorPort = errorPort;
    _exitPort = exitPort;
    final ready = Completer<void>();
    _readyCompleter = ready;
    final readyFuture = ready.future.timeout(startTimeout);
    readyFuture.ignore();

    fromWorker.listen((msg) {
      if (msg is Map && msg['ready'] != null) {
        if (msg['ready'] == true) {
          _toWorker = msg['port'] as SendPort;
          _ready = true;
          _readyCompleter = null;
          if (!ready.isCompleted) ready.complete();
        } else if (!ready.isCompleted) {
          ready.completeError(
            StateError('linux probe worker init failed: ${msg['error']}'),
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
      _failAll(StateError('linux probe worker error: $msg'));
    });
    exitPort.listen((_) {
      if (!_closed) _failAll(StateError('linux probe worker exited'));
    });

    try {
      final isolate = await Isolate.spawn(
        _linuxProbeWorkerMain,
        fromWorker.sendPort,
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
        errorsAreFatal: true,
      );
      if (_closed) {
        isolate.kill(priority: Isolate.immediate);
        throw StateError('linux probe worker closed during start');
      }
      _isolate = isolate;
      await readyFuture;
    } catch (e) {
      _failAll(e);
      rethrow;
    }
  }

  void _failAll(Object error) {
    final ready = _readyCompleter;
    _readyCompleter = null;
    if (ready != null && !ready.isCompleted) ready.completeError(error);
    final pending = Map<int, Completer<Map<String, dynamic>>>.of(_pending);
    _pending.clear();
    for (final completer in pending.values) {
      if (!completer.isCompleted) {
        completer.complete({'ok': false, 'error': '$error'});
      }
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

  /// 测试注入：模拟 worker 异常退出，验证在途请求失败与下次请求重启。
  void debugKillForTest() {
    _isolate?.kill(priority: Isolate.immediate);
  }

  Future<void> close() async {
    _closed = true;
    final ready = _readyCompleter;
    _readyCompleter = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(StateError('linux probe worker closed'));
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
        completer.complete({'ok': false, 'error': 'worker closed'});
      }
    }
  }
}

void _linuxProbeWorkerMain(SendPort reply) {
  debugLogUseRole('linuxprobe');
  final service = PulseContextService();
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
    final op = m['op'] as String? ?? 'probe';
    try {
      if (op == 'ensureVirtualSink') {
        final channels = (m['channels'] as num?)?.toInt() ?? 2;
        final ensured = service.ensureVirtualSink(channels: channels);
        reply.send({
          'reqId': reqId,
          'ok': true,
          'ensured': ensured,
          'channels': service.virtualSinkChannels,
        });
      } else if (op == 'unloadVirtualSink') {
        service.unloadVirtualSink();
        reply.send({
          'reqId': reqId,
          'ok': true,
          'channels': service.virtualSinkChannels,
        });
      } else if (op == 'defaultSinkName') {
        reply.send({
          'reqId': reqId,
          'ok': true,
          'name': service.defaultSinkName(),
        });
      } else if (op == 'findLoopbackSource') {
        reply.send({
          'reqId': reqId,
          'ok': true,
          'source': service.findLoopbackSource(),
        });
      } else if (op == 'asoundLoopbackLoaded') {
        reply.send({
          'reqId': reqId,
          'ok': true,
          'loaded': service.asoundLoopbackLoaded(),
        });
      } else {
        final driverLoaded = service.asoundLoopbackLoaded();
        final probe = service.probeAll();
        reply.send({
          'reqId': reqId,
          'ok': true,
          'snapshot': {
            'sinks': probe.sinks,
            'sources': probe.sources,
            'defaultSink': probe.defaultSink,
            'defaultSinkChannels': probe.defaultSinkChannels,
            'sinkChannels': probe.sinkChannels,
            'sinkDescriptions': probe.sinkDescriptions,
            'driverLoaded': driverLoaded,
          },
        });
      }
    } catch (e) {
      reply.send({'reqId': reqId, 'ok': false, 'error': '$e'});
    }
  });
}
