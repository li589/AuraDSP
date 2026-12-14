/*
 * chain_plugin_slots_card.dart — 第三方插件挂载顺序卡片组件
 * 1. 卡片命名：「第三方插件挂载顺序」（去过度修饰）
 * 2. 四槽位独立管理：挂载插件名称、格式徽标、延迟状态、独立旁路/激活切换
 * 3. 灵活阶段插入：可在 Pre-DSP / Pre-Vendor / Post-Vendor / Post-Reverb / Post-Limiter 精确调整
 * 4. 插件原生 GUI 窗口唤起与槽位 PDC 自动延迟补偿开关
 */

import 'package:material_ui/material_ui.dart';

import '../../core/audio_modes.dart';
import '../../core/design.dart';
import '../../core/plugins/plugin_manager.dart';
import '../../core/state.dart';
import '../../core/theme.dart';
import '../../ui/chrome.dart';
import '../../ui/widgets.dart';

/// 第三方插件挂载顺序管理卡片
class ChainPluginSlotsCard extends StatelessWidget {
  final AppModel model;
  const ChainPluginSlotsCard({super.key, required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);

    return SectionCard(
      title: l.chainVstTitle, // 「第三方插件挂载顺序」
      hint: l.chainVstHint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 4 槽位独立控制卡片列表（插入阶段由卡片内下拉菜单精确调整）
          for (var s = 0; s < PluginManager.kMaxSlots; s++) ...[
            _PluginSlotChainCard(model: model, slot: s),
            if (s < PluginManager.kMaxSlots - 1)
              const SizedBox(height: AuraSpace.sm),
          ],
          const SizedBox(height: AuraSpace.sm),
          _PdcToggleRow(model: model),
        ],
      ),
    );
  }
}

/// 单插槽独立处理链调整卡片
class _PluginSlotChainCard extends StatelessWidget {
  final AppModel model;
  final int slot;

  const _PluginSlotChainCard({required this.model, required this.slot});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final manager = model.pluginManager;
    final isActive = manager.isSlotActive(slot);
    final active = manager.getSlotPlugin(slot);
    final isBypassed = manager.isSlotBypassed(slot);
    final slotStatus = manager.getSlotStatus(slot);
    final remoteFailed = slotStatus.remoteFailed;
    final currentStage = manager.getSlotStage(slot);

    return Container(
      padding: const EdgeInsets.all(AuraSpace.md),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(
          color: isActive
              ? (isBypassed
                    ? p.warning.withValues(alpha: 0.4)
                    : p.accent.withValues(alpha: 0.4))
              : p.hairline,
        ),
      ),
      child: Row(
        children: [
          // 插槽徽章
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: isActive
                  ? p.accent.withValues(alpha: 0.15)
                  : p.panelRaised,
              shape: BoxShape.circle,
              border: Border.all(color: isActive ? p.accent : p.hairline),
            ),
            alignment: Alignment.center,
            child: Text(
              '${slot + 1}',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: isActive ? p.accent : p.textDim,
              ),
            ),
          ),
          const SizedBox(width: AuraSpace.md),

          // 插件详情
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        isActive
                            ? l10nOf(context).chainSlotActive(
                                slot + 1,
                                active!.name,
                                active.format.label,
                              )
                            : l10nOf(context).chainSlotEmpty(slot + 1),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: p.text,
                        ),
                      ),
                    ),
                    if (isActive && active != null) ...[
                      const SizedBox(width: AuraSpace.sm),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: p.hairline,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          active.format.label,
                          style: monoOf(p, size: 9.5, color: p.textDim),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  isActive
                      ? l10nOf(context).chainSlotStatusLine(
                          isBypassed
                              ? (remoteFailed
                                    ? l10nOf(context).chainSlotRemoteFailed
                                    : l10nOf(context).chainSlotBypassed)
                              : l10nOf(context).chainSlotProcessing,
                          manager.getSlotLatency(slot),
                        )
                      : l10nOf(context).chainSlotHint,
                  style: captionOf(p, color: p.textDim),
                ),
              ],
            ),
          ),

          // 插入阶段选择器
          if (isActive) ...[
            AuraDropdown<int>(
              value: currentStage,
              isExpanded: false,
              items: PluginInsertStage.values.map<DropdownMenuItem<int>>((stg) {
                return DropdownMenuItem<int>(
                  value: stg,
                  child: Text(
                    PluginInsertStage.labelOf(stg),
                    style: TextStyle(
                      fontSize: 12,
                      color: stg == currentStage ? p.accent : p.text,
                      fontWeight: stg == currentStage
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                );
              }).toList(),
              onChanged: (val) {
                if (val != null) {
                  manager.setInsertStage(val, slot: slot);
                }
              },
            ),
            const SizedBox(width: AuraSpace.sm),
            // GUI 打开按钮
            IconButton(
              tooltip: l10nOf(context).chainOpenGui,
              icon: const Icon(Icons.open_in_new_rounded, size: 17),
              onPressed: () => manager.showEditor(
                slot: slot,
                title: active != null
                    ? l10nOf(context)
                          .plugEditorTitleNamed(slot + 1, active.name)
                    : null,
              ),
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: AuraSpace.xs),
            // 旁路开关。全面复审 S2（UI-6）：故障呈现与插件页同
            // 口径——文案恒同普通旁路、仅呼吸闪动示异常（业主裁
            // 定）；此前链页未传 pulse，故障槽与普通旁路无区别，
            // 点击重试加载用户无从知晓。
            AuraChip(
              isBypassed
                  ? l10nOf(context).chainBypassed
                  : l10nOf(context).chainActive,
              selected: !isBypassed,
              danger: isBypassed,
              pulse: slotStatus.fault,
              busy: manager.isSlotBypassPending(slot),
              onTap: manager.isSlotBypassPending(slot)
                  ? null
                  : () => manager.toggleBypass(slot: slot),
            ),
          ],
        ],
      ),
    );
  }
}

/// PDC 延迟补偿总开关
class _PdcToggleRow extends StatelessWidget {
  final AppModel model;

  const _PdcToggleRow({required this.model});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final manager = model.pluginManager;
    // 全面复审 S2（ENG-4）：PDC 同步只作用于进程内本地链；桥链
    // （VAIO/ASIO，声音在桥进程内处理、桥 FFI 无 PDC 面）与 APO
    // 影子链下拨动无效——置灰并给说明，不再假装功能正常。
    final chain = model.pipelineChain;
    final pdcSupported =
        model.modeCaps.pluginProcessing == PluginProcessing.local &&
        chain != PipelineChain.vaio &&
        chain != PipelineChain.asio;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.timeline_rounded, size: 16, color: p.accent),
            const SizedBox(width: 6),
            Expanded(
              child: Text(l10nOf(context).chainPdcLabel, style: captionOf(p)),
            ),
            AuraSwitch(
              value: manager.pdcEnabled,
              onChanged: pdcSupported ? (v) => manager.setPdc(v) : null,
            ),
          ],
        ),
        if (!pdcSupported)
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 22),
            child: Text(
              l10nOf(context).chainPdcBridgeUnsupported,
              style: captionOf(p, color: p.textDim).copyWith(fontSize: 11),
            ),
          ),
      ],
    );
  }
}
