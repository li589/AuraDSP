import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/visualizer_themes.dart';
import 'visualizer_time_aware.dart';

/// 通用氛围底层：低频光晕 + 微尘星点 + 地平线余晖
///
/// 供柱状谱 / 示波器 / 相位仪 / 网格 / 星云等 Canvas 风格共享，
/// 叠在画笔之下提升「空气感」。GPU 着色器与 MilkDrop 自带满屏输出，不叠加。
///
/// 性能要点（2026-10-31 内存优化）：实例由视口缓存、时间可变；光晕径向
/// 渐变按「尺寸 + 激活度量化档」缓存，避免每帧新建 Shader（Skia 原生对象
/// 只会随 GC finalizer 回收，逐帧新建会把进程内存推高）。
class AtmospherePainter extends CustomPainter implements VisualizerTimeAware {
  final List<double> bands;
  final VisualizerPalette palette;
  double animationTime;
  final double intensity;

  static const int _speckCount = 64;

  /// 星点种子：[u, v, 相位, 半径] × _speckCount
  static final List<double> _speckSeeds = _buildSpecks();

  final Paint _speckPaint = Paint()..style = PaintingStyle.fill;
  final Paint _haloPaint = Paint()..style = PaintingStyle.fill;
  final Paint _horizonPaint = Paint()..style = PaintingStyle.stroke;

  /// 光晕径向渐变预计算表：9 档激活度单位圆 shader，构造时一次性构建，整场零创建。
  final List<Shader> _haloShaders;

  /// 微尘闪烁的 alpha 与地平线余晖都是连续量，按 32 档量化后预计算颜色表，
  /// 消除每帧 64 次以上 `Color.withValues` 分配（量化误差 < 0.011 alpha，不可见）。
  static const int _alphaLevels = 32;
  static const double _speckAlphaMax = 0.34;
  static const double _horizonAlphaMax = 0.135;
  final List<Color> _speckColorsA;
  final List<Color> _speckColorsB;
  final List<Color> _horizonColors;

  static List<Color> _buildAlphaTable(Color base, double maxAlpha) =>
      List<Color>.generate(
        _alphaLevels,
        (i) => base.withValues(alpha: i / (_alphaLevels - 1) * maxAlpha),
      );

  static List<Shader> _buildHaloShaders(VisualizerPalette palette) =>
      List<Shader>.generate(9, (level) {
        final a = level / 8.0;
        return RadialGradient(
          colors: [
            palette.glow.withValues(alpha: 0.08 + a * 0.22),
            palette.secondary.withValues(alpha: 0.03 + a * 0.05),
            palette.glow.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));
      });

  AtmospherePainter({
    required this.bands,
    required this.palette,
    required this.animationTime,
    this.intensity = 0.6,
  })  : _haloShaders = _buildHaloShaders(palette),
        _speckColorsA = _buildAlphaTable(palette.primary, _speckAlphaMax),
        _speckColorsB = _buildAlphaTable(palette.secondary, _speckAlphaMax),
        _horizonColors = _buildAlphaTable(palette.glow, _horizonAlphaMax);

  @override
  void setVisualizerTime(double time) => animationTime = time;

  static List<double> _buildSpecks() {
    final rnd = math.Random(1987);
    final out = List<double>.filled(_speckCount * 4, 0.0);
    for (var i = 0; i < _speckCount; i++) {
      final o = i * 4;
      out[o] = rnd.nextDouble();
      out[o + 1] = rnd.nextDouble();
      out[o + 2] = rnd.nextDouble() * math.pi * 2;
      out[o + 3] = 0.6 + rnd.nextDouble() * 1.4;
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final w = size.width;
    final h = size.height;
    final t = animationTime;
    final n = bands.length;
    final bass = n == 0 ? 0.0 : _avg(0, math.max(1, n ~/ 8));
    final activation = (0.35 + bass * 0.65) * intensity;

    // 低频呼吸光晕：从底部中央缓慢起伏（9 档预制单位圆 shader + 画布缩放）
    final center = Offset(w * 0.5, h * (0.72 + 0.03 * math.sin(t * 0.4)));
    final radius = math.max(w, h) * (0.5 + bass * 0.3);
    final level = (activation * 8).floor().clamp(0, 8);
    _haloPaint.shader = _haloShaders[level];
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(radius, radius);
    canvas.drawCircle(Offset.zero, 1.0, _haloPaint);
    canvas.restore();

    // 漂浮微尘（确定位置 + 正弦漂移 + 闪烁）
    for (var i = 0; i < _speckCount; i++) {
      final o = i * 4;
      final u = _speckSeeds[o];
      final v = _speckSeeds[o + 1];
      final phase = _speckSeeds[o + 2];
      final baseSize = _speckSeeds[o + 3];

      final x = w * u + math.sin(t * 0.18 + phase) * w * 0.012;
      final y = h * v + math.cos(t * 0.24 + phase * 1.3) * h * 0.016;
      final twinkle = 0.5 + 0.5 * math.sin(t * 0.9 + phase * 2.0);

      final alpha = (0.06 + twinkle * 0.22) * activation;
      final level = (alpha / _speckAlphaMax * (_alphaLevels - 1))
          .round()
          .clamp(0, _alphaLevels - 1);
      _speckPaint.color =
          i % 3 == 0 ? _speckColorsB[level] : _speckColorsA[level];
      canvas.drawCircle(
        Offset(x, y),
        baseSize * (0.55 + twinkle * 0.45),
        _speckPaint,
      );
    }

    // 地平线余晖：低频能量越强越亮（颜色按 32 档量化查表）
    final horizonAlpha = 0.035 + activation * 0.1;
    final horizonLevel = (horizonAlpha / _horizonAlphaMax * (_alphaLevels - 1))
        .round()
        .clamp(0, _alphaLevels - 1);
    _horizonPaint
      ..color = _horizonColors[horizonLevel]
      ..strokeWidth = 1.0 + bass * 1.4;
    canvas.drawLine(
      Offset(0, h * 0.94),
      Offset(w, h * 0.94),
      _horizonPaint,
    );
  }

  double _avg(int from, int to) {
    if (bands.isEmpty) return 0.0;
    final start = from.clamp(0, bands.length - 1);
    final end = to.clamp(start + 1, bands.length);
    var sum = 0.0;
    for (var i = start; i < end; i++) {
      sum += bands[i];
    }
    return sum / (end - start);
  }

  @override
  bool shouldRepaint(covariant AtmospherePainter oldDelegate) => true;
}
