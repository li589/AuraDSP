// part of effects_page.dart —— P1 按卡拆分，纯搬运零改行。
// 共享 import 与 EffectsPage/ValueSlider 见父文件。
part of '../effects_page.dart';

/* ---- 01 Compressor (动态压限器) ---- */

/// GR 表满量程（dB）。平滑目标钳制与右侧刻度绘制共用同一口径
/// （此前读数钳到 24 dB、刻度只画到 18 dB，显示相互矛盾）。
const double _kCompGrFullScaleDb = 18.0;

class _CompressorCard extends StatefulWidget {
  final AppModel model;
  const _CompressorCard({required this.model});

  @override
  State<_CompressorCard> createState() => _CompressorCardState();
}

class _CompressorCardState extends State<_CompressorCard> {
  bool _showMultiband = false;
  bool _freeFrequency = false;

  AppModel get model => widget.model;

  /// 引擎压缩量 = overDb × (1−1/ratio) × DREmult，DREmult 即 7 段频带权重
  /// 插值。全段为 0 时压限器不产生任何衰减——这是合法但极易误解的状态
  ///（如应用「All Effects Off」后单独开启压限），UI 须显式说明。
  bool get _bandsFlat => model.compGains.every((g) => g.abs() < 0.02);

  /// 频带权重的宽带平均，作为传输曲线斜率与小球位置的等效权重。
  double get _bandWeight => model.compGains.isEmpty
      ? 0.0
      : model.compGains.reduce((a, b) => a + b) / model.compGains.length;

  /// 按当前 7 段平均权重换算的有效压缩比率（仅解释 UI，不改引擎参数）。
  double get _effectiveRatio =>
      compEffectiveRatio(model.compRatio, _bandWeight);

  double get _minBandEffectiveRatio {
    if (model.compGains.isEmpty) return _effectiveRatio;
    return model.compGains
        .map((g) => compEffectiveRatio(model.compRatio, g))
        .reduce((a, b) => a < b ? a : b);
  }

  double get _maxBandEffectiveRatio {
    if (model.compGains.isEmpty) return _effectiveRatio;
    return model.compGains
        .map((g) => compEffectiveRatio(model.compRatio, g))
        .reduce((a, b) => a > b ? a : b);
  }

  /// MB 主卡摘要：enable + mute/solo 之后的实际参与段数。
  int get _activeBandCount {
    final anySolo = model.compBandSolos.any((v) => v);
    var n = 0;
    for (var i = 0; i < 7; i++) {
      if (model.compBandEnables[i] &&
          !model.compBandMutes[i] &&
          (!anySolo || model.compBandSolos[i])) {
        n++;
      }
    }
    return n;
  }

  void _restoreDefaultBands() {
    for (
      var i = 0;
      i < model.compGains.length && i < kCompDefaultGains.length;
      i++
    ) {
      model.setCompGain(i, kCompDefaultGains[i]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    // Android SystemFxBridge 只有 3 段平台 MBC，P2 真多段不可用；桌面/APO 支持。
    final supportsMultiband =
        defaultTargetPlatform != TargetPlatform.android;
    final mb = model.compMultiband;

    return SectionCard(
      // 语义 key（S2）：测试按 key 定位卡片，文案随 l10n 变化不影响。
      key: const ValueKey('effect.card.comp'),
      index: kEffectCardIndex['comp'],
      title: l.compTitle,
      titleTooltip: l.compHint,
      collapsed: !model.compOn,
      latencyMs: model.componentLatency('comp').ms,
      latencyEnabled: model.isSectionEnabled('comp'),
      latencyMeasured: model.componentLatency('comp').measured,
      latencyEstimated: model.componentLatency('comp').estimated,
      latencyMode: model.componentLatency('comp').mode,
      latencyProbing: model.isProbingLatency('comp'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('comp')
          ? () => model.refreshComponentLatency('comp')
          : null,
      latencyTick: model.getComponentLatencyTick('comp'),
      trailing: ParamSwitch(param: ParamRegistry.compEnable, model: model),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 商业级动态响应传输曲线与 GR 衰减条（Ticker 驱动平滑回弹）。
          // MB 模式下全局 threshold/ratio/attack/release 不参与，曲线会误导。
          if (!mb)
            _CompressorTransferScope(model: model, bandWeight: _bandWeight)
          else
            Text(
              l.compMultibandCardHint,
              style: captionOf(p, color: p.textDim),
            ),
          const SizedBox(height: AuraSpace.xs),
          Text(
            mb ? l.compQuickHintMultiband : l.compQuickHint,
            style: captionOf(p, color: p.textDim),
          ),
          if (model.compOn && !mb && _bandsFlat) ...[
            const SizedBox(height: AuraSpace.xs),
            Row(
              children: [
                Icon(Icons.warning_amber_rounded, size: 12, color: p.warning),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    l.compBandsFlatWarning,
                    style: captionOf(
                      p,
                      color: p.warning,
                    ).copyWith(fontSize: 10),
                  ),
                ),
                TextButton(
                  key: const ValueKey('compBandsRestoreButton'),
                  onPressed: _restoreDefaultBands,
                  style: TextButton.styleFrom(
                    minimumSize: Size(0, context.touchTargetAtLeast(24)),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    tapTargetSize: context.usesTouchInput
                        ? MaterialTapTargetSize.padded
                        : MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    l.compBandsRestoreDefault,
                    style: captionOf(p, color: p.accent).copyWith(fontSize: 10),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AuraSpace.sm),

          if (!mb) ...[
            // 核心滑块 1：压缩阈值 (Threshold)
            ParamSlider(
              param: ParamRegistry.compThreshold,
              model: model,
              customLabel: l.compThreshold,
              infoMessage: l.compHintThreshold,
              onChangedEnd: (v) => model.setCompThreshold(v, forceFlush: true),
            ),
            const SizedBox(height: AuraSpace.sm),
          ],

          // 核心滑块：软拐点（0 = 旧硬拐点）
          ParamSlider(
            param: ParamRegistry.compKnee,
            model: model,
            customLabel: l.compKnee,
            infoMessage: l.compHintKnee,
          ),
          const SizedBox(height: AuraSpace.sm),

          if (!mb) ...[
            // 核心滑块 2：压缩比率 (Ratio)
            ParamSlider(
              param: ParamRegistry.compRatio,
              model: model,
              customLabel: l.compRatio,
              infoMessage: l.compHintRatio,
            ),
            const SizedBox(height: AuraSpace.xs),
            Text(
              l.compRatioEffective(
                _effectiveRatio.isFinite
                    ? _effectiveRatio.toStringAsFixed(2)
                    : '∞',
                model.compRatio.toStringAsFixed(1),
                _bandWeight.toStringAsFixed(2),
              ),
              style: captionOf(p, color: p.textDim),
            ),
            const SizedBox(height: AuraSpace.sm),
          ],

          if (!mb) ...[
            // 核心滑块 3/4：Attack / Release
            ParamSlider(
              param: ParamRegistry.compAttack,
              model: model,
              customLabel: l.compAttack,
              infoMessage: l.compHintAttack,
              customMin: 0.001,
              customUnit: 'ms',
              customFormat: (v) => (v * 1000).toStringAsFixed(0),
            ),
            const SizedBox(height: AuraSpace.sm),
            ParamSlider(
              param: ParamRegistry.compRelease,
              model: model,
              customLabel: l.compRelease,
              infoMessage: l.compHintRelease,
              customMin: 0.02,
              customUnit: 'ms',
              customFormat: (v) => (v * 1000).toStringAsFixed(0),
            ),
            const SizedBox(height: AuraSpace.sm),
          ],

          // 主控：干湿比（并行压缩）
          ParamSlider(
            param: ParamRegistry.compMix,
            model: model,
            customLabel: l.compMix,
            infoMessage: l.compHintMix,
          ),
          const SizedBox(height: AuraSpace.sm),

          // 主控：输出补偿 / 自动增益
          OutputGainFrame(
            child: Column(
              children: [
                ParamAutoGainRow(
                  param: ParamRegistry.compAutoGain,
                  model: model,
                  label: l.autoGainCompensation,
                  tooltip: l.autoGainCompensationTooltip,
                ),
                const SizedBox(height: AuraSpace.xs),
                ParamOutputGainSlider(
                  param: ParamRegistry.compOutputGain,
                  model: model,
                  label: l.outputGainGate,
                  infoMessage: l.outputGainGateTooltip,
                ),
              ],
            ),
          ),
          const SizedBox(height: AuraSpace.sm),
          AdvancedSection(
              traceId: 'comp.advanced',
            title: l.compExpert,
            // 折叠标题的折叠态 key：测试点它展开高级面板，不靠文案。
            key: const ValueKey('effect.comp.advanced'),
            summary:
                mb
                    ? l.compMultibandSummary(
                        _activeBandCount,
                      )
                    : '${model.compThreshold.toStringAsFixed(0)} dB · ${model.compRatio.toStringAsFixed(1)}:1 · ${(model.compAttack * 1000).toStringAsFixed(0)}/${(model.compRelease * 1000).toStringAsFixed(0)} ms',
            builder: (ctx) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // P2：真多段开关与 7 段独立参数。
                if (supportsMultiband) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l.compMultiband,
                        style: labelOf(p, color: p.text),
                      ),
                    ),
                    AuraSwitch(
                      key: const ValueKey('compMultibandEnableSwitch'),
                      traceSection: 'comp',
                      value: model.compMultiband,
                      onChanged: model.setCompMultiband,
                    ),
                  ],
                ),
                if (model.compMultiband) ...[
                  const SizedBox(height: AuraSpace.xs),
                  for (var b = 0; b < 7; b++) ...[
                    Text(
                      l.compBandLabel(b + 1),
                      style: labelOf(p, color: p.accent),
                    ),
                    const SizedBox(height: 2),
                    ParamSlider(
                      param: ParamRegistry.compBandSpecs[b * 7] as ParamSpec<double>,
                      model: model,
                      customLabel: l.compThreshold,
                      infoMessage: l.compHintThreshold,
                    ),
                    ParamSlider(
                      param: ParamRegistry.compBandSpecs[b * 7 + 1] as ParamSpec<double>,
                      model: model,
                      customLabel: l.compRatio,
                      infoMessage: l.compHintRatio,
                    ),
                    ParamSlider(
                      param: ParamRegistry.compBandSpecs[b * 7 + 2] as ParamSpec<double>,
                      model: model,
                      customLabel: l.compAttack,
                      infoMessage: l.compHintAttack,
                    ),
                    ParamSlider(
                      param: ParamRegistry.compBandSpecs[b * 7 + 3] as ParamSpec<double>,
                      model: model,
                      customLabel: l.compRelease,
                      infoMessage: l.compHintRelease,
                    ),
                    Wrap(
                      spacing: AuraSpace.md,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(l.compBandEnable, style: captionOf(p)),
                            AuraSwitch(
                              key: ValueKey('comp.band${b + 1}.enable'),
                              traceSection: 'comp',
                              value: model.compBandEnables[b],
                              onChanged: (v) => model.setCompBandEnabled(b, v),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(l.compBandSolo, style: captionOf(p)),
                            AuraSwitch(
                              key: ValueKey('comp.band${b + 1}.solo'),
                              traceSection: 'comp',
                              value: model.compBandSolos[b],
                              onChanged: (v) => model.setCompBandSolo(b, v),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(l.compBandMute, style: captionOf(p)),
                            AuraSwitch(
                              key: ValueKey('comp.band${b + 1}.mute'),
                              traceSection: 'comp',
                              value: model.compBandMutes[b],
                              onChanged: (v) => model.setCompBandMute(b, v),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const Divider(height: AuraSpace.md),
                  ],
                ],
                ] else
                  Text(
                    l.compMultibandUnsupported,
                    style: captionOf(p, color: p.textDim),
                  ),
                const SizedBox(height: AuraSpace.md),
                // 1. 频带权重（频谱压缩量；全局 threshold/ratio 的逐段缩放）
                if (!model.compMultiband) ...[
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              l.compMultibandFineTune,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: labelOf(p, color: p.text),
                            ),
                          ),
                          const SizedBox(width: AuraSpace.xxs),
                          InfoBadge(message: l.compHintBands),
                        ],
                      ),
                    ),
                    AuraSwitch(
                      key: const ValueKey('compMultibandSwitch'),
                      traceSection: 'comp',
                      value: _showMultiband,
                      onChanged: (v) => setState(() => _showMultiband = v),
                    ),
                  ],
                ),
                if (_showMultiband) ...[
                  const SizedBox(height: AuraSpace.xs),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l.compFreeFrequency,
                          style: labelOf(p, color: p.text),
                        ),
                      ),
                      const SizedBox(width: AuraSpace.xs),
                      Semantics(
                        button: true,
                        label: l.compResetFrequencies,
                        child: IconButton(
                          key: const ValueKey('compResetFrequenciesButton'),
                          tooltip: l.compResetFrequencies,
                          onPressed: model.resetCompFrequencies,
                          icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        ),
                      ),
                      const SizedBox(width: AuraSpace.xs),
                      AuraSwitch(
                        key: const ValueKey('compFreeFrequencySwitch'),
                        traceSection: 'comp',
                        value: _freeFrequency,
                        onChanged: (v) => setState(() => _freeFrequency = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: AuraSpace.xs),
                  SizedBox(
                    height: 240,
                    child: CompBandEditor(
                      frequencies: model.compFreqs,
                      gains: model.compGains,
                      freeFrequency: _freeFrequency,
                      onFrequencyChanged: model.setCompFreq,
                      onGainChanged: model.setCompGain,
                    ),
                  ),
                ],
                const SizedBox(height: AuraSpace.xs),
                Text(
                  l.compBandEffectiveRange(
                    _minBandEffectiveRatio.isFinite
                        ? _minBandEffectiveRatio.toStringAsFixed(2)
                        : '∞',
                    _maxBandEffectiveRatio.isFinite
                        ? _maxBandEffectiveRatio.toStringAsFixed(2)
                        : '∞',
                    model.compRatio.toStringAsFixed(1),
                  ),
                  style: captionOf(p, color: p.textDim),
                ),
                const SizedBox(height: AuraSpace.md),
                ] else
                  Text(
                    l.compBandWeightIgnored,
                    style: captionOf(p, color: p.textDim),
                  ),
                // 2. 分析颗粒度模式 (Granularity)
                Tooltip(
                  message: [
                    l.compGranularityCoarse,
                    l.compGranularityNormal,
                    l.compGranularityFine,
                    l.compGranularityUltraFine,
                    l.compGranularityMaximum,
                  ][model.compGranularity.clamp(0, 4)],
                  child: ValueSlider(
                    key: const ValueKey('compGranularitySlider'),
                    controlId: 'param.comp.granularity',
                    controlSection: 'comp',
                    label: l.compGranularity,
                    infoMessage: l.compHintBandwidth,
                    value: model.compGranularity.clamp(0, 4).toDouble(),
                    defaultValue: ParamRegistry.compGranularity.defaultValue
                        .toDouble(),
                    min: 0,
                    max: 4,
                    divisions: 4,
                    unit: '',
                    enabled: model.compOn,
                    format: (v) => [
                      l.compGranularityVeryLow,
                      l.compGranularityLow,
                      l.compGranularityMedium,
                      l.compGranularityHigh,
                      l.compGranularityVeryHigh,
                    ][v.round().clamp(0, 4)],
                    onChanged: (v) => model.setCompGranularity(v.round()),
                  ),
                ),
                // UX-FX-17：档位说明常驻可见，不只靠 Tooltip。
                Text(
                  [
                    l.compGranularityCoarse,
                    l.compGranularityNormal,
                    l.compGranularityFine,
                    l.compGranularityUltraFine,
                    l.compGranularityMaximum,
                  ][model.compGranularity.clamp(0, 4)],
                  style: captionOf(p, color: p.textDim),
                ),
                const SizedBox(height: AuraSpace.sm),

                // 3. 时频分辨率 (Time-Frequency Resolution)
                Tooltip(
                  message: [
                    l.compTfresZeroLatency,
                    l.compTfresTransient,
                    l.compTfresBalanced,
                    l.compTfresFine,
                  ][compTfresEngineToUi(model.compTfresolution)],
                  child: ValueSlider(
                    key: const ValueKey('compTfresolutionSlider'),
                    controlId: 'param.comp.tfresolution',
                    controlSection: 'comp',
                    label: l.compTfresolution,
                    infoMessage: l.compHintTiming,
                    value: compTfresEngineToUi(model.compTfresolution)
                        .toDouble(),
                    defaultValue: compTfresEngineToUi(
                      ParamRegistry.compTfresolution.defaultValue,
                    ).toDouble(),
                    min: 0,
                    max: 3,
                    divisions: 3,
                    unit: '',
                    enabled: model.compOn,
                    format: (v) => [
                      l.compTfresZeroLatencyShort,
                      l.compTfresTransientShort,
                      l.compTfresBalancedShort,
                      l.compTfresFineShort,
                    ][v.round().clamp(0, 3)],
                    onChanged: (v) => model.setCompTfresolution(
                      compTfresUiToEngine(v.round()),
                    ),
                  ),
                ),
                Text(
                  [
                    l.compTfresZeroLatency,
                    l.compTfresTransient,
                    l.compTfresBalanced,
                    l.compTfresFine,
                  ][compTfresEngineToUi(model.compTfresolution)],
                  style: captionOf(p, color: p.textDim),
                ),
                const SizedBox(height: AuraSpace.md),

                // 4. 检波侧链高通（只影响检波，不改主音频）
                ParamSlider(
                  param: ParamRegistry.compScHpf,
                  model: model,
                  customLabel: l.compScHpf,
                  infoMessage: l.compHintScHpf,
                  customMin: 0,
                  customUnit: 'Hz',
                  customFormat: (v) =>
                      v <= 0 ? 'Off' : '${v.round()} Hz',
                ),
                const SizedBox(height: AuraSpace.md),
                ChannelRoutingSelector(model: model, paramKey: 'comp.channels'),
                if (model.compMode == 1) ...[
                  const SizedBox(height: AuraSpace.xs),
                  Builder(
                    builder: (context) {
                      final v = model.getParamById('comp.channels');
                      final mask = (v is num) ? v.toInt() : 0xFF;
                      const pairs = [
                        [0, 1],
                        [2, 3],
                        [4, 5],
                        [6, 7],
                      ];
                      var hasSemi = false;
                      for (final pair in pairs) {
                        final a = (mask & (1 << pair[0])) != 0;
                        final b = (mask & (1 << pair[1])) != 0;
                        if (a != b) {
                          hasSemi = true;
                          break;
                        }
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: p.accent2.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: p.accent2.withValues(alpha: 0.4),
                                    width: 0.5,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.speed_rounded,
                                      size: 12,
                                      color: p.accent2,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      l.compModePairBadge,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: p.accent2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              InfoBadge(message: l.compModePairHint),
                            ],
                          ),
                          if (hasSemi) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  size: 12,
                                  color: p.warning,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  l.compModeSemiSelectedWarning,
                                  style: captionOf(
                                    p,
                                    color: p.warning,
                                  ).copyWith(fontSize: 10),
                                ),
                              ],
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 动态压限特性传输曲线与实时 Gain Reduction 衰减表（物理 Ticker 驱动，告别停滞）
class _CompressorTransferScope extends StatefulWidget {
  final AppModel model;

  /// 7 段频带权重的宽带平均（DREmult），决定传输曲线实际斜率。
  final double bandWeight;

  const _CompressorTransferScope({
    required this.model,
    required this.bandWeight,
  });

  @override
  State<_CompressorTransferScope> createState() =>
      _CompressorTransferScopeState();
}

class _CompressorTransferScopeState extends State<_CompressorTransferScope>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _smoothGr = 0.0;
  double _targetGr = 0.0;
  double _smoothInDb = -48.0;
  double _targetInDb = -48.0;
  Duration _lastElapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.model.levelL.addListener(_updateTarget);
    widget.model.levelR.addListener(_updateTarget);
    widget.model.stageLevelsL.addListener(_updateTarget);
    widget.model.stageLevelsR.addListener(_updateTarget);
    widget.model.grComp.addListener(_updateTarget);
    widget.model.addListener(_onModelChanged);
    PlatformAdapters.instance.window.visibleListenable.addListener(
      _onVisibilityChanged,
    );
    _updateTarget();
  }

  void _onVisibilityChanged() {
    if (!PlatformAdapters.instance.window.isVisible) {
      if (_ticker.isActive) {
        _ticker.stop();
        _lastElapsed = Duration.zero;
      }
    } else if (widget.model.compOn) {
      _updateTarget();
    }
  }

  @override
  void dispose() {
    PlatformAdapters.instance.window.visibleListenable.removeListener(
      _onVisibilityChanged,
    );
    _ticker.dispose();
    widget.model.levelL.removeListener(_updateTarget);
    widget.model.levelR.removeListener(_updateTarget);
    widget.model.stageLevelsL.removeListener(_updateTarget);
    widget.model.stageLevelsR.removeListener(_updateTarget);
    widget.model.grComp.removeListener(_updateTarget);
    widget.model.removeListener(_onModelChanged);
    super.dispose();
  }

  void _onModelChanged() {
    _updateTarget();
    if (mounted &&
        widget.model.compOn &&
        PlatformAdapters.instance.window.isVisible) {
      setState(() {});
    }
  }

  /// 压缩器输入 tap 的 stage 槽位。
  ///
  /// vendor 段顺序可由「处理顺序」页调整，而 stage 遥测槽位按固定
  /// effect ID 记录（tube=0、comp=1…），不是链内位置。固定读
  /// `stageLevels[0]` 只在 tube 恰好排在 comp 前时才等于压缩器输入；
  /// 这里按当前 vendor 子序取 comp 的上一级。comp 位于 vendor 段首位时，
  /// 最近的上游 tap 是 dyneq 输出（14）。离散多声道链顺序固定为
  /// tube → bassmono → comp，comp 输入取 bassmono 输出（16）。
  int _compInputMeterIndex() {
    final model = widget.model;
    if (model.channelsMode == 1) return 16;
    final ids = (model.graphOrder ?? '')
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    final vendorOrder = vendorSubsequenceOf(ids);
    final compAt = vendorOrder.indexOf('comp');
    if (compAt > 0) {
      return kEffectStageById[vendorOrder[compAt - 1]]?.meterIndex ?? 0;
    }
    return 14;
  }

  void _updateTarget() {
    final model = widget.model;
    if (!model.compOn || !PlatformAdapters.instance.window.isVisible) {
      if (_ticker.isActive) {
        _ticker.stop();
        _lastElapsed = Duration.zero;
      }
      return;
    }

    // 压限器输入取当前链序中 comp 的上一级输出，而非固定 stage 0：
    // 旧实现用 tube 输出 + levelL/R 回退，用户拖拽 vendor 顺序后小球
    // 与阈值线、GR 读数会失配。
    final tapIndex = _compInputMeterIndex();
    final stageL = model.stageLevelsL.value;
    final stageR = model.stageLevelsR.value;
    final tapL = tapIndex >= 0 && tapIndex < stageL.length
        ? stageL[tapIndex]
        : -120.0;
    final tapR = tapIndex >= 0 && tapIndex < stageR.length
        ? stageR[tapIndex]
        : -120.0;
    final hasStageTap = tapL > -119.0 || tapR > -119.0;
    final inDb = hasStageTap
        ? math.max(tapL, tapR)
        : math.max(model.levelL.value, model.levelR.value);
    _targetInDb = inDb.clamp(-48.0, 0.0);

    // 只消费 C++ 引擎的真实 GR；0 dB 保持 0 dB，不在客户端编造压限读数。
    // 不再按宽带输入阈值清零：引擎是分频带检测器，某些频带在宽带电平
    // 低于阈值时就已触发压缩，清零会把真实衰减抹掉。小球与传输曲线是
    // 宽带近似，允许与 GR 表短暂不一致。
    final engineGr = model.grComp.value.abs().clamp(0.0, _kCompGrFullScaleDb);
    _targetGr = engineGr;

    // 瞬态响应 (Attack)
    if (_targetInDb >= _smoothInDb) {
      _smoothInDb = _targetInDb;
    }
    if (_targetGr >= _smoothGr) {
      _smoothGr = _targetGr;
    }

    // 若有电平流动或衰减需求且物理时钟未开，启动 Ticker
    final needsAnimation =
        _smoothInDb > -46.0 ||
        _targetInDb > -46.0 ||
        _smoothGr > 0.01 ||
        _targetGr > 0.01;

    if (needsAnimation && !_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    }
    if (mounted) setState(() {});
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    if (!widget.model.compOn || !PlatformAdapters.instance.window.isVisible) {
      if (_ticker.isActive) {
        _ticker.stop();
        _lastElapsed = Duration.zero;
      }
      return;
    }
    if (_lastElapsed == Duration.zero) {
      _lastElapsed = elapsed;
      return;
    }
    final dt = (elapsed - _lastElapsed).inMicroseconds / 1000000.0;
    _lastElapsed = elapsed;

    // 1. 电平物理小球平滑跟随
    final inDecay = math.exp(-dt / 0.12); // ~120ms 释放
    if (_targetInDb >= _smoothInDb) {
      _smoothInDb = _targetInDb;
    } else {
      _smoothInDb = _smoothInDb * inDecay + _targetInDb * (1.0 - inDecay);
    }

    // 2. 衰减表 Gain Reduction 物理平滑跟踪
    final tc = widget.model.compRelease.clamp(0.02, 0.5);
    final grDecay = math.exp(-dt / tc);
    if (_targetGr >= _smoothGr) {
      _smoothGr = _targetGr;
    } else {
      _smoothGr = _smoothGr * grDecay + _targetGr * (1.0 - grDecay);
    }

    final isQuiet =
        _smoothInDb <= -47.0 &&
        _targetInDb <= -47.0 &&
        _smoothGr <= 0.02 &&
        _targetGr <= 0.01;

    if (isQuiet) {
      _smoothGr = 0.0;
      _smoothInDb = -48.0;
      if (_ticker.isActive) {
        _ticker.stop();
        _lastElapsed = Duration.zero;
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final model = widget.model;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AuraSpace.xs),
      decoration: BoxDecoration(
        color: p.panel.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(
          color: p.hairline.withValues(alpha: 0.4),
          width: 1.0,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AuraRadius.sm),
            ),
            child: SizedBox(
              width: double.infinity,
              height: 130,
              child: CustomPaint(
                painter: _CompressorPainter(
              textScale: MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6),
                  palette: p,
                  active: model.compOn,
                  threshold: model.compThreshold,
                  ratio: model.compRatio,
                  knee: model.compKnee,
                  mix: model.compMix,
                  makeup: model.compOutputGain,
                  bandWeight: widget.bandWeight,
                  inDb: _smoothInDb,
                  grDb: _smoothGr,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompressorPainter extends CustomPainter {
  final double textScale; // UX-FX-03 随系统文字缩放
  final AuraPalette palette;
  final bool active;
  final double threshold;
  final double ratio;
  final double knee;
  final double mix;
  final double makeup;
  final double bandWeight;
  final double inDb;
  final double grDb;

  _CompressorPainter({
    this.textScale = 1,
    required this.palette,
    required this.active,
    required this.threshold,
    required this.ratio,
    required this.knee,
    required this.mix,
    required this.makeup,
    required this.bandWeight,
    required this.inDb,
    required this.grDb,
  });

  /// 传输曲线按引擎真实增益律绘制：过阈值后斜率
  /// = 1 + (1−1/ratio) × DREmult（频带权重带符号）。
  /// 权重为 0 时曲线退化为 1:1 直线——与引擎“不衰减”的行为一致，
  /// 不再画出并不存在的压缩。
  double _computeOutput(double x) {
    final slope = 1.0 + (1.0 - 1.0 / ratio) * bandWeight;
    final half = knee / 2.0;
    final y = knee <= 0.0
        ? (x <= threshold ? x : threshold + (x - threshold) * slope)
        : (x <= threshold - half
            ? x
            : (x >= threshold + half
                ? threshold + (x - threshold) * slope
                : x +
                    (x - (threshold - half)) *
                        (x - (threshold - half)) /
                        (2.0 * knee) *
                        (1.0 - 1.0 / ratio) *
                        bandWeight));
    final blended = y * mix + x * (1.0 - mix);
    return (blended + makeup).clamp(-48.0, 6.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    const meterWidth = 36.0;
    final plotWidth = w - meterWidth - 10.0;
    const leftPad = 26.0;
    const bottomPad = 18.0;
    const topPad = 8.0;
    const rightPad = 4.0;
    final pw = plotWidth - leftPad - rightPad;
    final ph = h - topPad - bottomPad;

    if (pw <= 0 || ph <= 0) return;

    double xToPx(double db) => leftPad + ((db + 48.0) / 48.0) * pw;
    double yToPx(double db) => (topPad + ph) - ((db + 48.0) / 48.0) * ph;

    // 1. Grid lines and scale labels
    final gridPaint = Paint()
      ..color = palette.hairline.withValues(alpha: 0.22)
      ..strokeWidth = 0.8;

    final dbTicks = [-36.0, -24.0, -12.0, 0.0];
    for (final db in dbTicks) {
      final y = yToPx(db);
      canvas.drawLine(Offset(leftPad, y), Offset(leftPad + pw, y), gridPaint);

      final x = xToPx(db);
      canvas.drawLine(Offset(x, topPad), Offset(x, topPad + ph), gridPaint);

      // Y-axis labels
      final tpY = TextPainter(
        text: TextSpan(
          text: '${db.toInt()}',
          style: monoOf(
            palette,
            size: 9 * textScale,
            color: palette.textDim.withValues(alpha: 0.6),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tpY.paint(canvas, Offset(leftPad - tpY.width - 4, y - tpY.height / 2));

      // X-axis labels
      final tpX = TextPainter(
        text: TextSpan(
          text: '${db.toInt()}',
          style: monoOf(
            palette,
            size: 9 * textScale,
            color: palette.textDim.withValues(alpha: 0.6),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tpX.paint(canvas, Offset(x - tpX.width / 2, topPad + ph + 3));
    }

    // 2. Linear 1:1 diagonal reference line
    final refPaint = Paint()
      ..color = palette.textDim.withValues(alpha: 0.22)
      ..strokeWidth = 1.0;
    canvas.drawLine(
      Offset(xToPx(-48.0), yToPx(-48.0)),
      Offset(xToPx(0.0), yToPx(0.0)),
      refPaint,
    );

    // 3. Shaded transfer area under curve
    final fillPath = Path();
    fillPath.moveTo(xToPx(-48.0), yToPx(-48.0));
    for (var i = 0; i <= 48; i++) {
      final xDb = -48.0 + i;
      final yDb = _computeOutput(xDb);
      fillPath.lineTo(xToPx(xDb), yToPx(yDb));
    }
    fillPath.lineTo(xToPx(0.0), yToPx(-48.0));
    fillPath.close();

    final fillShader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        active
            ? palette.accent.withValues(alpha: 0.22)
            : palette.textDim.withValues(alpha: 0.08),
        active ? palette.accent.withValues(alpha: 0.02) : Colors.transparent,
      ],
    ).createShader(Rect.fromLTWH(leftPad, topPad, pw, ph));

    final fillPaint = Paint()
      ..shader = fillShader
      ..style = PaintingStyle.fill;
    canvas.drawPath(fillPath, fillPaint);

    // 4. Active compression transfer curve
    final curvePath = Path();
    curvePath.moveTo(xToPx(-48.0), yToPx(_computeOutput(-48.0)));
    for (var i = 1; i <= 48; i++) {
      final xDb = -48.0 + i;
      final yDb = _computeOutput(xDb);
      curvePath.lineTo(xToPx(xDb), yToPx(yDb));
    }

    final curvePaint = Paint()
      ..color = active
          ? palette.accent
          : palette.textDim.withValues(alpha: 0.45)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(curvePath, curvePaint);

    // 5. Threshold vertical indicator
    final tx = xToPx(threshold);
    if (tx >= leftPad && tx <= leftPad + pw) {
      final threshPaint = Paint()
        ..color = (active ? palette.accent : palette.textDim).withValues(
          alpha: 0.35,
        )
        ..strokeWidth = 1.0;
      canvas.drawLine(Offset(tx, topPad), Offset(tx, topPad + ph), threshPaint);
    }

    // 6. Real-time audio ball
    if (active && inDb > -46.0) {
      final ballX = inDb.clamp(-48.0, 0.0);
      final ballY = _computeOutput(ballX);
      final bx = xToPx(ballX);
      final by = yToPx(ballY);

      // Glow halo
      final glowPaint = Paint()
        ..color = palette.accent.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
      canvas.drawCircle(Offset(bx, by), 6.5, glowPaint);

      // Core ball
      final corePaint = Paint()..color = palette.accent;
      canvas.drawCircle(Offset(bx, by), 3.5, corePaint);

      // White center highlight
      final centerPaint = Paint()..color = Colors.white;
      canvas.drawCircle(Offset(bx, by), 1.3, centerPaint);
    }

    // 7. Divider between plot and GR meter
    final divX = w - meterWidth - 4.0;
    final divPaint = Paint()
      ..color = palette.hairline.withValues(alpha: 0.35)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(divX, topPad), Offset(divX, topPad + ph), divPaint);

    // 8. GR (Gain Reduction) Meter on the right
    final meterX = w - meterWidth + 6.0;
    const trackW = 10.0;
    final trackY = topPad + 14.0;
    final trackH = ph - 24.0;

    // "GR" title
    final grTitleTp = TextPainter(
      text: TextSpan(
        text: 'GR',
        style: monoOf(
          palette,
          size: 9 * textScale,
          color: palette.textDim,
        ).copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    grTitleTp.paint(
      canvas,
      Offset(meterX + (trackW - grTitleTp.width) / 2, topPad - 2),
    );

    // Track background
    final trackRRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(meterX, trackY, trackW, trackH),
      const Radius.circular(2.0),
    );
    final trackPaint = Paint()
      ..color = palette.hairline.withValues(alpha: 0.25)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(trackRRect, trackPaint);

    // GR Fill (pushes down from 0dB at top to full scale at bottom)
    if (active && grDb > 0.05) {
      final grFrac = (grDb / _kCompGrFullScaleDb).clamp(0.0, 1.0);
      final fillH = grFrac * trackH;
      final fillRect = Rect.fromLTWH(meterX, trackY, trackW, fillH);
      final grShader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [palette.warning, palette.accent2],
      ).createShader(Rect.fromLTWH(meterX, trackY, trackW, trackH));
      final grBarPaint = Paint()
        ..shader = grShader
        ..style = PaintingStyle.fill;
      canvas.drawRRect(
        RRect.fromRectAndRadius(fillRect, const Radius.circular(2.0)),
        grBarPaint,
      );
    }

    // Tick marks on GR meter (0, -6, -12, -18)
    final grTicks = [0.0, 6.0, 12.0, 18.0];
    for (final tick in grTicks) {
      final ty = trackY + (tick / _kCompGrFullScaleDb) * trackH;
      final tickPaint = Paint()
        ..color = palette.hairline.withValues(alpha: 0.4)
        ..strokeWidth = 0.8;
      canvas.drawLine(
        Offset(meterX + trackW + 1, ty),
        Offset(meterX + trackW + 4, ty),
        tickPaint,
      );

      if (tick > 0) {
        final tickTp = TextPainter(
          text: TextSpan(
            text: '-${tick.toInt()}',
            style: monoOf(
              palette,
              size: 9 * textScale,
              color: palette.textDim.withValues(alpha: 0.6),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tickTp.paint(
          canvas,
          Offset(meterX + trackW + 5, ty - tickTp.height / 2),
        );
      }
    }

    // Numerical readout at the bottom of GR meter
    final readText = (active && grDb > 0.1)
        ? '-${grDb.toStringAsFixed(1)}'
        : '0.0';
    final readTp = TextPainter(
      text: TextSpan(
        text: readText,
        style: monoOf(
          palette,
          size: 9 * textScale,
          color: (active && grDb > 0.5) ? palette.warning : palette.textDim,
        ).copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    readTp.paint(
      canvas,
      Offset(meterX + (trackW - readTp.width) / 2, trackY + trackH + 3),
    );
  }

  @override
  bool shouldRepaint(covariant _CompressorPainter oldDelegate) {
    return oldDelegate.active != active ||
        oldDelegate.threshold != threshold ||
        oldDelegate.ratio != ratio ||
        oldDelegate.knee != knee ||
        oldDelegate.mix != mix ||
        oldDelegate.makeup != makeup ||
        oldDelegate.bandWeight != bandWeight ||
        oldDelegate.inDb != inDb ||
        oldDelegate.grDb != grDb ||
        oldDelegate.palette != palette ||
        oldDelegate.textScale != textScale;
  }
}
