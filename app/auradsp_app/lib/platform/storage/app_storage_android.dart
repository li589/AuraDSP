// app_storage_android.dart — Android 应用私有存储端口实现（MethodChannel）。
//
// 通过 MainActivity 挂载的 `com.auradsp/storage` 通道获取 Android
// Context.filesDir / cacheDir，派生配置、数据与内置资源解包目录。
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
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final result = await _channel
          .invokeMapMethod<String, dynamic>('getStoragePaths');
      final filesDir = (result?['filesDir'] as String?)?.trim() ?? '';
      if (filesDir.isEmpty) return;
      final sep = Platform.pathSeparator;
      _configBaseDir = '$filesDir${sep}auradsp';
      _dataBaseDir = '$filesDir${sep}auradsp';
      _builtinResourcesDir = '$filesDir${sep}auradsp_resources';
    } catch (e, st) {
      swallow(e, st);
    }
  }
}
