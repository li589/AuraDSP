/// 系统全局效果端口实现（MethodChannel `com.auradsp/systemfx`）。
library;

import 'package:flutter/services.dart';

import '../port/system_fx.dart';

class AndroidSystemFx implements SystemFxPort {
  static const MethodChannel _channel = MethodChannel('com.auradsp/systemfx');

  @override
  bool get supported => true;

  @override
  Future<bool> available() async {
    try {
      return await _channel.invokeMethod<bool>('available') == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<SystemFxResult> attach(Map<String, Object?> params) =>
      _invoke('attach', params);

  @override
  Future<SystemFxResult> update(Map<String, Object?> params) =>
      _invoke('update', params);

  @override
  Future<SystemFxResult> detach() => _invoke('detach', const {});

  @override
  Future<bool> attached() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('status');
      return raw?['attached'] == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<SystemFxResult> _invoke(
    String method,
    Map<String, Object?> params,
  ) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(method, params);
      final ok = raw?['ok'] == true;
      return SystemFxResult(
        ok,
        error: raw?['error'] as String?,
        attached: raw?['attached'] == true,
      );
    } on PlatformException catch (e) {
      return SystemFxResult(false, error: e.message ?? e.code);
    } on MissingPluginException {
      return const SystemFxResult(false, error: 'unsupported');
    }
  }
}
