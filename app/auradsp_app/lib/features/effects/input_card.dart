// part of effects_page.dart —— P1 按卡拆分，纯搬运零改行。
// 共享 import 与 EffectsPage/ValueSlider 见父文件。
part of '../effects_page.dart';

class _InputCard extends StatelessWidget {
  final AppModel model;
  const _InputCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);

    return SectionCard(
      index: kEffectCardIndex['input'],
      title: l.inputGate,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 上半区：左侧全通道总增益旋钮 + 右侧多通道本级 IN/OUT 电平对比表
          LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxWidth < 460;
              final knobWidget = _InputMasterGainKnob(
                gain: model.getParam(ParamRegistry.inputGain),
                onChanged: (v) => model.setParam(ParamRegistry.inputGain, v),
                onReset: () => model.setParam(ParamRegistry.inputGain, 0.0),
                label: l.inputGain,
                palette: p,
              );
              final meterWidget = _InputStageMeterMatrix(
                model: model,
                palette: p,
                l10n: l,
              );

              if (isCompact) {
                // 窄屏（2026-12-04 用户裁定）：旋钮夹在输入/输出两侧
                // 电平正中间，单行呈现；省略 dB 刻度、声道标签与数值，
                // 只保留「输入 / 输出」两枚小标题。
                return _InputCompactStage(
                  model: model,
                  palette: p,
                  l10n: l,
                  knob: knobWidget,
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(width: 140, child: Center(child: knobWidget)),
                  Container(
                    width: 1,
                    height: 100,
                    margin: const EdgeInsets.symmetric(
                      horizontal: AuraSpace.sm,
                    ),
                    color: p.hairline.withValues(alpha: 0.5),
                  ),
                  Expanded(child: meterWidget),
                ],
              );
            },
          ),
          const SizedBox(height: AuraSpace.md),

          // 下半区：高级展开区 - 声道平衡功能 (条形控制)
          ValueListenableBuilder<int>(
            valueListenable: model.vizChannelCount,
            builder: (context, vizCh, _) {
              // F-17：声道口径与 bass_shaping 同源 effectiveChannelCount；
              // vizChannelCount 仅作重建触发（流宽变化时刷新显示）。
              var chCount = model.effectiveChannelCount;
              if (chCount <= 0) chCount = 2;
              if (chCount > 8) chCount = 8;
              if (chCount % 2 != 0) chCount += 1;

              String summary;
              if (chCount == 2) {
                summary =
                    'L: ${(model.inputBalanceL * 100).round()}% · R: ${(model.inputBalanceR * 100).round()}%';
              } else {
                var customCount = 0;
                for (var i = 0; i < chCount; i++) {
                  final val = i == 0
                      ? model.inputBalanceL
                      : (i == 1
                            ? model.inputBalanceR
                            : model.mirrorFloat('input.balance.${i + 1}', 1.0));
                  if ((val - 1.0).abs() > 0.001) customCount++;
                }
                summary =
                    '${l.inputChannelsCount(chCount)} · ${customCount > 0 ? l.inputBalanceTuned(customCount) : l.inputBalanceDefault}';
              }

              return AdvancedSection(
              traceId: 'input.advanced',
                summary: summary,
                helpTooltip: l.channelBalanceHint,
                builder: (ctx) =>
                    _InputBalanceAdvanced(model: model, palette: p, l10n: l),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _InputMasterGainKnob extends StatefulWidget {
  final double gain;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;
  final String label;
  final AuraPalette palette;

  const _InputMasterGainKnob({
    required this.gain,
    required this.onChanged,
    required this.onReset,
    required this.label,
    required this.palette,
  });

  @override
  State<_InputMasterGainKnob> createState() => _InputMasterGainKnobState();
}

class _InputMasterGainKnobState extends State<_InputMasterGainKnob> {
  Offset? _dragStart;
  double? _dragStartGain;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final l = l10nOf(context);
    final gainText =
        (widget.gain >= 0 ? '+' : '') + widget.gain.toStringAsFixed(1);

    // UX-FX-16：竖拖+横拖、滚轮步进、双击旋钮复位。
    return Listener(
      onPointerSignal: (signal) {
        if (signal is PointerScrollEvent && signal.scrollDelta.dy != 0) {
          consumePointerScroll(signal, () {
            final dir = signal.scrollDelta.dy > 0 ? -1 : 1;
            final v = (widget.gain + dir * 0.5).clamp(-15.0, 15.0);
            widget.onChanged((v * 10).round() / 10.0);
          });
        }
      },
      child: GestureDetector(
      onDoubleTap: widget.onReset,
      onPanStart: (details) {
        _dragStart = details.localPosition;
        _dragStartGain = widget.gain;
      },
      onPanUpdate: (details) {
        if (_dragStart != null && _dragStartGain != null) {
          final d = (_dragStart!.dy - details.localPosition.dy) +
              (details.localPosition.dx - _dragStart!.dx);
          final newGain = (_dragStartGain! + d * 0.1).clamp(-15.0, 15.0);
          final snapped = (newGain * 10).round() / 10.0;
          widget.onChanged(snapped);
        }
      },
      onPanEnd: (_) {
        _dragStart = null;
        _dragStartGain = null;
      },
      onPanCancel: () {
        _dragStart = null;
        _dragStartGain = null;
      },
      child: Tooltip(
        message: l.inputGainTip(widget.label, gainText),
        child: Container(
          color: Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                size: const Size(68, 68),
                painter: _GainKnobPainter(gain: widget.gain, palette: p),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        gainText,
                        style: monoOf(
                          p,
                          size: 13,
                          color: p.accent,
                        ).copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(width: 2),
                      Text('dB', style: monoOf(p, size: 9.5, color: p.textDim)),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                widget.label,
                style: captionOf(p)
                    .copyWith(fontSize: 10, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _GainKnobPainter extends CustomPainter {
  final double gain; // -15.0 to 15.0
  final AuraPalette palette;

  const _GainKnobPainter({required this.gain, required this.palette});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 5;

    // 轨道角度：-135° (135°) 到 +135° (405°)，12点钟正上方 270° 对应 0.0 dB
    const startAngle = 135.0 * math.pi / 180.0;
    const sweepTotal = 270.0 * math.pi / 180.0;
    const zeroAngle = 270.0 * math.pi / 180.0;

    // 1. 轨道底环
    final trackPaint = Paint()
      ..color = palette.hairline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepTotal,
      false,
      trackPaint,
    );

    // 2. 0 dB 刻度指示线（正上方 12 点钟）
    final tickPaint = Paint()
      ..color = palette.textDim.withValues(alpha: 0.6)
      ..strokeWidth = 1.2;
    canvas.drawLine(
      Offset(center.dx, center.dy - radius - 3),
      Offset(center.dx, center.dy - radius + 3),
      tickPaint,
    );

    // 3. 有效增益发光弧
    final halfSweep = sweepTotal / 2.0;
    final normalized = (gain / 15.0).clamp(-1.0, 1.0);
    final sweep = normalized * halfSweep;

    if (sweep.abs() > 0.005) {
      final activePaint = Paint()
        ..color = palette.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        zeroAngle,
        sweep,
        false,
        activePaint,
      );
    }

    // 4. 中心圆盘
    final discPaint = Paint()
      ..color = palette.panelRaised
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, radius - 6.5, discPaint);

    final discBorder = Paint()
      ..color = palette.hairline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawCircle(center, radius - 6.5, discBorder);

    // 5. 指针指示点
    final pointerAngle = zeroAngle + sweep;
    final dotX = center.dx + (radius - 12) * math.cos(pointerAngle);
    final dotY = center.dy + (radius - 12) * math.sin(pointerAngle);
    final dotPaint = Paint()..color = palette.accent;
    canvas.drawCircle(Offset(dotX, dotY), 2.6, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _GainKnobPainter oldDelegate) =>
      oldDelegate.gain != gain || oldDelegate.palette != palette;
}

/// 输入级显示用声道数：2/4/6/8（按需显示，不额外补零）。
/// F-17：与 bass_shaping 同口径，唯一真相 effectiveChannelCount。
int _meterChannelCount(AppModel model) {
  var ch = model.effectiveChannelCount;
  if (ch > 8) ch = 8;
  if (ch % 2 != 0) ch += 1;
  if (ch < 2) ch = 2;
  return ch;
}

double _inputMeterDb(AppModel model, int ch, int i) {
  if (ch == 2) {
    return i == 0 ? model.inputMeterInL.value : model.inputMeterInR.value;
  }
  final grid = model.vizStageChLevels.value;
  if (grid.length >= 14 * kVizChannelMax && i < kVizChannelMax) {
    final v = grid[12 * kVizChannelMax + i];
    if (v > -119.0) return v;
  }
  return i == 0
      ? model.inputMeterInL.value
      : (i == 1 ? model.inputMeterInR.value : -120.0);
}

double _outputMeterDb(AppModel model, int i) {
  // DSP 输出（第四十八轮 S1，user 裁定甲）：最终输出逐声道电平
  // （填充后、与主页同源的一个数据源，不另造计量）。IN 行仍取
  // stage 12 = DSP 入口原始流（DSP 输入）。
  if (i < kVizChannelMax) {
    return model.vizChannelLevels.value[i];
  }
  return -120.0;
}

/// 窄屏单行电平区：输入组 | 增益旋钮 | 输出组。
/// 组内只画合成器风格的 LED 柱（几个声道画几列），不显示
/// dB 刻度、声道名或数值；组标题只有「输入 / 输出」。
class _InputCompactStage extends StatelessWidget {
  final AppModel model;
  final AuraPalette palette;
  final AppLocalizations l10n;
  final Widget knob;

  const _InputCompactStage({
    required this.model,
    required this.palette,
    required this.l10n,
    required this.knob,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppPage>(
      valueListenable: model.visiblePage,
      builder: (context, page, _) {
        if (page != AppPage.effects) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: Listenable.merge([
            model.vizChannelCount,
            model.vizStageChLevels,
            model.vizChannelLevels,
            model.inputMeterInL,
            model.inputMeterInR,
          ]),
          builder: (context, _) {
            final ch = _meterChannelCount(model);
            final dbsIn = [
              for (var i = 0; i < ch; i++) _inputMeterDb(model, ch, i),
            ];
            final dbsOut = [
              for (var i = 0; i < ch; i++) _outputMeterDb(model, i),
            ];
            return Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AuraSpace.sm,
                vertical: AuraSpace.xs + 2,
              ),
              decoration: BoxDecoration(
                color: palette.panelRaised.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(AuraRadius.sm),
                border: Border.all(
                  color: palette.hairline.withValues(alpha: 0.7),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: _CompactMeterGroup(
                      label: l10n.inputMeterIn,
                      dbs: dbsIn,
                      palette: palette,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: knob,
                  ),
                  Expanded(
                    child: _CompactMeterGroup(
                      label: l10n.inputMeterOut,
                      dbs: dbsOut,
                      palette: palette,
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _CompactMeterGroup extends StatelessWidget {
  final String label;
  final List<double> dbs;
  final AuraPalette palette;

  const _CompactMeterGroup({
    required this.label,
    required this.dbs,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: palette.textDim,
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 36,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < dbs.length; i++) ...[
                if (i > 0) const SizedBox(width: 2),
                SizedBox(
                  width: 5,
                  height: 36,
                  child: CustomPaint(
                    painter: _ChannelLedPainter(db: dbs[i], palette: palette),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _InputStageMeterMatrix extends StatelessWidget {
  final AppModel model;
  final AuraPalette palette;
  final AppLocalizations l10n;

  const _InputStageMeterMatrix({
    required this.model,
    required this.palette,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    // R2（2026-10-23）：effects 页离屏时不订阅 30fps 输入/输出电平
    // （IndexedStack 保活 = 本页仍在树上）。回页即恢复。
    return ValueListenableBuilder<AppPage>(
      valueListenable: model.visiblePage,
      builder: (context, page, _) {
        if (page != AppPage.effects) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: Listenable.merge([
            model.vizChannelCount,
            model.vizStageChLevels,
            model.vizChannelLevels,
            model.inputMeterInL,
            model.inputMeterInR,
            model.inputMeterOutL,
            model.inputMeterOutR,
          ]),
          builder: (context, _) {
            final ch = _meterChannelCount(model);
            final channels = ChannelRoutingSelector.channelsFor(
                ch,
                layout: model.channelsLayout);

            return Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AuraSpace.sm,
                vertical: AuraSpace.xs + 2,
              ),
              decoration: BoxDecoration(
                color: palette.panelRaised.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(AuraRadius.sm),
                border: Border.all(
                  color: palette.hairline.withValues(alpha: 0.7),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 顶栏：DSP 输入 (IN) 与 DSP 输出 (OUT) 胶囊标签
                  // （第四十八轮 S1 改名：IN=入口原始流、OUT=最终
                  // 输出填充后，皆为全链口径，不再称本级）
                  Row(
                    children: [
                      _StageBadge(
                        label: l10n.inputStageIn,
                        color: palette.textDim,
                        icon: Icons.input_rounded,
                      ),
                      const Spacer(),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 12,
                        color: palette.textDim.withValues(alpha: 0.5),
                      ),
                      const Spacer(),
                      _StageBadge(
                        label: l10n.inputStageOut,
                        color: palette.accent,
                        icon: Icons.output_rounded,
                      ),
                    ],
                  ),
                  const SizedBox(height: AuraSpace.xs + 2),
                  // 电平柱阵列
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // IN Channels
                        for (var i = 0; i < channels.length; i++) ...[
                          if (i > 0) const SizedBox(width: 2),
                          _MeterChannelBar(
                            label: ch == 2
                                ? (i == 0 ? 'L' : 'R')
                                : channels[i].code,
                            db: _inputMeterDb(model, ch, i),
                            palette: palette,
                          ),
                        ],
                        const SizedBox(width: 4),
                        // 分贝刻度尺
                        _MeterScaleRuler(palette: palette),
                        const SizedBox(width: 4),
                        // OUT Channels
                        for (var i = 0; i < channels.length; i++) ...[
                          if (i > 0) const SizedBox(width: 2),
                          _MeterChannelBar(
                            label: ch == 2
                                ? (i == 0 ? 'L' : 'R')
                                : channels[i].code,
                            db: _outputMeterDb(model, i),
                            palette: palette,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _StageBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;

  const _StageBadge({
    required this.label,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 10, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _MeterScaleRuler extends StatelessWidget {
  final AuraPalette palette;
  const _MeterScaleRuler({required this.palette});

  @override
  Widget build(BuildContext context) {
    const ticks = ['0', '-6', '-18', '-36'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final t in ticks) ...[
            Text(
              t,
              style: monoOf(
                palette,
                size: 9,
                color: palette.textDim.withValues(alpha: 0.7),
              ),
            ),
          ],
          const SizedBox(height: 14), // 对齐下方声道标签行高
        ],
      ),
    );
  }
}

class _MeterChannelBar extends StatelessWidget {
  final String label;
  final double db;
  final AuraPalette palette;

  const _MeterChannelBar({
    required this.label,
    required this.db,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final isClip = db > -0.05;
    final dbStr = (db <= -59.5 || db.isNaN || db.isInfinite)
        ? '-∞'
        : (db >= 0 ? '+${db.toStringAsFixed(1)}' : db.toStringAsFixed(1));

    return SizedBox(
      width: 28,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 峰值过载 LED
          Container(
            width: 8,
            height: 3,
            margin: const EdgeInsets.only(bottom: 2),
            decoration: BoxDecoration(
              color: isClip
                  ? const Color(0xFFEF4444)
                  : const Color(0xFFEF4444).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(1),
            ),
          ),
          // 阶梯式 LED 柱
          CustomPaint(
            size: const Size(10, 52),
            painter: _ChannelLedPainter(db: db, palette: palette),
          ),
          const SizedBox(height: 3),
          SizedBox(
            width: 28,
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              style: monoOf(
                palette,
                size: 9,
                color: palette.text,
              ).copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          SizedBox(
            width: 28,
            child: Text(
              dbStr,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.clip,
              style: monoOf(
                palette,
                size: 9,
                color: isClip ? const Color(0xFFEF4444) : palette.textDim,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChannelLedPainter extends CustomPainter {
  final double db;
  final AuraPalette palette;
  static const int kSegments = 10;

  const _ChannelLedPainter({required this.db, required this.palette});

  static double _norm(double db) {
    if (db.isNaN || db.isInfinite || db <= -60.0) return 0.0;
    if (db >= 0.0) return 1.0;
    return ((db + 60.0) / 60.0).clamp(0.0, 1.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final normVal = _norm(db);
    final litCount = (normVal * kSegments).round().clamp(0, kSegments);
    final segH = (size.height - (kSegments - 1) * 1.5) / kSegments;

    for (var s = 0; s < kSegments; s++) {
      final segBottom = size.height - s * (segH + 1.5);
      final segTop = segBottom - segH;
      final isLit = s < litCount;

      final Color litColor;
      if (s >= 9) {
        litColor = const Color(0xFFEF4444); // 红色
      } else if (s >= 7) {
        litColor = const Color(0xFFF59E0B); // 琥珀黄
      } else {
        litColor = const Color(0xFF10B981); // 翠绿
      }

      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, segTop, size.width, segH),
        const Radius.circular(0.8),
      );

      final paint = Paint()
        ..color = isLit ? litColor : litColor.withValues(alpha: 0.12)
        ..style = PaintingStyle.fill;
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ChannelLedPainter oldDelegate) =>
      oldDelegate.db != db || oldDelegate.palette != palette;
}

class _InputBalanceAdvanced extends StatelessWidget {
  final AppModel model;
  final AuraPalette palette;
  final AppLocalizations l10n;

  const _InputBalanceAdvanced({
    required this.model,
    required this.palette,
    required this.l10n,
  });

  static String channelTitle(String code, AppLocalizations l) {
    return switch (code) {
      'FL' || 'L' => l.channelLeft,
      'FR' || 'R' => l.channelRight,
      'C' => l.channelCenter,
      'LFE' => l.channelLfe,
      'SL' => l.channelSurroundLeft,
      'SR' => l.channelSurroundRight,
      'BL' => l.channelBackLeft,
      'BR' => l.channelBackRight,
      _ => code,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    return ValueListenableBuilder<int>(
      valueListenable: model.vizChannelCount,
      builder: (context, vizCh, _) {
        // F-17：声道口径与 bass_shaping 同源 effectiveChannelCount；
        // vizChannelCount 仅作重建触发。
        var chCount = model.effectiveChannelCount;
        if (chCount <= 0) chCount = 2;
        if (chCount > 8) chCount = 8;
        if (chCount % 2 != 0) chCount += 1;
        // F-07：系统全局模式（DP）只映射总输入增益，逐声道平衡无对应
        // 能力——整组 8 条置灰并给出原因，不再“看得见、听不到”。
        final blocked = model.systemFxMode;

        final channels = ChannelRoutingSelector.channelsFor(
            chCount,
            layout: model.channelsLayout);

        double getChBalance(int i) {
          if (i == 0) return model.getParam(ParamRegistry.inputBalanceL);
          if (i == 1) return model.getParam(ParamRegistry.inputBalanceR);
          return model.mirrorFloat('input.balance.${i + 1}', 1.0);
        }

        void setChBalance(int i, double v) {
          if (i == 0) {
            model.setParam(ParamRegistry.inputBalanceL, v);
          } else if (i == 1) {
            model.setParam(ParamRegistry.inputBalanceR, v);
          } else {
            model.setParamById('input.balance.${i + 1}', v);
          }
        }

        // 顶部统一重置已移除（用户裁定 2026-12-04）：每声道行内有重置。
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (blocked) ...[
              Text(
                l.inputSystemFxBalanceHint,
                key: const ValueKey('inputSystemFxBalanceHint'),
                style: captionOf(palette, color: palette.textDim)
                    .copyWith(fontSize: 11.5),
              ),
              const SizedBox(height: AuraSpace.sm),
            ],
            // 统一「重置全部」已移除（用户裁定 2026-12-04）：每个声道
            // 行内自带重置按钮，顶部再放一颗既重复又占高度。
            for (var i = 0; i < channels.length; i++) ...[
              if (i > 0) const SizedBox(height: AuraSpace.sm),
              _ChannelBalanceBar(
                label: chCount == 2
                    ? (i == 0 ? l.channelLeft : l.channelRight)
                    : channelTitle(channels[i].code, l),
                value: getChBalance(i),
                masterGainDb: model.getParam(ParamRegistry.inputGain),
                enabled: !blocked,
                onChanged: (v) => setChBalance(i, v),
                onReset: () => setChBalance(i, 1.0),
                palette: palette,
                l10n: l10n,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ChannelBalanceBar extends StatelessWidget {
  final String label;
  final double value; // 0.0 ~ 2.0 (0% ~ 200%)
  final double masterGainDb;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;
  final AuraPalette palette;
  final AppLocalizations l10n;

  const _ChannelBalanceBar({
    required this.label,
    required this.value,
    required this.masterGainDb,
    this.enabled = true,
    required this.onChanged,
    required this.onReset,
    required this.palette,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = palette;
    final percent = (value * 100).round();
    final isCustom = (value - 1.0).abs() > 0.001;

    // 计算最终合成音量: 总控 (dB) * 单控 (线性比例)。
    // 用户裁定 2026-12-04：这一条只显示合成后的 dB，不再带「最终：」
    // 前缀与百分比（百分比已在左侧每声道徽标显示）。
    final String finalDesc;
    if (value <= 0.0001) {
      finalDesc = '-∞ dB';
    } else {
      final finalDb = masterGainDb + (20.0 * math.log(value) / math.ln10);
      final sign = finalDb >= 0 ? '+' : '';
      finalDesc = '$sign${finalDb.toStringAsFixed(1)} dB';
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AuraSpace.sm,
        vertical: AuraSpace.xs,
      ),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        border: Border.all(color: p.hairline.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                label,
                style: labelOf(
                  p,
                  size: 12,
                ).copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: AuraSpace.sm),
              // 单控百分比徽标
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: isCustom
                      ? p.accent.withValues(alpha: 0.15)
                      : p.panelRaised,
                  borderRadius: BorderRadius.circular(AuraRadius.xs),
                  border: Border.all(
                    color: isCustom
                        ? p.accent.withValues(alpha: 0.4)
                        : p.hairline,
                    width: 0.8,
                  ),
                ),
                child: Text(
                  '$percent%',
                  style:
                      monoOf(
                        p,
                        size: 10,
                        color: isCustom ? p.accent : p.textDim,
                      ).copyWith(
                        fontWeight: isCustom
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                ),
              ),
              const Spacer(),
              // 合成音量（仅 dB）
              Text(
                finalDesc,
                style: monoOf(
                  p,
                  size: 10.5,
                  color: isCustom ? p.accent : p.textDim,
                ),
              ),
              if (isCustom) ...[
                const SizedBox(width: AuraSpace.xs),
                Tooltip(
                  message: l.inputResetHint,
                  child: Semantics(
                    button: true,
                    label: l.inputResetHint,
                    child: InkWell(
                      onTap: enabled ? onReset : null,
                      borderRadius: BorderRadius.circular(AuraRadius.xs),
                      child: _fxHitBox(
                        context,
                        Icon(
                          Icons.refresh_rounded,
                          size: 13,
                          color: enabled
                              ? p.accent
                              : p.accent.withValues(alpha: 0.35),
                        ),
                        base: 17,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: AuraSpace.xxs),
          // 条形滑块控制
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              activeTrackColor: p.accent,
              inactiveTrackColor: p.hairline,
              thumbColor: p.accent,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              trackShape: AuraTickSliderTrackShape(
                tickPositions: auraTickPositions(
                  min: 0.0,
                  max: 2.0,
                  divisions: 200,
                ),
              ),
              tickMarkShape: SliderTickMarkShape.noTickMark,
            ),
            child: Slider(
              value: value.clamp(0.0, 2.0),
              min: 0.0,
              max: 2.0,
              divisions: 200,
              onChanged: enabled
                  ? (v) {
                      final snapped = (v * 100).round() / 100.0;
                      onChanged(snapped);
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
