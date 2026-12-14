import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../controllers/waveform_synthesizer.dart' show triBandEnergy;
import '../models/visualizer_themes.dart';
import '../plugins/milkdrop_preset.dart';
import 'visualizer_time_aware.dart';

/// Winamp MilkDrop 2 经典拓扑（2026-10-31 重做）
///
/// 反馈「有方向跳变」的根因：旧版星芒完全镜像对称——一个左右对称的图形在
/// 缓慢旋转时，人眼无法判断转向，能量快速变化时就像在原地乱跳；同心环则
/// 完全没有时间项，画面死板。现改为：
/// 1. 所有拓扑共用同一条**单调递增**的缓慢旋转角（约 0.3 rad/s，20s 一圈）；
/// 2. 星芒长度叠加非对称的三阶/七阶角向调制，旋转方向清晰可辨；
/// 3. 同心环变成随低频呼吸的波动环，绕轴缓慢旋进；
/// 4. 背景径向渐变之外再叠一层旋转的椭圆微光，整屏都有缓慢流动感。
/// 采样点为静态缓冲，每帧不分配 List。
class MilkdropPainter extends CustomPainter implements VisualizerTimeAware {
  final MilkdropPreset preset;
  final List<double> bands;
  final VisualizerPalette palette;
  double time;
  final double sensitivity;
  final double lineWidth;

  static const int _ringSamples = 56;

  final Path _strokePath = Path();
  final Paint _strokePaint = Paint()..style = PaintingStyle.stroke;

  /// 背景/微光/中心光晕画笔改为成员复用（旧实现每帧 new Paint）。
  final Paint _bgPaint = Paint();
  final Paint _shimmerPaint = Paint();
  final Paint _glowPaint = Paint();
  final Paint _spiralGlowPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  late final List<Color> _spiralArmColors = [
    for (var arm = 0; arm < 3; arm++)
      Color.lerp(palette.primary, palette.secondary, arm / 3)!
          .withValues(alpha: 0.85),
  ];

  /// 全屏矩形按尺寸缓存，避免每帧两次 `Rect.fromLTWH`。
  Rect? _fullRect;
  Size _fullRectSize = Size.zero;

  static const int _rotSteps = 16;

  /// 同心环颜色：8 环 × 16 档 mid，构造时预计算（旧实现每帧 Color.lerp）
  static const int _energyLevels = 16;
  final List<List<Color>> _ringColors;

  /// 星芒射线颜色缓存：[(rotStep,rayIndex)][alphaLevel]，懒填充后整场复用。
  final List<List<Color?>> _rayFadeCache;

  /// 背景色晕与柔光梯度（32 阶高密度预计算，零逐帧创建，消除突变卡顿）
  static const int _haloSteps = 32;
  List<Shader>? _bgShaders;

  List<Shader>? _glowShaders;
  double _glowShaderRadius = 0.0;

  Shader? _shimmerShader;
  Size _shimmerShaderSize = Size.zero;

  double _smoothedBass = 0.0;
  double _smoothedMid = 0.0;
  double _lastPaintTime = double.nan;

  MilkdropPainter({
    required this.preset,
    required this.bands,
    required this.palette,
    required this.time,
    required this.sensitivity,
    this.lineWidth = 1.5,
  }) : _ringColors = List.generate(8, (i) {
         final frac = (i + 1) / 8.0;
         final base = Color.lerp(palette.primary, palette.secondary, frac)!;
         return List<Color>.generate(_energyLevels, (l) {
           final mid = l / (_energyLevels - 1) * 2.0;
           final alpha = (0.16 + (1.0 - frac) * 0.5 * (0.5 + mid * 0.5)).clamp(
             0.0,
             0.8,
           );
           return base.withValues(alpha: alpha);
         });
       }),
       _rayFadeCache = List.generate(
         _rotSteps * 72,
         (_) => List<Color?>.filled(_energyLevels, null),
       );

  @override
  void setVisualizerTime(double t) => time = t;

  /// 缓慢且方向恒定的旋转角（rad）。所有拓扑共享，保证观感一致。
  double get _rotation => time * 0.30;

  /// 对称镜像连续采样：[0, 1) 映射为 0 -> 1 -> 0，消除环状结构首尾低频到高频的突变断开
  static double sampleMirroredEnergy(List<double> bands, double normPos) {
    if (bands.isEmpty) return 0.0;
    final mirrorU = 1.0 - (2.0 * (normPos % 1.0) - 1.0).abs();
    final floatIdx = mirrorU * (bands.length - 1);
    final i0 = floatIdx.floor();
    final i1 = math.min(i0 + 1, bands.length - 1);
    final frac = floatIdx - i0;
    // 余弦连续插值柔化
    final smoothFrac = (1.0 - math.cos(frac * math.pi)) / 2.0;
    return bands[i0] * (1.0 - smoothFrac) + bands[i1] * smoothFrac;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final cx = size.width / 2.0;
    final cy = size.height / 2.0;
    final baseRadius = math.min(cx, cy);

    // 提取三频能量 (Bass, Mid, Treble)
    final tri = triBandEnergy(bands);
    final bass = (tri.bass * sensitivity).clamp(0.0, 2.0);
    final mid = (tri.mid * sensitivity).clamp(0.0, 2.0);
    final treble = (tri.treble * sensitivity).clamp(0.0, 2.0);

    final dt =
        (!time.isFinite || !_lastPaintTime.isFinite || time < _lastPaintTime)
        ? 1.0 / 30.0
        : (time - _lastPaintTime).clamp(0.001, 0.1);
    _lastPaintTime = time;

    // 低通柔化音频能量，使得背景光晕自然伴随音乐缓慢起伏呼吸，根除突变卡顿
    _smoothedBass += (bass - _smoothedBass) * (dt * 2.5).clamp(0.0, 1.0);
    _smoothedMid += (mid - _smoothedMid) * (dt * 2.5).clamp(0.0, 1.0);

    // 1. 背景：32 阶自然微调径向衰减 + 连续无级旋转椭圆微光（零逐帧分配，伴随主体优雅呼吸）
    if (_fullRect == null || _fullRectSize != size || _bgShaders == null) {
      _fullRectSize = size;
      _fullRect = Rect.fromLTWH(0, 0, size.width, size.height);
      _bgShaders = List<Shader>.generate(_haloSteps, (i) {
        final t = i / (_haloSteps - 1);
        final zoomFactor = preset.zoom.clamp(0.8, 1.4) + t * 0.08;
        return RadialGradient(
          center: Alignment.center,
          radius: 0.9 * zoomFactor,
          colors: [
            palette.secondary.withValues(
              alpha: (0.12 * preset.decay + t * 0.16).clamp(0.0, 0.55),
            ),
            palette.primary.withValues(
              alpha: (0.05 * preset.decay + t * 0.05).clamp(0.0, 0.35),
            ),
            const Color(0x00000000),
          ],
        ).createShader(_fullRect!);
      });
    }
    final fullRect = _fullRect!;

    final bgStep = (_smoothedBass / 2.0 * (_haloSteps - 1)).round().clamp(
      0,
      _haloSteps - 1,
    );
    _bgPaint.shader = _bgShaders![bgStep];
    canvas.drawRect(fullRect, _bgPaint);

    final rot = _rotation;
    final diag = math.sqrt(size.width * size.width + size.height * size.height);
    if (_shimmerShader == null || _shimmerShaderSize != size) {
      _shimmerShaderSize = size;
      _shimmerShader =
          LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              palette.primary.withValues(alpha: 0.055),
              const Color(0x00000000),
              palette.secondary.withValues(alpha: 0.045),
            ],
            stops: const [0.0, 0.5, 1.0],
          ).createShader(
            Rect.fromCenter(center: Offset.zero, width: diag, height: diag),
          );
      _shimmerPaint.shader = _shimmerShader;
    }
    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(rot); // 浮点连续无级旋转，彻底根除 22.5 度顿挫突跳
    canvas.drawRect(
      Rect.fromCenter(center: Offset.zero, width: diag, height: diag),
      _shimmerPaint,
    );
    canvas.restore();

    // 2. 根据 Preset WaveMode 呈现不同 MilkDrop 经典拓扑
    switch (preset.waveMode % 3) {
      case 0:
        _paintConcentricVortex(
          canvas,
          cx,
          cy,
          baseRadius,
          _smoothedBass,
          _smoothedMid,
        );
        break;
      case 1:
        _paintPolarSpiral(
          canvas,
          cx,
          cy,
          baseRadius,
          _smoothedBass,
          _smoothedMid,
          treble,
        );
        break;
      case 2:
      default:
        _paintStarburstWarp(
          canvas,
          cx,
          cy,
          baseRadius,
          _smoothedBass,
          _smoothedMid,
        );
        break;
    }
  }

  /// 波动同心环：半径随角度/低频呼吸变化，整组绕轴缓慢旋进
  void _paintConcentricVortex(
    Canvas canvas,
    double cx,
    double cy,
    double r,
    double bass,
    double mid,
  ) {
    const ringCount = 8;
    final rot = _rotation;
    for (var i = 0; i < ringCount; i++) {
      final frac = (i + 1) / ringCount;
      final baseR = r * frac * (0.62 + bass * 0.30);
      final wobble = baseR * (0.045 + mid * 0.06 + bass * 0.03);
      final phase = i * 0.75;
      final lobes = 3.0 + (i % 3);

      _strokePath.reset();
      for (var s = 0; s <= _ringSamples; s++) {
        final normPos = (s / _ringSamples) % 1.0;
        final theta = normPos * 2.0 * math.pi + rot * (0.6 + 0.08 * i);
        final energy = sampleMirroredEnergy(bands, normPos) * sensitivity;
        final radius =
            baseR +
            wobble * math.sin(theta * lobes + phase + rot * 0.8) +
            energy * 10.0 * frac;
        final x = cx + math.cos(theta) * radius;
        final y = cy + math.sin(theta) * radius;
        if (s == 0) {
          _strokePath.moveTo(x, y);
        } else {
          _strokePath.lineTo(x, y);
        }
      }
      _strokePath.close();

      final midLevel = (mid * (_energyLevels - 1) / 2.0).round().clamp(
        0,
        _energyLevels - 1,
      );
      _strokePaint
        ..strokeWidth = lineWidth + bass * 2.0
        ..color = _ringColors[i][midLevel];
      canvas.drawPath(_strokePath, _strokePaint);
    }
  }

  /// 螺旋涡流：三条平滑旋臂 + 外发光。
  ///
  /// 旧实现把单条 96 点路径用「控制点=前一点、终点=中点」的二次贝塞尔
  /// 串起来，实际输出的是一串抖动的小弧（用户反馈像链条转圈）。
  /// 现改为足量采样的直线段 + 圆角连接，再叠一层低透明度粗描边做辉光，
  /// 观感是连续旋臂而不是碎曲线。
  void _paintPolarSpiral(
    Canvas canvas,
    double cx,
    double cy,
    double r,
    double bass,
    double mid,
    double treble,
  ) {
    const arms = 3;
    const samples = 72;
    final rot = _rotation * 1.1;
    // APP2-117: 画笔/臂色复用，paint 路径零分配。
    final glow = _spiralGlowPaint
      ..color = palette.primary.withValues(alpha: 0.12)
      ..strokeWidth = lineWidth * 3.6 + bass * 3.0;

    _strokePaint
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (var arm = 0; arm < arms; arm++) {
      final phase = arm * 2.0 * math.pi / arms;
      _strokePath.reset();
      for (var i = 0; i <= samples; i++) {
        final t = i / samples;
        final energy = sampleMirroredEnergy(bands, t) * sensitivity;
        final theta = phase + t * (1.9 * math.pi) + rot;
        final radius =
            r *
                (0.16 + 0.62 * t) *
                (1.0 + 0.06 * math.sin(t * math.pi * 2.0 + rot * 0.8)) +
            energy * 10.0 * t;
        final x = cx + math.cos(theta) * radius;
        final y = cy + math.sin(theta) * radius;
        if (i == 0) {
          _strokePath.moveTo(x, y);
        } else {
          _strokePath.lineTo(x, y);
        }
      }
      canvas.drawPath(_strokePath, glow);
      _strokePaint
        ..strokeWidth = lineWidth * 1.1 + treble * 1.6
        ..color = _spiralArmColors[arm];
      canvas.drawPath(_strokePath, _strokePaint);
    }
  }

  /// 缓慢旋转的星芒：非对称角向调制让旋转方向可辨（镜像对称会看起来像抖动）。
  /// 两层结构（长射线 + 短内芒）叠加，避免只有一圈细线显得单薄。
  void _paintStarburstWarp(
    Canvas canvas,
    double cx,
    double cy,
    double r,
    double bass,
    double mid,
  ) {
    const rays = 36;
    final rot = _rotation;
    final rotStep = (rot * 8 / math.pi).round() % _rotSteps;

    final glowRadius = r * 0.42;
    if (_glowShaders == null || (_glowShaderRadius - glowRadius).abs() > 1.0) {
      _glowShaderRadius = glowRadius;
      final glowRect = Rect.fromCircle(center: Offset.zero, radius: glowRadius);
      _glowShaders = List<Shader>.generate(_haloSteps, (i) {
        final t = i / (_haloSteps - 1);
        return RadialGradient(
          colors: [
            palette.glow.withValues(alpha: 0.12 + t * 0.14),
            palette.glow.withValues(alpha: 0.0),
          ],
        ).createShader(glowRect);
      });
    }

    // 中心柔光（32 阶自然微调渐变，平滑呼吸）
    final glowStep = (bass / 2.0 * (_haloSteps - 1)).round().clamp(
      0,
      _haloSteps - 1,
    );
    canvas.save();
    canvas.translate(cx, cy);
    _glowPaint.shader = _glowShaders![glowStep];
    canvas.drawCircle(Offset.zero, glowRadius, _glowPaint);
    canvas.restore();

    for (var i = 0; i < rays; i++) {
      final normPos = i / rays;
      final theta = normPos * 2.0 * math.pi;
      final angle = theta + rot;
      final amp = sampleMirroredEnergy(bands, normPos) * sensitivity;
      // 三阶 + 七阶角向调制：破除左右对称，人眼能清楚看到“在转”
      final asym =
          1.0 +
          0.26 * math.sin(theta * 3.0 + rot * 1.2) +
          0.10 * math.sin(theta * 7.0 - rot * 0.9);
      _drawRay(
        canvas,
        cx,
        cy,
        angle,
        amp,
        asym,
        r,
        innerFactor: 0.22,
        outerFactor: 0.34,
        alphaScale: 1.0,
        bass: bass,
        mid: mid,
        cacheSlot: rotStep * 72 + i * 2,
      );

      // 短内芒：错开半格相位，速度略快，制造层次
      if (i.isEven) {
        final innerAngle = (i / rays) * 2.0 * math.pi + rot * 1.18 + 0.09;
        _drawRay(
          canvas,
          cx,
          cy,
          innerAngle,
          amp * 0.8,
          asym,
          r,
          innerFactor: 0.10,
          outerFactor: 0.22,
          alphaScale: 0.5,
          bass: bass,
          mid: mid,
          cacheSlot: rotStep * 72 + i * 2 + 1,
        );
      }
    }
  }

  void _drawRay(
    Canvas canvas,
    double cx,
    double cy,
    double angle,
    double amp,
    double asym,
    double r, {
    required double innerFactor,
    required double outerFactor,
    required double alphaScale,
    required double bass,
    required double mid,
    required int cacheSlot,
  }) {
    final inner = r * innerFactor * (1.0 + mid * 0.4);
    final outer = r * (outerFactor + amp * 0.46 + bass * 0.2) * asym;
    final x1 = cx + inner * math.cos(angle);
    final y1 = cy + inner * math.sin(angle);
    final x2 = cx + outer * math.cos(angle);
    final y2 = cy + outer * math.sin(angle);

    final alpha = ((0.32 + amp * 0.55) * alphaScale).clamp(0.0, 1.0);
    final level = (alpha * (_energyLevels - 1)).round();
    final bucket = _rayFadeCache[cacheSlot];
    var fade = bucket[level];
    if (fade == null) {
      final frac = (angle / (2.0 * math.pi)) % 1.0;
      fade = Color.lerp(
        palette.primary,
        palette.secondary,
        frac,
      )!.withValues(alpha: level / (_energyLevels - 1));
      bucket[level] = fade;
    }
    _strokePaint
      ..strokeWidth = lineWidth * (0.9 + 0.4 * alphaScale)
      ..strokeCap = StrokeCap.round
      ..color = fade;
    canvas.drawLine(Offset(x1, y1), Offset(x2, y2), _strokePaint);
  }

  @override
  bool shouldRepaint(covariant MilkdropPainter oldDelegate) => true;
}
