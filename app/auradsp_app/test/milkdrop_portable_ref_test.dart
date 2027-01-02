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
      final p = join(root, '01_flow/deep_currents.milk');
      expect(
        MilkdropPreset.portableRefFor(p, root),
        'builtin:01_flow/deep_currents.milk',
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

    test('Android extracted resource pack path', () {
      expect(
        MilkdropPreset.builtinRelTail(
          '/data/user/0/com.auradsp.app/files/auradsp_resources/milkdrop/'
          '01_flow/deep_currents.milk',
        ),
        '01_flow/deep_currents.milk',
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
      File(join(tmp.path, '01_flow/deep_currents.milk'))
          .createSync(recursive: true);
    });

    tearDown(() {
      MilkdropPreset.builtinDir = null;
      tmp.deleteSync(recursive: true);
    });

    test('portable ref resolves to the staged file', () {
      expect(
        MilkdropPreset.resolveFilePath('builtin:01_flow/deep_currents.milk'),
        join(tmp.path, '01_flow/deep_currents.milk'),
      );
    });

    test('越根引用不解析：.. / 绝对 / 盘符 / UNC 原样返回伪路径（APP-28，批 D18）', () {
      // 引用来自可手改的配置与他人分享的预设。根外放一个真实存在的同名
      // 文件，证明不是「碰巧不存在」才没解析到。
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final outside = File(join(tmp.path, '../pm_outside_$stamp.milk'))
        ..createSync(recursive: true);
      try {
        for (final ref in [
          'builtin:../pm_outside_$stamp.milk',
          'builtin:06_aurora/../../pm_outside_$stamp.milk',
          r'builtin:..\pm_outside_$stamp.milk',
          'builtin:/etc/passwd',
          r'builtin:C:\Windows\win.ini',
          r'builtin:\\server\share\x.milk',
          'builtin:./01_flow/deep_currents.milk',
        ]) {
          expect(MilkdropPreset.resolveFilePath(ref), ref,
              reason: '越根引用 $ref 不得被解析成真实路径');
          expect(MilkdropPreset.escapesBuiltinRoot(ref.substring(8)), isTrue,
              reason: ref);
        }
      } finally {
        outside.deleteSync();
      }
    });

    test('根内的正常引用形态不受越根闸影响（APP-28，批 D18）', () {
      for (final id in [
        '01_flow/deep_currents.milk',
        r'01_flow\deep_currents.milk',
        'cosmic_warp',
        'cosmic_warp.milk',
      ]) {
        expect(MilkdropPreset.escapesBuiltinRoot(id), isFalse, reason: id);
      }
      expect(
        MilkdropPreset.resolveFilePath(r'builtin:01_flow\deep_currents.milk'),
        join(tmp.path, '01_flow/deep_currents.milk'),
      );
    });

    test('Android extracted root matches staged builtin ref', () {
      const staged =
          '/data/user/10/com.other/files/auradsp_resources/milkdrop/'
          '01_flow/deep_currents.milk';
      final scanned = MilkdropPreset(
        name: 'deep_currents',
        filePath:
            '/data/user/0/com.auradsp.app/files/auradsp_resources/milkdrop/'
            '01_flow/deep_currents.milk',
        category: '01_flow',
        isBuiltin: true,
      );
      expect(
        scanned.matchesReference('builtin:01_flow/deep_currents.milk'),
        isTrue,
      );
      expect(scanned.matchesReference(staged), isTrue);
      expect(
        scanned.matchesReference('builtin:01_flow/other.milk'),
        isFalse,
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

    test('legacy categorized ref migrates despite a stale old duplicate', () {
      final oldFile = File(join(tmp.path, '01_cosmic/cosmic_warp.milk'))
        ..createSync(recursive: true)
        ..writeAsStringSync('// stale generated copy');
      final currentFile = File(join(tmp.path, '07_particles/cosmic_warp.milk'))
        ..createSync(recursive: true)
        ..writeAsStringSync('// current generated copy');

      const oldRef = 'builtin:01_cosmic/cosmic_warp.milk';
      expect(MilkdropPreset.resolveFilePath(oldRef), currentFile.path);
      expect(oldFile.existsSync(), isTrue, reason: '迁移只读引用，不删除旧脚本');
      expect(oldFile.readAsStringSync(), '// stale generated copy');
      expect(
        MilkdropPreset.resolveFilePath(oldRef),
        currentFile.path,
        reason: '重复解析命中迁移缓存',
      );

      final current = MilkdropPreset(
        name: 'cosmic_warp',
        filePath: currentFile.path,
        isBuiltin: true,
      );
      expect(current.matchesReference(oldRef), isTrue);
    });

    test('intermediate category and backslash ref use the same migration', () {
      final current = File(join(tmp.path, '11_minimal/bio_pulsar.milk'))
        ..createSync(recursive: true);
      final old = File(join(tmp.path, '06_particles/bio_pulsar.milk'))
        ..createSync(recursive: true);
      expect(
        MilkdropPreset.resolveFilePath(r'builtin:06_particles\bio_pulsar.milk'),
        current.path,
      );
      expect(old.existsSync(), isTrue);
    });

    test(
      'ambiguous current names and missing replacements stay conservative',
      () {
        final oldFile = File(join(tmp.path, '01_cosmic/duplicate_name.milk'))
          ..createSync(recursive: true)
          ..writeAsStringSync('// user kept this name');
        File(join(tmp.path, '07_particles/duplicate_name.milk'))
            .createSync(recursive: true);
        File(join(tmp.path, '09_curtain/duplicate_name.milk'))
            .createSync(recursive: true);

        const ref = 'builtin:01_cosmic/duplicate_name.milk';
        expect(
          MilkdropPreset.resolveFilePath(ref),
          ref,
          reason: '旧分类引用有歧义时不得落回旧脚本（旧脚本可能无效/已下架）',
        );
        expect(oldFile.existsSync(), isTrue);

        const discontinued = 'builtin:01_cosmic/removed_preset.milk';
        expect(MilkdropPreset.resolveFilePath(discontinued), discontinued);
        expect(
          File(join(tmp.path, '01_cosmic/removed_preset.milk')).existsSync(),
          isFalse,
        );

        final userPath = join(tmp.path, 'user/01_cosmic/duplicate_name.milk');
        expect(MilkdropPreset.resolveFilePath(userPath), userPath);
      },
    );

    test('scanMilkdropLibrary 隐藏内置根旧分类与旧托管副本，保留用户/当前资产', () {
      final managed = Directory(join(tmp.path, 'managed'))..createSync();
      final userRoot = Directory(join(tmp.path, 'user-library'))..createSync();
      File(join(managed.path, '07_particles/cosmic_warp.milk'))
          .createSync(recursive: true);
      final oldManaged = File(join(managed.path, '01_cosmic/cosmic_warp.milk'))
        ..createSync(recursive: true);
      final unknown = File(join(managed.path, '01_cosmic/my_script.milk'))
        ..createSync(recursive: true);
      final unknownCurrentSameName = File(
        join(managed.path, '07_particles/my_script.milk'),
      )..createSync(recursive: true);
      final discontinued = File(join(managed.path, '06_aurora/ion_storm.milk'))
        ..createSync(recursive: true);
      final ambiguousOld = File(join(managed.path, '02_beat/bio_pulsar.milk'))
        ..createSync(recursive: true);
      final ambiguousCurrentA = File(
        join(managed.path, '11_minimal/bio_pulsar.milk'),
      )..createSync(recursive: true);
      final ambiguousCurrentB = File(
        join(managed.path, '07_particles/bio_pulsar.milk'),
      )..createSync(recursive: true);
      final duplicateOldA = File(
        join(managed.path, '03_neon/shared_old_name.milk'),
      )..createSync(recursive: true);
      final duplicateOldB = File(
        join(managed.path, '10_retro/shared_old_name.milk'),
      )..createSync(recursive: true);
      final uniqueCurrentForDuplicateOld = File(
        join(managed.path, '07_particles/shared_old_name.milk'),
      )..createSync(recursive: true);
      final outsideLegacy = File(
        join(managed.path, 'my_scripts/cosmic_warp.milk'),
      )..createSync(recursive: true);
      final userSameName = File(
        join(userRoot.path, '01_cosmic/cosmic_warp.milk'),
      )..createSync(recursive: true);

      final scan = scanMilkdropLibrary(
        builtin: managed.path,
        userDirs: [userRoot.path],
      );
      final paths = scan.presets.map((p) => p.filePath).toSet();

      // 内置根里的旧顶层分类整目录不展示：它们会与当前分类显示成
      // 同名文件夹，且旧脚本在 projectM 里多半无效/黑屏。
      expect(paths, isNot(contains(oldManaged.path)));
      expect(paths, isNot(contains(unknown.path)));
      expect(paths, isNot(contains(discontinued.path)));
      expect(paths, isNot(contains(ambiguousOld.path)));
      expect(paths, isNot(contains(duplicateOldA.path)));
      expect(paths, isNot(contains(duplicateOldB.path)));
      expect(scan.supersededFiles, containsAll(<String>[
        oldManaged.path,
        unknown.path,
        discontinued.path,
        ambiguousOld.path,
        duplicateOldA.path,
        duplicateOldB.path,
      ]));
      expect(
        paths,
        contains(join(managed.path, '07_particles/cosmic_warp.milk')),
      );
      expect(paths, contains(unknownCurrentSameName.path));
      expect(paths, contains(ambiguousCurrentA.path));
      expect(paths, contains(ambiguousCurrentB.path));
      expect(paths, contains(uniqueCurrentForDuplicateOld.path));
      expect(paths, contains(outsideLegacy.path));
      expect(paths, contains(userSameName.path));
      expect(
        scan.presets
            .firstWhere((p) => p.filePath == userSameName.path)
            .isBuiltin,
        isFalse,
      );

      // 去重只影响展示：旧文件与用户脚本均未被删除或清空。
      for (final file in [
        oldManaged,
        unknown,
        discontinued,
        ambiguousOld,
        duplicateOldA,
        duplicateOldB,
        outsideLegacy,
        userSameName,
      ]) {
        expect(file.existsSync(), isTrue, reason: file.path);
      }
    });

    test('scanMilkdropLibrary 按当前资产清单过滤旧安装残留（含当前分类内旧文件）', () {
      final builtin = Directory(join(tmp.path, 'allow-root'))..createSync();
      final keep = File(join(builtin.path, '01_flow/deep_currents.milk'))
        ..createSync(recursive: true);
      final stale = File(join(builtin.path, '01_flow/smoke_ribbon.milk'))
        ..createSync(recursive: true);
      final scan = scanMilkdropLibrary(
        builtin: builtin.path,
        builtinAllowlist: const ['01_flow/deep_currents.milk'],
      );
      final paths = scan.presets.map((p) => p.filePath).toSet();
      expect(paths, contains(keep.path));
      expect(paths, isNot(contains(stale.path)));
      expect(scan.supersededFiles, contains(stale.path));
      expect(stale.existsSync(), isTrue, reason: '过滤只影响展示，不删磁盘文件');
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

    test('RV22-APP-38 子目录后落盘文件不被负缓存粘住', () async {
      Directory(join(tmp.path, '07_particles')).createSync(recursive: true);
      const ref = 'builtin:01_cosmic/late_arrival.milk';
      // 首次解析：当前分类尚无此文件，旧分类引用保持伪路径且负结果进缓存。
      expect(
        MilkdropPreset.resolveFilePath(ref),
        ref,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // 文件后落盘到分类子目录：只更新子目录 mtime，根 mtime 不变。
      final landed = File(join(tmp.path, '07_particles/late_arrival.milk'))
        ..createSync(recursive: true);
      expect(
        MilkdropPreset.resolveFilePath(ref),
        landed.path,
        reason: '子目录变化必须使解析缓存失效',
      );
    });

    test('RV22-APP-38 换根清 metadataCache，旧根对象不串根', () {
      const ref = 'builtin:07_particles/串根探针.milk';
      MilkdropPreset.remember(
        const MilkdropPreset(name: 'OldRootName', filePath: ref),
      );
      expect(MilkdropPreset.lightweight(ref).name, 'OldRootName');
      final other = Directory.systemTemp.createTempSync('pm_ref_other');
      addTearDown(() {
        try {
          other.deleteSync(recursive: true);
        } catch (_) {}
      });
      MilkdropPreset.builtinDir = other.path;
      expect(
        MilkdropPreset.lightweight(ref).name,
        isNot('OldRootName'),
        reason: 'builtinDir setter 必须同步清 _metadataCache',
      );
    });

    test('presetStem 支持 builtin 伪路径与 Windows 分隔符', () {
      expect(
        MilkdropPreset.presetStem('builtin:07_particles/串根探针.milk'),
        '串根探针',
      );
      expect(MilkdropPreset.presetStem(r'C:\presets\foo.milkdrop'), 'foo');
      expect(
        MilkdropPreset.presetStem('builtin:cosmic_warp'),
        'builtin:cosmic_warp',
      );
    });
  });
}
