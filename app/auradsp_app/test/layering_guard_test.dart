/*
 * layering_guard_test.dart — 分层依赖方向守卫（P1-3，2026-10-23）
 *
 * 约定（docs/10-架构/UI-设计系统与目录约定.md §3）：
 *   engine/  传输层，不得依赖 UI
 *   core/    状态/主题，不得依赖 features
 *   ui/      设计系统，不得依赖 features（页面反向依赖设计系统才合法）
 *   features/ 页面，可依赖 ui/core/engine
 *
 * 另守 P1-2 迁移安全：features/chrome.dart 与 features/widgets.dart 必须是
 * 纯 export 薄壳（防止有人在旧路径继续写实现，造成两份真相）。
 *
 * 判定口径（TST2-42）：解析 import/export 语句的全部 URI（含条件
 * 导入续行），相对与 package:auradsp_app/ 两种形式都归一到 lib/
 * 下的层段再判方向；只看行首相对路径会被 package 形式绕过。
 */
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

List<File> _darts(String dir) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .toList();

/// 一条 import/export 语句里的全部 URI（条件导入的续行 URI 一并取）。
List<String> _directiveUris(String src) {
  final stripped = stripSourceComments(src);
  final uris = <String>[];
  // 语句从 import/export 起到分号止，可跨行；URI 是其中的字符串字面量。
  for (final m
      in RegExp(r'\b(?:import|export)\s+[^;]*;', dotAll: true)
          .allMatches(stripped)) {
    for (final u in RegExp(r"'([^']*)'" '|' r'"([^"]*)"')
        .allMatches(m.group(0)!)) {
      uris.add(u.group(1) ?? u.group(2)!);
    }
  }
  return uris;
}

/// URI 归一到 lib/ 下的层段（features/ui/core/engine/...）；
/// dart: 与第三方 package 返回 null（不在分层守卫面内）。
String? _targetLayer(String fromPath, String uri) {
  final String libRel;
  if (uri.startsWith('package:auradsp_app/')) {
    libRel = uri.substring('package:auradsp_app/'.length);
  } else if (uri.startsWith('package:') || uri.startsWith('dart:')) {
    return null;
  } else {
    // 相对 URI：以源文件所在目录为基准做段级归一（处理 ../）。
    final from = fromPath.replaceAll('\\', '/');
    final dirSegs = from.split('/')..removeLast();
    // fromPath 形如 lib/core/state/x.dart，dirSegs[0] 应为 lib。
    final segs = List<String>.of(dirSegs);
    for (final seg in uri.split('/')) {
      if (seg == '.' || seg.isEmpty) continue;
      if (seg == '..') {
        if (segs.isNotEmpty) segs.removeLast();
      } else {
        segs.add(seg);
      }
    }
    if (segs.isEmpty || segs.first != 'lib' || segs.length < 2) return null;
    libRel = segs.sublist(1).join('/');
  }
  final slash = libRel.indexOf('/');
  return slash < 0 ? libRel : libRel.substring(0, slash);
}

List<String> _violations(String dir, Set<String> forbidden) {
  final bad = <String>[];
  for (final f in _darts(dir)) {
    final rel = f.path.replaceAll('\\', '/');
    if (rel.contains('/l10n/gen/')) continue;
    for (final uri in _directiveUris(f.readAsStringSync())) {
      final layer = _targetLayer(rel, uri);
      if (layer != null && forbidden.contains(layer)) {
        bad.add('$rel: $uri -> $layer/');
      }
    }
  }
  return bad;
}

void main() {
  test('URI 解析覆盖 package 形式与条件导入续行（守卫自检）', () {
    const src = '''
import 'package:auradsp_app/ui/widgets.dart';
import '../features/x.dart'
    if (dart.library.io) 'package:auradsp_app/features/y.dart';
export "package:auradsp_app/core/state.dart";
// import 'package:auradsp_app/features/commented.dart';
import 'dart:io';
''';
    expect(_directiveUris(src), [
      'package:auradsp_app/ui/widgets.dart',
      '../features/x.dart',
      'package:auradsp_app/features/y.dart',
      'package:auradsp_app/core/state.dart',
      'dart:io',
    ]);
    expect(
        _targetLayer(
            'lib/core/state.dart', 'package:auradsp_app/ui/widgets.dart'),
        'ui');
    expect(_targetLayer('lib/core/state/x.dart', '../../ui/widgets.dart'),
        'ui');
    expect(_targetLayer('lib/ui/a.dart', '../features/b.dart'), 'features');
    expect(_targetLayer('lib/core/a.dart', 'dart:io'), isNull);
    expect(_targetLayer('lib/core/a.dart', 'package:material_ui/material_ui.dart'),
        isNull);
  });

  test('ui/ 不得反向依赖 features/', () {
    final bad = _violations('lib/ui', {'features'});
    expect(bad, isEmpty, reason: 'lib/ui 出现反向依赖：\n${bad.join('\n')}');
  });

  test('engine/ 不得依赖 UI 层', () {
    final bad = _violations('lib/engine', {'features', 'ui'});
    expect(bad, isEmpty, reason: 'engine 出现 UI 依赖：\n${bad.join('\n')}');
  });

  test('core/ 不得依赖 features/ 与 ui/', () {
    // R1（2026-10-23）：断言体与测试名对齐——features/ 与 ui/ 两个
    // 方向都守（core 反向依赖 ui/ = 状态层→展示层倒挂）。core/ 内
    // design.dart/theme.dart 的令牌消费在 core 内闭环，无需引用 ui/。
    final bad = _violations('lib/core', {'features', 'ui'});
    expect(bad, isEmpty, reason: 'core 出现反向依赖：\n${bad.join('\n')}');
  });

  test('features/chrome.dart 与 widgets.dart 必须是纯 export 薄壳', () {
    for (final path in [
      'lib/features/chrome.dart',
      'lib/features/widgets.dart',
    ]) {
      final lines = File(path)
          .readAsLinesSync()
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('//'))
          .toList();
      expect(lines.length, lessThanOrEqualTo(2),
          reason: '$path 只允许 export 语句（P1-2 后新实现请写 lib/ui/）');
      expect(lines.any((l) => l.startsWith('export ')), isTrue,
          reason: '$path 缺少 export');
    }
  });
}
