/*
 * segmented_editor.dart — 脚本编辑器的分段段落编辑器（2026-12-28 立项）
 *
 * 背景：TextField 的 RenderEditable 把整段文本交给 SkParagraph 排版。
 * 200KB 单行脚本会被折成上千个可视行，首帧与字号缩放约 0.9s 花在单行
 * 断行上（见 .ai/memory/2026-12-27.md）。根治方向是把文本切成多个
 * 段落分别排版：每个段落只做局部断行，成本随段长而不是全文长度增长。
 *
 * 当前范围（本文件）：
 *   - 接管全部脚本（单行与多行、小脚本与大脚本）；小脚本自然只产生一段。
 *   - 显示层：RenderSegmentedEditor 把文本按 8KB 左右切成段（优先在
 *     换行/空白处切），每段一个 TextPainter，按段高累加布局；只绘制
 *     视口内的段。语法高亮由 EelSyntaxHighlighter.buildRuns 一次算出，
 *     再按段切片，跨段 token 的样式不会丢。
 *   - 输入层：一个不可见、超宽（maxWidth 1e6、maxLines: null）的
 *     EditableText 作为输入代理，复用 Flutter 的键盘/IME/剪贴板/撤销栈；
 *     超宽布局让 200KB 单行文本不发生软换行，同时保留换行输入能力。
 *     它只负责文本与选区状态，不参与显示。显示层监听同一个
 *     EelSyntaxTextEditingController。
 *   - 指针/键盘：显示层自己处理点选、拖选、双击选词、三击选行、滚轮
 *     滚动、拖拽自动滚动、选择手柄、桌面右键菜单与上下方向键（按分段后的
 *     可视行移动）；左右/Home/End/复制粘贴等交给输入代理。
 *   - 可访问性：显示层提供 Semantics 文本域节点与 setText/setSelection/
 *     光标移动/复制剪切粘贴动作；隐藏输入代理排除语义避免重复朗读。
 */
// ignore_for_file: prefer_initializing_formals
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'eel_editor_support.dart';

/// 单段目标字符数。段越小单段排版越快，但段边界会引入额外换行；
/// 8KB 在 200KB 单行脚本上约 25 段，实测额外高度约 0.7%。
const int kSegmentedChunkChars = 8 * 1024;

/// 超大脚本阈值：超过后只排版视口附近段落，其余段落按行数/折行估算
/// 高度（滚动到附近再按需排版）。中/小脚本仍全量精确排版，几何与既有
/// 测试口径不变；400KB 级脚本的缩放/主题切换从整稿重排（约 200ms+）
/// 降到只排可见段（约数毫秒）。
const int kSegmentedLazyThreshold = 256 * 1024;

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

  /// 超大脚本按需排版：未进入视口前为 null，高度为估算值。
  TextPainter? painter;
  double top;
  double height;
}

/// 一次分段排版的结果；可先由 dry layout 构建，再由 performLayout 接管，
/// 避免 dry layout 修改已提交的段落或重复排版。
class _SegmentBuild {
  _SegmentBuild({
    required this.segments,
    required this.totalHeight,
    required this.lineHeight,
    required this.contentWidth,
    required this.text,
    required this.errorLines,
    required this.style,
    required this.strutStyle,
    required this.textDirection,
    required this.textScaler,
    required this.locale,
    required this.isDark,
  });

  final List<_TextSegment> segments;
  final double totalHeight;
  final double lineHeight;
  final double contentWidth;
  final String text;
  final Set<int> errorLines;
  final TextStyle style;
  final StrutStyle strutStyle;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final Locale? locale;
  final bool isDark;

  bool matches({
    required double contentWidth,
    required String text,
    required Set<int> errorLines,
    required TextStyle style,
    required StrutStyle strutStyle,
    required TextDirection textDirection,
    required TextScaler textScaler,
    required Locale? locale,
    required bool isDark,
  }) {
    return this.contentWidth == contentWidth &&
        this.text == text &&
        this.errorLines.length == errorLines.length &&
        this.errorLines.containsAll(errorLines) &&
        this.style == style &&
        this.strutStyle == strutStyle &&
        this.textDirection == textDirection &&
        this.textScaler == textScaler &&
        this.locale == locale &&
        this.isDark == isDark;
  }

  void dispose() {
    for (final s in segments) {
      s.painter?.dispose();
      s.painter = null;
    }
    segments.clear();
  }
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
      // 段尾若停在换行符前，把换行并入本段：下一段以换行开头会被
      // TextPainter 排成一个额外空行，行号与总高都会错位。
      if (end < text.length) {
        final unit = text.codeUnitAt(end);
        if (unit == 0x0A) {
          end++;
        } else if (unit == 0x0D) {
          end++;
          if (end < text.length && text.codeUnitAt(end) == 0x0A) end++;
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
    required bool showSelectionHandles,
    required double cursorWidth,
    VoidCallback? onGeometryChanged,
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
        _showSelectionHandles = showSelectionHandles,
        _cursorWidth = cursorWidth,
        _onGeometryChanged = onGeometryChanged;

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
  bool _showSelectionHandles;
  double _cursorWidth;
  VoidCallback? _onGeometryChanged;
  bool _geometryCallbackScheduled = false;
  bool _relayoutScheduled = false;

  final List<_TextSegment> _segments = [];
  _SegmentBuild? _dryCache;
  double _totalHeight = 0;
  double _lineHeight = 0;
  double _contentWidth = 0;
  bool _segmentsDirty = true;

  // 文本相关缓存：缩放/主题切换只改样式与颜色，不重复分词/切段。
  String? _tokenCacheText;
  List<EelToken> _tokenCache = const [];
  String? _errorCacheText;
  Set<int>? _errorCacheLines;
  List<(int, int)> _errorRangeCache = const [];
  String? _splitCacheText;
  List<(int, int)> _splitCache = const [];
  List<EelToken> _activeTokens = const [];
  List<(int, int)> _activeErrorRanges = const [];
  bool _activeColorOnly = false;
  bool _lazy = false;
  double _activeCharWidth = 7.0;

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

  bool get showSelectionHandles => _showSelectionHandles;
  set showSelectionHandles(bool value) {
    if (_showSelectionHandles == value) return;
    _showSelectionHandles = value;
    markNeedsPaint();
  }

  double get cursorWidth => _cursorWidth;
  set cursorWidth(double value) {
    if (_cursorWidth == value) return;
    _cursorWidth = value;
    markNeedsPaint();
  }

  VoidCallback? get onGeometryChanged => _onGeometryChanged;
  set onGeometryChanged(VoidCallback? value) {
    if (_onGeometryChanged == value) return;
    _onGeometryChanged = value;
  }

  double get preferredLineHeight => _lineHeight;

  int get segmentCount => _segments.length;

  /// 当前已真正排版的段数（超大脚本按需排版时小于 segmentCount）。
  int get laidOutSegmentCount =>
      _segments.where((s) => s.painter != null).length;

  /// 各段覆盖的文本区间（测试与诊断用）。
  List<(int, int)> get segmentRanges =>
      [for (final s in _segments) (s.start, s.end)];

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
    _disposeDryCache();
    _disposeSegments();
    super.dispose();
  }

  void _disposeDryCache() {
    _dryCache?.dispose();
    _dryCache = null;
  }

  void _disposeSegments() {
    for (final s in _segments) {
      s.painter?.dispose();
      s.painter = null;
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
    if (_lazy && attached && _hasUnbuiltVisible()) {
      markNeedsLayout();
    }
  }

  double _widthFor(BoxConstraints constraints) {
    if (constraints.hasBoundedWidth) return constraints.maxWidth;
    if (constraints.minWidth.isFinite) return constraints.minWidth;
    return 0;
  }

  bool _inputsMatch({
    required double contentWidth,
    required String text,
    required Set<int> errorLines,
  }) {
    final lastErrors = _lastErrorLines;
    return !_segmentsDirty &&
        _lastContentWidth == contentWidth &&
        _lastText == text &&
        lastErrors != null &&
        lastErrors.length == errorLines.length &&
        lastErrors.containsAll(errorLines) &&
        _lastStyle == _style &&
        _lastStrutStyle == _strutStyle &&
        _lastTextDirection == _textDirection &&
        _lastTextScaler == _textScaler &&
        _lastLocale == _locale &&
        _lastIsDark == _isDark;
  }

  List<EelToken> _tokensFor(String text) {
    if (identical(_tokenCacheText, text)) return _tokenCache;
    final tokens = EelSyntaxHighlighter.tokenize(text);
    _tokenCacheText = text;
    _tokenCache = tokens;
    return tokens;
  }

  List<(int, int)> _errorRangesFor(String text, Set<int> errors) {
    final cachedLines = _errorCacheLines;
    if (identical(_errorCacheText, text) &&
        cachedLines != null &&
        cachedLines.length == errors.length &&
        cachedLines.containsAll(errors)) {
      return _errorRangeCache;
    }
    final ranges = EelSyntaxHighlighter.errorRangesFor(text, errors);
    _errorCacheText = text;
    _errorCacheLines = Set<int>.unmodifiable(errors);
    _errorRangeCache = ranges;
    return ranges;
  }

  List<(int, int)> _splitFor(String text) {
    if (identical(_splitCacheText, text)) return _splitCache;
    final ranges = _splitSegments(text);
    _splitCacheText = text;
    _splitCache = ranges;
    return ranges;
  }

  ({TextPainter painter, double height}) _layoutSegment(
    int start,
    int end,
    double contentWidth,
    String text,
    List<EelToken> allTokens,
    List<(int, int)> allErrorRanges,
    bool colorOnly,
  ) {
    final runs = EelSyntaxHighlighter.buildRunsInRange(
      text: text,
      start: start,
      end: end,
      baseStyle: _style,
      isDark: _isDark,
      allTokens: allTokens,
      allErrorRanges: allErrorRanges,
      colorOnly: colorOnly,
    );
    final children = <InlineSpan>[];
    for (final run in runs) {
      if (run.end <= start || run.start >= end) continue;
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
    var height = painter.height;
    // 非末段若以换行结尾，TextPainter 会把换行后的空行也算进高度；
    // 这个空行由下一段的首行承接，这里扣掉一行，避免每个段边界多一行。
    if (end < text.length && end > start) {
      final lastUnit = text.codeUnitAt(end - 1);
      if (lastUnit == 0x0A || lastUnit == 0x0D) {
        final lineHeight = painter.preferredLineHeight;
        if (height > lineHeight) height -= lineHeight;
      }
    }
    return (painter: painter, height: height);
  }

  double _measureLineHeight(double contentWidth) {
    final tp = TextPainter(
      text: TextSpan(text: 'M', style: _style),
      textDirection: _textDirection,
      textScaler: _textScaler,
      locale: _locale,
      strutStyle: _strutStyle,
      maxLines: 1,
    )..layout(maxWidth: contentWidth);
    final h = tp.preferredLineHeight;
    tp.dispose();
    return h > 0 ? h : 16.0;
  }

  double _measureCharWidth(double contentWidth) {
    const sample = 'MMMMMMMMMMMMMMMMMMMM';
    final tp = TextPainter(
      text: TextSpan(text: sample, style: _style),
      textDirection: _textDirection,
      textScaler: _textScaler,
      locale: _locale,
      strutStyle: _strutStyle,
      maxLines: 1,
    )..layout(maxWidth: contentWidth);
    final w = tp.width / sample.length;
    tp.dispose();
    return w > 0.1 ? w : 7.0;
  }

  double _estimateSegmentHeight(
    String text,
    int start,
    int end,
    double lineHeight,
    double charWidth,
    double contentWidth,
  ) {
    final maxChars = math.max(1, (contentWidth / charWidth).floor());
    final slice = text.substring(start, end);
    final parts = slice.split('\n');
    // 段尾换行不产生本段额外行（与 _layoutSegment 扣一行同口径）。
    final endWithNewline = slice.isNotEmpty && slice.endsWith('\n');
    var count = endWithNewline ? parts.length - 1 : parts.length;
    if (count < 0) count = 0;
    var visualLines = 0;
    for (var i = 0; i < count; i++) {
      final line = parts[i];
      final len = line.endsWith('\r') ? line.length - 1 : line.length;
      visualLines += len <= maxChars ? 1 : ((len + maxChars - 1) ~/ maxChars);
    }
    if (visualLines < 1) visualLines = 1;
    return visualLines * lineHeight;
  }

  void _recomputeTops(List<_TextSegment> segments) {
    var top = 0.0;
    for (final seg in segments) {
      seg.top = top;
      top += seg.height;
    }
  }

  TextPainter? _ensurePainter(_TextSegment seg) {
    if (seg.painter != null) return seg.painter;
    if (!_lazy) return null;
    final text = _controller.text;
    final built = _layoutSegment(
      seg.start,
      seg.end,
      _contentWidth > 0 ? _contentWidth : 1.0,
      text,
      _activeTokens,
      _activeErrorRanges,
      _activeColorOnly,
    );
    seg.painter = built.painter;
    final oldHeight = seg.height;
    seg.height = built.height;
    if ((oldHeight - built.height).abs() > 0.01) {
      _recomputeTops(_segments);
      var top = 0.0;
      for (final s in _segments) {
        top += s.height;
      }
      _totalHeight = _padding.vertical + top;
      if (attached && !_relayoutScheduled) {
        _relayoutScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _relayoutScheduled = false;
          if (attached && !debugNeedsLayout) markNeedsLayout();
        });
      }
    }
    return seg.painter;
  }

  bool _hasUnbuiltVisible() {
    if (_segments.isEmpty) return false;
    final viewTop = _scrollOffset() - _padding.top;
    final vh = _viewportHeight > 0 ? _viewportHeight : 600.0;
    final viewBottom = viewTop + vh;
    for (final seg in _segments) {
      if (seg.top + seg.height < viewTop) continue;
      if (seg.top > viewBottom) break;
      if (seg.painter == null) return true;
    }
    return false;
  }

  bool _ensureVisibleBuilt() {
    if (!_lazy || _segments.isEmpty) return false;
    final viewTop = _scrollOffset() - _padding.top;
    final vh = _viewportHeight > 0 ? _viewportHeight : 600.0;
    // 上下各多排一段，减少连续滚动时逐帧补排。
    final viewBottom = viewTop + vh;
    final toBuild = <_TextSegment>[];
    _TextSegment? before;
    _TextSegment? after;
    for (final seg in _segments) {
      final segBottom = seg.top + seg.height;
      if (segBottom < viewTop) {
        before = seg;
        continue;
      }
      if (seg.top > viewBottom) {
        after = seg;
        break;
      }
      if (seg.painter == null) toBuild.add(seg);
    }
    if (before != null && before.painter == null) toBuild.add(before);
    if (after != null && after.painter == null) toBuild.add(after);
    if (toBuild.isEmpty) return false;
    final text = _controller.text;
    for (final seg in toBuild) {
      final built = _layoutSegment(
        seg.start,
        seg.end,
        _contentWidth > 0 ? _contentWidth : 1.0,
        text,
        _activeTokens,
        _activeErrorRanges,
        _activeColorOnly,
      );
      seg.painter?.dispose();
      seg.painter = built.painter;
      seg.height = built.height;
    }
    _recomputeTops(_segments);
    var top = 0.0;
    for (final s in _segments) {
      top += s.height;
    }
    _totalHeight = _padding.vertical + top;
    return true;
  }

  _SegmentBuild _buildSegments(double contentWidth) {
    final text = _controller.text;
    final errors = _controller.errorLines;
    final allTokens = _tokensFor(text);
    final allErrorRanges = _errorRangesFor(text, errors);
    // 大脚本只保留颜色、去掉粗体/斜体：每段颜色仍全量着色，但 SkParagraph
    // 的字体效果 run 成本高 3–10 倍，全稿字体效果会让导入/滚动排版明显卡顿。
    final colorOnly = text.length > 128 * 1024;
    final lazy = text.length > kSegmentedLazyThreshold;
    _activeTokens = allTokens;
    _activeErrorRanges = allErrorRanges;
    _activeColorOnly = colorOnly;
    _lazy = lazy;
    final ranges = _splitFor(text);
    final segments = <_TextSegment>[];
    if (!lazy) {
      var top = 0.0;
      for (final (start, end) in ranges) {
        final built = _layoutSegment(
          start,
          end,
          contentWidth,
          text,
          allTokens,
          allErrorRanges,
          colorOnly,
        );
        segments.add(_TextSegment(
          start: start,
          end: end,
          painter: built.painter,
          top: top,
          height: built.height,
        ));
        top += built.height;
      }
    } else {
      final lineHeight = _measureLineHeight(contentWidth);
      final charWidth = _measureCharWidth(contentWidth);
      _activeCharWidth = charWidth;
      var top = 0.0;
      for (final (start, end) in ranges) {
        final height = _estimateSegmentHeight(
          text,
          start,
          end,
          lineHeight,
          charWidth,
          contentWidth,
        );
        segments.add(_TextSegment(
          start: start,
          end: end,
          painter: null,
          top: top,
          height: height,
        ));
        top += height;
      }
      final viewTop = _scrollOffset() - _padding.top;
      final vh = _viewportHeight > 0 ? _viewportHeight : 600.0;
      final viewBottom = viewTop + vh;
      _TextSegment? before;
      _TextSegment? after;
      final visible = <_TextSegment>[];
      for (final seg in segments) {
        final segBottom = seg.top + seg.height;
        if (segBottom < viewTop) {
          before = seg;
          continue;
        }
        if (seg.top > viewBottom) {
          after = seg;
          break;
        }
        visible.add(seg);
      }
      if (before != null) visible.add(before);
      if (after != null) visible.add(after);
      for (final seg in visible) {
        final built = _layoutSegment(
          seg.start,
          seg.end,
          contentWidth,
          text,
          allTokens,
          allErrorRanges,
          colorOnly,
        );
        seg.painter = built.painter;
        seg.height = built.height;
      }
      _recomputeTops(segments);
      top = 0.0;
      for (final seg in segments) {
        top += seg.height;
      }
    }
    var lineHeight = 0.0;
    if (segments.isNotEmpty) {
      if (segments.first.painter != null) {
        lineHeight = segments.first.painter!.preferredLineHeight;
      } else {
        lineHeight = _measureLineHeight(contentWidth);
      }
    }
    if (!(lineHeight > 0)) {
      final tp = TextPainter(
        text: TextSpan(text: ' ', style: _style),
        textDirection: _textDirection,
        textScaler: _textScaler,
        locale: _locale,
        strutStyle: _strutStyle,
        maxLines: 1,
      )..layout(maxWidth: contentWidth);
      lineHeight = tp.preferredLineHeight;
      tp.dispose();
    }
    final build = _SegmentBuild(
      segments: segments,
      totalHeight: _padding.vertical +
          (segments.isEmpty ? 0.0 : segments.last.top + segments.last.height),
      lineHeight: lineHeight,
      contentWidth: contentWidth,
      text: text,
      errorLines: Set<int>.unmodifiable(errors),
      style: _style,
      strutStyle: _strutStyle,
      textDirection: _textDirection,
      textScaler: _textScaler,
      locale: _locale,
      isDark: _isDark,
    );
    return build;
  }

  void _ensureSegments(double width) {
    final contentWidth = math.max(1.0, width - _padding.horizontal);
    final text = _controller.text;
    final errors = _controller.errorLines;
    if (_inputsMatch(
      contentWidth: contentWidth,
      text: text,
      errorLines: errors,
    )) {
      if (_lazy && _ensureVisibleBuilt()) {
        if (_onGeometryChanged != null && !_geometryCallbackScheduled) {
          _geometryCallbackScheduled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _geometryCallbackScheduled = false;
            if (attached) _onGeometryChanged?.call();
          });
        }
      }
      return;
    }
    final dry = _dryCache;
    _SegmentBuild build;
    if (dry != null &&
        dry.matches(
          contentWidth: contentWidth,
          text: text,
          errorLines: errors,
          style: _style,
          strutStyle: _strutStyle,
          textDirection: _textDirection,
          textScaler: _textScaler,
          locale: _locale,
          isDark: _isDark,
        )) {
      _dryCache = null;
      build = dry;
    } else {
      _disposeDryCache();
      build = _buildSegments(contentWidth);
    }
    _disposeSegments();
    _segments.addAll(build.segments);
    build.segments.clear();
    _totalHeight = build.totalHeight;
    _lineHeight = build.lineHeight;
    _contentWidth = build.contentWidth;
    _lastText = build.text;
    _lastErrorLines = build.errorLines;
    _lastStyle = build.style;
    _lastStrutStyle = build.strutStyle;
    _lastTextDirection = build.textDirection;
    _lastTextScaler = build.textScaler;
    _lastLocale = build.locale;
    _lastIsDark = build.isDark;
    _lastContentWidth = build.contentWidth;
    _segmentsDirty = false;
    if (_lazy && _ensureVisibleBuilt()) {
      _totalHeight = _padding.vertical +
          (_segments.isEmpty ? 0.0 : _segments.last.top + _segments.last.height);
    }
    if (_onGeometryChanged != null && !_geometryCallbackScheduled) {
      _geometryCallbackScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _geometryCallbackScheduled = false;
        if (attached) _onGeometryChanged?.call();
      });
    }
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final width = _widthFor(constraints);
    final contentWidth = math.max(1.0, width - _padding.horizontal);
    final text = _controller.text;
    final errors = _controller.errorLines;
    final double height;
    if (_inputsMatch(
      contentWidth: contentWidth,
      text: text,
      errorLines: errors,
    )) {
      if (_lazy) _ensureVisibleBuilt();
      height = _totalHeight;
    } else {
      final dry = _dryCache;
      if (dry != null &&
          dry.matches(
            contentWidth: contentWidth,
            text: text,
            errorLines: errors,
            style: _style,
            strutStyle: _strutStyle,
            textDirection: _textDirection,
            textScaler: _textScaler,
            locale: _locale,
            isDark: _isDark,
          )) {
        height = dry.totalHeight;
      } else {
        _disposeDryCache();
        final build = _buildSegments(contentWidth);
        _dryCache = build;
        height = build.totalHeight;
      }
    }
    return constraints.constrain(Size(width, height));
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
    final painter = _ensurePainter(seg);
    if (painter == null) return Rect.zero;
    final local = (offset - seg.start).clamp(0, seg.end - seg.start);
    final caret = painter.getOffsetForCaret(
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

  /// 当前滚动偏移（内容坐标 → 视口坐标的平移量）。
  double get scrollOffset => _scrollOffset();

  /// 内容坐标（含 padding、不含滚动偏移）下的组合态首矩形。
  Rect? composingRectInContent(TextRange composing) {
    if (!composing.isValid || composing.isCollapsed) return null;
    final boxes = boxesForComposing(composing);
    if (boxes.isEmpty) return null;
    final first = boxes.first;
    final scroll = _scrollOffset();
    return Rect.fromLTRB(
      first.left,
      first.top + scroll,
      first.right,
      first.bottom + scroll,
    );
  }

  Rect _handleRectFor(int offset) {
    final caret = caretRect(offset);
    return Rect.fromCircle(
      center: Offset(caret.left, caret.bottom + 8),
      radius: 7,
    );
  }

  /// 选择手柄矩形（视口局部坐标）；无选区或未显示手柄时为空。
  List<Rect> selectionHandleRects() {
    final sel = _controller.selection;
    if (!sel.isValid || sel.isCollapsed) return const [];
    return [_handleRectFor(sel.start), _handleRectFor(sel.end)];
  }

  /// 命中测试：返回 0 表示起点手柄、1 表示终点手柄、null 表示未命中。
  int? selectionHandleAt(Offset viewportPosition) {
    if (!_showSelectionHandles || !_hasFocus) return null;
    final sel = _controller.selection;
    if (!sel.isValid || sel.isCollapsed) return null;
    if (_handleRectFor(sel.start).inflate(5).contains(viewportPosition)) return 0;
    if (_handleRectFor(sel.end).inflate(5).contains(viewportPosition)) return 1;
    return null;
  }

  /// 内容坐标（含 padding）下任意偏移的光标顶边。
  double? topOfOffset(int offset) {
    if (_segments.isEmpty) return null;
    return _caretRectInContent(offset).top;
  }

  /// 内容坐标下逻辑行 [index] 的顶边。
  double? topOfLine(int index) {
    final starts = _controller.lineIndex.starts;
    if (index < 0 || index >= starts.length) return null;
    final lineStart = starts[index];
    final seg = _segmentForOffset(lineStart, preferNext: true);
    if (seg == null) return null;
    if (seg.painter == null && _lazy) {
      // 超大脚本未排版段：按估算行数给出行顶（行号栏二分查找/滚动定位
      // 只查行顶，不能为了查一行把 8KB 段真的排出来）。
      if (lineStart <= seg.start) return _padding.top + seg.top;
      final prefixHeight = _estimateSegmentHeight(
        _controller.text,
        seg.start,
        lineStart,
        _lineHeight > 0 ? _lineHeight : 16.0,
        _activeCharWidth,
        _contentWidth > 0 ? _contentWidth : 1.0,
      );
      return _padding.top + seg.top + prefixHeight;
    }
    final painter = _ensurePainter(seg);
    if (painter == null) return null;
    final local = (lineStart - seg.start).clamp(0, seg.end - seg.start);
    final caret = painter.getOffsetForCaret(
      TextPosition(offset: local),
      Rect.fromLTWH(0, 0, _cursorWidth, _lineHeight),
    );
    return _padding.top + seg.top + caret.dy;
  }

  /// 段内选区矩形：裁掉段尾换行产生的空行盒，避免跨段选区在下一段
  /// 首行重复画一层。
  List<TextBox> _boxesForSegment(_TextSegment seg, TextSelection local) {
    final out = <TextBox>[];
    final painter = _ensurePainter(seg);
    if (painter == null) return out;
    for (final box in painter.getBoxesForSelection(
      local,
      boxHeightStyle: ui.BoxHeightStyle.max,
    )) {
      if (box.top >= seg.height - 0.01) continue;
      final top = math.min(box.top, seg.height);
      final bottom = math.min(box.bottom, seg.height);
      if (bottom <= top) continue;
      out.add(TextBox.fromLTRBD(box.left, top, box.right, bottom, box.direction));
    }
    return out;
  }

  /// 把段内选区裁剪到视口可见的文本范围；返回 null 表示该段不在视口内。
  /// 超大选区跨很多行时，避免对整段调用 getBoxesForSelection 生成视口外矩形。
  TextSelection? _visibleLocalSelection(
    _TextSegment seg,
    TextSelection local,
    double segTop, {
    double? viewportTop,
    double? viewportBottom,
  }) {
    if (viewportTop != null && segTop + seg.height < viewportTop) {
      return null;
    }
    if (viewportBottom != null && segTop > viewportBottom) {
      return null;
    }
    var a = local.start;
    var b = local.end;
    final painter = _ensurePainter(seg);
    if (painter == null) return null;
    if (viewportTop != null && segTop < viewportTop) {
      final y = (viewportTop - segTop).clamp(0.0, seg.height);
      final pos = painter.getPositionForOffset(Offset(0, y));
      a = math.max(a, pos.offset);
    }
    if (viewportBottom != null && segTop + seg.height > viewportBottom) {
      final y = (viewportBottom - segTop).clamp(0.0, seg.height);
      final pos = painter.getPositionForOffset(Offset(_contentWidth, y));
      b = math.min(b, pos.offset);
    }
    if (b <= a) return null;
    return TextSelection(baseOffset: a, extentOffset: b);
  }

  List<TextBox> _boxesForRange(
    int start,
    int end, {
    double? viewportTop,
    double? viewportBottom,
  }) {
    if (_segments.isEmpty || end <= start) return const [];
    final textLen = _controller.text.length;
    final s = start.clamp(0, textLen);
    final e = end.clamp(0, textLen);
    if (e <= s) return const [];
    final scroll = _scrollOffset();
    final out = <TextBox>[];
    var lo = 0, hi = _segments.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_segments[mid].end <= s) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var i = lo; i < _segments.length; i++) {
      final seg = _segments[i];
      if (seg.start >= e) break;
      final segTop = _padding.top + seg.top - scroll;
      final a = math.max(s, seg.start);
      final b = math.min(e, seg.end);
      if (b <= a) continue;
      final local = TextSelection(
        baseOffset: a - seg.start,
        extentOffset: b - seg.start,
      );
      final visibleLocal = _visibleLocalSelection(
        seg,
        local,
        segTop,
        viewportTop: viewportTop,
        viewportBottom: viewportBottom,
      );
      if (visibleLocal == null) continue;
      for (final box in _boxesForSegment(seg, visibleLocal)) {
        final top = segTop + box.top;
        final bottom = segTop + box.bottom;
        if (viewportTop != null && bottom < viewportTop - 0.01) continue;
        if (viewportBottom != null && top > viewportBottom + 0.01) continue;
        out.add(TextBox.fromLTRBD(
          _padding.left + box.left,
          top,
          _padding.left + box.right,
          bottom,
          box.direction,
        ));
      }
    }
    return out;
  }

  /// 视口局部坐标（相对渲染对象原点、已减滚动偏移）下的选区矩形。
  List<TextBox> boxesForSelection(
    TextSelection selection, {
    double? viewportTop,
    double? viewportBottom,
  }) {
    if (!selection.isValid || selection.isCollapsed) return const [];
    return _boxesForRange(
      selection.start,
      selection.end,
      viewportTop: viewportTop,
      viewportBottom: viewportBottom,
    );
  }

  /// 视口局部坐标下的 IME 组合态矩形（组合态下划线绘制与测试共用）。
  List<TextBox> boxesForComposing(TextRange composing) {
    if (!composing.isValid || composing.isCollapsed) return const [];
    return _boxesForRange(composing.start, composing.end);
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
      final painter = _ensurePainter(first);
      final pos = painter?.getPositionForOffset(Offset(0, localY));
      startOffset = (first.start + (pos?.offset ?? 0)).clamp(0, textLen);
    }
    int endOffset;
    if (identical(last, _segments.last) &&
        bottom >= _padding.top + last.top + last.height) {
      endOffset = textLen;
    } else {
      final localY = (bottom - (_padding.top + last.top))
          .clamp(0.0, math.max(0.0, last.height - 0.01))
          .toDouble();
      final painter = _ensurePainter(last);
      final pos = painter?.getPositionForOffset(Offset(_contentWidth, localY));
      endOffset = (last.start + (pos?.offset ?? last.end - last.start))
          .clamp(0, textLen);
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
    final painter = _ensurePainter(seg);
    if (painter == null) return TextPosition(offset: seg.start);
    final pos = painter.getPositionForOffset(local);
    final global = (seg.start + pos.offset).clamp(0, _controller.text.length);
    return TextPosition(offset: global, affinity: pos.affinity);
  }

  /// 文本偏移 → 词边界（双击选词）。
  TextRange wordBoundaryAt(int offset) {
    final seg = _segmentForOffset(offset);
    if (seg == null) return TextRange(start: offset, end: offset);
    final painter = _ensurePainter(seg);
    if (painter == null) return TextRange(start: offset, end: offset);
    final local = (offset - seg.start).clamp(0, seg.end - seg.start);
    final range = painter.getWordBoundary(TextPosition(offset: local));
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
    final painter = _ensurePainter(seg);
    if (painter == null) return null;
    final pos = painter.getPositionForOffset(local);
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

    // 选区（画在文字下面），只算视口内的段与可见行。
    if (selection.isValid && !selection.isCollapsed) {
      final paint = Paint()..color = _selectionColor;
      for (final seg in visible) {
        final a = math.max(selection.start, seg.start);
        final b = math.min(selection.end, seg.end);
        if (b <= a) continue;
        final segTop = _padding.top + seg.top;
        final local = TextSelection(
          baseOffset: a - seg.start,
          extentOffset: b - seg.start,
        );
        final visibleLocal = _visibleLocalSelection(
          seg,
          local,
          segTop,
          viewportTop: visibleTop,
          viewportBottom: visibleBottom,
        );
        if (visibleLocal == null) continue;
        for (final box in _boxesForSegment(seg, visibleLocal)) {
          final top = segTop + box.top;
          final bottom = segTop + box.bottom;
          if (bottom < visibleTop || top > visibleBottom) continue;
          canvas.drawRect(
            Rect.fromLTRB(
              offset.dx + _padding.left + box.left,
              offset.dy + top,
              offset.dx + _padding.left + box.right,
              offset.dy + bottom,
            ),
            paint,
          );
        }
      }
    }

    // 文本。
    for (final seg in visible) {
      final painter = _ensurePainter(seg);
      painter?.paint(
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
        final segTop = _padding.top + seg.top;
        final local = TextSelection(
          baseOffset: a - seg.start,
          extentOffset: b - seg.start,
        );
        final visibleLocal = _visibleLocalSelection(
          seg,
          local,
          segTop,
          viewportTop: visibleTop,
          viewportBottom: visibleBottom,
        );
        if (visibleLocal == null) continue;
        for (final box in _boxesForSegment(seg, visibleLocal)) {
          final bottom = segTop + box.bottom;
          if (bottom < visibleTop || segTop + box.top > visibleBottom) continue;
          final y = offset.dy + bottom - 1;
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

    // 选择手柄（触屏/显式开启时）：画在光标下方，命中测试在 State 里。
    if (_showSelectionHandles &&
        _hasFocus &&
        selection.isValid &&
        !selection.isCollapsed) {
      final handlePaint = Paint()..color = _cursorColor;
      final stemPaint = Paint()
        ..color = _cursorColor
        ..strokeWidth = 1.5;
      for (final caretOffset in [selection.start, selection.end]) {
        final caret = caretRect(caretOffset).shift(offset);
        final center = Offset(caret.left, caret.bottom + 8);
        canvas.drawLine(Offset(caret.left, caret.bottom), center, stemPaint);
        canvas.drawCircle(center, 6, handlePaint);
      }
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
    required this.showSelectionHandles,
    required this.cursorWidth,
    this.onGeometryChanged,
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
  final bool showSelectionHandles;
  final double cursorWidth;
  final VoidCallback? onGeometryChanged;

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
      showSelectionHandles: showSelectionHandles,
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
      ..showSelectionHandles = showSelectionHandles
      ..cursorWidth = cursorWidth
      ..onGeometryChanged = onGeometryChanged;
  }
}

/// 脚本编辑器的分段段落编辑器（单行/多行、小脚本/大脚本共用）。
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
    this.showSelectionHandles,
    this.semanticsLabel,
    this.onGeometryChanged,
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

  /// 是否绘制/响应选择手柄；缺省按平台（Android/iOS 显示，桌面不显示）。
  final bool? showSelectionHandles;

  /// 语义树文本域标签（屏幕阅读器用）。
  final String? semanticsLabel;

  /// 段落几何重新排版后的回调（宿主用来刷新行号栏等派生视图）。
  final VoidCallback? onGeometryChanged;

  @override
  State<SegmentedCodeEditor> createState() => _SegmentedCodeEditorState();
}

class _SegmentedCodeEditorState extends State<SegmentedCodeEditor>
    with SingleTickerProviderStateMixin {
  final GlobalKey _renderKey = GlobalKey();
  final GlobalKey _stackKey = GlobalKey();
  final GlobalKey<EditableTextState> _hiddenEditorKey =
      GlobalKey<EditableTextState>();
  final ValueNotifier<bool> _cursorVisible = ValueNotifier<bool>(true);
  Timer? _blinkTimer;
  bool _hasFocus = false;
  int _tapCount = 0;
  Offset? _lastTapPosition;
  Duration? _lastTapTime;
  int? _dragAnchor;
  bool _dragging = false;
  Offset? _lastDragPosition;
  Timer? _autoScrollTimer;
  int _autoScrollDirection = 0;
  double _viewportHeight = 0;
  KeyEventResult Function(FocusNode, KeyEvent)? _previousOnKeyEvent;
  Offset _imeOffset = Offset.zero;
  bool _imeUpdateScheduled = false;
  Size? _lastImeSize;
  List<double>? _lastImeTransform;
  ContextMenuController? _contextMenuController;
  Timer? _longPressTimer;
  Offset? _longPressStart;
  bool _revealScheduled = false;
  bool _touchScrolling = false;
  bool _longPressSelecting = false;
  int? _pendingTouchTapOffset;
  late final AnimationController _flingController;

  // 隐藏输入代理（只负责键盘/IME/撤销，不参与显示）的样式固定，不随
  // 编辑器字号缩放/主题切换变化：否则每次缩放/换主题都会让它重排整篇
  // 大脚本（400KB 单行约 100ms+），成为卡顿主因。IME 候选窗定位通过
  // 可见编辑器光标矩形反推 transform，不依赖隐藏代理的字号。
  static const TextStyle _kHiddenProxyStyle = TextStyle(
    fontSize: 12.5,
    height: 1.5,
    color: Colors.transparent,
  );
  static const StrutStyle _kHiddenProxyStrut = StrutStyle(
    fontSize: 12.5,
    height: 1.5,
    forceStrutHeight: true,
  );

  RenderSegmentedEditor? get _renderObject {
    final ro = _renderKey.currentContext?.findRenderObject();
    return ro is RenderSegmentedEditor ? ro : null;
  }

  @override
  void initState() {
    super.initState();
    _flingController = AnimationController.unbounded(vsync: this)
      ..addListener(_onFlingTick);
    _hasFocus = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChanged);
    widget.scrollController.addListener(_onScrollChanged);
    _installKeyHandler();
    widget.controller.addListener(_onControllerChanged);
    if (_hasFocus) _startBlink();
    _scheduleImeProxyUpdate();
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
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_onScrollChanged);
      widget.scrollController.addListener(_onScrollChanged);
    }
    _scheduleImeProxyUpdate();
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChanged);
    widget.scrollController.removeListener(_onScrollChanged);
    _restoreKeyHandler(widget.focusNode);
    widget.controller.removeListener(_onControllerChanged);
    _stopAutoScroll();
    _stopFling();
    _cancelLongPress();
    _hideContextMenu();
    _blinkTimer?.cancel();
    _flingController.dispose();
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
    if (!focused) _hideContextMenu();
    _scheduleImeProxyUpdate();
    if (focused) _scheduleRevealCaret();
    if (mounted) setState(() {});
  }

  void _onScrollChanged() {
    if (!_longPressSelecting) _hideContextMenu();
    _scheduleImeProxyUpdate();
  }

  void _onFlingTick() {
    if (!mounted) return;
    final ctrl = widget.scrollController;
    if (!ctrl.hasClients) return;
    final pos = ctrl.position;
    final target = _flingController.value
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if ((target - pos.pixels).abs() > 0.01) ctrl.jumpTo(target);
  }

  void _stopFling() {
    if (_flingController.isAnimating) _flingController.stop();
  }

  void _onHiddenTapOutside(PointerDownEvent event) {
    final stack = _stackKey.currentContext?.findRenderObject();
    if (stack is RenderBox && stack.hasSize) {
      final rect = stack.localToGlobal(Offset.zero) & stack.size;
      if (rect.contains(event.position)) return;
    }
    widget.focusNode.unfocus();
  }

  void _scheduleRevealCaret() {
    if (_revealScheduled) return;
    _revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealScheduled = false;
      if (!mounted) return;
      _revealCaret();
    });
  }

  void _revealCaret() {
    if (!_hasFocus || _dragging || _autoScrollTimer != null) return;
    final ro = _renderObject;
    final ctrl = widget.scrollController;
    if (ro == null || !ctrl.hasClients) return;
    final selection = widget.controller.selection;
    if (!selection.isValid) return;
    final offset = selection.isCollapsed
        ? selection.baseOffset
        : selection.extentOffset;
    final caret = ro.caretRectInContent(offset);
    final pos = ctrl.position;
    final viewport = pos.viewportDimension;
    if (viewport <= 0) return;
    final current = pos.pixels;
    double? target;
    if (caret.top < current + 4) {
      target = caret.top - 4;
    } else if (caret.bottom > current + viewport - 4) {
      target = caret.bottom - viewport + 4;
    }
    if (target == null) return;
    target = target.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
    if ((target - current).abs() < 0.5) return;
    ctrl.jumpTo(target);
  }

  void _cancelLongPress() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _longPressStart = null;
  }

  void _startLongPress(Offset position) {
    _cancelLongPress();
    _longPressStart = position;
    _longPressTimer = Timer(const Duration(milliseconds: 500), () {
      _longPressTimer = null;
      if (!mounted) return;
      final ro = _renderObject;
      if (ro == null) return;
      final start = _longPressStart;
      _longPressStart = null;
      if (start == null) return;
      _touchScrolling = false;
      _longPressSelecting = true;
      _pendingTouchTapOffset = null;
      _tapCount = 0;
      _lastTapTime = null;
      _lastTapPosition = null;
      final textPos = ro.getPositionForViewportOffset(start);
      final range = ro.wordBoundaryAt(textPos.offset);
      // 长按选区要显示首尾选择手柄（手柄绘制依赖焦点态）；桌面/外接键
      // 盘不会因此弹软键盘，移动端长按选词后也允许直接复制/全选。
      widget.focusNode.requestFocus();
      widget.controller.selection = TextSelection(
        baseOffset: range.start,
        extentOffset: range.end,
      );
      // 长按触发选区后继续拖动即扩选（主流移动端编辑器语义）。
      _dragging = true;
      _dragAnchor = range.start;
      _lastDragPosition = start;
      _startBlink();
      _showSelectionContextMenu(ro);
    });
  }

  void _showSelectionContextMenu(RenderSegmentedEditor ro) {
    final boxes = ro.boxesForSelection(widget.controller.selection);
    Offset? primary;
    Offset? secondary;
    if (boxes.isNotEmpty) {
      final first = boxes.first;
      final last = boxes.last;
      // boxesForSelection 返回视口局部坐标（已减滚动偏移），直接转全局。
      primary = ro.localToGlobal(Offset(
        (first.left + first.right) / 2,
        first.top,
      ));
      secondary = ro.localToGlobal(Offset(
        (last.left + last.right) / 2,
        last.bottom,
      ));
    }
    _showContextMenu(
      primary ?? ro.localToGlobal(Offset.zero),
      secondaryAnchor: secondary,
    );
  }

  void _hideContextMenu() {
    final controller = _contextMenuController;
    _contextMenuController = null;
    controller?.remove();
  }

  void _showContextMenu(Offset anchor, {Offset? secondaryAnchor}) {
    final hidden = _hiddenEditorKey.currentState;
    if (hidden == null) return;
    hidden.clipboardStatus.update();
    _hideContextMenu();
    late final ContextMenuController controller;
    controller = ContextMenuController(onRemove: () {
      if (identical(_contextMenuController, controller)) {
        _contextMenuController = null;
      }
    });
    _contextMenuController = controller;
    controller.show(
      context: context,
      contextMenuBuilder: (overlayContext) => _buildContextMenu(
        overlayContext,
        controller,
        anchor,
        secondaryAnchor,
      ),
    );
  }

  Widget _buildContextMenu(
    BuildContext overlayContext,
    ContextMenuController controller,
    Offset anchor,
    Offset? secondaryAnchor,
  ) {
    final hidden = _hiddenEditorKey.currentState;
    if (hidden == null) return const SizedBox.shrink();
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: controller.remove,
            onSecondaryTap: controller.remove,
            child: const SizedBox.expand(),
          ),
        ),
        ValueListenableBuilder<ClipboardStatus>(
          valueListenable: hidden.clipboardStatus,
          builder: (context, _, _) {
            final items = <ContextMenuButtonItem>[];
            for (final item in hidden.contextMenuButtonItems) {
              final onPressed = item.onPressed;
              items.add(
                onPressed == null
                    ? item
                    : item.copyWith(onPressed: () {
                        controller.remove();
                        onPressed();
                      }),
              );
            }
            if (items.isEmpty) return const SizedBox.shrink();
            return TextFieldTapRegion(
              child: AdaptiveTextSelectionToolbar.buttonItems(
                anchors: TextSelectionToolbarAnchors(
                  primaryAnchor: anchor,
                  secondaryAnchor: secondaryAnchor,
                ),
                buttonItems: items,
              ),
            );
          },
        ),
      ],
    );
  }

  void _scheduleImeProxyUpdate() {
    if (_imeUpdateScheduled) return;
    _imeUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _imeUpdateScheduled = false;
      if (!mounted) return;
      _updateImeProxy();
    });
  }

  void _updateImeProxy() {
    final ro = _renderObject;
    final hidden = _hiddenEditorKey.currentState?.renderEditable;
    final stack = _stackKey.currentContext?.findRenderObject();
    if (ro == null ||
        hidden == null ||
        stack is! RenderBox ||
        !stack.hasSize ||
        !hidden.attached ||
        !hidden.hasSize) {
      return;
    }
    final value = widget.controller.value;
    final composing = value.composing;
    Rect? visibleContent;
    Rect? hiddenLocal;
    if (composing.isValid && !composing.isCollapsed) {
      final visible = ro.composingRectInContent(composing);
      final local = hidden.getRectForComposingRange(composing);
      if (visible != null && local != null) {
        visibleContent = visible;
        hiddenLocal = local;
      }
    }
    if (visibleContent == null || hiddenLocal == null) {
      final selection = value.selection;
      final offset = selection.isValid ? selection.start : 0;
      visibleContent = ro.caretRectInContent(offset);
      // Windows/Linux/iOS 的 setMarkedTextRect 在无组合态时发送 offset 0 的
      // 光标矩形；macOS 的 setCaretRect 发送 selection.start。按平台对齐
      // 隐藏代理的锚点，保证候选窗/光标矩形经 transform 后落在可见位置。
      final anchorOffset = switch (defaultTargetPlatform) {
        TargetPlatform.windows ||
        TargetPlatform.linux ||
        TargetPlatform.iOS => 0,
        TargetPlatform.macOS ||
        TargetPlatform.android ||
        TargetPlatform.fuchsia => offset,
      };
      hiddenLocal = hidden.getLocalRectForCaret(
        TextPosition(offset: anchorOffset),
      );
    }
    final visibleGlobal = ro.localToGlobal(visibleContent.topLeft);
    final target = stack.globalToLocal(visibleGlobal);
    final next = target - hiddenLocal.topLeft;
    final changed = (next - _imeOffset).distance > 0.5;
    if (changed) {
      setState(() => _imeOffset = next);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _sendImeTransformIfNeeded(force: true);
      });
    } else {
      _sendImeTransformIfNeeded();
    }
  }

  void _sendImeTransformIfNeeded({bool force = false}) {
    final hidden = _hiddenEditorKey.currentState?.renderEditable;
    if (hidden == null || !hidden.attached || !hidden.hasSize) return;
    final size = hidden.size;
    final transform = hidden.getTransformTo(null);
    final storage = transform.storage;
    if (!force &&
        _lastImeSize == size &&
        listEquals(_lastImeTransform, storage)) {
      return;
    }
    _lastImeSize = size;
    _lastImeTransform = List<double>.of(storage);
    unawaited(_invokeImeTransform(size, transform));
  }

  Future<void> _invokeImeTransform(Size size, Matrix4 transform) async {
    try {
      await SystemChannels.textInput.invokeMethod<void>(
        'TextInput.setEditableSizeAndTransform',
        <String, dynamic>{
          'width': size.width,
          'height': size.height,
          'transform': transform.storage,
        },
      );
    } catch (e) {
      // swallow: 平台未连接输入客户端时 setEditableSizeAndTransform 会拒绝，下一次焦点/布局变化会重发
    }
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
    // 长按拖选扩选期间不隐藏菜单（旧实现每 move 触发 controller 通知
    // 把刚弹出的菜单立刻收掉，用户看到“一闪而过/不弹出”）。
    if (!_longPressSelecting) _hideContextMenu();
    _scheduleImeProxyUpdate();
    _scheduleRevealCaret();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.escape && _contextMenuController != null) {
        _hideContextMenu();
        return KeyEventResult.handled;
      }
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
      _hideContextMenu();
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
    final isTouch = event.kind == PointerDeviceKind.touch ||
        event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
    // A-08：触屏按下不立刻聚焦（滑动浏览不应弹键盘）；等 pointer up 确认
    // 是单击且未滚动/未长按选择后再聚焦。鼠标/触控板保持按下即聚焦。
    if (!isTouch) widget.focusNode.requestFocus();
    _stopAutoScroll();
    _stopFling();
    _cancelLongPress();
    _touchScrolling = false;
    _longPressSelecting = false;
    _pendingTouchTapOffset = null;
    final pos = event.localPosition;
    _lastDragPosition = pos;
    final isSecondary = (event.buttons & kSecondaryButton) != 0 ||
        (event.buttons & kSecondaryStylusButton) != 0;
    if (isSecondary) {
      final textPos = ro.getPositionForViewportOffset(pos);
      final sel = widget.controller.selection;
      final inside = sel.isValid &&
          !sel.isCollapsed &&
          textPos.offset >= sel.start &&
          textPos.offset <= sel.end;
      if (!inside) {
        widget.controller.selection =
            TextSelection.collapsed(offset: textPos.offset);
      }
      _dragging = false;
      _dragAnchor = null;
      _lastDragPosition = null;
      _startBlink();
      _showContextMenu(event.position);
      return;
    }
    _hideContextMenu();
    final handle = ro.selectionHandleAt(pos);
    if (handle != null) {
      final sel = widget.controller.selection;
      _dragging = true;
      _dragAnchor = handle == 0 ? sel.end : sel.start;
      _startBlink();
      return;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final now = event.timeStamp;
    if (shift) {
      // Shift+点击是扩选，不参与双击/三击计数。
      _tapCount = 1;
      _lastTapTime = null;
      _lastTapPosition = null;
    } else if (_lastTapTime != null &&
        _lastTapPosition != null &&
        now - _lastTapTime! < const Duration(milliseconds: 300) &&
        (pos - _lastTapPosition!).distance < 20) {
      _tapCount++;
      _lastTapTime = now;
      _lastTapPosition = pos;
    } else {
      _tapCount = 1;
      _lastTapTime = now;
      _lastTapPosition = pos;
    }
    final textPos = ro.getPositionForViewportOffset(pos);
    final offset = textPos.offset;
    if (isTouch && !shift) {
      // A-08：触摸单指滑动默认滚动脚本，不拖选；只有长按才进入选区。
      if (_tapCount == 1) {
        _pendingTouchTapOffset = offset;
        _dragging = false;
        _dragAnchor = null;
      } else if (_tapCount == 2) {
        final range = ro.wordBoundaryAt(offset);
        widget.controller.selection = TextSelection(
          baseOffset: range.start,
          extentOffset: range.end,
        );
        _dragging = false;
        _dragAnchor = null;
      } else {
        final range = ro.lineRangeAt(offset);
        widget.controller.selection = TextSelection(
          baseOffset: range.start,
          extentOffset: range.end,
        );
        _dragging = false;
        _dragAnchor = null;
      }
    } else if (_tapCount == 1) {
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
    if (isTouch) {
      _startLongPress(pos);
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    _lastDragPosition = event.localPosition;
    final longPressStart = _longPressStart;
    if (longPressStart != null &&
        (event.localPosition - longPressStart).distance > 8) {
      _cancelLongPress();
      _pendingTouchTapOffset = null;
    }
    if (!_dragging || _dragAnchor == null) return;
    final ro = _renderObject;
    if (ro == null) return;
    final pos = ro.getPositionForViewportOffset(event.localPosition);
    widget.controller.selection = TextSelection(
      baseOffset: _dragAnchor!,
      extentOffset: pos.offset,
    );
    _updateAutoScroll(event.localPosition);
  }

  void _onPointerUp(PointerUpEvent event) {
    _cancelLongPress();
    _stopAutoScroll();
    final wasLongPress = _longPressSelecting;
    final pendingTap = _pendingTouchTapOffset;
    if (pendingTap != null && !_touchScrolling && !wasLongPress) {
      widget.controller.selection =
          TextSelection.collapsed(offset: pendingTap);
      widget.focusNode.requestFocus();
      _startBlink();
    }
    _pendingTouchTapOffset = null;
    _dragging = false;
    _dragAnchor = null;
    _lastDragPosition = null;
    _touchScrolling = false;
    _longPressSelecting = false;
    if (wasLongPress && mounted) {
      final ro = _renderObject;
      final sel = widget.controller.selection;
      if (ro != null && sel.isValid && !sel.isCollapsed) {
        _showSelectionContextMenu(ro);
      }
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _cancelLongPress();
    _stopAutoScroll();
    _pendingTouchTapOffset = null;
    _dragging = false;
    _dragAnchor = null;
    _lastDragPosition = null;
    _touchScrolling = false;
    _longPressSelecting = false;
  }

  void _onTouchVerticalDragStart(DragStartDetails details) {
    if (_longPressSelecting) return;
    _stopFling();
    // 注意：无 onTap 竞争时 Flutter 的拖拽识别器在纯点按/静止长按也会
    // 立刻回调 onStart；这里不得取消长按计时器（否则没有父滚动竞争时
    // 长按选词永远不触发），等真正有位移的 pointer move/update 再取消。
  }

  void _onTouchVerticalDragUpdate(DragUpdateDetails details) {
    if (_longPressSelecting) return;
    if (!_touchScrolling) {
      _touchScrolling = true;
      _pendingTouchTapOffset = null;
      _tapCount = 0;
      _lastTapTime = null;
      _lastTapPosition = null;
      _hideContextMenu();
    }
    final ctrl = widget.scrollController;
    if (!ctrl.hasClients) return;
    final pos = ctrl.position;
    final delta = details.primaryDelta ?? 0.0;
    final target = (pos.pixels - delta)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if ((target - pos.pixels).abs() > 0.01) ctrl.jumpTo(target);
  }

  void _onTouchVerticalDragEnd(DragEndDetails details) {
    _touchScrolling = false;
    if (_longPressSelecting) return;
    // A-08：滑动松手带惯性（ClampingScrollSimulation），不再一松手急停。
    final velocity = details.velocity.pixelsPerSecond.dy;
    if (velocity.abs() < 50) return;
    final ctrl = widget.scrollController;
    if (!ctrl.hasClients) return;
    final pos = ctrl.position;
    if (pos.maxScrollExtent - pos.minScrollExtent < 1) return;
    _flingController.stop();
    _flingController.value = pos.pixels;
    _flingController.animateWith(
      ClampingScrollSimulation(position: pos.pixels, velocity: -velocity),
    );
  }

  void _updateAutoScroll(Offset localPosition) {
    if (!_dragging) {
      _stopAutoScroll();
      return;
    }
    final height = _viewportHeight;
    if (height <= 0) return;
    const edge = 28.0;
    int direction = 0;
    if (localPosition.dy < edge) {
      direction = -1;
    } else if (localPosition.dy > height - edge) {
      direction = 1;
    }
    if (direction == 0) {
      _stopAutoScroll();
      return;
    }
    _autoScrollDirection = direction;
    _autoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _autoScrollTick(),
    );
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollDirection = 0;
  }

  void _autoScrollTick() {
    if (!_dragging || _autoScrollDirection == 0) {
      _stopAutoScroll();
      return;
    }
    final ctrl = widget.scrollController;
    if (!ctrl.hasClients) return;
    final pos = ctrl.position;
    final target = (pos.pixels + _autoScrollDirection * 24.0)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if ((target - pos.pixels).abs() <= 0.01) return;
    ctrl.jumpTo(target);
    final ro = _renderObject;
    final pointer = _lastDragPosition;
    if (ro != null && pointer != null && _dragAnchor != null) {
      final textPos = ro.getPositionForViewportOffset(pointer);
      widget.controller.selection = TextSelection(
        baseOffset: _dragAnchor!,
        extentOffset: textPos.offset,
      );
    }
  }

  void _setSelectionFromSemantics(TextSelection selection) {
    final text = widget.controller.text;
    final base = selection.baseOffset.clamp(0, text.length);
    final extent = selection.extentOffset.clamp(0, text.length);
    widget.controller.selection = TextSelection(
      baseOffset: base,
      extentOffset: extent,
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
    widget.focusNode.requestFocus();
  }

  void _setTextFromSemantics(String text) {
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    widget.onChanged?.call(text);
    widget.focusNode.requestFocus();
  }

  void _moveCursorByCharacter(bool extendSelection, int delta) {
    final text = widget.controller.text;
    final sel = widget.controller.selection;
    final base = sel.isValid ? sel.baseOffset : 0;
    final extent = sel.isValid ? sel.extentOffset : 0;
    final target = (extent + delta).clamp(0, text.length);
    widget.controller.selection = extendSelection
        ? TextSelection(baseOffset: base, extentOffset: target)
        : TextSelection.collapsed(offset: target);
    widget.focusNode.requestFocus();
  }

  void _copySelection() {
    final sel = widget.controller.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final text = widget.controller.text;
    final start = sel.start.clamp(0, text.length);
    final end = sel.end.clamp(0, text.length);
    if (end <= start) return;
    unawaited(Clipboard.setData(ClipboardData(text: text.substring(start, end))));
  }

  void _cutSelection() {
    final sel = widget.controller.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final text = widget.controller.text;
    final start = sel.start.clamp(0, text.length);
    final end = sel.end.clamp(0, text.length);
    if (end <= start) return;
    final selected = text.substring(start, end);
    unawaited(Clipboard.setData(ClipboardData(text: selected)));
    final next = text.replaceRange(start, end, '');
    widget.controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start),
    );
    widget.onChanged?.call(next);
  }

  void _pasteClipboard() {
    unawaited(() async {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final pasted = data?.text;
      if (pasted == null || pasted.isEmpty) return;
      final text = widget.controller.text;
      final sel = widget.controller.selection;
      final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
      final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
      final next = text.replaceRange(start, end, pasted);
      widget.controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: start + pasted.length),
      );
      widget.onChanged?.call(next);
    }());
  }

  @override
  Widget build(BuildContext context) {
    _scheduleImeProxyUpdate();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textScaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final textDirection = Directionality.of(context);
    // 与 EditableText 同口径：strut 缺失字段从 style 继承（如
    // leadingDistribution），否则同一份 style 在分段编辑器里会偏移 1px。
    final effectiveStrut = widget.strutStyle.inheritFromTextStyle(widget.style);
    return LayoutBuilder(
      builder: (context, constraints) {
        _scheduleImeProxyUpdate();
        final viewportHeight =
            constraints.maxHeight.isFinite ? constraints.maxHeight : 0.0;
        _viewportHeight = viewportHeight;
        final showHandles = widget.showSelectionHandles ??
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS);
        final display = ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: const <PointerDeviceKind>{},
          ),
          child: SingleChildScrollView(
            controller: widget.scrollController,
            physics: const ClampingScrollPhysics(),
            child: ValueListenableBuilder<bool>(
            valueListenable: _cursorVisible,
            builder: (context, cursorVisible, _) => _SegmentedText(
              key: _renderKey,
              controller: widget.controller,
              style: widget.style,
              strutStyle: effectiveStrut,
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
              showSelectionHandles: showHandles,
              cursorWidth: widget.cursorWidth,
              onGeometryChanged: () {
                _scheduleImeProxyUpdate();
                widget.onGeometryChanged?.call();
              },
            ),
          ),
          ),
        );
        return MouseRegion(
          cursor: SystemMouseCursors.text,
          child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          supportedDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.stylus,
            PointerDeviceKind.invertedStylus,
          },
          onVerticalDragStart: _onTouchVerticalDragStart,
          onVerticalDragUpdate: _onTouchVerticalDragUpdate,
          onVerticalDragEnd: _onTouchVerticalDragEnd,
          onVerticalDragCancel: () => _touchScrolling = false,
          child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerSignal: _onPointerSignal,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: Stack(
            key: _stackKey,
            children: [
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: widget.controller,
                child: display,
                builder: (context, value, child) => Semantics(
                  container: true,
                  textField: true,
                  multiline: true,
                  readOnly: false,
                  focusable: true,
                  focused: _hasFocus,
                  textDirection: textDirection,
                  label: widget.semanticsLabel,
                  value: value.text,
                  onTap: () => widget.focusNode.requestFocus(),
                  onSetSelection: _setSelectionFromSemantics,
                  onSetText: _setTextFromSemantics,
                  onMoveCursorForwardByCharacter: (extend) =>
                      _moveCursorByCharacter(extend, 1),
                  onMoveCursorBackwardByCharacter: (extend) =>
                      _moveCursorByCharacter(extend, -1),
                  onCopy: _copySelection,
                  onCut: _cutSelection,
                  onPaste: _pasteClipboard,
                  child: child,
                ),
              ),
              Positioned(
                left: _imeOffset.dx,
                top: _imeOffset.dy,
                width: 1,
                height: 1,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    maxWidth: 1000000,
                    maxHeight: double.infinity,
                    child: ExcludeSemantics(
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: 0,
                          child: NotificationListener<ScrollMetricsNotification>(
                            onNotification: (_) => true,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (_) => true,
                              child: EditableText(
                            key: _hiddenEditorKey,
                            controller: widget.controller,
                            focusNode: widget.focusNode,
                            autofocus: widget.autofocus,
                            style: _kHiddenProxyStyle,
                            strutStyle: _kHiddenProxyStrut,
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
                            onTapOutside: _onHiddenTapOutside,
                            onChanged: widget.onChanged,
                          ),
                            ),
                          ),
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
      },
    );
  }
}
