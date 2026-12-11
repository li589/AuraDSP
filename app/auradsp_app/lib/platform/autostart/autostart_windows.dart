// autostart_windows.dart — AutoStartPort 的 Windows 实现（HKCU Run，带 --tray 静默托盘参数）。
//
// 使用 WindowsRegistry 操作注册表 HKCU\Software\Microsoft\Windows\CurrentVersion\Run：
// 启动命令形如 "\"C:\...\auradsp_app.exe\" --tray"，使开机自启静默运行为托盘图标。
// APP3-11：enabled 校验 Run 值目标确为 AuraDSP；写/删以复读
// 为准，失败不更新 notifier、不假报成功；写新值成功后才删 legacy。
import 'dart:io';

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;

import '../../core/error_sink.dart';
import '../platform_profile.dart';
import '../port/autostart.dart';
import '../port/registry.dart';

/// Run 命令是否指向 AuraDSP 可执行文件（纯函数，APP3-11）：
/// 解析首个 token（带引号或裸路径），basename 须含 auradsp。
@visibleForTesting
bool windowsAutostartCommandTargetsAuraDsp(String? command) {
  if (command == null) return false;
  final s = command.trim();
  if (s.isEmpty) return false;
  String target;
  if (s.startsWith('"')) {
    final end = s.indexOf('"', 1);
    if (end <= 1) return false;
    target = s.substring(1, end);
  } else {
    target = s.split(RegExp(r'\s+')).first;
  }
  final base = target.split(RegExp(r'[\\/]')).last.toLowerCase();
  return base.contains('auradsp');
}

final class WindowsAutoStart implements AutoStartPort {
  WindowsAutoStart(this._registry,
      {bool? availableOverride, String? launchPathOverride})
      : _availableOverride = availableOverride,
        _launchPathOverride = launchPathOverride {
    _enabledNotifier = ValueNotifier<bool>(_readEnabled() ?? false);
  }

  final RegistryPort _registry;
  final bool? _availableOverride;

  /// 测试注入的启动路径（与 Linux port 同口径）；生产恒为
  /// Platform.resolvedExecutable。无注入时测试进程写出的 Run
  /// 命令指向测试运行器，APP3-11 目标校验必然判 false。
  final String? _launchPathOverride;
  late final ValueNotifier<bool> _enabledNotifier;
  bool _syncingNotifier = false;

  static const String _runKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const String _valueName = 'AuraDSP';
  static const String _legacyValueName = 'com.auradsp.app';

  @override
  bool get available => _availableOverride ?? PlatformProfile.os == 'windows';

  @override
  ValueListenable<bool> get enabledListenable => _enabledNotifier;

  bool? _readEnabled() {
    if (!available) return null;
    try {
      return windowsAutostartCommandTargetsAuraDsp(
              _registry.readString(_runKey, _valueName)) ||
          windowsAutostartCommandTargetsAuraDsp(
              _registry.readString(_runKey, _legacyValueName));
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }

  @override
  bool? get enabled {
    final value = _readEnabled();
    if (value != null && !_syncingNotifier) {
      _syncingNotifier = true;
      try {
        if (_enabledNotifier.value != value) {
          _enabledNotifier.value = value;
        }
      } finally {
        _syncingNotifier = false;
      }
    }
    return value;
  }

  @override
  bool setEnabled(bool on) {
    if (!available) return false;
    try {
      if (!on) {
        var ok = true;
        for (final name in [_valueName, _legacyValueName]) {
          if (_registry.readString(_runKey, name) != null) {
            if (!_registry.deleteValue(_runKey, name)) ok = false;
          }
        }
        // 以复读真值为准：任一值仍在即未关掉，如实返回。
        final stillOn = _readEnabled() ?? true;
        if (ok && !stillOn) {
          _enabledNotifier.value = false;
          return true;
        }
        return false;
      }
      final exec = _launchPathOverride ?? Platform.resolvedExecutable;
      final cmd = '"$exec" --tray';
      final written = _registry.writeString(_runKey, _valueName, cmd);
      // 写失败绝不删 legacy（旧实现会把原有自启一起关掉）。
      if (!written || _registry.readString(_runKey, _valueName) != cmd) {
        return false;
      }
      _registry.deleteValue(_runKey, _legacyValueName);
      _enabledNotifier.value = true;
      return true;
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }
}
