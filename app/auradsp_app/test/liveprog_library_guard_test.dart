import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/selection/resource_library.dart';
import 'package:auradsp_app/features/liveprog/liveprog_library.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('lp_lib_');
    ConfigManager.baseDirOverride = tmp.path;
  });
  tearDown(() {
    ConfigManager.baseDirOverride = null;
    tmp.deleteSync(recursive: true);
  });

  test('APP2-66 save 目标目录不存在不静默回退', () {
    final missing = '${tmp.path}/nope';
    expect(LiveprogLibrary.save('a.eel', '@init\nx=1;', missing), isFalse);
    expect(File('${LiveprogLibrary.dir}/a.eel').existsSync(), isFalse);
  });

  test('APP2-66 保留名/尾随点拒绝，大写扩展名不双拼', () {
    expect(LiveprogLibrary.save('CON.eel', 'x', tmp.path), isFalse);
    expect(LiveprogLibrary.save('a.eel.', 'x', tmp.path), isFalse);
    expect(LiveprogLibrary.normalizeScriptName('X.EEL'), 'X.EEL');
    expect(LiveprogLibrary.normalizeScriptName('y'), 'y.eel');
    expect(LiveprogLibrary.normalizeScriptName('  '), isNull);
  });

  test('APP2-64 rename 无扩展名自动补旧扩展名', () {
    final old = File('${tmp.path}/a.eel')..writeAsStringSync('@init\nx=1;');
    expect(LiveprogLibrary.renamePath(old.path, 'b', [tmp.path]), isTrue);
    expect(File('${tmp.path}/b.eel').existsSync(), isTrue);
    expect(old.existsSync(), isFalse);
  });

  test('APP2-57 符号链接指向库外时删除被拒', () {
    if (Platform.isWindows) return;
    final outside = File('${tmp.path}/outside.eel')
      ..writeAsStringSync('@init\nx=1;');
    final lib = Directory('${tmp.path}/lib')..createSync();
    final link = Link('${lib.path}/link.eel')..createSync(outside.path);
    expect(LiveprogLibrary.deletePath(link.path, [lib.path]), isFalse);
    expect(outside.existsSync(), isTrue);
  });

  group('DDC/卷积通用资源库', () {
    ResourceLibrarySpec spec({
      String? builtinDir,
      List<String> fallbackDirs = const [],
      int maxFileBytes = 64 * 1024 * 1024,
    }) => ResourceLibrarySpec(
      kind: 'ddc_test',
      extensions: const ['.vdc'],
      builtinDir: builtinDir,
      fallbackDirs: fallbackDirs,
      maxFileBytes: maxFileBytes,
    );

    test('扫描根目录文件与一级品牌/分类子目录（不只看根层）', () {
      final root = Directory('${tmp.path}/ddc')..createSync();
      File('${root.path}/root.vdc').writeAsBytesSync([1]);
      File('${root.path}/MOONDROP/brand.vdc').createSync(recursive: true);
      File('${root.path}/MOONDROP/brand.vdc').writeAsBytesSync([1]);
      File('${root.path}/MOONDROP/deep/nested.vdc').createSync(recursive: true);
      File('${root.path}/MOONDROP/deep/nested.vdc').writeAsBytesSync([1]);

      final entries = ResourceLibrary.scan(spec(builtinDir: root.path));
      expect(
        entries.map((e) => e.path),
        containsAll([endsWith('root.vdc'), endsWith('brand.vdc')]),
      );
      expect(entries.any((e) => e.path.endsWith('nested.vdc')), isFalse);
      expect(
        entries.firstWhere((e) => e.path.endsWith('brand.vdc')).group,
        'MOONDROP',
      );
    });

    test('上限使用 FileGate 配置换算，不再固定 4MiB', () {
      expect(ResourceLimits.fileGateBytes(64), 64 * 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(8), 8 * 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(0), 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(99999), 4096 * 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(null), 64 * 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(double.nan), 64 * 1024 * 1024);

      final root = Directory('${tmp.path}/big')..createSync();
      final f = File('${root.path}/big.vdc')
        ..writeAsBytesSync(List<int>.filled(5 * 1024 * 1024, 1));
      expect(f.lengthSync(), greaterThan(4 * 1024 * 1024));
      final entries = ResourceLibrary.scan(
        spec(
          builtinDir: root.path,
          maxFileBytes: ResourceLimits.fileGateBytes(64),
        ),
      );
      expect(
        entries.single.path,
        ResourceLibrary.normalizeDirsForTesting([f.path]).single,
      );
    });

    test('盘符根与 UNC 根保留，普通目录只去尾分隔符', () {
      final sep = Platform.pathSeparator;
      if (Platform.isWindows) {
        final normalized = ResourceLibrary.normalizeDirsForTesting([
          'C:\\',
          'D:/',
          '\\\\server\\share\\',
          'C:\\models\\ddc\\',
        ]);
        expect(normalized, contains('C:\\'));
        expect(normalized, contains('D:\\'));
        expect(normalized, contains('\\\\server\\share\\'));
        expect(normalized, contains('C:\\models\\ddc'));
      } else {
        final normalized = ResourceLibrary.normalizeDirsForTesting([
          '/',
          '/srv/IR$sep',
        ]);
        expect(normalized, contains('/'));
        expect(normalized, contains('/srv/IR'));
      }
    });

    test('路径去重与删除复用平台大小写键，Linux 不误删仅大小写不同目录', () {
      if (!Platform.isWindows) {
        final normalized = ResourceLibrary.normalizeDirsForTesting(const [
          '/srv/IR',
          '/srv/ir',
        ]);
        expect(normalized, ['/srv/IR', '/srv/ir']);
      } else {
        final normalized = ResourceLibrary.normalizeDirsForTesting([
          'C:\\IR',
          'c:\\ir\\',
        ]);
        expect(normalized, hasLength(1));
      }
      expect(
        PlatformProfile.pathKey('/IR'),
        Platform.isWindows ? '/ir' : '/IR',
      );

      if (!Platform.isWindows) {
        final s = spec();
        final file = File(
          '${ConfigManager.dataPath('library_dirs')}.${s.kind}.json',
        );
        file.parent.createSync(recursive: true);
        file.writeAsStringSync('["/srv/IR","/srv/ir"]');
        expect(
          ResourceLibrary.removeDir(s, '/srv/IR'),
          ResourceDirMutation.changed,
        );
        expect(ResourceLibrary.customDirs(s), ['/srv/ir']);
      }
    });

    test('添加/删除只有落盘成功才返回 changed', () {
      final root = Directory('${tmp.path}/user')..createSync();
      final s = spec();
      expect(ResourceLibrary.addDir(s, root.path), ResourceDirMutation.changed);
      expect(
        ResourceLibrary.addDir(s, root.path),
        ResourceDirMutation.unchanged,
      );
      final normalizedRoot = ResourceLibrary.normalizeDirsForTesting([
        root.path,
      ]).single;
      expect(ResourceLibrary.customDirs(s), [normalizedRoot]);
      expect(
        ResourceLibrary.removeDir(s, root.path),
        ResourceDirMutation.changed,
      );
      expect(ResourceLibrary.customDirs(s), isEmpty);
    });

    test('写盘失败返回 failed，不伪报添加/删除成功', () {
      final root = Directory('${tmp.path}/user2')..createSync();
      final s = spec();
      final jsonPath =
          '${ConfigManager.dataPath('library_dirs')}'
          '.${s.kind}.json';
      final tmpPath = '$jsonPath.tmp';
      final tmpBlocker = Directory(tmpPath);

      // tmp 路径是目录：DocumentStore 无法写临时文件并返回 false。
      tmpBlocker.createSync(recursive: true);
      expect(ResourceLibrary.addDir(s, root.path), ResourceDirMutation.failed);
      if (tmpBlocker.existsSync()) tmpBlocker.deleteSync(recursive: true);

      expect(ResourceLibrary.addDir(s, root.path), ResourceDirMutation.changed);
      tmpBlocker.createSync();
      expect(
        ResourceLibrary.removeDir(s, root.path),
        ResourceDirMutation.failed,
      );
      // 旧 JSON 仍在，UI 重扫不会误报删除已持久化。
      expect(
        ResourceLibrary.customDirs(s),
        ResourceLibrary.normalizeDirsForTesting([root.path]),
      );
      if (tmpBlocker.existsSync()) tmpBlocker.deleteSync(recursive: true);
      expect(
        ResourceLibrary.removeDir(s, root.path),
        ResourceDirMutation.changed,
      );
    });

    test('定位器回退目录只读且不重复扫描', () {
      final registered = Directory('${tmp.path}/registered')..createSync();
      final fallback = Directory('${tmp.path}/fallback')..createSync();
      File('${fallback.path}/old.vdc').writeAsBytesSync([1]);
      final s = spec(
        builtinDir: registered.path,
        fallbackDirs: [fallback.path],
      );
      expect(
        ResourceLibrary.readonlyDirs(s),
        ResourceLibrary.normalizeDirsForTesting([
          registered.path,
          fallback.path,
        ]),
      );
      expect(
        ResourceLibrary.removeDir(s, fallback.path),
        ResourceDirMutation.builtin,
      );
      final entries = ResourceLibrary.scan(s);
      expect(entries.single.isFallback, isTrue);
      expect(entries.single.isBuiltin, isFalse);
    });
  });
}
