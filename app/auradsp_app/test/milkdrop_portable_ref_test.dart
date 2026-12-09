// 内置预设可移植引用的回归契约（2026-12-09 定罪）：
// 旧实现把扫描到的内置绝对路径原样持久化，AppImage 每次启动的
// 临时挂载目录都不同，存量路径下次启动必然失效、首启恒报
// Native preset load failed (-3)。此后内置预设一律存
// builtin:<分类相对路径>，启动按本次运行的真实根重新解析；
// 存量死路径按相对尾段愈合。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/features/visualizer/plugins/milkdrop_preset.dart';

String join(String a, String b) =>
    '$a${Platform.pathSeparator}${b.replaceAll('/', Platform.pathSeparator)}';

void main() {
  group('portableRefFor', () {
    test('path under root becomes builtin:<rel>', () {
      final root = join(Directory.systemTemp.path, 'root');
      final p = join(root, '06_aurora/ion_storm.milk');
      expect(
        MilkdropPreset.portableRefFor(p, root),
        'builtin:06_aurora/ion_storm.milk',
      );
    });

    test('path outside root and empty root return null', () {
      expect(
        MilkdropPreset.portableRefFor('/elsewhere/x.milk', '/root'),
        isNull,
      );
      expect(MilkdropPreset.portableRefFor('/root/x.milk', ''), isNull);
    });
  });

  group('builtinRelTail', () {
    test('AppImage mount resources path', () {
      expect(
        MilkdropPreset.builtinRelTail(
          '/tmp/.mount_AuraDSeljDKA/usr/lib/auradsp/resources/milkdrop/'
          '06_aurora/ion_storm.milk',
        ),
        '06_aurora/ion_storm.milk',
      );
    });

    test('staging dir path', () {
      expect(
        MilkdropPreset.builtinRelTail(
          '/home/u/.local/share/auradsp/milkdrop_builtins/01_cosmic/'
          'cosmic_warp.milk',
        ),
        '01_cosmic/cosmic_warp.milk',
      );
    });

    test('windows separators are normalized', () {
      expect(
        MilkdropPreset.builtinRelTail(
          r'C:\Program Files\AuraDSP\resources\milkdrop\01_cosmic\cosmic_warp.milk',
        ),
        '01_cosmic/cosmic_warp.milk',
      );
    });

    test('user milkdrop dir is not a builtin container', () {
      expect(
        MilkdropPreset.builtinRelTail(
          '/home/u/.local/share/auradsp/milkdrop/mine/x.milk',
        ),
        isNull,
      );
      expect(MilkdropPreset.builtinRelTail('/music/presets/x.milk'), isNull);
    });
  });

  group('resolveFilePath + matchesReference', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('pm_ref_test');
      MilkdropPreset.builtinDir = tmp.path;
      File(join(tmp.path, '06_aurora/ion_storm.milk'))
          .createSync(recursive: true);
    });

    tearDown(() {
      MilkdropPreset.builtinDir = null;
      tmp.deleteSync(recursive: true);
    });

    test('portable ref resolves to the staged file', () {
      expect(
        MilkdropPreset.resolveFilePath('builtin:06_aurora/ion_storm.milk'),
        join(tmp.path, '06_aurora/ion_storm.milk'),
      );
    });

    test('matchesReference matches across physical roots', () {
      const scanned = MilkdropPreset(
        name: 'ion_storm',
        filePath: '/bundle/resources/milkdrop/06_aurora/ion_storm.milk',
        isBuiltin: true,
      );
      expect(
        scanned.matchesReference('builtin:06_aurora/ion_storm.milk'),
        isTrue,
      );
      expect(
        scanned.matchesReference(
          '/tmp/.mount_X/resources/milkdrop/06_aurora/ion_storm.milk',
        ),
        isTrue,
      );
      expect(scanned.matchesReference('builtin:06_aurora/other.milk'), isFalse);
      expect(
        scanned.matchesReference('/music/presets/ion_storm.milk'),
        isFalse,
      );
    });

    test('scanMilkdropLibrary marks builtin root presets', () {
      final root = Directory(join(tmp.path, 'libroot'))..createSync();
      File(join(root.path, 'a.milk')).writeAsStringSync('fDecay=0.98\n');
      final userDir = Directory(join(tmp.path, 'userroot'))..createSync();
      File(join(userDir.path, 'b.milk')).writeAsStringSync('fDecay=0.98\n');
      final scan = scanMilkdropLibrary(
        builtin: root.path,
        userDirs: [userDir.path],
      );
      final byName = {for (final p in scan.presets) p.name: p};
      expect(byName['a']!.isBuiltin, isTrue);
      expect(byName['b']!.isBuiltin, isFalse);
    });
  });
}
