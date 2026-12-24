// part of effects_page.dart —— P1 按卡拆分，纯搬运零改行。
// 共享 import 与 EffectsPage/ValueSlider 见父文件。
part of '../effects_page.dart';
/* ---- 00C Filter (独立滤波器，gate 后 / bassmono 前) ----
 * RBJ HP/LP/BP。HP 去隆隆声防误开噪声门；Q 全类型有效（HP/LP 用同一 Q）。 */
class _FilterCard extends StatelessWidget {
  final AppModel model;
  const _FilterCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);

    return SectionCard(
      index: kEffectCardIndex['filter'],
      title: l.stFilter,
      collapsed: !model.filterOn,
      latencyMs: model.componentLatency('filter').ms,
      latencyEnabled: model.isSectionEnabled('filter'),
      latencyMeasured: model.componentLatency('filter').measured,
      latencyEstimated: model.componentLatency('filter').estimated,
      latencyMode: model.componentLatency('filter').mode,
      latencyProbing: model.isProbingLatency('filter'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('filter')
          ? () => model.refreshComponentLatency('filter')
          : null,
      latencyTick: model.getComponentLatencyTick('filter'),
      trailing: ParamSwitch(
        param: ParamRegistry.filterEnable,
        model: model,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 类型三选一（自适应行：窄屏换行/横滑）
          ParamLabeledChoiceRow(
            param: ParamRegistry.filterType,
            model: model,
            label: l.filterType,
            infoMessage: l.filterHint,
            labels: [l.filterHP, l.filterLP, l.filterBP],
          ),
          const SizedBox(height: AuraSpace.sm),
          // 频率
          ParamSlider(
            param: ParamRegistry.filterFreq,
            model: model,
            customLabel: l.filterFreq,
            infoMessage: l.filterHintModes,
            // F-08：截止频率上限 ≤0.49·采样率（与引擎 filter_recalc 同口径；
            // 48k/96k 下 0.49·fs > 20k，上限仍为 20000）。
            customMax: model.engineRate > 0
                ? math.max(20.0, math.min(20000.0, 0.49 * model.engineRate))
                : 20000.0,
            customFormat: (v) => v >= 1000
                ? '${(v / 1000).toStringAsFixed(1)} kHz'
                : v.toStringAsFixed(0),
          ),
          const SizedBox(height: AuraSpace.sm),
          // Q
          ParamSlider(
            param: ParamRegistry.filterQ,
            model: model,
            customLabel: l.filterQ,
            infoMessage: l.filterHintResonance,
          ),
          ChannelRoutingSelector(
            model: model,
            paramKey: 'filter.channels',
          ),
        ],
      ),
    );
  }
}
