/// AppIconPort 的 Android 实现：`com.auradsp/root_effect` 通道的
/// `appListPermission` / `requestAppListPermission` / `appIcons` 方法。
///
/// 图标以 Base64(PNG) 过通道，这里解码成字节供 `Image.memory` 使用。
library;

import 'dart:convert' show base64Decode;

import 'package:flutter/services.dart';

import '../../core/error_sink.dart';
import '../port/app_icon.dart';

class AndroidAppIconPort implements AppIconPort {
  AndroidAppIconPort({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.auradsp/root_effect');

  final MethodChannel _channel;

  @override
  Future<AppListPermissionState> permission() async {
    try {
      final raw = await _channel
          .invokeMethod<Map<Object?, Object?>>('appListPermission');
      if (raw == null) return const AppListPermissionState();
      return AppListPermissionState(
        available: raw['available'] == true,
        granted: raw['granted'] == true,
      );
    } on PlatformException {
      return const AppListPermissionState();
    } on MissingPluginException {
      return const AppListPermissionState();
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('requestAppListPermission');
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<Map<String, Uint8List>> icons(List<String> packages) async {
    if (packages.isEmpty) return const <String, Uint8List>{};
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'appIcons',
        <String, Object?>{'packages': packages},
      );
      if (raw == null) return const <String, Uint8List>{};
      final out = <String, Uint8List>{};
      raw.forEach((k, v) {
        if (k is! String || v is! String || v.isEmpty) return;
        try {
          out[k] = base64Decode(v);
        } catch (e) {
          // 单包图标解码失败跳过，不影响其余应用。
          swallow(e, StackTrace.current);
        }
      });
      return out;
    } on PlatformException {
      return const <String, Uint8List>{};
    } on MissingPluginException {
      return const <String, Uint8List>{};
    }
  }
}
