// part of effects_page.dart —— 全参数动态EQ卡（pre-vendor 音色修整，shelf 之后）。
// 共享 import 与 EffectsPage/ValueSlider 见父文件。
part of '../effects_page.dart';
/* ---- 00C Dynamic EQ（全参数动态均衡器）----
 * 主卡 = 总开关 + 包络时间（attack/release 全局共用）；
 * 三段（Low shelf / Mid bell / High shelf）各：开关 + 频率 + Q +
 * 静态增益 + 动态量 + 阈值。阈下只做静态整形，超阈后按 range 衰减该频段。 */

// 三段频带在录制 id 里的名字（低架 / 中钟 / 高架），下标同 _DyneBand.band。
const _kDyneqBandNames = ['low', 'mid', 'high'];

class _DyneCard extends StatefulWidget {
  final AppModel model;
  const _DyneCard({required this.model});

  @override
  State<_DyneCard> createState() => _DyneCardState();
}

class _DyneCardState extends State<_DyneCard> {
  int _selectedBand = 0;

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    final m = widget.model;
    return SectionCard(
      key: const ValueKey('effect.card.dyneq'),
      index: kEffectCardIndex['dyneq'],
      title: l.dyneqTitle,
      titleTooltip: l.dyneqHint,
      collapsed: !m.dyneqOn,
      latencyMs: m.componentLatency('dyneq').ms,
      latencyEnabled: m.isSectionEnabled('dyneq'),
      latencyMeasured: m.componentLatency('dyneq').measured,
      latencyEstimated: m.componentLatency('dyneq').estimated,
      latencyMode: m.componentLatency('dyneq').mode,
      latencyProbing: m.isProbingLatency('dyneq'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('dyneq')
          ? () => m.refreshComponentLatency('dyneq')
          : null,
      latencyTick: m.getComponentLatencyTick('dyneq'),
      trailing: Opacity(
        opacity: m.systemFxCardBlocked('dyneq') ? 0.35 : 1.0,
        child: AuraSwitch(
          key: const ValueKey('param.dyneq.enable'),
          traceSection: 'dyneq',
          value: m.systemFxCardBlocked('dyneq') ? false : m.dyneqOn,
          onChanged:
              m.systemFxCardBlocked('dyneq') ? null : m.setDyneqEnabled,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 商业级动态均衡频响图示（对数频率网格 + 3段频响叠加曲线 + 动态受控衰减带）
          _DynamicEqScope(
            model: m,
            palette: p,
            selectedBand: _selectedBand,
            onSelectBand: (b) => setState(() => _selectedBand = b),
          ),
          const SizedBox(height: AuraSpace.sm),
          // 包络时间（全局共用）
          ValueSlider(
            controlId: 'param.dyneq.attack',
            controlSection: 'dyneq',
            label: l.dyneqAttack,
            infoMessage: l.dqHintAttack,
            value: m.dyneqAttackMs,
            defaultValue: ParamDefaults.dyneqAttack,
            onResetToDefault: () =>
                m.setDyneqAttack(ParamDefaults.dyneqAttack),
            min: 0.1,
            max: 100,
            unit: 'ms',
            step: 0.1, // UX-FX-11
            enabled: m.dyneqOn,
            format: (v) => v.toStringAsFixed(1),
            onChanged: m.setDyneqAttack,
            onChangedEnd: m.setDyneqAttack,
          ),
          const SizedBox(height: AuraSpace.sm),
          ValueSlider(
            controlId: 'param.dyneq.release',
            controlSection: 'dyneq',
            label: l.dyneqRelease,
            infoMessage: l.dqHintRelease,
            value: m.dyneqReleaseMs,
            defaultValue: ParamDefaults.dyneqRelease,
            onResetToDefault: () =>
                m.setDyneqRelease(ParamDefaults.dyneqRelease),
            min: 10,
            max: 1000,
            unit: 'ms',
            step: 1, // UX-FX-11
            enabled: m.dyneqOn,
            format: (v) => v.toStringAsFixed(0),
            onChanged: m.setDyneqRelease,
            onChangedEnd: m.setDyneqRelease,
          ),
          const SizedBox(height: AuraSpace.md),
          _buildBandTabs(l, p, m),
          const SizedBox(height: AuraSpace.sm),
          _DyneBand(
            key: ValueKey('dyneq.band.$_selectedBand'),
            model: m,
            band: _selectedBand,
          ),
          const SizedBox(height: AuraSpace.sm),
          ChannelRoutingSelector(
            model: m,
            paramKey: 'dyneq.channels',
          ),
        ],
      ),
    );
  }

  Widget _buildBandTabs(AppLocalizations l, AuraPalette p, AppModel m) {
    final labels = [l.dyneqBandLow, l.dyneqBandMid, l.dyneqBandHigh];
    final colors = [p.accent, p.warning, p.accent2];
    final on = [m.dyneqLowOn, m.dyneqMidOn, m.dyneqHighOn];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.panel.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          for (var b = 0; b < 3; b++)
            Expanded(
              // APP-13（2026-12-21）：补选中语义 + 触屏命中盒 44（InkWell 在外侧）。
              child: Semantics(
                button: true,
                selected: _selectedBand == b,
                child: InkWell(
                key: ValueKey('dyneqBandTab$b'),
                borderRadius: BorderRadius.circular(6),
                onTap: () => setState(() => _selectedBand = b),
                child: AuraTouchTarget(
                  child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    color: _selectedBand == b
                        ? p.accent.withValues(alpha: 0.16)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                    border: _selectedBand == b
                        ? Border.all(color: p.accent.withValues(alpha: 0.45))
                        : null,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: on[b]
                              ? colors[b]
                              : p.textDim.withValues(alpha: 0.4),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        labels[b],
                        style: labelOf(
                          p,
                          color: _selectedBand == b ? p.accent : p.textDim,
                        ).copyWith(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                ),
              ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DyneBand extends StatelessWidget {
  final AppModel model;
  final int band; // 0=Low shelf / 1=Mid bell / 2=High shelf
  const _DyneBand({super.key, required this.model, required this.band});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    final m = model;
    final String bandName = _kDyneqBandNames[band];
    final String bandLabel =
        band == 0 ? l.dyneqBandLow : (band == 1 ? l.dyneqBandMid : l.dyneqBandHigh);
    final bool bandOn = band == 0 ? m.dyneqLowOn : (band == 1 ? m.dyneqMidOn : m.dyneqHighOn);
    final double freq = band == 0 ? m.dyneqLowFreq : (band == 1 ? m.dyneqMidFreq : m.dyneqHighFreq);
    final double q = band == 0 ? m.dyneqLowQ : (band == 1 ? m.dyneqMidQ : m.dyneqHighQ);
    final double gain = band == 0 ? m.dyneqLowGain : (band == 1 ? m.dyneqMidGain : m.dyneqHighGain);
    final double range = band == 0 ? m.dyneqLowRange : (band == 1 ? m.dyneqMidRange : m.dyneqHighRange);
    final double threshold = band == 0
        ? m.dyneqLowThreshold
        : (band == 1 ? m.dyneqMidThreshold : m.dyneqHighThreshold);
    void Function(bool) setBandOn = band == 0
        ? m.setDyneqLowEnabled
        : (band == 1 ? m.setDyneqMidEnabled : m.setDyneqHighEnabled);
    void Function(double) setFreq = band == 0
        ? m.setDyneqLowFreq
        : (band == 1 ? m.setDyneqMidFreq : m.setDyneqHighFreq);
    void Function(double) setQ = band == 0
        ? m.setDyneqLowQ
        : (band == 1 ? m.setDyneqMidQ : m.setDyneqHighQ);
    void Function(double) setGain = band == 0
        ? m.setDyneqLowGain
        : (band == 1 ? m.setDyneqMidGain : m.setDyneqHighGain);
    void Function(double) setRange = band == 0
        ? m.setDyneqLowRange
        : (band == 1 ? m.setDyneqMidRange : m.setDyneqHighRange);
    void Function(double) setThreshold = band == 0
        ? m.setDyneqLowThreshold
        : (band == 1 ? m.setDyneqMidThreshold : m.setDyneqHighThreshold);
    final double defFreq = band == 0
        ? ParamDefaults.dyneqLowFreq
        : (band == 1 ? ParamDefaults.dyneqMidFreq : ParamDefaults.dyneqHighFreq);
    final double defQ = band == 0
        ? ParamDefaults.dyneqLowQ
        : (band == 1 ? ParamDefaults.dyneqMidQ : ParamDefaults.dyneqHighQ);
    final double defGain = band == 0
        ? ParamDefaults.dyneqLowGain
        : (band == 1 ? ParamDefaults.dyneqMidGain : ParamDefaults.dyneqHighGain);
    final double defRange = band == 0
        ? ParamDefaults.dyneqLowRange
        : (band == 1 ? ParamDefaults.dyneqMidRange : ParamDefaults.dyneqHighRange);
    final double defThreshold = band == 0
        ? ParamDefaults.dyneqLowThreshold
        : (band == 1 ? ParamDefaults.dyneqMidThreshold : ParamDefaults.dyneqHighThreshold);
    final double freqMin = band == 0 ? 20 : (band == 1 ? 200 : 2000);
    final double freqMax = band == 0 ? 500 : (band == 1 ? 8000 : 20000);
    final double qMin = band == 1 ? 0.3 : 0.5;
    final double qMax = band == 1 ? 10 : 2;
    final bool en = m.dyneqOn && bandOn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            // 标题占满左侧（文字左对齐），开关固定在右缘；避免 loose
            // Flexible + Spacer 留下尾部空隙把开关推离右对齐位置。
            Expanded(
              child: Text(bandLabel,
                  style: labelOf(p, color: p.text),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            if (m.dyneqOn && bandOn) ...[
              MiniGainReductionBar(
                grListenable: band == 0
                    ? m.grDyneqLow
                    : (band == 1 ? m.grDyneqMid : m.grDyneqHigh),
                width: 56.0,
                height: 6.0,
              ),
              const SizedBox(width: AuraSpace.sm),
            ],
            AuraSwitch(
              key: ValueKey('param.dyneq.$bandName.enable'),
              traceSection: 'dyneq',
              value: bandOn,
              onChanged: m.dyneqOn ? setBandOn : null,
            ),
          ],
        ),
        const SizedBox(height: AuraSpace.sm),
        ValueSlider(
          controlId: 'param.dyneq.$bandName.freq',
          controlSection: 'dyneq',
          label: l.dyneqFreq,
          value: freq,
          defaultValue: defFreq,
          onResetToDefault: () => setFreq(defFreq),
          min: freqMin,
          max: freqMax,
          unit: 'Hz',
            step: 1, // UX-FX-11
          enabled: en,
          format: (v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)} kHz' : v.toStringAsFixed(0),
          onChanged: setFreq,
          onChangedEnd: setFreq,
        ),
        const SizedBox(height: AuraSpace.sm),
        ValueSlider(
          controlId: 'param.dyneq.$bandName.q',
          controlSection: 'dyneq',
          label: l.dyneqQ,
          infoMessage: l.dqShapeNote,
          value: q,
          defaultValue: defQ,
          onResetToDefault: () => setQ(defQ),
          min: qMin,
          max: qMax,
          unit: '',
            step: 0.01, // UX-FX-11
          enabled: en,
          format: (v) => v.toStringAsFixed(2),
          onChanged: setQ,
          onChangedEnd: setQ,
        ),
        const SizedBox(height: AuraSpace.sm),
        ValueSlider(
          controlId: 'param.dyneq.$bandName.gain',
          controlSection: 'dyneq',
          label: l.dyneqGain,
          infoMessage: l.dqHintStaticGain,
          value: gain,
          defaultValue: defGain,
          onResetToDefault: () => setGain(defGain),
          min: -12,
          max: 12,
          unit: 'dB',
            step: 0.1, // UX-FX-11
          enabled: en,
          format: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
          onChanged: setGain,
          onChangedEnd: setGain,
        ),
        const SizedBox(height: AuraSpace.sm),
        ValueSlider(
          controlId: 'param.dyneq.$bandName.range',
          controlSection: 'dyneq',
          label: l.dyneqRange,
          infoMessage: l.dqHintRange,
          value: range,
          defaultValue: defRange,
          onResetToDefault: () => setRange(defRange),
          min: 0,
          max: 24,
          unit: 'dB',
            step: 0.1, // UX-FX-11
          enabled: en,
          format: (v) => v.toStringAsFixed(1),
          onChanged: setRange,
          onChangedEnd: setRange,
        ),
        const SizedBox(height: AuraSpace.sm),
        ValueSlider(
          controlId: 'param.dyneq.$bandName.threshold',
          controlSection: 'dyneq',
          label: l.dyneqThreshold,
          infoMessage: l.dqHintThreshold,
          value: threshold,
          defaultValue: defThreshold,
          onResetToDefault: () => setThreshold(defThreshold),
          min: -60,
          max: 0,
          unit: 'dB',
            step: 1, // UX-FX-11
          enabled: en,
          format: (v) => v.toStringAsFixed(0),
          onChanged: setThreshold,
          onChangedEnd: setThreshold,
        ),
        const SizedBox(height: AuraSpace.xs),
        _DyneqTimingExpander(
          key: ValueKey('dyneq.timing.$bandName'),
          bandLabel: bandLabel,
          band: band,
          model: m,
          enabled: en,
        ),
      ],
    );
  }
}

class _DyneqTimingExpander extends StatefulWidget {
  final String bandLabel;
  final int band;
  final AppModel model;
  final bool enabled;

  const _DyneqTimingExpander({
    super.key,
    required this.bandLabel,
    required this.band,
    required this.model,
    required this.enabled,
  });

  @override
  State<_DyneqTimingExpander> createState() => _DyneqTimingExpanderState();
}

class _DyneqTimingExpanderState extends State<_DyneqTimingExpander> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final m = widget.model;
    final band = widget.band;
    final bandName = _kDyneqBandNames[band];
    final bandLabel = widget.bandLabel;
    final en = widget.enabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: _expanded,
          child: InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            // UX-FX-15：触屏展开行命中高 ≥44。
            padding: EdgeInsets.symmetric(
                vertical: context.usesTouchInput ? 14 : 4),
            child: Row(
              children: [
                Icon(
                  _expanded ? Icons.arrow_drop_down : Icons.arrow_right,
                  size: 16,
                  color: p.textDim,
                ),
                const SizedBox(width: 2),
                Text(l.dqIndepTiming, style: monoOf(p, size: 10, color: p.textDim)),
              ],
            ),
          ),
        ),
        ),
        if (_expanded) ...[
          const SizedBox(height: AuraSpace.xs),
          ValueSlider(
            controlId: 'param.dyneq.$bandName.attack',
            controlSection: 'dyneq',
            label: l.fxDyneqAttackLabel(bandLabel),
            infoMessage: l.dqHintBandAttack,
            value: band == 0 ? m.dyneqB1Attack : (band == 1 ? m.dyneqB2Attack : m.dyneqB3Attack),
            defaultValue: band == 0
                ? ParamDefaults.dyneqB1Attack
                : (band == 1
                    ? ParamDefaults.dyneqB2Attack
                    : ParamDefaults.dyneqB3Attack),
            onResetToDefault: () {
              if (band == 0) {
                m.setDyneqB1Attack(ParamDefaults.dyneqB1Attack);
              } else if (band == 1) {
                m.setDyneqB2Attack(ParamDefaults.dyneqB2Attack);
              } else {
                m.setDyneqB3Attack(ParamDefaults.dyneqB3Attack);
              }
            },
            min: 0.1,
            max: 100,
            unit: 'ms',
            step: 0.1, // UX-FX-11
            enabled: en,
            format: (v) => v.toStringAsFixed(1),
            onChanged: (v) {
              if (band == 0) {
                m.setDyneqB1Attack(v);
              } else if (band == 1) {
                m.setDyneqB2Attack(v);
              } else {
                m.setDyneqB3Attack(v);
              }
            },
          ),
          const SizedBox(height: AuraSpace.xs),
          ValueSlider(
            controlId: 'param.dyneq.$bandName.release',
            controlSection: 'dyneq',
            label: l.fxDyneqReleaseLabel(bandLabel),
            infoMessage: l.dqHintBandRelease,
            value: band == 0 ? m.dyneqB1Release : (band == 1 ? m.dyneqB2Release : m.dyneqB3Release),
            defaultValue: band == 0
                ? ParamDefaults.dyneqB1Release
                : (band == 1
                    ? ParamDefaults.dyneqB2Release
                    : ParamDefaults.dyneqB3Release),
            onResetToDefault: () {
              if (band == 0) {
                m.setDyneqB1Release(ParamDefaults.dyneqB1Release);
              } else if (band == 1) {
                m.setDyneqB2Release(ParamDefaults.dyneqB2Release);
              } else {
                m.setDyneqB3Release(ParamDefaults.dyneqB3Release);
              }
            },
            min: 10,
            max: 1000,
            unit: 'ms',
            step: 1, // UX-FX-11
            enabled: en,
            format: (v) => v.toStringAsFixed(0),
            onChanged: (v) {
              if (band == 0) {
                m.setDyneqB1Release(v);
              } else if (band == 1) {
                m.setDyneqB2Release(v);
              } else {
                m.setDyneqB3Release(v);
              }
            },
          ),
        ],
      ],
    );
  }
}


/// 深色主题动态均衡器频响图：三段独立曲线 + 总静态响应 + 动态范围阴影 + 可点选节点。
class _DynamicEqScope extends StatelessWidget {
  final AppModel model;
  final AuraPalette palette;
  final int selectedBand;
  final ValueChanged<int> onSelectBand;

  const _DynamicEqScope({
    required this.model,
    required this.palette,
    required this.selectedBand,
    required this.onSelectBand,
  });

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final labels = [l.dyneqBandLow, l.dyneqBandMid, l.dyneqBandHigh];
    // RV22-APP-43：频响图给读屏一个节点——当前段 + 频率/增益摘要
    // （选段本身仍可经上方页签完成，图上点选是捷径）。
    final freqs = [model.dyneqLowFreq, model.dyneqMidFreq, model.dyneqHighFreq];
    final gains = [model.dyneqLowGain, model.dyneqMidGain, model.dyneqHighGain];
    final sel = selectedBand.clamp(0, 2);
    return Semantics(
      container: true,
      label: '${l.dyneqTitle}: ${labels[sel]} '
          '${freqs[sel].toStringAsFixed(0)} Hz, '
          '${gains[sel].toStringAsFixed(1)} dB',
      child: Container(
      key: const ValueKey('dyneqGraph'),
      width: double.infinity,
      height: 156,
      decoration: BoxDecoration(
        color: palette.panel.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(
          color: palette.hairline.withValues(alpha: 0.45),
          width: 1.0,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) {
                // APP-15（2026-12-21）：节点画在 (freq, gain)，命中按二维距离
                // 判定（旧实现只比 x 距离——点在图下部高频节点正下方也会选中
                // 一个 x 最近但 y 很远的节点）。
                const left = 28.0;
                const right = 16.0;
                const top = 12.0;
                const bottom = 24.0;
                const maxGain = 18.0;
                final plotW = (width - left - right).clamp(1.0, 100000.0);
                final plotH = (156.0 - top - bottom).clamp(1.0, 100000.0);
                final cy = top + plotH / 2.0;
                final halfH = plotH / 2.0;
                final px = details.localPosition.dx;
                final py = details.localPosition.dy;
                final logMin = math.log(20.0);
                final logMax = math.log(20000.0);
                final freqs = [
                  model.dyneqLowFreq,
                  model.dyneqMidFreq,
                  model.dyneqHighFreq,
                ];
                final gains = [
                  model.dyneqLowGain,
                  model.dyneqMidGain,
                  model.dyneqHighGain,
                ];
                var best = 0;
                var bestDist = double.infinity;
                for (var b = 0; b < 3; b++) {
                  final f = freqs[b].clamp(20.0, 20000.0);
                  final xb = left +
                      plotW * (math.log(f) - logMin) / (logMax - logMin);
                  final g = gains[b].clamp(-maxGain, maxGain);
                  final yb = cy - (g / maxGain) * halfH;
                  final dx = xb - px;
                  final dy = yb - py;
                  final d = dx * dx + dy * dy;
                  if (d < bestDist) {
                    bestDist = d;
                    best = b;
                  }
                }
                onSelectBand(best);
              },
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size(width, 156),
                  painter: _DynamicEqPainter(
                    textScale: MediaQuery.textScalerOf(context)
                        .scale(1)
                        .clamp(1.0, 1.6),
                    active: model.dyneqOn,
                    palette: palette,
                    selectedBand: selectedBand,
                    bandLabels: labels,
                    lowOn: model.dyneqLowOn,
                    lowFreq: model.dyneqLowFreq,
                    lowQ: model.dyneqLowQ,
                    lowGain: model.dyneqLowGain,
                    lowRange: model.dyneqLowRange,
                    lowThreshold: model.dyneqLowThreshold,
                    midOn: model.dyneqMidOn,
                    midFreq: model.dyneqMidFreq,
                    midQ: model.dyneqMidQ,
                    midGain: model.dyneqMidGain,
                    midRange: model.dyneqMidRange,
                    midThreshold: model.dyneqMidThreshold,
                    highOn: model.dyneqHighOn,
                    highFreq: model.dyneqHighFreq,
                    highQ: model.dyneqHighQ,
                    highGain: model.dyneqHighGain,
                    highRange: model.dyneqHighRange,
                    highThreshold: model.dyneqHighThreshold,
                    sampleRate: model.engineRate,
                  ),
                ),
              ),
            );
          },
        ),
      ),
      ),
    );
  }
}

class _DynamicEqPainter extends CustomPainter {
  final double textScale;
  final bool active;
  final AuraPalette palette;
  final int selectedBand;
  final List<String> bandLabels;
  final bool lowOn;
  final double lowFreq;

  /// shelf 斜率 S（APP2-53：此前不接入画笔，调 Q 曲线不动）。
  final double lowQ;
  final double lowGain;
  final double lowRange;
  final double lowThreshold;
  final bool midOn;
  final double midFreq;
  final double midQ;
  final double midGain;
  final double midRange;
  final double midThreshold;
  final bool highOn;
  final double highFreq;
  final double highQ;
  final double highGain;
  final double highRange;
  final double highThreshold;

  /// 引擎实际采样率（RBJ 系数用它做双线性预畸变）。
  final int sampleRate;

  _DynamicEqPainter({
    this.textScale = 1,
    required this.active,
    required this.palette,
    required this.selectedBand,
    required this.bandLabels,
    required this.lowOn,
    required this.lowFreq,
    this.lowQ = 0.707,
    required this.lowGain,
    required this.lowRange,
    this.lowThreshold = -30.0,
    required this.midOn,
    required this.midFreq,
    required this.midQ,
    required this.midGain,
    required this.midRange,
    this.midThreshold = -30.0,
    required this.highOn,
    required this.highFreq,
    this.highQ = 0.707,
    required this.highGain,
    required this.highRange,
    this.highThreshold = -30.0,
    this.sampleRate = 0,
  });

  static const double _minF = 20.0;
  static const double _maxF = 20000.0;
  static const double _maxGain = 18.0;

  double _freqToX(double f, double left, double width) {
    final clamped = f.clamp(_minF, _maxF);
    return left +
        width *
            ((math.log(clamped) - math.log(_minF)) /
                (math.log(_maxF) - math.log(_minF)));
  }

  double _gainToY(double g, double cy, double halfH) {
    final clamped = g.clamp(-_maxGain, _maxGain);
    return cy - (clamped / _maxGain) * halfH;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    const left = 28.0;
    const right = 16.0;
    const top = 12.0;
    const bottom = 24.0;
    final plotW = w - left - right;
    final plotH = h - top - bottom;
    if (plotW <= 0 || plotH <= 0) return;
    final cy = top + plotH / 2.0;
    final halfH = plotH / 2.0;

    final grid = Paint()
      ..color = palette.hairline.withValues(alpha: 0.16)
      ..strokeWidth = 0.8;

    const gridFreqs = [20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0, 20000.0];
    const gridLabels = ['20', '50', '100', '200', '500', '1k', '2k', '5k', '10k', '20k'];
    for (var i = 0; i < gridFreqs.length; i++) {
      final x = _freqToX(gridFreqs[i], left, plotW);
      canvas.drawLine(Offset(x, top), Offset(x, top + plotH), grid);
      final tp = TextPainter(
        text: TextSpan(
          text: gridLabels[i],
          style: monoOf(
            palette,
            size: 8.5 * textScale,
            color: palette.textDim.withValues(alpha: 0.55),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x - tp.width / 2.0, top + plotH + 5.0));
    }

    for (final g in [12.0, 6.0, 0.0, -6.0, -12.0]) {
      final y = _gainToY(g, cy, halfH);
      final isZero = g == 0.0;
      canvas.drawLine(
        Offset(left, y),
        Offset(left + plotW, y),
        Paint()
          ..color = isZero
              ? palette.hairline.withValues(alpha: 0.45)
              : palette.hairline.withValues(alpha: 0.14)
          ..strokeWidth = isZero ? 1.0 : 0.8,
      );
      if (g == 12.0 || g == 0.0 || g == -12.0) {
        final tp = TextPainter(
          text: TextSpan(
            text: '${g > 0 ? '+' : ''}${g.toInt()}',
            style: monoOf(
              palette,
              size: 8.5 * textScale,
              color: palette.textDim.withValues(alpha: 0.55),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(left - tp.width - 5.0, y - tp.height / 2.0));
      }
    }

    // APP2-53（2026-12-20）：曲线改用引擎的 RBJ 真实幅频（shelf 带 Q），
    // 动态曲线按 threshold 折算满刻度交叉淡化权重——见 dyneq_curve.dart。
    // 三段级联，dB 相加；段级交叉淡化在幅度域做（与引擎同式）。
    final fs = sampleRate > 0 ? sampleRate.toDouble() : kDyneqCurveNominalRate;
    final bands = [
      DyneqBand(
          kind: DyneqBandKind.lowShelf,
          on: lowOn,
          freq: lowFreq,
          q: lowQ,
          gain: lowGain,
          range: lowRange,
          threshold: lowThreshold),
      DyneqBand(
          kind: DyneqBandKind.bell,
          on: midOn,
          freq: midFreq,
          q: midQ,
          gain: midGain,
          range: midRange,
          threshold: midThreshold),
      DyneqBand(
          kind: DyneqBandKind.highShelf,
          on: highOn,
          freq: highFreq,
          q: highQ,
          gain: highGain,
          range: highRange,
          threshold: highThreshold),
    ];
    const steps = 120;
    final bandPts = <List<Offset>>[<Offset>[], <Offset>[], <Offset>[]];
    final lowPts = bandPts[0];
    final midPts = bandPts[1];
    final highPts = bandPts[2];
    final staticPts = <Offset>[];
    final dynPts = <Offset>[];
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final f = _minF * math.pow(_maxF / _minF, t);
      final x = left + plotW * t;
      var staticDb = 0.0;
      var dynDb = 0.0;
      for (var b = 0; b < 3; b++) {
        final s = dyneqBandStaticDb(bands[b], f, fs);
        bandPts[b].add(Offset(x, _gainToY(s, cy, halfH)));
        staticDb += s;
        dynDb += dyneqBandDynamicDb(bands[b], f, fs);
      }
      staticPts.add(Offset(x, _gainToY(staticDb, cy, halfH)));
      dynPts.add(Offset(x, _gainToY(dynDb, cy, halfH)));
    }

    if (active) {
      final bandPath = Path()..moveTo(staticPts.first.dx, staticPts.first.dy);
      for (final pt in staticPts) {
        bandPath.lineTo(pt.dx, pt.dy);
      }
      for (var i = dynPts.length - 1; i >= 0; i--) {
        bandPath.lineTo(dynPts[i].dx, dynPts[i].dy);
      }
      bandPath.close();
      canvas.drawPath(
        bandPath,
        Paint()
          ..color = palette.warning.withValues(alpha: 0.12)
          ..style = PaintingStyle.fill,
      );
      final dynPath = Path()..moveTo(dynPts.first.dx, dynPts.first.dy);
      for (final pt in dynPts) {
        dynPath.lineTo(pt.dx, pt.dy);
      }
      canvas.drawPath(
        dynPath,
        Paint()
          ..color = palette.warning.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }

    final colors = [palette.accent, palette.warning, palette.accent2];
    final bandPaths = [lowPts, midPts, highPts];
    for (var b = 0; b < 3; b++) {
      final on = b == 0 ? lowOn : (b == 1 ? midOn : highOn);
      final path = Path()..moveTo(bandPaths[b].first.dx, bandPaths[b].first.dy);
      for (final pt in bandPaths[b]) {
        path.lineTo(pt.dx, pt.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = colors[b].withValues(
            alpha: on && active ? (selectedBand == b ? 0.85 : 0.28) : 0.12,
          )
          ..style = PaintingStyle.stroke
          ..strokeWidth = selectedBand == b ? 1.8 : 1.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    final staticPath = Path()..moveTo(staticPts.first.dx, staticPts.first.dy);
    for (final pt in staticPts) {
      staticPath.lineTo(pt.dx, pt.dy);
    }
    canvas.drawPath(
      staticPath,
      Paint()
        ..color = active ? palette.text : palette.textDim
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final freqs = [lowFreq, midFreq, highFreq];
    final gains = [lowGain, midGain, highGain];
    final ons = [lowOn, midOn, highOn];
    for (var b = 0; b < 3; b++) {
      final on = ons[b];
      final ax = _freqToX(freqs[b], left, plotW);
      final ay = _gainToY(gains[b], cy, halfH);
      final c = colors[b];
      final color = on && active ? c : palette.textDim.withValues(alpha: 0.55);
      if (selectedBand == b) {
        canvas.drawCircle(
          Offset(ax, ay),
          9.0,
          Paint()..color = c.withValues(alpha: 0.16),
        );
        canvas.drawCircle(
          Offset(ax, ay),
          9.0,
          Paint()
            ..color = c.withValues(alpha: 0.6)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
      }
      canvas.drawCircle(Offset(ax, ay), selectedBand == b ? 4.6 : 3.6, Paint()..color = color);
      canvas.drawCircle(
        Offset(ax, ay),
        selectedBand == b ? 4.6 : 3.6,
        Paint()
          ..color = palette.panel
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      canvas.drawCircle(
        Offset(ax, ay),
        selectedBand == b ? 2.0 : 1.6,
        Paint()..color = palette.panel,
      );

      final tp = TextPainter(
        text: TextSpan(
          text: bandLabels[b],
          style: labelOf(palette, color: color).copyWith(
            fontSize: (9.0 * textScale).clamp(9.0, 14.0),
            fontWeight: selectedBand == b ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final labelY = (gains[b] >= 0) ? ay - tp.height - 5.0 : ay + 5.0;
      final labelX = (ax - tp.width / 2.0).clamp(left, left + plotW - tp.width);
      if (selectedBand == b) {
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(labelX - 4, labelY - 1, tp.width + 8, tp.height + 2),
          const Radius.circular(4),
        );
        canvas.drawRRect(rect, Paint()..color = c.withValues(alpha: 0.16));
      }
      tp.paint(canvas, Offset(labelX, labelY));
    }
  }

  @override
  bool shouldRepaint(_DynamicEqPainter old) =>
      old.active != active ||
      old.palette != palette ||
      old.selectedBand != selectedBand ||
      old.bandLabels.join('|') != bandLabels.join('|') ||
      old.lowOn != lowOn ||
      old.lowFreq != lowFreq ||
      old.lowQ != lowQ ||
      old.lowGain != lowGain ||
      old.lowRange != lowRange ||
      old.lowThreshold != lowThreshold ||
      old.midOn != midOn ||
      old.midFreq != midFreq ||
      old.midQ != midQ ||
      old.midGain != midGain ||
      old.midRange != midRange ||
      old.midThreshold != midThreshold ||
      old.highOn != highOn ||
      old.highFreq != highFreq ||
      old.highQ != highQ ||
      old.highGain != highGain ||
      old.highRange != highRange ||
      old.highThreshold != highThreshold ||
      old.sampleRate != sampleRate ||
      old.textScale != textScale;
}
