/*
 * segmented_editor.dart — 大单行脚本的分段段落编辑器（2026-12-28 立项）
 *
 * 背景：TextField 的 RenderEditable 把整段文本交给 SkParagraph 排版。
 * 200KB 单行脚本会被折成上千个可视行，首帧与字号缩放约 0.9s 花在单行
 * 断行上（见 .ai/memory/2026-12-27.md）。根治方向是把文本切成多个
 * 段落分别排版：每个段落只做局部断行，成本随段长而不是全文长度增长。
 *
 * 首期范围（本文件）：
 *   - 只接管「大单行」脚本（无换行且长度 >= kSegmentedEditorThreshold）；
 *     普通多行脚本仍走 TextField，行为与既有测试不变。
 *   - 显示层：RenderSegmentedEditor 把文本按 8KB 左右切成段（优先在
 *     空白/换行处切），每段一个 TextPainter，按段高累加布局；只绘制
 *     视口内的段。语法高亮由 EelSyntaxHighlighter.buildRuns 一次算出，
 *     再按段切片，跨段 token 的样式不会丢。
 *   - 输入层：一个不可见、超宽（maxWidth 1e6、maxLines: null）的
 *     EditableText 作为输入代理，复用 Flutter 的键盘/IME/剪贴板/撤销栈；
 *     超宽布局让 200KB 单行文本不发生软换行，同时保留换行输入能力（输入
 *     换行后页面切回普通 TextField）。它只负责文本与选区状态，不参与显示。
 *     显示层监听同一个 EelSyntaxTextEditingController。
 *   - 指针/键盘：显示层自己处理点选、拖选、双击选词、三击选行、滚轮
 *     滚动与上下方向键（按分段后的可视行移动）；左右/Home/End/复制粘贴
 *     等交给输入代理。
 *
 * 后续阶段：把多行脚本也切到本架构、替换 EditorParagraphGeometry 的
 * RenderEditable 分支、补齐跨段选区与 IME 组合态绘制。
 */
// ignore_for_file: prefer_initializing_formals
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'eel_editor_support.dart';

/// 启用分段段落编辑器的最小文本长度（仅单行脚本）。
const int kSegmentedEditorThreshold = 64 * 1024;

/// 单段目标字符数。段越小单段排版越快，但段边界会引入额外换行；
/// 8KB 在 200KB 单行脚本上约 25 段，实测额外高度约 0.7%。
const int kSegmentedChunkChars = 8 * 1024;

/// 是否应使用分段段落编辑器。
bool shouldUseSegmentedEditor(String text) =>
    text.length >= kSegmentedEditorThreshold && !text.contains('\n');

/// 一条已排版段落。
class _TextSegment {
  _TextSegment({
    required this.start,
    required this.end,
    required this.painter,
    required this.top,
    required this.height,
  });

  final int start;
  final int end;
  final TextPainter painter;
  double top;
  double height;
}

/// 把全文切成段：优先在换行处切；单行脚本在空白处切；都没有则硬切。
List<(int, int)> _splitSegments(String text) {
  if (text.isEmpty) return const [(0, 0)];
  final out = <(int, int)>[];
  var start = 0;
  while (start < text.length) {
    var end = math.min(start + kSegmentedChunkChars, text.length);
    if (end < text.length) {
      final nl = text.lastIndexOf('\n', end - 1);
      if (nl >= start) {
        end = nl + 1;
      } else {
        final ws = text.lastIndexOf(RegExp(r'\s'), end - 1);
        if (ws >= start + kSegmentedChunkChars ~/ 2) {
          end = ws + 1;
        }
      }
      // 不把 UTF-16 代理对劈成两半。
      if (end > start && end < text.length) {
        final prev = text.codeUnitAt(end - 1);
        final next = text.codeUnitAt(end);
        if (prev >= 0xD800 && prev <= 0xDBFF && next >= 0xDC00 && next <= 0xDFFF) {
          end++;
        }
      }
    }
    if (end <= start) end = math.min(start + 1, text.length);
    out.add((start, end));
    start = end;
  }
  return out;
}

/// 分段段落渲染对象。
class RenderSegmentedEditor extends RenderBox {
  RenderSegmentedEditor({
    required EelSyntaxTextEditingController controller,
    required TextStyle style,
    required StrutStyle strutStyle,
    required TextDirection textDirection,
    required TextScaler textScaler,
    required Locale? locale,
    required bool isDark,
    required EdgeInsets padding,
    required Color cursorColor,
    required Color selectionColor,
    required ScrollController scrollController,
    required double viewportHeight,
    required bool showCursor,
    required bool hasFocus,
    required double cursorWidth,
  })  : _controller = controller,
        _style = style,
        _strutStyle = strutStyle,
        _textDirection = textDirection,
        _textScaler = textScaler,
        _locale = locale,
        _isDark = isDark,
        _padding = padding,
        _cursorColor = cursorColor,
        _selectionColor = selectionColor,
        _scrollController = scrollController,
        _viewportHeight = viewportHeight,
        _showCursor = showCursor,
        _hasFocus = hasFocus,
        _cursorWidth = cursorWidth;

  EelSyntaxTextEditingController _controller;
  TextStyle _style;
  StrutStyle _strutStyle;
  TextDirection _textDirection;
  TextScaler _textScaler;
  Locale? _locale;
  bool _isDark;
  EdgeInsets _padding;
  Color _cursorColor;
  Color _selectionColor;
  ScrollController _scrollController;
  double _viewportHeight;
  bool _showCursor;
  bool _hasFocus;
  double _cursorWidth;

  final List<_TextSegment> _segments = [];
  double _totalHeight = 0;
  double _lineHeight = 0;
  double _contentWidth = 0;
  bool _segmentsDirty = true;

  String? _lastText;
  Set<int>? _lastErrorLines;
  TextStyle? _lastStyle;
  StrutStyle? _lastStrutStyle;
  TextDirection? _lastTextDirection;
  TextScaler? _lastTextScaler;
  Locale? _lastLocale;
  bool? _lastIsDark;
  double? _lastContentWidth;

  EelSyntaxTextEditingController get controller => _controller;
  set controller(EelSyntaxTextEditingController value) {
    if (identical(_controller, value)) return;
    if (attached) _controller.removeListener(_onControllerChanged);
    _controller = value;
    if (attached) _controller.addListener(_onControllerChanged);
    _segmentsDirty = true;
    markNeedsLayout();
  }

  TextStyle get style => _style;
  set style(TextStyle value) {
    if (_style == value) return;
    _style = value;
    _segmentsDirty = true;
    markNeedsLayout();
  }

  StrutStyle get strutStyle => _strutStyle;
  set strutStyle(StrutStyle value) {
    if (_strutStyle == value) return;
    _strutStyle = value;
    _segmentsDirty = true;
    markNeedsLayout();
  }

  TextDirection get textDirection => _textDirection;
  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    _segmentsDirty = true;
    markNeedsLayout();
  }

  TextScaler get textScaler => _textScaler;
  set textScaler(TextScaler value) {
    if (_textScaler == value) return;
    _textScaler = value;
    _segmentsDirty = true;
    markNeedsLayout();
  }

  Locale? get locale => _locale;
  set locale(Locale? value) {
    if (_locale == value) return;
    _locale = value;
    _segmentsDirty = true;
    markNeedsLayout();
  }

  bool get isDark => _isDark;
  set isDark(bool value) {
    if (_isDark == value) return;
    _isDark = value;
    _segmentsDirty = true;
    markNeedsLayout();
  }

  EdgeInsets get padding => _padding;
  set padding(EdgeInsets value) {
    if (_padding == value) return;
    _padding = value;
    _segmentsDirty = true;
    markNeedsLayout();
  }

  Color get cursorColor => _cursorColor;
  set cursorColor(Color value) {
    if (_cursorColor == value) return;
    _cursorColor = value;
    markNeedsPaint();
  }

  Color get selectionColor => _selectionColor;
  set selectionColor(Color value) {
    if (_selectionColor == value) return;
    _selectionColor = value;
    markNeedsPaint();
  }

  ScrollController get scrollController => _scrollController;
  set scrollController(ScrollController value) {
    if (identical(_scrollController, value)) return;
    if (attached) _scrollController.removeListener(_onScrollChanged);
    _scrollController = value;
    if (attached) _scrollController.addListener(_onScrollChanged);
    markNeedsPaint();
  }

  double get viewportHeight => _viewportHeight;
  set viewportHeight(double value) {
    if (_viewportHeight == value) return;
    _viewportHeight = value;
    markNeedsPaint();
  }

  bool get showCursor => _showCursor;
  set showCursor(bool value) {
    if (_showCursor == value) return;
    _showCursor = value;
    markNeedsPaint();
  }

  bool get hasFocus => _hasFocus;
  set hasFocus(bool value) {
    if (_hasFocus == value) return;
    _hasFocus = value;
    markNeedsPaint();
  }

  double get cursorWidth => _cursorWidth;
  set cursorWidth(double value) {
    if (_cursorWidth == value) return;
    _cursorWidth = value;
    markNeedsPaint();
  }

  double get preferredLineHeight => _lineHeight;

  int get segmentCount => _segments.length;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.addListener(_onControllerChanged);
    _scrollController.addListener(_onScrollChanged);
  }

  @override
  void detach() {
    _controller.removeListener(_onControllerChanged);
    _scrollController.removeListener(_onScrollChanged);
    super.detach();
  }

  @override
  void dispose() {
    _disposeSegments();
    super.dispose();
  }

  void _disposeSegments() {
    for (final s in _segments) {
      s.painter.dispose();
    }
    _segments.clear();
  }

  void _onControllerChanged() {
    final text = _controller.text;
    final errors = _controller.errorLines;
    if (text != _lastText ||
        _lastErrorLines == null ||
        errors.length != _lastErrorLines!.length ||
        !errors.containsAll(_lastErrorLines!)) {
      _segmentsDirty = true;
      markNeedsLayout();
    } else {
      markNeedsPaint();
    }
  }

  void _onScrollChanged() {
    markNeedsPaint();
  }

  double _widthFor(BoxConstraints constraints) {
    if (constraints.hasBoundedWidth) return constraints.maxWidth;
    if (constraints.minWidth.isFinite) return constraints.minWidth;
    return 0;
  }

  void _ensureSegments(double width) {
    final contentWidth = math.max(1.0, width - _padding.horizontal);
    final text = _controller.text;
    final errors = _controller.errorLines;
    final needs = _segmentsDirty ||
        _lastText != text ||
        _lastErrorLines == null ||
        errors.length != _lastErrorLines!.length ||
        !errors.containsAll(_lastErrorLines!) ||
        _lastStyle != _style ||
        _lastStrutStyle != _strutStyle ||
        _lastTextDirection != _textDirection ||
        _lastTextScaler != _textScaler ||
        _lastLocale != _locale ||
        _lastIsDark != _isDark ||
        _lastContentWidth != contentWidth;
    if (!needs) return;

    _disposeSegments();
    _contentWidth = contentWidth;
    _lastText = text;
    _lastErrorLines = Set<int>.unmodifiable(errors);
    _lastStyle = _style;
    _lastStrutStyle = _strutStyle;
    _lastTextDirection = _textDirection;
    _lastTextScaler = _textScaler;
    _lastLocale = _locale;
    _lastIsDark = _isDark;
    _lastContentWidth = contentWidth;

    final runs = EelSyntaxHighlighter.buildRuns(
      text: text,
      baseStyle: _style,
      isDark: _isDark,
      errorLines: errors,
    );
    final ranges = _splitSegments(text);
    var top = 0.0;
    for (final (start, end) in ranges) {
      final children = <InlineSpan>[];
      for (final run in runs) {
        if (run.end <= start) continue;
        if (run.start >= end) break;
        final a = math.max(run.start, start);
        final b = math.min(run.end, end);
        if (b > a) {
          children.add(TextSpan(
            text: text.substring(a, b),
            style: run.style,
          ));
        }
      }
      final span = children.isEmpty
          ? TextSpan(style: _style, text: '')
          : TextSpan(children: children);
      final painter = TextPainter(
        text: span,
        textAlign: TextAlign.left,
        textDirection: _textDirection,
        textScaler: _textScaler,
        locale: _locale,
        strutStyle: _strutStyle,
        maxLines: null,
      )..layout(maxWidth: contentWidth);
      final height = painter.height;
      _segments.add(_TextSegment(
        start: start,
        end: end,
        painter: painter,
        top: top,
        height: height,
      ));
      top += height;
    }
    _totalHeight = _padding.vertical + top;
    _lineHeight = _measureLineHeight();
    _segmentsDirty = false;
  }

  double _measureLineHeight() {
    if (_segments.isNotEmpty) {
      final h = _segments.first.painter.preferredLineHeight;
      if (h > 0) return h;
    }
    final tp = TextPainter(
      text: TextSpan(text: ' ', style: _style),
      textDirection: _textDirection,
      textScaler: _textScaler,
      locale: _locale,
      strutStyle: _strutStyle,
      maxLines: 1,
    )..layout(maxWidth: _contentWidth);
    final h = tp.preferredLineHeight;
    tp.dispose();
    return h;
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final width = _widthFor(constraints);
    _ensureSegments(width);
    return constraints.constrain(Size(width, _totalHeight));
  }

  @override
  void performLayout() {
    final width = _widthFor(constraints);
    _ensureSegments(width);
    size = constraints.constrain(Size(width, _totalHeight));
  }

  double _scrollOffset() =>
      _scrollController.hasClients ? _scrollController.offset : 0.0;

  /// 找到包含 [offset] 的段。段边界默认归前一段（光标停在上一段末尾）；
  /// [preferNext] 为 true 时边界归下一段（行首几何用）。
  _TextSegment? _segmentForOffset(int offset, {bool preferNext = false}) {
    if (_segments.isEmpty) return null;
    final textLen = _controller.text.length;
    final o = offset.clamp(0, textLen);
    var lo = 0, hi = _segments.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_segments[mid].start <= o) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    final seg = _segments[lo];
    if (preferNext && o == seg.end && lo + 1 < _segments.length) {
      return _segments[lo + 1];
    }
    return seg;
  }

  Rect _caretRectInContent(int offset) {
    final seg = _segmentForOffset(offset);
    if (seg == null) return Rect.zero;
    final local = (offset - seg.start).clamp(0, seg.end - seg.start);
    final caret = seg.painter.getOffsetForCaret(
      TextPosition(offset: local),
      Rect.fromLTWH(0, 0, _cursorWidth, _lineHeight),
    );
    return Rect.fromLTWH(
      _padding.left + caret.dx,
      _padding.top + seg.top + caret.dy,
      _cursorWidth,
      _lineHeight,
    );
  }

  /// 内容坐标（含 padding、不含滚动偏移）下的光标矩形。
  Rect caretRectInContent(int offset) => _caretRectInContent(offset);

  /// 视口局部坐标（相对渲染对象原点、已减滚动偏移）下的光标矩形。
  Rect caretRect(int offset) =>
      _caretRectInContent(offset).shift(Offset(0, -_scrollOffset()));

  /// 内容坐标（含 padding）下任意偏移的光标顶边。
  double? topOfOffset(int offset) {
    if (_segments.isEmpty) return null;
    return _caretRectInContent(offset).top;
  }

  /// 内容坐标下逻辑行 [index] 的顶边。
  double? topOfLine(int index) {
    final starts = _controller.lineIndex.starts;
    if (index < 0 || index >= starts.length) return null;
    final seg = _segmentForOffset(starts[index], preferNext: true);
    if (seg == null) return null;
    final local = (starts[index] - seg.start).clamp(0, seg.end - seg.start);
    final caret = seg.painter.getOffsetForCaret(
      TextPosition(offset: local),
      Rect.fromLTWH(0, 0, _cursorWidth, _lineHeight),
    );
    return _padding.top + seg.top + caret.dy;
  }

  /// 视口局部坐标（相对渲染对象原点、已减滚动偏移）下的选区矩形。
  List<TextBox> boxesForSelection(TextSelection selection) {
    if (!selection.isValid || selection.isCollapsed) return const [];
    final textLen = _controller.text.length;
    final start = selection.start.clamp(0, textLen);
    final end = selection.end.clamp(0, textLen);
    if (end <= start) return const [];
    final scroll = _scrollOffset();
    final out = <TextBox>[];
    var lo = 0, hi = _segments.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_segments[mid].end <= start) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var i = lo; i < _segments.length; i++) {
      final seg = _segments[i];
      if (seg.start >= end) break;
      final a = math.max(start, seg.start);
      final b = math.min(end, seg.end);
      if (b <= a) continue;
      final local = TextSelection(
        baseOffset: a - seg.start,
        extentOffset: b - seg.start,
      );
      for (final box in seg.painter.getBoxesForSelection(local)) {
        out.add(TextBox.fromLTRBD(
          _padding.left + box.left,
          _padding.top + seg.top + box.top - scroll,
          _padding.left + box.right,
          _padding.top + seg.top + box.bottom - scroll,
          box.direction,
        ));
      }
    }
    return out;
  }

  /// 当前视口覆盖的文本区间 [start, end)；用于查找高亮只处理可见命中。
  (int, int)? visibleTextRange({
    required double viewportHeight,
    required double scrollOffset,
  }) {
    if (_segments.isEmpty) return null;
    final top = scrollOffset;
    final bottom =
        scrollOffset + (viewportHeight > 0 ? viewportHeight : _totalHeight);
    _TextSegment? first;
    _TextSegment? last;
    for (final seg in _segments) {
      final segTop = _padding.top + seg.top;
      final segBottom = segTop + seg.height;
      if (segBottom < top || segTop > bottom) continue;
      first ??= seg;
      last = seg;
    }
    if (first == null || last == null) return null;
    final textLen = _controller.text.length;
    int startOffset;
    if (identical(first, _segments.first) && top <= _padding.top) {
      startOffset = 0;
    } else {
      final localY = (top - (_padding.top + first.top))
          .clamp(0.0, math.max(0.0, first.height - 0.01))
          .toDouble();
      final pos = first.painter.getPositionForOffset(Offset(0, localY));
      startOffset = (first.start + pos.offset).clamp(0, textLen);
    }
    int endOffset;
    if (identical(last, _segments.last) &&
        bottom >= _padding.top + last.top + last.height) {
      endOffset = textLen;
    } else {
      final localY = (bottom - (_padding.top + last.top))
          .clamp(0.0, math.max(0.0, last.height - 0.01))
          .toDouble();
      final pos =
          last.painter.getPositionForOffset(Offset(_contentWidth, localY));
      endOffset = (last.start + pos.offset).clamp(0, textLen);
    }
    if (endOffset < startOffset) endOffset = startOffset;
    return (startOffset, endOffset);
  }

  /// 视口局部坐标 → 文本位置（用于点选/拖选）。
  TextPosition getPositionForViewportOffset(Offset viewportPosition) {
    if (_segments.isEmpty) return const TextPosition(offset: 0);
    final content = Offset(
      viewportPosition.dx,
      viewportPosition.dy + _scrollOffset(),
    );
    final y = content.dy - _padding.top;
    _TextSegment? seg;
    for (final s in _segments) {
      if (y >= s.top && y < s.top + s.height) {
        seg = s;
        break;
      }
    }
    if (seg == null) {
      if (y < 0) {
        seg = _segments.first;
      } else {
        seg = _segments.last;
      }
    }
    final local = Offset(
      content.dx - _padding.left,
      (y - seg.top).clamp(0.0, math.max(0.0, seg.height - 0.01)),
    );
    final pos = seg.painter.getPositionForOffset(local);
    final global = (seg.start + pos.offset).clamp(0, _controller.text.length);
    return TextPosition(offset: global, affinity: pos.affinity);
  }

  /// 文本偏移 → 词边界（双击选词）。
  TextRange wordBoundaryAt(int offset) {
    final seg = _segmentForOffset(offset);
    if (seg == null) return TextRange(start: offset, end: offset);
    final local = (offset - seg.start).clamp(0, seg.end - seg.start);
    final range = seg.painter.getWordBoundary(TextPosition(offset: local));
    return TextRange(
      start: (seg.start + range.start).clamp(0, _controller.text.length),
      end: (seg.start + range.end).clamp(0, _controller.text.length),
    );
  }

  /// 文本偏移 → 逻辑行范围（三击选行）。
  TextRange lineRangeAt(int offset) {
    final lines = _controller.lineIndex;
    final line = lines.lineOfOffset(offset);
    final start = lines.startOfLine(line);
    final end = line + 1 < lines.count
        ? lines.startOfLine(line + 1)
        : _controller.text.length;
    return TextRange(start: start, end: end);
  }

  /// 按可视行上下移动光标；返回新偏移，无法移动时返回 null。
  int? moveVertically(int offset, int direction, {double pageHeight = 0}) {
    if (_segments.isEmpty) return null;
    final caret = _caretRectInContent(offset);
    final delta = direction < 0
        ? -(pageHeight > 0 ? pageHeight : _lineHeight)
        : (pageHeight > 0 ? pageHeight : _lineHeight);
    final targetY = caret.top + caret.height / 2 + delta;
    final textLen = _controller.text.length;
    if (targetY < _padding.top) return 0;
    if (targetY > _padding.top + (_totalHeight - _padding.vertical)) {
      return textLen;
    }
    final contentY = targetY - _padding.top;
    _TextSegment? seg;
    for (final s in _segments) {
      if (contentY >= s.top && contentY < s.top + s.height) {
        seg = s;
        break;
      }
    }
    seg ??= contentY < 0 ? _segments.first : _segments.last;
    final local = Offset(
      caret.left - _padding.left,
      (contentY - seg.top).clamp(0.0, math.max(0.0, seg.height - 0.01)),
    );
    final pos = seg.painter.getPositionForOffset(local);
    return (seg.start + pos.offset).clamp(0, textLen);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final scroll = _scrollOffset();
    final visibleTop = scroll;
    final visibleBottom =
        scroll + (_viewportHeight > 0 ? _viewportHeight : _totalHeight);
    final selection = _controller.selection;
    final composing = _controller.value.composing;

    final visible = <_TextSegment>[];
    for (final seg in _segments) {
      final segTop = _padding.top + seg.top;
      final segBottom = segTop + seg.height;
      if (segBottom < visibleTop || segTop > visibleBottom) continue;
      visible.add(seg);
    }

    // 选区（画在文字下面），只算视口内的段。
    if (selection.isValid && !selection.isCollapsed) {
      final paint = Paint()..color = _selectionColor;
      for (final seg in visible) {
        final a = math.max(selection.start, seg.start);
        final b = math.min(selection.end, seg.end);
        if (b <= a) continue;
        final local = TextSelection(
          baseOffset: a - seg.start,
          extentOffset: b - seg.start,
        );
        for (final box in seg.painter.getBoxesForSelection(local)) {
          canvas.drawRect(
            Rect.fromLTRB(
              offset.dx + _padding.left + box.left,
              offset.dy + _padding.top + seg.top + box.top,
              offset.dx + _padding.left + box.right,
              offset.dy + _padding.top + seg.top + box.bottom,
            ),
            paint,
          );
        }
      }
    }

    // 文本。
    for (final seg in visible) {
      seg.painter.paint(
        canvas,
        offset + Offset(_padding.left, _padding.top + seg.top),
      );
    }

    // IME 组合态下划线。
    if (composing.isValid && !composing.isCollapsed) {
      final paint = Paint()
        ..color = _cursorColor.withValues(alpha: 0.7)
        ..strokeWidth = 1.5;
      for (final seg in visible) {
        final a = math.max(composing.start, seg.start);
        final b = math.min(composing.end, seg.end);
        if (b <= a) continue;
        final local = TextSelection(
          baseOffset: a - seg.start,
          extentOffset: b - seg.start,
        );
        for (final box in seg.painter.getBoxesForSelection(local)) {
          final y = offset.dy + _padding.top + seg.top + box.bottom - 1;
          canvas.drawLine(
            Offset(offset.dx + _padding.left + box.left, y),
            Offset(offset.dx + _padding.left + box.right, y),
            paint,
          );
        }
      }
    }

    // 光标。
    if (_showCursor && _hasFocus && selection.isValid && selection.isCollapsed) {
      final rect = _caretRectInContent(selection.baseOffset).shift(offset);
      final paint = Paint()..color = _cursorColor;
      canvas.drawRect(
        Rect.fromLTWH(rect.left, rect.top, _cursorWidth, rect.height),
        paint,
      );
    }
  }

  @override
  bool hitTestSelf(Offset position) => true;
}

class _SegmentedText extends LeafRenderObjectWidget {
  const _SegmentedText({
    super.key,
    required this.controller,
    required this.style,
    required this.strutStyle,
    required this.textDirection,
    required this.textScaler,
    required this.locale,
    required this.isDark,
    required this.padding,
    required this.cursorColor,
    required this.selectionColor,
    required this.scrollController,
    required this.viewportHeight,
    required this.showCursor,
    required this.hasFocus,
    required this.cursorWidth,
  });

  final EelSyntaxTextEditingController controller;
  final TextStyle style;
  final StrutStyle strutStyle;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final Locale? locale;
  final bool isDark;
  final EdgeInsets padding;
  final Color cursorColor;
  final Color selectionColor;
  final ScrollController scrollController;
  final double viewportHeight;
  final bool showCursor;
  final bool hasFocus;
  final double cursorWidth;

  @override
  RenderSegmentedEditor createRenderObject(BuildContext context) {
    return RenderSegmentedEditor(
      controller: controller,
      style: style,
      strutStyle: strutStyle,
      textDirection: textDirection,
      textScaler: textScaler,
      locale: locale,
      isDark: isDark,
      padding: padding,
      cursorColor: cursorColor,
      selectionColor: selectionColor,
      scrollController: scrollController,
      viewportHeight: viewportHeight,
      showCursor: showCursor,
      hasFocus: hasFocus,
      cursorWidth: cursorWidth,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    RenderSegmentedEditor renderObject,
  ) {
    renderObject
      ..controller = controller
      ..style = style
      ..strutStyle = strutStyle
      ..textDirection = textDirection
      ..textScaler = textScaler
      ..locale = locale
      ..isDark = isDark
      ..padding = padding
      ..cursorColor = cursorColor
      ..selectionColor = selectionColor
      ..scrollController = scrollController
      ..viewportHeight = viewportHeight
      ..showCursor = showCursor
      ..hasFocus = hasFocus
      ..cursorWidth = cursorWidth;
  }
}

/// 大单行脚本的分段段落编辑器。
class SegmentedCodeEditor extends StatefulWidget {
  const SegmentedCodeEditor({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.scrollController,
    required this.style,
    required this.strutStyle,
    required this.cursorColor,
    required this.selectionColor,
    this.padding = const EdgeInsets.all(16),
    this.autofocus = false,
    this.onChanged,
    this.cursorWidth = 2.5,
  });

  final EelSyntaxTextEditingController controller;
  final FocusNode focusNode;
  final ScrollController scrollController;
  final TextStyle style;
  final StrutStyle strutStyle;
  final Color cursorColor;
  final Color selectionColor;
  final EdgeInsets padding;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final double cursorWidth;

  @override
  State<SegmentedCodeEditor> createState() => _SegmentedCodeEditorState();
}

class _SegmentedCodeEditorState extends State<SegmentedCodeEditor> {
  final GlobalKey _renderKey = GlobalKey();
  final ValueNotifier<bool> _cursorVisible = ValueNotifier<bool>(true);
  Timer? _blinkTimer;
  bool _hasFocus = false;
  int _tapCount = 0;
  Offset? _lastTapPosition;
  Duration? _lastTapTime;
  int? _dragAnchor;
  bool _dragging = false;
  KeyEventResult Function(FocusNode, KeyEvent)? _previousOnKeyEvent;

  RenderSegmentedEditor? get _renderObject {
    final ro = _renderKey.currentContext?.findRenderObject();
    return ro is RenderSegmentedEditor ? ro : null;
  }

  @override
  void initState() {
    super.initState();
    _hasFocus = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChanged);
    _installKeyHandler();
    widget.controller.addListener(_onControllerChanged);
    if (_hasFocus) _startBlink();
  }

  @override
  void didUpdateWidget(covariant SegmentedCodeEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChanged);
      _restoreKeyHandler(oldWidget.focusNode);
      widget.focusNode.addListener(_onFocusChanged);
      _installKeyHandler();
      _hasFocus = widget.focusNode.hasFocus;
      if (_hasFocus) {
        _startBlink();
      } else {
        _stopBlink();
      }
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChanged);
    _restoreKeyHandler(widget.focusNode);
    widget.controller.removeListener(_onControllerChanged);
    _blinkTimer?.cancel();
    _cursorVisible.dispose();
    super.dispose();
  }

  void _installKeyHandler() {
    _previousOnKeyEvent = widget.focusNode.onKeyEvent;
    widget.focusNode.onKeyEvent = _handleKeyEvent;
  }

  void _restoreKeyHandler(FocusNode node) {
    if (node.onKeyEvent == _handleKeyEvent) {
      node.onKeyEvent = _previousOnKeyEvent;
    }
  }

  void _onFocusChanged() {
    final focused = widget.focusNode.hasFocus;
    if (focused == _hasFocus) return;
    _hasFocus = focused;
    if (focused) {
      _startBlink();
    } else {
      _stopBlink();
    }
    if (mounted) setState(() {});
  }

  void _startBlink() {
    _blinkTimer?.cancel();
    _cursorVisible.value = true;
    _blinkTimer = Timer.periodic(const Duration(milliseconds: 530), (_) {
      if (_hasFocus) _cursorVisible.value = !_cursorVisible.value;
    });
  }

  void _stopBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = null;
    _cursorVisible.value = true;
  }

  void _onControllerChanged() {
    if (_hasFocus) _startBlink();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      final key = event.logicalKey;
      final isUp = key == LogicalKeyboardKey.arrowUp;
      final isDown = key == LogicalKeyboardKey.arrowDown;
      final isPageUp = key == LogicalKeyboardKey.pageUp;
      final isPageDown = key == LogicalKeyboardKey.pageDown;
      if (isUp || isDown || isPageUp || isPageDown) {
        final ro = _renderObject;
        if (ro != null) {
          final selection = widget.controller.selection;
          if (selection.isValid) {
            final shift = HardwareKeyboard.instance.isShiftPressed;
            final direction = (isUp || isPageUp) ? -1 : 1;
            final page = (isPageUp || isPageDown) ? ro.viewportHeight : 0.0;
            int? target;
            if (!shift && !selection.isCollapsed) {
              target = direction < 0 ? selection.start : selection.end;
            } else {
              target = ro.moveVertically(
                selection.extentOffset,
                direction,
                pageHeight: page,
              );
            }
            if (target != null) {
              final base = shift ? selection.baseOffset : target;
              widget.controller.selection = TextSelection(
                baseOffset: base,
                extentOffset: target,
              );
              return KeyEventResult.handled;
            }
          }
        }
      }
    }
    final prev = _previousOnKeyEvent;
    if (prev != null) return prev(node, event);
    return KeyEventResult.ignored;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent &&
        !HardwareKeyboard.instance.isControlPressed) {
      GestureBinding.instance.pointerSignalResolver.register(event, (event) {
        final e = event as PointerScrollEvent;
        final ctrl = widget.scrollController;
        if (!ctrl.hasClients) return;
        final pos = ctrl.position;
        final target = (pos.pixels + e.scrollDelta.dy)
            .clamp(pos.minScrollExtent, pos.maxScrollExtent)
            .toDouble();
        if ((target - pos.pixels).abs() > 0.01) ctrl.jumpTo(target);
      });
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    final ro = _renderObject;
    if (ro == null) return;
    widget.focusNode.requestFocus();
    final pos = event.localPosition;
    final now = event.timeStamp;
    if (_lastTapTime != null &&
        _lastTapPosition != null &&
        now - _lastTapTime! < const Duration(milliseconds: 300) &&
        (pos - _lastTapPosition!).distance < 20) {
      _tapCount++;
    } else {
      _tapCount = 1;
    }
    _lastTapTime = now;
    _lastTapPosition = pos;
    final textPos = ro.getPositionForViewportOffset(pos);
    final offset = textPos.offset;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (_tapCount == 1) {
      if (shift) {
        final base = widget.controller.selection.isValid
            ? widget.controller.selection.baseOffset
            : offset;
        widget.controller.selection = TextSelection(
          baseOffset: base,
          extentOffset: offset,
        );
      } else {
        widget.controller.selection =
            TextSelection.collapsed(offset: offset);
      }
      _dragAnchor = shift
          ? (widget.controller.selection.isValid
              ? widget.controller.selection.baseOffset
              : offset)
          : offset;
      _dragging = true;
    } else if (_tapCount == 2) {
      final range = ro.wordBoundaryAt(offset);
      widget.controller.selection = TextSelection(
        baseOffset: range.start,
        extentOffset: range.end,
      );
      _dragging = true;
      _dragAnchor = range.start;
    } else {
      final range = ro.lineRangeAt(offset);
      widget.controller.selection = TextSelection(
        baseOffset: range.start,
        extentOffset: range.end,
      );
      _dragging = false;
      _dragAnchor = null;
    }
    _startBlink();
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_dragging || _dragAnchor == null) return;
    final ro = _renderObject;
    if (ro == null) return;
    final pos = ro.getPositionForViewportOffset(event.localPosition);
    widget.controller.selection = TextSelection(
      baseOffset: _dragAnchor!,
      extentOffset: pos.offset,
    );
  }

  void _onPointerUp(PointerUpEvent event) {
    _dragging = false;
    _dragAnchor = null;
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _dragging = false;
    _dragAnchor = null;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textScaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final textDirection = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportHeight =
            constraints.maxHeight.isFinite ? constraints.maxHeight : 0.0;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerSignal: _onPointerSignal,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: Stack(
            children: [
              SingleChildScrollView(
                controller: widget.scrollController,
                physics: const NeverScrollableScrollPhysics(),
                child: ValueListenableBuilder<bool>(
                  valueListenable: _cursorVisible,
                  builder: (context, cursorVisible, _) => _SegmentedText(
                    key: _renderKey,
                    controller: widget.controller,
                    style: widget.style,
                    strutStyle: widget.strutStyle,
                    textDirection: textDirection,
                    textScaler: textScaler,
                    locale: locale,
                    isDark: isDark,
                    padding: widget.padding,
                    cursorColor: widget.cursorColor,
                    selectionColor: widget.selectionColor,
                    scrollController: widget.scrollController,
                    viewportHeight: viewportHeight,
                    showCursor: cursorVisible && _hasFocus,
                    hasFocus: _hasFocus,
                    cursorWidth: widget.cursorWidth,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                width: 1,
                height: 1,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    maxWidth: 1000000,
                    maxHeight: 100,
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: 0,
                        child: EditableText(
                          controller: widget.controller,
                          focusNode: widget.focusNode,
                          autofocus: widget.autofocus,
                          style: widget.style.copyWith(color: Colors.transparent),
                          strutStyle: widget.strutStyle,
                          textDirection: textDirection,
                          locale: locale,
                          textScaler: textScaler,
                          cursorColor: Colors.transparent,
                          backgroundCursorColor: Colors.transparent,
                          selectionColor: Colors.transparent,
                          showCursor: false,
                          maxLines: null,
                          minLines: null,
                          expands: false,
                          scrollPhysics: const NeverScrollableScrollPhysics(),
                          rendererIgnoresPointer: true,
                          enableInteractiveSelection: true,
                          showSelectionHandles: false,
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.newline,
                          autocorrect: false,
                          enableSuggestions: false,
                          smartDashesType: SmartDashesType.disabled,
                          smartQuotesType: SmartQuotesType.disabled,
                          onChanged: widget.onChanged,
                        ),
                      ),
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
