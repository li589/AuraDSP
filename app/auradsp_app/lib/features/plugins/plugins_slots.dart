// part of plugins_page.dart —— P1 按区拆分，纯搬运零改行。
part of '../plugins_page.dart';

class _SlotSelectorBar extends StatelessWidget {
  final PluginManager manager;
  final ValueChanged<int> onSelectSlot;

  const _SlotSelectorBar({required this.manager, required this.onSelectSlot});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AuraSpace.sm),
      child: Row(
        children: [
          for (var i = 0; i < PluginManager.kMaxSlots; i++) ...[
            Expanded(
              child: _SlotTab(
                // 插槽 tab 的语义 key（S2）：生成式 UI 测试按它定位，
                // 与显示文案解耦。
                key: ValueKey('plug.slot.${i + 1}'),
                slotIdx: i,
                isSelected: manager.selectedSlot == i,
                isActive: manager.isSlotActive(i),
                isBypassed: manager.isSlotBypassed(i),
                plugin: manager.getSlotPlugin(i),
                stage: manager.getSlotStage(i),
                busy: manager.isSlotBusy(i),
                onTap: () => onSelectSlot(i),
              ),
            ),
            if (i < PluginManager.kMaxSlots - 1)
              const SizedBox(width: AuraSpace.sm),
          ],
        ],
      ),
    );
  }
}

/// 插槽标签
class _SlotTab extends StatelessWidget {
  final int slotIdx;
  final bool isSelected;
  final bool isActive;
  final bool isBypassed;
  final PluginMetadata? plugin;
  final int stage;
  final bool busy;
  final VoidCallback onTap;

  const _SlotTab({
    super.key,
    required this.slotIdx,
    required this.isSelected,
    required this.isActive,
    required this.isBypassed,
    required this.plugin,
    required this.stage,
    this.busy = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        // 2026-10-28：窄宽度下文字必然溢出插槽边界——退化为「大圈号居中」
        // 的紧凑形态（用户定案：圈 1 / 圈 2 那种序号标记）。
        final compact = constraints.maxWidth < 150;
        // 构建期登记（与下面的命中同 id、同 kind）：没点过的插槽页签也进分母。
        DebugTrace.instance.registerControl(
          'plug.slot.${slotIdx + 1}',
          kind: 'slotTab',
        );
        return Semantics(
          button: true,
          selected: isSelected,
          label: plugin == null
              ? l10nOf(context).plugSlot(slotIdx + 1)
              : '${l10nOf(context).plugSlot(slotIdx + 1)} ${plugin!.name} '
                  '${isBypassed ? l10nOf(context).chainBypassed : l10nOf(context).chainActive}',
          child: InkWell(
          // 几何上报用 builder 内层的 context（S2）：外层那个属于
          // LayoutBuilder，findRenderObject 会拿到布局代理而非插槽本身。
          onTap: () {
            DebugTrace.instance.controlHit(
              'plug.slot.${slotIdx + 1}',
              context: context,
              widget: 'slotTab',
              section: 'plugins',
              label: plugin?.name ?? '${slotIdx + 1}',
            );
            onTap();
          },
          borderRadius: BorderRadius.circular(AuraRadius.md),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? AuraSpace.xs : AuraSpace.md,
                  vertical: AuraSpace.sm + 2,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? p.accent.withValues(alpha: 0.12)
                      : p.panelRaised,
                  borderRadius: BorderRadius.circular(AuraRadius.md),
                  border: Border.all(
                    color: isSelected ? p.accent : p.hairline,
                    width: isSelected ? 1.5 : 1.0,
                  ),
                ),
                child: compact
                    ? Center(
                        // UX-SET-20：紧凑形态保留状态点（生效绿/旁路斜杠）。
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                          width: compact ? 34 : 28,
                          height: compact ? 34 : 28,
                          decoration: BoxDecoration(
                            color: isSelected ? p.accent : p.hairline,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: busy
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: isSelected
                                        ? p.accentContrast
                                        : p.accent,
                                  ),
                                )
                              : Text(
                                  '${slotIdx + 1}',
                                  style: TextStyle(
                                    color: isSelected
                                        ? p.accentContrast
                                        : p.textDim,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                            ),
                            if (plugin != null)
                              Positioned(
                                right: -2,
                                bottom: -2,
                                child: Container(
                                  width: 12,
                                  height: 12,
                                  decoration: BoxDecoration(
                                    color: isBypassed ? p.warning : p.success,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: p.panelRaised,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: isBypassed
                                      ? Icon(
                                          Icons.block_rounded,
                                          size: 8,
                                          color: p.panelRaised,
                                        )
                                      : null,
                                ),
                              ),
                          ],
                        ),
                      )
                    : Row(
                        children: [
                          Container(
                            width: compact ? 34 : 28,
                            height: compact ? 34 : 28,
                            decoration: BoxDecoration(
                              color: isSelected ? p.accent : p.hairline,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            // 忙态（加载/卸载中）：槽号位换加载动画——per-slot 独立，
                            // 切换槽查看其它槽不受影响（2026-10-22 用户需求）。
                            child: busy
                                ? SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: isSelected
                                          ? p.accentContrast
                                          : p.accent,
                                    ),
                                  )
                                : Text(
                                    '${slotIdx + 1}',
                                    style: TextStyle(
                                      color: isSelected
                                          ? p.accentContrast
                                          : p.textDim,
                                      fontWeight: FontWeight.bold,
                                      fontSize: compact ? 16 : 13,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: AuraSpace.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        l10nOf(context).plugSlot(slotIdx + 1),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: isSelected
                                              ? FontWeight.bold
                                              : FontWeight.w500,
                                          color: isSelected ? p.accent : p.text,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    if (isActive)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isBypassed
                                              ? p.warning.withValues(alpha: 0.2)
                                              : p.success.withValues(
                                                  alpha: 0.2,
                                                ),
                                          borderRadius: BorderRadius.circular(
                                            3,
                                          ),
                                        ),
                                        child: Text(
                                          isBypassed
                                              ? l10nOf(context).plugBypassed
                                              : l10nOf(context).plugActive,
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            color: isBypassed
                                                ? p.warning
                                                : p.success,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isActive
                                      ? l10nOf(context).plugSlotPluginLine(
                                          plugin!.name,
                                          PluginInsertStage.shortLabelOf(stage),
                                        )
                                      : l10nOf(context).plugSlotNoFx,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: captionOf(
                                    p,
                                    color: isActive
                                        ? p.textDim
                                        : p.textDim.withValues(alpha: 0.6),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
              // 右上角诚实状态（2026-10-22）：生效=绿点 / 旁路=橙点。
              if (isActive && !compact)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isBypassed ? p.warning : p.success,
                    ),
                  ),
                ),
            ],
          ),
          ),
        );
      },
    );
  }
}

/// 自定义插件目录管理卡片
