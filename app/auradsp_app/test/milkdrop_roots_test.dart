// 根目录装载的契约：内置只读在前、用户目录可删在后、空目录不出现。
import 'dart:io';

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

  test('VIZ-5: a throwing lister degrades to empty instead of escaping', () {
    // 目录在 exists 检查后被删/被换、或无读权限时，真实 lister 的
    // listSync 会抛 FileSystemException。此前异常直接穿透
    // build/resolveBuiltinDir，对话框与抽屉打开即崩；且首个候选
    // 抛错会短路 resolveBuiltinDir 的后续候选回退。
    List<MilkdropDirItem> throwing(String dir) =>
        throw FileSystemException('simulated unreadable', dir);

    expect(
      MilkdropRoots.build(
        builtinDir: '/gone',
        userDirs: const ['/alsogone'],
        lister: throwing,
      ),
      isEmpty,
    );
    expect(
      MilkdropRoots.resolveBuiltinDir(
        exeDir: '/gone',
        fallback: '/alsogone',
        lister: throwing,
      ),
      isNull,
    );
  });

  test('VIZ-5: resolveBuiltinDir falls back past an unreadable candidate',
      () {
    List<MilkdropDirItem> flaky(String dir) {
      // resolveBuiltinDir 用 Platform.pathSeparator 拼候选路径，
      // Windows 下是反斜杠——先归一再比对，避免测试被分隔符绊倒。
      final norm = dir.replaceAll('\\', '/');
      if (norm.contains('gone')) {
        throw FileSystemException('simulated unreadable', dir);
      }
      return fakeTree({
        '/ok/resources/milkdrop': ['a.milk'],
      })(norm);
    }

    // 首候选（manifest）抛错时应继续尝试 exeDir 候选并命中。
    // 返回值是被测函数以 Platform.pathSeparator 拼出的候选原串。
    final resolved = MilkdropRoots.resolveBuiltinDir(
      manifestDir: '/gone',
      exeDir: '/ok',
      lister: flaky,
    );
    expect(
      resolved,
      ['/ok', 'resources', 'milkdrop'].join(Platform.pathSeparator),
    );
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
