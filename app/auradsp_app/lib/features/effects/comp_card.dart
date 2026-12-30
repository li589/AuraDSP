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
  int _selectedBand = 0;

  AppModel get model => widget.model;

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

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    final supportsMultiband = !PlatformProfile.uiIsAndroid;
    final mb = model.compMultiband && supportsMultiband;
    final sysFx = model.systemFxAttached;
    final band = _selectedBand.clamp(0, 6);

    return SectionCard(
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
          // RV22-APP-42：320 宽 en 下模式行（标签+Classic/Crossover）
          // 固有宽溢出 2px——窄宽改上下两行，选择器仍贴右缘。
          LayoutBuilder(
            builder: (context, constraints) {
              final labelRow = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(l.compMode,
                        style: labelOf(p, color: p.text),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: AuraSpace.xxs),
                  InfoBadge(
                    key: const ValueKey('compModeInfo'),
                    message: supportsMultiband
                        ? l.compModeHint
                        : '${l.compModeHint}\n${l.compMultibandUnsupported}',
                  ),
                ],
              );
              // L-38 残余（2026-12-28）：多段总开关是 Material 分段按钮，不在
              // 自报的基础控件之列，此前既不登记也不上报——comp 的 22 个参数
              // 只有它不进单通道对账。口径与 AuraSegmented 相同：每段一枚 id
              // （`<控件 key>#<序号>`）、构建期登记、点到时带引擎参数 id 自报。
              // 整条控件的 key 保留（测试按它取几何）。
              final mbSpec = ParamRegistry.compMbEnable;
              for (var k = 0; k < 2; k++) {
                registerBaseControl('compModeSelector#$k', widget: 'segment');
              }
              // 各段用自己标签的内层 context 取几何：整条控件的中心落在两段
              // 交界，录到整条就分不出点了哪一段，回放会点错段。
              final segCtxs = <BuildContext?>[null, null];
              Widget segLabel(int k, String text) => Builder(
                    key: ValueKey('compModeSelector#$k'),
                    builder: (ctx) {
                      segCtxs[k] = ctx;
                      return Text(text);
                    },
                  );
              final selector =
                  // APP-13（2026-12-21）：新控件套 AuraTouchTarget——触屏命中盒抬到
                  // 44（指针环境仍 24），不再绕过 R7 触控目标规范。
                  AuraTouchTarget(
                child: SegmentedButton<bool>(
                key: const ValueKey('compModeSelector'),
                style: ButtonStyle(
                  visualDensity: context.usesTouchInput && !context.isMobile
                      ? VisualDensity.standard
                      : VisualDensity.compact,
                  tapTargetSize: context.usesTouchInput && !context.isMobile
                      ? MaterialTapTargetSize.padded
                      : MaterialTapTargetSize.shrinkWrap,
                  padding: WidgetStateProperty.all(
                    const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  minimumSize: WidgetStateProperty.all(Size(
                      0, context.usesTouchInput ? context.touchTargetMin : 24)),
                  textStyle: WidgetStateProperty.all(
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                segments: [
                  ButtonSegment(
                    value: false,
                    label: segLabel(0, l.compModeClassic),
                  ),
                  ButtonSegment(
                    value: true,
                    label: segLabel(1, l.compModeCrossover),
                  ),
                ],
                selected: {model.compMultiband && supportsMultiband},
                // 已选中的那一段点下去没有回调（空选不允许），也就不上报：
                // 模型值不变，与 ParamChoiceChips 已选项不带 param 同理。
                onSelectionChanged: supportsMultiband && !sysFx
                    ? (values) {
                        final v = values.first;
                        final k = v ? 1 : 0;
                        final segCtx = segCtxs[k];
                        if (segCtx != null) {
                          baseControlHit(
                            'compModeSelector#$k',
                            context: segCtx,
                            widget: 'segment',
                            section: mbSpec.section,
                            param: mbSpec.id,
                            label: v ? l.compModeCrossover : l.compModeClassic,
                            value: v,
                          );
                        }
                        model.setCompMultiband(v);
                      }
                    : null,
                showSelectedIcon: false,
                ),
              );
              if (constraints.maxWidth < 340) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    labelRow,
                    const SizedBox(height: AuraSpace.xs),
                    Align(
                      alignment: Alignment.centerRight,
                      child: selector,
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  // 左组占满剩余宽度，右侧选项才能真正贴卡片右缘。
                  Expanded(child: labelRow),
                  selector,
                ],
              );
            },
          ),
          if (sysFx) ...[
            const SizedBox(height: AuraSpace.xs),
            Text(
              l.compSystemFxPartialHint,
              key: const ValueKey('compSystemFxPartialHint'),
              style: captionOf(p, color: p.textDim),
            ),
          ],
          const SizedBox(height: AuraSpace.xs),
          // M-22（2026-12-21）：Android 平台门控下若模型仍处于分频（会话/
          // 预设带入），禁用选择器会把人锁在不可编辑状态；给一条显式退出
          // 路径。是否按 audioMode 放开分频仍属产品裁定，不在此改变门控。
          if (!supportsMultiband && model.compMultiband) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('compMultibandReset'),
                onPressed: () => model.setCompMultiband(false),
                child: Text(l.compModeClassic),
              ),
            ),
          ],
          _CompressorTransferScope(
            model: model,
            bandWeight: kCompUniformBandWeight,
            bandIndex: mb ? band : null,
          ),
          // RV18-APP-18：分频曲线按选中段绘制，高级区折叠时段号不可见
          // 会静默换口径（mute/禁用段亦然）——曲线下常驻标注段号与状态。
          if (mb)
            Padding(
              padding: const EdgeInsets.only(bottom: AuraSpace.xs),
              child: Text(
                [
                  l.compBandLabel(band + 1),
                  if (!model.compBandEnables[band]) l.compBandDisabled,
                  if (model.compBandMutes[band]) l.compBandMute,
                  if (model.compBandSolos[band]) l.compBandSolo,
                ].join(' · '),
                key: const ValueKey('compCurveBandLabel'),
                style: captionOf(p, color: p.textDim),
              ),
            ),
          const SizedBox(height: AuraSpace.xs),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.compMix,
            model: model,
            customLabel: l.compMix,
            infoMessage: l.compHintMix,
            enabled: !sysFx,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.compScHpf,
            model: model,
            customLabel: l.compScHpf,
            infoMessage: l.compHintScHpf,
            customMin: 0,
            enabled: !sysFx,
            // L-24（2026-12-21）：数值显示统一为 “0 Hz”——param_schema 的
            // 默认 formatter 不再拼硬编码英文 “Off”（卡片本就覆盖了它）。
            customFormat: (v) => '${v.round()} Hz',
          ),
          const SizedBox(height: AuraSpace.sm),
          AdvancedSection(
            traceId: 'comp.advanced',
            title: l.compAdvanced,
            key: const ValueKey('effect.comp.advanced'),
            summary: mb
                ? l.compMultibandSummary(_activeBandCount)
                : '${model.compThreshold.toStringAsFixed(0)} dB · ${model.compRatio.toStringAsFixed(1)}:1 · ${(model.compAttack * 1000).toStringAsFixed(0)}/${(model.compRelease * 1000).toStringAsFixed(0)} ms',
            builder: (ctx) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (mb)
                  // RV22-APP-33：sysFx 时分频组整体禁用（逐段值不下发
                  // 系统侧），与提示文案「其余控件已禁用」一致；经典组
                  // 是真正同步的那组，保持可编辑。
                  Opacity(
                    opacity: sysFx ? 0.42 : 1.0,
                    child: _buildBandTabs(l, p, enabled: !sysFx),
                  )
                else
                  _buildClassicGroup(l, p),
                if (mb) ...[
                  const SizedBox(height: AuraSpace.xs),
                  Opacity(
                    opacity: sysFx ? 0.42 : 1.0,
                    child: _buildBandGroup(band, l, p, enabled: !sysFx),
                  ),
                ],
                const SizedBox(height: AuraSpace.md),
                _buildGranularity(l, p),
                const SizedBox(height: AuraSpace.md),
                _buildTfResolution(l, p),
                const SizedBox(height: AuraSpace.md),
                _buildRoutingCard(l, p),
              ],
            ),
          ),
          const SizedBox(height: AuraSpace.sm),
          // RV18-APP-19：输出增益与自动补偿合并入 OutputGainFrame 置
          // 卡末（AGENT.md §3.1 输出门铁律，与 spatial M-23 同口径）。
          OutputGainFrame(
            key: const ValueKey('compOutputGainFrame'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ParamAutoGainRow(
                  param: ParamRegistry.compAutoGain,
                  model: model,
                  label: l.autoGainCompensation,
                  tooltip: l.autoGainCompensationTooltip,
                  enabled: !sysFx,
                ),
                const SizedBox(height: AuraSpace.xs),
                ParamOutputGainSlider(
                  param: ParamRegistry.compOutputGain,
                  model: model,
                  label: l.outputGainGate,
                  infoMessage: l.outputGainGateTooltip,
                  enabled: !sysFx,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClassicGroup(AppLocalizations l, AuraPalette p) {
    return Container(
      key: const ValueKey('compGlobalGroup'),
      padding: const EdgeInsets.all(AuraSpace.sm),
      decoration: BoxDecoration(
        color: p.panel.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ParamSlider(
            param: ParamRegistry.compThreshold,
            model: model,
            customLabel: l.compThreshold,
            infoMessage: l.compHintThreshold,
            onChangedEnd: (v) => model.setCompThreshold(v, forceFlush: true),
          ),
          ParamSlider(
            param: ParamRegistry.compRatio,
            model: model,
            customLabel: l.compRatio,
            infoMessage: l.compHintRatio,
          ),
          ParamSlider(
            param: ParamRegistry.compKnee,
            model: model,
            customLabel: l.compKnee,
            infoMessage: l.compHintKnee,
          ),
          ParamSlider(
            param: ParamRegistry.compAttack,
            model: model,
            customLabel: l.compAttack,
            infoMessage: l.compHintAttack,
            customMin: 0.001,
            customUnit: 'ms',
            editScale: 1000,
            editUnit: 'ms',
            customFormat: (v) => (v * 1000).toStringAsFixed(0),
          ),
          ParamSlider(
            param: ParamRegistry.compRelease,
            model: model,
            customLabel: l.compRelease,
            infoMessage: l.compHintRelease,
            customMin: 0.02,
            customUnit: 'ms',
            editScale: 1000,
            editUnit: 'ms',
            customFormat: (v) => (v * 1000).toStringAsFixed(0),
          ),
        ],
      ),
    );
  }

  Widget _buildBandTabs(AppLocalizations l, AuraPalette p,
      {required bool enabled}) {
    // RV22-APP-42：Wrap 必须拿到有界宽度才会换行——Row 里非 flex 的
    // Wrap 按单行固有宽布局，窄屏（320/360 触屏 + en/ja 标签）会溢出。
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, right: AuraSpace.sm),
          child: Text(l.compBandSection, style: labelOf(p, color: p.text)),
        ),
        Expanded(
          child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          runSpacing: 4,
          children: [
            for (var b = 0; b < 7; b++)
              // APP-13（2026-12-21）：补选中语义 + 触屏命中盒 44。
              Semantics(
                button: true,
                selected: _selectedBand == b,
                child: AuraTouchTarget(
                  child: ChoiceChip(
                    key: ValueKey('compBandTab${b + 1}'),
                    label: Text('${b + 1}'),
                    selected: _selectedBand == b,
                    visualDensity: context.usesTouchInput
                        ? VisualDensity.standard
                        : VisualDensity.compact,
                    materialTapTargetSize: context.usesTouchInput
                        ? MaterialTapTargetSize.padded
                        : MaterialTapTargetSize.shrinkWrap,
                    labelPadding: EdgeInsets.zero,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    onSelected: enabled
                        ? (_) => setState(() => _selectedBand = b)
                        : null,
                  ),
                ),
              ),
          ],
          ),
        ),
      ],
    );
  }

  Widget _buildBandGroup(int b, AppLocalizations l, AuraPalette p,
      {required bool enabled}) {
    final base = b * 8;
    List<ParamSpec<double>> specs = [
      for (var i = 0; i < 5; i++)
        ParamRegistry.compBandSpecs[base + i] as ParamSpec<double>,
    ];
    final labels = [
      l.compThreshold,
      l.compRatio,
      l.compKnee,
      l.compAttack,
      l.compRelease,
    ];
    final hints = [
      l.compHintThreshold,
      l.compHintBandRatio,
      l.compHintKnee,
      l.compHintAttack,
      l.compHintRelease,
    ];
    return Container(
      key: const ValueKey('compBandGroup'),
      padding: const EdgeInsets.all(AuraSpace.sm),
      decoration: BoxDecoration(
        color: p.panel.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline.withValues(alpha: 0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(l.compBandEnable, style: labelOf(p))),
              AuraChoiceChip(
                key: ValueKey('comp.band${b + 1}.solo'),
                label: l.compBandSolo,
                selected: model.compBandSolos[b],
                traceSection: 'comp',
                traceParam: ParamRegistry.compBandSpecs[base + 6].id,
                onTap: enabled
                    ? () => model.setCompBandSolo(b, !model.compBandSolos[b])
                    : null,
              ),
              const SizedBox(width: AuraSpace.xs),
              AuraChoiceChip(
                key: ValueKey('comp.band${b + 1}.mute'),
                label: l.compBandMute,
                selected: model.compBandMutes[b],
                traceSection: 'comp',
                traceParam: ParamRegistry.compBandSpecs[base + 7].id,
                onTap: enabled
                    ? () => model.setCompBandMute(b, !model.compBandMutes[b])
                    : null,
              ),
              const SizedBox(width: AuraSpace.xs),
              ParamSwitch(
                param: ParamRegistry.compBandSpecs[base + 5]
                    as ParamSpec<bool>,
                model: model,
                enabled: enabled,
              ),
            ],
          ),
          const SizedBox(height: AuraSpace.xs),
          for (var i = 0; i < 5; i++)
            ParamSlider(
              param: specs[i],
              model: model,
              enabled: enabled,
              customLabel: labels[i],
              infoMessage: hints[i],
              customMin: i == 3 ? 0.001 : (i == 4 ? 0.02 : null),
              customUnit: (i == 3 || i == 4) ? 'ms' : null,
              editScale: (i == 3 || i == 4) ? 1000 : 1.0,
              editUnit: (i == 3 || i == 4) ? 'ms' : null,
              customFormat: (i == 3 || i == 4)
                  ? (v) => (v * 1000).toStringAsFixed(0)
                  : null,
            ),
          ParamSlider(
            param: ParamRegistry.compFreqs[b],
            model: model,
            enabled: enabled,
            customLabel: l.compBandFrequency,
            infoMessage: l.compHintBandFrequency,
            // 底层存储 Hz、输入框显示 kHz：显示 = 值×0.001，输入回算 ÷0.001。
            editScale: 0.001,
            editUnit: 'kHz',
          ),
        ],
      ),
    );
  }

  Widget _buildRoutingCard(AppLocalizations l, AuraPalette p) {
    return Container(
      key: const ValueKey('compChannelRoutingCard'),
      padding: const EdgeInsets.all(AuraSpace.sm),
      decoration: BoxDecoration(
        color: p.panel.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // 标题占满左侧剩余宽度，右侧逐声道/逐对分段贴卡片右缘。
              Expanded(
                child: Text(
                  l.compChannelRoutingCard,
                  style: labelOf(p, color: p.accent),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // APP-13：同上，触屏命中盒 44。
              AuraTouchTarget(
                child: SegmentedButton<int>(
                key: const ValueKey('compChannelModeSelector'),
                style: ButtonStyle(
                  visualDensity: context.usesTouchInput && !context.isMobile
                      ? VisualDensity.standard
                      : VisualDensity.compact,
                  tapTargetSize: context.usesTouchInput && !context.isMobile
                      ? MaterialTapTargetSize.padded
                      : MaterialTapTargetSize.shrinkWrap,
                  padding: WidgetStateProperty.all(
                    const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  minimumSize: WidgetStateProperty.all(Size(
                      0, context.usesTouchInput ? context.touchTargetMin : 24)),
                  textStyle: WidgetStateProperty.all(
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                segments: [
                  ButtonSegment(
                    value: 0,
                    label: Text(l.compChannelModeChannel),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text(l.compChannelModePair),
                  ),
                ],
                selected: {model.compMode},
                onSelectionChanged: model.systemFxAttached
                    ? null
                    : (values) => model.setCompMode(values.first),
                showSelectedIcon: false,
                ),
              ),
            ],
          ),
          const SizedBox(height: AuraSpace.xs),
          IgnorePointer(
            ignoring: model.systemFxAttached,
            child: Opacity(
              opacity: model.systemFxAttached ? 0.42 : 1.0,
              child: ChannelRoutingSelector(
                model: model,
                paramKey: 'comp.channels',
              ),
            ),
          ),
          if (model.compMode == 1) ...[
            const SizedBox(height: AuraSpace.xs),
            Row(
              children: [
                Icon(Icons.speed_rounded, size: 12, color: p.accent2),
                const SizedBox(width: 4),
                Text(l.compModePairBadge, style: captionOf(p, color: p.accent2)),
                const SizedBox(width: 6),
                InfoBadge(message: l.compModePairHint),
              ],
            ),
            Builder(
              builder: (context) {
                final v = model.getParamById('comp.channels');
                final mask = (v is num) ? v.toInt() : 0xFF;
                var hasSemi = false;
                for (var i = 0; i < 8; i += 2) {
                  if (((mask >> i) & 1) != ((mask >> (i + 1)) & 1)) {
                    hasSemi = true;
                    break;
                  }
                }
                if (!hasSemi) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 12,
                        color: p.warning,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          l.compModeSemiSelectedWarning,
                          style: captionOf(p, color: p.warning),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGranularity(AppLocalizations l, AuraPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
            defaultValue: ParamRegistry.compGranularity.defaultValue.toDouble(),
            min: 0,
            max: 4,
            divisions: 4,
            unit: '',
            enabled: model.compOn && !model.systemFxAttached,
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
      ],
    );
  }

  Widget _buildTfResolution(AppLocalizations l, AuraPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
            value: compTfresEngineToUi(model.compTfresolution).toDouble(),
            defaultValue: compTfresEngineToUi(
              ParamRegistry.compTfresolution.defaultValue,
            ).toDouble(),
            min: 0,
            max: 3,
            divisions: 3,
            unit: '',
            enabled: model.compOn && !model.systemFxAttached,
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
      ],
    );
  }

}

class _OptionChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _OptionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // APP-13（2026-12-21）：补选中语义 + 触屏命中盒 44（InkWell 在外侧）。
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: AuraTouchTarget(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: selected
                  ? p.accent.withValues(alpha: 0.22)
                  : p.panel.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: selected
                    ? p.accent.withValues(alpha: 0.65)
                    : p.hairline.withValues(alpha: 0.45),
              ),
            ),
            child: Text(
              label,
              style: captionOf(p, color: selected ? p.accent : p.textDim),
            ),
          ),
        ),
      ),
    );
  }
}

/// 动态压限特性传输曲线与实时 Gain Reduction 衰减表（物理 Ticker 驱动，告别停滞）
class _CompressorTransferScope extends StatefulWidget {
  final AppModel model;

  /// 传输曲线使用的统一频带权重（RV27-F-04：固定 -1.0，不再取 compGains 平均）。
  final double bandWeight;
  final int? bandIndex;

  const _CompressorTransferScope({
    required this.model,
    required this.bandWeight,
    this.bandIndex,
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
  bool _pageActive = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled;
    if (active == _pageActive) return;
    _pageActive = active;
    if (!active) {
      if (_ticker.isActive) {
        _ticker.stop();
        _lastElapsed = Duration.zero;
      }
    } else {
      _updateTarget();
    }
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.model.levelL.addListener(_updateTarget);
    widget.model.levelR.addListener(_updateTarget);
    widget.model.stageLevelsL.addListener(_updateTarget);
    widget.model.stageLevelsR.addListener(_updateTarget);
    widget.model.grComp.addListener(_updateTarget);
    widget.model.grCompBands.addListener(_updateTarget);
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
    } else if (widget.model.compOn && _pageActive) {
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
    widget.model.grCompBands.removeListener(_updateTarget);
    widget.model.removeListener(_onModelChanged);
    super.dispose();
  }

  void _onModelChanged() {
    _updateTarget();
    if (mounted &&
        _pageActive &&
        widget.model.compOn &&
        PlatformAdapters.instance.window.isVisible) {
      setState(() {});
    }
  }

  /// 切段/切模式/重新启用时必须丢弃上一段的 GR 平滑值，
  /// 否则新段没有过阈值也会显示旧段的衰减尾巴。
  void _resetMeter() {
    _smoothGr = 0.0;
    _targetGr = 0.0;
    _smoothInDb = -48.0;
    _targetInDb = -48.0;
    if (_ticker.isActive) {
      _ticker.stop();
    }
    _lastElapsed = Duration.zero;
  }

  @override
  void didUpdateWidget(covariant _CompressorTransferScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bandIndex != widget.bandIndex) {
      _resetMeter();
      _updateTarget();
    }
  }

  bool get _mb => widget.bandIndex != null;
  int get _band => (widget.bandIndex ?? 0).clamp(0, 6);
  double get _threshold =>
      _mb ? widget.model.compBandThresholds[_band] : widget.model.compThreshold;
  double get _ratio =>
      _mb ? widget.model.compBandRatios[_band] : widget.model.compRatio;
  double get _knee =>
      _mb ? widget.model.compBandKnees[_band] : widget.model.compKnee;
  double get _release => _mb
      ? widget.model.compBandReleases[_band]
      : widget.model.compRelease;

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
    if (!_pageActive) return;
    final model = widget.model;
    if (!model.compOn) {
      _resetMeter();
      return;
    }
    if (!PlatformAdapters.instance.window.isVisible) {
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
    final rawGr = _mb
        ? (model.grCompBands.value.length > _band
            ? model.grCompBands.value[_band]
            : 0.0)
        : model.grComp.value;
    final engineGr = (rawGr.isFinite && rawGr > 0 ? rawGr : 0.0)
        .clamp(0.0, _kCompGrFullScaleDb);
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
    if (!_pageActive ||
        !widget.model.compOn ||
        !PlatformAdapters.instance.window.isVisible) {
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
    final tc = _release.clamp(0.02, 0.5);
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
                  threshold: _threshold,
                  ratio: _ratio,
                  knee: _knee,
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

  /// 传输曲线按引擎真实增益律绘制（见 compTransferDb）：过阈值后斜率
  /// = 1 + (1−1/ratio) × DREmult（频带权重带符号），mix 在线性幅度域混合。
  /// 权重为 0 时曲线退化为 1:1 直线——与引擎“不衰减”的行为一致，
  /// 不再画出并不存在的压缩。
  double _computeOutput(double x) => compTransferDb(
        x,
        threshold: threshold,
        ratio: ratio,
        knee: knee,
        bandWeight: bandWeight,
        mix: mix,
        makeup: makeup,
      ).clamp(-48.0, 6.0);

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

    // APP2-53（2026-12-20）：曲线 / 填充 / 小球限制在绘图区内。y 标度是
    // −48..0 dBFS，makeup 较大时输出超出 0 dBFS——此前会画出绘图区上沿、
    // 压到卡片内边距。网格与刻度在 clip 之外画，GR 表（右侧）不受影响。
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(leftPad, topPad, pw, ph));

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
    canvas.restore();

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
    final saturated = active && grDb >= _kCompGrFullScaleDb - 0.05;
    final readText = (active && grDb > 0.1)
        ? (saturated
            ? '-≥${grDb.toStringAsFixed(1)}'
            : '-${grDb.toStringAsFixed(1)}')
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
