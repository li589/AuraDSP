import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../../core/design.dart';
import '../../../../core/theme.dart';
import '../../../../core/ui_helpers.dart';
import '../../../../platform/platform_profile.dart';
import '../models/lyric_models.dart';

/// Immersive synchronized lyrics viewer with smooth spring-physics scrolling.
///
/// 2026-10-31 修订：
/// - 当前行离开可视区时自动归位（手动滚动松手后也会延迟回到当前行）；
/// - 浅色主题提升非当前行对比度（此前 textDim 低透明度在米色底上接近不可读）；
/// - 滚动条只在鼠标悬停右侧边条时出现并可拖动，滚动时不再闪现。
class LyricView extends StatefulWidget {
  final LyricDocument document;
  final int activeIndex;
  final bool showTranslation;

  /// 舞台光标自动隐藏期间关闭 hover 态（定位圆标/行高亮），避免歌词滚动
  /// 经过静止鼠标时在不同行上反复显示 hover 反馈。
  final bool hoverEnabled;
  final ValueChanged<int>? onLineTap;

  /// 悬停行右侧“校准”入口：点击后把该行对齐到当前播放位置
  final ValueChanged<int>? onLineCalibrate;

  const LyricView({
    super.key,
    required this.document,
    required this.activeIndex,
    this.showTranslation = true,
    this.hoverEnabled = true,
    this.onLineTap,
    this.onLineCalibrate,
  });

  @override
  State<LyricView> createState() => _LyricViewState();
}

class _LyricViewState extends State<LyricView> {
  final ScrollController _scrollController = ScrollController();
  final List<GlobalKey> _lineKeys = [];
  int? _pendingScrollIndex;

  /// 已知行锚点：index → getOffsetToReveal(0.45) 偏移。
  /// ListView 是惰性构建的，滚远后当前行的 element 可能不存在，
  /// 此时用最近已知锚点 + 平均行高估算目标位置（滚过去后再精确校正）。
  final Map<int, double> _knownOffsets = {};

  bool _userDragging = false;

  /// UX-VIZ-17：用户滚离当前行后的「浏览」态。不再 900ms 自动拉回，
  /// 改显示「回到当前行」按钮；浏览期间切行也不强行拽回。
  bool _browsing = false;

  /// 用户最近一次触摸/点击/滚动活动：触屏下用于显示行右侧定位圆标，
  /// 一段时间无操作自动隐藏（Android 实报常驻不隐藏）。
  bool _userActive = false;
  Timer? _userActiveTimer;
  static const Duration _userActiveHold = Duration(seconds: 2);

  /// 用户主动滚动/拖动/触摸滑动时短暂显示纵向滚动条；
  /// 歌词自动滚动（animateTo）不触发，避免每次切行都闪滚动条。
  bool _userScrollVisible = false;
  Timer? _userScrollTimer;
  static const Duration _userScrollHold = Duration(milliseconds: 900);

  /// 右侧滚动条条带 hover 态（仅此时显示/可拖）
  bool _barHovered = false;

  void _markUserActive() {
    _userActiveTimer?.cancel();
    _userActiveTimer = Timer(_userActiveHold, () {
      if (!mounted) return;
      if (_userActive) setState(() => _userActive = false);
    });
    if (!_userActive && mounted) setState(() => _userActive = true);
  }

  void _markUserScrollVisible() {
    _userScrollTimer?.cancel();
    _userScrollTimer = Timer(_userScrollHold, () {
      if (!mounted) return;
      if (_userScrollVisible) setState(() => _userScrollVisible = false);
    });
    if (!_userScrollVisible && mounted) {
      setState(() => _userScrollVisible = true);
    }
  }

  @override
  void initState() {
    super.initState();
    _rebuildKeys();
  }

  @override
  void didUpdateWidget(LyricView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final docChanged = widget.document.lines.length != _lineKeys.length;
    if (docChanged) {
      _rebuildKeys();
    }
    if (docChanged) {
      _browsing = false;
      _scheduleScrollToActiveLine(force: true);
    } else if (widget.activeIndex != oldWidget.activeIndex &&
        widget.activeIndex >= 0) {
      if (_browsing && !_isActiveLineVisible()) {
        // 浏览中且当前行不在视口：不拽回，只保持按钮可见。
        if (mounted) setState(() {});
      } else {
        _browsing = false;
        _scheduleScrollToActiveLine(force: true);
      }
    }
  }

  void _rebuildKeys() {
    _lineKeys.clear();
    _knownOffsets.clear();
    for (var i = 0; i < widget.document.lines.length; i++) {
      _lineKeys.add(GlobalKey());
    }
  }

  /// 在布局完成后检查当前行位置，且同一目标行只排队一次，
  /// 避免在 build 阶段滚动、也避免高频行切换时叠加多条滚动动画。
  void _scheduleScrollToActiveLine({bool force = false}) {
    final idx = widget.activeIndex;
    if (idx < 0 || idx >= _lineKeys.length) return;
    if (!force && _pendingScrollIndex == idx) return;
    _pendingScrollIndex = idx;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pendingScrollIndex = null;
      _ensureActiveVisible(force: force);
    });
  }

  /// 记录当前所有已构建行的锚点偏移（低频、仅在滚动结束时调用）。
  void _recordKnownOffsets() {
    for (var i = 0; i < _lineKeys.length; i++) {
      final offset = _offsetOfLine(i);
      if (offset != null) _knownOffsets[i] = offset;
    }
  }

  /// 单行的精确目标偏移；该行未被构建（滚太远）时返回 null。
  double? _offsetOfLine(int idx) {
    if (idx < 0 || idx >= _lineKeys.length) return null;
    final currentContext = _lineKeys[idx].currentContext;
    if (currentContext == null) return null;
    final box = currentContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    try {
      return RenderAbstractViewport.of(box).getOffsetToReveal(box, 0.45).offset;
    } catch (e) {
      // swallow: 布局尚未就绪/无视口祖先时查询不可用，等待下一帧即可
      return null;
    }
  }

  /// 当前行的目标偏移：优先精确值；行未被构建时用最近锚点 + 平均行高估算。
  double? _activeLineTargetOffset() {
    final idx = widget.activeIndex;
    if (idx < 0 || idx >= _lineKeys.length) return null;

    final exact = _offsetOfLine(idx);
    if (exact != null) {
      _knownOffsets[idx] = exact;
      return exact;
    }
    if (!_scrollController.hasClients) return null;

    // 1. 有已知锚点：取最近的一行，按相邻锚点差值估计每行高度。
    if (_knownOffsets.isNotEmpty) {
      int nearest = -1;
      var best = double.infinity;
      for (final k in _knownOffsets.keys) {
        final d = (k - idx).abs().toDouble();
        if (d < best) {
          best = d;
          nearest = k;
        }
      }
      if (nearest >= 0) {
        final keys = _knownOffsets.keys.toList()..sort();
        var perLine = 36.0;
        if (keys.length >= 2) {
          final a = keys.first;
          final b = keys.last;
          final span = (b - a).abs();
          if (span > 0) {
            perLine = ((_knownOffsets[b]! - _knownOffsets[a]!) / span).abs();
          }
        }
        if (perLine < 12 || perLine > 160 || !perLine.isFinite) perLine = 36.0;
        return _knownOffsets[nearest]! + (idx - nearest) * perLine;
      }
    }

    // 2. 完全无锚点（首次即滚很远）：按索引比例映射到可滚动范围。
    final pos = _scrollController.position;
    final max = pos.maxScrollExtent;
    if (!max.isFinite || max <= 0 || _lineKeys.length <= 1) return null;
    return max * (idx / (_lineKeys.length - 1));
  }

  /// 当前行是否完整处于视口内（未构建 = 不可见）。用于区分
  /// 「用户滚走、当前行离开可视区」（该归位）与「用户停在仍能看到
  /// 当前行的位置」（不打扰）。
  bool _isActiveLineVisible() {
    final idx = widget.activeIndex;
    if (idx < 0 || idx >= _lineKeys.length) return false;
    final currentContext = _lineKeys[idx].currentContext;
    if (currentContext == null) return false;
    final box = currentContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    if (!_scrollController.hasClients) return false;
    final viewport = _scrollController.position.context.storageContext
        .findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return false;
    final lineRect = box.localToGlobal(Offset.zero) & box.size;
    final viewRect = viewport.localToGlobal(Offset.zero) & viewport.size;
    const margin = 8.0; // 边缘只露出半截不算“看得见”
    return lineRect.top >= viewRect.top + margin &&
        lineRect.bottom <= viewRect.bottom - margin;
  }

  /// 当前行已离开可视区（或 [force] 时无条件）就把列表滚回当前行。
  ///
  /// 这正是“跟踪行不在屏幕歌词范围内时不会自动归位”的修复点：旧实现用
  /// `_lastScrolledIndex == idx` 直接跳过，一旦用户手动滚走、或同一行停留
  /// 时间很长，指针就不再跟随。
  void _ensureActiveVisible({bool force = false}) {
    if (!mounted || !_scrollController.hasClients) return;
    // 用户正在拖拽时绝不插动画（force 也一样）：行切换动画与拖拽抢
    // ScrollPosition 会表现为“滚到我选的位置又跳回去”的来回跳动。
    if (_userDragging) return;
    // 非强制（手动滚动后的归位判定）：当前行仍可见就不打扰用户的
    // 阅读位置；只有真正离开可视区才归位。
    if (!force && _isActiveLineVisible()) return;

    final target = _activeLineTargetOffset();
    if (target == null) return;

    final pos = _scrollController.position;
    final max = pos.maxScrollExtent;
    final clamped = target.clamp(
      pos.minScrollExtent,
      max.isFinite ? max : target,
    );

    // 容差收敛：切行或偏离居中点超过 4px 即平滑居中，
    // 避免“走好几条到了下面才回位”的滞后感。
    final tolerance = force ? 1.5 : 4.0;
    if ((pos.pixels - clamped).abs() <= tolerance) return;

    final usedExact = _offsetOfLine(widget.activeIndex) != null;
    _scrollController.animateTo(
      clamped,
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );

    // 估算落点：动画结束后当前行已被构建，再做一次精确校正（只校正一次）。
    if (!usedExact) {
      Timer(const Duration(milliseconds: 420), () {
        if (!mounted || _userDragging) return;
        _ensureActiveVisible();
      });
    }
  }

  /// 用户手动滚动结束：当前行离开可视区则进入浏览态并给出
  /// 「回到当前行」按钮，不再自动拉回（UX-VIZ-17）。
  bool _onScrollNotification(ScrollNotification n) {
    if (n is ScrollStartNotification) {
      if (n.dragDetails != null) {
        _userDragging = true;
        _markUserActive();
        _markUserScrollVisible();
      }
    } else if (n is ScrollEndNotification) {
      final wasDragging = _userDragging;
      _userDragging = false;
      // 滚动结束顺手刷新行锚点，供后续“滚远后估算归位”使用
      _recordKnownOffsets();
      if (wasDragging && mounted) {
        setState(() => _browsing = !_isActiveLineVisible());
      }
    }
    // 程序自动滚动（切行居中）不冒泡到舞台：否则会误唤回 HUD 并重置
    // 全屏光标隐藏计时。用户滚动/拖动/触摸滑动仍正常冒泡。
    return !(_userDragging || _userScrollVisible);
  }

  @override
  void dispose() {
    _userActiveTimer?.cancel();
    _userScrollTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // palette 必须走 paletteOf（注册的扩展类型是 _Aura 包装类）：
    // 曾误写 extension<AuraPalette>() —— 该类型从未注册、恒返回
    // null 恒回退 auraDark，导致浅色主题下歌词恒用深色主题的近
    // 白文字、压在浅色遮罩上看不清（2026-11-12 定罪，第十一轮
    // 的对比度调整因此从未生效）。_LyricLineTile 同处已同步。
    final p = paletteOf(context);

    if (widget.document.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lyrics_outlined, size: 36, color: p.textDim),
            const SizedBox(height: 12),
            Text(
              l10nOf(context).vizNoLyricsLoaded,
              style: TextStyle(fontSize: 13, color: p.textDim),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // UX-VIZ-10：横屏矮高时比例 padding 吃掉上下文，设 dp 上限。
        final topPad = (constraints.maxHeight * 0.35).clamp(0.0, 160.0);
        // 末尾留足 55% 视口高度（扣半行高），最后一行也能滚到 45% 居中位。
        final botPad = math.max(0.0, constraints.maxHeight * 0.55 - 24.0);

        // 滚动条显隐：鼠标进入右侧 14px 条带或用户主动滚动/拖动时淡入；
        // 歌词自动滚动（程序 animateTo）没有指针事件，不触发滚动条。
        return Listener(
          onPointerDown: (_) => _markUserActive(),
          onPointerMove: (_) {
            _markUserActive();
            _markUserScrollVisible();
          },
          onPointerSignal: (_) {
            _markUserActive();
            _markUserScrollVisible();
          },
          child: Stack(
            children: [
              MouseRegion(
                onHover: (event) {
                  final nearRightEdge = widget.hoverEnabled &&
                      event.localPosition.dx >= constraints.maxWidth - 14;
                  if (nearRightEdge != _barHovered) {
                    setState(() => _barHovered = nearRightEdge);
                  }
                },
                onExit: (_) {
                  if (_barHovered) setState(() => _barHovered = false);
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScrollNotification,
                  child: ScrollbarTheme(
                    data: ScrollbarThemeData(
                      thickness: const WidgetStatePropertyAll(6),
                      radius: const Radius.circular(3),
                      crossAxisMargin: 2,
                      mainAxisMargin: 4,
                      trackColor: const WidgetStatePropertyAll(
                        Colors.transparent,
                      ),
                      // 未 hover 且非用户滚动时 thumb 完全透明：歌词自动滚动
                      // 不闪现滚动条；用户滚动/拖动/触摸滑动时短暂显示。
                      thumbColor: WidgetStatePropertyAll(
                        (_barHovered || _userScrollVisible)
                            ? p.textDim.withValues(alpha: 0.55)
                            : Colors.transparent,
                      ),
                    ),
                    child: Scrollbar(
                      controller: _scrollController,
                      thumbVisibility: true,
                      interactive: _barHovered || context.usesTouchInput,
                      // 关闭桌面默认的“滚动即闪现”滚动条，只保留上面这条。
                      child: ScrollConfiguration(
                        behavior: ScrollConfiguration.of(context)
                            .copyWith(scrollbars: false),
                        child: ListView.builder(
                          controller: _scrollController,
                          // 左右 8px：右侧定位圆标紧贴屏幕右缘；文本列内部
                          // 再留 14px，保持歌词视觉居中。
                          padding: EdgeInsets.fromLTRB(8, topPad, 8, botPad),
                          // UX-VIZ-22：Android 用钳制物理，不借 iOS 回弹手感。
                          physics: PlatformProfile.isAndroid
                              ? const ClampingScrollPhysics()
                              : const BouncingScrollPhysics(),
                          // 放大缓存：用户滚开数屏后当前行仍可能保留在树里，
                          // 精确归位（getOffsetToReveal）不必依赖估算。
                          scrollCacheExtent: const ScrollCacheExtent.pixels(
                            4000,
                          ),
                          itemCount: widget.document.lines.length,
                          itemBuilder: (context, index) {
                            final line = widget.document.lines[index];
                            final isActive = index == widget.activeIndex;

                            return _LyricLineTile(
                              key: _lineKeys[index],
                              line: line,
                              isActive: isActive,
                              showTranslation: widget.showTranslation,
                              hoverEnabled: widget.hoverEnabled,
                              showCalibrate: _userActive,
                              onTap: () => widget.onLineTap?.call(index),
                              onCalibrate: widget.onLineCalibrate == null
                                  ? null
                                  : () => widget.onLineCalibrate!(index),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_browsing)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 84,
                  child: Center(
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        setState(() => _browsing = false);
                        _ensureActiveVisible(force: true);
                      },
                      icon: const Icon(Icons.my_location_rounded, size: 16),
                      label: Text(l10nOf(context).vizLyricsBackToCurrent),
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

class _LyricLineTile extends StatefulWidget {
  final LyricLine line;
  final bool isActive;
  final bool showTranslation;
  final bool hoverEnabled;
  final bool showCalibrate;
  final VoidCallback onTap;
  final VoidCallback? onCalibrate;

  const _LyricLineTile({
    super.key,
    required this.line,
    required this.isActive,
    required this.showTranslation,
    required this.hoverEnabled,
    required this.showCalibrate,
    required this.onTap,
    this.onCalibrate,
  });

  @override
  State<_LyricLineTile> createState() => _LyricLineTileState();
}

class _LyricLineTileState extends State<_LyricLineTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // 对比度（2026-10-31）：浅色主题下 textDim(#6E6A60) 再叠低透明度会
    // 与米色底融成一片。改为深色主题用低透明度、浅色主题用深色正文的
    // 高不透明度，保证“主次分明但清楚可读”。
    // 2026-11-11 真机反馈：浅色下 0.72 仍偏淡（歌词层下有视效色彩透
    // 过遮罩），非当前行提到 0.88、译文行改走正文色 0.70，不再用
    // textDim 裸色。
    final inactiveTextColor = p.isDark
        ? p.textDim.withValues(alpha: 0.45)
        : p.text.withValues(alpha: 0.88);
    final inactiveTranslationColor = p.isDark
        ? p.textDim.withValues(alpha: 0.30)
        : p.text.withValues(alpha: 0.70);

    final hovered =
        widget.hoverEnabled && !context.usesTouchInput && _hovered;
    final showCalibrate =
        hovered || (context.usesTouchInput && widget.showCalibrate);

    // 只有行右侧定位圆标触发校准；点行本身不再跳转（用户 2026-12-27 反馈）。
    return MouseRegion(
      onEnter: (_) {
        if (widget.hoverEnabled &&
            !context.usesTouchInput &&
            widget.onCalibrate != null &&
            !_hovered) {
          setState(() => _hovered = true);
        }
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: InkWell(
        onTap: widget.onTap,
        // 桌面默认 InkWell 光标为 basic，会覆盖舞台外层的 none 光标，
        // 导致全屏自动隐藏光标在歌词区域失效（2026-12-27 真机反馈）。
        mouseCursor: MouseCursor.defer,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        hoverColor: p.accent.withValues(alpha: 0.06),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Main lyric text
                    AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: widget.isActive ? 20 : 15,
                        fontWeight: widget.isActive
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: widget.isActive ? p.text : inactiveTextColor,
                        letterSpacing: 0.3,
                        height: 1.35,
                      ),
                      child: Text(widget.line.text),
                    ),

                    // Optional translation
                    if (widget.showTranslation &&
                        widget.line.hasTranslation) ...[
                      const SizedBox(height: 4),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 280),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: widget.isActive ? 13 : 11,
                          fontWeight: FontWeight.w400,
                          color: widget.isActive
                              ? p.accent.withValues(alpha: 0.88)
                              : inactiveTranslationColor,
                          height: 1.25,
                        ),
                        child: Text(widget.line.translation!.trim()),
                      ),
                    ],
                  ],
                ),
              ),

              // 行右侧定位圆标：浮在行右侧，不参与文本布局；桌面 hover 显示，
              // 触屏在用户滚动/点击后短暂显示并自动隐藏。
              if (widget.onCalibrate != null)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: showCalibrate ? (hovered ? 1.0 : 0.55) : 0.0,
                      duration: const Duration(milliseconds: 140),
                      child: IgnorePointer(
                        ignoring: !showCalibrate,
                        child: Tooltip(
                          message: l10nOf(context).visualizerLyricsCalibrate,
                          child: IconButton(
                            // 同歌词行 InkWell：桌面默认 basic 光标会覆盖舞台
                            // 外层的 none，导致全屏隐藏光标在定位圆标上失效。
                            mouseCursor: MouseCursor.defer,
                            icon: const Icon(
                              Icons.my_location_rounded,
                              size: 16,
                            ),
                            color: p.accent,
                            alignment: Alignment.centerRight,
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: BoxConstraints(
                              minWidth: context.touchTargetAtLeast(28),
                              minHeight: context.touchTargetAtLeast(28),
                            ),
                            onPressed: widget.onCalibrate,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
