/// RootEffectPort 的 Android 实现（B5c）：`com.auradsp/root_effect` 通道。
///
/// 原生侧（RootEffectBridge）持有唯一的 AudioEffect 句柄；这里只做
/// 参数编解码。异常一律收敛成短码，不向业务层抛。
library;

import 'package:flutter/services.dart';

import '../port/root_effect.dart';

class AndroidRootEffectPort implements RootEffectPort {
  static const MethodChannel _channel =
      MethodChannel('com.auradsp/root_effect');

  /// 增强模式（Root 守护进程）在跑：参数与状态改走守护通道。
  /// 守护进程独立于 App 进程（后台冻结规避），经典模式仍走进程内桥。
  bool _enhanced = false;

  @override
  bool get supported => true;

  @override
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0}) async {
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
  Future<bool> detachSession(int session) async {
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
  Future<bool> startWatcher(List<int> uids) async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('watchStart', <String, Object?>{'uids': uids});
      _enhanced = ok == true;
      return ok == true;
    } on PlatformException {
      _enhanced = false;
      return false;
    } on MissingPluginException {
      _enhanced = false;
      return false;
    }
  }

  @override
  Future<void> updateWatcherUids(List<int> uids) async {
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
  Future<void> stopWatcher() async {
    _enhanced = false;
    try {
      await _channel.invokeMethod<bool>('watchStop');
    } on PlatformException {
      // 同上，停止失败由 detach/进程死亡兜底。
    } on MissingPluginException {
      // 旧壳无守望通道。
    }
  }

  @override
  Future<RootEnhancedStatus?> watcherStatus() async {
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
  Future<void> detach() async {
    try {
      await _channel.invokeMethod<bool>('detach');
    } on PlatformException {
      // 释放失败只影响本次生命周期的干净程度；进程死亡时系统会兜底。
    } on MissingPluginException {
      // 通道缺失（旧壳）等同无效果可释放。
    }
  }

  @override
  Future<bool> setEnabled(bool enabled) async {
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
  Future<bool> setParam(String id, List<int> value) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        _enhanced ? 'watchSetParam' : 'setParam',
        <String, Object?>{'name': id, 'value': value},
      );
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<Uint8List?> getParam(String id, int capacity) async {
    if (capacity <= 0) return null;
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
  Future<List<RootSessionInfo>?> sessions() async {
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
  Future<RootEffectStatus> status() async {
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
