// liveprog_compile_queue.dart — APP1-20 修法二：每 id 的 1A 编译队列。
//
// 队列策略（owner 2026-12-25 裁定 1A）：
//   - 同一 id 同时最多一个 in-flight 请求；
//   - in-flight 期间新请求只保留最新一份 pending，被顶掉的旧 pending 立即
//     以 superseded 结果完成（不编译、不更新镜像/错误状态）；
//   - in-flight 完成后若存在 pending，继续派发最新 pending。
//
// 纯 Dart、无 Flutter/FFI 依赖，便于单测；实际编译由注入的 [run] 执行。
import 'dart:async';

import '../auradsp_ffi.dart' show Status;

class LiveprogCompileRequest {
  const LiveprogCompileRequest({
    required this.id,
    required this.text,
    this.bridgeId,
    this.bridgeEpoch = 0,
    this.reqSeq,
  });

  final String id;
  final String text;
  final String? bridgeId;
  final int bridgeEpoch;

  /// 状态层为每次提交登记的序号（LiveprogCompileTracker.submit），随回执
  /// 原样回传——页面据此认领「这一次」编译的结果，不再拿全局运行状态
  /// 推断（2026-12-27）。不回传的旧传输为 null。
  final int? reqSeq;
}

typedef LiveprogCompileRunner = Future<Map<String, dynamic>> Function(
  LiveprogCompileRequest request,
);

typedef LiveprogCompileResultHandler = void Function(
  LiveprogCompileRequest request,
  Map<String, dynamic> result,
);

class LiveprogCompileQueue {
  LiveprogCompileQueue({
    required this.run,
    required this.onResult,
  });

  final LiveprogCompileRunner run;
  final LiveprogCompileResultHandler onResult;

  final Map<String, LiveprogCompileRequest> _pending = {};
  final Set<String> _running = {};
  bool _closed = false;

  bool get isClosed => _closed;
  bool get isIdle => _running.isEmpty && _pending.isEmpty;
  int get inFlightCount => _running.length;
  int get pendingCount => _pending.length;

  void submit(LiveprogCompileRequest request) {
    if (_closed) {
      onResult(request, {
        'rc': Status.eState,
        'msg': 'shutting down',
        'tookMs': 0,
      });
      return;
    }
    final previous = _pending[request.id];
    if (previous != null) {
      onResult(previous, {
        'rc': Status.eState,
        'msg': 'superseded',
        'superseded': true,
        'tookMs': 0,
      });
    }
    _pending[request.id] = request;
    if (!_running.contains(request.id)) {
      _running.add(request.id);
      unawaited(_drain(request.id));
    }
  }

  Future<void> _drain(String id) async {
    try {
      while (true) {
        final request = _pending.remove(id);
        if (request == null) break;
        Map<String, dynamic> result;
        try {
          result = await run(request);
        } catch (e) {
          result = {
            'rc': Status.eState,
            'msg': 'worker-error: $e',
            'tookMs': 0,
          };
        }
        onResult(request, result);
      }
    } finally {
      _running.remove(id);
      if (!_closed && _pending.containsKey(id)) {
        _running.add(id);
        unawaited(_drain(id));
      }
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    final pending = Map<String, LiveprogCompileRequest>.of(_pending);
    _pending.clear();
    for (final request in pending.values) {
      onResult(request, {
        'rc': Status.eState,
        'msg': 'shutting down',
        'tookMs': 0,
      });
    }
  }
}
