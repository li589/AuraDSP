// visualizer_painter_guard_test.dart — 新增视效画笔的硬性约束守卫（2026-12-08）
//
// 背景：2026-12-08 的内存排查发现两个真实缺陷，都属于「画笔写法」而非
// 单次 bug——动态层自挂 RepaintBoundary 导致 Impeller 反复建 40MB MSAA
// surface；静态网格与 10Hz 氛围层混在一层导致 surface 无法驻留。
//
// 这类问题靠注释和 review 记不住，故固化为源码级断言：
//   1. 任何 style_*.dart 的 paint 方法体内不得出现 Paint()/Path() 构造；
//   2. 任何 style_*.dart 不得出现 RepaintBoundary；
//   3. viewport 的主视效层不得挂 RepaintBoundary。
//
// 扫描是文本级（不引入 analyzer 依赖），刻意保守：宁可漏报也不误报，
// 真正的新增风格仍以人工 review + 内存实测为准。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 仓库内 styles 目录的相对路径（测试以 app/auradsp_app 为工作目录）。
const _stylesDir = 'lib/features/visualizer/styles';
const _viewportFile = 'lib/features/visualizer/views/visualizer_viewport.dart';

/// 允许在 paint 内构造的原生对象类型名（此处为空：一律禁止）。
const _forbiddenInPaint = ['Paint()', 'Path()', 'Float32List(', 'MaskFilter'];

List<File> _styleFiles() {
  final dir = Directory(_stylesDir);
  if (!dir.existsSync()) return const [];
  return dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) => f.uri.pathSegments.last.startsWith('style_'))
      .toList();
}

/// 剥离行注释与块注释。
///
/// 必要性：注释里常常**正面写着**被禁的写法（例如 spectrum_bars 里
/// "不再使用 MaskFilter.blur" 的说明）。不剥离就会把合规的文档当成违规，
/// 守卫一旦误报就会被绕过或删掉，规则随之失效。
String _stripComments(String src) {
  final buf = StringBuffer();
  var i = 0;
  while (i < src.length) {
    // 块注释
    if (i + 1 < src.length && src[i] == '/' && src[i + 1] == '*') {
      final end = src.indexOf('*/', i + 2);
      i = end == -1 ? src.length : end + 2;
      continue;
    }
    // 行注释
    if (i + 1 < src.length && src[i] == '/' && src[i + 1] == '/') {
      final end = src.indexOf('\n', i + 2);
      i = end == -1 ? src.length : end;
      continue;
    }
    // 字符串（跳过，避免把字符串里的 // 当注释）
    if (src[i] == "'" || src[i] == '"') {
      final quote = src[i];
      buf.write(quote);
      i++;
      while (i < src.length) {
        if (src[i] == r'\' && i + 1 < src.length) {
          buf.write(src[i]);
          buf.write(src[i + 1]);
          i += 2;
          continue;
        }
        buf.write(src[i]);
        if (src[i] == quote) {
          i++;
          break;
        }
        i++;
      }
      continue;
    }
    buf.write(src[i]);
    i++;
  }
  return buf.toString();
}

/// 抽取 `void paint(Canvas canvas, Size size) { ... }` 的方法体（括号配平）。
///
/// 只处理显式声明的 paint 覆写；返回 null 表示该文件没有 paint 方法。
String? _paintBody(String source) {
  final match = RegExp(
    r'void\s+paint\s*\(\s*Canvas\s+\w+\s*,\s*Size\s+\w+\s*\)\s*\{',
  ).firstMatch(source);
  if (match == null) return null;
  var depth = 1;
  final start = match.end;
  for (var i = start; i < source.length; i++) {
    final ch = source[i];
    if (ch == '{') depth++;
    if (ch == '}') {
      depth--;
      if (depth == 0) return source.substring(start, i);
    }
  }
  return null;
}

void main() {
  group('视效画笔约束守卫', () {
    test('styles 目录存在且能被扫描到', () {
      final files = _styleFiles();
      expect(
        files,
        isNotEmpty,
        reason: '找不到 $_stylesDir 下的 style_*.dart，路径约束已失效',
      );
    });

    test('style_*.dart 的 paint 方法体内不得构造 Skia 原生对象', () {
      final violations = <String>[];
      for (final f in _styleFiles()) {
        final body = _paintBody(_stripComments(f.readAsStringSync()));
        if (body == null) continue;
        for (final token in _forbiddenInPaint) {
          if (body.contains(token)) {
            violations.add('${f.path}: paint 内出现 "$token"');
          }
        }
      }
      expect(
        violations,
        isEmpty,
        reason:
            '画笔实例跨帧复用，paint 内新建的原生对象只能等 GC finalizer 回收；'
            '请在构造期建好并写入字段。违反项：\n${violations.join('\n')}',
      );
    });

    test('style_*.dart 不得出现 RepaintBoundary', () {
      final violations = <String>[];
      for (final f in _styleFiles()) {
        if (_stripComments(f.readAsStringSync()).contains('RepaintBoundary')) {
          violations.add(f.path);
        }
      }
      expect(
        violations,
        isEmpty,
        reason:
            '画笔自身不负责分层；RepaintBoundary 会让 Impeller 为该层建独立 '
            'MSAA surface（实测 40MB/层、30Hz 反复重建）。违反项：\n'
            '${violations.join('\n')}',
      );
    });

    test('视觉层不得挂 RepaintBoundary（主视效/静态/氛围层皆同）', () {
      final file = File(_viewportFile);
      expect(file.existsSync(), isTrue, reason: '找不到 $_viewportFile');
      final src = _stripComments(file.readAsStringSync());

      // 2026-12-08 二次实测：静态网格只是几条 drawRawPoints 线条，却被
      // boundary 拖成一张 40MB 的 MSAA 全屏 surface；去掉后频谱柱/示波器/
      // 相位仪从 1.5GB 回落。故整个视口不再为任何视觉层创建 RepaintBoundary。
      final anyBoundary = RegExp(r'RepaintBoundary\s*\(').allMatches(src);
      expect(
        anyBoundary.length,
        0,
        reason:
            'Impeller 会为每个 RepaintBoundary 建独立 MSAA surface（约 40MB）。'
            '视口的三层都是逐帧或低成本内容，不值得付出全屏 target 的代价。'
            '若确有重静态内容，应烘成 Image 后 drawImage。',
      );
    });

    test('静态层与氛围层必须分开（不得共用同一个画笔类）', () {
      final src = _stripComments(File(_viewportFile).readAsStringSync());
      // 拆分后的两个画笔类必须同时存在，防止有人把两者又合并回去。
      expect(
        src.contains('_StaticGridLayerPainter'),
        isTrue,
        reason: '静态网格/基底画笔缺失——静态内容必须有独立可缓存层',
      );
      expect(
        src.contains('_AmbienceLayerPainter'),
        isTrue,
        reason: '氛围画笔缺失——10Hz 时间驱动内容必须与静态层分离',
      );
      // 旧的混合类名不应作为**类声明**残留（注释里提到它属正常历史记录）。
      final legacyDecl = RegExp(r'class\s+_StaticLayerPainter\s+extends')
          .hasMatch(src);
      expect(
        legacyDecl,
        isFalse,
        reason: '_StaticLayerPainter 是混层实现（已废弃），会把静态网格拖入 10Hz 重绘',
      );
    });
  });
}
