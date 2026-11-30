// 内置根目录解析的契约：清单优先、运行目录约定次之、内置落盘兜底。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/features/visualizer/plugins/milkdrop_library.dart';
import 'package:auradsp_app/features/visualizer/plugins/milkdrop_roots.dart';

String get _res =>
    '/app${Platform.pathSeparator}resources${Platform.pathSeparator}milkdrop';

MilkdropLister fakeTree(Map<String, List<String>> layout) {
  return (dir) => [
        for (final n in layout[dir] ?? const <String>[])
          MilkdropDirItem(name: n, isDirectory: layout.containsKey('$dir/$n')),
      ];
}

void main() {
  test('manifest entry wins when it actually has scripts', () {
    final dir = MilkdropRoots.resolveBuiltinDir(
      manifestDir: '/installed/milkdrop',
      exeDir: '/app',
      fallback: '/data/builtin',
      lister: fakeTree({
        '/installed/milkdrop': ['a.milk'],
        '${_res}': ['b.milk'],
        '/data/builtin': ['c.milk'],
      }),
    );
    expect(dir, '/installed/milkdrop');
  });

  test('falls back to the resources convention when the manifest is absent', () {
    final dir = MilkdropRoots.resolveBuiltinDir(
      exeDir: '/app',
      fallback: '/data/builtin',
      lister: fakeTree({
        '${_res}': ['Ambient'],
        '$_res/Ambient': ['x.milk'],
        '/data/builtin': ['c.milk'],
      }),
    );
    expect(dir, _res);
  });

  test('empty candidates are skipped, and no candidate means null', () {
    expect(
      MilkdropRoots.resolveBuiltinDir(
        manifestDir: '/empty',
        exeDir: '/app',
        lister: fakeTree({'/empty': <String>[]}),
      ),
      isNull,
    );
  });
}
