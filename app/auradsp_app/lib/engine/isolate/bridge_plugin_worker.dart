// bridge_plugin_worker.dart — APP1-70：桥插件控制面常驻 worker。
//
// 桥插件 load/unload/showEditor/closeEditor/savePreset/loadPreset 与
// replayPluginMirror 的同步 FFI 全部在本 isolate 串行执行；音频 isolate 只发
// 请求/收结果，5 s 超时由调用方控制（不是原生取消）。worker 懒启动，按 reqId
// 回执；异常/退出时在途请求以结构化错误完成，下一次请求可重启。
import 'dart:async';
import 'dart:isolate';

import '../bridge_manager.dart';
import '../debug_log.dart';
import 'bridge_worker_common.dart';

class BridgePluginWorker {
  BridgePluginWorker({
    this.bridgePaths = const {},
    this.startTimeout = const Duration(seconds: 10),
  });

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

  Future<Map<String, dynamic>> load({
    required String bridgeId,
    required int slot,
    required String path,
    String id = '',
  }) =>
      _request({
        'op': 'load',
        'bridgeId': bridgeId,
        'slot': slot,
        'path': path,
        'id': id,
      });

  Future<Map<String, dynamic>> unload({
    required String bridgeId,
    required int slot,
  }) =>
      _request({'op': 'unload', 'bridgeId': bridgeId, 'slot': slot});

  Future<Map<String, dynamic>> setBypass({
    required String bridgeId,
    required int slot,
    required bool bypass,
  }) =>
      _request({
        'op': 'setBypass',
        'bridgeId': bridgeId,
        'slot': slot,
        'bypass': bypass,
      });

  Future<Map<String, dynamic>> getStatus({
    required String bridgeId,
    required int slot,
  }) =>
      _request({'op': 'getStatus', 'bridgeId': bridgeId, 'slot': slot});

  Future<Map<String, dynamic>> showEditor({
    required String bridgeId,
    required int slot,
    int group = -1,
    String title = '',
  }) =>
      _request({
        'op': 'showEditor',
        'bridgeId': bridgeId,
        'slot': slot,
        'group': group,
        'title': title,
      });

  Future<Map<String, dynamic>> closeEditor({
    required String bridgeId,
    required int slot,
    int group = -1,
  }) =>
      _request({
        'op': 'closeEditor',
        'bridgeId': bridgeId,
        'slot': slot,
        'group': group,
      });

  Future<Map<String, dynamic>> setInsertStage({
    required String bridgeId,
    required int slot,
    required int stage,
  }) =>
      _request({
        'op': 'setInsertStage',
        'bridgeId': bridgeId,
        'slot': slot,
        'stage': stage,
      });

  Future<Map<String, dynamic>> setChannels({
    required String bridgeId,
    required int slot,
    required int mask,
    int group = -1,
  }) =>
      _request({
        'op': 'setChannels',
        'bridgeId': bridgeId,
        'slot': slot,
        'mask': mask,
        'group': group,
      });

  Future<Map<String, dynamic>> savePreset({
    required String bridgeId,
    required int slot,
    required String path,
    int group = -1,
  }) =>
      _request({
        'op': 'savePreset',
        'bridgeId': bridgeId,
        'slot': slot,
        'path': path,
        'group': group,
      });

  Future<Map<String, dynamic>> loadPreset({
    required String bridgeId,
    required int slot,
    required String path,
    int group = -1,
  }) =>
      _request({
        'op': 'loadPreset',
        'bridgeId': bridgeId,
        'slot': slot,
        'path': path,
        'group': group,
      });

  Future<Map<String, dynamic>> replaySlot({
    required String bridgeId,
    required int slot,
    required String path,
    String id = '',
    required int channels,
    required int stage,
    required bool bypass,
  }) =>
      _request({
        'op': 'replaySlot',
        'bridgeId': bridgeId,
        'slot': slot,
        'path': path,
        'id': id,
        'channels': channels,
        'stage': stage,
        'bypass': bypass,
      });

  Future<Map<String, dynamic>> _request(Map<String, dynamic> payload) async {
    if (_closed) {
      return {'rc': 0, 'error': 'worker closed'};
    }
    await _ensureStarted();
    if (_closed) {
      return {'rc': 0, 'error': 'worker closed'};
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
              StateError('bridge plugin worker init failed: ${msg['error']}'),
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
      _failAll(StateError('bridge plugin worker error: $msg'));
    });
    exitPort.listen((_) {
      if (!_closed) _failAll(StateError('bridge plugin worker exited'));
    });

    try {
      final isolate = await Isolate.spawn(
        _bridgePluginWorkerMain,
        [fromWorker.sendPort, bridgePaths],
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
        errorsAreFatal: true,
      );
      if (_closed) {
        isolate.kill(priority: Isolate.immediate);
        throw StateError('bridge plugin worker closed during start');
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
      ready.completeError(StateError('bridge plugin worker closed'));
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
        completer.complete({'rc': 0, 'error': 'worker closed'});
      }
    }
  }
}

void _bridgePluginWorkerMain(List<Object?> args) {
  debugLogUseRole('bridge-plugin');
  final reply = args[0] as SendPort;
  final bridgePaths = (args.length > 1 && args[1] is Map)
      ? Map<String, String>.from(args[1] as Map)
      : const <String, String>{};
  final port = ReceivePort();
  final bridgeManager = BridgeManager(descs: bridgeDescs(bridgePaths));
  final bridges = <String, AudioBridgeCommon>{};
  AudioBridgeCommon loadBridge(String id) => bridges.putIfAbsent(
        id,
        () => bridgeManager.load<AudioBridgeCommon>(id),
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
      final op = m['op'] as String?;
      final bridgeId = m['bridgeId'] as String?;
      if (bridgeId == null || bridgeId.isEmpty) {
        reply.send({'reqId': reqId, 'rc': 0, 'error': 'missing bridgeId'});
        return;
      }
      final pb = loadBridge(bridgeId).plugin;
      final slot = (m['slot'] as num?)?.toInt() ?? 0;
      if (op == 'load') {
        final path = m['path'] as String;
        final id = (m['id'] as String?) ?? '';
        final rc = pb.load(slot, path, id: id);
        int? stage;
        bool? bypass;
        int? channels;
        if (rc == 1) {
          stage = pb.getInsertStage(slot);
          bypass = pb.getBypass(slot);
          channels = pb.getChannels(slot);
        }
        reply.send({
          'reqId': reqId,
          'rc': rc,
          'status': pb.getStatus(slot),
          'stage': stage,
          'bypass': bypass,
          'channels': channels,
        });
      } else if (op == 'unload') {
        final rc = pb.unload(slot);
        reply.send({
          'reqId': reqId,
          'rc': rc,
          'status': pb.getStatus(slot),
        });
      } else if (op == 'setBypass') {
        final bypass = m['bypass'] as bool;
        final rc = pb.setBypass(slot, bypass);
        reply.send({
          'reqId': reqId,
          'rc': rc,
          'status': pb.getStatus(slot),
        });
      } else if (op == 'getStatus') {
        var editorOpen = false;
        for (var g = 0; g < 8 && !editorOpen; g++) {
          if (pb.isEditorOpen(slot, group: g)) editorOpen = true;
        }
        reply.send({
          'reqId': reqId,
          'rc': 1,
          'status': pb.getStatus(slot),
          'stage': pb.getInsertStage(slot),
          'bypass': pb.getBypass(slot),
          'channels': pb.getChannels(slot),
          'editorOpen': editorOpen,
        });
      } else if (op == 'showEditor') {
        final group = (m['group'] as num?)?.toInt() ?? -1;
        final title = (m['title'] as String?) ?? '';
        final rc = pb.showEditor(slot, group: group, title: title);
        reply.send({'reqId': reqId, 'rc': rc});
      } else if (op == 'closeEditor') {
        final group = (m['group'] as num?)?.toInt() ?? -1;
        final rc = pb.closeEditor(slot, group: group);
        reply.send({'reqId': reqId, 'rc': rc});
      } else if (op == 'setInsertStage') {
        final stage = (m['stage'] as num).toInt();
        final rc = pb.setInsertStage(slot, stage);
        reply.send({'reqId': reqId, 'rc': rc});
      } else if (op == 'setChannels') {
        final mask = (m['mask'] as num).toInt();
        final group = (m['group'] as num?)?.toInt() ?? -1;
        int rc;
        if (group >= 0) {
          rc = pb.setChannelsG(slot, group, mask);
        } else if (pb.hasSetChannelsG) {
          rc = pb.setChannelsG(slot, 0, mask);
        } else {
          rc = pb.setChannels(slot, mask);
        }
        reply.send({'reqId': reqId, 'rc': rc});
      } else if (op == 'savePreset') {
        final path = m['path'] as String;
        final group = (m['group'] as num?)?.toInt() ?? -1;
        int rc;
        if (group >= 0) {
          rc = pb.savePresetG(slot, group, path);
        } else if (pb.hasSavePresetG) {
          rc = pb.savePresetG(slot, 0, path);
        } else {
          rc = pb.savePreset(slot, path);
        }
        reply.send({'reqId': reqId, 'rc': rc});
      } else if (op == 'loadPreset') {
        final path = m['path'] as String;
        final group = (m['group'] as num?)?.toInt() ?? -1;
        int rc;
        if (group >= 0) {
          rc = pb.loadPresetG(slot, group, path);
        } else if (pb.hasLoadPresetG) {
          rc = pb.loadPresetG(slot, 0, path);
        } else {
          rc = pb.loadPreset(slot, path);
        }
        reply.send({
          'reqId': reqId,
          'rc': rc,
          'status': pb.getStatus(slot),
        });
      } else if (op == 'replaySlot') {
        final path = m['path'] as String;
        final id = (m['id'] as String?) ?? '';
        final channels = (m['channels'] as num).toInt();
        final stage = (m['stage'] as num).toInt();
        final bypass = m['bypass'] as bool;
        final rc = pb.load(slot, path, id: id);
        if (rc == 1) {
          final chRc = pb.setChannels(slot, channels);
          final stageRc = pb.setInsertStage(slot, stage);
          final bypassRc = pb.setBypass(slot, bypass);
          final settersOk = chRc == 1 && stageRc == 1 && bypassRc == 1;
          reply.send({
            'reqId': reqId,
            'rc': 1,
            'settersOk': settersOk,
            'status': pb.getStatus(slot),
            'stage': settersOk ? pb.getInsertStage(slot) : stage,
            'bypass': settersOk ? pb.getBypass(slot) : bypass,
            'channels': settersOk ? pb.getChannels(slot) : channels,
          });
        } else {
          reply.send({
            'reqId': reqId,
            'rc': rc,
            'settersOk': false,
            'status': pb.getStatus(slot),
          });
        }
      } else {
        reply.send({'reqId': reqId, 'rc': 0, 'error': 'unknown op'});
      }
    } catch (e) {
      reply.send({'reqId': reqId, 'rc': 0, 'error': '$e'});
    }
  });
}
