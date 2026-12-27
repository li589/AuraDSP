// part of effects_page.dart —— 空间卡声场图（2026-12-18 UI 复核重做）
//
// 旧图固定 5 个虚拟扬声器，无法反映 4.0/5.1/6.1/7.1/5.1.2、头部跟随、
// 3D 环绕、HRIR 与输出路径。新图由 core/spatial_stage_layout.dart 的纯
// 几何模型驱动；3D 环绕用本地 ticker 做视觉演示（引擎相位按其自身时间）。
part of '../effects_page.dart';

class _SpatialStageView extends StatefulWidget {
  final double width;
  final double room;
  final double center;
  final bool active;
  final bool binauralEffective;
  final int channelCount;
  final int channelsLayout;
  final int channelsMode;
  final int motion;
  final double motionSpeed;
  final double headYaw;
  final double headPitch;
  final double elevation;
  final bool hrtfActive;
  final bool autoGain;
  final int outputTarget;
  final AuraPalette palette;

  const _SpatialStageView({
    required this.width,
    required this.room,
    required this.center,
    required this.active,
    required this.binauralEffective,
    required this.channelCount,
    required this.channelsLayout,
    required this.channelsMode,
    required this.motion,
    required this.motionSpeed,
    required this.headYaw,
    required this.headPitch,
    required this.elevation,
    required this.hrtfActive,
    required this.autoGain,
    required this.outputTarget,
    required this.palette,
  });

  @override
  State<_SpatialStageView> createState() => _SpatialStageViewState();
}

class _SpatialStageViewState extends State<_SpatialStageView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _orbit;

  @override
  void initState() {
    super.initState();
    _orbit = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    );
    PlatformAdapters.instance.window.visibleListenable.addListener(
      _onVisibilityChanged,
    );
    _syncOrbit();
  }

  void _onVisibilityChanged() => _syncOrbit();

  @override
  void didUpdateWidget(covariant _SpatialStageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.motion != widget.motion ||
        oldWidget.motionSpeed != widget.motionSpeed ||
        oldWidget.active != widget.active) {
      _syncOrbit();
    }
  }

  void _syncOrbit() {
    if (widget.active &&
        widget.motion == 2 &&
        widget.motionSpeed != 0.0 &&
        PlatformAdapters.instance.window.isVisible) {
      // RV18-APP-06：负速=逆时针，时长取绝对值、方向由 _displayYaw 符号表达。
      final ms = math.max(300, (360000 / widget.motionSpeed.abs()).round()).toInt();
      _orbit.duration = Duration(milliseconds: ms);
      if (!_orbit.isAnimating) _orbit.repeat();
    } else {
      _orbit.stop();
      _orbit.value = 0.0;
    }
  }

  double get _displayYaw {
    if (widget.motion == 2) {
      return _orbit.value * 360.0 * (widget.motionSpeed < 0 ? -1.0 : 1.0);
    }
    if (widget.motion == 1) return widget.headYaw;
    return 0.0;
  }

  double get _displayPitch {
    if (widget.motion == 2) {
      return 18.0 * math.sin(_displayYaw * math.pi / 180.0);
    }
    if (widget.motion == 1) return widget.headPitch;
    return 0.0;
  }

  @override
  void dispose() {
    PlatformAdapters.instance.window.visibleListenable.removeListener(
      _onVisibilityChanged,
    );
    _orbit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _orbit,
      builder: (context, _) => _buildStage(context),
    );
  }

  Widget _buildStage(BuildContext context) {
    final l = l10nOf(context);
    final physicalSpeaker =
        widget.outputTarget == 2 && widget.channelCount > 2;
    final showMultichannel = widget.binauralEffective ||
        (widget.channelCount > 2 && (widget.channelsMode == 1 || physicalSpeaker));
    final layout = buildSpatialStageLayout(
      binauralEffective: showMultichannel,
      channelCount: widget.channelCount,
      channelsLayout: widget.channelsLayout,
      width: widget.width,
      headYaw: _displayYaw,
      headPitch: _displayPitch,
      elevation: widget.elevation,
    );
    final layoutLabel = spatialLayoutLabel(
        widget.channelCount, widget.channelsLayout);

    final title = widget.binauralEffective
        ? '${l.spatialBinaural} · ${layout.layoutLabel}'
        : (physicalSpeaker
            ? '${l.spatialOutputSpeakers} · ${layout.layoutLabel}'
            : (layout.multichannel
                ? '${l.channelsDiscrete} · ${layout.layoutLabel}'
                : l.fxSpatialStageTitle));

    String path;
    if (widget.binauralEffective) {
      path = l.spatialOutputHeadphones;
    } else if (physicalSpeaker) {
      final mode = widget.channelsMode == 0
          ? l.channelsMatrix
          : l.channelsDiscrete;
      // APP-20（2026-12-21）：矩阵路径折叠成 L/R，作用于折叠后的 L/R（与卡
      // 提示 spatialHintMatrixPath 一致），只有离散模式才是仅 FL/FR。
      path = widget.channelsMode == 1
          ? '$mode · $layoutLabel · ${l.fxSpatialOnlyFront}'
          : '$mode · $layoutLabel';
    } else if (widget.channelCount > 2) {
      final mode = widget.channelsMode == 0
          ? l.channelsMatrix
          : l.channelsDiscrete;
      path = widget.channelsMode == 0
          ? '$mode · $layoutLabel'
          : '$mode · $layoutLabel · ${l.fxSpatialOnlyFront}';
    } else {
      path = '';
    }

    final statusParts = <String>[
      if (widget.motion == 2)
        '${l.spatialMotionOrbit} ${widget.motionSpeed.round()}°/s',
      if (widget.motion == 1)
        '${l.spatialHeadAzim} ${_displayYaw.round()}°',
      if (widget.hrtfActive) 'HRIR',
      if (widget.autoGain) l.spatialAutoGain,
    ];
    final status = statusParts.isEmpty
        ? l.fxSpatialEqLoudness
        : statusParts.join(' · ');
    final metric = '${layout.layoutLabel} · '
        '${l.fxSpatialWidthRoom('${(widget.width * 100).round()}', '${(widget.room * 100).round()}')}';

    final semanticSources = layout.sources.map((s) => s.label).join('/');
    return Semantics(
      key: const ValueKey('spatial.stage'),
      container: true,
      label: '$title · $path · $status · $semanticSources',
      child: ExcludeSemantics(
        child: Container(
          width: double.infinity,
          height: 178,
          decoration: BoxDecoration(
            color: widget.palette.panel.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(AuraRadius.sm),
            border: Border.all(
                color: widget.palette.hairline.withValues(alpha: 0.4),
                width: 1.0),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AuraRadius.sm),
            child: RepaintBoundary(
              child: CustomPaint(
                size: const Size(double.infinity, 178),
                painter: _SpatialStagePainter(
                  textScale: MediaQuery.textScalerOf(context)
                      .scale(1)
                      .clamp(1.0, 1.6),
                  title: title,
                  path: path,
                  status: status,
                  metric: metric,
                  layout: layout,
                  width: widget.width,
                  room: widget.room,
                  center: widget.center,
                  palette: widget.palette,
                  active: widget.active,
                  frontOnly:
                      !widget.binauralEffective &&
                      widget.channelCount > 2 &&
                      widget.channelsMode == 1,
                  showOrbit: widget.motion == 2 && widget.motionSpeed != 0,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpatialStagePainter extends CustomPainter {
  final double textScale;
  final String title;
  final String path;
  final String status;
  final String metric;
  final SpatialStageLayout layout;
  final double width;
  final double room;
  final double center;
  final AuraPalette palette;
  final bool active;
  final bool frontOnly;
  final bool showOrbit;

  _SpatialStagePainter({
    this.textScale = 1,
    required this.title,
    required this.path,
    required this.status,
    required this.metric,
    required this.layout,
    required this.width,
    required this.room,
    required this.center,
    required this.palette,
    required this.active,
    required this.frontOnly,
    required this.showOrbit,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    // 文字全部由 widget 传入（本 painter 不依赖 context/localizations）。
    final cx = w / 2;
    final hasPath = path.isNotEmpty;
    final topReserve = hasPath ? 40.0 : 22.0;
    final availH = h - topReserve;
    final cy = topReserve + availH * 0.55;
    final soundstageR = math.min(w * 0.34, availH * 0.38);

    final titleTp = TextPainter(
      text: TextSpan(
        text: title,
        style: monoOf(palette,
                size: 9 * textScale,
                color: palette.textDim.withValues(alpha: 0.72))
            .copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
      // APP-20（2026-12-21）：标题不限宽会顶出舞台（与 path 行不同源）。
    )..layout(maxWidth: w - 24.0);
    titleTp.paint(canvas, const Offset(12.0, 8.0));

    if (hasPath) {
      final pathTp = TextPainter(
        text: TextSpan(
          text: path,
          style: monoOf(palette,
              size: 8.2 * textScale,
              color: palette.textDim.withValues(alpha: 0.55)),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: w - 24.0);
      pathTp.paint(canvas, const Offset(12.0, 22.0));
    }

    final metricTp = TextPainter(
      text: TextSpan(
        text: metric,
        style: monoOf(palette,
                size: 8.5 * textScale,
                color: active
                    ? palette.accent
                    : palette.textDim.withValues(alpha: 0.5))
            .copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final metricX = w - 12.0 - metricTp.width;
    if (metricX > 12.0 + titleTp.width + 10.0) {
      metricTp.paint(canvas, Offset(metricX, 8.0));
    }

    // ── 声波场圆环 ──
    final ringPaint = Paint()
      ..color = palette.hairline.withValues(alpha: active ? 0.22 : 0.10)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (final frac in const [0.35, 0.65, 1.0]) {
      canvas.drawCircle(Offset(cx, cy), soundstageR * frac, ringPaint);
    }

    // ── 张角锥（随 width 展开）──
    final halfDeg = (28.0 + 38.0 * (width - 0.5)).clamp(25.0, 75.0);
    final halfRad = halfDeg * math.pi / 180.0;
    final conePath = Path()
      ..moveTo(cx, cy)
      ..arcTo(
        Rect.fromCircle(center: Offset(cx, cy), radius: soundstageR),
        -math.pi / 2.0 - halfRad,
        halfRad * 2.0,
        false,
      )
      ..close();
    final coneShader = RadialGradient(
      center: Alignment.center,
      radius: 0.85,
      colors: [
        active
            ? palette.accent.withValues(alpha: 0.20)
            : palette.textDim.withValues(alpha: 0.05),
        active
            ? palette.accent.withValues(alpha: 0.02)
            : Colors.transparent,
      ],
    ).createShader(
        Rect.fromCircle(center: Offset(cx, cy), radius: soundstageR));
    canvas.drawPath(
        conePath, Paint()..shader = coneShader..style = PaintingStyle.fill);
    final rayPaint = Paint()
      ..color = (active ? palette.accent : palette.textDim)
          .withValues(alpha: 0.25)
      ..strokeWidth = 0.8;
    canvas.drawLine(
        Offset(cx, cy),
        Offset(cx + soundstageR * math.sin(-halfRad),
            cy - soundstageR * math.cos(-halfRad)),
        rayPaint);
    canvas.drawLine(
        Offset(cx, cy),
        Offset(cx + soundstageR * math.sin(halfRad),
            cy - soundstageR * math.cos(halfRad)),
        rayPaint);

    // ── 中置聚焦光束 ──
    if (active && center > 0.05) {
      const beamHalfRad = 12.0 * math.pi / 180.0;
      final beamPath = Path()
        ..moveTo(cx, cy)
        ..arcTo(
          Rect.fromCircle(center: Offset(cx, cy), radius: soundstageR * 0.95),
          -math.pi / 2.0 - beamHalfRad,
          beamHalfRad * 2.0,
          false,
        )
        ..close();
      canvas.drawPath(
        beamPath,
        Paint()
          ..color = palette.accent2.withValues(alpha: 0.12 * center)
          ..style = PaintingStyle.fill,
      );
    }

    // ── 房间扩散微粒 ──
    if (active && room > 0.02) {
      final particlePaint = Paint()..style = PaintingStyle.fill;
      const particleCount = 24;
      for (var i = 0; i < particleCount; i++) {
        final seedAngle = (i * 13.37) % (2 * math.pi);
        final baseDist =
            soundstageR * (0.8 + 0.35 * room * (((i * 7) % 10) / 10.0));
        final px = cx + baseDist * math.cos(seedAngle);
        final py = cy + baseDist * math.sin(seedAngle);
        if (px >= 6 && px <= w - 6 && py >= 6 && py <= h - 6) {
          final alpha = (0.15 +
                  0.35 *
                      (1.0 -
                          ((baseDist - soundstageR) / soundstageR)
                              .clamp(0.0, 1.0))) *
              room;
          particlePaint.color =
              palette.accent.withValues(alpha: alpha.clamp(0.05, 0.40));
          canvas.drawCircle(Offset(px, py), 1.1, particlePaint);
        }
      }
    }

    // ── 路径源（按模型动态绘制）──
    for (final s in layout.sources) {
      final proj = spatialStageProject(
        s.azimuthDeg,
        s.elevationDeg,
        height: s.isHeight,
      );
      final sx = cx + soundstageR * proj.x;
      final sy = cy + soundstageR * proj.y;
      // APP-20（2026-12-21）：C 源独立色（此前与环绕同色，中置难辨）。
      final col = s.kind == SpatialStageKind.front
          ? palette.accent
          : s.kind == SpatialStageKind.center
              ? palette.warning
              : palette.accent2;
      final inScope =
          !frontOnly || s.label == 'FL' || s.label == 'FR';

      if (s.isHeight) {
        // 高度层用虚线投影到地面，明确它是“顶置”而非普通环绕。
        final ground = spatialStageProject(
          s.azimuthDeg,
          0.0,
          height: false,
        );
        final gy = cy + soundstageR * ground.y;
        final stemPaint = Paint()
          ..color = palette.accent2.withValues(alpha: active ? 0.35 : 0.12)
          ..strokeWidth = 0.8;
        _dashedLine(canvas, Offset(sx, sy + 5), Offset(sx, gy), stemPaint);
      } else {
        final ray = Paint()
          ..color = col.withValues(alpha: active ? 0.10 : 0.04)
          ..strokeWidth = 0.6;
        canvas.drawLine(Offset(cx, cy), Offset(sx, sy), ray);
      }

      if (active && inScope) {
        canvas.drawCircle(
          Offset(sx, sy),
          6.0,
          Paint()
            ..color = col.withValues(alpha: 0.30)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0),
        );
      }
      canvas.drawCircle(
        Offset(sx, sy),
        4.5,
        Paint()
          ..color = palette.panelRaised
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        Offset(sx, sy),
        4.5,
        Paint()
          ..color = (active && inScope)
              ? col
              : palette.textDim.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      canvas.drawCircle(
        Offset(sx, sy),
        1.8,
        Paint()
          ..color = (active && inScope) ? col : palette.textDim
          ..style = PaintingStyle.fill,
      );

      final labelTp = TextPainter(
        text: TextSpan(
          text: s.label,
          style: monoOf(palette,
                  size: 8.5 * textScale,
                  color: (active && inScope) ? col : palette.textDim)
              .copyWith(fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      labelTp.paint(canvas,
          Offset(sx - labelTp.width / 2, sy - 9.0 - labelTp.height));
    }

    // ── 听者头部 ──
    final headRadius = 7.0;
    final earPaint = Paint()
      ..color = (active ? palette.accent : palette.textDim)
          .withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawArc(
        Rect.fromCircle(center: Offset(cx - headRadius, cy), radius: 2.5),
        math.pi * 0.5,
        math.pi,
        false,
        earPaint);
    canvas.drawArc(
        Rect.fromCircle(center: Offset(cx + headRadius, cy), radius: 2.5),
        -math.pi * 0.5,
        math.pi,
        false,
        earPaint);
    canvas.drawCircle(
        Offset(cx, cy),
        headRadius,
        Paint()
          ..color = palette.panelRaised
          ..style = PaintingStyle.fill);
    canvas.drawCircle(
        Offset(cx, cy),
        headRadius,
        Paint()
          ..color = active ? palette.accent : palette.textDim.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2);
    final notch = Path()
      ..moveTo(cx - 2.5, cy - headRadius)
      ..lineTo(cx + 2.5, cy - headRadius)
      ..lineTo(cx, cy - headRadius - 3.5)
      ..close();
    canvas.drawPath(
        notch,
        Paint()
          ..color = active ? palette.accent : palette.textDim
          ..style = PaintingStyle.fill);

    if (showOrbit) {
      final orbitPaint = Paint()
        ..color = palette.accent2.withValues(alpha: 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8;
      _dashedCircle(canvas, Offset(cx, cy), soundstageR * 0.72, orbitPaint);
    }

    // ── 底部状态 ──
    final tagTp = TextPainter(
      text: TextSpan(
        text: status,
        style: monoOf(palette,
            size: 8.2 * textScale,
            color: palette.textDim.withValues(alpha: 0.5)),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: w - 20.0);
    tagTp.paint(canvas,
        Offset(cx - tagTp.width / 2, h - 11.0 - tagTp.height));
  }

  void _dashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1) return;
    const dash = 4.0;
    const gap = 3.0;
    var t = 0.0;
    while (t < len) {
      final t2 = math.min(t + dash, len);
      canvas.drawLine(
        Offset(a.dx + dx * t / len, a.dy + dy * t / len),
        Offset(a.dx + dx * t2 / len, a.dy + dy * t2 / len),
        paint,
      );
      t += dash + gap;
    }
  }

  void _dashedCircle(Canvas canvas, Offset c, double r, Paint paint) {
    const segments = 28;
    for (var i = 0; i < segments; i += 2) {
      final a0 = i * 2 * math.pi / segments;
      final a1 = (i + 1) * 2 * math.pi / segments;
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), a0,
          a1 - a0, false, paint);
    }
  }

  @override
  bool shouldRepaint(_SpatialStagePainter old) =>
      old.width != width ||
      old.room != room ||
      old.center != center ||
      old.active != active ||
      old.title != title ||
      old.path != path ||
      old.status != status ||
      old.metric != metric ||
      old.textScale != textScale ||
      old.palette != palette ||
      old.frontOnly != frontOnly ||
      old.showOrbit != showOrbit ||
      !_sameLayout(old.layout, layout);

  bool _sameLayout(SpatialStageLayout a, SpatialStageLayout b) {
    if (a.layoutLabel != b.layoutLabel) return false;
    if (a.sources.length != b.sources.length) return false;
    for (var i = 0; i < a.sources.length; i++) {
      final x = a.sources[i];
      final y = b.sources[i];
      if (x.label != y.label ||
          x.azimuthDeg != y.azimuthDeg ||
          x.elevationDeg != y.elevationDeg ||
          x.kind != y.kind) {
        return false;
      }
    }
    return true;
  }
}
