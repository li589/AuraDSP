import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/visualizer_themes.dart';
import 'visualizer_time_aware.dart';

/// 原生可视化画笔基类（2026-12-08）。
///
/// 目的：把「新增一个视效风格」需要遵守的硬性约束固化成 API，而不是留在
/// 注释里靠人记。这些约束不是风格偏好，每一条都对应一次真实的内存事故：
///
/// 1. **画笔实例必须跨帧复用**。视口按 (config, palette, 数据缓冲身份) 缓存
///    画笔实例，每帧只调 [setVisualizerTime]。若画笔在 paint 里新建 Path /
///    Paint / Shader，这些 Skia 原生对象只能等 GC finalizer 回收，核显上曾
///    涨到 2GB+（见 [VisualizerTimeAware] 的说明）。
///    → 子类必须在**构造期**建好所有 Paint / Path / Float32List，见 [buildPaint]。
///
/// 2. **禁止在 paint 里做大块分配**。一帧 2042×1294 的 RGBA 是 10MB，
///    Impeller 的 MSAA 4× 离屏 surface 是 40MB。每帧 new 一次这类缓冲，
///    30Hz 就是每秒 GB 级的分配速率。
///    → 需要缓冲就用 [Float32List] / [Path] 字段原地覆写。
///
/// 3. **本类不挂 RepaintBoundary**。视口已按「静态基底 / 氛围 / 主视效」
///    三层拆分；主视效层每帧全变，给它套 RepaintBoundary 会让 Impeller 为
///    它建独立 MSAA surface 并持续重建（实测 1.2GB，见 visualizer_viewport）。
///    → 新增风格只需实现画笔，**不要**在画笔或外层再包 boundary。
///
/// 4. **纯静态内容不要画在主视效层里**。网格、暗场、渐晕这类只在风格 /
///    调色板 / 尺寸变化时才变的内容，应由 [StaticGridPainter] 或风格自带的
///    backdrop 承担，走独立的可缓存层。混进每帧重绘的画笔里，会让那张
///    40MB surface 永远无法驻留（实测多占 300–400MB）。
///
/// 5. **时间驱动还是数据驱动要明确**。需要连续动画的风格实现
///    [VisualizerTimeAware]；只随频谱帧变化的风格不要实现它，否则视口会
///    为它挂时间轴、按帧率空转重绘。
///
/// 使用方式见 docs/10-架构/原生可视化画笔创建规范-2026-12-08.md
/// （骨架示例：[visualizer_painter_example.dart] 里的 RingSpectrumPainter）。
abstract class VisualizerPainterBase extends CustomPainter
    implements VisualizerTimeAware {
  /// 调色板。构造期传入并保持，切换配色时视口会重建画笔实例。
  final VisualizerPalette palette;

  /// 当前动画时间（秒）。由 [setVisualizerTime] 更新，子类在 paint 里读取。
  /// 仅对时间驱动风格有意义；纯数据驱动风格可忽略。
  double time = 0.0;

  /// 辉光强度（0..1），来自用户配置。
  final double bloom;

  /// 强度/灵敏度倍率，来自用户配置。
  final double sensitivity;

  VisualizerPainterBase({
    required this.palette,
    this.time = 0.0,
    this.bloom = 0.5,
    this.sensitivity = 1.0,
  });

  @override
  void setVisualizerTime(double t) {
    time = t;
  }

  /// 构造期一次性建好所有 Skia 原生对象。
  ///
  /// 子类在此创建 Paint / Path / Shader 并写入字段，**不要**在 [paint] 里创建。
  /// 默认空实现，供纯组合型子类覆盖。
  void buildPaint() {}

  /// 画布尺寸变化时调用（视口在尺寸改变时重建画笔，因此通常只在首帧触发）。
  /// 需要按尺寸缓存 Shader 的风格在此重建，避免 paint 里判断尺寸后新建。
  void onCanvasSizeChanged(Size size) {}

  /// 子类的绘制入口。基类已保证 [palette] / [time] / 配置项就绪，
  /// 实现者只需关心绘制本身。
  void paintVisualizer(Canvas canvas, Size size);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    if (size != _lastSize) {
      _lastSize = size;
      onCanvasSizeChanged(size);
    }
    paintVisualizer(canvas, size);
  }

  Size _lastSize = Size.zero;

  /// 画笔实例由视口缓存复用，数据列表与时间都是原地更新，
  /// 因此除非配置项变化（视口会重建实例），否则不需要重绘判定。
  @override
  bool shouldRepaint(covariant VisualizerPainterBase oldDelegate) =>
      oldDelegate.palette != palette ||
      oldDelegate.bloom != bloom ||
      oldDelegate.sensitivity != sensitivity;

  // ---- 供子类复用的轻量工具 -------------------------------------------

  /// 按 bloom 折算的辉光透明度。避免每个风格各写一份 clamp 逻辑。
  double get glowAlpha => (bloom * 0.16).clamp(0.0, 0.32);

  /// 辉光色（已带 alpha）。
  Color get glowColor => palette.glow.withValues(alpha: glowAlpha);

  /// 软饱和曲线 y = x / sqrt(1 + x²)，用于把过冲的频谱值压回可视范围。
  /// 静态方法，子类不必自己实现一份。
  static double softClip(double x) => x / math.sqrt(1.0 + x * x);
}
