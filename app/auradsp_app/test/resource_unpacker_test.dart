// resource_unpacker_test.dart — Android M-A2 资源解包逻辑回归（无需设备）。
//
// 覆盖：无资源根时跳过、首解成功写登记与版本戳、二次启动短路、
// 解包抛错/结构不全时清版本戳以便下次重试、登记文件路径口径正确。
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/io/resource_unpacker.dart';
import 'package:flutter_test/flutter_test.dart';

/// 在目标目录伪造一份"解包结果"，模拟原生侧写出。
///
/// 原生 ResourceBridge 是"先解到 .tmp，成功后整体替换目标目录"，所以这里
/// 也必须先清空目标目录，否则残留文件会让"结构不全"的场景失真。
void _writeFakeTree(String dest, {List<String>? kinds, int filesPerKind = 1}) {
  final existing = Directory(dest);
  if (existing.existsSync()) existing.deleteSync(recursive: true);
  final root = existing..createSync(recursive: true);
  for (final kind in kinds ?? kResourceRequiredKinds) {
    final dir = Directory('${root.path}${Platform.pathSeparator}$kind')
      ..createSync(recursive: true);
    for (var i = 0; i < filesPerKind; i++) {
      File('${dir.path}${Platform.pathSeparator}f$i.dat').writeAsStringSync('x');
    }
  }
}

final class _FakeChannel implements ResourceUnpackChannel {
  _FakeChannel(this.onUnpack);

  final void Function(String destDir) onUnpack;
  int calls = 0;
  List<String>? lastAssets;

  @override
  Future<int> unpack(List<String> assets, String destDir) async {
    calls++;
    lastAssets = assets;
    onUnpack(destDir);
    return 1;
  }
}

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('aura_res_test'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('未注入资源根时跳过（桌面端路径）', () async {
    final fake = _FakeChannel((_) => fail('不应调用解包通道'));
    final r = await ResourceUnpacker.ensureUnpacked(rootDir: '', channel: fake);
    expect(r.status, ResourceUnpackStatus.skipped);
    expect(r.ok, isTrue);
    expect(fake.calls, 0);
  });

  test('首次解包写入登记文件与版本戳', () async {
    final rootPath = '${tmp.path}${Platform.pathSeparator}auradsp_resources';
    final fake = _FakeChannel((dest) => _writeFakeTree(dest));

    final r = await ResourceUnpacker.ensureUnpacked(rootDir: rootPath, channel: fake);

    expect(r.status, ResourceUnpackStatus.unpacked);
    expect(fake.calls, 1);
    expect(fake.lastAssets, kResourcePackAssets);

    final registry = File('$rootPath${Platform.pathSeparator}$kResourceRegistryFileName');
    expect(registry.existsSync(), isTrue, reason: '必须写 builtin_dirs.json');

    final decoded = jsonDecode(registry.readAsStringSync()) as Map<String, dynamic>;
    expect(decoded['version'], 1);
    final dirs = (decoded['dirs'] as List).cast<Map<String, dynamic>>();
    expect(dirs.map((d) => d['kind']).toSet(), kResourceRequiredKinds.toSet());
    // rel 必须以资源根目录名开头：BuiltinDirs 用 parent(resRoot) + rel 解析
    for (final d in dirs) {
      expect(d['rel'], startsWith('auradsp_resources/'));
    }

    final stamp = File('$rootPath${Platform.pathSeparator}$kResourceStampFileName');
    expect(stamp.readAsStringSync().trim(), '$kResourceBundleVersion');
  });

  test('二次启动短路，不重复解包', () async {
    final rootPath = '${tmp.path}${Platform.pathSeparator}auradsp_resources';
    final fake = _FakeChannel((dest) => _writeFakeTree(dest));
    await ResourceUnpacker.ensureUnpacked(rootDir: rootPath, channel: fake);

    final second = await ResourceUnpacker.ensureUnpacked(rootDir: rootPath, channel: fake);
    expect(second.status, ResourceUnpackStatus.alreadyCurrent);
    expect(fake.calls, 1, reason: '版本一致且结构完整时不得重复解包');
  });

  test('版本戳存在但目录被清空时重新解包', () async {
    final rootPath = '${tmp.path}${Platform.pathSeparator}auradsp_resources';
    final fake = _FakeChannel((dest) => _writeFakeTree(dest));
    await ResourceUnpacker.ensureUnpacked(rootDir: rootPath, channel: fake);

    // 模拟用户清缓存只删了内容、留下版本戳
    Directory('$rootPath${Platform.pathSeparator}ddc').deleteSync(recursive: true);

    final again = await ResourceUnpacker.ensureUnpacked(rootDir: rootPath, channel: fake);
    expect(again.status, ResourceUnpackStatus.unpacked);
    expect(fake.calls, 2);
  });

  test('解包抛错时不写版本戳，返回 failed', () async {
    final rootPath = '${tmp.path}${Platform.pathSeparator}auradsp_resources';
    final fake = _FakeChannel((_) => throw StateError('boom'));

    final r = await ResourceUnpacker.ensureUnpacked(rootDir: rootPath, channel: fake);

    expect(r.status, ResourceUnpackStatus.failed);
    expect(r.ok, isFalse);
    expect(File('$rootPath${Platform.pathSeparator}$kResourceStampFileName').existsSync(),
        isFalse);
  });

  test('结构不全（缺 ddc）时清版本戳以便下次重试', () async {
    final rootPath = '${tmp.path}${Platform.pathSeparator}auradsp_resources';
    // 先造一份完整的，让版本戳就位
    final good = _FakeChannel((dest) => _writeFakeTree(dest));
    await ResourceUnpacker.ensureUnpacked(rootDir: rootPath, channel: good);
    expect(File('$rootPath${Platform.pathSeparator}$kResourceStampFileName').existsSync(), isTrue);

    // 再强制解一份缺 ddc 的
    final broken = _FakeChannel(
      (dest) => _writeFakeTree(
        dest,
        kinds: kResourceRequiredKinds.where((k) => k != 'ddc').toList(),
      ),
    );
    final r = await ResourceUnpacker.ensureUnpacked(
      rootDir: rootPath,
      channel: broken,
      force: true,
    );

    expect(r.status, ResourceUnpackStatus.failed);
    expect('${r.error}', contains('ddc'));
    expect(File('$rootPath${Platform.pathSeparator}$kResourceStampFileName').existsSync(),
        isFalse,
        reason: '结构不完整必须清版本戳，否则下次启动会误判为已就绪');
  });

  test('登记文件相对路径可被 BuiltinDirs 口径还原', () {
    final json = ResourceUnpacker.registryJsonFor('auradsp_resources');
    final dirs = ((jsonDecode(json) as Map)['dirs'] as List).cast<Map<String, dynamic>>();
    final convolver = dirs.firstWhere((d) => d['kind'] == 'convolver');
    // BuiltinDirs: baseRoot = parent(resRoot)，最终路径 = baseRoot/rel
    expect(convolver['rel'], 'auradsp_resources/convolver');
  });
}
