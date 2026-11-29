// 根目录装载的契约：内置只读在前、用户目录可删在后、空目录不出现。
import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/features/visualizer/plugins/milkdrop_library.dart';
import 'package:auradsp_app/features/visualizer/plugins/milkdrop_roots.dart';

MilkdropLister fakeTree(Map<String, List<String>> layout) {
  return (dir) => [
        for (final n in layout[dir] ?? const <String>[])
          MilkdropDirItem(name: n, isDirectory: layout.containsKey('$dir/$n')),
      ];
}

void main() {
  test('builtin root comes first and stays read-only', () {
    final roots = MilkdropRoots.build(
      builtinDir: '/app/milkdrop',
      userDirs: const [],
      lister: fakeTree({
        '/app/milkdrop': ['a.milk'],
      }),
    );
    expect(roots.single.label, MilkdropRoots.builtinLabel);
    expect(roots.single.builtin, isTrue);
    expect(roots.single.presets.single.displayName, 'a');
  });

  test('user roots are removable and labelled by folder name', () {
    final roots = MilkdropRoots.build(
      builtinDir: null,
      userDirs: const ['/home/me/my visuals'],
      lister: fakeTree({
        '/home/me/my visuals': ['b.milkdrop'],
      }),
    );
    expect(roots.single.builtin, isFalse);
    expect(roots.single.label, 'my visuals');
    expect(roots.single.presets.single.displayName, 'b');
  });

  test('empty or duplicate directories are dropped', () {
    final roots = MilkdropRoots.build(
      builtinDir: '/empty',
      userDirs: const ['  ', '/empty', '/empty', '/ok'],
      lister: fakeTree({
        '/empty': <String>[],
        '/ok': ['c.milk'],
      }),
    );
    expect(roots.map((r) => r.path), ['/ok']);
  });
}
