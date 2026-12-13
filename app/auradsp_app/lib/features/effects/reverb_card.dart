// part of effects_page.dart —— P1 按卡拆分，纯搬运零改行。
// 共享 import 与 EffectsPage/ValueSlider 见父文件。
part of '../effects_page.dart';
class _SpatialReverbCard extends StatefulWidget {
  final AppModel model;
  const _SpatialReverbCard({required this.model});

  @override
  State<_SpatialReverbCard> createState() => _SpatialReverbCardState();
}

class _SpatialReverbCardState extends State<_SpatialReverbCard> {

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final m = widget.model;
    final p = paletteOf(context);
    final isEnabled = m.isSpatialReverbOn;

    // curated chip 顺序固定；标签复用 reverbPreset0..7（按听感重命名）。
    final labels = <String>[
      l.reverbPreset0, // 大音乐厅
      l.reverbPreset1, // 音乐厅
      l.reverbPreset2, // 中音乐厅
      l.reverbPreset3, // 小音乐厅
      l.reverbPreset4, // 录音棚
      l.reverbPreset5, // 房间
      l.reverbPreset6, // 大礼堂
      l.reverbPreset7, // 板式混响
    ];
    final legacyId = m.reverbPreset > 0 &&
            !kReverbCuratedPresets.contains(m.reverbPreset)
        ? m.reverbPreset
        : null;
    // 引擎徽标：优先引擎回读（reverb.engine），无回读时按本地路径兜底。
    final engine = m.reverbPreset == -1
        ? -1
        : (m.reverbEngine >= 0
            ? m.reverbEngine
            : (m.reverbStereoPath ? 0 : 1));

    return SectionCard(
      index: kEffectCardIndex['reverb'],
      title: l.spatialReverbTitle,
      // 与空间音效卡同口径：窄屏下开关与标题同行，避免整行下移留白。
      keepCompactTrailingInline: true,
      collapsed: m.systemFxCardBlocked('reverb') || !isEnabled,
      latencyMs: m.componentLatency('reverb').ms,
      latencyEnabled: m.isSectionEnabled('reverb'),
              latencyMeasured: m.componentLatency('reverb').measured,
              latencyEstimated: m.componentLatency('reverb').estimated,
      latencyMode: m.componentLatency('reverb').mode,
              latencyProbing: m.isProbingLatency('reverb'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('reverb')
          ? () => m.refreshComponentLatency('reverb')
          : null,
      latencyTick: m.getComponentLatencyTick('reverb'),
      trailing: Opacity(
        opacity: m.systemFxCardBlocked('reverb') ? 0.35 : 1.0,
        child: AuraSwitch(
          // 录制 id 与注册表 reverb.enable 同名：同一个引擎开关，手写绑定而已。
          key: const ValueKey('param.reverb.enable'),
          traceSection: 'reverb',
          value: m.systemFxCardBlocked('reverb') ? false : isEnabled,
          onChanged: m.systemFxCardBlocked('reverb')
              ? null
              : (v) => m.setSpatialReverbEnabled(v),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. 置顶 3D 声学室沉浸视效（动态联动 roomSize 与 stereoWidth）
          RepaintBoundary(
            child: _Freeverb3DStage(
              decay: m.fvDecay,
              damp: m.fvDamp,
              roomSize: m.fvRoomSize,
              stereoWidth: m.fvWidth,
              active: isEnabled,
            ),
          ),
          const SizedBox(height: AuraSpace.md),

          // 2. 预设空间选择（curated 8 档 + 旧会话 legacy 档 + 自定义）
          Wrap(
            spacing: AuraSpace.sm,
            runSpacing: AuraSpace.sm,
            children: [
              for (var i = 0; i < kReverbCuratedPresets.length; i++)
                AuraChip(
                  labels[i],
                  // 选项类 id 不带 param. 前缀、按固定 curated 顺序编序号，
                  // 与 ParamChoiceChips 的 `<引擎 id>#<序号>` 同口径。
                  key: ValueKey('reverb.preset#$i'),
                  traceSection: 'reverb',
                  selected: isEnabled &&
                      m.reverbPreset == kReverbCuratedPresets[i],
                  onTap: () => m.selectReverbPreset(kReverbCuratedPresets[i]),
                ),
              if (legacyId != null)
                AuraChip(
                  l.reverbLegacyPreset(legacyId),
                  key: const ValueKey('reverb.preset#legacy'),
                  traceSection: 'reverb',
                  selected: isEnabled,
                  onTap: () => m.selectReverbPreset(legacyId),
                ),
              AuraChip(
                l.reverbCustom,
                key: const ValueKey('reverb.preset#custom'),
                traceSection: 'reverb',
                icon: Icons.tune_rounded,
                selected: isEnabled && m.reverbPreset == -2,
                onTap: () {
                  if (m.reverbPreset != -2) {
                    m.selectReverbPreset(-2);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: AuraSpace.sm),

          // 3. 当前实际引擎（诚实显示：立体声 vendor / 多声道 FDN）
          Row(
            children: [
              Text(l.reverbEngineLabel,
                  style: labelOf(p, color: p.textDim)),
              const SizedBox(width: 4),
              InfoBadge(message: l.reverbEngineInfo),
              const Spacer(),
              _StageBadge(
                label: engine == 1
                    ? l.reverbEngineMc
                    : (engine == 0
                        ? l.reverbEngineStereo
                        : l.reverbEngineOff),
                color: engine == 1 ? p.accent2 : p.success,
                icon: engine == 1
                    ? Icons.speaker_group_rounded
                    : Icons.surround_sound_rounded,
              ),
            ],
          ),
          const SizedBox(height: AuraSpace.md),

          // 4. 核心滑块：混响干湿比 (Wet/Dry Mix)
          ValueSlider(
            controlId: 'param.reverb.wet',
            controlSection: 'reverb',
            label: l.reverbMix,
            infoMessage: l.reverbHintMix,
            value: m.fvWet,
            defaultValue: ParamDefaults.fvWet,
            onResetToDefault: () => m.setReverbCustomParam('wet', ParamDefaults.fvWet),
            min: 0,
            max: 1,
            unit: '%',
            enabled: isEnabled,
            format: (v) => (v * 100).toStringAsFixed(0),
            onChanged: (v) => m.setReverbCustomParam('wet', v),
            onChangedEnd: (v) => m.setReverbCustomParam('wet', v),
          ),

          // 5. LFE 入混响（仅 MC 路径且拓扑带 LFE 时显示）
          if (m.reverbMcPath && m.effectiveChannelCount >= 6) ...[
            const SizedBox(height: AuraSpace.sm),
            Row(
              children: [
                Text(l.reverbLfe, style: labelOf(p, color: p.text)),
                const SizedBox(width: 4),
                InfoBadge(message: l.reverbLfeInfo),
                const Spacer(),
                ParamSwitch(
                  param: ParamRegistry.reverbLfe,
                  model: m,
                ),
              ],
            ),
          ],
          const SizedBox(height: AuraSpace.md),

          // 6. 高级声学物理精调（标准折叠面板）
          _SpatialReverbAdvanced(model: m),
        ],
      ),
    );
  }
}

class _SpatialReverbAdvanced extends StatelessWidget {
  final AppModel model;
  const _SpatialReverbAdvanced({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final m = model;
    final isEnabled = m.isSpatialReverbOn;
    final agcStr = 'AGC: ${m.reverbAutoGain ? "ON" : "OFF"}';
    final trimStr =
        '${(m.reverbOutputGain >= 0 ? "+" : "")}${m.reverbOutputGain.toStringAsFixed(1)} dB';
    final roomStr =
        '${(m.fvRoomSize).toStringAsFixed(1)}x · ${(m.fvDecay * 100).toStringAsFixed(0)}%';
    // R-H06：两条路径共用 ParamSpec 语义域 [0.2, 2.0]——立体声路径自
    // ENG-2（P-071）起 width>1 已真加宽，滑块不再钳 1.0。
    const maxWidth = 2.0;

    return AdvancedSection(
      summary: '$roomStr · $agcStr · $trimStr',
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // WP2：预延迟在立体声与多声道自定义混响均支持。
          ValueSlider(
            controlId: 'param.reverb.predelay',
            controlSection: 'reverb',
            label: l.reverbPredelay,
            infoMessage: l.reverbPredelayInfo,
            value: m.reverbPredelay,
            defaultValue: ParamDefaults.reverbPredelay,
            onResetToDefault: () =>
                m.setReverbPredelay(ParamDefaults.reverbPredelay),
            min: 0,
            max: 100,
            unit: 'ms',
            enabled: isEnabled,
            format: (v) => v.toStringAsFixed(0),
            onChanged: m.setReverbPredelay,
            onChangedEnd: m.setReverbPredelay,
          ),
          ValueSlider(
            controlId: 'param.reverb.roomSize',
            controlSection: 'reverb',
            label: l.reverbRoomSize,
            infoMessage: l.reverbHintSize,
            value: m.fvRoomSize,
            defaultValue: ParamDefaults.fvRoomSize,
            onResetToDefault: () =>
                m.setReverbCustomParam('roomSize', ParamDefaults.fvRoomSize),
            min: 0.5,
            max: 2.5,
            unit: 'x',
            enabled: isEnabled,
            format: (v) => v.toStringAsFixed(1),
            onChanged: (v) => m.setReverbCustomParam('roomSize', v),
            onChangedEnd: (v) => m.setReverbCustomParam('roomSize', v),
          ),
          ValueSlider(
            controlId: 'param.reverb.decay',
            controlSection: 'reverb',
            label: l.fvDecayLabel,
            infoMessage: l.reverbHintDecay,
            value: m.fvDecay,
            defaultValue: ParamDefaults.fvDecay,
            onResetToDefault: () =>
                m.setReverbCustomParam('decay', ParamDefaults.fvDecay),
            min: 0,
            max: 1,
            unit: '%',
            enabled: isEnabled,
            format: (v) => (v * 100).toStringAsFixed(0),
            onChanged: (v) => m.setReverbCustomParam('decay', v),
            onChangedEnd: (v) => m.setReverbCustomParam('decay', v),
          ),
          ValueSlider(
            // 外层 key 供 reverb_width_ui_test 取 ValueSlider 本体；
            // 录制 id 落在内层 Slider 上（ValueSlider 自行挂 key）。
            key: const ValueKey('reverbWidthSlider'),
            controlId: 'param.reverb.width',
            controlSection: 'reverb',
            label: l.reverbStereoWidth,
            infoMessage:
                m.reverbMcPath ? l.reverbHintWidthMc : l.reverbHintWidth,
            value: m.fvWidth.clamp(0.2, maxWidth),
            defaultValue: ParamDefaults.fvWidth,
            onResetToDefault: () =>
                m.setReverbCustomParam('width', ParamDefaults.fvWidth),
            min: 0.2,
            max: maxWidth,
            unit: 'x',
            enabled: isEnabled,
            format: (v) => v.toStringAsFixed(1),
            onChanged: (v) => m.setReverbCustomParam('width', v),
            onChangedEnd: (v) => m.setReverbCustomParam('width', v),
          ),
          ValueSlider(
            controlId: 'param.reverb.damp',
            controlSection: 'reverb',
            label: l.fvDampLabel,
            infoMessage: l.reverbHintDamp,
            value: m.fvDamp,
            defaultValue: ParamDefaults.fvDamp,
            onResetToDefault: () =>
                m.setReverbCustomParam('damp', ParamDefaults.fvDamp),
            min: 0,
            max: 1,
            unit: '%',
            enabled: isEnabled,
            format: (v) => (v * 100).toStringAsFixed(0),
            onChanged: (v) => m.setReverbCustomParam('damp', v),
            onChangedEnd: (v) => m.setReverbCustomParam('damp', v),
          ),
          ValueSlider(
            controlId: 'param.reverb.dry',
            controlSection: 'reverb',
            label: l.fvDryLabel,
            infoMessage: l.reverbHintDry,
            value: m.fvDry,
            defaultValue: ParamDefaults.fvDry,
            onResetToDefault: () =>
                m.setReverbCustomParam('dry', ParamDefaults.fvDry),
            min: 0,
            max: 1,
            unit: '%',
            enabled: isEnabled,
            format: (v) => (v * 100).toStringAsFixed(0),
            onChanged: (v) => m.setReverbCustomParam('dry', v),
            onChangedEnd: (v) => m.setReverbCustomParam('dry', v),
          ),
          const SizedBox(height: AuraSpace.md),
          OutputGainFrame(
            child: Column(
              children: [
                _AutoGainRow(
                  traceId: 'param.reverb.autogain',
                  traceSection: 'reverb',
                  label: l.autoGainCompensation,
                  tooltip: l.autoGainCompensationTooltip,
                  value: m.reverbAutoGain,
                  enabled: isEnabled,
                  onChanged: m.setReverbAutoGain,
                ),
                const SizedBox(height: AuraSpace.xs),
                ValueSlider(
                  controlId: 'param.reverb.outgain',
                  controlSection: 'reverb',
                  label: l.outputGainGate,
                  infoMessage: l.outputGainGateTooltip,
                  value: m.reverbOutputGain,
                  defaultValue: ParamDefaults.reverbOutputGain,
                  onResetToDefault: () =>
                      m.setReverbOutputGain(ParamDefaults.reverbOutputGain),
                  min: -12.0,
                  max: 6.0,
                  unit: 'dB',
                  enabled: isEnabled,
                  format: (v) => (v >= 0 ? '+' : '') + v.toStringAsFixed(1),
                  onChanged: m.setReverbOutputGain,
                  onChangedEnd: m.setReverbOutputGain,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
