/*
 * find_replace_bar.dart — Liveprog IDE 查找与替换工具条
 *
 * 支持：
 * - 查找文本与替换文本输入
 * - 区分大小写开关
 * - 实时匹配统计（第 N 项，共 M 项）
 * - 上一个 / 下一个快捷跳转
 * - 单处替换与全部替换
 * - 快捷键：Enter（下一个）、Shift+Enter（上一个）、Esc（关闭）
 */

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/design.dart';
import '../../core/theme.dart';
import '../../core/ui_helpers.dart';
import 'eel_editor_support.dart';

/// APP2-61: 不区分大小写走 RegExp，偏移始终是原文坐标。
List<(int, int)> findTextMatches(String text, String query,
    {required bool matchCase}) {
  if (query.isEmpty || text.isEmpty) return const [];
  final re = RegExp(RegExp.escape(query), caseSensitive: matchCase);
  return [for (final m in re.allMatches(text)) (m.start, m.end)];
}

class FindReplaceBar extends StatefulWidget {
  final TextEditingController codeController;
  final VoidCallback? onTextModified;
  final VoidCallback? onClose;

  /// UX-LIB-27：跳转到匹配时请宿主把该偏移滚进编辑器视口。
  final void Function(int offset)? onRevealOffset;

  /// 2026-12-17：撤销通知改走 AppModel.postNotice → NoticeHost（不再自行
  /// showSnackBar；契约「全仓 showSnackBar 只许出现在 NoticeHost」）。
  /// 宿主传入 model.postNotice 的转发；null 时不提示。
  final void Function(String text,
      {String? actionLabel, void Function()? onAction})? onNotice;

  const FindReplaceBar({
    super.key,
    required this.codeController,
    this.onTextModified,
    this.onClose,
    this.onRevealOffset,
    this.onNotice,
  });

  @override
  State<FindReplaceBar> createState() => FindReplaceBarState();
}

class FindReplaceBarState extends State<FindReplaceBar> {
  final _findFocus = FocusNode();
  final _replaceFocus = FocusNode();
  final _findCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();

  bool _matchCase = false;
  bool _showReplace = true;
  List<(int, int)> _matches = const [];
  int _currentIndex = -1;

  /// 搜索会回写高亮并改选区，两者都会触发 codeController 监听；
  /// 重入守卫切断“回写→外部变更→再搜索”的同步环。
  bool _searching = false;
  String? _lastCodeText;

  @override
  void initState() {
    super.initState();
    _lastCodeText = widget.codeController.text;
    _findCtrl.addListener(_performSearch);
    widget.codeController.addListener(_onCodeChangedExternally);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _findFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _findCtrl.removeListener(_performSearch);
    widget.codeController.removeListener(_onCodeChangedExternally);
    final code = widget.codeController;
    if (code is EelSyntaxTextEditingController) {
      code.clearSearchHighlights();
    }
    _findFocus.dispose();
    _replaceFocus.dispose();
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    super.dispose();
  }

  void _onCodeChangedExternally() {
    // APP2-56: 纯选区变化不重搜、不劫持选区；文本真变才刷新匹配，
    // 且不移动用户光标。
    final text = widget.codeController.text;
    if (text == _lastCodeText) return;
    _lastCodeText = text;
    if (_findCtrl.text.isNotEmpty) {
      _performSearch(moveSelection: false);
    }
  }

  void _performSearch({bool moveSelection = true}) {
    if (_searching) return;
    _searching = true;
    try {
      final query = _findCtrl.text;
      final text = widget.codeController.text;
      if (query.isEmpty || text.isEmpty) {
        setState(() {
          _matches = const [];
          _currentIndex = -1;
        });
        _syncHighlights();
        return;
      }

      final newMatches =
          findTextMatches(text, query, matchCase: _matchCase);

      // Determine current index based on current selection
      final sel = widget.codeController.selection;
      var foundIdx = -1;
      if (newMatches.isNotEmpty) {
        if (sel.isValid) {
          // 首个起点 ≥ 选区起点的命中；命中按起点升序，二分而非线性扫
          //（大脚本里一个常见词能有上万条命中）。
          var lo = 0;
          var hi = newMatches.length;
          while (lo < hi) {
            final mid = (lo + hi) >> 1;
            if (newMatches[mid].$1 < sel.start) {
              lo = mid + 1;
            } else {
              hi = mid;
            }
          }
          foundIdx = lo < newMatches.length ? lo : -1;
        }
        if (foundIdx < 0) foundIdx = 0;
      }

      setState(() {
        _matches = newMatches;
        _currentIndex = foundIdx;
      });
      _syncHighlights();

      _lastCodeText = text;
      if (moveSelection && foundIdx >= 0 && foundIdx < newMatches.length) {
        _highlightMatch(foundIdx);
      }
    } finally {
      _searching = false;
    }
  }

  void _syncHighlights() {
    final code = widget.codeController;
    if (code is EelSyntaxTextEditingController) {
      code.setSearchHighlights(_matches, _currentIndex);
    }
  }

  void _highlightMatch(int index) {
    if (index < 0 || index >= _matches.length) return;
    final m = _matches[index];
    widget.codeController.selection = TextSelection(
      baseOffset: m.$1,
      extentOffset: m.$2,
    );
    widget.onRevealOffset?.call(m.$1);
  }

  void nextMatch() {
    if (_matches.isEmpty) return;
    // 高亮回写会通知 codeController，外部变更监听会尝试重搜索；
    // 守卫把索引推进作为一个原子动作，避免被重入覆盖成旧索引。
    _searching = true;
    try {
      final next = (_currentIndex + 1) % _matches.length;
      setState(() => _currentIndex = next);
      _syncHighlights();
      _highlightMatch(next);
    } finally {
      _searching = false;
    }
  }

  void previousMatch() {
    if (_matches.isEmpty) return;
    _searching = true;
    try {
      final prev = (_currentIndex - 1 + _matches.length) % _matches.length;
      setState(() => _currentIndex = prev);
      _syncHighlights();
      _highlightMatch(prev);
    } finally {
      _searching = false;
    }
  }

  void replaceCurrent() {
    if (_matches.isEmpty || _currentIndex < 0 || _currentIndex >= _matches.length) {
      return;
    }
    final target = _matches[_currentIndex];
    final fullText = widget.codeController.text;
    final replacement = _replaceCtrl.text;

    final updated = fullText.substring(0, target.$1) +
        replacement +
        fullText.substring(target.$2);

    widget.codeController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: target.$1 + replacement.length),
    );
    widget.onTextModified?.call();
    _performSearch();
  }

  void replaceAll() {
    final query = _findCtrl.text;
    if (query.isEmpty || _matches.isEmpty) return;

    final fullText = widget.codeController.text;
    final replacement = _replaceCtrl.text;

    final String updated;
    if (_matchCase) {
      updated = fullText.replaceAll(query, replacement);
    } else {
      updated = fullText.replaceAll(RegExp(RegExp.escape(query), caseSensitive: false), replacement);
    }

    // UX-LIB-41：全部替换保留光标附近位置（不再跳回开头），并给撤销入口。
    final prevValue = widget.codeController.value;
    final count = _matches.length;
    final anchor = _matches.isEmpty ? 0 : _matches.first.$1;
    widget.codeController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(
        offset: (anchor + replacement.length).clamp(0, updated.length),
      ),
    );
    widget.onTextModified?.call();
    _performSearch();
    final l = l10nOf(context);
    // RV18-APP-09：撤销只在文本仍是本次替换结果时生效——其后已有
    // 新编辑时旧快照回写会覆盖新编辑；查找栏已关闭（State 释放）
    // 时不得再碰 _performSearch/setState。
    final replacedText = updated;
    widget.onNotice?.call(
      l.libReplacedCount(count),
      actionLabel: l.libUndo,
      onAction: () {
        if (widget.codeController.text != replacedText) return;
        widget.codeController.value = prevValue;
        widget.onTextModified?.call();
        if (mounted) _performSearch();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    // 窄屏（<480）工具条：按钮收成 28×30 紧凑命中盒，关闭键保持
    // 36 宽易点；行内不再带搜索图标，把宽度留给输入框。
    final compact = context.isCompactWidth;
    final counter = _findCtrl.text.isEmpty
        ? ''
        : (_matches.isEmpty
              ? (compact ? '0/0' : l.lpNoMatches)
              : (compact
                    ? '${_currentIndex + 1}/${_matches.length}'
                    : l.lpMatchCount(_currentIndex + 1, _matches.length)));

    Widget iconBtn({
      required String tooltip,
      required IconData icon,
      required VoidCallback? onPressed,
      Color? color,
      double? width,
      Widget? iconWidget,
    }) {
      return IconButton(
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        iconSize: compact ? 15 : 16,
        color: color,
        padding: compact ? EdgeInsets.zero : null,
        // UX-LIB-15：触屏命中抬到 44（视觉图标不变）；指针保持紧凑盒。
        constraints: BoxConstraints.tightFor(
          width: context.touchTargetAtLeast(width ?? 28),
          height: context.touchTargetAtLeast(30),
        ),
        icon: iconWidget ?? Icon(icon),
        onPressed: onPressed,
      );
    }

    final content = CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () => widget.onClose?.call(),
      },
      child: Container(
        margin: EdgeInsets.zero,
        padding: const EdgeInsets.symmetric(horizontal: AuraSpace.sm, vertical: 4),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(AuraRadius.sm),
          border: Border.all(color: p.hairline),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.15),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Row 1: Find row
            Row(
              children: [
                if (!compact) ...[
                  Icon(Icons.search_rounded, size: 16, color: p.textDim),
                  const SizedBox(width: AuraSpace.xs),
                ],
                Expanded(
                  child: SizedBox(
                    height: compact ? 30 : 28,
                    // 固定行高内用 Center 让输入框按自身自然高度垂直居中，
                    // 与左侧搜索图标及 Row 中线一致（窄/宽屏都不偏移）。
                    child: Align(
                      alignment: Alignment.center,
                      child: TextField(
                        autocorrect: false,
                        enableSuggestions: false,
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
                        controller: _findCtrl,
                        focusNode: _findFocus,
                        style: monoOf(p, size: 12),
                        textAlignVertical: TextAlignVertical.center,
                        cursorWidth: 2,
                        cursorOpacityAnimates: false,
                        decoration: InputDecoration(
                          hintText: l.lpFind,
                          // hint 与 UI 标签同口径（非 mono），输入文本保持 mono。
                          hintStyle: labelOf(p, color: p.textDim),
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 4,
                          ),
                        ),
                        onSubmitted: (_) {
                          if (HardwareKeyboard.instance.isShiftPressed) {
                            previousMatch();
                          } else {
                            nextMatch();
                          }
                          _findFocus.requestFocus();
                        },
                      ),
                    ),
                  ),
                ),
                // Match counter：窄屏压成 1/1 原地显示，不再撑出行。
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 2 : 6,
                    vertical: 2,
                  ),
                  child: Text(
                    counter,
                    style: monoOf(
                      p,
                      size: 11,
                      color: _matches.isEmpty ? p.error : p.textDim,
                    ),
                  ),
                ),
                iconBtn(
                  tooltip: l.lpMatchCase,
                  icon: Icons.text_fields_rounded,
                  color: _matchCase ? p.accent : p.textDim,
                  // IconButton 会把 icon 约束成 iconSize 见方，直接放 Text('Aa')
                  // 会被挤成 A/a 两行；FittedBox 以不受限宽度排成单行再缩放适配。
                  iconWidget: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Aa',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: compact ? 11 : 12,
                        color: _matchCase ? p.accent : p.textDim,
                      ),
                    ),
                  ),
                  onPressed: () {
                    setState(() => _matchCase = !_matchCase);
                    _performSearch();
                  },
                ),
                iconBtn(
                  tooltip: l.lpFindPrev,
                  icon: Icons.keyboard_arrow_up_rounded,
                  color: _matches.isEmpty
                      ? p.textDim.withValues(alpha: 0.3)
                      : p.text,
                  onPressed: _matches.isEmpty ? null : previousMatch,
                ),
                iconBtn(
                  tooltip: l.lpFindNext,
                  icon: Icons.keyboard_arrow_down_rounded,
                  color: _matches.isEmpty
                      ? p.textDim.withValues(alpha: 0.3)
                      : p.text,
                  onPressed: _matches.isEmpty ? null : nextMatch,
                ),
                iconBtn(
                  tooltip: l.lpReplace,
                  icon: Icons.find_replace_rounded,
                  color: _showReplace ? p.accent : p.textDim,
                  onPressed: () => setState(() => _showReplace = !_showReplace),
                ),
                iconBtn(
                  tooltip: l.dlgClose,
                  icon: Icons.close_rounded,
                  color: p.text,
                  width: compact ? 40 : null,
                  iconWidget: Icon(
                    Icons.close_rounded,
                    size: compact ? 18 : 16,
                    color: p.text,
                  ),
                  onPressed: widget.onClose,
                ),
              ],
            ),

            // Row 2: Replace row (collapsible)
            if (_showReplace) ...[
              const SizedBox(height: 2),
              Divider(height: 1, color: p.hairline.withValues(alpha: 0.5)),
              const SizedBox(height: 2),
              Row(
                children: [
                  if (!compact) ...[
                    Icon(Icons.edit_note_rounded, size: 16, color: p.textDim),
                    const SizedBox(width: AuraSpace.xs),
                  ],
                  Expanded(
                    child: SizedBox(
                      height: compact ? 30 : 28,
                      child: Align(
                        alignment: Alignment.center,
                        child: TextField(
                          autocorrect: false,
                          enableSuggestions: false,
                          smartDashesType: SmartDashesType.disabled,
                          smartQuotesType: SmartQuotesType.disabled,
                          controller: _replaceCtrl,
                          focusNode: _replaceFocus,
                          style: monoOf(p, size: 12),
                          textAlignVertical: TextAlignVertical.center,
                          cursorWidth: 2,
                          cursorOpacityAnimates: false,
                          decoration: InputDecoration(
                            hintText: l.lpReplace,
                            hintStyle: labelOf(p, color: p.textDim),
                            isDense: true,
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 4,
                            ),
                          ),
                          onSubmitted: (_) => replaceCurrent(),
                        ),
                      ),
                    ),
                  ),
                  if (compact) ...[
                    iconBtn(
                      tooltip: l.lpReplace,
                      icon: Icons.swap_horiz_rounded,
                      color: p.text,
                      onPressed: _matches.isEmpty ? null : replaceCurrent,
                    ),
                    iconBtn(
                      tooltip: l.lpReplaceAll,
                      icon: Icons.done_all_rounded,
                      color: p.accent,
                      onPressed: _matches.isEmpty ? null : replaceAll,
                    ),
                  ] else ...[
                    // Replace button
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: p.text,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: _matches.isEmpty ? null : replaceCurrent,
                      child: Text(l.lpReplace, style: captionOf(p)),
                    ),
                    // Replace All button
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: p.accent,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: _matches.isEmpty ? null : replaceAll,
                      child: Text(
                        l.lpReplaceAll,
                        style: captionOf(p, color: p.accent),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );

    final base = Theme.of(context);
    return Theme(
      data: base.copyWith(
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: p.accent,
          selectionColor: p.accent.withValues(alpha: 0.28),
          selectionHandleColor: p.accent,
        ),
      ),
      child: content,
    );
  }
}
