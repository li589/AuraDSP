// MilkDrop 库：命名与目录扫描的行为契约。
//
// 这两件事是 P1 的地基，也是用户报的"下拉名字与底栏不一致"的直接来源：
// 显示名必须只有一个裁决点，目录扫描必须限深限量（否则打开菜单会卡）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/features/visualizer/plugins/milkdrop_library.dart';
import 'package:auradsp_app/features/visualizer/plugins/milkdrop_preset.dart';

void main() {
  group('MilkdropLibrary.displayName', () {
    test('prefers the name declared inside the preset', () {
      expect(
        MilkdropLibrary.displayName('a/b/pulsar.milk', declared: 'Bio Pulsar'),
        'Bio Pulsar',
      );
    });

    test('falls back to the file stem when nothing is declared', () {
      expect(MilkdropLibrary.displayName('a/b/pulsar.milk'), 'pulsar');
      expect(MilkdropLibrary.displayName('neon.milkdrop'), 'neon');
    });

    test('ignores a blank declaration instead of showing whitespace', () {
      expect(
        MilkdropLibrary.displayName('x/vortex.milk', declared: '   '),
        'vortex',
      );
    });

    test('never leaks directories into the label', () {
      expect(MilkdropLibrary.displayName('deep/er/cosmic.milk'), 'cosmic');
    });
  });

  group('MilkdropLibrary.labelFor', () {
    test('resolves a builtin pseudo-path through the registry', () {
      final presets = [
        const MilkdropPreset(
          name: 'Cosmic Warp',
          filePath: 'builtin:cosmic_warp',
        ),
      ];
      expect(
        MilkdropLibrary.labelFor('builtin:cosmic_warp', presets),
        'Cosmic Warp',
      );
    });

    test('falls back to the file stem outside the registry', () {
      expect(MilkdropLibrary.labelFor('/x/y/neon.milkdrop', const []), 'neon');
    });

    test('empty path yields an empty label', () {
      expect(MilkdropLibrary.labelFor(null, const []), '');
    });

    test('legacy builtin id still resolves after the library scan', () {
      // 全量替换后列表里是真实文件路径，旧会话的 builtin:id 仍须显示
      // 声明名，而不是把伪路径原样上屏。
      expect(
        MilkdropLibrary.labelFor('builtin:bio_pulsar', const []),
        'Bio Pulsar',
      );
    });
  });

  group('MilkdropLibrary.prettyFolderLabel', () {
    test('strips ordering prefixes and title-cases words', () {
      expect(MilkdropLibrary.prettyFolderLabel('01_cosmic'), 'Cosmic');
      expect(
        MilkdropLibrary.prettyFolderLabel('05_fluid_smoke'),
        'Fluid Smoke',
      );
      expect(MilkdropLibrary.prettyFolderLabel('Ambient'), 'Ambient');
      expect(
        MilkdropLibrary.prettyFolderLabel('01_cosmic/deep_space'),
        'Cosmic / Deep Space',
      );
    });
  });

  group('MilkdropPresetScanner', () {
    test('imports flat, categorized and single-file layouts', () {
      final root = Directory.systemTemp.createTempSync('auradsp_milk_scan_');
      addTearDown(() => root.deleteSync(recursive: true));
      File('${root.path}${Platform.pathSeparator}flat.milk')
          .writeAsStringSync('[preset00]\nfDecay=0.97\n');
      final cosmic = Directory('${root.path}${Platform.pathSeparator}01_cosmic')
        ..createSync();
      final deep = Directory('${cosmic.path}${Platform.pathSeparator}deep')
        ..createSync();
      final nested = File(
        '${deep.path}${Platform.pathSeparator}nested.milkdrop',
      )..writeAsStringSync('[preset00]\nfDecay=0.95\n');

      final presets = MilkdropPresetScanner.scanDirectory(root.path);
      expect(presets.map((p) => p.name), containsAll(['flat', 'nested']));
      expect(presets.firstWhere((p) => p.name == 'flat').category, '');
      expect(
        presets.firstWhere((p) => p.name == 'nested').category,
        '01_cosmic/deep',
      );

      // 单文件路径也可直接扫描（"xxx.milk" 导入模式）。
      final single = MilkdropPresetScanner.scanDirectory(nested.path);
      expect(single, hasLength(1));
      expect(single.single.name, 'nested');
      expect(single.single.decay, closeTo(0.95, 1e-9));
    });

    test('user import uses subfolder names, else the selected folder name',
        () {
      final root = Directory.systemTemp.createTempSync('auradsp_milk_user_');
      addTearDown(() => root.deleteSync(recursive: true));
      final sep = Platform.pathSeparator;
      final chill = Directory('${root.path}${sep}Chill')..createSync();
      File('${chill.path}${sep}soft.milk')
          .writeAsStringSync('[preset00]\nfDecay=0.9\n');
      File('${root.path}${sep}flat.milk')
          .writeAsStringSync('[preset00]\nfDecay=0.9\n');

      final presets = MilkdropPresetScanner.scanUserDirectory(root.path);
      final rootName = root.path.split(sep).where((s) => s.isNotEmpty).last;
      // 子文件夹脚本用子文件夹名；根下扁平脚本用选中的文件夹名。
      expect(presets.firstWhere((p) => p.name == 'soft').category, 'Chill');
      expect(
        presets.firstWhere((p) => p.name == 'flat').category,
        rootName,
      );
      expect(presets.every((p) => !p.isLooseFile), isTrue);
    });

    test('a directly imported .milk is tagged as the loose Common category',
        () {
      final root = Directory.systemTemp.createTempSync('auradsp_milk_file_');
      addTearDown(() => root.deleteSync(recursive: true));
      final file = File('${root.path}${Platform.pathSeparator}single.milk')
        ..writeAsStringSync('[preset00]\nfDecay=0.9\n');

      final presets = MilkdropPresetScanner.scanUserDirectory(file.path);
      expect(presets, hasLength(1));
      expect(presets.single.category, MilkdropPreset.looseCategory);
      expect(presets.single.isLooseFile, isTrue);
    });
  });

  group('MilkdropLibrary.scan', () {
    /// 用内存目录树代替真实 IO：扫描逻辑是纯函数，不该为了测试去建文件。
    MilkdropLister tree(Map<String, List<String>> layout) {
      return (dir) {
        final names = layout[dir] ?? const <String>[];
        return [
          for (final n in names)
            MilkdropDirItem(
              name: n,
              isDirectory: layout.containsKey('$dir/$n'),
            ),
        ];
      };
    }

    test('folders before presets, both sorted, non-presets ignored', () {
      final list = tree({
        'root': ['zeta.milk', 'alpha.milk', 'notes.txt', 'Sub'],
        'root/Sub': ['b.milkdrop'],
      });
      final folder = MilkdropLibrary.scanFolder(
        root: 'root',
        label: '内置',
        builtin: true,
        list: list,
      );
      expect(folder.folders.map((f) => f.label), ['Sub']);
      expect(folder.presets.map((p) => p.displayName), ['alpha', 'zeta']);
      expect(folder.presets.first.relPath, 'alpha.milk');
      expect(folder.folders.single.presets.single.relPath, 'Sub/b.milkdrop');
    });

    test('two folder levels are scanned, a third is not entered', () {
      final list = tree({
        'root': ['A'],
        'root/A': ['B', 'lvl1.milk'],
        'root/A/B': ['C', 'lvl2.milk'],
        'root/A/B/C': ['tooDeep.milk'],
      });
      final folder = MilkdropLibrary.scanFolder(
        root: 'root',
        label: '内置',
        builtin: true,
        list: list,
      );
      final level1 = folder.folders.single;
      expect(level1.label, 'A');
      expect(level1.presets.map((p) => p.displayName), ['lvl1']);
      final level2 = level1.folders.single;
      expect(level2.label, 'B');
      expect(level2.presets.map((p) => p.displayName), ['lvl2']);
      expect(level2.presets.single.relPath, 'A/B/lvl2.milk');
      expect(level2.folders, isEmpty, reason: '第三层不进入选择器');
    });

    test('a folder with no presets is dropped instead of shown empty', () {
      final list = tree({
        'root': ['Empty'],
        'root/Empty': [],
      });
      final folder = MilkdropLibrary.scanFolder(
        root: 'root',
        label: '内置',
        builtin: true,
        list: list,
      );
      expect(folder.folders, isEmpty);
    });

    test('a single directory is capped', () {
      final list = tree({
        'root': [for (var i = 0; i < 260; i++) 'p$i.milk'],
      });
      final folder = MilkdropLibrary.scanFolder(
        root: 'root',
        label: '内置',
        builtin: true,
        list: list,
      );
      expect(folder.presets.length, MilkdropLibrary.maxPerDir);
    });
  });
}
