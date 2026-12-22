// part of effects_page.dart —— 齿音消除独立卡（2026-12-18 从噪声门高级区拆出）
// 共享 import 见父文件。
part of '../effects_page.dart';

/* ---- 齿音消除（独立效果器；滤波器之后、噪声门之前）----
 * 算法与原 gate 内 Deesser 相同：高频侧链超阈值时只衰减高频，低频直通。
 * 独立后不再依赖 gate.enable；主开关就是 deesser.enable。 */
class _DeesserCard extends StatelessWidget {
  final AppModel model;
  const _DeesserCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);

    return SectionCard(
      index: kEffectCardIndex['deesser'],
      title: l.deesserTitle,
      titleTooltip: l.gateHintDeess,
      collapsed: !model.deesserOn,
      latencyMs: model.componentLatency('deesser').ms,
      latencyEnabled: model.isSectionEnabled('deesser'),
      latencyMeasured: model.componentLatency('deesser').measured,
      latencyEstimated: model.componentLatency('deesser').estimated,
      latencyMode: model.componentLatency('deesser').mode,
      latencyProbing: model.isProbingLatency('deesser'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('deesser')
          ? () => model.refreshComponentLatency('deesser')
          : null,
      latencyTick: model.getComponentLatencyTick('deesser'),
      trailing: ParamSwitch(
        param: ParamRegistry.deesserEnable,
        model: model,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 齿音频段（侧链高通频率）
          ParamSlider(
            param: ParamRegistry.deesserFreq,
            model: model,
            customLabel: l.deesserFreq,
            infoMessage: l.gateHintDeessFreq,
          ),
          const SizedBox(height: AuraSpace.sm),
          // 齿音触发阈值（dBFS；越低越容易触发）
          ParamSlider(
            param: ParamRegistry.deesserThreshold,
            model: model,
            customLabel: l.deesserThreshold,
            infoMessage: l.gateHintDeessThreshold,
          ),
          const SizedBox(height: AuraSpace.sm),
          // 压制强度
          ParamSlider(
            param: ParamRegistry.deesserAmount,
            model: model,
            customLabel: l.deesserAmount,
            infoMessage: l.gateHintDeessAmount,
          ),
          // 2026-12-18：独立声道掩码（仅离散 MC 生效；立体声/矩阵路径由
          // ChannelRoutingSelector 给出“掩码不生效”诚实提示）。
          ChannelRoutingSelector(model: model, paramKey: 'deesser.channels'),
        ],
      ),
    );
  }
}
