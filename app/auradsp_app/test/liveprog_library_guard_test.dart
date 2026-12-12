import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/features/liveprog/liveprog_library.dart';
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
}
