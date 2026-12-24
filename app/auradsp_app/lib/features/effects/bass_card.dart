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
          // 低音增强模式 — 自适应标签/选项行（窄屏自动换行+横滑）
          ParamLabeledChoiceRow(
            param: ParamRegistry.bassMode,
            model: model,
            label: l.bassMode,
            infoMessage: l.bassModeTooltip,
            labels: [
              l.bassModeDynamic,
              l.bassModeShelf,
              l.bassModeHarmonic,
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
            style: captionOf(p, color: p.textDim).copyWith(fontSize: 11.5),
          ),
          // F-04：bassmono/basspsycho 在立体声链与离散 MC 链的注入点不同
          // （stereo 在 shelf/dyneq/tube/comp 之前；MC 在 tube/comp 之后、
          // eq/arbmag 之前）——同卡参数在两条链听感可能不同，UI 明示。
          const SizedBox(height: AuraSpace.xxs),
          Text(
            l.bassInjectionOrderHint,
            key: const ValueKey('bassInjectionOrderHint'),
            style: captionOf(p, color: p.textDim).copyWith(fontSize: 11.5),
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
              traceId: 'bass.advanced',
      summary: '${_fxFreq(m.bassCutoff)} · ${_fxAgc(l, m.bassAutoGain)} · ${_fxDb(m.bassOutputGain)}',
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
            // F-19：subfreq < cutoff（引擎 sub>=fc 时静默取 fc*0.5）。
            customMax: math.min(40.0, math.max(10.0, m.bassCutoff - 1.0)),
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
