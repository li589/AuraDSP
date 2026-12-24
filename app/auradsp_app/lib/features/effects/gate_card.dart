// part of effects_page.dart —— 工业级迟滞噪声门与 Deesser 卡片
part of '../effects_page.dart';

/* ---- 噪声门（前置整形段；齿音消除已独立为 03 卡，2026-12-18）----
 * 主卡 = 噪声门（阈值/迟滞/底线/保持/attack/release + 动态 GR 仪表与开门指示灯）；
 * 高级区 = 噪声门自动增益补偿开关 + 声道路由。 */
class _GateCard extends StatelessWidget {
  final AppModel model;
  const _GateCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);

    return SectionCard(
      index: kEffectCardIndex['gate'],
      title: l.stGate,
      titleTooltip: l.gateHint,
      collapsed: !model.gateOn,
      latencyMs: model.componentLatency('gate').ms,
      latencyEnabled: model.isSectionEnabled('gate'),
      latencyMeasured: model.componentLatency('gate').measured,
      latencyEstimated: model.componentLatency('gate').estimated,
      latencyMode: model.componentLatency('gate').mode,
      latencyProbing: model.isProbingLatency('gate'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('gate')
          ? () => model.refreshComponentLatency('gate')
          : null,
      latencyTick: model.getComponentLatencyTick('gate'),
      trailing: ParamSwitch(
        param: ParamRegistry.gateEnable,
        model: model,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (context.isMobile) ...[
            // 窄屏（用户裁定 2026-12-04）：GR 图示挪到卡片最前，
            // 参数在后——先看动态衰减再看设置，界面更清爽。
            GainReductionMeter(
              grListenable: model.grGate,
              label: l.fxGateLabel,
              horizontal: true,
              height: 46.0,
              // F-10：gate.range 下限 -80 dB，表量程对齐 80 不再饱和。
              maxDb: 80.0,
            ),
            const SizedBox(height: AuraSpace.md),
            _buildSliders(l),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildSliders(l)),
                const SizedBox(width: AuraSpace.md),
                // 垂直下坠式 Gate GR 衰减仪表
                GainReductionMeter(
                  grListenable: model.grGate,
                  label: l.fxGateLabel,
                  height: 250.0,
                  width: 36.0,
                  maxDb: 80.0,
                ),
              ],
            ),
          // 窄屏高级区上方留白收一档（用户 2026-12-06 反馈空行过大）。
          SizedBox(
            height: context.isMobile ? AuraSpace.sm : AuraSpace.md,
          ),
          // 高级区：Deesser（齿音消除）与输出级自动增益补偿
          AdvancedSection(
              traceId: 'gate.advanced',
            summary: _fxAgc(l, model.gateAutoGain),
            helpTooltip: l.gateHintSidechain,
            builder: (ctx) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // F-11：声道路由移到输出增益外框之前——OutputGainFrame
                // 必须固定置于卡片最末尾（AGENT.md §3.5-2）。
                ChannelRoutingSelector(
                  model: model,
                  paramKey: 'gate.channels',
                ),
                const SizedBox(height: AuraSpace.sm),
                // 输出级外框（自动增益补偿）
                OutputGainFrame(
                  child: ParamAutoGainRow(
                    param: ParamRegistry.gateAutoGain,
                    model: model,
                    label: l.gateAutoGain,
                    tooltip: l.gateHintAutoGain,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSliders(AppLocalizations l) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 阈值 (Threshold)
        ParamSlider(
          param: ParamRegistry.gateThreshold,
          model: model,
          customLabel: l.gateThreshold,
          infoMessage: l.gateHintThreshold,
        ),
        const SizedBox(height: AuraSpace.sm),
        // 迟滞防抖 (Hysteresis)
        ParamSlider(
          param: ParamRegistry.gateHysteresis,
          model: model,
          customLabel: l.gateHysteresis,
          infoMessage: l.gateHintHysteresis,
        ),
        const SizedBox(height: AuraSpace.sm),
        // 衰减底线 (Range)
        ParamSlider(
          param: ParamRegistry.gateRange,
          model: model,
          customLabel: l.gateRange,
          infoMessage: l.gateHintRange,
        ),
        const SizedBox(height: AuraSpace.sm),
        // 保持时间 (Hold)
        ParamSlider(
          param: ParamRegistry.gateHoldMs,
          model: model,
          customLabel: l.gateHold,
          infoMessage: l.gateHintHold,
        ),
        const SizedBox(height: AuraSpace.sm),
        // 开启时间 (Attack)
        ParamSlider(
          param: ParamRegistry.gateAttack,
          model: model,
          customLabel: l.gateAttack,
          infoMessage: l.gateHintAttack,
        ),
        const SizedBox(height: AuraSpace.sm),
        // 释放时间 (Release)
        ParamSlider(
          param: ParamRegistry.gateRelease,
          model: model,
          customLabel: l.gateRelease,
          infoMessage: l.gateHintRelease,
        ),
      ],
    );
  }
}
