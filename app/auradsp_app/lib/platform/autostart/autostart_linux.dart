// autostart_linux.dart — AutoStartPort 的 Linux 实现（XDG autostart）。
//
// freedesktop Autostart 规范：把 .desktop 文件放进
// $XDG_CONFIG_HOME/autostart/（未设时 ~/.config/autostart/），桌面环境
// 登录时按 Exec 启动；删除文件即关闭。enabled 以条目内容真值为准
// （Hidden/X-GNOME-Autostart-enabled/Exec，APP3-11）。
// Exec 指向真实启动目标（AppImage 场景为 AppImage 文件本身，而非临时
// 挂载点里的可执行体，见 autostartLaunchPath），追加 --tray 参数以托盘
// 静默启动。
import 'dart:io';

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;

import '../../core/error_sink.dart';
import '../../engine/debug_log.dart';
import '../platform_profile.dart';
import '../port/autostart.dart';

/// Exec 参数的 desktop-entry 转义（纯函数，边界审查 2026-11-02）：
/// 可执行路径被双引号包裹时，路径内的反斜杠、双引号、反引号、$
/// 必须反斜杠转义，否则路径含这些字符会破坏条目、或被登录会话
/// 的解析器当作变量展开。常规安装路径不含这些字符，此为防御性
/// 收敛。
String desktopExecArg(String executablePath) {
  final escaped = executablePath
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('`', r'\`')
      .replaceAll(r'$', r'\$');
  return '"$escaped"';
}

/// 开机自启应执行的路径（纯函数，2026-12-08）。
///
/// AppImage 场景是本函数的全部存在理由：AppImage 运行时会把包内容挂到
/// 一个临时目录（`/tmp/.mount_XXXXXX`），`Platform.resolvedExecutable`
/// 因此指向 `.../usr/lib/auradsp/auradsp_app`——**该路径在进程退出后即
/// 消失、下次启动挂载点还换名字**。把它写进 .desktop 的 Exec，开机时
/// 指向一个不存在的文件，于是「勾选后重启不生效」并静默失败。
///
/// 正确的目标是 AppImage 文件本身（AppImage 运行时把它导出到环境变量
/// `APPIMAGE`）；只有裸安装（非 AppImage）才回落到 resolvedExecutable。
///
/// [envAppImage] / [resolvedExecutable] / [appDirPrefix] 可注入以便单测。
String autostartLaunchPath({
  required String? envAppImage,
  required String resolvedExecutable,
  String? envAppDir,
  String appDirPrefix = '/tmp/.mount_',
}) {
  final appImage = (envAppImage ?? '').trim();
  if (appImage.isNotEmpty) return appImage;
  // 兜底：即使包一层导出 APPIMAGE 的包装器没设环境变量，也可从
  // APPDIR 前缀认出「正在 AppImage 里跑」，此时 resolvedExecutable
  // 必定是临时挂载点内的文件，绝不能写进 .desktop。
  final appDir = (envAppDir ?? '').trim();
  final executable = resolvedExecutable.trim();
  final mountedAppDir = appDir.isNotEmpty &&
      (executable == appDir ||
          executable.startsWith('$appDir${Platform.pathSeparator}') ||
          appDir.startsWith(appDirPrefix));
  if (mountedAppDir) {
    // 无 APPIMAGE 变量时无法还原真实路径：返回空串让调用方放弃并
    // 报错，好过写一条开机必然失效的条目。
    return '';
  }
  return resolvedExecutable;
}

/// .desktop 内容是否代表「自启开」（纯函数，APP3-11）：
/// 文件存在不等于开——GNOME 关自启写 Hidden=true /
/// X-GNOME-Autostart-enabled=false 而不删文件，Exec 缺失的
/// 条目登录时也不会启动。只认三者齐备的真值。
@visibleForTesting
bool linuxAutostartEnabledFromContent(String? content) {
  if (content == null || content.trim().isEmpty) return false;
  var hasExec = false;
  for (final raw in content.split('\n')) {
    final line = raw.trim();
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    final key = line.substring(0, eq).trim();
    final value = line.substring(eq + 1).trim();
    switch (key) {
      case 'Hidden':
        if (value.toLowerCase() == 'true') return false;
      case 'X-GNOME-Autostart-enabled':
        if (value.toLowerCase() == 'false') return false;
      case 'Exec':
        if (value.isNotEmpty) hasExec = true;
    }
  }
  return hasExec;
}

final class LinuxAutoStart implements AutoStartPort {
  LinuxAutoStart({
    String? autostartDirOverride,
    bool? availableOverride,
    String? launchPathOverride,
  })  : _autostartDirOverride = autostartDirOverride,
        _availableOverride = availableOverride,
        _launchPathOverride = launchPathOverride {
    _enabledNotifier = ValueNotifier<bool>(_readEnabled() ?? false);
  }

  final String? _autostartDirOverride;
  final bool? _availableOverride;
  final String? _launchPathOverride;
  late final ValueNotifier<bool> _enabledNotifier;
  bool _syncingNotifier = false;

  @override
  bool get available => _availableOverride ?? PlatformProfile.os == 'linux';

  @override
  ValueListenable<bool> get enabledListenable => _enabledNotifier;

  /// autostart 目录：$XDG_CONFIG_HOME/autostart（经
  /// PlatformProfile.xdgConfigHome 与 configDir 同源派生，规则不漂移）。
  String get _autostartDir =>
      _autostartDirOverride ??
      '${PlatformProfile.xdgConfigHome}${Platform.pathSeparator}autostart';

  String get _desktopPath =>
      '$_autostartDir${Platform.pathSeparator}auradsp.desktop';

  bool? _readEnabled() {
    if (!available) return null;
    try {
      final file = File(_desktopPath);
      if (!file.existsSync()) return false;
      return linuxAutostartEnabledFromContent(file.readAsStringSync());
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }

  @override
  bool? get enabled {
    final value = _readEnabled();
    // APP3-11：外部修改（GNOME 开关等）经读取同步 notifier，
    // 托盘/设置勾选不再长期停在旧值。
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
      final file = File(_desktopPath);
      if (!on) {
        if (file.existsSync()) file.deleteSync();
        final ok = !file.existsSync();
        if (ok) _enabledNotifier.value = false;
        return ok;
      }
      // AppImage 下 resolvedExecutable 是临时挂载点里的文件，写进
      // .desktop 会「勾了但重启不生效」，故先解析真实启动目标；
      // 拿不到真实路径拒绝写入（铁律）。
      final launch = _launchPathOverride ??
          autostartLaunchPath(
            envAppImage: Platform.environment['APPIMAGE'],
            resolvedExecutable: Platform.resolvedExecutable,
            envAppDir: Platform.environment['APPDIR'],
          );
      if (launch.isEmpty) {
        dbgLog('autostart: cannot resolve AppImage launch path '
            '(APPIMAGE/APPDIR unusable); refusing to write a broken entry');
        return false;
      }
      file.parent.createSync(recursive: true);
      // 原子写：临时文件 + rename，避免半截条目被登录会话读到；
      // 写后按真值复读裁定，不只查文件存在（APP3-11）。
      final tmp = File('${file.path}.tmp-$pid');
      tmp.writeAsStringSync(
        '[Desktop Entry]\n'
        'Type=Application\n'
        'Name=AuraDSP\n'
        'Exec=${desktopExecArg(launch)} --tray\n'
        'Icon=auradsp\n'
        'Terminal=false\n'
        'X-GNOME-Autostart-enabled=true\n',
        flush: true,
      );
      tmp.renameSync(file.path);
      final ok = _readEnabled() == true;
      if (ok) _enabledNotifier.value = true;
      return ok;
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }
}
