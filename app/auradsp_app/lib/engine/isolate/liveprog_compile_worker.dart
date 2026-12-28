// liveprog_compile_worker.dart — APP1-20 修法二：常驻 EEL 编译 worker。
//
// 音频 isolate 只负责入队/回执转发；worker isolate 内加载引擎库与当前桥 DLL，
// 按顺序执行本地 setString + 桥 setParamStr。worker 串行处理请求，首次编译时
// 懒启动；关闭由音频 isolate 在 handleLifetime 排空后 kill。
//
// RV27-A-01：请求带超时（沿用 WASAPI COM worker 口径）。EEL 编译或桥
// setParamStr native 挂死超时后放弃当前 isolate：在途请求以错误完成、
// 本请求回结构化超时回执，下一次请求重启 worker。kill 不能中断正在
// 执行的 native 调用，旧线程可能晚到应用旧脚本——既定取舍；代际守卫
// 保证旧 worker 迟到回执不串入新 worker。
import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../auradsp_ffi.dart';
import '../audio_abridge.dart';
import '../audio_vaio_bridge.dart';
import '../audio_vbridge.dart';
import '../bridge_manager.dart';
import 'liveprog_compile_queue.dart';

class LiveprogCompileWorker {
  LiveprogCompileWorker({
    required this.enginePath,
    required this.handleAddress,
    this.bridgePaths = const {},
    this.requestTimeout = const Duration(seconds: 10),
  });

  final String enginePath;
  final int handleAddress;

  /// 可选：按桥 id 指定 DLL 路径（测试/诊断用；生产留空走 BridgeManager 默认候选）。
  final Map<String, String> bridgePaths;

  /// RV27-A-01：单请求超时。超时即放弃 worker 并在下次请求重启，
  /// 防编译/桥 native 挂死堵死串行编译队列。
  final Duration requestTimeout;

  /// 测试 seam：为 true 时模拟发送失败，验证状态重置与下次重启。
  bool debugFailSendForTest = false;

  /// 测试 seam：为 true 时不向 worker 发送请求，用于验证超时放弃/重启。
  bool debugDropRequestsForTest = false;

  /// 测试 seam：替代真实 isolate 启动；参数为父侧回执端口，返回
  /// worker 侧接收端口（同 LinuxProbeWorker.debugStart 口径）。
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
  int _generation = 0;
  bool _ready = false;
  bool _closed = false;

  Future<Map<String, dynamic>> compile(LiveprogCompileRequest request) =>
      _request({
        'op': 'compile',
        'id': request.id,
        'text': request.text,
        'bridgeId': request.bridgeId,
      });

  Future<Map<String, dynamic>> bridgeSetParamStr({
    required String bridgeId,
    required String id,
    required String text,
  }) =>
      _request({
        'op': 'bridgeSetParamStr',
        'bridgeId': bridgeId,
        'id': id,
        'text': text,
      });

  Future<Map<String, dynamic>> _request(Map<String, dynamic> payload) async {
    if (_closed) {
      return {'rc': Status.eState, 'msg': 'worker closed', 'tookMs': 0};
    }
    try {
      await _ensureStarted();
    } catch (e) {
      if (_closed) {
        return {'rc': Status.eState, 'msg': 'worker closed', 'tookMs': 0};
      }
      return {
        'rc': Status.eState,
        'msg': 'liveprog worker start failed: $e',
        'tookMs': 0,
      };
    }
    if (_closed) {
      return {'rc': Status.eState, 'msg': 'worker closed', 'tookMs': 0};
    }
    final gen = _generation;
    final reqId = _nextReqId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[reqId] = completer;
    try {
      if (debugFailSendForTest) {
        throw StateError('debug send failure');
      }
      if (!debugDropRequestsForTest) {
      _toWorker!.send({...payload, 'reqId': reqId});
    }
    } catch (e) {
      _pending.remove(reqId);
      _failAll(e, gen: gen);
      return {
        'rc': Status.eState,
        'msg': 'liveprog worker send failed: $e',
        'tookMs': 0,
      };
    }
    try {
    return await completer.future.timeout(requestTimeout);
    } on TimeoutException {
      _pending.remove(reqId);
      // RV27-A-01：放弃挂死的 worker（在途请求以错误完成），
      // 下一次请求重启。
      _failAll(StateError('liveprog worker abandoned after timeout'), gen: gen);
      return {
        'rc': Status.eState,
        'msg':
            'liveprog worker timeout after '
            '${requestTimeout.inMilliseconds}ms (op=${payload['op']})',
        'tookMs': 0,
        // 结构化标记（2026-12-27）：状态层据此给出「编译超时」文案，
        // 不必解析 msg。
        'timedOut': true,
      };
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
    _fromWorker = fromWorker;
    _errorPort = errorPort;
    _exitPort = exitPort;
    final ready = Completer<void>();
    _readyCompleter = ready;
    final readyFuture = ready.future.timeout(const Duration(seconds: 10));
    readyFuture.ignore();

    fromWorker.listen((msg) {
      // RV27-A-01 代际守卫：被放弃的旧 worker 迟到回执不得串入新 worker。
      if (gen != _generation) return;
      if (msg is Map && msg['ready'] != null) {
        if (msg['ready'] == true) {
          _toWorker = msg['port'] as SendPort;
          _ready = true;
          _readyCompleter = null;
          if (!ready.isCompleted) ready.complete();
        } else {
          if (!ready.isCompleted) {
            ready.completeError(
              StateError('liveprog worker init failed: ${msg['error']}'),
            );
          }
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
      if (gen == _generation) {
      _failAll(StateError('liveprog worker error: $msg'), gen: gen);
      }
    });
    exitPort.listen((_) {
      if (!_closed && gen == _generation) { _failAll(StateError('liveprog worker exited'), gen: gen);
      }
    });

    try {
      final debug = debugStart;
      if (debug != null) {
        final toWorker = await debug(fromWorker.sendPort);
        if (_closed) {
          throw StateError('liveprog worker closed during start');
        }
        _toWorker = toWorker;
        _ready = true;
        _readyCompleter = null;
        if (!ready.isCompleted) ready.complete();
        return;
      }
      final isolate = await Isolate.spawn(
        _liveprogCompileWorkerMain,
        [fromWorker.sendPort, enginePath, handleAddress, bridgePaths],
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
        errorsAreFatal: true,
      );
      if (_closed) {
        isolate.kill(priority: Isolate.immediate);
        throw StateError('liveprog worker closed during start');
      }
      _isolate = isolate;
      await readyFuture;
    } catch (e) {
      _failAll(e, gen: gen);
      rethrow;
    }
  }

  /// 放弃/失败收尾。[gen] 非当前代际时忽略，防旧 worker 迟到
  /// 失败误杀已重启的新 worker。

  void _failAll(Object error, {int? gen}) {
    if (gen != null && gen != _generation) return;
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

  Future<void> close() async {
    _closed = true;
    final ready = _readyCompleter;
    _readyCompleter = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(StateError('liveprog worker closed'));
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

AudioBridgeCommon _openBridgeAtPath(String id, String path) {
  switch (id) {
    case 'vm':
      return AuraVmBridge.openPath(path);
    case 'asio':
      return AuraAsioBridge.openPath(path);
    case 'vaio':
      return AuraVaioBridge.openPath(path);
    default:
      throw StateError('unknown bridge: $id');
  }
}

List<BridgeDesc> _bridgeDescs(Map<String, String> bridgePaths) {
  if (bridgePaths.isEmpty) return builtinBridgeDescs();
  return [
    for (final d in builtinBridgeDescs())
      if (bridgePaths.containsKey(d.id))
        BridgeDesc(
          id: d.id,
          displayName: d.displayName,
          dllName: d.dllName,
          envVar: d.envVar,
          prefix: d.prefix,
          load: () => _openBridgeAtPath(d.id, bridgePaths[d.id]!),
        )
      else
        d,
  ];
}

void _liveprogCompileWorkerMain(List<Object?> args) {
  final reply = args[0] as SendPort;
  final enginePath = args[1] as String;
  final handleAddress = args[2] as int;
  final bridgePaths = (args.length > 3 && args[3] is Map)
      ? Map<String, String>.from(args[3] as Map)
      : const <String, String>{};
  final port = ReceivePort();
  AuraDspLib lib;
  try {
    lib = enginePath.isEmpty ? AuraDspLib.load() : AuraDspLib.load(enginePath);
  } catch (e) {
    reply.send({'ready': false, 'error': '$e'});
    port.close();
    return;
  }
  final handle = Pointer<Void>.fromAddress(handleAddress);
  final bridgeManager = BridgeManager(descs: _bridgeDescs(bridgePaths));
  final bridges = <String, AudioBridgeCommon>{};
  AudioBridgeCommon loadBridge(String id) => bridges.putIfAbsent(
        id,
        () => bridgeManager.load<AudioBridgeCommon>(id)
      );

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
      if (m['op'] == 'compile') {
        final id = m['id'] as String;
        final text = m['text'] as String;
        final bridgeId = m['bridgeId'] as String?;
        final t0 = DateTime.now();
        final rc = AuraDspLib.setString(lib, handle, id, text);
        String? err;
        if (rc != Status.ok) {
          final e = lib.lastError(handle);
          err = e == nullptr ? null : e.toDartString();
        }
        int? brc;
        String? bridgeError;
        int? bridgeStatus;
        if (bridgeId != null && bridgeId.isNotEmpty) {
          try {
            final bridge = loadBridge(bridgeId);
            brc = bridge.setParamStr(id, text);
            // M8（owner 裁定 A）：桥模式独立应用；桥成功即回读桥状态，
            // 不因本地编译失败丢掉桥侧 liveprog.status。
            if (id == 'liveprog.code' &&
                bridgeSetParamStrOk(bridgeId, brc)) {
              bridgeStatus = bridge.getIntParam('liveprog.status');
            }
          } catch (e) {
            bridgeError = '$e';
          }
        }
        int? localStatus;
        if (rc == Status.ok && id == 'liveprog.code') {
          localStatus = AuraDspLib.getInt(lib, handle, 'liveprog.status');
        }
        final tookMs = DateTime.now().difference(t0).inMilliseconds;
        reply.send({
          'reqId': reqId,
          'rc': rc,
          'msg': err,
          'tookMs': tookMs,
          'bridgeId': bridgeId,
          'brc': brc,
          'bridgeError': bridgeError,
          'localStatus': localStatus,
          'bridgeStatus': bridgeStatus,
        });
      } else if (m['op'] == 'bridgeSetParamStr') {
        final bridgeId = m['bridgeId'] as String;
        final id = m['id'] as String;
        final text = m['text'] as String;
        try {
          final bridge = loadBridge(bridgeId);
          final brc = bridge.setParamStr(id, text);
          reply.send({
            'reqId': reqId,
            'bridgeId': bridgeId,
            'brc': brc
          });
        } catch (e) {
          reply.send({
            'reqId': reqId,
            'bridgeId': bridgeId,
            'bridgeError': '$e',
          });
        }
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
