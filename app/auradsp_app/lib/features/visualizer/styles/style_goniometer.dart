import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/visualizer_themes.dart';
import 'visualizer_static_grid.dart';

/// 利萨如相位与立体声度极坐标仪 (Goniometer) 渲染画笔
class GoniometerPainter extends CustomPainter {
  /// 软压缩拐点：v' = tanh(k·v) / tanh(k)，k 越大静音段的放大量越大。
  static const double _knee = 2.5;
  static const double _kneeNorm = 0.98661; // tanh(2.5)

  /// tanh 的手写实现（dart:math 未提供）。
  static double _tanh(double x) {
    if (x > 20.0) return 1.0;
    if (x < -20.0) return -1.0;
    final e2 = math.exp(2.0 * x);
    return (e2 - 1.0) / (e2 + 1.0);
  }

  /// 软压缩：静音段线性放大，满幅段渐近贴边、永不越界。
  static double _compress(double v) {
    final m = v.abs();
    if (m >= 1.0) return v < 0 ? -1.0 : 1.0;
    final mapped = _tanh(_knee * m) / _kneeNorm;
    return v < 0 ? -mapped : mapped;
  }

  /// 利萨如坐标（x,y 交错，由 WaveformSynthesizer 原地复用）。
  final Float32List points;
  final VisualizerPalette palette;
  final bool showGrid;
  final double bloom;
  final double lineWidth;

  final Paint _gridPaint = Paint()..strokeWidth = 1;
  final Paint _axisPaint = Paint()..strokeWidth = 1;
  final Paint _tracePaint = Paint()..style = PaintingStyle.stroke;
  final Paint _dotPaint = Paint()..style = PaintingStyle.fill;
  final Paint _glowPaint = Paint()..style = PaintingStyle.stroke;

  /// 李萨如轨迹 Path 跨帧复用；点列直接流式计算，不再分配 `List<Offset>`。
  final Path _path = Path();

  /// 网格线坐标缓冲（8 条极坐标参考轴，原地覆写）。
  final Float32List _gridLines = Float32List(8 * 4);

  /// 辉光色只取决于 bloom（画笔实例跨帧复用），构造时算好。
  final Color _glowColor;

  GoniometerPainter({
    required this.points,
    required this.palette,
    required this.showGrid,
    required this.bloom,
    this.lineWidth = 1.5,
  }) : _glowColor = palette.glow.withValues(
         alpha: (bloom * 0.18).clamp(0.0, 0.32),
       ) {
    _gridPaint
      ..color = palette.grid
      ..style = PaintingStyle.stroke;
    _axisPaint
      ..color = palette.primary.withValues(alpha: 0.18)
      ..strokeWidth = 1.0;

    _tracePaint
      ..color = palette.primary.withValues(alpha: 0.85)
      ..strokeWidth = lineWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    _dotPaint.color = palette.secondary.withValues(alpha: 0.9);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final center = Offset(size.width / 2.0, size.height / 2.0);
    final radius = math.min(size.width, size.height) * 0.44;
    // 2026-12-08 溢出修复：旧值 `radius * 1.8` 让满幅信号（|v| = 1）画到
    // 网格圆外 80% 处——实测大音量时曲线整体冲出边界约 10dB（用户实报）。
    //
    // 不能简单缩小比例：那会让安静段落（0.1 量级）缩成几乎不可见的一点。
    // 改用软压缩（见 [_compress]）：静音段放大约 2.4 倍，满幅时恰好贴边，
    // 全程单调。任何音量下曲线都顶到边界而不爆出去。
    final traceScale = radius;

    if (showGrid) {
      _drawPolarGrid(canvas, center, radius);
    }

    final n = points.length ~/ 2;
    if (n == 0) return;

    final path = _path..reset();
    final p0x = _compress(points[0]);
    final p0y = _compress(points[1]);
    final sx = center.dx + p0x * traceScale;
    final sy = center.dy + p0y * traceScale;
    path.moveTo(sx, sy);
    var prevX = sx;
    var prevY = sy;
    for (var i = 1; i < n; i++) {
      final ox = _compress(points[i * 2]);
      final oy = _compress(points[i * 2 + 1]);
      final p1x = center.dx + ox * traceScale;
      final p1y = center.dy + oy * traceScale;
      final midX = (prevX + p1x) / 2.0;
      final midY = (prevY + p1y) / 2.0;
      path.quadraticBezierTo(prevX, prevY, midX, midY);

      if (i % 8 == 0 && (ox.abs() > 0.1 || oy.abs() > 0.1)) {
        canvas.drawCircle(
          Offset(p1x, p1y),
          math.max(1.5, lineWidth * 1.2),
          _dotPaint,
        );
      }
      prevX = p1x;
      prevY = p1y;
    }

    // 荧光余辉（加宽低透地平描，避免每帧模糊图层）
    if (bloom > 0.1) {
      _glowPaint
        ..color = _glowColor
        ..strokeWidth = lineWidth * 2.0 + bloom * 3.5
        ..maskFilter = null;
      canvas.drawPath(path, _glowPaint);
    }

    canvas.drawPath(path, _tracePaint);
  }

  void _drawPolarGrid(Canvas canvas, Offset center, double radius) =>
      paintPolarGrid(
        canvas,
        center,
        radius,
        _gridPaint,
        _axisPaint,
        _gridLines,
      );

  @override
  bool shouldRepaint(covariant GoniometerPainter oldDelegate) => true;
}
