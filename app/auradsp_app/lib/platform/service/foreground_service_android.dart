// foreground_service_android.dart — 前台服务端口实现（MethodChannel）。
//
// 对端：MainActivity 的 `com.auradsp/service` 通道 + AuraForegroundService。
// 失败一律吞掉并返回 false：保活失败不该把调用方（生命周期回调）打断，
// 但必须留痕（swallow 进调试日志），否则真机上"为什么被系统杀了"无从追。
import 'package:flutter/services.dart';

import '../../core/error_sink.dart';
import '../port/foreground_service.dart';

final class AndroidForegroundService implements ForegroundServicePort {
  AndroidForegroundService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.auradsp/service';

  final MethodChannel _channel;
  bool _running = false;

  @override
  bool get supported => true;

  @override
  Future<bool> get running async {
    try {
      final value = await _channel.invokeMethod<bool>('status');
      return _running = value ?? _running;
    } catch (e, st) {
      swallow(e, st);
      return _running;
    }
  }

  @override
  Future<bool> start() async {
    try {
      final ok = await _channel.invokeMethod<bool>('start');
      return _running = ok ?? false;
    } catch (e, st) {
      // Android 12+ 前台服务启动限制（BackgroundServiceStartNotAllowed）
      // 与权限拒绝都会走到这里；调用方只关心"起没起来"。
      swallow(e, st);
      return false;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<bool>('stop');
    } catch (e, st) {
      swallow(e, st);
    } finally {
      _running = false;
    }
  }
}
