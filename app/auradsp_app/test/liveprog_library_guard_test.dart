import 'dart:io';

import 'package:auradsp_app/features/liveprog/eel_editor_support.dart';
import 'package:auradsp_app/features/liveprog/segmented_editor.dart';
import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/selection/resource_library.dart';
import 'package:auradsp_app/features/liveprog/liveprog_library.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '_source_guard.dart';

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

  test('test/data/large_eel_test.eel 大脚本夹具低于 1MB 且 lint 无阻断项', () {
    final f = File('${repoRoot().path}/test/data/large_eel_test.eel');
    expect(f.existsSync(), isTrue);
    final bytes = f.lengthSync();
    expect(bytes, greaterThan(256 * 1024));
    expect(bytes, lessThan(LiveprogLibrary.maxScriptBytes));
    final src = f.readAsStringSync();
    final en = lookupAppLocalizations(const Locale('en'));
    final blocking = EelLinter.lint(en, src).where((i) => i.blocking);
    expect(blocking.toList(), isEmpty);
  });

  test('大脚本分段着色：每段内注释/指令/关键字/变量/数字全量着色，不整类丢弃', () {
    final f = File('${repoRoot().path}/test/data/large_eel_test.eel');
    final src = f.readAsStringSync();
    final tokens = EelSyntaxHighlighter.tokenize(src);
    final errs = EelSyntaxHighlighter.errorRangesFor(src, const {});
    final ranges = <(int, int)>[];
    var start = 0;
    while (start < src.length) {
      var end = (start + kSegmentedChunkChars).clamp(0, src.length);
      if (end < src.length) {
        final nl = src.lastIndexOf('\n', end - 1);
        if (nl >= start) end = nl + 1;
      }
      if (end <= start) end = start + 1;
      ranges.add((start, end));
      start = end;
    }
    expect(ranges.length, greaterThan(10), reason: '夹具应切出多段');
    final kinds = <int>{};
    var checkedTokens = 0;
    for (final (a, b) in ranges) {
      final runs = EelSyntaxHighlighter.buildRunsInRange(
        text: src,
        start: a,
        end: b,
        baseStyle: const TextStyle(),
        isDark: true,
        allTokens: tokens,
        allErrorRanges: errs,
        colorOnly: true,
      );
      expect(runs, isNotEmpty);
      for (final r in runs) {
        final weight = r.style?.fontWeight;
        final style = r.style?.fontStyle;
        if ((weight != null && weight != FontWeight.normal) ||
            (style != null && style != FontStyle.normal)) {
          fail('大脚本 colorOnly 段不应带粗体/斜体');
        }
      }
      var ri = 0;
      for (final t in tokens) {
        if (t.end <= a) continue;
        if (t.start >= b) break;
        final at = t.start < a ? a : t.start;
        while (ri < runs.length && runs[ri].end <= at) {
          ri++;
        }
        expect(ri, lessThan(runs.length), reason: 'token 应有对应 run');
        expect(runs[ri].style?.color, isNotNull,
            reason: '大脚本段内 token kind=${t.kind} @$at 未被着色');
        kinds.add(t.kind);
        checkedTokens++;
      }
    }
    expect(checkedTokens, greaterThan(5000));
    for (final k in [
      EelSyntaxHighlighter.kComment,
      EelSyntaxHighlighter.kDirective,
      EelSyntaxHighlighter.kKeyword,
      EelSyntaxHighlighter.kVariable,
      EelSyntaxHighlighter.kNumber,
    ]) {
      expect(kinds, contains(k), reason: '夹具应覆盖 kind $k');
    }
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

  test('APP2-57 符号链接指向库外时删除被拒（POSIX 文件符号链接）', () {
    final outside = File('${tmp.path}/outside.eel')
      ..writeAsStringSync('@init\nx=1;');
    final lib = Directory('${tmp.path}/lib')..createSync();
    final link = Link('${lib.path}/link.eel')..createSync(outside.path);
    expect(LiveprogLibrary.deletePath(link.path, [lib.path]), isFalse);
    expect(outside.existsSync(), isTrue);
  }, skip: Platform.isWindows
      ? 'Windows 无符号链接特权时不可建 Link；由下方 junction 用例覆盖'
      : false);

  test('APP2-57 Windows junction 指向库外时删除被拒（重解析点覆盖）', () {
    // finding-5（2026-12-17）：原用例在 Windows 上直接 return，Dart 计正常
    // 通过但没有覆盖 junction/reparse-point。这里用 mklink /J 建目录
    // junction（不需要符号链接特权，与 installer 向导测试同一手法），
    // 再经 junction 子路径调用真实删除守卫：
    //   * 守卫若解析重解析点 → 判库外 → 返回 false，库外文件不动；
    //   * 守卫若漏解析 → DocumentStore 会沿 junction 删掉库外 victim，
    //     本用例即判红（具备真实辨别力，不是字段自证）。
    const victimText = '@init\nx=42;';
    final sep = Platform.pathSeparator;
    // mklink 是 cmd 内建命令：路径必须全用本机分隔符，正斜杠会被当成开关。
    final outside = Directory('${tmp.path}${sep}outside')..createSync();
    final victim = File('${outside.path}${sep}victim.eel')
      ..writeAsStringSync(victimText);
    final lib = Directory('${tmp.path}${sep}lib')..createSync();
    final junctionPath = '${lib.path}${sep}jump';
    final result = Process.runSync(
      'cmd',
      ['/c', 'mklink', '/J', junctionPath, outside.path],
    );
    expect(result.exitCode, 0,
        reason: 'mklink /J 失败: ${result.stdout} ${result.stderr}');
    expect(FileSystemEntity.typeSync(junctionPath, followLinks: false),
        FileSystemEntityType.link,
        reason: 'junction 未建立为 Link 类型');

    try {
      final throughJunction = '$junctionPath${sep}victim.eel';
      expect(LiveprogLibrary.deletePath(throughJunction, [lib.path]), isFalse,
          reason: 'junction 子路径指向库外，删除守卫必须拒绝');
      expect(victim.existsSync(), isTrue, reason: '库外 victim 被误删');
      expect(victim.readAsStringSync(), victimText,
          reason: '库外 victim 内容被改写');
    } finally {
      // Windows 递归删除含目录链接的树会因重解析点报错（errno 32），
      // 先摘链接再让 tearDown 删临时目录。
      if (FileSystemEntity.typeSync(junctionPath, followLinks: false) ==
          FileSystemEntityType.link) {
        Link(junctionPath).deleteSync();
      }
    }
  }, skip: !Platform.isWindows
      ? 'Windows 重解析点用例，POSIX 主机由文件符号链接用例覆盖'
      : false);

  group('DDC/卷积通用资源库', () {
    ResourceLibrarySpec spec({
      String? builtinDir,
      List<String> fallbackDirs = const [],
      int maxFileBytes = 64 * 1024 * 1024,
    }) => ResourceLibrarySpec(
      kind: 'ddc_test',
      extensions: const ['.vdc'],
      builtinDir: builtinDir,
      fallbackDirs: fallbackDirs,
      maxFileBytes: maxFileBytes,
    );

    test('扫描根目录文件与一级品牌/分类子目录（不只看根层）', () {
      final root = Directory('${tmp.path}/ddc')..createSync();
      File('${root.path}/root.vdc').writeAsBytesSync([1]);
      File('${root.path}/MOONDROP/brand.vdc').createSync(recursive: true);
      File('${root.path}/MOONDROP/brand.vdc').writeAsBytesSync([1]);
      File('${root.path}/MOONDROP/deep/nested.vdc').createSync(recursive: true);
      File('${root.path}/MOONDROP/deep/nested.vdc').writeAsBytesSync([1]);

      final entries = ResourceLibrary.scan(spec(builtinDir: root.path));
      expect(
        entries.map((e) => e.path),
        containsAll([endsWith('root.vdc'), endsWith('brand.vdc')]),
      );
      expect(entries.any((e) => e.path.endsWith('nested.vdc')), isFalse);
      expect(
        entries.firstWhere((e) => e.path.endsWith('brand.vdc')).group,
        'MOONDROP',
      );
    });

    test('上限使用 FileGate 配置换算，不再固定 4MiB', () {
      expect(ResourceLimits.fileGateBytes(64), 64 * 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(8), 8 * 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(0), 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(99999), 4096 * 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(null), 64 * 1024 * 1024);
      expect(ResourceLimits.fileGateBytes(double.nan), 64 * 1024 * 1024);

      final root = Directory('${tmp.path}/big')..createSync();
      final f = File('${root.path}/big.vdc')
        ..writeAsBytesSync(List<int>.filled(5 * 1024 * 1024, 1));
      expect(f.lengthSync(), greaterThan(4 * 1024 * 1024));
      final entries = ResourceLibrary.scan(
        spec(
          builtinDir: root.path,
          maxFileBytes: ResourceLimits.fileGateBytes(64),
        ),
      );
      expect(
        entries.single.path,
        ResourceLibrary.normalizeDirsForTesting([f.path]).single,
      );
    });

    test('盘符根与 UNC 根保留，普通目录只去尾分隔符', () {
      final sep = Platform.pathSeparator;
      if (Platform.isWindows) {
        final normalized = ResourceLibrary.normalizeDirsForTesting([
          'C:\\',
          'D:/',
          '\\\\server\\share\\',
          'C:\\models\\ddc\\',
        ]);
        expect(normalized, contains('C:\\'));
        expect(normalized, contains('D:\\'));
        expect(normalized, contains('\\\\server\\share\\'));
        expect(normalized, contains('C:\\models\\ddc'));
      } else {
        final normalized = ResourceLibrary.normalizeDirsForTesting([
          '/',
          '/srv/IR$sep',
        ]);
        expect(normalized, contains('/'));
        expect(normalized, contains('/srv/IR'));
      }
    });

    test('路径去重与删除复用平台大小写键，Linux 不误删仅大小写不同目录', () {
      if (!Platform.isWindows) {
        final normalized = ResourceLibrary.normalizeDirsForTesting(const [
          '/srv/IR',
          '/srv/ir',
        ]);
        expect(normalized, ['/srv/IR', '/srv/ir']);
      } else {
        final normalized = ResourceLibrary.normalizeDirsForTesting([
          'C:\\IR',
          'c:\\ir\\',
        ]);
        expect(normalized, hasLength(1));
      }
      expect(
        PlatformProfile.pathKey('/IR'),
        Platform.isWindows ? '/ir' : '/IR',
      );

      if (!Platform.isWindows) {
        final s = spec();
        final file = File(
          '${ConfigManager.dataPath('library_dirs')}.${s.kind}.json',
        );
        file.parent.createSync(recursive: true);
        file.writeAsStringSync('["/srv/IR","/srv/ir"]');
        expect(
          ResourceLibrary.removeDir(s, '/srv/IR'),
          ResourceDirMutation.changed,
        );
        expect(ResourceLibrary.customDirs(s), ['/srv/ir']);
      }
    });

    test('添加/删除只有落盘成功才返回 changed', () {
      final root = Directory('${tmp.path}/user')..createSync();
      final s = spec();
      expect(ResourceLibrary.addDir(s, root.path), ResourceDirMutation.changed);
      expect(
        ResourceLibrary.addDir(s, root.path),
        ResourceDirMutation.unchanged,
      );
      final normalizedRoot = ResourceLibrary.normalizeDirsForTesting([
        root.path,
      ]).single;
      expect(ResourceLibrary.customDirs(s), [normalizedRoot]);
      expect(
        ResourceLibrary.removeDir(s, root.path),
        ResourceDirMutation.changed,
      );
      expect(ResourceLibrary.customDirs(s), isEmpty);
    });

    test('写盘失败返回 failed，不伪报添加/删除成功', () {
      final root = Directory('${tmp.path}/user2')..createSync();
      final s = spec();
      final jsonPath =
          '${ConfigManager.dataPath('library_dirs')}'
          '.${s.kind}.json';
      // 目标本身是目录：DocumentStore 的原子 rename 无法落盘并返回 false。
      final blocker = Directory(jsonPath);
      blocker.createSync(recursive: true);
      expect(ResourceLibrary.addDir(s, root.path), ResourceDirMutation.failed);
      if (blocker.existsSync()) blocker.deleteSync(recursive: true);

      expect(ResourceLibrary.addDir(s, root.path), ResourceDirMutation.changed);
      // 失败路径已由上面的 addDir 覆盖（DocumentStore 返回 false → failed）；
      // 删除成功仍验证一次，确保修复临时名后正常路径无回归。
      expect(
        ResourceLibrary.removeDir(s, root.path),
        ResourceDirMutation.changed,
      );
    });

    test('定位器回退目录只读且不重复扫描', () {
      final registered = Directory('${tmp.path}/registered')..createSync();
      final fallback = Directory('${tmp.path}/fallback')..createSync();
      File('${fallback.path}/old.vdc').writeAsBytesSync([1]);
      final s = spec(
        builtinDir: registered.path,
        fallbackDirs: [fallback.path],
      );
      expect(
        ResourceLibrary.readonlyDirs(s),
        ResourceLibrary.normalizeDirsForTesting([
          registered.path,
          fallback.path,
        ]),
      );
      expect(
        ResourceLibrary.removeDir(s, fallback.path),
        ResourceDirMutation.builtin,
      );
      final entries = ResourceLibrary.scan(s);
      expect(entries.single.isFallback, isTrue);
      expect(entries.single.isBuiltin, isFalse);
    });
  });
}
