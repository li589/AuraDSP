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

  /// 查找工具条回写的命中区间（升序、互不重叠的 [start, end) 偏移）。
  /// 控制器只负责渲染：非当前命中淡色底，当前命中亮色底。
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

  int _searchCursor = 0;

  /// 0 = 非命中，1 = 命中，2 = 当前命中。
  /// 调用方按偏移递增遍历，游标只前进，避免每个字符都从头扫命中表。
  int _matchKindAt(int offset) {
    while (_searchCursor < _searchMatches.length &&
        offset >= _searchMatches[_searchCursor].$2) {
      _searchCursor++;
    }
    if (_searchCursor < _searchMatches.length) {
      final m = _searchMatches[_searchCursor];
      if (offset >= m.$1 && offset < m.$2) {
        return _searchCursor == _searchActive ? 2 : 1;
      }
    }
    return 0;
  }

  /// 超过该字符数的超大脚本关闭逐 token 语法高亮：数万个 TextSpan 会让
  /// TextField 首次排版耗时到秒级（2026-12-27 首次进入脚本页卡顿）。
  /// 仍保留错误行/查找命中的少量分段高亮。
  static const int maxSyntaxHighlightChars = 32 * 1024;

  TextSpan? _cachedSpan;
  String? _cachedText;
  Set<int>? _cachedErrorLines;
  List<(int, int)>? _cachedSearchMatches;
  int? _cachedSearchActive;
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
    _cachedSearchMatches = _searchMatches;
    _cachedSearchActive = _searchActive;
    _cachedDark = isDark;
    _cachedStyle = style;
    _cachedWithComposing = withComposing;
  }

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
        identical(_cachedSearchMatches, _searchMatches) &&
        _cachedSearchActive == _searchActive &&
        _cachedDark == isDark &&
        _cachedStyle == style &&
        _cachedWithComposing == withComposing) {
      return _cachedSpan!;
    }
    if (textVal.isEmpty) {
      final empty = TextSpan(style: style, text: '');
      _cacheSpan(empty, textVal, isDark, style, withComposing);
      return empty;
    }

    _searchCursor = 0;

    // 语法色彩方案（UX-LIB-38：随主题明暗两套，浅色下保证对比度）
    // 用 Theme.brightness（与 palette.isDark 同源）而非 paletteOf：
    // 无 Aura 扩展的嵌入场景不抛错。
    final commentStyle = TextStyle(
      color: isDark ? const Color(0xFF8B949E) : const Color(0xFF57606A),
      fontStyle: FontStyle.italic,
    );
    final stringStyle = TextStyle(
      color: isDark ? const Color(0xFFA5D6FF) : const Color(0xFF0A3069),
    );
    final directiveStyle = TextStyle(
      color: isDark ? const Color(0xFFFF7B72) : const Color(0xFFCF222E),
      fontWeight: FontWeight.bold,
    );
    final keywordStyle = TextStyle(
      color: isDark ? const Color(0xFFD2A8FF) : const Color(0xFF8250DF),
      fontWeight: FontWeight.bold,
    );
    final variableStyle = TextStyle(
      color: isDark ? const Color(0xFF7EE787) : const Color(0xFF116329),
      fontWeight: FontWeight.w600,
    );
    final funcStyle = TextStyle(
      color: isDark ? const Color(0xFF79C0FF) : const Color(0xFF0550AE),
    );
    final numberStyle = TextStyle(
      color: isDark ? const Color(0xFFFFA657) : const Color(0xFF953800),
    );

    // 错误行醒目标红样式（行背景柔红 + 波浪红下划线，直接直观飘红）
    const errorDecoration = TextStyle(
      backgroundColor: Color(0x38FF4D4D),
      decoration: TextDecoration.underline,
      decorationColor: Color(0xFFFF4D4D),
      decorationStyle: TextDecorationStyle.wavy,
    );

    // 查找命中：非当前项淡蓝底，当前项琥珀底 + 深色文字，保证在
    // 任意语法色上都能一眼看到（旧实现只改 selection，无视觉标记）。
    const searchHitStyle = TextStyle(backgroundColor: Color(0x5579C0FF));
    const searchActiveStyle = TextStyle(
      backgroundColor: Color(0xCCFFB74D),
      color: Color(0xFF1E1400),
      fontWeight: FontWeight.bold,
    );

    TextStyle? styleFor(RegExpMatch match) {
      if (match.namedGroup('comment') != null) return commentStyle;
      if (match.namedGroup('string') != null) return stringStyle;
      if (match.namedGroup('directive') != null) return directiveStyle;
      if (match.namedGroup('keyword') != null) return keywordStyle;
      if (match.namedGroup('variable') != null) return variableStyle;
      if (match.namedGroup('func') != null) return funcStyle;
      if (match.namedGroup('number') != null) return numberStyle;
      return null;
    }

    if (textVal.length > maxSyntaxHighlightChars) {
      final result = _buildLargeTextSpan(
        textVal,
        style,
        errorDecoration,
        searchHitStyle,
        searchActiveStyle,
      );
      _cacheSpan(result, textVal, isDark, style, withComposing);
      return result;
    }

    // 无错误行/无查找命中时走快路径：直接按词法匹配切段，不逐字符扫描。
    if (_searchMatches.isEmpty && _errorLines.isEmpty) {
      final spans = <TextSpan>[];
      var lastIndex = 0;
      for (final match in _syntaxRegex.allMatches(textVal)) {
        if (match.start > lastIndex) {
          spans.add(TextSpan(
            text: textVal.substring(lastIndex, match.start),
            style: style,
          ));
        }
        final tokenStyle = styleFor(match);
        spans.add(TextSpan(
          text: match.group(0)!,
          style: style?.merge(tokenStyle) ?? tokenStyle,
        ));
        lastIndex = match.end;
      }
      if (lastIndex < textVal.length) {
        spans.add(TextSpan(
          text: textVal.substring(lastIndex),
          style: style,
        ));
      }
      final result = TextSpan(children: spans);
      _cacheSpan(result, textVal, isDark, style, withComposing);
      return result;
    }

    final spans = <TextSpan>[];
    var lastIndex = 0;
    var currentLine = 1;
    final hasErrors = _errorLines.isNotEmpty;

    void addPiece(String piece, int startOffset, TextStyle? tokenStyle) {
      if (piece.isEmpty) return;
      var local = 0;
      while (local < piece.length) {
        final absolute = startOffset + local;
        final kind = _matchKindAt(absolute);
        final isErr = hasErrors && _errorLines.contains(currentLine);
        // 命中边界或换行处切段：换行段不跨行，行号/错误样式始终准确。
        var end = local + 1;
        while (end < piece.length) {
          if (hasErrors && piece[end - 1] == '\n') break;
          if (_matchKindAt(startOffset + end) != kind) break;
          end++;
        }
        final part = piece.substring(local, end);
        var finalStyle = style?.merge(tokenStyle) ?? tokenStyle;
        if (isErr) {
          finalStyle = (finalStyle ?? const TextStyle()).merge(errorDecoration);
        }
        if (kind == 1) {
          finalStyle =
              (finalStyle ?? const TextStyle()).merge(searchHitStyle);
        } else if (kind == 2) {
          finalStyle =
              (finalStyle ?? const TextStyle()).merge(searchActiveStyle);
        }
        spans.add(TextSpan(text: part, style: finalStyle));
        if (hasErrors) {
          for (var k = 0; k < part.length; k++) {
            if (part.codeUnitAt(k) == 0x0A) currentLine++;
          }
        }
        local = end;
      }
    }

    for (final match in _syntaxRegex.allMatches(textVal)) {
      if (match.start > lastIndex) {
        addPiece(
          textVal.substring(lastIndex, match.start),
          lastIndex,
          null,
        );
      }
      addPiece(match.group(0)!, match.start, styleFor(match));
      lastIndex = match.end;
    }

    if (lastIndex < textVal.length) {
      addPiece(textVal.substring(lastIndex), lastIndex, null);
    }

    final result = TextSpan(children: spans);
    _cacheSpan(result, textVal, isDark, style, withComposing);
    return result;
  }

  /// 超大脚本的轻量高亮：不逐 token 切段，只按错误行/查找命中边界分段。
  TextSpan _buildLargeTextSpan(
    String textVal,
    TextStyle? style,
    TextStyle errorDecoration,
    TextStyle searchHitStyle,
    TextStyle searchActiveStyle,
  ) {
    if (_searchMatches.isEmpty && _errorLines.isEmpty) {
      return TextSpan(style: style, text: textVal);
    }

    final errorRanges = <(int, int)>[];
    if (_errorLines.isNotEmpty) {
      var line = 1;
      var start = 0;
      for (var i = 0; i < textVal.length; i++) {
        if (textVal.codeUnitAt(i) == 0x0A) {
          if (_errorLines.contains(line)) errorRanges.add((start, i + 1));
          line++;
          start = i + 1;
        }
      }
      if (_errorLines.contains(line)) {
        errorRanges.add((start, textVal.length));
      }
    }

    final boundaries = <int>{0, textVal.length};
    for (final r in errorRanges) {
      boundaries.add(r.$1);
      boundaries.add(r.$2);
    }
    for (final m in _searchMatches) {
      boundaries.add(m.$1.clamp(0, textVal.length));
      boundaries.add(m.$2.clamp(0, textVal.length));
    }
    final sorted = boundaries.toList()..sort();

    _searchCursor = 0;
    var errorIdx = 0;
    final spans = <TextSpan>[];
    for (var i = 0; i + 1 < sorted.length; i++) {
      final a = sorted[i];
      final b = sorted[i + 1];
      if (b <= a) continue;
      while (errorIdx < errorRanges.length && errorRanges[errorIdx].$2 <= a) {
        errorIdx++;
      }
      final isErr = errorIdx < errorRanges.length &&
          errorRanges[errorIdx].$1 <= a &&
          a < errorRanges[errorIdx].$2;
      final kind = _matchKindAt(a);
      var finalStyle = style;
      if (isErr) {
        finalStyle = (finalStyle ?? const TextStyle()).merge(errorDecoration);
      }
      if (kind == 1) {
        finalStyle = (finalStyle ?? const TextStyle()).merge(searchHitStyle);
      } else if (kind == 2) {
        finalStyle =
            (finalStyle ?? const TextStyle()).merge(searchActiveStyle);
      }
      spans.add(TextSpan(text: textVal.substring(a, b), style: finalStyle));
    }
    return TextSpan(children: spans);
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
    int lineOf(int offset) =>
        '\n'.allMatches(code.substring(0, offset)).length + 1;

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
