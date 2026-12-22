/*
 * chain_order_card.dart — 处理顺序卡片组件
 * 1. 卡片命名：「处理顺序」（去过度修饰）
 * 2. 拖拽自动应用：移动节点顺序即刻实时同步下发引擎，无需手动点击「应用」
 * 3. 智能重置：仅在当前顺序偏离默认顺序时显现「恢复默认」按钮，默认顺序下自动隐藏
 * 4. 全链路 20 级节点逐级独立实时双声道微型电平表与旁路控制（2026-12-18 起含 deesser）
 * 5. 内嵌科幻全局信号流全景展开面板
 */

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/debug/debug_trace.dart';
import '../../core/design.dart';
import '../../core/effect_registry.dart';
import '../../core/nav.dart';
import '../../core/ui_helpers.dart';
import '../../core/state.dart';
import '../../core/theme.dart';
import '../../engine/auradsp_ffi.dart' show kVizChannelMax;
import '../../ui/widgets.dart';
import '../../ui/wheel_scroll.dart';
import '../chain_page.dart';
import '../effects_page.dart' show kEffectCategories;
import 'chain_scifi_flow_panel.dart';

/// 处理顺序管理卡片
class ChainOrderCard extends StatefulWidget {
  final AppModel model;

  /// 行右侧箭头 → 实际切页。IndexedStack 由 AppShell 的 `_page` 驱动，
  /// 只改 `model.visiblePage` 不会换页；独立使用（测试/嵌入）时为空，
  /// 届时退化为只同步语义页。
  final void Function(AppPage page)? onOpenPage;

  const ChainOrderCard({super.key, required this.model, this.onOpenPage});

  @override
  State<ChainOrderCard> createState() => _ChainOrderCardState();
}

class _ChainOrderCardState extends State<ChainOrderCard> {
  final ScrollController _chainScrollCtrl = ScrollController();
  late List<String> _order;

  // L-34（2026-12-22）：触屏重排时列表本身禁用滚动，改为拖拽靠近视口
  // 上下边缘时自动滚动**页面** Scrollable，避免 20 行长列表只能反复短拖。
  Timer? _edgeScrollTimer;
  ScrollPosition? _pageScrollPos;
  double? _lastPointerY;
  bool _reorderDragging = false;

  /// RV22-APP-39：拖拽指针 id——第二根手指的抬起/移动不得停掉或
  /// 劫持第一根手指的边缘自动滚动。
  int? _dragPointerId;

  /// 已同步的模型 graphOrder 原串：区分「自家下发的改序」（不回灌）
  /// 与「外部改序」（预设/会话/事件回填，必须重同步本地序）。
  String? _lastSyncedRaw;
  bool? _lastDiscreteMc;

  @override
  void initState() {
    super.initState();
    _initOrderFromModel();
    widget.model.addListener(_onModelChanged);
  }

  bool get _discreteMc => widget.model.channelsMode == 1;

  List<String> get _defaultOrder =>
      _discreteMc ? kTrueChainMcOrder : kTrueChainDefaultOrder;

  static const double _kEdgeScrollZone = 72.0;
  static const double _kEdgeScrollMaxStep = 10.0;

  void _onReorderStart(int _) {
    _reorderDragging = true;
    // RV22-APP-39：边缘自动滚动是触屏专用（桌面列表定高内滚，
    // 外部 jumpTo 页面只会让落点与指针错位）。
    if (!context.usesTouchInput) return;
    _pageScrollPos = Scrollable.maybeOf(context)?.position;
    _startEdgeAutoScroll();
  }

  void _onReorderEnd(int _) => _stopEdgeAutoScroll();

  void _startEdgeAutoScroll() {
    _edgeScrollTimer?.cancel();
    _edgeScrollTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) {
        if (!mounted || !_reorderDragging || !context.usesTouchInput) {
          _stopEdgeAutoScroll();
          return;
        }
        final pos = _pageScrollPos;
        final y = _lastPointerY;
        if (pos == null || y == null || !pos.hasContentDimensions) return;
        final height = MediaQuery.sizeOf(context).height;
        double delta = 0;
        if (y < _kEdgeScrollZone) {
          delta = -(1.0 - y / _kEdgeScrollZone) * _kEdgeScrollMaxStep;
        } else if (y > height - _kEdgeScrollZone) {
          final over = y - (height - _kEdgeScrollZone);
          delta = (over / _kEdgeScrollZone).clamp(0.0, 1.0) *
              _kEdgeScrollMaxStep;
        }
        if (delta.abs() < 0.5) return;
        final next = (pos.pixels + delta)
            .clamp(pos.minScrollExtent, pos.maxScrollExtent);
        if (next != pos.pixels) pos.jumpTo(next);
      },
    );
  }

  void _stopEdgeAutoScroll() {
    _reorderDragging = false;
    _edgeScrollTimer?.cancel();
    _edgeScrollTimer = null;
    _pageScrollPos = null;
    _dragPointerId = null;
    _lastPointerY = null;
  }

  void _onPointerDown(PointerDownEvent e) {
    // 已有拖拽指针时，后落下的手指不接管跟踪。
    if (_dragPointerId != null) return;
    _dragPointerId = e.pointer;
    _lastPointerY = e.position.dy;
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (e.pointer != _dragPointerId) return;
    _lastPointerY = e.position.dy;
  }

  void _onPointerEnd(PointerEvent e) {
    if (e.pointer != _dragPointerId) return;
    _stopEdgeAutoScroll();
  }

  /// 展示序恒为当前拓扑的引擎真序；离散 MC 不使用 graph.order。
  void _initOrderFromModel() {
    _lastSyncedRaw = widget.model.graphOrder;
    _lastDiscreteMc = _discreteMc;
    _order = trueChainOrderFrom(
      widget.model.graphOrder,
      discreteMc: _discreteMc,
    );
  }

  void _onModelChanged() {
    final discreteMc = _discreteMc;
    if (widget.model.graphOrder == _lastSyncedRaw &&
        discreteMc == _lastDiscreteMc) {
      return;
    }
    setState(_initOrderFromModel);
  }

  /// 检查当前排序是否偏离系统默认排序（以真序默认值为准）
  bool get _isNonDefaultOrder {
    final defaults = _defaultOrder;
    if (_order.length != defaults.length) return true;
    for (var i = 0; i < _order.length; i++) {
      if (_order[i] != defaults[i]) return true;
    }
    return false;
  }

  /// 自动应用新顺序
  void _applyOrder() {
    final fullOrder = '${_order.join(',')},output';
    _lastSyncedRaw = fullOrder;
    widget.model.setGraphOrder(fullOrder);
  }

  /// 恢复默认顺序
  void _resetToDefault() {
    setState(() {
      _order = List<String>.from(_defaultOrder);
      if (!_discreteMc) _applyOrder();
    });
  }

  void _navigateToStage(String id) {
    final mappedId = switch (id) {
      'output' => 'post',
      'bassmono' || 'shelf' => 'bass_shaping',
      _ => id,
    };
    for (final entry in kEffectCategories.entries) {
      if (entry.value.contains(mappedId)) {
        widget.model.setEffectsCategory(entry.key);
        _openPage(AppPage.effects);
        return;
      }
    }
    // liveprog 不挂效果卡（编辑器是独立页），没有分类可切，直达脚本页。
    if (mappedId == 'liveprog') _openPage(AppPage.liveprog);
  }

  /// 有外壳回调时真正切页；否则至少同步语义页（独立嵌入场景）。
  void _openPage(AppPage page) {
    final open = widget.onOpenPage;
    if (open != null) {
      open(page);
    } else {
      widget.model.visiblePage.value = page;
    }
  }

  @override
  void dispose() {
    _edgeScrollTimer?.cancel();
    _edgeScrollTimer = null;
    widget.model.removeListener(_onModelChanged);
    _chainScrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final compactRow = MediaQuery.sizeOf(context).width < 380;
    // UX-SHELL-29：360 档电平表让位保名称（阈值 340→400）。
    final hideRowMeters = MediaQuery.sizeOf(context).width < 400;

    return SectionCard(
      title: l.chainOrderTitle, // 「处理顺序」
      keepCompactTrailingInline: true,
      // [用户裁定 2026-11-30] 移除卡片下的操作说明小字。
      trailing: Wrap(
        spacing: AuraSpace.xs,
        children: [
          // 仅在非默认顺序下才显示复位图标；拖动即刻自动应用。
          // UX-SHELL-16：离散 MC 下复位不下发引擎，是假动作——隐藏。
          if (_isNonDefaultOrder && !_discreteMc)
            IconButton(
              icon: const Icon(Icons.restart_alt_rounded, size: 17),
              tooltip: l.chainReset,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints(
                minWidth: context.touchTargetAtLeast(32, 48),
                minHeight: context.touchTargetAtLeast(32, 48),
              ),
              color: p.textDim,
              onPressed: _resetToDefault,
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // UX-SHELL-21：触屏下列表全高展开随页滚动，不形成内滚陷阱；
          // 桌面指针保留定高内滚。
          SizedBox(
            height: context.usesTouchInput
                ? null
                : (54.0 * _order.length + 8).clamp(
                    0.0,
                    (MediaQuery.sizeOf(context).height * 0.6)
                        .clamp(320.0, 900.0),
                  ),
            child: ScrollTrap(
              child: Scrollbar(
                controller: _chainScrollCtrl,
                // 滚动时出现、停手延时淡出（系统原控件行为），不再常显。
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: _onPointerDown,
                  onPointerMove: _onPointerMove,
                  onPointerUp: _onPointerEnd,
                  onPointerCancel: _onPointerEnd,
                  child: ReorderableListView.builder(
                  scrollController: _chainScrollCtrl,
                  shrinkWrap: context.usesTouchInput,
                  physics: context.usesTouchInput
                      ? const NeverScrollableScrollPhysics()
                      : const AuraListScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: _order.length,
                  // ignore: deprecated_member_use
                  onReorder: (oldI, newI) {
                    if (_discreteMc) {
                      return;
                    }
                    setState(() {
                      if (newI > oldI) newI -= 1;
                      final item = _order.removeAt(oldI);
                      _order.insert(newI, item);
                      // 第七轮 S1：落点只决定 vendor 段内的相对名次——
                      // 随即按真序重新拼合（钉死级恒居其位），列表序与
                      // 引擎执行序不再背离。拖到钉死级之前/之后等价于
                      // 成为 vendor 段的首/末位。
                      _order = composeTrueChainOrder(
                        vendorSubsequenceOf(_order),
                      );
                      // 用户移动顺序即刻自动应用，无需手动确认
                      _applyOrder();
                    });
                  },
                  onReorderStart: _onReorderStart,
                  onReorderEnd: _onReorderEnd,
                  proxyDecorator: (child, index, anim) => AnimatedBuilder(
                    animation: anim,
                    builder: (_, c) => Material(
                      color: p.accent.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AuraRadius.md),
                      child: c,
                    ),
                    child: child,
                  ),
                  itemBuilder: (ctx, i) {
                    final id = _order[i];
                    final meta = kStageMeta.firstWhere(
                      (s) => s.id == id,
                      orElse: () => (id: id, exposed: false),
                    );
                    final isEnabled = widget.model.isStageEnabled(id);

                    // 第七轮 S1：钉死级（引擎内位置固定）不给拖柄、示锁形；
                    // 只有 vendor 级可拖动调序。
                    final pinned = isChainPinnedStage(
                      id,
                      discreteMc: _discreteMc,
                    );
                    final row = Container(
                      key: pinned ? ValueKey(id) : null,
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: EdgeInsets.symmetric(
                        horizontal: compactRow
                            ? AuraSpace.sm
                            : AuraSpace.md + 2,
                        vertical: AuraSpace.sm + 1,
                      ),
                      decoration: BoxDecoration(
                        color: isEnabled
                            ? p.panel
                            : p.panel.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(AuraRadius.md),
                        border: Border.all(
                          color: isEnabled
                              ? p.hairline
                              : p.hairline.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Row(
                        children: [
                          pinned
                              ? Tooltip(
                                  message: l.shellChainPinned,
                                  child: SizedBox(
                                    width: context.touchTargetAtLeast(32),
                                    height: context.touchTargetAtLeast(40),
                                    child: Icon(
                                      Icons.lock_outline_rounded,
                                      size: 15,
                                      color: p.textDim,
                                    ),
                                  ),
                                )
                              : SizedBox(
                                  width: context.touchTargetAtLeast(32),
                                  height: context.touchTargetAtLeast(40),
                                  child: ReorderableDragStartListener(
                                    index: i,
                                    child: Icon(
                                      Icons.drag_indicator_rounded,
                                      size: 16,
                                      color: p.textDim,
                                    ),
                                  ),
                                ),
                          const SizedBox(width: AuraSpace.sm),
                          Container(
                            width: 24,
                            alignment: Alignment.center,
                            child: Text(
                              '${i + 1}',
                              style: monoOf(
                                p,
                                size: 11.5,
                                color: isEnabled ? p.accent : p.textDim,
                              ),
                            ),
                          ),
                          const SizedBox(width: AuraSpace.sm + 2),
                          // P3：舞台名 + 分类标记合成一个弹性组。窄屏下先截断
                          // 名称、再截断分类，右侧旁路/电平/箭头始终可达。
                          Expanded(
                            child: InkWell(
                              onTap: () => _navigateToStage(id),
                              child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    stageLabelOf(l10nOf(ctx), id),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: isEnabled
                                          ? p.text
                                          : p.textDim.withValues(alpha: 0.8),
                                    ),
                                  ),
                                ),
                                if (!compactRow) ...[
                                  const SizedBox(width: AuraSpace.sm),
                                  // 分类方框标记
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.accent.withValues(alpha: 0.08),
                                        borderRadius: BorderRadius.circular(
                                          AuraRadius.xs,
                                        ),
                                        border: Border.all(
                                          color: p.accent.withValues(
                                            alpha: 0.35,
                                          ),
                                          width: 1.0,
                                        ),
                                      ),
                                      child: Text(
                                        stageCategoryLabelOf(ctx, id),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: monoOf(
                                          p,
                                          size: 10,
                                          color: isEnabled
                                              ? p.accent
                                              : p.textDim,
                                        ).copyWith(fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                              ),
                            ),
                          ),

                          // 节点旁路 / 启用胶囊
                          if (meta.exposed) ...[
                            _StageBypassPill(
                              stageId: id,
                              isEnabled: isEnabled,
                              onTap: () => widget.model.toggleStage(id),
                            ),
                            const SizedBox(width: AuraSpace.md),
                          ] else ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: p.panelRaised,
                                borderRadius: BorderRadius.circular(
                                  AuraRadius.xs,
                                ),
                                border: Border.all(color: p.hairline),
                              ),
                              child: Text(
                                l10nOf(context).chainReserved,
                                style: captionOf(p),
                              ),
                            ),
                            const SizedBox(width: AuraSpace.md),
                          ],

                          // 极窄屏优先保留名称和旁路命中区，隐藏非交互电平表。
                          if (!hideRowMeters) ...[
                            _StageStereoMeter(
                              meterIndex: widget.model.stageMeterIndex(id),
                              isEnabled: isEnabled,
                              model: widget.model,
                            ),
                            const SizedBox(width: AuraSpace.sm),
                          ],
                          Tooltip(
                            message: l.shellChainOpenStage,
                            child: Builder(
                            builder: (chevronContext) => InkWell(
                              key: ValueKey<String>('chain.open.$id'),
                              borderRadius: BorderRadius.circular(
                                AuraRadius.xs,
                              ),
                              onTap: () {
                                DebugTrace.instance.controlHit(
                                  'chain.open.$id',
                                  context: chevronContext,
                                  widget: 'chevron',
                                  section: 'chain',
                                  label: id,
                                );
                                _navigateToStage(id);
                              },
                              child: SizedBox(
                                width: context.touchTargetAtLeast(20),
                                height: context.touchTargetAtLeast(24),
                                child: Center(
                                  child: Icon(
                                    Icons.chevron_right_rounded,
                                    size: 16,
                                    color: p.textDim.withValues(alpha: 0.6),
                                  ),
                                ),
                              ),
                            ),
                            ),
                          ),
                        ],
                      ),
                    );
                    return KeyedSubtree(key: ValueKey(id), child: row);
                  },
                ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AuraSpace.md),
          // 科幻全局信号流全景面板
          ChainScifiFlowPanel(order: _order, model: widget.model),
        ],
      ),
    );
  }
}

/// 节点旁路切换胶囊按钮
class _StageBypassPill extends StatelessWidget {
  final bool isEnabled;
  final VoidCallback onTap;

  /// 所属阶段 id：几何上报要按阶段区分，否则录制里只有「某个胶囊」。
  final String stageId;

  const _StageBypassPill({
    required this.isEnabled,
    required this.onTap,
    required this.stageId,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);

    return InkWell(
      key: ValueKey('chain.stage.$stageId.bypass'),
      borderRadius: BorderRadius.circular(AuraRadius.xs),
      onTap: () {
        // 用本胶囊自己的 context：外层 Stage 行的 context 会把整行
        // （名称、电平表、展开箭头）的矩形当成点击目标。
        DebugTrace.instance.controlHit(
          'chain.stage.$stageId.bypass',
          context: context,
          widget: 'bypassPill',
          section: 'chain',
          label: stageId,
          value: !isEnabled,
        );
        onTap();
      },
      // R7-b：触屏命中盒 44，胶囊视觉不变（InkWell 在外侧才能吃到外圈点击）。
      child: AuraTouchTarget(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: isEnabled ? p.accent.withValues(alpha: 0.12) : p.panelRaised,
            borderRadius: BorderRadius.circular(AuraRadius.xs),
            border: Border.all(
              color: isEnabled ? p.accent.withValues(alpha: 0.45) : p.hairline,
              width: 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 5.5,
                height: 5.5,
                decoration: BoxDecoration(
                  color: isEnabled
                      ? p.accent
                      : p.textDim.withValues(alpha: 0.4),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                isEnabled ? l.plugActive : l.chainBypass,
                style: monoOf(
                  p,
                  size: 10.5,
                  color: isEnabled ? p.accent : p.textDim,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [M3.5-c] 硬件乐器合成器风格分段 LED 点阵电平表（一列灯一个声道，支持多通道扩展）
class _StageStereoMeter extends StatelessWidget {
  /// vendor 链位置（0..11）；自研 stage 为 -1（引擎无逐级电平，不画表）。
  final int meterIndex;
  final bool isEnabled;
  final AppModel model;

  const _StageStereoMeter({
    required this.meterIndex,
    required this.isEnabled,
    required this.model,
  });

  @override
  Widget build(BuildContext context) {
    // 未知或非法 stage 索引：不画表
    if (meterIndex < 0) return const SizedBox.shrink();
    final p = paletteOf(context);

    return ValueListenableBuilder<AppPage>(
      valueListenable: model.visiblePage,
      builder: (ctx, page, _) {
        if (page != AppPage.chain) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: Listenable.merge([
            model.stageLevelsL,
            model.stageLevelsR,
            model.vizChannelCount,
            model.vizChannelLevels,
            model.vizStageChLevels,
          ]),
          builder: (ctx, _) {
            final levelsL = model.stageLevelsL.value;
            final levelsR = model.stageLevelsR.value;
            final chCount = model.vizChannelCount.value;

            final List<double> columns;
            if (chCount > 2) {
              final grid = model.vizStageChLevels.value;
              final dbL = (meterIndex >= 0 && meterIndex < levelsL.length)
                  ? levelsL[meterIndex]
                  : -120.0;
              final dbR = (meterIndex >= 0 && meterIndex < levelsR.length)
                  ? levelsR[meterIndex]
                  : -120.0;
              // 节点作用域：矩阵模式下节点链是立体声（仅 FL/FR），其余声道
              // 属总线输出口径。禁止在 -120 时借用输出 chLevels —— 那会把
              // 立体声节点画成 8 柱（违反 Phase B G5 诚实显示）。
              final activeCh = model.channelsMode == 0 ? 2 : chCount;

              columns = List<double>.generate(8, (c) {
                if (c >= activeCh) return -120.0; // 作用域外：非活跃态（不涂亮）
                if (c == 0) return dbL;
                if (c == 1) return dbR;
                final idx = meterIndex * kVizChannelMax + c;
                if (idx >= 0 && idx < grid.length && grid[idx] > -119.0) {
                  return grid[idx];
                }
                return -120.0;
              });
            } else {
              final dbL = (meterIndex >= 0 && meterIndex < levelsL.length)
                  ? levelsL[meterIndex]
                  : -120.0;
              final dbR = (meterIndex >= 0 && meterIndex < levelsR.length)
                  ? levelsR[meterIndex]
                  : -120.0;
              columns = [dbL, dbR];
            }

            return _SynthLedLadderMeter(
              channelsDb: columns,
              isEnabled: isEnabled,
              palette: p,
            );
          },
        );
      },
    );
  }
}

/// 合成器分段 LED 阶梯电平表容器组件
class _SynthLedLadderMeter extends StatelessWidget {
  final List<double> channelsDb;
  final bool isEnabled;
  final AuraPalette palette;

  const _SynthLedLadderMeter({
    required this.channelsDb,
    required this.isEnabled,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final chCount = channelsDb.length;
    final safeCount = chCount > 0 ? chCount : 2;
    const colW = 4.0;
    const colGap = 2.5;
    const totalH = 30.0;
    final totalW = (safeCount * colW) + ((safeCount - 1) * colGap) + 6.0;

    return Container(
      width: totalW,
      height: totalH,
      padding: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 2.0),
      decoration: BoxDecoration(
        color: palette.bg.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: palette.hairline.withValues(alpha: 0.5),
          width: 0.8,
        ),
      ),
      child: CustomPaint(
        size: Size(totalW - 6.0, totalH - 4.0),
        painter: _SynthLedPainter(
          channelsDb: channelsDb,
          isEnabled: isEnabled,
          palette: palette,
        ),
      ),
    );
  }
}

/// 合成器分段 LED 自底向上点阵绘制器
class _SynthLedPainter extends CustomPainter {
  final List<double> channelsDb;
  final bool isEnabled;
  final AuraPalette palette;

  static const int kSegments = 8; // 8 级垂直分段 LED 灯珠

  static final Paint _greenLitPaint = Paint()
    ..color = const Color(0xFF10B981)
    ..style = PaintingStyle.fill;
  static final Paint _amberLitPaint = Paint()
    ..color = const Color(0xFFF59E0B)
    ..style = PaintingStyle.fill;
  static final Paint _redLitPaint = Paint()
    ..color = const Color(0xFFEF4444)
    ..style = PaintingStyle.fill;

  static final Paint _greenOffPaint = Paint()
    ..color = const Color(0xFF10B981).withValues(alpha: 0.12)
    ..style = PaintingStyle.fill;
  static final Paint _amberOffPaint = Paint()
    ..color = const Color(0xFFF59E0B).withValues(alpha: 0.12)
    ..style = PaintingStyle.fill;
  static final Paint _redOffPaint = Paint()
    ..color = const Color(0xFFEF4444).withValues(alpha: 0.12)
    ..style = PaintingStyle.fill;
  static final Paint _disabledOffPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.08)
    ..style = PaintingStyle.fill;

  _SynthLedPainter({
    required this.channelsDb,
    required this.isEnabled,
    required this.palette,
  });

  static double _norm(double db) {
    if (db.isNaN || db.isInfinite || db <= -60.0) return 0.0;
    if (db >= 0.0) return 1.0;
    return ((db + 60.0) / 60.0).clamp(0.0, 1.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final chCount = channelsDb.length;
    if (chCount == 0 || size.height <= 0 || size.width <= 0) return;

    final colW = 4.0;
    final colGap = 2.5;
    final segH = (size.height - (kSegments - 1) * 1.5) / kSegments;

    for (var c = 0; c < chCount; c++) {
      final db = channelsDb[c];
      final normVal = _norm(db);
      final litCount = isEnabled
          ? (normVal * kSegments).round().clamp(0, kSegments)
          : 0;
      final colLeft = c * (colW + colGap);

      for (var s = 0; s < kSegments; s++) {
        final segBottom = size.height - s * (segH + 1.5);
        final segTop = segBottom - segH;
        final isLit = s < litCount;

        final Paint segPaint;
        if (isLit) {
          if (s >= 7) {
            segPaint = _redLitPaint;
          } else if (s >= 5) {
            segPaint = _amberLitPaint;
          } else {
            segPaint = _greenLitPaint;
          }
        } else {
          if (!isEnabled) {
            segPaint = _disabledOffPaint;
          } else if (s >= 7) {
            segPaint = _redOffPaint;
          } else if (s >= 5) {
            segPaint = _amberOffPaint;
          } else {
            segPaint = _greenOffPaint;
          }
        }

        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(colLeft, segTop, colW, segH),
          const Radius.circular(0.8),
        );
        canvas.drawRRect(rect, segPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SynthLedPainter old) {
    if (old.isEnabled != isEnabled || old.palette != palette) return true;
    if (old.channelsDb.length != channelsDb.length) return true;
    for (var i = 0; i < channelsDb.length; i++) {
      if (old.channelsDb[i] != channelsDb[i]) return true;
    }
    return false;
  }
}
