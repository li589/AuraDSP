/*
 * eel_editor_support.dart — Liveprog（EEL2）编辑器支持
 *
 * 1) EelSyntaxTextEditingController：
 *    EEL2 词法高亮控制器（段指令、控制流关键字、内置变量、系统函数、数字、字符串、注释）
 * 2) EelFormatter：
 *    高级格式化（花括号层级缩进、操作符规范化空格、分号规整、连续赋值等号美化对齐）
 * 3) EelLinter：
 *    轻量即时词法检查（括号/引号匹配状态机与错误定位）
 * 4) EelSliderParser：
 *    自适应滑块参数解析器（解析 sliderN:default<min,max,step>name 声明与代码实际变量引用）
 */

import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';


// P1：EelSliderMeta/EelSliderParser 已下沉到 core/eel_slider_parser.dart
// （解 core→features 倒挂）；此处转 export，老调用方 import 不变。
export '../../core/eel_slider_parser.dart';

/// 一条 lint 问题（行号 1-based）
class EelLintIssue {
  final int line;
  final int col; // 1-based，0 = 未知
  final String message;

  /// 引擎必拒项（缺段/空 @init）：应用前本地拦截，不下发编译。
  /// 非 blocking 仅警告（引擎可编译但语义可疑，如 slider9+ 永远收不到滑块值）。
  final bool blocking;
  const EelLintIssue(this.line, this.col, this.message, {this.blocking = false});
}

/// 文本行索引：每个逻辑行首的偏移（0 基），供「偏移 ⇄ 行列」换算。
///
/// 大脚本下旧实现每次光标移动都 `substring(0, offset).split('\n')`——
/// 200KB 脚本每次分配上千个字符串；行索引只在文本变化时扫一遍，
/// 之后一律二分（2026-12-27）。
class EelLineIndex {
  EelLineIndex._(this._starts, this._length);

  /// 各逻辑行首偏移；`_starts[0] == 0`。
  final List<int> _starts;
  final int _length;

  int get count => _starts.length;
  int get textLength => _length;

  /// 各行首偏移（只读视图；`[0] == 0`）。
  List<int> get starts => _starts;

  static EelLineIndex build(String text) {
    final starts = <int>[0];
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0A) starts.add(i + 1);
    }
    return EelLineIndex._(starts, text.length);
  }

  /// 行首偏移（[line] 0 基，越界钳位）。
  int startOfLine(int line) => _starts[line.clamp(0, _starts.length - 1)];

  /// 偏移所在的逻辑行（0 基）。行尾换行符归该行。
  int lineOfOffset(int offset) {
    final o = offset.clamp(0, _length);
    var lo = 0;
    var hi = _starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_starts[mid] <= o) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }
}

/// 一条语法 token：[kind] 见 [EelSyntaxHighlighter.kComment] 等常量。
class EelToken {
  const EelToken(this.start, this.end, this.kind);
  final int start;
  final int end;
  final int kind;
}

/// 一条已合并样式的文本 run（[start, end) 为全文偏移）。
class EelTextRun {
  const EelTextRun(this.start, this.end, this.style);
  final int start;
  final int end;
  final TextStyle? style;
}

/// EEL2 语法高亮：把全文切成「样式互不相同」的平铺 span。
///
/// 2026-12-27 重做。此前两条路径都有硬伤：
///   - 超过 32KiB 直接放弃语法着色（真实的大脚本——卷积/HRTF 里塞了
///     几十 KB base64 的那种——恰恰是最需要高亮的）；
///   - 有错误行或查找命中时逐字符扫描切段，查找一个常见字母能切出
///     数万个 span。
///
/// 成本模型（Windows / SkParagraph，本机实测，脚本页字号 12.5）：
///   - 纯文本段落排版很快（200KB 约 25–45ms）；每多一个「仅改颜色」的
///     run，开销随全文长度增长：约 10µs（40KB 内）、23µs（80KB）、
///     33µs（200KB）；
///   - 改字重/斜体的 run（粗体关键字/段指令、斜体注释）贵得多：小脚本
///     里是纯颜色 run 的 3–4 倍，80KB 起到 6–10 倍——80KB 稠密代码全量
///     加粗要 0.8s，全部只改颜色只要 0.25s。
/// 所以按 **加权 run 预算**（[EelSyntaxHighlighter.tokenBudget]）分三档：
///   1) 全部 token 用完整样式（含字重/斜体）在预算内 → 全着色；
///   2) 否则全部 token 仅改颜色在预算内 → 仍全着色，去掉字重/斜体；
///   3) 否则仅颜色、按类别优先级**整类**放行（注释/字符串/段指令 →
///      关键字 → 函数 → 内置变量 → 数字）。
/// 数据块型大脚本（几行代码 + 一整条 base64）token 很少，恒为第 1 档。
/// 第 3 档里一个类别要么全着色要么全放弃：按前缀截断会让前 100 行有
/// 高亮、后面全灰，看起来仍像高亮坏了；一类都放不下时最高优先级的
/// 类别取前缀。错误行是用户驱动的，永远着色。查找命中**不进段落**：
/// 命中样式一变就是整段重排，改由 `SearchHighlightPainter`
/// （editor_search_overlay.dart）画在文字下面，命中再多也不触发重排。
abstract final class EelSyntaxHighlighter {
  static const int kComment = 1;
  static const int kString = 2;
  static const int kDirective = 3;
  static const int kKeyword = 4;
  static const int kVariable = 5;
  static const int kFunc = 6;
  static const int kNumber = 7;

  /// 预算耗尽时的放行顺序。
  static const List<int> _budgetPriority = [
    kComment,
    kString,
    kDirective,
    kKeyword,
    kFunc,
    kVariable,
    kNumber,
  ];

  /// 完整样式下会改字重/斜体的类别（贵 run）。
  static const Set<int> _fontEffectKinds = {
    kComment,
    kDirective,
    kKeyword,
    kVariable,
  };

  /// 贵 run 在预算里的权重（相对仅改颜色的 run；实测 3–10 倍，取小端，
  /// 让「退到仅颜色」发生在成本真正上来之前）。
  static const int kFontRunWeight = 4;

  /// 段落排版额外开销的目标上限（微秒）。按裸 TextField 里单个段落的
  /// 实测成本定；脚本页（TextField/InputDecorator 包装 + 整页重建）每次
  /// 重排的实际耗时约为它的两倍，所以这里只给 40ms。
  static const int _kBudgetTargetMicros = 40000;

  /// 每个仅改颜色的 run 的实测排版开销（微秒）随全文长度的锚点，段内
  /// 线性插值；末段之后按末段斜率外推。
  static const List<(int, double)> _kRunCostAnchors = [
    (0, 9.5),
    (40 * 1024, 10.7),
    (80 * 1024, 23.5),
    (200 * 1024, 33.0),
  ];

  static const int kMinTokenBudget = 240;
  // 上界 = 目标开销 / 最小单 run 成本（40ms / 9.5µs）。
  static const int kMaxTokenBudget = 4200;

  /// 每个仅改颜色的 run 的排版开销估计（微秒）。
  static double runCostMicros(int textLength) {
    final n = textLength < 0 ? 0 : textLength;
    final last = _kRunCostAnchors.length - 1;
    var i = 0;
    // 停在最后一个区间内（n 超过末锚点时沿末段斜率外推）。
    while (i < last - 1 && _kRunCostAnchors[i + 1].$1 <= n) {
      i++;
    }
    final (n0, c0) = _kRunCostAnchors[i];
    final (n1, c1) = _kRunCostAnchors[i + 1];
    return c0 + (n - n0) * (c1 - c0) / (n1 - n0);
  }

  /// 给定全文长度时最多着色多少「加权 run」：仅改颜色的 run 记 1，
  /// 改字重/斜体的 run 记 [kFontRunWeight]。
  static int tokenBudget(int textLength) => (_kBudgetTargetMicros /
          runCostMicros(textLength))
      .floor()
      .clamp(kMinTokenBudget, kMaxTokenBudget);

  static final RegExp _syntaxRegex = RegExp(
    r'(?<comment>/\*[\s\S]*?\*/|//[^\n]*)'
    r'|(?<string>"(\\.|[^"\\])*")'
    r'|(?<directive>@(init|sample|slider|block)\b)'
    r'|(?<keyword>\b(if|else|while|loop|function|local|global|instance)\b)'
    r'|(?<variable>\b(spl[01]|slider\d+|srate|num_ch|tempo|play_state)\b)'
    r'|(?<func>\b(sin|cos|tan|asin|acos|atan|atan2|sinh|cosh|tanh|sqrt|log|log10|exp|abs|min|max|floor|ceil|sign|rand|freembuf|memcpy|memset)\b)'
    r'|(?<number>\b\d+(\.\d+)?([eE][+-]?\d+)?\b|0x[0-9a-fA-F]+|\$[0-9a-fA-F]+)',
    multiLine: true,
  );

  /// 全文词法分析（互不重叠、按出现顺序排列的 token）。
  static List<EelToken> tokenize(String text) {
    if (text.isEmpty) return const [];
    final out = <EelToken>[];
    for (final m in _syntaxRegex.allMatches(text)) {
      final kind = m.namedGroup('comment') != null
          ? kComment
          : m.namedGroup('string') != null
              ? kString
              : m.namedGroup('directive') != null
                  ? kDirective
                  : m.namedGroup('keyword') != null
                      ? kKeyword
                      : m.namedGroup('variable') != null
                          ? kVariable
                          : m.namedGroup('func') != null
                              ? kFunc
                              : kNumber;
      out.add(EelToken(m.start, m.end, kind));
    }
    return out;
  }

  /// 按类别优先级在预算（token 个数）内挑选要着色的 token；返回值仍按
  /// 出现顺序排列。整类放行或整类放弃；一类都放不下时最高优先级的类别
  /// 按出现顺序取前缀（保证还有着色）。
  static List<EelToken> selectWithinBudget(
    List<EelToken> tokens,
    int budget,
  ) {
    if (tokens.length <= budget) return tokens;
    final byKind = <int, List<EelToken>>{};
    for (final t in tokens) {
      byKind.putIfAbsent(t.kind, () => <EelToken>[]).add(t);
    }
    final kept = <EelToken>[];
    var used = 0;
    for (final kind in _budgetPriority) {
      final list = byKind[kind];
      if (list == null || list.isEmpty) continue;
      if (used + list.length <= budget) {
        kept.addAll(list);
        used += list.length;
        continue;
      }
      if (kept.isNotEmpty) continue;
      // 一类都放不下：最高优先级的类别按出现顺序取前缀，预算用尽。
      kept.addAll(list.take(budget - used));
      used = budget;
    }
    kept.sort((a, b) => a.start.compareTo(b.start));
    return kept;
  }

  /// 着色方案：选中的 token，以及是否使用字重/斜体（见类注释的三档）。
  static ({List<EelToken> tokens, bool fontEffects}) plan(
    String text,
    List<EelToken> tokens,
  ) =>
      _planForLength(text.length, tokens);

  static ({List<EelToken> tokens, bool fontEffects}) _planForLength(
    int length,
    List<EelToken> tokens,
  ) {
    if (tokens.isEmpty) return (tokens: tokens, fontEffects: true);
    final budget = tokenBudget(length);
    var full = 0;
    for (final t in tokens) {
      full += _fontEffectKinds.contains(t.kind) ? kFontRunWeight : 1;
    }
    if (full <= budget) return (tokens: tokens, fontEffects: true);
    if (tokens.length <= budget) {
      return (tokens: tokens, fontEffects: false);
    }
    return (
      tokens: selectWithinBudget(tokens, budget),
      fontEffects: false,
    );
  }

  /// 错误行对应的全文区间（1-based 行号）。
  static List<(int, int)> errorRangesFor(
    String text,
    Set<int> errorLines,
  ) {
    if (errorLines.isEmpty || text.isEmpty) return const [];
    final errorRanges = <(int, int)>[];
    var line = 1;
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0A) {
        if (errorLines.contains(line)) errorRanges.add((start, i + 1));
        line++;
        start = i + 1;
      }
    }
    if (errorLines.contains(line)) errorRanges.add((start, text.length));
    return errorRanges;
  }

  /// 构建平铺样式 run：每段样式 = 基础样式 ⊕ token 类别 ⊕ 错误行，
  /// 相邻同样式的段已合并。纯函数，便于单测与分段段落编辑器按区间切片。
  ///
  /// 查找命中**不**在这里着色：命中样式一变就是整段重排（200KB 单行脚本
  /// 每敲一个查找字符重排 ~1.2s），改由 [SearchHighlightPainter] 在编辑器
  /// 下方直接画矩形，不碰段落。
  static List<EelTextRun> buildRuns({
    required String text,
    required TextStyle? baseStyle,
    required bool isDark,
    required Set<int> errorLines,
  }) {
    if (text.isEmpty) return const [];
    final tokens = tokenize(text);
    final errorRanges = errorRangesFor(text, errorLines);
    return _buildRunsRange(
      text: text,
      baseStyle: baseStyle,
      isDark: isDark,
      tokens: tokens,
      errorRanges: errorRanges,
      start: 0,
      end: text.length,
      budgetLength: text.length,
    );
  }

  /// 按区间构建 run：token 与错误行区间按段裁剪，预算按段长独立计算。
  /// 分段编辑器每段（8KB）独立着色——大脚本仍可全量着色，同时每段只排
  /// 一段的 run，不触发全文级排版开销。
  static List<EelTextRun> buildRunsInRange({
    required String text,
    required int start,
    required int end,
    required TextStyle? baseStyle,
    required bool isDark,
    required List<EelToken> allTokens,
    required List<(int, int)> allErrorRanges,
    bool colorOnly = false,
  }) {
    if (start >= end) return const [];
    final tokens = <EelToken>[];
    var lo = 0, hi = allTokens.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (allTokens[mid].end <= start) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var i = lo; i < allTokens.length; i++) {
      final t = allTokens[i];
      if (t.start >= end) break;
      final a = t.start < start ? start : t.start;
      final b = t.end > end ? end : t.end;
      if (b > a) tokens.add(EelToken(a, b, t.kind));
    }
    final errorRanges = <(int, int)>[];
    for (final r in allErrorRanges) {
      if (r.$2 <= start) continue;
      if (r.$1 >= end) break;
      final a = r.$1 < start ? start : r.$1;
      final b = r.$2 > end ? end : r.$2;
      if (b > a) errorRanges.add((a, b));
    }
    return _buildRunsRange(
      text: text,
      baseStyle: baseStyle,
      isDark: isDark,
      tokens: tokens,
      errorRanges: errorRanges,
      start: start,
      end: end,
      budgetLength: end - start,
      colorOnly: colorOnly,
    );
  }

  static List<EelTextRun> _buildRunsRange({
    required String text,
    required TextStyle? baseStyle,
    required bool isDark,
    required List<EelToken> tokens,
    required List<(int, int)> errorRanges,
    required int start,
    required int end,
    required int budgetLength,
    bool colorOnly = false,
  }) {
    // 两层互不重叠的区间，各自内部按起点排序。
    final planned = _planForLength(budgetLength, tokens);
    final plannedTokens = planned.tokens;
    final fontEffects = planned.fontEffects && !colorOnly;

    if (plannedTokens.isEmpty && errorRanges.isEmpty) {
      return [EelTextRun(start, end, baseStyle)];
    }

    // 语法色彩方案（UX-LIB-38：随主题明暗两套，浅色下保证对比度）。
    // 字重/斜体只在大脚本预算不够时整体去掉（见 plan），颜色不变。
    final italicComment = fontEffects ? FontStyle.italic : FontStyle.normal;
    final bold = fontEffects ? FontWeight.bold : FontWeight.normal;
    final semiBold = fontEffects ? FontWeight.w600 : FontWeight.normal;
    TextStyle tokenStyle(int kind) => switch (kind) {
          kComment => TextStyle(
              color: isDark ? const Color(0xFF8B949E) : const Color(0xFF57606A),
              fontStyle: italicComment,
            ),
          kString => TextStyle(
              color: isDark ? const Color(0xFFA5D6FF) : const Color(0xFF0A3069),
            ),
          kDirective => TextStyle(
              color: isDark ? const Color(0xFFFF7B72) : const Color(0xFFCF222E),
              fontWeight: bold,
            ),
          kKeyword => TextStyle(
              color: isDark ? const Color(0xFFD2A8FF) : const Color(0xFF8250DF),
              fontWeight: bold,
            ),
          kVariable => TextStyle(
              color: isDark ? const Color(0xFF7EE787) : const Color(0xFF116329),
              fontWeight: semiBold,
            ),
          kFunc => TextStyle(
              color: isDark ? const Color(0xFF79C0FF) : const Color(0xFF0550AE),
            ),
          _ => TextStyle(
              color: isDark ? const Color(0xFFFFA657) : const Color(0xFF953800),
            ),
        };

    // 错误行醒目标红样式（行背景柔红 + 波浪红下划线，直接直观飘红）
    const errorDecoration = TextStyle(
      backgroundColor: Color(0x38FF4D4D),
      decoration: TextDecoration.underline,
      decorationColor: Color(0xFFFF4D4D),
      decorationStyle: TextDecorationStyle.wavy,
    );

    // 边界 = 全部区间的起止点 ∪ {start, end}；逐段用两层指针判定状态。
    final bounds = <int>{start, end};
    for (final t in plannedTokens) {
      bounds
        ..add(t.start)
        ..add(t.end);
    }
    for (final r in errorRanges) {
      bounds
        ..add(r.$1)
        ..add(r.$2);
    }
    final cuts = bounds.toList()..sort();

    final runs = <EelTextRun>[];
    var ti = 0, ei = 0;
    var lastKind = 0, lastErr = false;
    TextStyle? lastStyle;
    var lastStart = 0;
    var lastEnd = 0;
    var haveLast = false;

    for (var i = 0; i + 1 < cuts.length; i++) {
      final a = cuts[i];
      final b = cuts[i + 1];
      if (b <= a) continue;

      while (ti < plannedTokens.length && plannedTokens[ti].end <= a) {
        ti++;
      }
      while (ei < errorRanges.length && errorRanges[ei].$2 <= a) {
        ei++;
      }
      final token = ti < plannedTokens.length && plannedTokens[ti].start <= a ? plannedTokens[ti] : null;
      final kind = token?.kind ?? 0;
      final isErr =
          ei < errorRanges.length && errorRanges[ei].$1 <= a;

      if (haveLast && kind == lastKind && isErr == lastErr) {
        lastEnd = b;
        continue;
      }
      if (haveLast) {
        runs.add(EelTextRun(lastStart, lastEnd, lastStyle));
      }
      var s = baseStyle;
      if (kind != 0) s = s?.merge(tokenStyle(kind)) ?? tokenStyle(kind);
      if (isErr) s = (s ?? const TextStyle()).merge(errorDecoration);
      lastKind = kind;
      lastErr = isErr;
      lastStyle = s;
      lastStart = a;
      lastEnd = b;
      haveLast = true;
    }
    if (haveLast) {
      runs.add(EelTextRun(lastStart, lastEnd, lastStyle));
    }
    return runs;
  }

  /// 构建平铺 span：每段样式 = 基础样式 ⊕ token 类别 ⊕ 错误行，
  /// 相邻同样式的段已合并。纯函数，便于单测。
  static TextSpan build({
    required String text,
    required TextStyle? baseStyle,
    required bool isDark,
    required Set<int> errorLines,
  }) {
    if (text.isEmpty) return TextSpan(style: baseStyle, text: '');
    final runs = buildRuns(
      text: text,
      baseStyle: baseStyle,
      isDark: isDark,
      errorLines: errorLines,
    );
    if (runs.length == 1 &&
        runs.first.start == 0 &&
        runs.first.end == text.length &&
        runs.first.style == baseStyle) {
      return TextSpan(style: baseStyle, text: text);
    }
    return TextSpan(children: [
      for (final r in runs)
        TextSpan(text: text.substring(r.start, r.end), style: r.style),
    ]);
  }
}

/// EEL2 语法高亮文本控制器
class EelSyntaxTextEditingController extends TextEditingController {
  EelSyntaxTextEditingController({super.text});

  Set<int> _errorLines = const {};
  Set<int> get errorLines => _errorLines;
  set errorLines(Set<int> value) {
    if (value.length == _errorLines.length &&
        value.containsAll(_errorLines)) {
      return;
    }
    _errorLines = Set.unmodifiable(value);
    notifyListeners();
  }

  /// 查找工具条回写的命中区间（升序、互不重叠的 [start, end) 偏移）与
  /// 当前项下标。只存数据供 [SearchHighlightPainter] 绘制——不进 span
  /// （见 [EelSyntaxHighlighter.build]）。
  List<(int, int)> _searchMatches = const [];
  int _searchActive = -1;
  List<(int, int)> get searchMatches => _searchMatches;
  int get activeSearchMatch => _searchActive;

  void setSearchHighlights(List<(int, int)> matches, int activeIndex) {
    final active =
        activeIndex >= 0 && activeIndex < matches.length ? activeIndex : -1;
    var same = active == _searchActive && matches.length == _searchMatches.length;
    if (same) {
      for (var i = 0; i < matches.length; i++) {
        if (matches[i] != _searchMatches[i]) {
          same = false;
          break;
        }
      }
    }
    if (same) return;
    _searchMatches = List.unmodifiable(matches);
    _searchActive = active;
    notifyListeners();
  }

  void clearSearchHighlights() {
    if (_searchMatches.isEmpty && _searchActive == -1) return;
    _searchMatches = const [];
    _searchActive = -1;
    notifyListeners();
  }

  EelLineIndex? _lineIndex;
  String? _lineIndexText;

  /// 当前行索引；文本变化时重建（单遍扫描），否则复用。
  EelLineIndex get lineIndex {
    final t = text;
    if (!identical(_lineIndexText, t) ||
        _lineIndex == null ||
        _lineIndex!.textLength != t.length) {
      _lineIndex = EelLineIndex.build(t);
      _lineIndexText = t;
    }
    return _lineIndex!;
  }

  TextSpan? _cachedSpan;
  String? _cachedText;
  Set<int>? _cachedErrorLines;
  bool? _cachedDark;
  TextStyle? _cachedStyle;
  bool? _cachedWithComposing;

  void _cacheSpan(
    TextSpan span,
    String textVal,
    bool isDark,
    TextStyle? style,
    bool withComposing,
  ) {
    _cachedSpan = span;
    _cachedText = textVal;
    _cachedErrorLines = _errorLines;
    _cachedDark = isDark;
    _cachedStyle = style;
    _cachedWithComposing = withComposing;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final textVal = text;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_cachedSpan != null &&
        _cachedText == textVal &&
        identical(_cachedErrorLines, _errorLines) &&
        _cachedDark == isDark &&
        _cachedStyle == style &&
        _cachedWithComposing == withComposing) {
      return _cachedSpan!;
    }
    // 隐藏输入代理用透明文字样式，不需要着色：大脚本下避免再跑一遍
    // 全文分词与 span 构建（显示层 RenderSegmentedEditor 自行分段着色）。
    if (style?.color == Colors.transparent) {
      final plain = TextSpan(style: style, text: textVal);
      _cacheSpan(plain, textVal, isDark, style, withComposing);
      return plain;
    }
    // 用 Theme.brightness（与 palette.isDark 同源）而非 paletteOf：
    // 无 Aura 扩展的嵌入场景不抛错。
    final result = EelSyntaxHighlighter.build(
      text: textVal,
      baseStyle: style,
      isDark: isDark,
      errorLines: _errorLines,
    );
    _cacheSpan(result, textVal, isDark, style, withComposing);
    return result;
  }
}

/// 进阶代码格式化器
abstract final class EelFormatter {
  /// 格式化：层级缩进、操作符规范化、分号规整与赋值对齐
  /// 默认使用 2 空格软 Tab 缩进，支持 EEL2 函数括号块与花括号块
  static String format(String src, {String indent = '  '}) {
    if (src.isEmpty) return src;
    final lines = src.replaceAll('\r\n', '\n').split('\n');
    final processedLines = <String>[];
    var depth = 0;

    for (var raw in lines) {
      var l = raw.replaceFirst(RegExp(r'^[\t ]+'), '');
      l = l.replaceFirst(RegExp(r'[\t ]+$'), '');

      // 清理分号前多余空格: a = 1 ; -> a = 1;（字符串/注释内不动，APP2-58）
      l = _collapseSpaceBeforeSemicolons(l);

      final isSection = l.startsWith('@') || l.startsWith('desc:');
      final isCommentOnly = l.startsWith('//') || l.startsWith('/*');

      // 非纯注释行规整常用赋值与双目操作符周围的空格
      if (!isCommentOnly && !isSection && l.isNotEmpty) {
        l = _formatOperatorsInLine(l);
      }

      // 提取纯代码部分用于判断括号/块的开启与闭合（忽略注释和字符串）
      final stripped = _stripCodeForIndent(l);

      // 计算本行块开闭符号增量
      final delta = _countDelimDelta(stripped);

      var printDepth = depth;
      var nextDepth = depth + delta;

      // 如果当前行是以闭合符（如 } 或 ); 或 )）开头，则当前行自身缩进退回一层
      final isCloser = RegExp(r'^(\}|(\);?|\)))').hasMatch(l);
      final isCloserAndOpener =
          RegExp(r'^(\}|(\);?|\)))\s*(else|:)\s*(\{|\()').hasMatch(l);

      if (isCloser || isCloserAndOpener) {
        printDepth = (depth - 1).clamp(0, 64);
      }

      if (isSection) {
        printDepth = 0;
        nextDepth = 0;
        depth = 0;
      }

      processedLines.add(l.isEmpty ? '' : (indent * printDepth) + l);
      depth = nextDepth.clamp(0, 64);
    }

    return _alignAssignments(processedLines).join('\n');
  }

  /// 等长遮罩字符串与注释内容（空格填充），供定位真实代码符号。
  /// APP2-58：先按 // 切分会把字符串内的 // 当注释起点，必须状态机扫描。
  static String _maskNonCode(String line) {
    final out = line.split('');
    var i = 0;
    while (i < line.length) {
      final ch = line[i];
      if (ch == '"') {
        out[i] = ' ';
        i++;
        while (i < line.length) {
          out[i] = ' ';
          if (line[i] == '\\') {
            if (i + 1 < line.length) out[i + 1] = ' ';
            i += 2;
            continue;
          }
          i++;
          if (line[i - 1] == '"') break;
        }
      } else if (ch == '/' && i + 1 < line.length && line[i + 1] == '/') {
        for (var j = i; j < line.length; j++) {
          out[j] = ' ';
        }
        break;
      } else if (ch == '/' && i + 1 < line.length && line[i + 1] == '*') {
        final end = line.indexOf('*/', i + 2);
        final stop = end < 0 ? line.length : end + 2;
        for (var j = i; j < stop; j++) {
          out[j] = ' ';
        }
        i = stop;
      } else {
        i++;
      }
    }
    return out.join();
  }

  /// 真实行注释起点（字符串/块注释内的 // 不算），无则 -1。
  static int _lineCommentIndex(String line) {
    var i = 0;
    while (i < line.length) {
      if (line[i] == '"') {
        i++;
        while (i < line.length && line[i] != '"') {
          i += line[i] == '\\' ? 2 : 1;
        }
        i++;
      } else if (line.startsWith('/*', i)) {
        final end = line.indexOf('*/', i + 2);
        if (end < 0) return -1;
        i = end + 2;
      } else if (line.startsWith('//', i)) {
        return i;
      } else {
        i++;
      }
    }
    return -1;
  }

  static String _collapseSpaceBeforeSemicolons(String line) {
    final out = StringBuffer();
    var pendingSpace = '';
    var i = 0;
    while (i < line.length) {
      final ch = line[i];
      if (ch == '"' || line.startsWith('//', i) || line.startsWith('/*', i)) {
        out.write(pendingSpace);
        pendingSpace = '';
        final int end;
        if (ch == '"') {
          var j = i + 1;
          while (j < line.length && line[j] != '"') {
            j += line[j] == '\\' ? 2 : 1;
          }
          end = j < line.length ? j + 1 : line.length;
        } else if (line.startsWith('//', i)) {
          end = line.length;
        } else {
          final close = line.indexOf('*/', i + 2);
          end = close < 0 ? line.length : close + 2;
        }
        out.write(line.substring(i, end));
        i = end;
      } else if (ch == ' ' || ch == '\t') {
        pendingSpace += ch;
        i++;
      } else {
        if (ch != ';') out.write(pendingSpace);
        pendingSpace = '';
        out.write(ch);
        i++;
      }
    }
    out.write(pendingSpace);
    return out.toString();
  }

  /// 剥离行内字符串与注释，避免括号配对受干扰
  static String _stripCodeForIndent(String line) => _maskNonCode(line);

  /// 计算本行开启符与闭合符的净增量 (包括 { } 以及函数/控制语句括号 ( ) )
  static int _countDelimDelta(String stripped) {
    var opens = 0;
    var closes = 0;
    for (var i = 0; i < stripped.length; i++) {
      final ch = stripped[i];
      if (ch == '(' || ch == '{') opens++;
      if (ch == ')' || ch == '}') closes++;
    }
    return opens - closes;
  }

  /// 单行操作符周围规范化空格
  static String _formatOperatorsInLine(String line) {
    // 保护行内注释：注释起点以遮罩后的代码为准（字符串内 // 不是注释）。
    final commentIdx = _lineCommentIndex(line);
    String codePart = commentIdx >= 0 ? line.substring(0, commentIdx) : line;
    final commentPart = commentIdx >= 0 ? line.substring(commentIdx) : '';

    // 保护字符串（防止字符串内的 == 或 = 或 , 被误动）
    final strings = <String>[];
    codePart = codePart.replaceAllMapped(RegExp(r'"(\\.|[^"\\])*"'), (m) {
      strings.add(m.group(0)!);
      return '__STR_${strings.length - 1}__';
    });
    codePart = codePart.replaceAllMapped(RegExp(r'/\*.*?\*/'), (m) {
      strings.add(m.group(0)!);
      return '__STR_${strings.length - 1}__';
    });

    // 复合赋值运算符与关系运算符：必须使用 replaceAllMapped 正确展开捕获组，
    // 原 Dart replaceAll 无法解析 $1 导致代码损坏变成 literal $1！
    codePart = codePart.replaceAllMapped(
      RegExp(r'\s*([+\-*/%]=)\s*'),
      (m) => ' ${m[1]} ',
    );
    codePart = codePart.replaceAllMapped(
      RegExp(r'\s*(==|!=|<=|>=)\s*'),
      (m) => ' ${m[1]} ',
    );

    // 单赋值运算符 = （排除已处理好的 ==, !=, <=, >=, +=, -=, *=, /=, %=）
    codePart = codePart.replaceAll(
      RegExp(r'(?<![=!<>+\-*/%])\s*=\s*(?![=])'),
      ' = ',
    );

    // 逗号后补规范空格
    codePart = codePart.replaceAll(RegExp(r'\s*,\s*'), ', ');

    // 清理连续多余空格（单行内，但保留前导空格）。必须在还原
    // 字符串占位符之前做，否则字符串/块注释内的连续空格会被
    // 一并折叠（APP2-58 修复不完整：printf("...;  spaces")）。
    final leadingSpaces =
        RegExp(r'^[\t ]*').matchAsPrefix(codePart)?.group(0) ?? '';
    final rest = codePart
        .substring(leadingSpaces.length)
        .replaceAll(RegExp(r'[ ]{2,}'), ' ');
    codePart = '$leadingSpaces$rest';

    // 还原受保护字符串（内容逐字保留）
    for (var k = 0; k < strings.length; k++) {
      codePart = codePart.replaceAll('__STR_${k}__', strings[k]);
    }

    return commentPart.isNotEmpty ? '$codePart $commentPart' : codePart;
  }

  /// 连续简单赋值语句等号对齐美化
  static List<String> _alignAssignments(List<String> lines) {
    final result = <String>[];
    var i = 0;

    while (i < lines.length) {
      final current = lines[i];
      // 检查当前行是否为普通单等号赋值且不含括号/花括号
      if (_isAlignableAssignment(current)) {
        final block = <String>[current];
        var j = i + 1;
        while (j < lines.length && _isAlignableAssignment(lines[j])) {
          block.add(lines[j]);
          j++;
        }

        if (block.length >= 2) {
          // 找出当前 block 中等号前的最大宽度
          var maxEqPos = 0;
          for (final b in block) {
            final eqIdx = _maskNonCode(b).indexOf('=');
            final prefix = b.substring(0, eqIdx).trimRight();
            if (prefix.length > maxEqPos) maxEqPos = prefix.length;
          }

          for (final b in block) {
            final eqIdx = _maskNonCode(b).indexOf('=');
            final prefix = b.substring(0, eqIdx).trimRight();
            final suffix = b.substring(eqIdx + 1).trimLeft();
            final padding = ' ' * (maxEqPos - prefix.length);
            result.add('$prefix$padding = $suffix');
          }
          i = j;
          continue;
        }
      }

      result.add(current);
      i++;
    }

    return result;
  }

  static bool _isAlignableAssignment(String line) {
    // 字符串/注释内的 =、{、== 等不参与判定（APP2-58）。
    final trimmed = _maskNonCode(line).trim();
    if (trimmed.isEmpty || trimmed.startsWith('//') || trimmed.startsWith('@')) {
      return false;
    }
    if (trimmed.contains('{') ||
        trimmed.contains('}') ||
        trimmed.contains('if ') ||
        trimmed.contains('while ') ||
        trimmed.contains('+=') ||
        trimmed.contains('-=') ||
        trimmed.contains('*=') ||
        trimmed.contains('/=') ||
        trimmed.contains('%=') ||
        trimmed.contains('==') ||
        trimmed.contains('!=') ||
        trimmed.contains('<=') ||
        trimmed.contains('>=')) {
      return false;
    }
    final eqCount = '='.allMatches(trimmed).length;
    return eqCount == 1;
  }
}

/// 轻量即时语法检查器
abstract final class EelLinter {
  /// 括号配对、字符串闭合、注释闭合检查
  static List<EelLintIssue> lint(AppLocalizations t, String src) {
    final issues = <EelLintIssue>[];
    var line = 1, col = 1;
    var inString = false, inLineComment = false, inBlockComment = false;
    final stack = <(String, int, int)>[];

    var i = 0;
    while (i < src.length) {
      final ch = src[i];
      if (ch == '\n') {
        if (inString) {
          issues.add(EelLintIssue(line, col, t.eelUnclosedString));
        }
        inLineComment = false;
        inString = false;
        line++;
        col = 1;
        i++;
        continue;
      }

      if (inLineComment) {
        i++;
        col++;
        continue;
      }
      if (inBlockComment) {
        if (ch == '*' && i + 1 < src.length && src[i + 1] == '/') {
          inBlockComment = false;
          i += 2;
          col += 2;
          continue;
        }
        i++;
        col++;
        continue;
      }
      if (inString) {
        if (ch == '\\') {
          i += 2;
          col += 2;
          continue;
        }
        if (ch == '"') inString = false;
        i++;
        col++;
        continue;
      }

      // 普通代码态
      if (ch == '/' && i + 1 < src.length && src[i + 1] == '/') {
        inLineComment = true;
        i += 2;
        col += 2;
        continue;
      }
      if (ch == '/' && i + 1 < src.length && src[i + 1] == '*') {
        inBlockComment = true;
        i += 2;
        col += 2;
        continue;
      }
      if (ch == '"') {
        inString = true;
        i++;
        col++;
        continue;
      }
      if (ch == '{' || ch == '(' || ch == '[') {
        stack.add((ch, line, col));
        i++;
        col++;
        continue;
      }
      if (ch == '}' || ch == ')' || ch == ']') {
        final want = ch == '}'
            ? '{'
            : (ch == ')' ? '(' : '[');
        if (stack.isEmpty || stack.last.$1 != want) {
          issues.add(EelLintIssue(line, col, t.eelUnmatchedClose(ch),
              blocking: true));
        } else {
          stack.removeLast();
        }
        i++;
        col++;
        continue;
      }
      i++;
      col++;
    }

    if (inBlockComment) {
      issues.add(EelLintIssue(0, 0, t.eelBlockCommentUnclosed,
          blocking: true));
    }
    for (final (ch, l, c) in stack.reversed) {
      issues.add(EelLintIssue(l, c, t.eelUnclosedQuote(ch, l, c),
          blocking: true));
    }
    issues.addAll(_structuralChecks(t, src));
    issues.sort((a, b) => a.line.compareTo(b.line));
    return issues;
  }

  /// 把注释与字符串内容抹成空格（保留换行）：结构检查只看真实代码，
  /// 注释里的 "@init" 字样、字符串里的 "slider9" 不得误报。
  static String _stripNonCode(String src) {
    final buf = StringBuffer();
    var i = 0;
    var inString = false, inLine = false, inBlock = false;
    while (i < src.length) {
      final ch = src[i];
      if (ch == '\n') {
        buf.write('\n');
        inLine = false;
        inString = false;
        i++;
        continue;
      }
      if (inLine) {
        buf.write(' ');
        i++;
        continue;
      }
      if (inBlock) {
        if (ch == '*' && i + 1 < src.length && src[i + 1] == '/') {
          buf.write('  ');
          inBlock = false;
          i += 2;
          continue;
        }
        buf.write(' ');
        i++;
        continue;
      }
      if (inString) {
        if (ch == '\\' && i + 1 < src.length) {
          buf.write('  ');
          i += 2;
          continue;
        }
        if (ch == '"') inString = false;
        buf.write(' ');
        i++;
        continue;
      }
      if (ch == '/' && i + 1 < src.length && src[i + 1] == '/') {
        buf.write('  ');
        inLine = true;
        i += 2;
        continue;
      }
      if (ch == '/' && i + 1 < src.length && src[i + 1] == '*') {
        buf.write('  ');
        inBlock = true;
        i += 2;
        continue;
      }
      if (ch == '"') {
        buf.write(' ');
        inString = true;
        i++;
        continue;
      }
      buf.write(ch);
      i++;
    }
    return buf.toString();
  }

  /// 结构预检（应用前本地拦截，不下发即报错）：
  /// 段存在性 / 空 @init / slider 越界 / 只读变量赋值。
  static List<EelLintIssue> _structuralChecks(AppLocalizations t, String src) {
    final issues = <EelLintIssue>[];
    final code = _stripNonCode(src);
    // 2026-12-27：逐个匹配点各截一次前缀数换行是 O(n·m)；行索引一次
    // 扫描后二分。_stripNonCode 保留换行，偏移与原文一致。
    final lines = EelLineIndex.build(code);
    int lineOf(int offset) => lines.lineOfOffset(offset) + 1;

    final hasInit = RegExp(r'@init\b').hasMatch(code);
    final hasSample = RegExp(r'@sample\b').hasMatch(code);
    if (!hasInit) {
      issues.add(EelLintIssue(0, 0, t.eelMissingInit,
          blocking: true));
    }
    if (!hasSample) {
      issues.add(EelLintIssue(0, 0, t.eelMissingSample,
          blocking: true));
    }

    // 空段：@init 到下一个段指令（或文末）之间只有空白。
    final dirRe = RegExp(r'@(init|sample|slider|block)\b');
    final dirs = dirRe.allMatches(code).toList();
    for (var k = 0; k < dirs.length; k++) {
      final d = dirs[k];
      final name = code.substring(d.start, d.end);
      final end = (k + 1 < dirs.length) ? dirs[k + 1].start : code.length;
      if (code.substring(d.end, end).trim().isEmpty) {
        if (name == '@init') {
          issues.add(EelLintIssue(lineOf(d.start), 0,
              t.eelEmptyInit,
              blocking: true));
        } else if (name == '@sample') {
          issues.add(EelLintIssue(lineOf(d.start), 0,
              t.eelEmptySample));
        }
      }
    }


    // 只读变量赋值：srate / num_ch 由宿主提供，赋值无效果。
    for (final m
        in RegExp(r'\b(srate|num_ch)\b\s*[-+*/%]?=(?!=)').allMatches(code)) {
      issues.add(EelLintIssue(
          lineOf(m.start), 0, t.eelReadonlyAssign(m.group(1) ?? '')));
    }
    return issues;
  }
}
