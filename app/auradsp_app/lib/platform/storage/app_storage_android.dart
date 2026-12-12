// app_storage_android.dart — Android 应用私有存储端口实现（MethodChannel）。
//
// 通过 MainActivity 挂载的 `com.auradsp/storage` 通道获取 Android
// Context.filesDir / cacheDir，派生配置、数据与内置资源解包目录。
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/error_sink.dart';
import '../port/app_storage.dart';

final class AndroidAppStorage implements AppStoragePort {
  AndroidAppStorage({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.auradsp/storage';

  final MethodChannel _channel;
  bool _initialized = false;
  Future<void>? _initInFlight;
  String? _configBaseDir;
  String? _dataBaseDir;
  String? _builtinResourcesDir;

  @override
  String? get configBaseDir => _configBaseDir;

  @override
  String? get dataBaseDir => _dataBaseDir;

  @override
  String? get builtinResourcesDir => _builtinResourcesDir;

  @override
  Future<void> init() {
    if (_initialized) return Future<void>.value();
    // APP3-23：并发 init 合并同一 Future；只有成功才标记完成，
    // 一次通道失败不再整会话落错误目录（可重试）。
    return _initInFlight ??= _doInit().whenComplete(() {
      _initInFlight = null;
    });
  }

  Future<void> _doInit() async {
    try {
      final result = await _channel
          .invokeMapMethod<String, dynamic>('getStoragePaths');
      final filesDir = (result?['filesDir'] as String?)?.trim() ?? '';
      // filesDir 必须是绝对路径；相对/空值视为未就绪，不缓存。
      if (filesDir.isEmpty || !filesDir.startsWith('/')) return;
      final sep = Platform.pathSeparator;
      _configBaseDir = '$filesDir${sep}auradsp';
      _dataBaseDir = '$filesDir${sep}auradsp';
      _builtinResourcesDir = '$filesDir${sep}auradsp_resources';
      _initialized = true;
    } catch (e, st) {
      swallow(e, st);
    }
  }
}
