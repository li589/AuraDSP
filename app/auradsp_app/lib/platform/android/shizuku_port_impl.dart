/// Shizuku 端口的 Android 实现（B5b）：`com.auradsp/shizuku` 通道。
///
/// 原生侧（ShizukuBridge/SessionDump）承担全部 shell 交互；这里只做
/// 参数编解码，不引入第二套状态。所有异常一律收敛成"不可用"，
/// 让 UI 走降级路径而不是抛到业务层。
library;

import 'package:flutter/services.dart';

import '../port/shizuku.dart';

class AndroidShizukuPort implements ShizukuPort {
  static const MethodChannel _channel = MethodChannel('com.auradsp/shizuku');

  @override
  Future<ShizukuProbe?> probe() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('probe');
      if (raw == null) return null;
      return ShizukuProbe(
        installed: raw['installed'] == true,
        running: raw['running'] == true,
        granted: raw['granted'] == true,
        rootAvailable: raw['rootAvailable'] == true,
        moduleInstalled: raw['moduleInstalled'] == true,
        dumpGranted: raw['dumpGranted'] == true,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      final ok = await _channel.invokeMethod<bool>('requestPermission');
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> grantSelf() async {
    try {
      final ok = await _channel.invokeMethod<bool>('grant');
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> openShizuku() async {
    try {
      final ok = await _channel.invokeMethod<bool>('openShizuku');
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<List<ShizukuSession>> sessions() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('sessions');
      if (raw == null) return const [];
      return raw
          .whereType<Map<Object?, Object?>>()
          .map(
            (m) => ShizukuSession(
              sessionId: (m['sessionId'] as num?)?.toInt() ?? -1,
              uid: (m['uid'] as num?)?.toInt() ?? -1,
              packageName: m['packageName'] as String? ?? '',
              usage: m['usage'] as String? ?? '',
              captureAllowed: m['captureAllowed'] == true,
            ),
          )
          .where((s) => s.uid >= 0 && s.packageName.isNotEmpty)
          .toList();
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }
}
