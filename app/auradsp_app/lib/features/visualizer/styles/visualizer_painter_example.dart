import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'visualizer_painter_base.dart';

/// 示例风格：环形频谱（**模板实现，暂未接入风格枚举**）。
///
/// 这个类的作用是给「以后新增原生视效」提供一个可直接照抄的骨架，
/// 同时把 docs/10-架构/原生可视化画笔创建规范-2026-12-08.md 里的每条约束演示一遍：
///
/// - 所有 Paint / Path / 坐标缓冲都在**构造期**建好（第 1 条）；
/// - 每帧只原地覆写 [Float32List] 与 [Path]，不做任何 new（第 2 条）；
/// - 不挂 RepaintBoundary（第 3 条）——那由视口决定，画笔不管；
/// - 不画网格/暗场这类静态内容（第 4 条）——交给 StaticGridPainter；
/// - 实现 [setVisualizerTime] 走时间驱动，因为环形需要连续旋转（第 5 条）。
///
/// 要接入新风格：把下面的 [paintVisualizer] 换成真正的绘制，
/// 然后在 `VisualizerStyle` 枚举加 id、在 dispatcher 加分支即可。
class RingSpectrumPainter extends VisualizerPainterBase {
  /// 频谱数据。由视口每帧原地更新，**不要**在这里拷贝。
  final List<double> bands;

  /// 环形分段数（与 bars.length 解耦，便于做插值）。负值在构造期按 0 处理。
  final int segments;

  /// 半径缩放（0..1）。
  final double radiusScale;

  RingSpectrumPainter({
    required this.bands,
    required super.palette,
    int segments = 96,
    this.radiusScale = 0.62,
    super.bloom,
    super.sensitivity,
    super.time,
  }) : segments = segments < 0 ? 0 : segments {
    // APP2-121（2026-12-20）：此前负的 segments 在 buildPaint 里
    // `Float32List(segments * 2)` 先抛 RangeError，paint 里的 `segments <= 0`
    // 守卫够不着——照抄这个模板的人一传负数就崩在构造期。
    buildPaint();
  }

  // ---- 构造期建好的原生对象（跨帧复用，paint 里绝不新建） ----------------

  late final Paint _barPaint;
  late final Paint _glowPaint;
  late final Path _barPath;
  late final Path _glowPath;

  /// 每个分段的顶点坐标（x, y 交错），原地覆写。
  late final Float32List _points;

  @override
  void buildPaint() {
    _barPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    _glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round;

    _barPath = Path();
    _glowPath = Path();
    _points = Float32List(segments * 2);
  }

  @override
  void onCanvasSizeChanged(Size size) {
    // 颜色只依赖调色板与 bloom，尺寸变化时才需要重算。
    _barPaint.color = palette.primary;
    _glowPaint.color = glowColor;
  }

  @override
  void paintVisualizer(Canvas canvas, Size size) {
    if (bands.isEmpty || segments <= 0) return;

    final cx = size.width / 2.0;
    final cy = size.height / 2.0;
    final baseR = math.min(cx, cy) * radiusScale;

    // 原地覆写顶点，不分配新列表。
    for (var i = 0; i < segments; i++) {
      // 把 segments 个分段映射回 bands 索引（最近邻，避免额外插值开销）。
      final bandIndex = (i * bands.length) ~/ segments;
      final raw =
          bands[bandIndex < bands.length ? bandIndex : bands.length - 1];
      final amplitude = VisualizerPainterBase.softClip(raw * sensitivity);

      final angle = (i / segments) * 2 * math.pi + time * 0.35;
      final r = baseR * (1.0 + amplitude * 0.45);
      _points[i * 2] = cx + math.cos(angle) * r;
      _points[i * 2 + 1] = cy + math.sin(angle) * r;
    }

    // Path 复用：reset 后重建折线，末点闭合。
    _barPath.reset();
    _glowPath.reset();
    _barPath.moveTo(_points[0], _points[1]);
    _glowPath.moveTo(_points[0], _points[1]);
    for (var i = 1; i < segments; i++) {
      final x = _points[i * 2];
      final y = _points[i * 2 + 1];
      _barPath.lineTo(x, y);
      _glowPath.lineTo(x, y);
    }
    final fx = _points[0];
    final fy = _points[1];
    _barPath.lineTo(fx, fy);
    _glowPath.lineTo(fx, fy);

    // 两次 drawPath 提交，而不是逐段 drawLine。
    if (bloom > 0.1) canvas.drawPath(_glowPath, _glowPaint);
    canvas.drawPath(_barPath, _barPaint);
  }
}
