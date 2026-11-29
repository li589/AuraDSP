// MilkDrop 库：命名与目录扫描的行为契约。
//
// 这两件事是 P1 的地基，也是用户报的"下拉名字与底栏不一致"的直接来源：
// 显示名必须只有一个裁决点，目录扫描必须限深限量（否则打开菜单会卡）。
import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/features/visualizer/plugins/milkdrop_library.dart';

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
}
