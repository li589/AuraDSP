// visualizer_example_painter_test.dart — 原生画笔模板示例（APP2-121，批 D8）
// 与 MilkDrop 单文件选择器的扩展名口径（APP2-160①，批 D7）。2026-12-20。
//
// - 示例画笔 RingSpectrumPainter 是「照抄即可新增视效」的骨架：文档指针必须指向
//   真实存在的规范；负的 segments 此前在构造期 `Float32List(负数)` 就抛
//   RangeError，paint 里的守卫够不着。
// - 库扫描器一直认 .milkdrop，单文件选择器却只放行 .milk。
import 'dart:io';

import 'package:auradsp_app/features/visualizer/plugins/milkdrop_library.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_themes.dart';
import 'package:auradsp_app/features/visualizer/styles/visualizer_painter_example.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

const _palette = VisualizerPalette(
  primary: Color(0xFF00E5FF),
  secondary: Color(0xFFFF007F),
  peak: Color(0xFFFFFFFF),
  grid: Color(0x1A00E5FF),
  glow: Color(0x8000E5FF),
  gradient: [Color(0xFF0055FF), Color(0xFF00E5FF)],
);

/// 记录 drawPath 次数的画布（Canvas 的绘制方法都返回 void）。
class _CountingCanvas implements Canvas {
  int paths = 0;
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #drawPath) paths++;
    return null;
  }
}

void main() {
  group('RingSpectrumPainter（模板示例）', () {
    test('负的 segments 不在构造期崩：按 0 处理，paint 直接返回', () {
      final p = RingSpectrumPainter(
        bands: List<double>.filled(64, 0.5),
        palette: _palette,
        segments: -5,
      );
      expect(p.segments, 0);
      final canvas = _CountingCanvas();
      p.paint(canvas, const Size(320, 240));
      expect(canvas.paths, 0, reason: '0 段无可画内容，不得越界读顶点缓冲');
    });

    test('segments = 0 同样安全', () {
      final p = RingSpectrumPainter(
        bands: List<double>.filled(64, 0.5),
        palette: _palette,
        segments: 0,
      );
      final canvas = _CountingCanvas();
      p.paint(canvas, const Size(320, 240));
      expect(canvas.paths, 0);
    });

    test('正常分段照常绘制（辉光 + 主线两条路径）', () {
      final p = RingSpectrumPainter(
        bands: List<double>.filled(64, 0.5),
        palette: _palette,
        segments: 96,
        bloom: 0.8,
      );
      final canvas = _CountingCanvas();
      p.paint(canvas, const Size(320, 240));
      expect(canvas.paths, 2);
    });

    test('示例与基类的文档指针指向仓库里真实存在的规范', () {
      const doc = 'docs/10-架构/原生可视化画笔创建规范-2026-12-08.md';
      expect(File('${repoRoot().path}/$doc').existsSync(), isTrue, reason: '$doc 不存在');
      // 规范路径只出现在 doc 注释里，所以这里读原文（readRepoSource 会剥注释）。
      for (final rel in [
        'lib/features/visualizer/styles/visualizer_painter_example.dart',
        'lib/features/visualizer/styles/visualizer_painter_base.dart',
      ]) {
        final src = File('${packageRoot().path}/$rel').readAsStringSync();
        expect(src, contains(doc), reason: '$rel 文档指针过期');
        expect(src, isNot(contains('visualizer-style-guide.md')));
      }
    });
  });

  test('MilkDrop 单文件选择器放行库扫描器认的全部扩展名（含 .milkdrop）', () {
    // 规范路径断言读原文；这里要代码，用剥注释版本，注释里的字样不算数。
    final src = readRepoSource('lib/features/visualizer_page.dart');
    final m = RegExp(r'title: l\.visualizerPickMilkdropFile,\s*'
            r'prompt: l\.visualizerPickMilkdropFile,\s*'
            r'allowedExtensions: const \[([^\]]*)\]')
        .firstMatch(src);
    expect(m, isNotNull, reason: '找不到 MilkDrop 单文件选择器的扩展名过滤');
    final picker = RegExp(r"'([^']+)'")
        .allMatches(m![1]!)
        .map((x) => '.${x.group(1)}')
        .toSet();
    final scanner = MilkdropLibrary.extensions.toSet();
    for (final ext in scanner) {
      expect(picker, contains(ext),
          reason: '$ext 能被库扫描识别，单文件打开却会被选择器拒绝');
    }
  });
}
