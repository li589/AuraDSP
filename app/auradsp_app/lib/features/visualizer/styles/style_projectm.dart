import 'package:material_ui/material_ui.dart';

import '../plugins/projectm_bridge_contract.dart';
import 'style_milkdrop.dart';
import 'visualizer_time_aware.dart';

/// Paints the latest native projectM RGBA frame and falls back to the existing
/// procedural painter until the native bridge produces its first frame.
class ProjectMPainter extends CustomPainter implements VisualizerTimeAware {
  final ProjectMBridge bridge;
  final MilkdropPainter fallbackPainter;

  ProjectMPainter({
    required this.bridge,
    required this.fallbackPainter,
  }) : super(repaint: bridge.frameListenable);

  /// VIZ-9（2026-11-30 增量审查）：drawImageRect 的 Paint 提升为
  /// 字段全程复用——此前每帧 Paint() 新建，违背本轮统一的 paint
  /// 零逐帧分配纪律（其余画笔均已字段化）。
  final Paint _framePaint = Paint()..filterQuality = FilterQuality.low;

  /// VIZ-9 分配回归缝：paint 的 drawImageRect 所用 Paint。
  @visibleForTesting
  Paint get debugFramePaint => _framePaint;

  @override
  void setVisualizerTime(double t) => fallbackPainter.setVisualizerTime(t);

  @override
  void paint(Canvas canvas, Size size) {
    final image = bridge.currentFrame;
    if (image == null) {
      fallbackPainter.paint(canvas, size);
      return;
    }
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final dst = Offset.zero & size;
    canvas.drawImageRect(image, src, dst, _framePaint);
  }

  @override
  bool shouldRepaint(covariant ProjectMPainter oldDelegate) =>
      oldDelegate.bridge != bridge ||
      oldDelegate.fallbackPainter != fallbackPainter;
}
