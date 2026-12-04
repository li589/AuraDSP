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
        'setParam',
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
        'getParam',
        <String, Object?>{'name': id, 'capacity': capacity},
      );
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
      );
    } on PlatformException {
      return RootEffectStatus.idle;
    } on MissingPluginException {
      return RootEffectStatus.idle;
    }
  }
}
