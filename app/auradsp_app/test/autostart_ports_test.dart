import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/core/ports/null_ports.dart';
import 'package:auradsp_app/platform/autostart/autostart_linux.dart';
import 'package:auradsp_app/platform/autostart/autostart_windows.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:auradsp_app/platform/port/registry.dart';

class _MockRegistry implements RegistryPort {
  final Map<String, String> values = {};
  bool failWrite = false;
  final Set<String> failDelete = {};

  @override
  bool get available => true;

  @override
  bool keyExists(String keyPath) => true;

  @override
  String? readString(String keyPath, String valueName) =>
      values['$keyPath\\$valueName'];

  @override
  List<String> readStringValues(String keyPath,
      {String? valueName, bool recursive = true}) {
    final v = readString(keyPath, valueName ?? '');
    return v != null ? [v] : [];
  }

  @override
  bool writeString(String keyPath, String valueName, String value) {
    if (failWrite) return false;
    values['$keyPath\\$valueName'] = value;
    return true;
  }

  @override
  int? readDword(String keyPath, String valueName) {
    final v = values['$keyPath\\$valueName'];
    return v == null ? null : int.tryParse(v);
  }

  @override
  bool writeDword(String keyPath, String valueName, int value) {
    values['$keyPath\\$valueName'] = '$value';
    return true;
  }

  @override
  bool deleteValue(String keyPath, String valueName) {
    if (failDelete.contains(valueName)) return false;
    values.remove('$keyPath\\$valueName');
    return true;
  }
}

void main() {
  group('AutoStart Ports Tests', () {
    test('NullAutoStart invariants', () {
      const nullStart = NullAutoStart();
      expect(nullStart.available, isFalse);
      expect(nullStart.enabled, isNull);
      expect(nullStart.enabledListenable.value, isFalse);
      expect(nullStart.setEnabled(true), isFalse);
    });

    test('desktopExecArg escaping', () {
      expect(desktopExecArg(r'/usr/bin/auradsp'), equals(r'"/usr/bin/auradsp"'));
      expect(desktopExecArg(r'/opt/app"name"/bin'),
          equals(r'"/opt/app\"name\"/bin"'));
      expect(desktopExecArg(r'/opt/$var/bin'), equals(r'"/opt/\$var/bin"'));
    });

    test('Linux autostart path uses the stable AppImage target', () {
      expect(
        autostartLaunchPath(
          envAppImage: '/home/user/AuraDSP.AppImage',
          resolvedExecutable: '/tmp/.mount_old/usr/lib/auradsp/auradsp_app',
          envAppDir: '/tmp/.mount_old',
        ),
        '/home/user/AuraDSP.AppImage',
      );
    });

    test('Linux autostart refuses a temporary mount without APPIMAGE', () {
      expect(
        autostartLaunchPath(
          envAppImage: null,
          resolvedExecutable: '/tmp/.mount_old/usr/lib/auradsp/auradsp_app',
          envAppDir: '/tmp/.mount_old',
        ),
        isEmpty,
      );
    });

    test('Linux autostart keeps a regular executable path', () {
      expect(
        autostartLaunchPath(
          envAppImage: null,
          resolvedExecutable: '/opt/auradsp/auradsp_app',
        ),
        '/opt/auradsp/auradsp_app',
      );
    });

    test('WindowsAutoStart writes --tray argument to registry and notifies listener', () {
      final reg = _MockRegistry();
      final autostart = WindowsAutoStart(reg,
          launchPathOverride: r'C:\AuraDSP\auradsp_app.exe');

      expect(autostart.available, isTrue);
      expect(autostart.enabled, isFalse);
      expect(autostart.enabledListenable.value, isFalse);

      // 模拟旧版注册表项存在时可读取（目标须为 AuraDSP，APP3-11）
      reg.writeString(
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
          'com.auradsp.app',
          r'"C:\AuraDSP\auradsp_app.exe"');
      expect(autostart.enabled, isTrue);

      // 开启自启：写入新 AuraDSP 且带 --tray，同时清理旧条目
      expect(autostart.setEnabled(true), isTrue);
      expect(autostart.enabled, isTrue);
      expect(autostart.enabledListenable.value, isTrue);
      final runCmd = reg.readString(
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run', 'AuraDSP');
      expect(runCmd, isNotNull);
      expect(runCmd, contains('--tray'));
      expect(reg.readString(
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run',
          'com.auradsp.app'), isNull);

      // 关闭自启
      expect(autostart.setEnabled(false), isTrue);
      expect(autostart.enabled, isFalse);
      expect(autostart.enabledListenable.value, isFalse);
      expect(reg.readString(
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run', 'AuraDSP'),
          isNull);
  },
      skip: PlatformProfile.os == 'windows'
            ? false
            : 'WindowsAutoStart 注册表语义仅 Windows 平台成立');

    test('APP3-11 Linux enabled 解析 Hidden/X-GNOME/Exec 真值', () {
      const base = '[Desktop Entry]\nType=Application\nName=AuraDSP\n'
          'Exec="/opt/auradsp/auradsp_app" --tray\n';
      expect(linuxAutostartEnabledFromContent(base), isTrue);
      expect(linuxAutostartEnabledFromContent('${base}Hidden=true\n'),
          isFalse);
      expect(
          linuxAutostartEnabledFromContent(
              '${base}X-GNOME-Autostart-enabled=false\n'),
          isFalse);
      expect(linuxAutostartEnabledFromContent('[Desktop Entry]\nName=X\n'),
          isFalse);
      expect(linuxAutostartEnabledFromContent(null), isFalse);
      expect(linuxAutostartEnabledFromContent(''), isFalse);
    });

    test('APP3-11 Linux setEnabled 写后复读、外部 Hidden 同步 notifier',
        () async {
      final dir = Directory.systemTemp.createTempSync('app3_autostart_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final port = LinuxAutoStart(
        autostartDirOverride: dir.path,
        availableOverride: true,
        launchPathOverride: '/opt/auradsp/auradsp_app',
      );
      expect(port.enabled, isFalse);
      expect(port.setEnabled(true), isTrue);
      expect(port.enabled, isTrue);
      expect(port.enabledListenable.value, isTrue);
      // GNOME 侧关自启：写 Hidden=true，文件仍在。
      final f = File('${dir.path}/auradsp.desktop');
      f.writeAsStringSync('${f.readAsStringSync()}Hidden=true\n');
      expect(port.enabled, isFalse);
      expect(port.enabledListenable.value, isFalse);
      expect(port.setEnabled(false), isTrue);
      expect(f.existsSync(), isFalse);
      expect(port.enabledListenable.value, isFalse);
    });

    test('APP3-11 Windows enabled 校验目标，失败不假报/不删旧值', () {
      final reg = _MockRegistry();
      final port = WindowsAutoStart(reg, availableOverride: true);
      const runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
      reg.values['$runKey\\AuraDSP'] = r'"C:\Other\notepad.exe" --tray';
      expect(port.enabled, isFalse);
      reg.values['$runKey\\com.auradsp.app'] =
          r'"C:\AuraDSP\auradsp_app.exe"';
      expect(port.enabled, isTrue);

      // 写新值失败：legacy 必须保留，notifier 不假报新状态。
      reg.failWrite = true;
      expect(port.setEnabled(true), isFalse);
      expect(reg.readString(runKey, 'com.auradsp.app'), isNotNull);

      // 删除失败：如实返回 false。legacy 已删、AuraDSP 值仍是
      // notepad 目标，按 APP3-11 校验 enabled 真值为 false
      // （自启确实未指向 AuraDSP），不假报仍开启。
      reg.failWrite = false;
      reg.failDelete.add('AuraDSP');
      expect(port.setEnabled(false), isFalse);
      expect(port.enabled, isFalse);
      reg.failDelete.clear();
      expect(port.setEnabled(false), isTrue);
      expect(port.enabled, isFalse);
      expect(port.enabledListenable.value, isFalse);
    });
  });
}

