// P2-10 / EXDEV：Linux XDG 迁移 rename 失败后的复制回退。
//
// 单测无法可靠制造跨文件系统 rename 失败，因此通过 ConfigManager 的
// visibleForTesting seam 直接跑 copy+verify+delete-source；覆盖文件与
// 目录两种形态，以及目标冲突时源仍保留。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('copy 回退：文件复制并校验后删源', () {
    final root = Directory.systemTemp.createTempSync('auradsp_copy_file_');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });
    final src = File('${root.path}/legacy.json')
      ..writeAsStringSync('{"legacy":true}');
    final dst = '${root.path}/data/legacy.json';

    ConfigManager.debugCopyLegacyEntryForTesting(src.path, dst);

    expect(File(dst).readAsStringSync(), '{"legacy":true}');
    expect(src.existsSync(), isFalse);
  });

  test('copy 回退：目录递归复制并逐项校验后删源', () {
    final root = Directory.systemTemp.createTempSync('auradsp_copy_dir_');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });
    final src = Directory('${root.path}/legacy')..createSync();
    File('${src.path}/a.json').writeAsStringSync('{"a":1}');
    Directory('${src.path}/nested').createSync();
    File('${src.path}/nested/b.json').writeAsStringSync('{"b":2}');
    final dst = '${root.path}/data/legacy';

    ConfigManager.debugCopyLegacyEntryForTesting(src.path, dst);

    expect(File('$dst/a.json').readAsStringSync(), '{"a":1}');
    expect(File('$dst/nested/b.json').readAsStringSync(), '{"b":2}');
    expect(src.existsSync(), isFalse);
  });

  test('copy 回退失败：目标冲突时抛错且源保留', () {
    final root = Directory.systemTemp.createTempSync('auradsp_copy_fail_');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });
    final src = File('${root.path}/legacy.json')..writeAsStringSync('x');
    final dst = Directory('${root.path}/blocked')..createSync();

    expect(
      () => ConfigManager.debugCopyLegacyEntryForTesting(src.path, dst.path),
      throwsA(isA<FileSystemException>()),
    );
    expect(src.existsSync(), isTrue, reason: '复制失败不得删源');
  });
}
