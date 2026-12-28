// 会话自动恢复插件的来源围栏（2026-12-21 APP 高危）。
//
// 回归目标：只允许用户已授权扫描根内的绝对路径；相对路径、根外文件与
// 根外链接不得自动下发 pluginSlotLoad。纯 helper 与 AppModel 回放两层都测。
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

class _Port {
  final ReceivePort port = ReceivePort();
  final List<Map<String, dynamic>> sent = [];
  late final StreamSubscription<dynamic> sub;

  _Port(AppModel m) {
    sub = port.listen((raw) {
      if (raw is Map) sent.add(Map<String, dynamic>.from(raw));
    });
    m.handleMessageForTesting({'evt': 'isoReady', 'port': port.sendPort});
  }

  Future<void> close() async {
    await sub.cancel();
    port.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('扫描根内的绝对路径可信，根外/相对路径不可信', () async {
    final root = Directory.systemTemp.createTempSync('auradsp_trusted_plugins_');
    final outside = Directory.systemTemp.createTempSync('auradsp_untrusted_plugin_');
    final manager = PluginManager(commandSender: (_) {});
    addTearDown(manager.dispose);
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
      try {
        outside.deleteSync(recursive: true);
      } catch (_) {}
    });
    manager.setScanDirs([root.path]);

    final insideFile = File('${root.path}/trusted.dll')..writeAsStringSync('x');
    final insideBundle = Directory('${root.path}/Trusted.vst3')..createSync();
    final outsideFile = File('${outside.path}/evil.dll')
      ..writeAsStringSync('x');
    final relativeFile = File('relative.dll')..writeAsStringSync('x');
    addTearDown(() {
      if (relativeFile.existsSync()) relativeFile.deleteSync();
    });

    expect(await manager.isTrustedPluginSource(insideFile.path), isTrue);
    expect(await manager.isTrustedPluginSource(insideBundle.path), isTrue);
    expect(await manager.isTrustedPluginSource(outsideFile.path), isFalse);
    expect(await manager.isTrustedPluginSource('relative.dll'), isFalse);

    // RV22-APP-13：根内任意文件/根身不可信；相对根不参与信任。
    final readme = File('${root.path}/readme.txt')..writeAsStringSync('x');
    final plainDir = Directory('${root.path}/plain')..createSync();
    final clap = File('${root.path}/ok.clap')..writeAsStringSync('x');
    expect(await manager.isTrustedPluginSource(readme.path), isFalse,
        reason: '根内非插件扩展名文件不得送 pluginSlotLoad');
    expect(await manager.isTrustedPluginSource(plainDir.path), isFalse);
    expect(await manager.isTrustedPluginSource(root.path), isFalse,
        reason: '扫描根本身不是插件');
    expect(await manager.isTrustedPluginSource(clap.path), isTrue);
    manager.setScanDirs(['relative_root']);
    expect(await manager.isTrustedPluginSource(insideFile.path), isFalse,
        reason: '相对扫描根按 CWD 解析会漂移，不得参与信任判定');
  });

  test('会话回放只为扫描根内插件下发 pluginSlotLoad', () async {
    final root = Directory.systemTemp.createTempSync('auradsp_session_plugins_');
    final outside = Directory.systemTemp.createTempSync('auradsp_session_outside_');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
      try {
        outside.deleteSync(recursive: true);
      } catch (_) {}
    });
    final inside = File('${root.path}/trusted.vst3')..writeAsStringSync('x');
    final evil = File('${outside.path}/evil.vst3')..writeAsStringSync('x');

    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.pluginManager.setScanDirs([root.path]);
    final p = _Port(m);
    addTearDown(p.close);

    final restored = SessionMemory.restoreMemoryImage(m, {
      'version': SessionMemory.schemaVersion,
      'slots': [
        {'slot': 0, 'path': inside.path, 'id': 'inside'},
        {'slot': 1, 'path': evil.path, 'id': 'evil'},
      ],
    });
    expect(restored, isTrue);
    await m.replaySessionToEngine();
    await Future<void>.delayed(Duration.zero);

    final resolvedInside = inside.resolveSymbolicLinksSync();
    final loads = p.sent
        .where((c) => c['cmd'] == 'pluginSlotLoad')
        .map((c) => c['path'])
        .toList();
    expect(loads, contains(resolvedInside));
    expect(loads, isNot(contains(evil.path)),
        reason: '扫描根外的会话插件路径不得自动加载');
    final loadCmd = p.sent.firstWhere(
      (c) => c['cmd'] == 'pluginSlotLoad' && c['path'] == resolvedInside,
    );
    final trusted = loadCmd['trusted'];
    expect(trusted, isA<Map>());
    expect((trusted as Map)['resolvedPath'], resolvedInside);
    expect(trusted['isDirectory'], isFalse);
  });

  test('M10 会话恢复发送 resolvedPath，音频 isolate 复核身份', () async {
    final root = Directory.systemTemp.createTempSync('auradsp_m10_root_');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });
    final manager = PluginManager(commandSender: (_) {});
    addTearDown(manager.dispose);
    manager.setScanDirs([root.path]);
    final real = File('${root.path}/real.clap')..writeAsStringSync('x');
    final link = Link('${root.path}/link.clap');
    try {
      link.createSync(real.path);
    } on FileSystemException catch (e) {
      markTestSkipped('symlink unavailable: $e');
      return;
    }
    final resolvedReal = real.resolveSymbolicLinksSync();
    final identity = await manager.resolveTrustedPluginSource(link.path);
    expect(identity, isNotNull);
    expect(identity!.resolvedPath, resolvedReal);
    final payload = manager.trustedSourcePayload(identity);
    expect(payload['resolvedPath'], resolvedReal);
    expect(verifyTrustedPluginLoadIdentity(resolvedReal, payload), isTrue);
    expect(verifyTrustedPluginLoadIdentity(link.path, payload), isFalse,
        reason: '加载侧不得再接受原始 symlink 路径');

    real.writeAsStringSync('changed-and-longer');
    expect(verifyTrustedPluginLoadIdentity(resolvedReal, payload), isFalse,
        reason: '文件元数据变化必须拒绝');

    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.pluginManager.setScanDirs([root.path]);
    final p = _Port(m);
    addTearDown(p.close);
    final restored = SessionMemory.restoreMemoryImage(m, {
      'version': SessionMemory.schemaVersion,
      'slots': [
        {'slot': 0, 'path': link.path, 'id': 'inside'},
      ],
    });
    expect(restored, isTrue);
    await m.replaySessionToEngine();
    await Future<void>.delayed(Duration.zero);
    final load = p.sent.firstWhere((c) => c['cmd'] == 'pluginSlotLoad');
    expect(load['path'], resolvedReal);
    expect((load['trusted'] as Map)['resolvedPath'], resolvedReal);
  });

  test('A-10: probe await 后、native 加载前再次复核可信身份', () {
    final src = readRepoSource('lib/engine/audio_isolate.dart');
    final probeAt = src.indexOf('final probe = skipProbe');
    final recheckAt = src.indexOf(
      'verifyTrustedPluginLoadIdentity(path, trustedAfterProbe)',
    );
    final bridgeAt = src.indexOf(
      'final bridgeId = bridgeManager.activeId;',
      recheckAt,
    );
    expect(probeAt, greaterThan(-1));
    expect(recheckAt, greaterThan(probeAt),
        reason: 'probe 的 await 窗口结束后必须再复核一次身份');
    expect(bridgeAt, greaterThan(recheckAt),
        reason: '复核必须发生在桥/本地 native 加载之前');
  });

  test('加载前重新解析并比较文件 ID：symlink 换目标/文件变更均拒绝', () async {
    final root = Directory.systemTemp.createTempSync('auradsp_identity_root_');
    final outside = Directory.systemTemp.createTempSync('auradsp_identity_out_');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
      try {
        outside.deleteSync(recursive: true);
      } catch (_) {}
    });
    final manager = PluginManager(commandSender: (_) {});
    addTearDown(manager.dispose);
    manager.setScanDirs([root.path]);

    final real = File('${root.path}/real.dll')..writeAsStringSync('x');
    final other = File('${root.path}/other.dll')..writeAsStringSync('yy');
    final evil = File('${outside.path}/evil.dll')..writeAsStringSync('zzz');
    final link = Link('${root.path}/plugin.dll');
    try {
      link.createSync(real.path);
    } on FileSystemException catch (e) {
      markTestSkipped('symlink unavailable: $e');
      return;
    }

    final identity = await manager.resolveTrustedPluginSource(link.path);
    expect(identity, isNotNull);
    expect(manager.verifyTrustedPluginSource(link.path, identity!), isTrue);

    // 同根内换目标：仍可信，但文件 ID 不同 → 加载前比较拒绝。
    link.deleteSync();
    link.createSync(other.path);
    expect(await manager.isTrustedPluginSource(link.path), isTrue);
    expect(manager.verifyTrustedPluginSource(link.path, identity), isFalse);

    // 换到根外：信任判定本身拒绝。
    link.deleteSync();
    link.createSync(evil.path);
    expect(await manager.isTrustedPluginSource(link.path), isFalse);
    expect(manager.verifyTrustedPluginSource(link.path, identity), isFalse);

    // 普通文件内容/大小变化：文件 ID 变化。
    final fileId = await manager.resolveTrustedPluginSource(real.path);
    expect(fileId, isNotNull);
    real.writeAsStringSync('changed-and-longer');
    expect(manager.verifyTrustedPluginSource(real.path, fileId!), isFalse);
  });
}
