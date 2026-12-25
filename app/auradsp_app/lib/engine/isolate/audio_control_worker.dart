// audio_control_worker.dart — S3-A1：常驻控制面 worker。
//
// 音频 isolate 只负责泵/设备/桥生命周期；引擎控制 FFI 与桥 setParam/setParamStr
// 在本 worker 串行执行。worker 懒启动，按 reqId 回执；异常/退出时在途请求以结构化
// 错误完成，下一次请求可重启 worker（不静默回退到音频 isolate 同步执行）。
import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../auradsp_ffi.dart';
import '../audio_vbridge.dart';
import '../bridge_manager.dart';
import '../debug_log.dart';
import 'audio_control_ops.dart';
import 'bridge_worker_common.dart';
import 'hrtf_payload.dart';

class AudioControlWorker {
  AudioControlWorker({
    required this.enginePath,
    required this.handleAddress,
    this.bridgePaths = const {},
    this.startTimeout = const Duration(seconds: 10),
  });

  final String enginePath;
  final int handleAddress;

  /// 可选：按桥 id 指定 DLL 路径（测试/诊断用；生产留空走 BridgeManager 默认候选）。
  final Map<String, String> bridgePaths;

  /// worker 启动握手超时（测试可缩短）。
  final Duration startTimeout;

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

  Future<Map<String, dynamic>> request(Map<String, dynamic> payload) =>
      _request(payload);

  Future<Map<String, dynamic>> setParam({
    required String id,
    required bool isFloat,
    required double value,
    String? bridgeId,
    int bridgeEpoch = 0,
  }) =>
      _request({
        'op': 'setParam',
        'id': id,
        'isFloat': isFloat,
        'value': value,
        'bridgeId': bridgeId,
        'bridgeEpoch': bridgeEpoch,
      });

  Future<Map<String, dynamic>> setParamStr({
    required String id,
    required String text,
    String? bridgeId,
    int bridgeEpoch = 0,
  }) =>
      _request({
        'op': 'setParamStr',
        'id': id,
        'text': text,
        'bridgeId': bridgeId,
        'bridgeEpoch': bridgeEpoch,
      });

  Future<Map<String, dynamic>> bridgeSetParam({
    required String bridgeId,
    required String id,
    required bool isFloat,
    required double value,
  }) =>
      _request({
        'op': 'bridgeSetParam',
        'bridgeId': bridgeId,
        'id': id,
        'isFloat': isFloat,
        'value': value,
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

  Future<Map<String, dynamic>> setBypass({
    required bool on,
    String? bridgeId,
  }) =>
      _request({
        'op': 'setBypass',
        'on': on,
        'bridgeId': bridgeId,
      });

  Future<Map<String, dynamic>> latencyRefresh() =>
      _request({'op': 'latencyRefresh'});

  Future<Map<String, dynamic>> _request(Map<String, dynamic> payload) async {
    if (_closed) {
      return {'rc': Status.eState, 'msg': 'worker closed', 'tookMs': 0};
    }
    await _ensureStarted();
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
      _failAll(e);
      rethrow;
    }
    return completer.future;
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
        } else {
          if (!ready.isCompleted) {
            ready.completeError(
              StateError('control worker init failed: ${msg['error']}'),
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
      _failAll(StateError('control worker error: $msg'));
    });
    exitPort.listen((_) {
      if (!_closed) _failAll(StateError('control worker exited'));
    });

    try {
      final isolate = await Isolate.spawn(
        _audioControlWorkerMain,
        [fromWorker.sendPort, enginePath, handleAddress, bridgePaths],
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
        errorsAreFatal: true,
      );
      if (_closed) {
        isolate.kill(priority: Isolate.immediate);
        throw StateError('control worker closed during start');
      }
      _isolate = isolate;
      await ready.future.timeout(startTimeout);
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

  /// 测试注入：模拟 worker 异常退出，验证在途请求失败与下次请求重启。
  void debugKillForTest() {
    _isolate?.kill(priority: Isolate.immediate);
  }

  Future<void> close() async {
    _closed = true;
    final ready = _readyCompleter;
    _readyCompleter = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(StateError('control worker closed'));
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

void _audioControlWorkerMain(List<Object?> args) {
  debugLogUseRole('ctrl');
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
  final bridgeManager = BridgeManager(descs: bridgeDescs(bridgePaths));
  final bridges = <String, AudioBridgeCommon>{};
  AudioBridgeCommon loadBridge(String id) => bridges.putIfAbsent(
        id,
        () => bridgeManager.load<AudioBridgeCommon>(id),
      );
  int? lastState;
  double? lastLatency;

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
      if (op == 'setParam') {
        final id = m['id'] as String;
        final isFloat = m['isFloat'] as bool;
        final value = (m['value'] as num).toDouble();
        final bridgeId = m['bridgeId'] as String?;
        final t0 = DateTime.now();
        final rc = AuraDspLib.setValue(
          lib,
          handle,
          id,
          isFloat: isFloat,
          value: value,
        );
        String? err;
        if (rc != Status.ok) {
          final e = lib.lastError(handle);
          err = e == nullptr ? null : e.toDartString();
        }
        int? brc;
        String? bridgeError;
        if (rc == Status.ok && bridgeId != null && bridgeId.isNotEmpty) {
          try {
            final bridge = loadBridge(bridgeId);
            brc = bridge.setParam(id, isFloat: isFloat, value: value);
          } catch (e) {
            bridgeError = '$e';
          }
        }
        final tookMs = DateTime.now().difference(t0).inMilliseconds;
        var stateChanged = false;
        int? st;
        double? lat;
        Map<String, double>? comp;
        if (rc == Status.ok) {
          st = lib.getState(handle);
          lat = lib.getLatencyMs(handle);
          if (st != lastState || lat != lastLatency) {
            lastState = st;
            lastLatency = lat;
            stateChanged = true;
            comp = readEngineComponentLatencies(lib, handle);
          }
        }
        reply.send({
          'reqId': reqId,
          'rc': rc,
          'msg': err,
          'tookMs': tookMs,
          'bridgeId': bridgeId,
          'brc': brc,
          'bridgeError': bridgeError,
          'stateChanged': stateChanged,
          if (stateChanged) 'state': st,
          if (stateChanged) 'latencyMs': lat,
          if (stateChanged) 'componentLatencyMs': comp,
        });
      } else if (op == 'setParamStr') {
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
        if (bridgeId != null && bridgeId.isNotEmpty) {
          try {
            final bridge = loadBridge(bridgeId);
            brc = bridge.setParamStr(id, text);
          } catch (e) {
            bridgeError = '$e';
          }
        }
        final tookMs = DateTime.now().difference(t0).inMilliseconds;
        int? arbmagNodes;
        int? arbmagReady;
        if (rc == Status.ok && id == 'arbmag.string') {
          if (bridgeId != null && bridgeId.isNotEmpty) {
            try {
              final bridge = loadBridge(bridgeId);
              arbmagNodes = bridge.getIntParam('arbmag.nodeCount');
              arbmagReady = bridge.getIntParam('arbmag.ready');
            } catch (e) {
              // swallow: 桥回读失败回落本地引擎
            }
          }
          arbmagNodes ??= AuraDspLib.getInt(lib, handle, 'arbmag.nodeCount');
          arbmagReady ??= AuraDspLib.getInt(lib, handle, 'arbmag.ready');
        }
        reply.send({
          'reqId': reqId,
          'rc': rc,
          'msg': err,
          'tookMs': tookMs,
          'bridgeId': bridgeId,
          'brc': brc,
          'bridgeError': bridgeError,
          'arbmagNodes': arbmagNodes,
          'arbmagReady': arbmagReady,
        });
      } else if (op == 'getParams') {
        final params = readEngineParams(lib, handle, rid: m['rid']);
        reply.send({'reqId': reqId, 'rc': Status.ok, 'params': params});
      } else if (op == 'hrtfUpload') {
        final dirs = m['dirs'] as Float32List;
        final left = m['left'] as Float32List;
        final right = m['right'] as Float32List;
        final count = (m['count'] as num).toInt();
        final taps = (m['taps'] as num).toInt();
        final rate = (m['rate'] as num).toInt();
        final shapeError = hrtfPayloadShapeError(
          dirs: dirs,
          left: left,
          right: right,
          count: count,
          taps: taps,
        );
        if (shapeError != null) {
          reply.send({
            'reqId': reqId,
            'rc': Status.eParam,
            'error': 'hrtf_shape',
            'detail': shapeError,
          });
        } else {
          final dirsPtr = malloc<Float>(dirs.length);
          final leftPtr = malloc<Float>(left.length);
          final rightPtr = malloc<Float>(right.length);
          try {
            dirsPtr.asTypedList(dirs.length).setAll(0, dirs);
            leftPtr.asTypedList(left.length).setAll(0, left);
            rightPtr.asTypedList(right.length).setAll(0, right);
            final rc = lib.hrtfLoad(
              handle,
              dirsPtr,
              leftPtr,
              rightPtr,
              count,
              taps,
              rate,
            );
            final err =
                rc == 0 ? '' : lib.lastError(handle).toDartString();
            reply.send({
              'reqId': reqId,
              'rc': rc,
              'count': count,
              'taps': taps,
              'error': err,
            });
          } finally {
            malloc.free(dirsPtr);
            malloc.free(leftPtr);
            malloc.free(rightPtr);
          }
        }
      } else if (op == 'hrtfClear') {
        final rc = lib.hrtfClear(handle);
        final err = rc == 0 ? '' : lib.lastError(handle).toDartString();
        reply.send({
          'reqId': reqId,
          'rc': rc,
          'count': 0,
          'taps': 0,
          'error': err,
        });
      } else if (op == 'streamBoundary') {
        lib.streamBoundary?.call(handle);
        reply.send({'reqId': reqId, 'rc': Status.ok});
      } else if (op == 'enginevalues') {
        final resp = <String, dynamic>{'evt': 'enginevalues'};
        final mode = AuraDspLib.getInt(lib, handle, 'channels.mode');
        final fill = AuraDspLib.getInt(lib, handle, 'channels.upmix_fill');
        resp['local'] = {
          'mode': mode == -999999 ? -1 : mode,
          'fill': fill == -999999 ? -1 : fill,
          'rate': (m['rate'] as num?)?.toInt() ?? 0,
        };
        final bridgeId = m['bridgeId'] as String?;
        if (bridgeId != null && bridgeId.isNotEmpty) {
          try {
            final bridge = loadBridge(bridgeId);
            final bst = bridge.status();
            if (bst != null && bst['running'] == true) {
              resp['bridge'] = {
                'mode': bridge.getIntParam('channels.mode') ?? -1,
                'fill': bridge.getIntParam('channels.upmix_fill') ?? -1,
                'rate': (bst['sr'] as num?)?.toInt() ?? 0,
                'ch': (bst['outCh'] as num?)?.toInt() ?? 0,
              };
            }
          } catch (e) {
            // swallow: 桥状态读取失败按未运行处理
          }
        }
        reply.send({'reqId': reqId, 'rc': Status.ok, 'values': resp});
      } else if (op == 'vmSetBusMask') {
        try {
          final vm = loadBridge('vm') as AuraVmBridge;
          final brc = vm.setBusMask((m['mask'] as num).toInt() & 0xFF);
          reply.send({'reqId': reqId, 'rc': Status.ok, 'brc': brc});
        } catch (e) {
          reply.send({'reqId': reqId, 'rc': Status.eState, 'msg': '$e'});
        }
      } else if (op == 'vmPluginGroupEnable') {
        try {
          final vm = loadBridge('vm') as AuraVmBridge;
          final brc = vm.pluginGroupEnable((m['mask'] as num).toInt() & 0xFF);
          reply.send({'reqId': reqId, 'rc': Status.ok, 'brc': brc});
        } catch (e) {
          reply.send({'reqId': reqId, 'rc': Status.eState, 'msg': '$e'});
        }
      } else if (op == 'vmPluginAutoProtect') {
        try {
          final vm = loadBridge('vm') as AuraVmBridge;
          final brc = vm.pluginAutoProtect((m['on'] as bool) ? 1 : 0);
          reply.send({'reqId': reqId, 'rc': Status.ok, 'brc': brc});
        } catch (e) {
          reply.send({'reqId': reqId, 'rc': Status.eState, 'msg': '$e'});
        }
      } else if (op == 'pluginGetAll') {
        final json = AuraDspLib.pluginGetAllJson(lib, handle);
        reply.send({'reqId': reqId, 'rc': Status.ok, 'json': json});
      } else if (op == 'pluginSetPdc') {
        final pdc = m['pdc'] as bool;
        final rc = AuraDspLib.pluginSetPdcWrap(lib, handle, pdc);
        reply.send({'reqId': reqId, 'rc': rc});
      } else if (op == 'pluginSlotSetBypass') {
        final slot = (m['slot'] as num?)?.toInt() ?? 0;
        final bypass = m['bypass'] as bool;
        final rc = AuraDspLib.pluginSlotSetBypassWrap(
          lib,
          handle,
          slot,
          bypass,
        );
        final status = AuraDspLib.pluginSlotGetStatusJson(lib, handle, slot);
        reply.send({'reqId': reqId, 'rc': rc, 'status': status});
      } else if (op == 'pluginSlotGetStatus') {
        final slot = (m['slot'] as num?)?.toInt() ?? 0;
        final status = AuraDspLib.pluginSlotGetStatusJson(lib, handle, slot);
        final stage = AuraDspLib.pluginSlotGetInsertStageWrap(
          lib,
          handle,
          slot,
        );
        final editorOpen = AuraDspLib.pluginSlotIsEditorOpenWrap(
          lib,
          handle,
          slot,
        );
        reply.send({
          'reqId': reqId,
          'rc': Status.ok,
          'status': status,
          'stage': stage,
          'editorOpen': editorOpen,
        });
      } else if (op == 'pluginSlotSetInsertStage') {
        final slot = (m['slot'] as num?)?.toInt() ?? 0;
        final stage = (m['stage'] as num).toInt();
        final rc = AuraDspLib.pluginSlotSetInsertStageWrap(
          lib,
          handle,
          slot,
          stage,
        );
        reply.send({'reqId': reqId, 'rc': rc});
      } else if (op == 'pluginSlotSetChannels') {
        final slot = (m['slot'] as num?)?.toInt() ?? 0;
        final mask = (m['mask'] as num).toInt();
        final rc = AuraDspLib.pluginSlotSetChannelsWrap(
          lib,
          handle,
          slot,
          mask,
        );
        reply.send({'reqId': reqId, 'rc': rc});
      } else if (op == 'bridgeSetParam') {
        final bridgeId = m['bridgeId'] as String;
        final id = m['id'] as String;
        final isFloat = m['isFloat'] as bool;
        final value = (m['value'] as num).toDouble();
        try {
          final bridge = loadBridge(bridgeId);
          final brc = bridge.setParam(id, isFloat: isFloat, value: value);
          reply.send({'reqId': reqId, 'bridgeId': bridgeId, 'brc': brc});
        } catch (e) {
          reply.send({
            'reqId': reqId,
            'bridgeId': bridgeId,
            'bridgeError': '$e',
          });
        }
      } else if (op == 'bridgeSetParamStr') {
        final bridgeId = m['bridgeId'] as String;
        final id = m['id'] as String;
        final text = m['text'] as String;
        try {
          final bridge = loadBridge(bridgeId);
          final brc = bridge.setParamStr(id, text);
          reply.send({'reqId': reqId, 'bridgeId': bridgeId, 'brc': brc});
        } catch (e) {
          reply.send({
            'reqId': reqId,
            'bridgeId': bridgeId,
            'bridgeError': '$e',
          });
        }
      } else if (op == 'setBypass') {
        final bridgeId = m['bridgeId'] as String?;
        final on = m['on'] as bool;
        int? brc;
        String? bridgeError;
        if (bridgeId != null && bridgeId.isNotEmpty) {
          try {
            final bridge = loadBridge(bridgeId);
            brc = bridge.setBypass(on);
          } catch (e) {
            bridgeError = '$e';
          }
        }
        reply.send({
          'reqId': reqId,
          'rc': Status.ok,
          'bridgeId': bridgeId,
          'brc': brc,
          'bridgeError': bridgeError,
        });
      } else if (op == 'latencyRefresh') {
        reply.send({
          'reqId': reqId,
          'rc': Status.ok,
          'componentLatencyMs': readEngineComponentLatencies(lib, handle),
        });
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
