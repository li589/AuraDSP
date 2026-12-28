// part of effects_page.dart —— P1 按卡拆分，纯搬运零改行。
// 共享 import 与 EffectsPage/ValueSlider 见父文件。
part of '../effects_page.dart';
/* ---- 07 Tube Simulator (电子管模拟器) ---- */

class _TubeCard extends StatelessWidget {
  final AppModel model;
  const _TubeCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    return SectionCard(
      index: kEffectCardIndex['tube'],
      title: l.tubeTitle,
      titleTooltip: l.tubeHint,
      collapsed: !model.tubeOn,
      latencyMs: model.componentLatency('tube').ms,
      latencyEnabled: model.isSectionEnabled('tube'),
      latencyMeasured: model.componentLatency('tube').measured,
      latencyEstimated: model.componentLatency('tube').estimated,
      latencyMode: model.componentLatency('tube').mode,
      latencyProbing: model.isProbingLatency('tube'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('tube')
          ? () => model.refreshComponentLatency('tube')
          : null,
      latencyTick: model.getComponentLatencyTick('tube'),
      trailing: ParamSwitch(
        param: ParamRegistry.tubeEnable,
        model: model,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 商业级电子管非线性传递曲线与谐波能量谱
          _TubeScope(model: model, palette: p),
          const SizedBox(height: AuraSpace.sm),
          // 饱和驱动度 (Drive / Saturation)
          ParamSlider(
            param: ParamRegistry.tubeGain,
            model: model,
            customLabel: l.tubeDrive,
            infoMessage: l.tubeHintColor,
          ),
          const SizedBox(height: AuraSpace.md),
          // 电子管音色风格 — 自适应标签/选项行
          ParamLabeledChoiceRow(
            param: ParamRegistry.tubeStyle,
            model: model,
            label: l.tubeStyle,
            labels: [l.tubeStyleTriode, l.tubeStylePentode, l.tubeStyleTape],
          ),
          const SizedBox(height: AuraSpace.md),
          // 过采样开关已移除：立体声走 vendor 六频带电子管，是否过采样由
          // VTInit 按采样率决定，tube.oversample 只作用于离散多声道路径。
          // 保留引擎默认 1（2x），离散多声道恒为高精度，避免假控件。
          _TubeAdvanced(model: model),
        ],
      ),
    );
  }
}

class _TubeAdvanced extends StatelessWidget {
  final AppModel model;
  const _TubeAdvanced({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final m = model;
    return AdvancedSection(
              traceId: 'tube.advanced',
      summary:
          '${l.fxTubeMixComp((m.tubeMix * 100).toStringAsFixed(0), '${m.tubeCompensation >= 0 ? "+" : ""}${m.tubeCompensation.toStringAsFixed(1)}')} · ${_fxAgc(l, m.tubeAutoGain)} · ${_fxDb(m.tubeOutputGain)}',
      builder: (context) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ParamSlider(
              param: ParamRegistry.tubeMix,
              model: m,
              customLabel: l.tubeMix,
            ),
            const SizedBox(height: AuraSpace.sm),
            ParamSlider(
              param: ParamRegistry.tubeCompensation,
              model: m,
              customLabel: l.tubeCompensation,
              infoMessage: l.tubeHintTrim,
            ),
            const SizedBox(height: AuraSpace.md),
            // 声道路由（2026-12-27：与 gate 的 F-11 同口径，移到输出增益外框
            // 之前——OutputGainFrame 必须固定置于卡片最末尾，AGENT.md §3.5-2）
            ChannelRoutingSelector(
              model: m,
              paramKey: 'tube.channels',
            ),
            const SizedBox(height: AuraSpace.sm),
            // 输出级外框（自动增益补偿与输出增益门）
            OutputGainFrame(
              child: Column(
                children: [
                  ParamAutoGainRow(
                    param: ParamRegistry.tubeAutoGain,
                    model: m,
                    label: l.autoGainCompensation,
                    tooltip: l.autoGainCompensationTooltip,
                  ),
                  const SizedBox(height: AuraSpace.xs),
                  ParamSlider(
                    param: ParamRegistry.tubeOutputGain,
                    model: m,
                    customLabel: l.outputGainGate,
                    infoMessage: l.outputGainGateTooltip,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 商业级电子管非线性传递曲线与泛音谱示波器
class _TubeScope extends StatelessWidget {
  final AppModel model;
  final AuraPalette palette;

  const _TubeScope({
    required this.model,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    // 左图标题只保留 TRANSFER: TRIODE/PENTODE/TAPE——不带
    //「（偶次/奇次谐波）」括号说明（用户裁定 2026-12-04）。
    final l = l10nOf(context);
    final styleStem = switch (model.tubeStyle) {
      0 => l.fxTubeStyleTriode,
      1 => l.fxTubeStylePentode,
      _ => l.fxTubeStyleTape,
    };
    return Container(
      width: double.infinity,
      height: 114,
      decoration: BoxDecoration(
        color: palette.panel.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: palette.hairline.withValues(alpha: 0.4), width: 1.0),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        child: RepaintBoundary(
          child: CustomPaint(
            size: const Size(double.infinity, 114),
            painter: _TubeScopePainter(
              textScale: MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6),
              l: l,
              active: model.tubeOn,
              driveDb: model.tubeGain,
              style: model.tubeStyle,
              styleLabel: styleStem,
              palette: palette,
              // 窄屏（<600）：两图合成一张——主曲线 + 右下小型谐波占比条。
              compact: context.isCompactWidth,
            ),
          ),
        ),
      ),
    );
  }
}

class _TubeScopePainter extends CustomPainter {
  final double textScale; // UX-FX-03 随系统文字缩放
  final AppLocalizations l;
  final bool active;
  final double driveDb;
  final int style; // 0: 三极管, 1: 五极管, 2: 磁带温润
  final String styleLabel; // TRANSFER 标题的样式名（不带谐波括注）
  final AuraPalette palette;
  final bool compact;

  _TubeScopePainter({
    this.textScale = 1,
    required this.l,
    required this.active,
    required this.driveDb,
    required this.style,
    required this.styleLabel,
    required this.palette,
    required this.compact,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final normDrive = ((driveDb - (-3.0)) / (12.0 - (-3.0))).clamp(0.0, 1.0);
    if (compact) {
      _paintCompact(canvas, size, normDrive);
      return;
    }
    final leftW = w * 0.52;

    // ── 1. Left Section: 非线性软削波/饱和传递曲线 ──
    const leftPad = 14.0;
    final plotW = leftW - 24.0;
    const topPad = 18.0;
    final plotH = h - topPad - 16.0;
    final cx = leftPad + plotW / 2.0;
    final cy = topPad + plotH / 2.0;
    final halfW = plotW / 2.0;
    final halfH = plotH / 2.0;

    // Title at top left
    final titleTp = TextPainter(
      text: TextSpan(
        text: l.fxTubeTransfer(styleLabel),
        style: monoOf(palette, size: 9 * textScale, color: palette.textDim.withValues(alpha: 0.7))
            .copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    titleTp.paint(canvas, const Offset(leftPad, 5.0));

    // Axes
    final axisPaint = Paint()
      ..color = palette.hairline.withValues(alpha: 0.22)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(leftPad, cy), Offset(leftPad + plotW, cy), axisPaint);
    canvas.drawLine(Offset(cx, topPad), Offset(cx, topPad + plotH), axisPaint);

    // Diagonal 1:1 linear reference line (dashed or faint)
    final refPaint = Paint()
      ..color = palette.hairline.withValues(alpha: 0.3)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(leftPad, topPad + plotH), Offset(leftPad + plotW, topPad), refPaint);

    // Sigmoid Transfer Curve Points
    const steps = 60;
    final curvePoints = <Offset>[];
    for (var i = 0; i <= steps; i++) {
      final t = (i / steps.toDouble()) * 2.0 - 1.0; // [-1.0, 1.0]
      final px = cx + t * halfW;
      double yOut = t;

      if (style == 0) {
        // Triode: Asymmetric saturation (more rounding on positive peaks)
        if (t >= 0) {
          final k = 1.0 + 1.8 * normDrive;
          yOut = (math.exp(k * t) - math.exp(-k * t)) / (math.exp(k * t) + math.exp(-k * t));
          final normK = (math.exp(k) - math.exp(-k)) / (math.exp(k) + math.exp(-k));
          yOut /= normK;
        } else {
          yOut = t * (1.0 - 0.15 * normDrive);
        }
      } else if (style == 1) {
        // Pentode: Symmetric sharp knee saturation
        final k = 1.2 + 2.5 * normDrive;
        yOut = (math.exp(k * t) - math.exp(-k * t)) / (math.exp(k * t) + math.exp(-k * t));
        final normK = (math.exp(k) - math.exp(-k)) / (math.exp(k) + math.exp(-k));
        yOut /= normK;
      } else {
        // Tape: Smooth algebraic sigmoid
        final k = 0.8 * normDrive;
        yOut = (t * (1.0 + k)) / (1.0 + t.abs() * k);
      }

      final py = cy - yOut.clamp(-1.0, 1.0) * halfH;
      curvePoints.add(Offset(px, py));
    }

    final curvePath = Path()..moveTo(curvePoints.first.dx, curvePoints.first.dy);
    for (final pt in curvePoints) {
      curvePath.lineTo(pt.dx, pt.dy);
    }
    final curvePaint = Paint()
      ..color = active ? palette.accent : palette.textDim
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(curvePath, curvePaint);

    // ── 2. Center Divider ──
    final divPaint = Paint()
      ..color = palette.hairline.withValues(alpha: 0.3)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(leftW, 8.0), Offset(leftW, h - 8.0), divPaint);

    // ── 3. Right Section: 泛音能量分布谱柱状图 ──
    final rightTitleTp = TextPainter(
      text: TextSpan(
        text: l.fxTubeHarmonic,
        style: monoOf(palette, size: 9 * textScale, color: palette.textDim.withValues(alpha: 0.7))
            .copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    rightTitleTp.paint(canvas, Offset(leftW + 12.0, 5.0));

    // 4 Bars: f0, 2nd, 3rd, 4th+
    final barW = 14.0;
    final barTrackH = h - 42.0;
    final barBaseY = h - 20.0;
    final barSpacing = (w - leftW - 24.0 - 4 * barW) / 3.0;

    // Harmonic levels
    final hLevels = <double>[];
    hLevels.add(1.0); // f0: base 100%
    if (style == 0) {
      // Triode: high 2nd, low 3rd
      hLevels.add((0.18 + 0.68 * normDrive).clamp(0.05, 1.0));
      hLevels.add((0.04 + 0.22 * normDrive).clamp(0.02, 1.0));
      hLevels.add((0.02 + 0.12 * normDrive).clamp(0.01, 1.0));
    } else if (style == 1) {
      // Pentode: high 3rd, moderate 2nd
      hLevels.add((0.08 + 0.25 * normDrive).clamp(0.04, 1.0));
      hLevels.add((0.20 + 0.72 * normDrive).clamp(0.08, 1.0));
      hLevels.add((0.06 + 0.30 * normDrive).clamp(0.03, 1.0));
    } else {
      // Tape: balanced warm 2nd & 3rd
      hLevels.add((0.14 + 0.42 * normDrive).clamp(0.05, 1.0));
      hLevels.add((0.15 + 0.48 * normDrive).clamp(0.06, 1.0));
      hLevels.add((0.03 + 0.16 * normDrive).clamp(0.02, 1.0));
    }

    final barColors = [
      palette.textDim,
      palette.warning, // 2nd: Warmth Amber
      palette.accent2, // 3rd: Bite / Edge
      palette.accent,  // 4th+: High order
    ];
    final barLabels = ['f0', '2nd', '3rd', '4th+'];

    for (var b = 0; b < 4; b++) {
      final bx = leftW + 12.0 + b * (barW + barSpacing);
      final level = hLevels[b];
      final fillH = barTrackH * level;
      final fillY = barBaseY - fillH;

      // Slot Track Background
      final trackPaint = Paint()
        ..color = palette.panelRaised.withValues(alpha: 0.6)
        ..style = PaintingStyle.fill;
      final trackRRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(bx, barBaseY - barTrackH, barW, barTrackH),
        const Radius.circular(2.5),
      );
      canvas.drawRRect(trackRRect, trackPaint);

      // Filled Pillar
      final barColor = active ? barColors[b] : palette.textDim;
      final fillPaint = Paint()
        ..color = (b == 0)
            ? barColor.withValues(alpha: active ? 0.35 : 0.15)
            : barColor.withValues(alpha: active ? 0.75 : 0.25)
        ..style = PaintingStyle.fill;
      final fillRRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(bx, fillY, barW, fillH),
        const Radius.circular(2.5),
      );
      canvas.drawRRect(fillRRect, fillPaint);

      // Top Highlight Cap
      if (active && b > 0) {
        final capPaint = Paint()
          ..color = barColor
          ..style = PaintingStyle.fill;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(bx, fillY, barW, 2.0),
            const Radius.circular(1.0),
          ),
          capPaint,
        );
      }

      // Monospace label below
      final labelTp = TextPainter(
        text: TextSpan(
          text: barLabels[b],
          style: monoOf(palette, size: 9 * textScale, color: (active && b > 0) ? barColor : palette.textDim)
              .copyWith(fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      labelTp.paint(canvas, Offset(bx + (barW - labelTp.width) / 2.0, barBaseY + 3.0));
    }
  }

  /// 窄屏合成图：主曲线占左侧，右下角 4 根小型谐波占比条；
  /// 不显示 HARMONIC SPECTRUM 标题（用户裁定 2026-12-04）。
  void _paintCompact(Canvas canvas, Size size, double normDrive) {
    final w = size.width;
    final h = size.height;
    const leftPad = 12.0;
    const topPad = 16.0;
    const bottomPad = 12.0;
    const barsAreaW = 62.0;
    final plotW = math.max(40.0, w - leftPad - barsAreaW - 8.0);
    final plotH = h - topPad - bottomPad;
    final cx = leftPad + plotW / 2.0;
    final cy = topPad + plotH / 2.0;
    final halfW = plotW / 2.0;
    final halfH = plotH / 2.0;

    final titleTp = TextPainter(
      text: TextSpan(
        text: l.fxTubeTransfer(styleLabel),
        style: monoOf(
          palette,
          size: 9 * textScale,
          color: palette.textDim.withValues(alpha: 0.7),
        ).copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    titleTp.paint(canvas, const Offset(leftPad, 4.0));

    final axisPaint = Paint()
      ..color = palette.hairline.withValues(alpha: 0.22)
      ..strokeWidth = 0.8;
    canvas.drawLine(
        Offset(leftPad, cy), Offset(leftPad + plotW, cy), axisPaint);
    canvas.drawLine(
        Offset(cx, topPad), Offset(cx, topPad + plotH), axisPaint);
    final refPaint = Paint()
      ..color = palette.hairline.withValues(alpha: 0.3)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(leftPad, topPad + plotH),
        Offset(leftPad + plotW, topPad), refPaint);

    final pts = _transferPoints(normDrive, cx, cy, halfW, halfH);
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final pt in pts) {
      path.lineTo(pt.dx, pt.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = active ? palette.accent : palette.textDim
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final levels = _harmonicLevels(normDrive);
    final barColors = [
      palette.textDim,
      palette.warning,
      palette.accent2,
      palette.accent,
    ];
    const barW = 9.0;
    const gap = 5.0;
    const trackH = 38.0;
    final totalW = barW * 4 + gap * 3;
    final x0 = w - 10.0 - totalW;
    final baseY = h - 12.0;
    canvas.drawLine(
      Offset(x0 - 3.0, baseY),
      Offset(w - 7.0, baseY),
      Paint()
        ..color = palette.hairline.withValues(alpha: 0.3)
        ..strokeWidth = 0.8,
    );
    for (var b = 0; b < 4; b++) {
      final bx = x0 + b * (barW + gap);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(bx, baseY - trackH, barW, trackH),
          const Radius.circular(2.0),
        ),
        Paint()..color = palette.panelRaised.withValues(alpha: 0.6),
      );
      final fillH = trackH * levels[b];
      final color = active ? barColors[b] : palette.textDim;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(bx, baseY - fillH, barW, fillH),
          const Radius.circular(2.0),
        ),
        Paint()
          ..color = (b == 0
              ? color.withValues(alpha: active ? 0.35 : 0.15)
              : color.withValues(alpha: active ? 0.75 : 0.25)),
      );
      if (active && b > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(bx, baseY - fillH, barW, 2.0),
            const Radius.circular(1.0),
          ),
          Paint()..color = color,
        );
      }
    }
  }

  /// 传递曲线采样点（与宽屏左图同构）。
  List<Offset> _transferPoints(
    double normDrive,
    double cx,
    double cy,
    double halfW,
    double halfH,
  ) {
    const steps = 60;
    final out = <Offset>[];
    for (var i = 0; i <= steps; i++) {
      final t = (i / steps.toDouble()) * 2.0 - 1.0;
      final px = cx + t * halfW;
      double yOut = t;

      if (style == 0) {
        if (t >= 0) {
          final k = 1.0 + 1.8 * normDrive;
          yOut = (math.exp(k * t) - math.exp(-k * t)) /
              (math.exp(k * t) + math.exp(-k * t));
          final normK =
              (math.exp(k) - math.exp(-k)) / (math.exp(k) + math.exp(-k));
          yOut /= normK;
        } else {
          yOut = t * (1.0 - 0.15 * normDrive);
        }
      } else if (style == 1) {
        final k = 1.2 + 2.5 * normDrive;
        yOut = (math.exp(k * t) - math.exp(-k * t)) /
            (math.exp(k * t) + math.exp(-k * t));
        final normK =
            (math.exp(k) - math.exp(-k)) / (math.exp(k) + math.exp(-k));
        yOut /= normK;
      } else {
        final k = 0.8 * normDrive;
        yOut = (t * (1.0 + k)) / (1.0 + t.abs() * k);
      }

      final py = cy - yOut.clamp(-1.0, 1.0) * halfH;
      out.add(Offset(px, py));
    }
    return out;
  }

  List<double> _harmonicLevels(double normDrive) {
    final levels = <double>[1.0];
    if (style == 0) {
      levels.add((0.18 + 0.68 * normDrive).clamp(0.05, 1.0));
      levels.add((0.04 + 0.22 * normDrive).clamp(0.02, 1.0));
      levels.add((0.02 + 0.12 * normDrive).clamp(0.01, 1.0));
    } else if (style == 1) {
      levels.add((0.08 + 0.25 * normDrive).clamp(0.04, 1.0));
      levels.add((0.20 + 0.72 * normDrive).clamp(0.08, 1.0));
      levels.add((0.06 + 0.30 * normDrive).clamp(0.03, 1.0));
    } else {
      levels.add((0.14 + 0.42 * normDrive).clamp(0.05, 1.0));
      levels.add((0.15 + 0.48 * normDrive).clamp(0.06, 1.0));
      levels.add((0.03 + 0.16 * normDrive).clamp(0.02, 1.0));
    }
    return levels;
  }

  @override
  bool shouldRepaint(_TubeScopePainter old) =>
      old.active != active ||
      old.driveDb != driveDb ||
      old.style != style ||
      old.palette != palette ||
      old.compact != compact ||
      old.l != l ||
      old.textScale != textScale;
}
