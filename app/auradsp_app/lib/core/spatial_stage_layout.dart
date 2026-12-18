// spatial_stage_layout.dart — 空间卡声场图的纯几何模型（2026-12-18 UI 复核）
//
// 目的：让声场图反映真实路径，而不是固定 5.0：
//   - 虚拟立体声路径：5.0（L/C/R/Ls/Rs）；
//   - 多声道双耳：4.0/5.1/6.1/7.1/5.1.2（TFL/TFR 高度层）；
//   - headYaw/headPitch 已按引擎姿态语义（源方位 = 基准*width - 头部偏航）；
//   - 纯 Dart、无 Flutter 依赖，便于单测。
import 'dart:math' as math;

enum SpatialStageKind { front, center, surround, back, height }

class SpatialStageSource {
  final String label;
  final double azimuthDeg; // 已旋转/换算后的相对听者方位
  final double elevationDeg; // 相对听者仰角
  final SpatialStageKind kind;

  const SpatialStageSource({
    required this.label,
    required this.azimuthDeg,
    required this.elevationDeg,
    required this.kind,
  });

  bool get isHeight => kind == SpatialStageKind.height;
}

class SpatialStageLayout {
  final List<SpatialStageSource> sources;
  final String layoutLabel; // 5.0 / 4.0 / 5.1 / 6.1 / 7.1 / 5.1.2
  final bool multichannel;

  const SpatialStageLayout({
    required this.sources,
    required this.layoutLabel,
    required this.multichannel,
  });

  int get heightCount => sources.where((s) => s.isHeight).length;
}

/// 仅返回声道布局标签（用于非双耳路径的路径说明，不代表声场图源表）。
String spatialLayoutLabel(int channelCount, int channelsLayout) {
  if (channelCount == 8) {
    return channelsLayout == 1 ? '5.1.2' : '7.1';
  }
  if (channelCount == 7) return '6.1';
  if (channelCount == 6) return '5.1';
  if (channelCount == 4) return '4.0';
  if (channelCount == 2) return '2.0';
  return '未支持';
}

double spatialStageWrapDeg(double deg) {
  while (deg > 180.0) {
    deg -= 360.0;
  }
  while (deg < -180.0) {
    deg += 360.0;
  }
  return deg;
}

/// 构建声场图源表。
///
/// [binauralEffective] 必须传引擎实际生效的双耳状态（含输出目标/声道数/
/// enable 门控），而不是原始开关。非双耳时本卡只呈现虚拟 5.0。
SpatialStageLayout buildSpatialStageLayout({
  required bool binauralEffective,
  required int channelCount,
  required int channelsLayout,
  required double width,
  required double headYaw,
  required double headPitch,
  required double elevation,
}) {
  final w = width.clamp(0.5, 1.5);
  final yaw = spatialStageWrapDeg(headYaw);
  final elBase = (elevation - headPitch).clamp(-90.0, 90.0);
  final elHeight = (30.0 + elevation - headPitch).clamp(-90.0, 90.0);

  SpatialStageSource src(String label, double baseAz, double el,
      SpatialStageKind kind, {bool center = false}) {
    final az = center
        ? spatialStageWrapDeg(-yaw)
        : spatialStageWrapDeg(baseAz * w - yaw);
    return SpatialStageSource(
      label: label,
      azimuthDeg: az,
      elevationDeg: el,
      kind: kind,
    );
  }

  if (!binauralEffective) {
    return SpatialStageLayout(
      layoutLabel: '5.0',
      multichannel: false,
      sources: [
        src('L', -30.0, elBase, SpatialStageKind.front),
        src('C', 0.0, elBase, SpatialStageKind.center, center: true),
        src('R', 30.0, elBase, SpatialStageKind.front),
        src('Ls', -110.0, elBase, SpatialStageKind.surround),
        src('Rs', 110.0, elBase, SpatialStageKind.surround),
      ],
    );
  }

  final sources = <SpatialStageSource>[];
  var label = '5.1';
  switch (channelCount) {
    case 4:
      label = '4.0';
      sources.addAll([
        src('FL', -30.0, elBase, SpatialStageKind.front),
        src('FR', 30.0, elBase, SpatialStageKind.front),
        src('BL', -150.0, elBase, SpatialStageKind.back),
        src('BR', 150.0, elBase, SpatialStageKind.back),
      ]);
      break;
    case 6:
      label = '5.1';
      sources.addAll([
        src('FL', -30.0, elBase, SpatialStageKind.front),
        src('FR', 30.0, elBase, SpatialStageKind.front),
        src('C', 0.0, elBase, SpatialStageKind.center, center: true),
        src('SL', -110.0, elBase, SpatialStageKind.surround),
        src('SR', 110.0, elBase, SpatialStageKind.surround),
      ]);
      break;
    case 7:
      label = '6.1';
      sources.addAll([
        src('FL', -30.0, elBase, SpatialStageKind.front),
        src('FR', 30.0, elBase, SpatialStageKind.front),
        src('C', 0.0, elBase, SpatialStageKind.center, center: true),
        src('SL', -110.0, elBase, SpatialStageKind.surround),
        src('SR', 110.0, elBase, SpatialStageKind.surround),
        src('BC', 180.0, elBase, SpatialStageKind.back),
      ]);
      break;
    case 8:
      if (channelsLayout == 1) {
        label = '5.1.2';
        sources.addAll([
          src('FL', -30.0, elBase, SpatialStageKind.front),
          src('FR', 30.0, elBase, SpatialStageKind.front),
          src('C', 0.0, elBase, SpatialStageKind.center, center: true),
          src('SL', -110.0, elBase, SpatialStageKind.surround),
          src('SR', 110.0, elBase, SpatialStageKind.surround),
          src('TFL', -30.0, elHeight, SpatialStageKind.height),
          src('TFR', 30.0, elHeight, SpatialStageKind.height),
        ]);
      } else {
        label = '7.1';
        sources.addAll([
          src('FL', -30.0, elBase, SpatialStageKind.front),
          src('FR', 30.0, elBase, SpatialStageKind.front),
          src('C', 0.0, elBase, SpatialStageKind.center, center: true),
          src('SL', -110.0, elBase, SpatialStageKind.surround),
          src('SR', 110.0, elBase, SpatialStageKind.surround),
          src('BL', -150.0, elBase, SpatialStageKind.back),
          src('BR', 150.0, elBase, SpatialStageKind.back),
        ]);
      }
      break;
    default:
      // 引擎只接受 4/6/8 多声道双耳；未知宽度回退虚拟 5.0，避免画出
      // 与真实路径不符的“假多声道”。
      return buildSpatialStageLayout(
        binauralEffective: false,
        channelCount: 2,
        channelsLayout: 0,
        width: width,
        headYaw: headYaw,
        headPitch: headPitch,
        elevation: elevation,
      );
  }

  return SpatialStageLayout(
    sources: sources,
    layoutLabel: label,
    multichannel: true,
  );
}

/// 投影到 2D 雷达图：方位→横向，仰角→纵向抬升；高度层再额外上移。
///
/// 返回值是相对舞台半径 [radius] 的归一化坐标 (x,y)，y 负值向上。
({double x, double y}) spatialStageProject(double azDeg, double elDeg,
    {required bool height}) {
  final az = azDeg * math.pi / 180.0;
  final el = elDeg * math.pi / 180.0;
  final shrink = math.cos(el).clamp(0.35, 1.0);
  final x = math.sin(az) * shrink;
  var y = -math.cos(az) * shrink;
  // 高度层：额外抬到舞台上方，避免与前置声道完全重叠；普通声道只做
  // 轻微仰角偏移，保留雷达图的俯视直觉。
  y -= height ? 0.42 + 0.12 * math.sin(el) : 0.10 * math.sin(el);
  return (x: x, y: y);
}
