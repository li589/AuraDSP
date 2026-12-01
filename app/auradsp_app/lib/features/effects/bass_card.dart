// part of effects_page.dart —— P1 按卡拆分，纯搬运零改行。
// 共享 import 与 EffectsPage/ValueSlider 见父文件。
part of '../effects_page.dart';
/* ---- 02 Bass (低音增强重构) ---- */

class _BassCard extends StatelessWidget {
  final AppModel model;
  const _BassCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    return SectionCard(
      index: kEffectCardIndex['bass'],
      title: l.bassBoost,
      collapsed: !model.bassOn,
      latencyMs: model.componentLatency('bass').ms,
      latencyEnabled: model.isSectionEnabled('bass'),
              latencyMeasured: model.componentLatency('bass').measured,
              latencyEstimated: model.componentLatency('bass').estimated,
      latencyMode: model.componentLatency('bass').mode,
              latencyProbing: model.isProbingLatency('bass'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('bass')
          ? () => model.refreshComponentLatency('bass')
          : null,
      latencyTick: model.getComponentLatencyTick('bass'),
      trailing: ParamSwitch(
        param: ParamRegistry.bassEnable,
        model: model,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 主驱动：低音增强强度 (Bass Intensity)
          ParamSlider(
            param: ParamRegistry.bassIntensity,
            model: model,
            customLabel: l.bassIntensity,
            infoMessage: l.bassHintIntensity,
          ),
          const SizedBox(height: AuraSpace.md),
          // 低音增强模式 — 标签与选项同行，选项右对齐
          Row(
            children: [
              Text(l.bassMode, style: labelOf(p, color: p.text)),
              const SizedBox(width: 4),
              InfoBadge(message: l.bassModeTooltip),
              const Spacer(),
              ParamChoiceChips(
                param: ParamRegistry.bassMode,
                model: model,
                labels: [
                  l.bassModeDynamic,
                  l.bassModeShelf,
                  l.bassModeHarmonic,
                ],
              ),
            ],
          ),
          const SizedBox(height: AuraSpace.md),
          _BassAdvanced(model: model),
          // [P-031] 诚实标注：本卡效果器在引擎侧只作用于前置 FL/FR 对
          // （engine_chain.cpp:895-903 在 mx_stereo 上处理），多声道离散
          // 模式下环绕/LFE 不经过它。此前 UI 无任何说明，用户会以为
          // "多声道独立处理"覆盖到本卡。
          const SizedBox(height: AuraSpace.sm),
          Text(
            l.flfrOnlyHint,
            style: captionOf(p, color: p.textDim).copyWith(fontSize: 10),
          ),
        ],
      ),
    );
  }
}

class _BassAdvanced extends StatelessWidget {
  final AppModel model;
  const _BassAdvanced({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final m = model;
    return AdvancedSection(
      summary: '${m.bassCutoff.toStringAsFixed(0)} Hz · AGC: ${m.bassAutoGain ? "ON" : "OFF"} · ${(m.bassOutputGain >= 0 ? "+" : "")}${m.bassOutputGain.toStringAsFixed(1)} dB',
      builder: (context) => Column(
        children: [
          ParamSlider(
            param: ParamRegistry.bassCutoff,
            model: m,
            customLabel: l.bassCutoff,
            infoMessage: l.bassHintFrequency,
          ),
          ParamSlider(
            param: ParamRegistry.bassHarmonics,
            model: m,
            customLabel: l.bassHarmonics,
            infoMessage: l.bassHarmonicsInfo,
            // [用户裁定 2026-11-29] 手调配方参数即退出预设模式：切入
            // mode 3（自定义，hook 不覆写现场值），三个预设 chip 全灭。
            onChanged: (_) => m.setBassMode(3),
          ),
          ParamSlider(
            param: ParamRegistry.bassHarmonicBlend,
            model: m,
            customLabel: l.bassBlend,
            onChanged: (_) => m.setBassMode(3),
          ),
          ParamSlider(
            param: ParamRegistry.bassSubFloor,
            model: m,
            customLabel: l.bassSubFloor,
          ),
          const SizedBox(height: AuraSpace.md),
          OutputGainFrame(
            child: Column(
              children: [
                ParamAutoGainRow(
                  param: ParamRegistry.bassAutoGain,
                  model: m,
                  label: l.autoGainCompensation,
                  tooltip: l.autoGainCompensationTooltip,
                ),
                const SizedBox(height: AuraSpace.xs),
                ParamOutputGainSlider(
                  param: ParamRegistry.bassOutputGain,
                  model: m,
                  label: l.outputGainGate,
                  infoMessage: l.outputGainGateTooltip,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
