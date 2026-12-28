/*
 * line_number_gutter.dart — Liveprog IDE 编辑器行号栏
 *
 * 架构（单一直驱虚拟化视口）：
 * 1. 不用 Scrollable/ListView，根绝系统在行号列自动生成二次死滑动条；
 * 2. 由 editorScrollCtrl 单一直驱，仅渲染视口内可见行；
 * 3. 几何来源是 [EditorLineGeometry]：
 *    - [EditorParagraphGeometry]（生产）：直接查编辑器 RenderEditable 刚排好的
 *      段落——每个可见逻辑行问一次光标矩形，零预排。字号缩放、软换行、
 *      超长单行、CJK 回退字体全都与正文严格同源，不可能错位；
 *    - [EditorLineMetrics]（预排几何表）：外部已算好逐行 top/height 的场合。
 * 4. 行号文字的 strut 高度强制等于正文行高，消除「行号比正文略偏下」的
 *    累积漂移；
 * 5. 完整保留 InkWell、Icon 与 Text 原生交互，支持错误行标红与点击跳转。
 *
 * 2026-12-27 重做几何来源。此前 [EditorLineMetrics.compute] 对全文逐逻辑行
 * 各起一次 TextPainter 排版：200KB / 3400 行脚本要 170ms，每次字号缩放、
 * 每次编辑都重跑；超长单行走「采样估算」，估算误差随缩放累积成行号错位。
 * 现在这些成本与误差都不再存在——行号栏读的就是正文段落的真实几何。
 */

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart'
    show BoxParentData, RenderBox, RenderEditable, RenderObject;

import '../../core/design.dart';
import '../../core/theme.dart';
import 'segmented_editor.dart';

/// 一条可见逻辑行在行号栏坐标系里的几何（y = 0 为行号栏顶边）。
class EditorVisibleLine {
  const EditorVisibleLine({
    required this.index,
    required this.top,
    required this.height,
    required this.advance,
  });

  /// 逻辑行下标（0 基）。
  final int index;

  /// 逻辑行顶边（行号栏坐标）。
  final double top;

  /// 逻辑行总高（含软换行折出的可视行）。
  final double height;

  /// 单个可视行高。
  final double advance;
}

/// 行号栏几何来源。
abstract class EditorLineGeometry {
  const EditorLineGeometry();

  /// 逻辑行总数（空文本按 1 行计）。
  int get lineCount;

  /// 单个可视行高；尚未排版时为 0。
  double get lineAdvance;

  /// 文本坐标系（未减滚动偏移）下逻辑行 [index]（0 基）的顶边；
  /// 几何尚不可用时返回 null。
  double? topOfLine(int index);

  /// 当前视口内的逻辑行（按行号升序）。[scrollOffset] 为编辑器滚动偏移。
  List<EditorVisibleLine> visibleLines({
    required double viewportHeight,
    required double scrollOffset,
  });
}

/// 预排几何表：逐逻辑行的文本坐标 top / 总高，以及统一的可视行高。
class EditorLineMetrics extends EditorLineGeometry {
  const EditorLineMetrics({
    required this.tops,
    required this.heights,
    required this.lineAdvance,
  });

  /// 每个逻辑行在文本坐标系中的 y 起点（不含 contentPadding）
  final List<double> tops;

  /// 每个逻辑行的总高度（含软换行折出的可视行）
  final List<double> heights;

  /// 单个可视行的精确行高（strut 强制，全文本一致）
  @override
  final double lineAdvance;

  @override
  int get lineCount => tops.length;

  @override
  double? topOfLine(int index) =>
      index < 0 || index >= tops.length ? null : tops[index];

  /// 二分查找首个起点 ≥ [y] 的行索引（可能等于 lineCount，由调用方钳位）
  int indexAtOrAfter(double y) {
    var lo = 0;
    var hi = tops.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (tops[mid] < y) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  @override
  List<EditorVisibleLine> visibleLines({
    required double viewportHeight,
    required double scrollOffset,
  }) {
    if (viewportHeight <= 0 || tops.isEmpty) return const [];
    // 与正文 contentPadding.top（AuraSpace.md）对齐。
    double topOf(int i) => AuraSpace.md + tops[i] - scrollOffset;
    // 从视口上方最近一行开始，以覆盖「起于视口上方、仍向下折行进入视口」的长行。
    final startIdx =
        (indexAtOrAfter(scrollOffset - AuraSpace.md) - 1).clamp(0, tops.length - 1);
    final out = <EditorVisibleLine>[];
    for (var i = startIdx; i < tops.length; i++) {
      final top = topOf(i);
      if (top > viewportHeight) break;
      out.add(EditorVisibleLine(
        index: i,
        top: top,
        height: math.max(lineAdvance, heights[i]),
        advance: lineAdvance,
      ));
    }
    return out;
  }
}

/// 编辑器真实段落几何：只查可见行，零预排。
///
/// [editorKey] 挂在编辑器子树根上；[lineStartsOf] 提供各逻辑行首的当前文本
/// 偏移（`[0] == 0`）。
///
/// 查询时机（2026-12-27）：RenderEditable 的光标矩形要做物理像素对齐，内部
/// 走 localToGlobal，要求整条祖先链都已排版——编辑器自己还在等本帧重排
/// （首帧 / 改字号 / 改文本）时读到的是旧段落，首帧还会触发断言。所以查询
/// 前先看 `debugNeedsLayout`：在等就沿用上一轮结果并回调 [onDeferred]
/// （宿主帧后重建一次再取最新）；不在等才真正查询。纯滚动不改段落，永远
/// 走即时路径。
class EditorParagraphGeometry extends EditorLineGeometry {
  EditorParagraphGeometry({
    required this.editorKey,
    required this.lineStartsOf,
    this.textLengthOf,
    this.onDeferred,
  });

  final GlobalKey editorKey;
  final List<int> Function() lineStartsOf;
  final int Function()? textLengthOf;

  /// 段落尚待排版、本轮只能沿用旧几何时的回调（在布局阶段调用：宿主应
  /// 安排帧后重建，不得同步 setState）。
  final VoidCallback? onDeferred;

  List<int> get _lineStarts => lineStartsOf();

  List<EditorVisibleLine>? _lastVisible;

  @override
  int get lineCount {
    final s = _lineStarts;
    return s.isEmpty ? 1 : s.length;
  }

  RenderObject? get _root => editorKey.currentContext?.findRenderObject();

  RenderEditable? get _editable {
    final root = _root;
    if (root == null) return null;
    RenderEditable? found;
    void visit(RenderObject o) {
      if (found != null) return;
      if (o is RenderEditable) {
        found = o;
        return;
      }
      o.visitChildren(visit);
    }

    visit(root);
    return found;
  }

  RenderSegmentedEditor? get _segmented {
    final root = _root;
    if (root == null) return null;
    RenderSegmentedEditor? found;
    void visit(RenderObject o) {
      if (found != null) return;
      if (o is RenderSegmentedEditor) {
        found = o;
        return;
      }
      o.visitChildren(visit);
    }

    visit(root);
    return found;
  }

  /// 编辑器子树根（[editorKey] 所在子树的 RenderObject）。
  RenderObject? get root => _root;

  /// 当前编辑器的 RenderEditable（尚未挂载时为 null）。供同样只读段落
  /// 几何的调用方使用（如 [SearchHighlightPainter]）；调用方自行判断
  /// 是否可查（见 [ready]）。
  RenderEditable? get editable => _editable;

  /// 当前编辑器是否为分段段落渲染（大单行脚本）。
  bool get isSegmented => _segmented != null;

  /// 编辑器段落此刻是否可查（已排版且本帧不再重排）。
  bool get _ready => ready;

  /// 对外可查性判断（含义同 [_ready]）。
  bool get ready {
    final s = _segmented;
    if (s != null) return s.attached && !s.debugNeedsLayout;
    final e = _editable;
    return e != null && e.attached && !e.debugNeedsLayout;
  }

  @override
  double get lineAdvance {
    if (!_ready) return 0;
    final s = _segmented;
    if (s != null) return s.preferredLineHeight;
    return _editable!.preferredLineHeight;
  }

  /// [editable] 各逻辑行首偏移的当前取值（`[0] == 0`）。
  List<int> get lineStarts => _lineStarts;

  /// 渲染对象左上角相对编辑器子树根的偏移（contentPadding 等）。
  /// 编辑器子树上一帧已整体排完并定位，逐级 parentData 相加即得。
  static Offset insetOf(RenderObject object, RenderObject root) {
    var dx = 0.0, dy = 0.0;
    RenderObject? n = object;
    while (n != null && !identical(n, root)) {
      final pd = n.parentData;
      if (pd is BoxParentData) {
        dx += pd.offset.dx;
        dy += pd.offset.dy;
      }
      n = n.parent;
    }
    return Offset(dx, dy);
  }

  /// 编辑器内容原点相对子树根的偏移（查找高亮绘制层用）。
  Offset get inset {
    final root = _root;
    if (root == null) return Offset.zero;
    final s = _segmented;
    if (s != null) return insetOf(s, root);
    final e = _editable;
    if (e != null) return insetOf(e, root);
    return Offset.zero;
  }

  /// 选区矩形（视口局部坐标，相对渲染对象原点；调用方加 [inset] 得根坐标）。
  List<ui.TextBox> boxesForSelection(TextSelection selection) {
    if (!_ready) return const [];
    final s = _segmented;
    if (s != null) {
      final root = _root;
      if (root is RenderBox) {
        return s.boxesForSelection(
          selection,
          viewportTop: 0,
          viewportBottom: root.size.height,
        );
      }
      return s.boxesForSelection(selection);
    }
    final e = _editable;
    if (e == null) return const [];
    return e.getBoxesForSelection(selection);
  }

  /// 当前视口覆盖的文本区间 [start, end)；查找高亮只处理可见命中。
  (int, int)? visibleTextRange({
    required double viewportHeight,
    required double scrollOffset,
  }) {
    final s = _segmented;
    if (s != null) {
      return s.visibleTextRange(
        viewportHeight: viewportHeight,
        scrollOffset: scrollOffset,
      );
    }
    final lines = visibleLines(
      viewportHeight: viewportHeight,
      scrollOffset: scrollOffset,
    );
    if (lines.isEmpty) return null;
    final starts = _lineStarts;
    if (starts.isEmpty) return null;
    final startOff = starts[lines.first.index];
    final last = lines.last.index;
    final endOff = last + 1 < starts.length
        ? starts[last + 1]
        : (textLengthOf?.call() ?? starts.last);
    return (startOff, endOff);
  }

  /// 逻辑行顶边（编辑器内容坐标：已含滚动，y=0 为内容顶）。
  ///
  /// 取行首光标矩形：矩形高等于行高（非 web 平台 cursorHeight 回落
  /// preferredLineHeight），故 `bottom - 行高` 即行顶边，不依赖平台常量；
  /// 误差仅剩引擎自己的物理像素对齐（≤ 1 物理像素，与正文光标同栅格）。
  static double _localTopOf(RenderEditable e, int lineStart, double advance) =>
      e
          .getLocalRectForCaret(TextPosition(offset: lineStart))
          .bottom -
      advance;

  /// 任意文本偏移的顶边（滚动到查找命中用；内容坐标，含滚动）。
  double? topOfOffset(int offset) {
    if (!_ready) return null;
    final s = _segmented;
    if (s != null) return s.topOfOffset(offset);
    final e = _editable;
    if (e == null) return null;
    return e.getLocalRectForCaret(TextPosition(offset: offset)).top +
        e.offset.pixels;
  }

  @override
  double? topOfLine(int index) {
    if (!_ready || index < 0 || index >= _lineStarts.length) return null;
    final s = _segmented;
    if (s != null) return s.topOfLine(index);
    final e = _editable!;
    final advance = e.preferredLineHeight;
    if (!(advance > 0)) return null;
    return _localTopOf(e, _lineStarts[index], advance) + e.offset.pixels;
  }

  @override
  List<EditorVisibleLine> visibleLines({
    required double viewportHeight,
    required double scrollOffset,
  }) {
    final lineStarts = _lineStarts;
    if (lineStarts.isEmpty || !_ready) {
      if (lineStarts.isNotEmpty) onDeferred?.call();
      final last = _lastVisible;
      if (last == null) return const [];
      final maxIndex = lineStarts.length - 1;
      if (last.isEmpty || last.last.index <= maxIndex) return last;
      return [
        for (final line in last)
          if (line.index <= maxIndex) line,
      ];
    }
    final s = _segmented;
    if (s != null) {
      return _segmentedVisibleLines(s, lineStarts, viewportHeight, scrollOffset);
    }
    final e = _editable!;
    final root = _root!;
    final advance = e.preferredLineHeight;
    if (!(advance > 0) || viewportHeight <= 0) return const [];

    final inset = insetOf(e, root).dy;
    // 视口底在编辑器局部坐标里的位置。
    final limit = viewportHeight - inset;
    double topOf(int i) => _localTopOf(e, lineStarts[i], advance);

    // 二分找视口顶所在逻辑行：行顶边单调递增，取最后一个顶边 ≤ 0 的行
    // （它可能起于视口上方、仍向下折行进入视口）。
    var lo = 0;
    var hi = lineStarts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (topOf(mid) <= 0) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }

    final out = <EditorVisibleLine>[];
    for (var i = lo; i < lineStarts.length; i++) {
      final top = topOf(i);
      if (top > limit) break;
      final nextTop = i + 1 < lineStarts.length ? topOf(i + 1) : top + advance;
      out.add(EditorVisibleLine(
        index: i,
        top: inset + top,
        height: math.max(advance, nextTop - top),
        advance: advance,
      ));
    }
    _lastVisible = out;
    return out;
  }

  List<EditorVisibleLine> _segmentedVisibleLines(
    RenderSegmentedEditor s,
    List<int> lineStarts,
    double viewportHeight,
    double scrollOffset,
  ) {
    final advance = s.preferredLineHeight;
    if (!(advance > 0) || viewportHeight <= 0) return const [];
    final root = _root!;
    final inset = insetOf(s, root).dy;
    final visibleContentTop = scrollOffset - inset;
    final visibleContentBottom = scrollOffset + viewportHeight - inset;
    double contentTopOf(int i) => s.topOfLine(i) ?? 0.0;

    var lo = 0;
    var hi = lineStarts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (contentTopOf(mid) <= visibleContentTop) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }

    final out = <EditorVisibleLine>[];
    for (var i = lo; i < lineStarts.length; i++) {
      final contentTop = contentTopOf(i);
      if (contentTop > visibleContentBottom) break;
      final nextTop = i + 1 < lineStarts.length
          ? contentTopOf(i + 1)
          : contentTop + advance;
      out.add(EditorVisibleLine(
        index: i,
        top: inset + contentTop - scrollOffset,
        height: math.max(advance, nextTop - contentTop),
        advance: advance,
      ));
    }
    _lastVisible = out;
    return out;
  }
}

class LineNumberGutter extends StatelessWidget {
  final ScrollController editorScrollCtrl;

  /// 行号几何来源（见 [EditorLineGeometry]）。
  final EditorLineGeometry geometry;
  final Set<int> errorLines;
  final int activeLine;
  final ValueChanged<int> onSelectLine;
  final double fontSize;

  /// 编辑区代码字号（可选）。提供时行号文本的 strut 以该字号 + height 1.5
  /// 构建，与编辑器 codeStyle/codeStrut 共用同一基线几何，避免行号与正文
  /// 在初始渲染及 A+/A- 缩放后出现基线/行高偏离。缺省时保留旧行为。
  final double? editorFontSize;

  /// 额外的重建信号：几何来源在编辑器尚待重排的帧里只能沿用旧结果，宿主
  /// 在帧后触发它，行号栏自己重建一次取最新段落（不整页重建——页面重建
  /// 会让编辑器再次标脏，形成「等一帧→重建→再等一帧」的死循环）。
  final Listenable? refreshListenable;

  const LineNumberGutter({
    super.key,
    required this.editorScrollCtrl,
    required this.geometry,
    required this.errorLines,
    required this.activeLine,
    required this.onSelectLine,
    this.fontSize = 11.5,
    this.editorFontSize,
    this.refreshListenable,
  });

  /// 自适应行号宽度：随字号与行数位数动态调整（页面需提前用它算编辑区可用宽度）
  static double widthFor({required int lineCount, required double fontSize}) {
    final count = lineCount < 1 ? 1 : lineCount;
    final digits = count.toString().length;
    return (digits * (fontSize * 0.72) + 26.0).clamp(38.0, 90.0);
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final count = geometry.lineCount < 1 ? 1 : geometry.lineCount;
    final gutterWidth = widthFor(lineCount: count, fontSize: fontSize);

    // 行号文字的行盒高度强制等于实测行高 → 与正文同一基线比例，无累积漂移。
    // 提供 editorFontSize 时 strut 直接对齐编辑器 codeStrut（同字号 + height 1.5），
    // 保证 baseline 与代码严格一致；未提供时保持旧换算以兼容既有调用/测试。
    final double strutFontSize = editorFontSize ?? fontSize;
    final double textHeight = editorFontSize != null
        ? 1.5
        : (geometry.lineAdvance > 0
            ? geometry.lineAdvance / fontSize
            : 1.5);

    return Container(
      width: gutterWidth,
      decoration: BoxDecoration(
        color: p.panel.withValues(alpha: 0.65),
        border: Border(right: BorderSide(color: p.hairline)),
      ),
      // UX-LIB-28：在行号栏竖拖直接滚动编辑器（点按跳行不受影响，
      // 拖动识别器移动后胜出）。
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragUpdate: (details) {
          if (!editorScrollCtrl.hasClients) return;
          final pos = editorScrollCtrl.position;
          editorScrollCtrl.jumpTo(
            (pos.pixels - details.delta.dy)
                .clamp(pos.minScrollExtent, pos.maxScrollExtent),
          );
        },
        child: ClipRect(
          child: AnimatedBuilder(
            animation: refreshListenable == null
                ? editorScrollCtrl
                : Listenable.merge([editorScrollCtrl, refreshListenable]),
            builder: (context, _) {
              final scrollOffset =
                  editorScrollCtrl.hasClients ? editorScrollCtrl.offset : 0.0;

              return LayoutBuilder(
                builder: (context, constraints) {
                  final height = constraints.maxHeight;
                  final lines = height <= 0 || geometry.lineCount == 0
                      ? const <EditorVisibleLine>[]
                      : geometry.visibleLines(
                          viewportHeight: height,
                          scrollOffset: scrollOffset,
                        );

                  final children = <Widget>[];
                  for (final line in lines) {
                    final lineNum = line.index + 1;
                    final isError = errorLines.contains(lineNum);
                    final isActive = lineNum == activeLine;

                    Color numColor;
                    FontWeight weight = FontWeight.normal;
                    if (isError) {
                      numColor = p.error;
                      weight = FontWeight.bold;
                    } else if (isActive) {
                      numColor = p.text;
                      weight = FontWeight.w600;
                    } else {
                      numColor = p.textDim;
                    }

                    children.add(
                      Positioned(
                        top: line.top,
                        left: 0,
                        right: 0,
                        height: line.height,
                        child: InkWell(
                          onTap: () => onSelectLine(lineNum),
                          child: Align(
                            alignment: Alignment.topRight,
                            child: SizedBox(
                              // 行号只占逻辑行首行（换行折出的后续可视行留空）
                              height: line.advance,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.center,
                                  children: [
                                    if (isError) ...[
                                      Icon(
                                        Icons.error_outline_rounded,
                                        size:
                                            (fontSize * 0.85).clamp(8.0, 13.0),
                                        color: p.error,
                                      ),
                                      const SizedBox(width: 2),
                                    ],
                                    Text(
                                      '$lineNum',
                                      strutStyle: StrutStyle(
                                        fontFamily: monoOf(p, size: fontSize)
                                            .fontFamily,
                                        fontSize: strutFontSize,
                                        height: textHeight,
                                        forceStrutHeight: true,
                                      ),
                                      style: monoOf(p,
                                              size: fontSize, color: numColor)
                                          .copyWith(
                                        fontWeight: weight,
                                        height: textHeight,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }

                  return Stack(
                    clipBehavior: Clip.hardEdge,
                    children: children,
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
