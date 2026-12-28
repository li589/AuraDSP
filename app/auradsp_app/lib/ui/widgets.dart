/*
 * widgets.dart — 共享 UI 组件（设计系统 §7 落地件）
 *
 * - 频谱/电平全部 CustomPaint 自绘，60fps 由 RepaintBoundary 隔离
 * - SectionCard 统一「卡片内边距 / 标题→内容间距」，是所有留白一致性的落点
 * - 徽标三态明示（处理中/旁路/失效）+ 等宽延迟读数 + 呼吸点
 */
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show GestureBinding, PointerScrollEvent;
import 'package:material_ui/material_ui.dart';

import '../core/debug/debug_trace.dart';
import '../core/design.dart';
import '../core/state.dart';
import '../core/theme.dart';
import '../core/ui_helpers.dart';
import '../engine/auradsp_ffi.dart' show VizBands;
import '../platform/adapters.dart';

// l10nOf 上移后 re-export：既有 `import ...widgets.dart` 的调用方零改动。
export '../core/ui_helpers.dart' show l10nOf;
export 'path_picker_dialog.dart';

/* ---- 区块卡片 ---- */

class SectionCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets? padding;

  /// 卡片标题（含时自动带上「标题 → 内容」统一间距）
  final String? title;

  /// 分区序号（"01"），等宽强调色
  final String? index;

  /// 标题下的辅助说明
  final String? hint;

  /// 标题右侧动作区
  final Widget? trailing;

  /// hero 卡片：更大内边距 + 强调色细边
  final bool hero;

  /// 组件级微型延迟（ms）：非空时在 trailing 开关前渲染 [ 0.0 ms ] 徽标
  final double? latencyMs;

  /// latencyMs 的来源标注：true = 脉冲响应实测，false/null = 未测量
  final bool? latencyMeasured;

  /// latencyMs 来自标称表/解析推算（非实测）时置 true，徽标以「≈」展示
  final bool? latencyEstimated;

  /// 测量进行中（禁用重复点击）
  final bool? latencyProbing;
  final VoidCallback? onRefreshLatency;
  final int latencyTick;

  /// C1：效果器关闭时隐藏延迟徽标（由卡片传入 section 启用态）。
  final bool latencyEnabled;

  /// 是否折叠卡片内容区（关闭时整条折叠，仅保留标题与开关）
  final bool collapsed;

  /// 标题右侧的帮助气泡提示
  final String? titleTooltip;

  /// 紧凑宽度下仍让 trailing 与标题同行，供窄动作控件使用。
  final bool keepCompactTrailingInline;

  const SectionCard({
    super.key,
    required this.child,
    this.padding,
    this.title,
    this.index,
    this.hint,
    this.trailing,
    this.hero = false,
    this.latencyMs,
    this.latencyMeasured,
    this.latencyEstimated,
    this.latencyMode,
    this.latencyProbing,
    this.onRefreshLatency,
    this.latencyTick = 0,
    this.collapsed = false,
    this.titleTooltip,
    this.latencyEnabled = true,
    this.keepCompactTrailingInline = false,
  });

  final LatencyMode? latencyMode;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final body = <Widget>[];
    final wrappedChild = LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context).scale(1);
        final compact = constraints.maxWidth < 380 * scaler.clamp(1, 1.6);
        return AuraCompactScope(compact: compact, child: child);
      },
    );
    if (title != null) {
      // 窄屏（<600）：效果器开关左侧的延迟徽标一律不显示（用户裁定
      // 2026-12-04）——窄屏每像素都紧张，延迟仍可在宽屏查看；宽屏不变。
      final showLatency = latencyMs != null && !context.isMobile;
      final effectiveTrailing = showLatency
          ? Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ComponentLatencyBadge(
                  latencyMs: latencyMs!,
                  measured: latencyMeasured ?? false,
                  estimated: latencyEstimated ?? false,
                  mode: latencyMode,
                  probing: latencyProbing ?? false,
                  onRefresh: onRefreshLatency,
                  showRefresh: onRefreshLatency != null,
                  refreshTick: latencyTick,
                  enabled: latencyEnabled,
                ),
                if (trailing != null) ...[
                  const SizedBox(width: AuraSpace.sm),
                  trailing!,
                ],
              ],
            )
          : trailing;
      body.add(
        SectionTitle(
          title!,
          index: index,
          trailing: effectiveTrailing,
          titleTooltip: titleTooltip,
          keepCompactTrailingInline: keepCompactTrailingInline,
        ),
      );

      final content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hint != null) ...[
            const SizedBox(height: AuraSpace.sm),
            Text(hint!, style: captionOf(p)),
          ],
          const SizedBox(height: AuraSpace.cardHeadGap),
          wrappedChild,
        ],
      );

      body.add(
        _CollapsibleCardContent(collapsed: collapsed, child: content),
      );
    } else {
      body.add(wrappedChild);
    }

    final card = Container(
      // hero 分支已删：唯一 hero:true 调用方（home_page 引擎状态卡）自带显式 padding，
      // 默认分支无任何调用者走 hero ? xl。hero 字段仅保留强调色细边语义。
      padding:
          padding ??
          EdgeInsets.all(
            collapsed ? AuraSpace.cardPadCollapsed : AuraSpace.cardPad,
          ),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(AuraRadius.md),
        border: Border.all(
          color: hero ? p.accent.withValues(alpha: 0.28) : p.hairline,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: body,
      ),
    );
    // hover 微光：外发光 + accent 描边（仅 hover 存在，静态零成本）
    return _CardHover(child: card);
  }
}

/// 折叠卡片内容：首次展开前不构建隐藏内容，避免首屏为关闭的效果卡付构建成本。
class _CollapsibleCardContent extends StatefulWidget {
  final bool collapsed;
  final Widget child;
  const _CollapsibleCardContent({
    required this.collapsed,
    required this.child,
  });

  @override
  State<_CollapsibleCardContent> createState() =>
      _CollapsibleCardContentState();
}

class _CollapsibleCardContentState extends State<_CollapsibleCardContent> {
  late bool _hasExpanded = !widget.collapsed;

  @override
  void didUpdateWidget(_CollapsibleCardContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.collapsed) _hasExpanded = true;
  }

  @override
  Widget build(BuildContext context) {
    final collapsed = widget.collapsed;
    final content = _hasExpanded ? widget.child : const SizedBox.shrink();
    return ClipRect(
      child: AnimatedAlign(
        alignment: Alignment.topLeft,
        duration: AuraDur.base,
        curve: AuraCurve.standard,
        heightFactor: collapsed ? 0.0 : 1.0,
        child: AnimatedOpacity(
          duration: AuraDur.fast,
          curve: AuraCurve.standard,
          opacity: collapsed ? 0.0 : 1.0,
          child: TickerMode(enabled: !collapsed, child: content),
        ),
      ),
    );
  }
}

/// 卡片 hover 微光：MouseRegion 驱动，AnimatedContainer 平滑过渡。
/// 仅包一层装饰（光晕 + 描边），不参与布局——child 自身的 padding/边框不变。
class _CardHover extends StatefulWidget {
  final Widget child;
  const _CardHover({required this.child});

  @override
  State<_CardHover> createState() => _CardHoverState();
}

class _CardHoverState extends State<_CardHover> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return MouseRegion(
      // 不指定 cursor：让内层控件（switch/slider/按钮）的 cursor 完全自然生效，
      // 避免外层 basic 造成不一致；hover 检测不依赖 cursor。
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: AuraDur.fast,
        curve: AuraCurve.standard,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AuraRadius.md),
          // 外发光：仅 hover 时存在，静态零成本
          boxShadow: _hover
              ? [
                  BoxShadow(
                    color: p.accent.withValues(alpha: 0.10),
                    blurRadius: 12,
                    spreadRadius: 0.5,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: _HoverAccentBorder(active: _hover, child: widget.child),
      ),
    );
  }
}

/// accent 描边覆盖层：hover 时给卡片套一层 accent 细描边（不拦截事件）。
class _HoverAccentBorder extends StatelessWidget {
  final bool active;
  final Widget child;
  const _HoverAccentBorder({required this.active, required this.child});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Stack(
      children: [
        child,
        if (active)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AuraRadius.md),
                  border: Border.all(
                    color: p.accent.withValues(alpha: 0.4),
                    width: 1,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String text;
  final String? index;
  final Widget? trailing;
  final String? titleTooltip;
  final bool keepCompactTrailingInline;
  const SectionTitle(
    this.text, {
    super.key,
    this.index,
    this.trailing,
    this.titleTooltip,
    this.keepCompactTrailingInline = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);

    final titleRow = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (index != null) ...[
          Text(index!, style: monoOf(p, size: 11, color: p.accent)),
          const SizedBox(width: AuraSpace.sm + 2),
        ] else ...[
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(
              color: p.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: AuraSpace.sm),
        ],
        Expanded(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  text,
                  style: sectionOf(p),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (titleTooltip != null) ...[
                const SizedBox(width: 6),
                InfoBadge(message: titleTooltip!),
              ],
            ],
          ),
        ),
        // 编号音效卡头部始终同行右置（避免窄屏卡片内部开关被单独换行留白）；
        // 其余宽动作条在窄屏时才换行。
        if (trailing != null &&
            (!context.isCompactWidth ||
                index != null ||
                keepCompactTrailingInline)) ...[
          const SizedBox(width: AuraSpace.md),
          trailing!,
        ],
      ],
    );

    if (trailing == null ||
        !context.isCompactWidth ||
        index != null ||
        keepCompactTrailingInline) {
      return titleRow;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        titleRow,
        const SizedBox(height: AuraSpace.sm),
        Align(alignment: Alignment.centerRight, child: trailing!),
      ],
    );
  }
}

/* ---- 状态徽标 ---- */

/// 专业音频工作站一体化引擎状态与时延总控舱（Master Status Console）
/// 彻底去除浮夸 AI 味（废除呼吸光圈扩散球与散乱浮动药丸），
/// 采用一体式工业级嵌入面板、固态微型硬件 LED 状态灯与精密 Monospace 延迟时钟。
class MasterStatusConsole extends StatelessWidget {
  final int engineState;
  final bool bypass;
  final bool live;
  final double latencyMs;
  final VoidCallback? onToggleBypass;
  final VoidCallback? onRefreshLatency;

  const MasterStatusConsole({
    super.key,
    required this.engineState,
    required this.bypass,
    required this.live,
    required this.latencyMs,
    this.onToggleBypass,
    this.onRefreshLatency,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);

    // 引擎硬件状态与固态 LED 色彩
    final (statusText, ledColor) = switch (engineState) {
      2 => (l.libDspFault, p.error),
      _ when bypass => (l.libDspBypass, p.warning),
      // 活体信号优先于 engineState==0（Android system_fx / root_classic 本地引擎不接线）。
      _ when live => (l.libDspActive, p.success),
      _ => (l.libDspStandby, p.textDim),
    };

    final latColor = LatencyPresenter.color(latencyMs, p);

    return Container(
      // UX-LIB-18：两半均可点，触屏整舱抬到 44（指针保持 28 视觉高）。
      height: context.touchTargetAtLeast(28),
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        border: Border.all(color: p.hairline, width: 1.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 左半部分：DSP 引擎固态微型 LED 与状态文字（支持点击切换全局旁路）
          Tooltip(
            message: bypass ? l.dspBypassHint : l.dspActiveHint,
            waitDuration: const Duration(milliseconds: 300),
            child: InkWell(
              onTap: onToggleBypass,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(AuraRadius.xs),
                bottomLeft: Radius.circular(AuraRadius.xs),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 固态声学硬件微型方形 LED（非 AI 呼吸扩散圈）
                    Container(
                      width: 5.5,
                      height: 5.5,
                      decoration: BoxDecoration(
                        color: ledColor,
                        borderRadius: BorderRadius.circular(1.2),
                        boxShadow: (live && !bypass && engineState == 1)
                            ? [
                                BoxShadow(
                                  color: ledColor.withValues(alpha: 0.6),
                                  blurRadius: 4,
                                ),
                              ]
                            : null,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      statusText,
                      style: monoOf(p, size: 10.5, color: ledColor).copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 中间精密标尺分割线
          Container(width: 1.0, height: 14.0, color: p.hairline),

          // 右半部分：音频链路延迟（支持点击触发全链路测量）
          Tooltip(
            message: l.pdcLatencyTooltip(LatencyPresenter.number(latencyMs)),
            waitDuration: const Duration(milliseconds: 300),
            child: InkWell(
              onTap: onRefreshLatency,
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(AuraRadius.xs),
                bottomRight: Radius.circular(AuraRadius.xs),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l.libPdcLabel,
                      style: monoOf(
                        p,
                        size: 9.0,
                        color: p.textDim,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      LatencyPresenter.format(latencyMs),
                      style: monoOf(
                        p,
                        size: 11.0,
                        color: latColor,
                      ).copyWith(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class StateBadge extends StatelessWidget {
  final int engineState;
  final bool bypass;
  final bool live;

  /// [用户裁定 2026-12-04] 窄屏顶栏徽标改为纯状态展示：窄屏底栏已有主开关，
  /// 顶栏不再重复提供旁路切换；宽屏由 MasterStatusConsole 承担交互。
  const StateBadge({
    super.key,
    required this.engineState,
    required this.bypass,
    required this.live,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final (text, color) = switch (engineState) {
      2 => (l.stateError, p.error),
      _ when bypass => (l.stateBypass, p.textDim),
      // 活体信号（捕获/系统全局/Root attach）优先于 engineState==0 的空闲判定：
      // 系统全局模式下本地引擎不接线，但系统输出确实在被处理。
      _ when live => (l.stateProcessing, p.success),
      _ => (l.stateIdle, p.textDim),
    };
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        border: Border.all(color: p.hairline, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5.5,
            height: 5.5,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(1.2),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            text,
            style: monoOf(
              p,
              size: 10.5,
              color: color,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class LatencyBadge extends StatelessWidget {
  final double ms;
  const LatencyBadge({super.key, required this.ms});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final c = LatencyPresenter.color(ms, p);
    final l = l10nOf(context);
    final text =
        '${l.latencyLabel} ${LatencyPresenter.format(ms <= 0 ? 0.0 : ms)}';
    return Tooltip(
      message: l.latencyTip,
      waitDuration: const Duration(milliseconds: 350),
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: p.panelRaised,
          borderRadius: BorderRadius.circular(AuraRadius.xs),
          border: Border.all(color: p.hairline, width: 1),
        ),
        child: Center(
          child: Text(
            text,
            style: monoOf(
              p,
              size: 10.5,
              color: c,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}

/// 组件级微型延迟徽标：[ 0.0 ms  ↻ ]
/// 效果卡片的「高级参数」折叠区。
///
/// 此前 Bass / Stereo / Tube 三处各抄了一份**逐字节相同**的折叠头
/// （MouseRegion → GestureDetector(opaque) → Row[AnimatedRotation(0.25),
/// expand_more, 「高级」, Spacer, 等宽摘要] → AnimatedCrossFade），
/// 唯一差别只有右侧那行摘要文字。抽到这里后改一次三处同步生效。
class AdvancedSection extends StatefulWidget {
  /// 右侧等宽小字摘要（各效果不同，例如 "120 Hz · 35%"）
  final String summary;

  /// 折叠头标题；null 时沿用通用「Advanced」。压缩器等需要
  /// 「Expert / 引擎分析」语义时显式传入（2026-12-17）。
  final String? title;

  /// 展开内容的构建函数。签名带 BuildContext，便于内部自行取 palette/l10n。
  final Widget Function(BuildContext context) builder;

  /// 初始是否展开。各卡片的历史默认态由调用方决定。
  final bool initOpen;

  /// 高级标题旁的小问号 hover 气泡提示
  final String? helpTooltip;

  /// 录制 id（2026-12-16 补）。
  ///
  /// 为什么必须可配：折叠头是「点一下就改变该卡后续所有控件位置」的
  /// 状态开关。此前它没有 ValueKey 与 controlHit，录制里点了展开但
  /// **没被录到** —— 回放时后续所有控件的 y 就错位 127px（实测
  /// input 卡展开后 gate.enable 从 451.6 变成 578.8）。
  /// 传 null 时不上报（保持向后兼容）。
  final String? traceId;

  const AdvancedSection({
    super.key,
    required this.summary,
    required this.builder,
    this.initOpen = false,
    this.helpTooltip,
    this.traceId,
    this.title,
  });

  @override
  State<AdvancedSection> createState() => _AdvancedSectionState();
}

class _AdvancedSectionState extends State<AdvancedSection> {
  late bool _open = widget.initOpen;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final title = widget.title ?? l.advanced;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          // UX-LIB-22：折叠头语义（按钮+展开态+标题）。
          button: true,
          expanded: _open,
          label: title,
          onTap: () => setState(() => _open = !_open),
          child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Builder(
            builder: (toggleCtx) => GestureDetector(
            // 2026-12-16：折叠头必须可录制——它改变后续所有控件的位置。
            key: widget.traceId == null
                ? null
                : ValueKey<String>(widget.traceId!),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (widget.traceId != null) {
                // 注意传 toggleCtx（GestureDetector 自己的上下文），
                // 传外层 build context 会拿到整个 Column（含展开内容）
                // 的 box —— 展开后 h 从 23 变 150，后续步骤的
                // expectRelRect 就会错位 63px（2026-12-16 实测）。
                DebugTrace.instance.controlHit(
                  widget.traceId!,
                  context: toggleCtx,
                  widget: 'advancedSection',
                  label: widget.summary,
                  value: !_open,
                );
              }
              setState(() => _open = !_open);
            },
            // UX-LIB-18：折叠头触屏命中高抬到 44（视觉行高不变、内容居中）。
            child: Container(
              constraints: BoxConstraints(
                minHeight: context.touchTargetAtLeast(20),
              ),
              alignment: Alignment.centerLeft,
              child: Row(
              children: [
                AnimatedRotation(
                  duration: AuraDur.fast,
                  turns: _open ? 0.25 : 0,
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 20,
                    color: p.accent,
                  ),
                ),
                const SizedBox(width: AuraSpace.sm),
                Text(title, style: labelOf(p, color: p.text)),
                if (widget.helpTooltip != null) ...[
                  const SizedBox(width: 6),
                  InfoBadge(message: widget.helpTooltip!),
                ],
                // 窄屏不显示右侧摘要（如「120 Hz · AGC: OFF · +0.0 dB」）：
                // 空间不足且信息重复，展开后可见完整参数。
                if (!context.isMobile) ...[
                  const SizedBox(width: AuraSpace.sm),
                  Expanded(
                    child: Text(
                      widget.summary,
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoOf(p, size: 10, color: p.textDim),
                    ),
                  ),
                ],
              ],
              ),
            ),
          ),
          ),
          ),
        ),
        AnimatedCrossFade(
          duration: AuraDur.base,
          sizeCurve: AuraCurve.standard,
          crossFadeState: _open
              ? CrossFadeState.showSecond
              : CrossFadeState.showFirst,
          // 收起时用零高占位，避免布局跳动
          firstChild: const SizedBox(width: double.infinity),
          secondChild: Padding(
            padding: const EdgeInsets.only(top: AuraSpace.sm),
            child: widget.builder(context),
          ),
        ),
      ],
    );
  }
}

/// 统一的输出级边框容器（AGC 自动增益与输出增益门包裹用）
class OutputGainFrame extends StatelessWidget {
  final Widget child;
  const OutputGainFrame({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Container(
      decoration: BoxDecoration(
        color: p.panelRaised.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline.withValues(alpha: 0.7)),
      ),
      padding: const EdgeInsets.all(AuraSpace.sm),
      child: child,
    );
  }
}

class ComponentLatencyBadge extends StatefulWidget {
  final double latencyMs;
  final bool measured;
  final bool estimated;
  final LatencyMode? mode;
  final VoidCallback? onRefresh;
  final int refreshTick;
  final bool probing;
  final bool showRefresh;
  final bool enabled;

  const ComponentLatencyBadge({
    super.key,
    required this.latencyMs,
    this.measured = false,
    this.estimated = false,
    this.mode,
    this.onRefresh,
    this.refreshTick = 0,
    this.probing = false,
    this.showRefresh = true,
    this.enabled = true,
  });

  @override
  State<ComponentLatencyBadge> createState() => _ComponentLatencyBadgeState();
}

class _ComponentLatencyBadgeState extends State<ComponentLatencyBadge>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  Timer? _autoProbeTimer;
  bool _autoAttempted = false;

  /// APP-12（2026-12-21）：自动探测次数上限。相撞 / 失败会重排，但不无限重试。
  int _autoProbeAttempts = 0;
  int _autoProbeWaits = 0;
  static const int _kAutoProbeMaxAttempts = 3;
  static const int _kAutoProbeMaxWaits = 30;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _scheduleAutoProbe();
  }

  void _scheduleAutoProbe([Duration delay = const Duration(milliseconds: 400)]) {
    _autoProbeTimer?.cancel();
    if (!widget.enabled ||
        widget.measured ||
        widget.onRefresh == null ||
        _autoAttempted ||
        _autoProbeAttempts >= _kAutoProbeMaxAttempts) {
      return;
    }
    _autoProbeTimer = Timer(delay, _onAutoProbeTimer);
  }

  void _onAutoProbeTimer() {
    if (!mounted || _autoAttempted) return;
    if (!widget.enabled || widget.measured || widget.onRefresh == null) return;
    if (widget.probing) {
      // APP-12：模型侧队列正忙 / 正在测同一组件——重排，不再直接丢这一轮
      //（等待次数有界，避免探测状态异常时定时器自我续命）。
      if (_autoProbeWaits++ < _kAutoProbeMaxWaits) {
        _scheduleAutoProbe(const Duration(milliseconds: 300));
      }
      return;
    }
    _autoAttempted = true;
    _autoProbeAttempts++;
    _autoProbeWaits = 0;
    widget.onRefresh!.call();
  }

  @override
  void didUpdateWidget(covariant ComponentLatencyBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshTick != oldWidget.refreshTick) {
      _pulseController.forward(from: 0.0);
    }
    if (widget.enabled != oldWidget.enabled) {
      _autoAttempted = false;
      _autoProbeAttempts = 0;
      _autoProbeWaits = 0;
      if (widget.enabled) {
        _scheduleAutoProbe();
      } else {
        _autoProbeTimer?.cancel();
      }
    } else if (oldWidget.probing && !widget.probing &&
        !widget.measured && widget.enabled) {
      // APP-12：上一轮探测结束仍未测到（失败或相撞丢结果）→ 重排重试。
      _autoAttempted = false;
      _scheduleAutoProbe(const Duration(milliseconds: 600));
    } else if (oldWidget.measured && !widget.measured && widget.enabled) {
      // 2026-12-21 延迟失效：参数/拓扑变化清掉 measured 后，卡片重新自动测；
      // 否则 measured=false 会停留在“未测量”，旧值虽已丢但不会自愈。
      _autoAttempted = false;
      _autoProbeAttempts = 0;
      _autoProbeWaits = 0;
      _scheduleAutoProbe();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _autoProbeTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    if (!widget.enabled) return const SizedBox.shrink();

    // 确定唯一标准显示模式
    final effMode =
        widget.mode ??
        (widget.probing
            ? LatencyMode.probing
            : (widget.measured
                  ? LatencyMode.measured
                  : (widget.estimated
                        ? LatencyMode.estimated
                        : (widget.latencyMs > 0
                              ? LatencyMode.estimated
                              : LatencyMode.zero))));

    final Color c = LatencyPresenter.colorByMode(
      mode: effMode,
      ms: widget.latencyMs,
      p: p,
    );

    final String text = switch (effMode) {
      LatencyMode.probing => l.libLatProbing,
      LatencyMode.measured => LatencyPresenter.format(widget.latencyMs),
      LatencyMode.estimated => LatencyPresenter.format(widget.latencyMs),
      LatencyMode.zero => LatencyPresenter.format(0.0),
      LatencyMode.unmeasured => l.latUnmeasured,
    };

    final tooltip = switch (effMode) {
      LatencyMode.probing => l.latTipProbing,
      LatencyMode.measured => l.latTipMeasured(text),
      LatencyMode.estimated => l.latTipEstimated(text),
      LatencyMode.zero => l.libLatZeroTip,
      LatencyMode.unmeasured => l.latTipUnmeasured,
    };

    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, _) {
        final pulse = _pulseController.value;
        final glowAlpha = (math.sin(pulse * math.pi) * 0.45).clamp(0.0, 1.0);
        final borderColor = Color.lerp(
          c == p.textDim
              ? p.hairline
              : c.withValues(
                  alpha: effMode == LatencyMode.measured ? 0.55 : 0.35,
                ),
          p.accent,
          glowAlpha,
        )!;

        return Tooltip(
          message: tooltip,
          waitDuration: const Duration(milliseconds: 250),
          child: InkWell(
            onTap: (widget.probing || widget.onRefresh == null)
                ? null
                : () {
                    _pulseController.forward(from: 0.0);
                    widget.onRefresh?.call();
                  },
            borderRadius: BorderRadius.circular(AuraRadius.xs),
            child: AuraTouchTarget(
              child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: c == p.textDim
                    ? p.panel
                    : c.withValues(alpha: 0.08 + glowAlpha * 0.2),
                borderRadius: BorderRadius.circular(AuraRadius.xs),
                border: Border.all(color: borderColor, width: 1.0),
              ),
              child: Text(text, style: monoOf(p, size: 10, color: c)),
              ),
            ),
          ),
        );
      },
    );
  }
}

/* ---- 电平表（L/R dBFS 横条） ---- */

class LevelMeter extends StatelessWidget {
  final ValueListenable<double> level;
  final String label;

  /// R2（2026-10-23）：false = 宿主页离屏（IndexedStack 保活），不订阅
  /// level 通知器——离屏页不随 30fps 数据重建（SDK 实证离屏子节点仍参与
  /// layout）。回页时父级以 active=true 重建，自然恢复订阅。
  final bool active;
  const LevelMeter({
    super.key,
    required this.level,
    required this.label,
    this.active = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Row(
      children: [
        SizedBox(
          width: 14,
          child: Text(label, style: monoOf(p, size: 11, color: p.textDim)),
        ),
        const SizedBox(width: AuraSpace.sm),
        Expanded(
          // 离屏：静态空轨（无 VLB 订阅）；可见：实时订阅。
          child: active
              ? ValueListenableBuilder<double>(
                  valueListenable: level,
                  builder: (_, db, _) {
                    final n = ((db + 60) / 60).clamp(0.0, 1.0);
                    // P0-3：电平表每秒重绘，隔离重绘区（不带累父级）。
                    return RepaintBoundary(
                      child: SizedBox(
                        height: 8,
                        child: CustomPaint(
                          size: const Size(double.infinity, 8),
                          painter: MeterPainter(
                            value: n,
                            track: p.hairline,
                            fill: db > -3 ? p.error : p.accent,
                          ),
                        ),
                      ),
                    );
                  },
                )
              : RepaintBoundary(
                  child: SizedBox(
                    height: 8,
                    child: CustomPaint(
                      size: const Size(double.infinity, 8),
                      painter: MeterPainter(
                        value: 0,
                        track: p.hairline,
                        fill: p.accent,
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class MeterPainter extends CustomPainter {
  final double value;
  final Color track, fill;
  MeterPainter({required this.value, required this.track, required this.fill});

  @override
  void paint(Canvas canvas, Size size) {
    const r = Radius.circular(4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, r),
      Paint()..color = track,
    );
    if (value > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Offset.zero & Size(size.width * value, size.height),
          r,
        ),
        Paint()..color = fill,
      );
    }
    // 刻度：在轨道上打 3 道浅竖线作视觉参照
    final tick = Paint()..color = fill.withValues(alpha: 0.22);
    for (final f in const [0.3, 0.5, 0.7]) {
      canvas.drawRect(
        Rect.fromLTWH(size.width * f, 2, 1, size.height - 4),
        tick,
      );
    }
  }

  @override
  // 必须比 track/fill：主题切换时父级以新 palette 重建出**新 painter 实例**，
  // 但电平值不变——若只比 value，RenderCustomPaint 判定无需重绘，画布残留
  // 旧主题色直到电平值变化（有音频时自愈）或元素重建（切页）。曾表现为主页
  // 电平显示需切页才应用主题。回归测试：theme_switch_regression_test.dart。
  bool shouldRepaint(MeterPainter old) =>
      old.value != value || old.track != track || old.fill != fill;
}

/* ---- 频谱（32 带柱状 + 峰值保持） ---- */

class SpectrumView extends StatelessWidget {
  final ValueListenable<List<double>> spectrum;
  final ValueListenable<List<double>>? peaks;
  final double barGap;
  final bool showGrid;
  final bool gridAccent;

  const SpectrumView({
    super.key,
    required this.spectrum,
    this.peaks,
    this.barGap = 2,
    this.showGrid = true,
    this.gridAccent = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return RepaintBoundary(
      child: CustomPaint(
        painter: _SpectrumPainter(
          spectrum: spectrum,
          peaks: peaks,
          gap: barGap,
          spectrumColor: p.vizSpectrum,
          capperColor: p.text.withValues(alpha: 0.85),
          gridColor: gridAccent ? p.accent.withValues(alpha: 0.10) : p.vizGrid,
          dimColor: p.textDim.withValues(alpha: 0.45),
          showGrid: showGrid,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  /// 最小柱宽（px）。高频带真实跨度极窄，低于此值就成了发丝线。
  static const _minBarWidth = 3.0;

  final ValueListenable<List<double>> spectrum;
  final ValueListenable<List<double>>? peaks;
  final double gap;
  final Color spectrumColor, capperColor, gridColor, dimColor;
  final bool showGrid;

  final Paint _gridPaint = Paint()..strokeWidth = 1;
  final Paint _barPaint = Paint();
  final Paint _capPaint = Paint();
  final Paint _pkPaint = Paint()..strokeWidth = 1.5;

  _SpectrumPainter({
    required this.spectrum,
    required this.peaks,
    required this.gap,
    required this.spectrumColor,
    required this.capperColor,
    required this.gridColor,
    required this.dimColor,
    required this.showGrid,
  }) : super(
         repaint: peaks != null
             ? Listenable.merge([spectrum, peaks])
             : spectrum,
       ) {
    _gridPaint.color = gridColor;
    _barPaint.color = spectrumColor;
    _capPaint.color = capperColor;
    _pkPaint.color = dimColor;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (showGrid) {
      for (var i = 1; i < 4; i++) {
        final y = size.height * i / 4;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), _gridPaint);
      }
      // 竖网格线走与柱体/FreqAxis 同一套显示映射（100/1k/10k 三个十倍频程）。
      for (final hz in const [100.0, 1000.0, 10000.0]) {
        final x = VizBands.displayX(hz) * size.width;
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), _gridPaint);
      }
    }

    final bands = spectrum.value;
    final n = bands.length.clamp(1, VizBands.count);
    final pk = peaks?.value;

    // 等宽槽位：32 条频带各占一个等宽槽，柱宽 = 槽宽 - 间隙，
    // 柱体在槽内居中——柱宽与间距同时统一，不再出现高频间距偏小。
    final slotW = size.width / VizBands.count;
    final bw = math.max(_minBarWidth, slotW - gap).toDouble();

    for (var i = 0; i < n; i++) {
      final v = bands[i].clamp(0.0, 1.0);
      final h = v * size.height;
      final x = i * slotW + (slotW - bw) / 2;
      final radius = Radius.circular(math.min(2.0, bw / 2).toDouble());
      if (h > 0.5) {
        final rect = Rect.fromLTWH(
          x,
          size.height - h,
          bw,
          h,
        );
        canvas.drawRRect(
          RRect.fromRectAndCorners(rect, topLeft: radius, topRight: radius),
          _barPaint,
        );
        // 顶端 2px 亮帽：给柱体一个明确的"读数头"
        if (h > 4) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, size.height - h, bw, 2),
              radius,
            ),
            _capPaint,
          );
        }
      }
      // 峰值保持线
      if (pk != null && i < pk.length && pk[i] > 0.01) {
        final py = size.height - pk[i].clamp(0.0, 1.0) * size.height;
        canvas.drawLine(Offset(x, py), Offset(x + bw, py), _pkPaint);
      }
    }
  }

  @override
  bool shouldRepaint(_SpectrumPainter old) =>
      old.spectrumColor != spectrumColor ||
      old.capperColor != capperColor ||
      old.gridColor != gridColor ||
      old.dimColor != dimColor ||
      old.gap != gap ||
      old.showGrid != showGrid;
}

/// 频谱频率轴：对数额点标签，按 VizBands.displayX 定位，
/// 与柱体/网格线共用同一套等宽频带槽位映射。
class FreqAxis extends StatelessWidget {
  static const _marks = [
    (hz: 60.0, label: '60'),
    (hz: 250.0, label: '250'),
    (hz: 1000.0, label: '1k'),
    (hz: 4000.0, label: '4k'),
    (hz: 16000.0, label: '16k'),
  ];
  const FreqAxis({super.key});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return LayoutBuilder(
      builder: (ctx, box) {
        return SizedBox(
          height: 14,
          child: Stack(
            children: [
              for (final m in _marks)
                Positioned(
                  left: VizBands.displayX(m.hz) * box.maxWidth,
                  child: FractionalTranslation(
                    translation: const Offset(-0.5, 0),
                    child: Text(
                      m.label,
                      style: monoOf(
                        p,
                        size: 10,
                        color: p.textDim.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 让悬停控件独占本次滚轮事件，阻止祖先 Scrollable 同时滚动页面。
/// 必须在 `Listener.onPointerSignal` 的事件派发期间调用。
void consumePointerScroll(PointerScrollEvent event, VoidCallback action) {
  GestureBinding.instance.pointerSignalResolver.register(
    event,
    (_) => action(),
  );
}

/* ---- 滑块刻度 ---- */

/// 计算滑块刻度位置（0..1 归一化）。
///
/// 有显式 divisions 或 step 才返回刻度；无粒度返回空列表。
/// 对数滑块按 step 对应的真实值换算到对数位置；刻度过密时按整数倍抽稀，
/// 最多约 maxTicks 个，避免超大范围滑块绘制上万个小点。
List<double> auraTickPositions({
  required double min,
  required double max,
  int? divisions,
  double? step,
  bool logScale = false,
  int maxTicks = 200,
}) {
  if (!(max > min)) return const [];
  final span = max - min;
  List<double> finish(List<double> out) {
    if (out.isNotEmpty && out.last < 1.0 - 1e-9) out.add(1.0);
    return out;
  }

  if (divisions != null && divisions >= 1) {
    final n = divisions;
    final stride = n > maxTicks ? (n / maxTicks).ceil() : 1;
    return finish([
      for (var i = 0; i <= n; i += stride) i / n,
    ]);
  }
  if (step == null || step <= 0) return const [];
  final totalSteps = (span / step).round();
  if (totalSteps < 1) return const [];
  final stride = totalSteps > maxTicks ? (totalSteps / maxTicks).ceil() : 1;
  final out = <double>[];
  if (logScale && min > 0) {
    final logMin = math.log(min);
    final logSpan = math.log(max) - logMin;
    for (var i = 0; i <= totalSteps; i += stride) {
      final v = (min + i * step).clamp(min, max).toDouble();
      if (v <= 0) continue;
      out.add(((math.log(v) - logMin) / logSpan).clamp(0.0, 1.0));
    }
  } else {
    for (var i = 0; i <= totalSteps; i += stride) {
      final v = (min + i * step).clamp(min, max).toDouble();
      out.add(((v - min) / span).clamp(0.0, 1.0));
    }
  }
  return finish(out);
}

/// 带刻度的滑块轨道：在默认轨道上叠加刻度圆点。
///
/// Flutter 默认在 divisions 过密时会自动隐藏全部刻度；这里由调用方传入
/// 精确的归一化刻度位置，并按最小像素间距抽稀，保证有粒度的滑块始终可见。
class AuraTickSliderTrackShape extends RoundedRectSliderTrackShape {
  final List<double> tickPositions;
  final double minTickSpacing;

  const AuraTickSliderTrackShape({
    required this.tickPositions,
    this.minTickSpacing = 3.0,
  });

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    if (tickPositions.isEmpty) return;
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (rect.width <= 0) return;
    // 主题未显式给刻度色时，不能回退到轨道色（同色会完全看不见）；
    // 按轨道明暗选对比色，保证空间效果等所有带 step 的滑块都能看到粒度。
    Color contrastTick(Color? trackColor, {required bool disabled}) {
      final base = trackColor ?? Colors.white;
      final light = base.computeLuminance() > 0.5;
      final color = light ? Colors.black : Colors.white;
      return color.withValues(alpha: disabled ? 0.28 : 0.55);
    }

    final activeColor = ColorTween(
      begin: sliderTheme.disabledActiveTickMarkColor,
      end: sliderTheme.activeTickMarkColor,
    ).evaluate(enableAnimation) ??
        contrastTick(
          sliderTheme.activeTrackColor,
          disabled: !isEnabled,
        );
    final inactiveColor = ColorTween(
      begin: sliderTheme.disabledInactiveTickMarkColor,
      end: sliderTheme.inactiveTickMarkColor,
    ).evaluate(enableAnimation) ??
        contrastTick(
          sliderTheme.inactiveTrackColor,
          disabled: !isEnabled,
        );
    final activePaint = Paint()..color = activeColor;
    final inactivePaint = Paint()..color = inactiveColor;
    final radius =
        math.max(0.8, (sliderTheme.trackHeight ?? 4) / 4).toDouble();
    final isLtr = textDirection == TextDirection.ltr;
    double? lastX;
    for (final t in tickPositions) {
      final x = rect.left + t.clamp(0.0, 1.0) * rect.width;
      if (lastX != null && (x - lastX).abs() < minTickSpacing) continue;
      lastX = x;
      final active = isLtr ? x <= thumbCenter.dx : x >= thumbCenter.dx;
      context.canvas.drawCircle(
        Offset(x, rect.center.dy),
        radius,
        active ? activePaint : inactivePaint,
      );
    }
  }
}

/* ---- 峰值保持计算器（UI 侧，无引擎负担） ---- */

class PeakHolder {
  final List<double> _peaks = List.filled(32, 0);
  final List<double> _decay = List.filled(32, 0);

  List<double> update(List<double> spectrum) {
    for (var i = 0; i < _peaks.length && i < spectrum.length; i++) {
      final v = spectrum[i];
      if (v >= _peaks[i]) {
        _peaks[i] = v;
        _decay[i] = 0.008; // 每帧下落量
      } else {
        _peaks[i] = (_peaks[i] - _decay[i]).clamp(0.0, 1.0);
        _decay[i] *= 1.15;
      }
    }
    return _peaks;
  }
}

/* ---- 通用选择 Chip（Bass 模式 / 电子管风格 / 过采样档位共用） ---- */

/// 小尺寸单选片：等宽 11px 标签，选中态强调色描边 + 淡底。
/// 由 effects_page._ChoiceChip 迁移，并吸收 interactive_eq._FilterChoice /
/// _BandChip（两处选中底 alpha 0.15/0.18 归一到 0.16，肉眼不可辨），供各卡片复用。
/// 与 AuraChip 的区别：更小（无固定 30 高、无 hover 底），专用于卡片内选项组。
class AuraChoiceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  /// 录制 section（可选）；仅当本控件带 `ValueKey<String>` 时才有意义。
  final String? traceSection;

  /// 引擎参数 id（可选）：参数绑定的选项组传进来，`control.hit` 才带 `param`
  /// 字段，UI→DSP 链路核对据此与 `engine.ack` 对账。
  final String? traceParam;

  const AuraChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.traceSection,
    this.traceParam,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // 录制接入约定见 debug_trace.dart 的 baseControlTraceId：带 key 才自报。
    final traceId = baseControlTraceId(key);
    registerBaseControl(traceId, widget: 'choice');
    return Semantics(
      // UX-LIB-21：选择 chip 语义（按钮+选中态+标签）。
      button: onTap != null,
      selected: selected,
      enabled: onTap != null,
      label: label,
      child: InkWell(
      // 未接 key 才退化为 tap（只留可读 label）；接了 key 的只出 control.hit。
      onTap: onTap == null
          ? null
          : () {
              if (traceId == null) DebugTrace.instance.tap('choice', label);
              baseControlHit(
                traceId,
                context: context,
                widget: 'choice',
                section: traceSection,
                param: traceParam,
                label: label,
              );
              onTap!();
            },
      borderRadius: BorderRadius.circular(AuraRadius.xs),
      // UX-LIB-18：触屏命中盒抬到 44，视觉药丸居中不变。
      child: AuraTouchTarget(
        child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? p.accent.withValues(alpha: 0.16)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(AuraRadius.xs),
          border: Border.all(color: selected ? p.accent : p.hairline),
        ),
        child: Text(
          label,
          style: monoOf(p, size: 11, color: selected ? p.accent : p.textDim),
        ),
        ),
      ),
      ),
    );
  }
}

/// [AuraTracedAction] 回传给 builder 的上报回调；可选 [value] 写进 control.hit。
typedef TracedReport = void Function([Object? value]);

/// 给「回调不带 context」的手写控件（Material 按钮、Checkbox、
/// DropdownButton）补录制。
///
/// 约定见 debug_trace.dart 的 [baseControlTraceId]：[id] 既是录制 id，树上
/// 也要有同源的 `ValueKey`——这里由本包装自己挂（KeyedSubtree），调用方只写
/// 一次 id。builder 拿到的 context 属于紧包控件的 Builder，`findRenderObject()`
/// 就是控件自身的 box，与 `find.byKey(ValueKey(id))` 定位到的是同一个；
/// 操作时先调 [report] 上报几何，再做原来的动作。
///
/// 有 context 的手写控件（InkWell / GestureDetector 作根）不用它，直接在
/// 自己的 build 里上报。
class AuraTracedAction extends StatelessWidget {
  final String id;

  /// 写进 control.hit 的 section：生成器据它决定回放时加载哪一页。
  final String section;

  /// 写进 control.hit 的 widget 字段（默认 button）。
  final String widget;

  /// 写进 control.hit 的 label / value；都没给就不写 value。
  final String? label;
  final Object? value;

  final Widget Function(BuildContext context, TracedReport report) builder;

  const AuraTracedAction({
    super.key,
    required this.id,
    required this.section,
    this.widget = 'button',
    this.label,
    this.value,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    // 构建期登记：包进来的按钮没点过也进覆盖率的分母（与下面的上报同 id、同 kind）。
    registerBaseControl(id, widget: widget);
    return Builder(
      builder: (ctx) => KeyedSubtree(
        key: ValueKey(id),
        child: builder(
          ctx,
          ([Object? hitValue]) => baseControlHit(
            id,
            context: ctx,
            widget: widget,
            section: section,
            label: label,
            value: hitValue ?? value,
          ),
        ),
      ),
    );
  }
}

/* ---- 扫描进度条（C2：Android 风格水平进度） ---- */

/// Android/Material 风格的水平进度条。
/// - total > 0：确定性模式，按 done/total 填充（扫描知道候选总数时用）
/// - total <= 0：不确定模式，一段渐变沿轨道左右扫动（Android 的 indeterminate
///   观感：加速—减速往复），用于「枚举中」「候选数未知」阶段。
///
/// 刻意不用 Material 的 CircularProgressIndicator：扫描是"遍历一批文件"这种
/// 长任务，线性条更能表达"推进感"，也与插件库区块的横向布局一致。
class AuraScanProgress extends StatefulWidget {
  final int done;
  final int total;
  final double height;

  const AuraScanProgress({
    super.key,
    required this.done,
    required this.total,
    this.height = 3,
  });

  @override
  State<AuraScanProgress> createState() => _AuraScanProgressState();
}

class _AuraScanProgressState extends State<AuraScanProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    PlatformAdapters.instance.window.visibleListenable.addListener(
      _syncAnimation,
    );
    _syncAnimation();
  }

  void _syncAnimation() {
    final shouldRun =
        widget.total <= 0 && PlatformAdapters.instance.window.isVisible;
    if (shouldRun) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else if (_ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void didUpdateWidget(covariant AuraScanProgress old) {
    super.didUpdateWidget(old);
    // 从"不知道总数"变成"知道总数"时停掉扫动，切到确定性填充。
    final wasIndeterminate = old.total <= 0;
    final isIndeterminate = widget.total <= 0;
    if (wasIndeterminate && !isIndeterminate) {
      _ctrl.stop();
      _ctrl.value = 0;
    } else if (!wasIndeterminate && isIndeterminate) {
      _syncAnimation();
    }
  }

  @override
  void dispose() {
    PlatformAdapters.instance.window.visibleListenable.removeListener(
      _syncAnimation,
    );
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final trackColor = p.hairline;
    final gradient = LinearGradient(
      colors: [
        p.accent.withValues(alpha: 0.15),
        p.accent,
        p.accent.withValues(alpha: 0.15),
      ],
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.height / 2),
      child: SizedBox(
        height: widget.height,
        child: Stack(
          children: [
            Container(color: trackColor),
            if (widget.total > 0)
              // 确定性：填充已处理比例（clamp 防 done>total 的越界观感）。
              // 用 TweenAnimationBuilder 让推进是"滑动"而非"跳变"。
              TweenAnimationBuilder<double>(
                tween: Tween<double>(
                  begin: (widget.done / widget.total).clamp(0.0, 1.0),
                  end: (widget.done / widget.total).clamp(0.0, 1.0),
                ),
                duration: const Duration(milliseconds: 180),
                builder: (context, frac, _) {
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      return Stack(
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: constraints.maxWidth * frac,
                            child: DecoratedBox(
                              decoration: BoxDecoration(gradient: gradient),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              )
            else
              // 不确定：一段宽度 35% 的渐变沿轨道扫动（ease-in-out 往复）
              AnimatedBuilder(
                animation: _ctrl,
                builder: (context, _) {
                  final t = Curves.easeInOut.transform(_ctrl.value);
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      final segW = constraints.maxWidth * 0.35;
                      final left = -segW + t * (constraints.maxWidth + segW);
                      return Stack(
                        children: [
                          Positioned(
                            left: left,
                            width: segW,
                            top: 0,
                            bottom: 0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(gradient: gradient),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

/* ---- i18n 便捷入口（生成类：AppLocalizations） ---- */

// l10nOf 已上移至 core/ui_helpers.dart（下方 export 保持既有调用方零改动）。

/* ---- VB 总线命名（设置页 VB 总线区与插件页 VB 插件处理区共用） ----
 * SDK BUFFER_OUT 布局：每条总线 8 通道 = 泵的 1 组（g0 起）。
 * Potato: A1-A5/B1-B3；Banana: A1-A3/B1-B2；Standard: A1-A2/B1。 */
List<String> vbBusNames(int edition) {
  switch (edition) {
    case 1:
      return const ['A1/A2', 'B1'];
    case 2:
      return const ['A1', 'A2', 'A3', 'B1', 'B2'];
    default:
      return const ['A1', 'A2', 'A3', 'A4', 'A5', 'B1', 'B2', 'B3'];
  }
}
