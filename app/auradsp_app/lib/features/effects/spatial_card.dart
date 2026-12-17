// part of effects_page.dart —— “空间音效” mega 卡（P3）。
// hero：风格三预设 + 极坐标全息声场雷达图（随 width 张开）+ 早期反射包络（随 room 动态伸缩）；
// 空间核心展开；混响 / 脉冲 / 声场（crossfeed+haas）/ 立体声折叠搬入。
// 共享 import 与 EffectsPage/ValueSlider/SectionCard 见父文件。
part of '../effects_page.dart';

/* ---- 09 空间音效（L1 参数化 HRTF + 早期反射；haas 后 / exciter 前） ---- */
class _SpatialCard extends StatelessWidget {
  final AppModel model;
  const _SpatialCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);

    return SectionCard(
      index: kEffectCardIndex['spatial'],
      title: l.spatialTitle,
      titleTooltip: l.spatialHint,
      // 2026-12-04（用户裁定）：空间卡无编号，窄屏下开关仍与标题同行；
      // 只有真正放不下时才由标题文字省略，不再整行下移留白。
      keepCompactTrailingInline: true,
      collapsed: !model.spatialOn,
      latencyMs: model.componentLatency('spatial').ms,
      latencyEnabled: model.isSectionEnabled('spatial'),
      latencyMeasured: model.componentLatency('spatial').measured,
      latencyEstimated: model.componentLatency('spatial').estimated,
      latencyMode: model.componentLatency('spatial').mode,
      latencyProbing: model.isProbingLatency('spatial'),
      onRefreshLatency: AppModel.hasLatencyRefresh('spatial')
          ? () => model.refreshComponentLatency('spatial')
          : null,
      latencyTick: model.getComponentLatencyTick('spatial'),
      trailing: ParamSwitch(
        param: ParamRegistry.spatialEnable,
        model: model,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 风格预设选择（自适应行）
          ParamLabeledChoiceRow(
            param: ParamRegistry.spatialStyle,
            model: model,
            label: l.spatialStyle,
            infoMessage: l.spatialStyleInfo,
            labels: [
              l.spatialStyleCinema,
              l.spatialStyleImaging,
              l.spatialStyleNeutral,
              l.spatialStyleCustom,
            ],
          ),
          // BUG-S01：耳机/扬声器输出目标，决定 binaural 是否允许生效。
          ParamLabeledChoiceRow(
            param: ParamRegistry.spatialOutput,
            model: model,
            label: l.spatialOutput,
            infoMessage: l.spatialOutputInfo,
            labels: [
              l.spatialOutputAuto,
              l.spatialOutputHeadphones,
              l.spatialOutputSpeakers,
            ],
          ),
          const SizedBox(height: AuraSpace.sm),

          // 极简物理声场渲染视效
          _SpatialStageView(
            width: model.spatialWidth,
            room: model.spatialRoom,
            center: model.spatialCenter,
            palette: p,
            active: model.spatialOn,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.spatialMix,
            model: model,
            customLabel: l.spatialMix,
            infoMessage: l.spatialMixInfo,
          ),
          const SizedBox(height: AuraSpace.sm),

          // 核心空间控制滑块
          ParamSlider(
            param: ParamRegistry.spatialRoom,
            model: model,
            customLabel: l.spatialRoom,
            infoMessage: l.spatialHintRoom,
          ),
          // Phase 1：虚拟源距离/空气吸收（0 = 旧行为）。
          ParamSlider(
            param: ParamRegistry.spatialDistance,
            model: model,
            customLabel: l.spatialDistance,
            infoMessage: l.spatialDistanceInfo,
          ),
          ParamSlider(
            param: ParamRegistry.spatialLateSend,
            model: model,
            customLabel: l.spatialLateSend,
            infoMessage: l.spatialLateSendInfo,
          ),
          const SizedBox(height: AuraSpace.sm),
          Text(
            l.spatialHrtfTitle,
            style: labelOf(p, color: p.text),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              TextButton.icon(
                onPressed:
                    model.hrtfBusy ? null : () => _pickHrtf(context),
                icon: const Icon(Icons.folder_open, size: 16),
                label: Text(l.spatialHrtfImport),
              ),
              if (model.hrtfCount > 0)
                TextButton(
                  onPressed: model.clearHrtfProfile,
                  child: Text(l.spatialHrtfClear),
                ),
            ],
          ),
          Text(
            model.hrtfError != null
                ? '${l.spatialHrtfError}: ${model.hrtfError}'
                : (model.hrtfCount > 0
                    ? l.spatialHrtfLoaded(
                        model.hrtfName, model.hrtfCount, model.hrtfTaps)
                    : l.spatialHrtfHint),
            style: captionOf(p,
                    color: model.hrtfError != null ? p.warning : p.textDim)
                .copyWith(fontSize: 11.5),
          ),
          const SizedBox(height: 4),
          _FxParamSwitchRow(
            param: ParamRegistry.spatialHrtf,
            model: model,
            label: l.spatialHrtfUse,
            infoMessage: l.spatialHrtfUseInfo,
            enabled: model.spatialOn && model.hrtfCount > 0,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.spatialWidth,
            model: model,
            customLabel: l.spatialWidth,
            infoMessage: l.spatialHintWidth,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.spatialCenter,
            model: model,
            customLabel: l.spatialCenter,
            infoMessage: l.spatialHintFocus,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.spatialElevation,
            model: model,
            customLabel: l.spatialElevation,
            infoMessage: l.spatialElevationInfo,
          ),
          const SizedBox(height: AuraSpace.sm),
          _FxParamSwitchRow(
            param: ParamRegistry.spatialBinaural,
            model: model,
            label: l.spatialBinaural,
            infoMessage: (model.spatialOutput == 2 ||
                    model.effectiveChannelCount < 4)
                ? l.spatialBinauralUnavailable
                : l.spatialBinauralInfo,
            // 扬声器目标或声道不足时双耳无意义：禁用并给出原因，避免
            // 用户打开一个不生效的开关（BUG-S12）。
            enabled: model.spatialOn &&
                model.spatialOutput != 2 &&
                model.effectiveChannelCount >= 4,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamLabeledChoiceRow(
            param: ParamRegistry.spatialMotion,
            model: model,
            label: l.spatialMotion,
            infoMessage: l.spatialMotionInfo,
            labels: [
              l.spatialMotionNone,
              l.spatialMotionHead,
              l.spatialMotionOrbit,
            ],
          ),
          if (model.spatialMotion == 0) ...[
            const SizedBox(height: 4),
            Text(l.spatialMotionNoneInfo,
                style: captionOf(p, color: p.textDim)
                    .copyWith(fontSize: 11.5)),
          ],
          if (model.spatialMotion == 1) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(l.spatialHeadTrack,
                            style: labelOf(p, color: p.text),
                            overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 4),
                      InfoBadge(message: l.spatialHeadTrackInfo),
                    ],
                  ),
                ),
                _HeadPortField(model: model, enabled: model.spatialOn),
                const SizedBox(width: 4),
                ParamSwitch(
                  param: ParamRegistry.spatialHeadTrack,
                  model: model,
                  enabled: model.spatialOn,
                ),
              ],
            ),
            ParamSlider(
              param: ParamRegistry.spatialHeadAzim,
              model: model,
              customLabel: l.spatialHeadAzim,
              infoMessage: l.spatialHeadAzimInfo,
              enabled: model.spatialOn && !model.spatialHeadTrack,
            ),
            ParamSlider(
              param: ParamRegistry.spatialHeadPitch,
              model: model,
              customLabel: l.spatialHeadPitch,
              infoMessage: l.spatialHeadPitchInfo,
              enabled: model.spatialOn && !model.spatialHeadTrack,
            ),
            Text(l.spatialHeadNoData,
                style: captionOf(p, color: p.textDim).copyWith(fontSize: 11.5)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: model.spatialOn
                    ? () => model.recenterHeadTracking()
                    : null,
                child: Text(l.spatialHeadRecenter),
              ),
            ),
          ],
          if (model.spatialMotion == 2) ...[
            ParamSlider(
              param: ParamRegistry.spatialMotionSpeed,
              model: model,
              customLabel: l.spatialMotionSpeed,
              infoMessage: l.spatialMotionSpeedInfo,
            ),
            const SizedBox(height: 2),
            Text(l.spatialMotionOrbitInfo,
                style: captionOf(p, color: p.textDim)
                    .copyWith(fontSize: 11.5)),
          ],
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.spatialOutGain,
            model: model,
            customLabel: l.spatialOutGain,
            infoMessage: l.spatialHintGain,
          ),
          const SizedBox(height: AuraSpace.sm),
          _FxParamSwitchRow(
            param: ParamRegistry.spatialAutoGain,
            model: model,
            label: l.spatialAutoGain,
            infoMessage: l.spatialHintLoudness,
          ),
          // BUG-S10：提示按实际路径条件化（双耳模式作用于全部声道；
          // 矩阵路径作用于折叠后的 L/R；离散模式仅 FL/FR）。
          const SizedBox(height: AuraSpace.sm),
          Text(
            model.spatialBinauralActive
                ? l.spatialHintBinauralAll
                : (model.channelsMode == 0 && model.effectiveChannelCount > 2
                    ? l.spatialHintMatrixPath
                    : l.flfrOnlyHint),
            style: captionOf(p, color: p.textDim).copyWith(fontSize: 11.5),
          ),
        ],
      ),
    );
  }

  Future<void> _pickHrtf(BuildContext context) async {
    final l = l10nOf(context);
    final selected = await AuraPathPickerDialog.show(
      context,
      title: l.spatialHrtfImportTitle,
      mode: ResourcePickMode.directory,
      memorySlot: 'spatialHrtf',
    );
    if (!context.mounted || selected == null) return;
    await model.importHrtfDirectory(selected);
  }
}

/// 头部跟随端口输入框（文字左对齐、输入框在开关左侧；失焦/回车提交）。
class _HeadPortField extends StatefulWidget {
  final AppModel model;
  final bool enabled;
  const _HeadPortField({required this.model, required this.enabled});

  @override
  State<_HeadPortField> createState() => _HeadPortFieldState();
}

class _HeadPortFieldState extends State<_HeadPortField> {
  late final TextEditingController _controller;
  late final FocusNode _focus;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.model.headTrackerPort}');
    _focus = FocusNode()..addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(covariant _HeadPortField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.model.headTrackerPort != oldWidget.model.headTrackerPort) {
      _controller.text = '${widget.model.headTrackerPort}';
    }
  }

  void _commit() {
    final v = int.tryParse(_controller.text.trim());
    if (v == null || v < 1 || v > 65535) {
      _controller.text = '${widget.model.headTrackerPort}';
      return;
    }
    widget.model.setHeadTrackerPort(v);
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    return SizedBox(
      width: 92,
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        enabled: widget.enabled,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        style: monoOf(p, size: 11, color: p.text),
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          isDense: true,
          labelText: l.spatialHeadPort,
          labelStyle: captionOf(p, color: p.textDim).copyWith(fontSize: 10),
          contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AuraRadius.xs),
            borderSide: BorderSide(color: p.hairline),
          ),
        ),
        onSubmitted: (_) => _commit(),
      ),
    );
  }
}

/// 极简全景声学声场可视化
class _SpatialStageView extends StatelessWidget {
  final double width;
  final double room;
  final double center;
  final AuraPalette palette;
  final bool active;

  const _SpatialStageView({
    required this.width,
    required this.room,
    required this.center,
    required this.palette,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 160,
      decoration: BoxDecoration(
        color: palette.panel.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: palette.hairline.withValues(alpha: 0.4), width: 1.0),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        child: RepaintBoundary(
          child: CustomPaint(
            size: const Size(double.infinity, 160),
            painter: _SpatialStagePainter(
              textScale: MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6),
              l: l10nOf(context),
              width: width,
              room: room,
              center: center,
              palette: palette,
              active: active,
            ),
          ),
        ),
      ),
    );
  }
}

class _SpatialStagePainter extends CustomPainter {
  final double textScale; // UX-FX-03 随系统文字缩放
  final AppLocalizations l;
  static const _spkLabels = ['L', 'C', 'R', 'Ls', 'Rs'];
  static const _spkBaseAngles = [-30.0, 0.0, 30.0, -110.0, 110.0];

  final double width;
  final double room;
  final double center;
  final AuraPalette palette;
  final bool active;

  _SpatialStagePainter({
    this.textScale = 1,
    required this.l,
    required this.width,
    required this.room,
    required this.center,
    required this.palette,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final cx = w / 2;
    // 顶部 HUD 文本预留带：窄屏下声场圆环/中央扬声器标签会上移撞进
    // 顶部标题行（用户实测重叠），整场下移并把半径按剩余高度收敛。
    final topReserve = w < 480 ? 22.0 : 0.0;
    final availH = h - topReserve;
    final cy = topReserve + availH * 0.52;
    final soundstageR = math.min(w * 0.38, availH * 0.42);

    // ── 1. Corner Labels ──
    final titleTp = TextPainter(
      text: TextSpan(
        text: l.fxSpatialStageTitle,
        style: monoOf(palette, size: 9 * textScale, color: palette.textDim.withValues(alpha: 0.6))
            .copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    titleTp.paint(canvas, const Offset(12.0, 10.0));

    final widthPct = (width * 100).round();
    final roomPct = (room * 100).round();
    final metricTp = TextPainter(
      text: TextSpan(
        text: l.fxSpatialWidthRoom('$widthPct', '$roomPct'),
        style: monoOf(palette, size: 9 * textScale, color: active ? palette.accent : palette.textDim.withValues(alpha: 0.5))
            .copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // 顶部两段文字在窄屏会互相压叠：放不下时右侧指标让位于左侧标题
    //（下方滑块已完整展示 WIDTH/ROOM，不丢信息）。
    final metricX = w - 12.0 - metricTp.width;
    if (metricX > 12.0 + titleTp.width + 8.0) {
      metricTp.paint(canvas, Offset(metricX, 10.0));
    }

    // ── 2. Subtle Acoustic Wavefield Rings ──
    final ringPaint = Paint()
      ..color = palette.hairline.withValues(alpha: active ? 0.22 : 0.10)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    final ringSteps = [0.35, 0.65, 1.0];
    for (final frac in ringSteps) {
      canvas.drawCircle(Offset(cx, cy), soundstageR * frac, ringPaint);
    }

    // ── 3. Dynamic Soundstage Aperture Cone (随 width 展开) ──
    final halfDeg = (28.0 + 38.0 * (width - 0.5)).clamp(25.0, 75.0);
    final halfRad = halfDeg * math.pi / 180.0;

    final conePath = Path();
    conePath.moveTo(cx, cy);
    conePath.arcTo(
      Rect.fromCircle(center: Offset(cx, cy), radius: soundstageR),
      -math.pi / 2.0 - halfRad,
      halfRad * 2.0,
      false,
    );
    conePath.close();

    final coneShader = RadialGradient(
      center: Alignment.center,
      radius: 0.85,
      colors: [
        active ? palette.accent.withValues(alpha: 0.20) : palette.textDim.withValues(alpha: 0.05),
        active ? palette.accent.withValues(alpha: 0.02) : Colors.transparent,
      ],
    ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: soundstageR));

    final conePaint = Paint()
      ..shader = coneShader
      ..style = PaintingStyle.fill;
    canvas.drawPath(conePath, conePaint);

    // Cone boundary rays
    final rayPaint = Paint()
      ..color = (active ? palette.accent : palette.textDim).withValues(alpha: 0.25)
      ..strokeWidth = 0.8;
    final leftRay = Offset(cx + soundstageR * math.sin(-halfRad), cy - soundstageR * math.cos(-halfRad));
    final rightRay = Offset(cx + soundstageR * math.sin(halfRad), cy - soundstageR * math.cos(halfRad));
    canvas.drawLine(Offset(cx, cy), leftRay, rayPaint);
    canvas.drawLine(Offset(cx, cy), rightRay, rayPaint);

    // ── 4. Central Vocal Focus Beam (随 center 强度聚拢) ──
    if (active && center > 0.05) {
      final centerBeamPath = Path();
      const beamHalfDeg = 12.0;
      final beamHalfRad = beamHalfDeg * math.pi / 180.0;
      centerBeamPath.moveTo(cx, cy);
      centerBeamPath.arcTo(
        Rect.fromCircle(center: Offset(cx, cy), radius: soundstageR * 0.95),
        -math.pi / 2.0 - beamHalfRad,
        beamHalfRad * 2.0,
        false,
      );
      centerBeamPath.close();

      final beamPaint = Paint()
        ..color = palette.accent2.withValues(alpha: 0.12 * center)
        ..style = PaintingStyle.fill;
      canvas.drawPath(centerBeamPath, beamPaint);
    }

    // ── 5. Ambient Physical Room Diffusion Particles (高斯微粒扩散场) ──
    if (active && room > 0.02) {
      final particlePaint = Paint()..style = PaintingStyle.fill;
      const particleCount = 28;
      for (var i = 0; i < particleCount; i++) {
        final seedAngle = (i * 13.37) % (2 * math.pi);
        final baseDist = soundstageR * (0.8 + 0.35 * room * (((i * 7) % 10) / 10.0));
        final px = cx + baseDist * math.cos(seedAngle);
        final py = cy + baseDist * math.sin(seedAngle);

        if (px >= 6 && px <= w - 6 && py >= 6 && py <= h - 6) {
          final pAlpha = (0.15 + 0.35 * (1.0 - ((baseDist - soundstageR) / soundstageR).clamp(0.0, 1.0))) * room;
          particlePaint.color = palette.accent.withValues(alpha: pAlpha.clamp(0.05, 0.45));
          canvas.drawCircle(Offset(px, py), 1.2, particlePaint);
        }
      }
    }

    // ── 6. 5 Spatial Transducer Pods (L, C, R, Ls, Rs) ──
    for (var i = 0; i < _spkBaseAngles.length; i++) {
      final baseDeg = _spkBaseAngles[i];
      final isCenter = (i == 1);
      final isSurround = (i >= 3);

      // 与引擎同式（dsp_spatial.cpp 对前向与环绕统一 base*width），
      // 不再对环绕用另一套 0.85+0.15w 公式（BUG-S11）。
      var deg = isCenter ? baseDeg : baseDeg * width;
      final rad = deg * math.pi / 180.0;
      final dist = isCenter ? (soundstageR * 0.92) : soundstageR;
      final sx = cx + dist * math.sin(rad);
      final sy = cy - dist * math.cos(rad);

      final col = isSurround ? palette.accent2 : palette.accent;

      // Soft glow halo
      if (active) {
        final glow = Paint()
          ..color = col.withValues(alpha: 0.30)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0);
        canvas.drawCircle(Offset(sx, sy), 6.0, glow);
      }

      // Speaker body
      final bodyPaint = Paint()
        ..color = palette.panelRaised
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(sx, sy), 4.5, bodyPaint);

      final borderPaint = Paint()
        ..color = active ? col : palette.textDim.withValues(alpha: 0.4)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      canvas.drawCircle(Offset(sx, sy), 4.5, borderPaint);

      final corePaint = Paint()
        ..color = active ? col : palette.textDim
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(sx, sy), 1.8, corePaint);

      // Label
      final lx = cx + (dist + 12.0) * math.sin(rad);
      final ly = cy - (dist + 12.0) * math.cos(rad);
      final tp = TextPainter(
        text: TextSpan(
          text: _spkLabels[i],
          style: monoOf(palette, size: 9 * textScale, color: active ? col : palette.textDim)
              .copyWith(fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(lx - tp.width / 2, ly - tp.height / 2));
    }

    // ── 7. Central Binaural Listener Head ──
    final headRadius = 7.0;
    // Ear nubs (L & R)
    final earPaint = Paint()
      ..color = (active ? palette.accent : palette.textDim).withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawArc(
      Rect.fromCircle(center: Offset(cx - headRadius, cy), radius: 2.5),
      math.pi * 0.5,
      math.pi,
      false,
      earPaint,
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset(cx + headRadius, cy), radius: 2.5),
      -math.pi * 0.5,
      math.pi,
      false,
      earPaint,
    );

    // Head circle
    final headFill = Paint()
      ..color = palette.panelRaised
      ..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(cx, cy), headRadius, headFill);

    final headBorder = Paint()
      ..color = active ? palette.accent : palette.textDim.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawCircle(Offset(cx, cy), headRadius, headBorder);

    // Forward direction pointer (nose notch)
    final notchPaint = Paint()
      ..color = active ? palette.accent : palette.textDim
      ..style = PaintingStyle.fill;
    final notch = Path()
      ..moveTo(cx - 2.5, cy - headRadius)
      ..lineTo(cx + 2.5, cy - headRadius)
      ..lineTo(cx, cy - headRadius - 3.5)
      ..close();
    canvas.drawPath(notch, notchPaint);

    // ── 8. Bottom Status Tag ──
    final tagTp = TextPainter(
      text: TextSpan(
        text: l.fxSpatialEqLoudness,
        style: monoOf(palette, size: 9 * textScale, color: palette.textDim.withValues(alpha: 0.45)),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tagTp.paint(canvas, Offset(cx - tagTp.width / 2, h - 14.0));
  }

  @override
  bool shouldRepaint(_SpatialStagePainter old) =>
      old.width != width ||
      old.room != room ||
      old.center != center ||
      old.active != active ||
      old.l != l ||
      old.textScale != textScale ||
      old.palette != palette;
}
