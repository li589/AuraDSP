/*
 * plugin_trusted_load_test.dart — A-10（2026-12-28）
 *
 * 覆盖：
 *   - 目录型 .vst3 bundle 的信任身份包含内层二进制（与 native 解析同口径）；
 *   - 内层二进制被替换/缺失时加载侧复核拒绝；
 *   - trustedSourcePayload 携带二进制身份字段；
 *   - probePluginWith 可信探针路径把身份结构传给 native 并保留扩容阶梯。
 */
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';

void _writeCStr(Pointer<Uint8> p, int cap, String s) {
  final bytes = utf8.encode(s);
  expect(bytes.length + 1, lessThanOrEqualTo(cap));
  p.asTypedList(bytes.length + 1).setAll(0, [...bytes, 0]);
}

void main() {
  test('目录型 bundle 身份包含内层二进制，替换/缺失均拒绝', () async {
    final root = Directory.systemTemp.createTempSync('auradsp_trust_bundle_');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });
    final manager = PluginManager(commandSender: (_) {});
    addTearDown(manager.dispose);
    manager.setScanDirs([root.path]);

    final arch = PlatformProfile.isWindows ? 'x86_64-win' : 'x86_64-linux';
    final bundle = Directory('${root.path}${Platform.pathSeparator}Bundle.vst3')
      ..createSync();
    final innerDir = Directory(
      '${bundle.path}${Platform.pathSeparator}Contents'
      '${Platform.pathSeparator}$arch',
    )..createSync(recursive: true);
    final inner = File(
      '${innerDir.path}${Platform.pathSeparator}Bundle.vst3',
    )..writeAsStringSync('aaa');
    File(
      '${innerDir.path}${Platform.pathSeparator}Other.vst3',
    ).writeAsStringSync('bbb');

    final identity = await manager.resolveTrustedPluginSource(bundle.path);
    expect(identity, isNotNull);
    expect(identity!.binaryPath, inner.path,
        reason: '与 native 同口径：优先与 bundle 同名 stem 的内层二进制');
    expect(identity.binarySize, 3);
    final payload = manager.trustedSourcePayload(identity);
    expect(payload['binaryPath'], inner.path);
    expect(payload['binarySize'], 3);
    expect(payload['binaryModifiedUs'], isA<int>());
    expect(payload['binaryChangedUs'], isA<int>());
    expect(payload['binaryMode'], isA<int>());
    expect(verifyTrustedPluginLoadIdentity(bundle.path, payload), isTrue);
    expect(manager.verifyTrustedPluginSource(bundle.path, identity), isTrue);

    inner.writeAsStringSync('changed-and-longer');
    expect(verifyTrustedPluginLoadIdentity(bundle.path, payload), isFalse,
        reason: '内层二进制被替换后加载侧复核必须拒绝');
    expect(manager.verifyTrustedPluginSource(bundle.path, identity), isFalse);

    final empty = Directory('${root.path}${Platform.pathSeparator}Empty.vst3')
      ..createSync();
    final emptyId = await manager.resolveTrustedPluginSource(empty.path);
    expect(emptyId, isNotNull);
    expect(emptyId!.binaryPath, isEmpty);
    final emptyPayload = manager.trustedSourcePayload(emptyId);
    expect(verifyTrustedPluginLoadIdentity(empty.path, emptyPayload), isFalse,
        reason: '目录型 bundle 无可加载二进制时可信加载必须失败关闭');
  });

  test('probePluginWith 可信探针路径传递身份并保留扩容阶梯', () {
    final payload = <String, Object?>{
      'resolvedPath': r'D:\plugins\Foo.vst3',
      'binaryPath': r'D:\plugins\Foo.vst3\Contents\x86_64-win\Foo.vst3',
      'isDirectory': true,
      'size': 12288,
      'modifiedUs': 111,
      'changedUs': 222,
      'mode': 16895,
      'binarySize': 333,
      'binaryModifiedUs': 444,
      'binaryChangedUs': 555,
      'binaryMode': 33206,
    };
    var calls = 0;
    final caps = <int>[];
    int trustedProbe(
      Pointer<Void> h,
      Pointer<Utf8> path,
      Pointer<AuradspPluginTrustedIdentity> trusted,
      Pointer<Uint8> out,
      int outCap,
      Pointer<Uint8> err,
      int errCap,
    ) {
      calls++;
      caps.add(outCap);
      expect(trusted.ref.resolvedPath.toDartString(), payload['resolvedPath']);
      expect(trusted.ref.binaryPath.toDartString(), payload['binaryPath']);
      expect(trusted.ref.isDirectory, 1);
      expect(trusted.ref.size, 12288);
      expect(trusted.ref.modifiedUs, 111);
      expect(trusted.ref.changedUs, 222);
      expect(trusted.ref.mode, 16895);
      expect(trusted.ref.binarySize, 333);
      expect(trusted.ref.binaryModifiedUs, 444);
      expect(trusted.ref.binaryChangedUs, 555);
      expect(trusted.ref.binaryMode, 33206);
      final json = jsonEncode([
        {'id': 'x', 'name': 'X', 'path': path.toDartString()},
      ]);
      final bytes = utf8.encode(json);
      if (bytes.length + 1 > outCap) {
        _writeCStr(err, errCap, 'buffer-too-small');
        return 0;
      }
      _writeCStr(out, outCap, json);
      _writeCStr(err, errCap, '');
      return 1;
    }

    int untrusted(
      Pointer<Void> h,
      Pointer<Utf8> path,
      Pointer<Uint8> out,
      int outCap,
      Pointer<Uint8> err,
      int errCap,
    ) {
      fail('可信路径不得调用无信任探针');
    }
    final r = probePluginWith(
      untrusted,
      nullptr,
      payload['binaryPath'] as String,
      trustedProbe: trustedProbe,
      trusted: payload,
    );
    expect(r.ok, isTrue, reason: r.err);
    expect(r.plugins.length, 1);
    expect(calls, 1);
    expect(caps, [64 * 1024]);
  });
}
