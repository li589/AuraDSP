// MilkDrop 库：命名与目录扫描的行为契约。
//
// 这两件事是 P1 的地基，也是用户报的"下拉名字与底栏不一致"的直接来源：
// 显示名必须只有一个裁决点，目录扫描必须限深限量（否则打开菜单会卡）。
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
        const MilkdropPreset(name: 'Cosmic Warp', filePath: 'builtin:cosmic_warp'),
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
