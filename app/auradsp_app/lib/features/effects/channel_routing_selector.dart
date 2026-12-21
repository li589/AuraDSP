// part of effects_page.dart —— EqualizerAPO 风格 8 声道独立路由选择器 (Phase 3)
part of '../effects_page.dart';

/* =========================================================================
 * EqualizerAPO 风格 8 声道独立声道路由器 (ChannelRoutingSelector)
 * ========================================================================= */

/// 可复用的 8 声道位掩码独立路由器
/// 允许用户在高级面板中针对特定声道（FL/FR/C/LFE/SL/SR/BL/BR）精确启闭效果器
class ChannelRoutingSelector extends StatefulWidget {
  final AppModel model;
  final String paramKey;
  final String? label;

  const ChannelRoutingSelector({
    super.key,
    required this.model,
    required this.paramKey,
    this.label,
  });

  /// 根据声道数返回存在的声道集合（与 engine layout_for(ch) 严格对齐）：
  /// 2ch: FL(0), FR(1)
  /// 4ch: FL(0), FR(1), BL(2), BR(3)
  /// 6ch: FL(0), FR(1), C(2), LFE(3), SL(4), SR(5)
  /// 8ch: FL(0), FR(1), C(2), LFE(3), SL(4), SR(5), BL(6), BR(7)
  static List<ChannelSlot> channelsFor(int ch, {int layout = 0}) =>
      channelLayoutFor(ch, layout: layout);

  static int fullMaskFor(int ch, {int layout = 0}) =>
      channelFullMask(ch, layout: layout);

  /// APP2-36: 预设只改当前布局位，布局外路由保留（缩宽切回不丢）。
  static int applyPreset(
          {required int currentMask,
          required int targetMask,
          required int layoutMask}) =>
      (currentMask & ~layoutMask) | (targetMask & layoutMask);

  static bool presetIsCurrent(
          {required int currentMask,
          required int targetMask,
          required int layoutMask}) =>
      (currentMask & layoutMask) == (targetMask & layoutMask);

  @override
  State<ChannelRoutingSelector> createState() => _ChannelRoutingSelectorState();
}

class _ChannelRoutingSelectorState extends State<ChannelRoutingSelector> {
  bool _expanded = false;

  // channelsFor / fullMaskFor 已上移到 ChannelRoutingSelector 静态转发，
  // 数据源见 core/channel_layout.dart（与 engine layout_for(ch) 对齐）。

  int get _mask {
    final v = widget.model.getParamById(widget.paramKey);
    if (v is int) return v;
    if (v is double) return v.toInt();
    return 0xFF; // 默认全开
  }

  void _updateMask(int newMask) {
    // B-3（B1）：改走 setParamById 经 spec 链（setter→setInt+镜像），
    // 否则 spec getter（mirrorInt）读不到新值，UI 回显陈旧。
    widget.model.setParamById(widget.paramKey, newMask & 0xFF);
  }

  int _toggleBit(int mask, int bit) {
    return mask ^ (1 << bit);
  }

  /// 声道名走 l10n（此前手写 zh/en 双语，ja 无翻译）。
  String _channelName(AppLocalizations l, String code) {
    switch (code) {
      case 'FL':
        return l.routingChFl;
      case 'FR':
        return l.routingChFr;
      case 'C':
        return l.routingChC;
      case 'LFE':
        return l.routingChLfe;
      case 'SL':
        return l.routingChSl;
      case 'SR':
        return l.routingChSr;
      case 'BL':
        return l.routingChBl;
      case 'BR':
        return l.routingChBr;
    }
    return code;
  }

  String _getSummaryText(
    AppLocalizations l,
    int mask,
    int ch,
    bool isStereoPath,
  ) {
    if (isStereoPath) {
      return l.routingStereoPathSummary;
    }
    final layout = widget.model.channelsLayout;
    final activeChannels = channelLayoutFor(ch, layout: layout);
    int selected = 0;
    for (final c in activeChannels) {
      if ((mask & (1 << c.bit)) != 0) selected++;
    }
    return l.routingSelectedCount(selected, activeChannels.length);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.model,
      builder: (context, _) {
        final p = paletteOf(context);
        final l = l10nOf(context);
        final compact = context.isMobile;
        final ch = widget.model.effectiveChannelCount;
        final layout = widget.model.channelsLayout;
        final isStereo = widget.model.isStereoPath;
        final mask = _mask;
        final summary = _getSummaryText(l, mask, ch, isStereo);
        final activeChannels = channelLayoutFor(ch, layout: layout);
        int selected = 0;
        for (final c in activeChannels) {
          if ((mask & (1 << c.bit)) != 0) selected++;
        }
        final isFull = selected == activeChannels.length;

        return Container(
          margin: const EdgeInsets.only(top: AuraSpace.sm),
          decoration: BoxDecoration(
            color: p.panelRaised.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(AuraRadius.sm),
            border: Border.all(
              color: _expanded
                  ? p.accent.withValues(alpha: 0.3)
                  : p.hairline.withValues(alpha: 0.5),
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 标题与展开折叠栏
              InkWell(
                borderRadius: BorderRadius.circular(AuraRadius.sm),
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(
                    children: [
                      Icon(
                        _expanded
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.keyboard_arrow_right_rounded,
                        size: 18,
                        color: p.textDim,
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.alt_route_rounded, size: 15, color: p.accent),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          widget.label ?? l.channelRouting,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: captionOf(p, color: p.text).copyWith(
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(width: AuraSpace.sm),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: (isStereo || isFull)
                              ? p.panelRaised
                              : p.accent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: (isStereo || isFull)
                                ? p.hairline
                                : p.accent.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          summary,
                          style: captionOf(p,
                                  color: (isStereo || isFull)
                                      ? p.textDim
                                      : p.accent)
                              .copyWith(
                            fontWeight: FontWeight.bold,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              AnimatedCrossFade(
                firstChild: const SizedBox(width: double.infinity, height: 0),
                secondChild: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Divider(height: 1, thickness: 0.5, color: p.hairline),
                      const SizedBox(height: 8),

                      // U-6: 立体声/矩阵路径诚实提示
                      if (isStereo) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 6),
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: p.panelRaised.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: p.hairline),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.info_outline_rounded,
                                  size: 14, color: p.textDim),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  l.routingStereoPathHint,
                                  style: captionOf(p, color: p.textDim)
                                      .copyWith(fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // 同行显示：左侧为当前布局存在的声道 Chips，右侧并排右对齐小字快捷按钮（不显示“快速选择”字样）
                      // 窄屏（用户裁定 2026-12-04）：快捷按钮整组隐藏，声道按钮只留 FL/FR/C 等英文缩写。
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final chDef in activeChannels)
                                  _buildChannelChip(context, p, chDef, mask),
                              ],
                            ),
                          ),
                          if (!compact) ...[
                            const SizedBox(width: 8),
                            Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 4,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _buildPresetChip(
                                    context, p, l.routingPresetAll,
                                    channelFullMask(ch, layout: layout), mask,
                                    channelFullMask(ch, layout: layout)),
                                if (ch == 4) ...[
                                  _buildPresetChip(
                                      context, p, l.routingPresetFront, 0x03,
                                      mask, channelFullMask(ch, layout: layout)),
                                  _buildPresetChip(
                                      context, p, l.routingPresetBack, 0x0C,
                                      mask, channelFullMask(ch, layout: layout)),
                                ] else ...[
                                  _buildPresetChip(
                                      context, p, l.routingPresetStereo, 0x03,
                                      mask, channelFullMask(ch, layout: layout)),
                                  if (ch >= 6)
                                    _buildPresetChip(context, p, l.routingPresetNoLfe,
                                        channelFullMask(ch, layout: layout) & ~0x08,
                                        mask,
                                        channelFullMask(ch, layout: layout)),
                                  if (ch == 6)
                                    _buildPresetChip(
                                        context, p, l.routingPresetSurround, 0x30,
                                        mask, channelFullMask(ch, layout: layout)),
                                  if (ch >= 8)
                                    _buildPresetChip(
                                        context, p, l.routingPresetSurround,
                                        layout == 1 ? 0x30 : 0xF0,
                                        mask, channelFullMask(ch, layout: layout)),
                                  if (ch >= 8 && layout == 1)
                                    _buildPresetChip(
                                        context, p, l.routingPresetHeight, 0xC0,
                                        mask, channelFullMask(ch, layout: layout)),
                                ],
                              ],
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                crossFadeState: _expanded
                    ? CrossFadeState.showSecond
                    : CrossFadeState.showFirst,
                duration: AuraDur.fast,
                firstCurve: AuraCurve.standard,
                secondCurve: AuraCurve.standard,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildChannelChip(
    BuildContext context,
    AuraPalette p,
    ({int bit, String code}) ch,
    int mask,
  ) {
    final isSelected = (mask & (1 << ch.bit)) != 0;
    final name = _channelName(l10nOf(context), ch.code);
    // 窄屏只显示 FL/FR/C 等英文缩写（用户裁定 2026-12-04），宽屏保留中文名。
    final compact = context.isMobile;

    return Semantics(
      button: true,
      selected: isSelected,
      label: '${ch.code} $name',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => _updateMask(_toggleBit(mask, ch.bit)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            // UX-FX-14：触屏纵 padding 抬到整 chip ≥44 高。
            padding: EdgeInsets.symmetric(
                horizontal: 8, vertical: context.usesTouchInput ? 14 : 5),
          decoration: BoxDecoration(
            color: isSelected
                ? p.accent.withValues(alpha: 0.18)
                : p.panelRaised.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isSelected ? p.accent : p.hairline,
              width: isSelected ? 1.2 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                size: 13,
                color: isSelected ? p.accent : p.textDim,
              ),
              const SizedBox(width: 5),
              Text(
                ch.code,
                style: monoOf(p).copyWith(
                  color: isSelected ? p.text : p.textDim,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  fontSize: 11,
                ),
              ),
              const SizedBox(width: 3),
              if (!compact)
                Text(
                  name,
                  style: captionOf(p, color: isSelected ? p.text : p.textDim).copyWith(
                    fontSize: 10,
                  ),
                ),
            ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPresetChip(BuildContext context, AuraPalette p, String label,
      int targetMask, int currentMask, int layoutMask) {
    final isCurrent = ChannelRoutingSelector.presetIsCurrent(
        currentMask: currentMask,
        targetMask: targetMask,
        layoutMask: layoutMask);
    return Semantics(
      button: true,
      selected: isCurrent,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () => _updateMask(ChannelRoutingSelector.applyPreset(
            currentMask: currentMask,
            targetMask: targetMask,
            layoutMask: layoutMask)),
        child: Container(
          padding: EdgeInsets.symmetric(
              horizontal: 8, vertical: context.usesTouchInput ? 14 : 2),
        decoration: BoxDecoration(
          color: isCurrent ? p.accent.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: isCurrent ? p.accent.withValues(alpha: 0.4) : p.hairline.withValues(alpha: 0.6),
          ),
        ),
        child: Text(
          label,
          style: captionOf(p, color: isCurrent ? p.accent : p.textDim).copyWith(
            fontSize: 10,
            fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
          ),
          ),
        ),
      ),
    );
  }
}
