/// RootEffectPort 的 Android 实现（B5c）：`com.auradsp/root_effect` 通道。
///
/// 原生侧（RootEffectBridge）持有唯一的 AudioEffect 句柄；这里只做
/// 参数编解码。异常一律收敛成短码，不向业务层抛。
library;

import 'dart:convert';

import 'package:flutter/services.dart';

import '../port/root_effect.dart';

class AndroidRootEffectPort implements RootEffectPort {
  AndroidRootEffectPort({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.auradsp/root_effect');

  final MethodChannel _channel;

  /// 增强模式（Root 守护进程）在跑：参数与状态改走守护通道。
  /// 守护进程独立于 App 进程（后台冻结规避），经典模式仍走进程内桥。
  /// APP3-14：只在原生确认后翻转——start 失败保留旧值（守护
  /// 可能仍在跑），stop 确认后才清，detach 后清。
  bool _enhanced = false;

  /// 全部操作串行化（APP3-14）：启停与参数并发时按调用序执行，
  /// 参数选通道的时刻增强态已定版，不再走错通道。
  Future<void> _tail = Future<void>.value();

  Future<T> _enqueue<T>(Future<T> Function() op) {
    final result = _tail.then((_) => op());
    _tail = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  bool get supported => true;

  @override
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0}) =>
      _enqueue(() => _attach(session: session, priority: priority));

  Future<RootEffectAttachResult> _attach({int session = 0, int priority = 0}) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'attach',
        <String, Object?>{'session': session, 'priority': priority},
      );
      if (raw == null) return const RootEffectAttachResult(false, 'create_failed');
      final attached = raw['attached'] == true;
      return RootEffectAttachResult(
          attached, attached ? null : (raw['error'] as String? ?? 'create_failed'));
    } on PlatformException {
      return const RootEffectAttachResult(false, 'create_failed');
    } on MissingPluginException {
      return const RootEffectAttachResult(false, 'unsupported');
    }
  }

  @override
  Future<bool> detachSession(int session) => _enqueue(() => _detachSession(session));

  Future<bool> _detachSession(int session) async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('detachSession', <String, Object?>{'session': session});
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> startWatcher(List<int> uids) => _enqueue(() => _startWatcher(uids));

  Future<bool> _startWatcher(List<int> uids) async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('watchStart', <String, Object?>{'uids': uids});
      // APP3-14：只有确认启动才置位；失败保留旧值——此前已在跑
      // 的守护不会因一次重复 start 失败就消失。
      if (ok == true) _enhanced = true;
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      _enhanced = false;
      return false;
    }
  }

  @override
  Future<void> updateWatcherUids(List<int> uids) =>
      _enqueue(() => _updateWatcherUids(uids));

  Future<void> _updateWatcherUids(List<int> uids) async {
    try {
      await _channel
          .invokeMethod<bool>('watchUids', <String, Object?>{'uids': uids});
    } on PlatformException {
      // 名单更新失败只影响即时性；守护进程下个 2s 周期仍用旧名单，
      // 调用方（设置页）不感知，保持静默。
    } on MissingPluginException {
      // 旧壳无守望通道。
    }
  }

  @override
  Future<void> stopWatcher() => _enqueue(_stopWatcher);

  Future<void> _stopWatcher() async {
    try {
      final ok = await _channel.invokeMethod<bool>('watchStop');
      if (ok == true) {
        _enhanced = false;
      } else {
        // 未确认停止：以原生守望状态复核，不凭本地镜像猜。
        final st = await _watcherStatus();
        if (st != null) _enhanced = st.watching;
      }
    } on PlatformException {
      final st = await _watcherStatus();
      if (st != null) _enhanced = st.watching;
    } on MissingPluginException {
      _enhanced = false;
    }
  }

  @override
  Future<RootEnhancedStatus?> watcherStatus() => _enqueue(_watcherStatus);

  Future<RootEnhancedStatus?> _watcherStatus() async {
    try {
      final raw =
          await _channel.invokeMethod<Map<Object?, Object?>>('watchStatus');
      if (raw == null) return null;
      return RootEnhancedStatus(
        watching: raw['watching'] == true,
        error: raw['error'] as String?,
        attached: (raw['attached'] as List?)?.whereType<int>().toList() ??
            const <int>[],
        sessions: _parseSessions(raw['sessions'] as List<Object?>?),
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static List<RootSessionInfo> _parseSessions(List<Object?>? raw) {
    if (raw == null) return const <RootSessionInfo>[];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map((m) => RootSessionInfo(
              sessionId: (m['sessionId'] as int?) ?? -1,
              uid: (m['uid'] as int?) ?? -1,
              packageName: (m['packageName'] as String?) ?? '',
              usage: (m['usage'] as String?) ?? '',
              captureAllowed: m['captureAllowed'] == true,
            ))
        .where((s) => s.sessionId > 0)
        .toList();
  }

  @override
  Future<void> detach() => _enqueue(_detach);

  Future<void> _detach() async {
    try {
      await _channel.invokeMethod<bool>('detach');
      _enhanced = false;
    } on PlatformException {
      // 释放失败只影响本次生命周期的干净程度；进程死亡时系统会兜底。
    } on MissingPluginException {
      // 通道缺失（旧壳）等同无效果可释放。
    }
  }

  @override
  Future<bool> setEnabled(bool enabled) => _enqueue(() => _setEnabled(enabled));

  Future<bool> _setEnabled(bool enabled) async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('setEnabled', <String, Object?>{'enabled': enabled});
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> setParam(String id, List<int> value) =>
      _enqueue(() => _setParam(id, value));

  static const Set<String> _rootFileParamIds = {
    'convolver.ir.path',
    'ddc.load',
  };

  Future<bool> _setParam(String id, List<int> value) async {
    var payload = value;
    if (_rootFileParamIds.contains(id) && value.isNotEmpty) {
      final path = utf8.decode(value, allowMalformed: true).trim();
      if (path.isNotEmpty) {
        final staged = await _stageFile(path);
        if (staged == null || staged.isEmpty) return false;
        payload = utf8.encode(staged);
      }
    }
    try {
      final ok = await _channel.invokeMethod<bool>(
        _enhanced ? 'watchSetParam' : 'setParam',
        <String, Object?>{'name': id, 'value': payload},
      );
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// A-04/A-05：Root 模式 HAL 运行在 audioserver 进程，读不到 App 私有
  /// 目录；原生侧经 root 复制到 /data/misc/audioserver/auradsp/ 后回路径。
  Future<String?> _stageFile(String path) async {
    try {
      return await _channel.invokeMethod<String>(
        'stageFile',
        <String, Object?>{'path': path},
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<Uint8List?> getParam(String id, int capacity) =>
      _enqueue(() => _getParam(id, capacity));

  Future<Uint8List?> _getParam(String id, int capacity) async {
    // APP3-14：capacity 上限（viz 帧 1600B，64KiB 足够），
    // 异常大值不把分配压力传给原生层。
    if (capacity <= 0 || capacity > 65536) return null;
    try {
      return await _channel.invokeMethod<Uint8List>(
        _enhanced ? 'watchGetParam' : 'getParam',
        <String, Object?>{'name': id, 'capacity': capacity},
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<List<RootSessionInfo>?> sessions() => _enqueue(_sessions);

  Future<List<RootSessionInfo>?> _sessions() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('sessions');
      // 原生侧 null = su/dumpsys 失败（未知）；必须与「确实没会话」区分。
      if (raw == null) return null;
      return _parseSessions(raw);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<RootEffectStatus> status() => _enqueue(_status);

  Future<RootEffectStatus> _status() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('status');
      if (raw == null) return RootEffectStatus.idle;
      return RootEffectStatus(
        attached: raw['attached'] == true,
        enabled: raw['enabled'] == true,
        session: (raw['session'] as int?) ?? -1,
        sessions: (raw['sessions'] as List?)?.whereType<int>().toList() ?? const [],
      );
    } on PlatformException {
      return RootEffectStatus.idle;
    } on MissingPluginException {
      return RootEffectStatus.idle;
    }
  }
}
