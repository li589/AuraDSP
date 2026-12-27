/*
 * liveprog_page.dart — EEL2 脚本 IDE 视角重塑（第二轮 V2 版升级）
 *
 * 核心架构重构：
 * 1. 扁平一体化 IDE 视界：移除 01/02/03 卡片编号与串行组织，以 EEL2 专业代码编辑为主体。
 * 2. 顶栏 7 大核心操作区：
 *    - 应用：未应用/已应用 状态切换，代码修改后未编译时强制置灰禁用（互锁保护）；
 *    - 编译：纯编译与引擎加载，隔离异常；
 *    - 文件下拉：新建空白脚本、从模板新建、导入 APO 预设、导入 EEL 脚本、另存为（独立保存，不记录记忆）；
 *    - 脚本库：打开独立的脚本库与外部目录管理弹窗（异步检测目录有效性、系统资源管理器浏览）；
 *    - 编辑下拉：查找与替换、代码大纲、格式化代码、跳回开头（光标与视图瞬间置顶）；
 *    - 手册：EEL2 规范参考手册；
 *    - 控制台：切换控制台诊断面板展示。
 * 3. 滑块面板内嵌：自适应参数滑块紧随控制台下方，折叠与响应式统一呈现。
 */
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/debug/debug_trace.dart';
import '../core/design.dart';
import '../core/engine_error_map.dart';
import '../core/error_sink.dart';
import '../core/io/resource_gate.dart';
import '../core/path_memory.dart';
import '../core/notice.dart';
import '../core/state.dart';
import '../core/theme.dart';
import '../core/ui_helpers.dart';
import '../l10n/gen/app_localizations.dart';
import '../ui/wheel_scroll.dart';
import 'chrome.dart';
import 'liveprog/code_outline_panel.dart';

import 'liveprog/console/liveprog_console_panel.dart';
import 'liveprog/eel_editor_support.dart';
import 'liveprog/eel_manual_panel.dart';
import 'liveprog/equalizer_apo_dialog.dart';
import 'liveprog/find_replace_bar.dart';
import 'liveprog/library/liveprog_library_dialog.dart';
import 'liveprog/line_number_gutter.dart';
import 'liveprog/liveprog_library.dart';
import 'liveprog/new_script_wizard_dialog.dart';
import 'liveprog/sliders/liveprog_sliders_panel.dart';
import 'liveprog/toolbar/liveprog_ide_toolbar.dart';
import 'widgets.dart';



// 向下兼容导出
export 'liveprog/liveprog_library.dart';

/// 编辑器右侧滚动条独立槽宽：与主题滚动条（厚 8 + 两侧 margin 2）匹配，
/// 代码区止于槽位左侧，滚动条贴编辑区右缘而不覆盖代码。
const double _kEditorScrollbarGutter = 12.0;

/// UX-X-05 整合：全局鼠标拖拽滚动与编辑器拖选同轴竞争，编辑区局部
/// 去掉 mouse dragDevice，保留拖选；滚轮滚动不受影响。
///
/// 编辑器滚动条由外层 [Scrollbar] 画在右侧独立槽位，禁用 Material
/// 默认在 TextField 视口内叠加的滚动条，避免遮住代码末列。
class _EditorScrollBehavior extends MaterialScrollBehavior {
  const _EditorScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices =>
      super.dragDevices.difference({PointerDeviceKind.mouse});

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

class LiveprogPage extends StatefulWidget {
  final AppModel model;
  const LiveprogPage({super.key, required this.model});

  @override
  State<LiveprogPage> createState() => _LiveprogPageState();
}

/// 状态胶囊共用体：主文案 + 可选的引擎原文第二行（与主文案不同才展示）。
/// 第二行必须已经过 [scrubEngineError] 脱敏（调用方负责）。
Widget _capsuleBody(
  AuraPalette p,
  Color c,
  IconData icon,
  String text, {
  String? err,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: c.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(AuraRadius.sm),
      border: Border.all(color: c.withValues(alpha: 0.45)),
    ),
    child: Row(
      children: [
        Icon(icon, size: 14, color: c),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: captionOf(p, color: c),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (err != null && err.isNotEmpty && !text.contains(err))
          Flexible(
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                err,
                style: monoOf(p, size: 11, color: p.textDim),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
              ),
            ),
          ),
      ],
    ),
  );
}

class _LiveprogPageState extends State<LiveprogPage> {
  final _editorFocus = FocusNode();

  /// M-24（2026-12-21）：全屏编辑器独立焦点节点上提到 State——_gotoLine 之前
  /// 硬编码 _editorFocus.requestFocus()，在全屏对话框里点行号会把焦点抢回
  /// 身后的内嵌编辑器；对话框打开后也没有初始焦点。现在按当前槽选节点。
  final _fullscreenFocus = FocusNode();
  bool _fullscreenEditorOpen = false;
  final ScrollController _editorScrollCtrl = ScrollController();
  final ScrollController _fullscreenEditorScrollCtrl = ScrollController();
  int _cursorLine = 1, _cursorCol = 1;
  List<EelLintIssue> _issues = const [];

  late final EelSyntaxTextEditingController _code;

  Map<int, EelSliderMeta> _activeSliders = {};

  /// 编辑目标（方案 B）：false = 立体声 liveprog，true = 多声道 liveprog.mc。
  /// 两套脚本的代码/状态/滑块在模型侧完全独立，页面经 _t* 访问器切换。
  bool _mc = false;
  bool get _tEnabled => _mc ? widget.model.lpMcEnabled : widget.model.lpEnabled;
  int get _tStatus => _mc ? widget.model.lpMcStatus : widget.model.lpStatus;
  String? get _tError => _mc ? widget.model.lpMcError : widget.model.lpError;
  String? get _tCode => _mc ? widget.model.lpMcCode : widget.model.lpCode;
  int get _tCompileMs =>
      _mc ? widget.model.lpMcCompileMs : widget.model.lpCompileMs;
  bool get _tMismatch => _mc
      ? widget.model.lpMcPresetCodeMismatch
      : widget.model.lpPresetCodeMismatch;
  void _tSetDraft(String t) {
    if (_mc) {
      widget.model.lpMcDraftCode = t;
    } else {
      widget.model.lpDraftCode = t;
    }
  }

  /// 切换编辑目标：当前文本存回当前目标草稿，载入新目标的草稿/已应用代码。
  void _switchTarget(bool mc) {
    if (_mc == mc) return;
    // 全面复审 S3（UI-3）：sysapo 下 MC 脚本代码不入 APO 参数块、
    // 永不达 APO 引擎——切目标即拦截并说明（与文件型效果同口径；
    // 此前可编译可应用、状态只是影子引擎回读）。
    if (mc && !widget.model.modeCaps.mcScript) {
      widget.model.postNotice(
        l10nOf(context).lpMcApoUnsupported,
        level: NoticeLevel.warning,
      );
      return;
    }
    _tSetDraft(_code.text);
    _mc = mc;
    final m = widget.model;
    final draft = mc ? m.lpMcDraftCode : m.lpDraftCode;
    final applied = mc ? m.lpMcCode : m.lpCode;
    final text = (draft != null && draft.isNotEmpty)
        ? draft
        : ((applied != null && applied.isNotEmpty)
              ? applied
              : LiveprogLibrary.template);
    _code.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: 0),
    );
    _pristineCode = text;
    _lastCompiledCode = applied ?? '';
    _isCodeDirty = text != _lastCompiledCode;
    _activeSliders = EelSliderParser.parse(text);
    _compiling = false;
    _runLint();
    setState(() {});
  }

  // 编译与应用互锁状态
  bool _compiling = false;
  String? _pendingCompileCode;

  /// UX-LIB-40：未保存判定基线 = 最近一次载入（库/文件/模板）或保存
  /// 成功时的文本。编译成功不更新基线（已编译≠已保存）；与基线一致
  /// 时覆盖不弹确认，不一致才弹。
  /// L-39（2026-12-21）：模板文本不再是“恒已保存”特例——基线已覆盖
  /// 初始模板；用户把已载入脚本改回模板文本时仍应保留覆盖确认。
  String _pristineCode = '';
  bool get _hasUnsavedChanges =>
      _code.text.trim().isNotEmpty &&
      _code.text != _pristineCode;
  Timer? _compileFallback;
  String _lastCompiledCode = '';
  bool _isCodeDirty = true; // 初始未编译前，置为 dirty，要求先点编译

  // IDE 交互状态
  bool _showFindReplace = false;
  bool _showOutline = false;
  bool _showConsole = false;
  bool _expandedEditor = false;

  // 编辑器缩放控制与行号同步
  static const double _kDefaultFontSize = 12.5;
  static const double _kMinFontSize = 9.0;
  static const double _kMaxFontSize = 26.0;
  double _editorFontSize = _kDefaultFontSize;

  // 逻辑行排版几何缓存（按内嵌/全屏编辑器分槽；文本/字号变化才整体失效）。
  // 分槽避免全屏弹窗打开时父页重建把全屏槽的宽度几何覆盖成内嵌宽度。
  final Map<String, EditorLineMetrics> _lineMetricsBySlot = {};
  final Map<String, double> _lineMetricsWidthBySlot = {};
  String? _lineMetricsText;
  double? _lineMetricsScaledFont;

  /// 取得与编辑器同参量的逐逻辑行几何；命中缓存时直接复用
  EditorLineMetrics _resolveLineMetrics({
    required String slot,
    required String text,
    required TextStyle style,
    required StrutStyle strutStyle,
    required double textWidth,
    required TextScaler textScaler,
    required double fallbackLineAdvance,
  }) {
    final scaledFont = textScaler.scale(style.fontSize ?? 0);
    if (_lineMetricsText != text || _lineMetricsScaledFont != scaledFont) {
      _lineMetricsBySlot.clear();
      _lineMetricsWidthBySlot.clear();
      _lineMetricsText = text;
      _lineMetricsScaledFont = scaledFont;
    }
    final cached = _lineMetricsBySlot[slot];
    if (cached != null && _lineMetricsWidthBySlot[slot] == textWidth) {
      return cached;
    }
    final metrics = EditorLineMetrics.compute(
      text: text,
      style: style,
      strutStyle: strutStyle,
      textWidth: textWidth,
      textScaler: textScaler,
      fallbackLineAdvance: fallbackLineAdvance,
    );
    _lineMetricsBySlot[slot] = metrics;
    _lineMetricsWidthBySlot[slot] = textWidth;
    return metrics;
  }

  double _calculateLineHeight(TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: '0', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    return tp.preferredLineHeight;
  }

  void _onEditorPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent &&
        HardwareKeyboard.instance.isControlPressed) {
      final currentOffset = _editorScrollCtrl.hasClients
          ? _editorScrollCtrl.offset
          : 0.0;
      if (event.scrollDelta.dy < 0) {
        _zoomEditor(0.5);
      } else if (event.scrollDelta.dy > 0) {
        _zoomEditor(-0.5);
      }
      if (_editorScrollCtrl.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_editorScrollCtrl.hasClients) {
            _editorScrollCtrl.jumpTo(
              currentOffset.clamp(
                0.0,
                _editorScrollCtrl.position.maxScrollExtent,
              ),
            );
          }
        });
      }
    }
  }

  void _zoomEditor(double delta) {
    final newSize = (_editorFontSize + delta).clamp(
      _kMinFontSize,
      _kMaxFontSize,
    );
    if ((newSize - _editorFontSize).abs() > 0.001) {
      setState(() {
        _editorFontSize = double.parse(newSize.toStringAsFixed(1));
      });
      _persistEditorFontSize();
    }
  }

  void _resetEditorFontSize() {
    if ((_editorFontSize - _kDefaultFontSize).abs() > 0.001) {
      setState(() {
        _editorFontSize = _kDefaultFontSize;
      });
      _persistEditorFontSize();
    }
  }

  /// UX-LIB-26：字号落盘（config ui.liveprogEditorFontSize）。
  void _persistEditorFontSize() {
    widget.model.config.liveprogEditorFontSize = _editorFontSize;
    widget.model.scheduleAutoSave();
  }

  @override
  void initState() {
    super.initState();
    final initialCode =
        (widget.model.lpDraftCode != null &&
            widget.model.lpDraftCode!.isNotEmpty)
        ? widget.model.lpDraftCode!
        : ((widget.model.lpCode != null && widget.model.lpCode!.isNotEmpty)
              ? widget.model.lpCode!
              : LiveprogLibrary.template);
    _editorFontSize = widget.model.config.liveprogEditorFontSize.clamp(
      _kMinFontSize,
      _kMaxFontSize,
    );
    _code = EelSyntaxTextEditingController(text: initialCode);
    widget.model.addListener(_onModelTick);
    _code.addListener(_onEditorTick);
    _activeSliders = EelSliderParser.parse(_code.text);
    _lastCompiledCode = widget.model.lpCode ?? '';
    _isCodeDirty = initialCode != _lastCompiledCode;
    _pristineCode = initialCode;
  }

  bool _tickerEnabled = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _runLint();
  }

  /// TickerMode 变化由独立探针回调，避免本页因依赖 TickerMode 在每次
  /// 切页时整页重建（超大脚本下重建/重排会掉帧）。
  void _onTickerModeChanged(bool enabled) {
    final wasEnabled = _tickerEnabled;
    _tickerEnabled = enabled;
    if (enabled && !wasEnabled) {
      _onModelTick();
      _runLint();
    }
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModelTick);
    _code.removeListener(_onEditorTick);
    _compileFallback?.cancel();
    _code.dispose();
    _editorScrollCtrl.dispose();
    _fullscreenEditorScrollCtrl.dispose();
    _editorFocus.dispose();
    _fullscreenFocus.dispose();
    super.dispose();
  }

  /// 引擎回了编译结果（成功或失败）→ 松开状态并刷新错误飘红
  void _onModelTick() {
    // 外壳 IndexedStack 离屏页 TickerMode=false：不随模型通知做
    // 错误行重算/文本同步；回页时由 TickerMode 探针补一次。
    if (!_tickerEnabled) return;
    if (_compiling && (_tStatus == 1 || _tError != null)) {
      _compileFallback?.cancel();
      if (mounted) {
        setState(() {
          _compiling = false;
          // APP2-18: 成功回执才清 dirty；失败保持未编译口径。
          if (_tStatus == 1 && _tError == null && _pendingCompileCode != null) {
            _lastCompiledCode = _pendingCompileCode!;
          }
          _pendingCompileCode = null;
          _isCodeDirty = _code.text != _lastCompiledCode;
          _updateErrorLines();
        });
      }
    } else if (mounted) {
      _updateErrorLines();
    }
    // 当模型侧代码因滑块/预设调节热更新，且编辑器未处于未编译修改状态时，平滑同步文本
    final modelCode = _tCode;
    if (mounted &&
        modelCode != null &&
        modelCode.isNotEmpty &&
        modelCode != _lastCompiledCode) {
      if (!_isCodeDirty) {
        final oldSel = _code.selection;
        _code.value = TextEditingValue(
          text: modelCode,
          selection: oldSel.isValid && oldSel.end <= modelCode.length
              ? oldSel
              : TextSelection.collapsed(offset: modelCode.length),
        );
        _lastCompiledCode = modelCode;
        _pristineCode = modelCode;
        _isCodeDirty = false;
        _activeSliders = EelSliderParser.parse(modelCode);
      }
    }
  }

  /// 由文本与选区换算 1-based 行/列（内嵌状态栏与全屏状态栏共用）。
  (int, int) _lineColFor(String text, TextSelection sel) {
    if (!sel.isValid) return (1, 1);
    final before = text.substring(0, sel.baseOffset.clamp(0, text.length));
    final nl = before.lastIndexOf('\n');
    final line = nl < 0 ? 1 : before.split('\n').length;
    // L-31（2026-12-21）：首行 nl<0 时旧式 col=before.length 是 0 基（开头为 0），
    // 其余行是 1 基；统一成 1 基（行首 = 1）。
    final col = before.length - (nl < 0 ? -1 : nl);
    return (line, col);
  }

  /// 光标移动与选择变化时的极速响应
  void _onEditorTick() {
    final text = _code.text;
    final (line, col) = _lineColFor(text, _code.selection);
    final dirty = text != _lastCompiledCode;
    if (_cursorLine != line || _cursorCol != col || _isCodeDirty != dirty) {
      if (mounted) {
        setState(() {
          _cursorLine = line;
          _cursorCol = col;
          _isCodeDirty = dirty;
        });
      }
    }
  }

  /// 即时 lint + 自适应滑块解析 + 脏检查
  void _onCodeChanged(String text) {
    _tSetDraft(text);
    widget.model.scheduleAutoSave();
    _runLint();
    setState(() {
      _activeSliders = EelSliderParser.parse(text);
      _isCodeDirty = text != _lastCompiledCode;
    });
    _onEditorTick();
  }

  String? _lintedText;
  Locale? _lintedLocale;

  void _runLint() {
    final text = _code.text;
    final locale = Localizations.localeOf(context);
    if (_lintedText == text && _lintedLocale == locale) return;
    final issues = EelLinter.lint(l10nOf(context), text);
    _lintedText = text;
    _lintedLocale = locale;
    setState(() {
      _issues = issues;
      _updateErrorLines();
    });
  }

  /// 收集当前代码的错误行（词法检查 + 引擎编译报错行），驱动行号栏和代码行醒目标红
  void _updateErrorLines() {
    final lines = <int>{};
    final st = _tStatus;
    final err = _tError;
    final hasCompiledCleanly = st == 1 && err == null && !_isCodeDirty;

    // 若当前代码在引擎中已编译成功且未被修改，则不产生报错飘红
    if (!hasCompiledCleanly) {
      for (final issue in _issues) {
        if (issue.line > 0 && issue.blocking) {
          lines.add(issue.line);
        }
      }
    }
    if (st < 0 || (st == 0 && err != null)) {
      if (err != null) {
        // l10n-ignore
        final match = RegExp(
          r'(?:line|Line|\u7b2c)\s*(\d+)',
          caseSensitive: false,
        ).firstMatch(err);
        if (match != null) {
          final ln = int.tryParse(match.group(1) ?? '');
          if (ln != null && ln > 0) lines.add(ln);
        }
      }
      if (lines.isEmpty) {
        final text = _code.text;
        final target = st == -1 ? '@init' : (st == -3 ? '@sample' : null);
        if (target != null) {
          final idx = text.indexOf(target);
          if (idx >= 0) {
            lines.add(text.substring(0, idx).split('\n').length);
          }
        }
      }
    }
    _code.errorLines = lines;
  }

  void _gotoLine(int line) {
    final text = _code.text;
    var offset = 0;
    for (var i = 1; i < line; i++) {
      final nl = text.indexOf('\n', offset);
      if (nl < 0) {
        offset = text.length;
        break;
      }
      offset = nl + 1;
    }
    _code.selection = TextSelection.collapsed(offset: offset);
    // M-24：按当前编辑器槽选焦点节点（全屏对话框里不抢身后内嵌编辑器的焦点）。
    (_fullscreenEditorOpen ? _fullscreenFocus : _editorFocus).requestFocus();
    _scrollEditorToLine(line);
  }

  /// UX-LIB-27：把目标行滚进视口（大纲/控制台/徽标/查找跳转共用）。
  /// 几何取行号栏同源 metrics（按内嵌/全屏分槽）；缓存未就绪时按字号估算行高。
  void _scrollEditorToLine(int line) {
    // 延迟到微任务再挂 postFrame：
    // 1) 同帧内 selection 变更触发的重建已完成，行号 metrics 为最新文本；
    // 2) 若刚 requestFocus，EditableText 的 caret 自动滚动在微任务里排队 postFrame，
    //    我们排在其后，避免我们的 animateTo 被其 caret 滚动取消/抢走视口。
    scheduleMicrotask(() {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _animateEditorToLine(
          _editorScrollCtrl,
          line,
          _lineMetricsBySlot['inline'],
        );
        _animateEditorToLine(
          _fullscreenEditorScrollCtrl,
          line,
          _lineMetricsBySlot['fullscreen'],
        );
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  void _animateEditorToLine(
    ScrollController ctrl,
    int line,
    EditorLineMetrics? metrics,
  ) {
    if (!ctrl.hasClients) return;
    final pos = ctrl.position;
    final double top;
    if (metrics != null && metrics.tops.isNotEmpty) {
      final idx = (line - 1).clamp(0, metrics.tops.length - 1).toInt();
      top = metrics.tops[idx];
    } else {
      top = (line - 1).clamp(0, 1 << 30).toInt() * _editorFontSize * 1.5;
    }
    final target = (top + AuraSpace.md - pos.viewportDimension / 3)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if ((pos.pixels - target).abs() < 0.5) return;
    ctrl.animateTo(
      target,
      duration: AuraDur.fast,
      curve: AuraCurve.standard,
    );
  }

  /// 查找跳转揭示：偏移 → 行号 → 滚动。
  void _revealOffset(int offset) {
    final text = _code.text;
    final upto = text.substring(0, offset.clamp(0, text.length));
    _scrollEditorToLine(upto.split('\n').length);
  }

  void _formatCode() {
    final sel = _code.selection;
    final formatted = EelFormatter.format(_code.text);
    _code.value = TextEditingValue(
      text: formatted,
      selection: sel.isValid
          ? sel.copyWith(
              baseOffset: sel.baseOffset.clamp(0, formatted.length),
              extentOffset: sel.extentOffset.clamp(0, formatted.length),
            )
          : const TextSelection.collapsed(offset: 0),
    );
    _onCodeChanged(formatted);
  }

  /// 光标移动到开头并平滑滚动到最顶部
  void _scrollToTop() {
    _code.selection = const TextSelection.collapsed(offset: 0);
    _editorFocus.requestFocus();
    if (_editorScrollCtrl.hasClients) {
      _editorScrollCtrl.animateTo(
        0.0,
        duration: AuraDur.fast,
        curve: AuraCurve.standard,
      );
    }
  }

  /// 插入 Soft Tab（2 空格）或退格缩进，解决 Flutter 默认原生 Tab 渲染为 1 空格的问题
  void _insertTab({required bool indentLess}) {
    final text = _code.text;
    final sel = _code.selection;
    if (!sel.isValid || sel.isCollapsed) {
      if (!indentLess) {
        final pos = sel.baseOffset.clamp(0, text.length);
        final newText = '${text.substring(0, pos)}  ${text.substring(pos)}';
        _code.value = TextEditingValue(
          text: newText,
          selection: TextSelection.collapsed(offset: pos + 2),
        );
      } else {
        final lineStart = text.lastIndexOf('\n', sel.baseOffset - 1) + 1;
        if (text.startsWith('  ', lineStart)) {
          final newText =
              text.substring(0, lineStart) + text.substring(lineStart + 2);
          _code.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(
              offset: (sel.baseOffset - 2).clamp(0, newText.length),
            ),
          );
        } else if (text.startsWith(' ', lineStart)) {
          final newText =
              text.substring(0, lineStart) + text.substring(lineStart + 1);
          _code.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(
              offset: (sel.baseOffset - 1).clamp(0, newText.length),
            ),
          );
        } else if (text.startsWith('\t', lineStart)) {
          final newText =
              text.substring(0, lineStart) + text.substring(lineStart + 1);
          _code.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(
              offset: (sel.baseOffset - 1).clamp(0, newText.length),
            ),
          );
        }
      }
      _onCodeChanged(_code.text);
      return;
    }
    final start = sel.start.clamp(0, text.length);
    final end = sel.end.clamp(0, text.length);
    final lineStart = text.lastIndexOf('\n', start <= 0 ? 0 : start - 1) + 1;
    final affected = text.substring(lineStart, end);
    final lines = affected.split('\n');
    final rebuilt = lines
        .map((l) {
          if (indentLess) {
            if (l.startsWith('  ')) return l.substring(2);
            if (l.startsWith(' ')) return l.substring(1);
            if (l.startsWith('\t')) return l.substring(1);
            return l;
          }
          return '  $l';
        })
        .join('\n');
    final newText =
        text.substring(0, lineStart) + rebuilt + text.substring(end);
    _code.value = TextEditingValue(
      text: newText,
      selection: TextSelection(
        baseOffset: lineStart,
        extentOffset: lineStart + rebuilt.length,
      ),
    );
    _onCodeChanged(newText);
  }

  /// 纯编译代码并载入虚拟机（应用状态下禁止编译；异常文本隔离）
  void _compile() {
    if (_tEnabled) {
      widget.model.postNotice(
        l10nOf(context).lpTooltipUnapplyToCompile,
        level: NoticeLevel.warning,
      );
      return;
    }

    final text = _code.text;
    if (text.trim().isEmpty) {
      // UX-LIB-44：空脚本点编译给反馈，不再静默。
      widget.model.postNotice(
        l10nOf(context).libCompileEmpty,
        level: NoticeLevel.warning,
      );
      return;
    }

    // 引擎必拒结构问题本地拦截
    final blocking = _issues.where((e) => e.blocking).toList();
    if (blocking.isNotEmpty) {
      widget.model.postNotice(
        '${l10nOf(context).lpBlockedByLint}：${blocking.first.message}',
        level: NoticeLevel.error,
      );
      if (blocking.first.line > 0) _gotoLine(blocking.first.line);
      return;
    }

    if (_compiling) return;

    setState(() {
      _compiling = true;
      _pendingCompileCode = text;
    });

    try {
      if (_mc) {
        widget.model.setLiveprogMcCode(text);
      } else {
        widget.model.setLiveprogCode(text);
      }
    } catch (e, st) {
      swallow(e, st);
      _compileFallback?.cancel();
      if (mounted) {
        setState(() {
          _compiling = false;
          _pendingCompileCode = null;
        });
        widget.model.postNotice(
          l10nOf(context).errIoFailed,
          level: NoticeLevel.error,
        );
      }
      return;
    }

    _compileFallback?.cancel();
    _compileFallback = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _compiling = false);
    });
  }

  /// 切换应用状态（未编译无法应用；已应用允许点击关闭）
  void _toggleApply() {
    // 全面复审 S3（UI-3）：已在 MC 目标时切入 sysapo 的存量情形，
    // 启用方向同样拦截（关闭恒放行）。
    if (!_tEnabled && _mc && !widget.model.modeCaps.mcScript) {
      widget.model.postNotice(
        l10nOf(context).lpMcApoUnsupported,
        level: NoticeLevel.warning,
      );
      return;
    }
    if (_tEnabled) {
      if (_mc) {
        widget.model.setLiveprogMcEnabled(false);
      } else {
        widget.model.setLiveprogEnabled(false);
      }
      return;
    }
    final hasCompiled = _tStatus == 1 && _tError == null;
    if (_isCodeDirty || _compiling || !hasCompiled) {
      widget.model.postNotice(
        l10nOf(context).lpTooltipCompileFirst,
        level: NoticeLevel.warning,
      );
      return;
    }
    if (_mc) {
      widget.model.setLiveprogMcEnabled(true);
    } else {
      widget.model.setLiveprogEnabled(true);
    }
  }

  Future<bool> _confirmDiscardUnsavedIfNeeded() async {
    if (!_hasUnsavedChanges) return true;
    var confirmed = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final p = paletteOf(ctx);
        final l = l10nOf(ctx);
        return AlertDialog(
          backgroundColor: p.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AuraRadius.md),
            side: BorderSide(color: p.hairline),
          ),
          title: Text(l.lpConfirmDiscardTitle, style: sectionOf(p)),
          content: Text(l.lpConfirmDiscardBody, style: labelOf(p)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l.dlgCancel, style: labelOf(p)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: p.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                confirmed = true;
                Navigator.of(ctx).pop();
              },
              child: Text(l.lpConfirmDiscardAction),
            ),
          ],
        );
      },
    );
    return confirmed;
  }

  // --- 文件下拉操作 ---

  Future<void> _handleFileAction(LiveprogFileAction action) async {
    switch (action) {
      case LiveprogFileAction.newBlank:
        await _newBlankScript();
        break;
      case LiveprogFileAction.newFromTemplate:
        await _openWizard();
        break;
      case LiveprogFileAction.importApo:
        await _openApoConverter();
        break;
      case LiveprogFileAction.importEel:
        await _importEelScript();
        break;
      case LiveprogFileAction.saveAs:
        await _saveAs();
        break;
    }
  }

  Future<void> _newBlankScript() async {
    if (!await _confirmDiscardUnsavedIfNeeded()) return;
    const blank = '''@init
dbg = 0;

@sample
''';
    _code.text = blank;
    _pristineCode = blank;
    _onCodeChanged(blank);
  }

  Future<void> _openWizard() async {
    if (!await _confirmDiscardUnsavedIfNeeded()) return;
    if (!mounted) return;
    final templateCode = await NewScriptWizardDialog.show(context);
    if (templateCode != null && mounted) {
      _code.text = templateCode;
      _pristineCode = templateCode;
      _onCodeChanged(templateCode);
    }
  }

  Future<void> _openApoConverter() async {
    if (!await _confirmDiscardUnsavedIfNeeded()) return;
    if (!mounted) return;
    final result = await EqualizerApoDialog.show(
      context,
      onReadError: () => widget.model.postNotice(
        l10nOf(context).lpFileImportFailed,
        level: NoticeLevel.error,
      ),
      // APO-IMP-1 S4：数值超限拒收等提示经 NoticeHost 呈现（app 唯一通道）。
      onNotice: (msg, level) => widget.model.postNotice(msg, level: level),
      // sysapo 下 MC 脚本不入参数块（modeCaps.mcScript 为假）→ 对话框禁用应用。
      allowMultichannel: widget.model.modeCaps.mcScript,
    );
    if (result == null || !mounted) return;
    // 多声道配置必须落到多声道编辑目标（liveprog.mc）；反之亦然。
    if (result.multichannel != _mc) {
      if (result.multichannel && !widget.model.modeCaps.mcScript) {
        widget.model.postNotice(
          l10nOf(context).lpMcApoUnsupported,
          level: NoticeLevel.warning,
        );
        return;
      }
      _switchTarget(result.multichannel);
    }
    _code.text = result.code;
    _pristineCode = result.code;
    _onCodeChanged(result.code);
  }

  Future<void> _importEelScript() async {
    if (!await _confirmDiscardUnsavedIfNeeded()) return;
    if (!mounted) return;
    final l = l10nOf(context);
    final path = await AuraPathPickerDialog.show(
      context,
      title: l.lpFileImportEel,
      mode: ResourcePickMode.file,
      allowedExtensions: const ['eel', 'txt'],
      memorySlot: PathMemory.slotLiveprogImportEel,
    );
    if (path != null && path.trim().isNotEmpty) {
      final read = ResourceGate.readText(
        path.trim(),
        maxBytes: LiveprogLibrary.maxScriptBytes,
      );
      if (read.ok) {
        if (mounted) {
          _code.text = read.text!;
          _pristineCode = read.text!;
          _onCodeChanged(read.text!);
        }
      } else {
        // 用户主动导入失败必须有反馈（旧实现只写日志，用户会误以为成功）
        widget.model.postNotice(l.lpFileImportFailed, level: NoticeLevel.error);
      }
    }
  }

  Future<void> _saveAs() async {
    final l = l10nOf(context);
    final selectedPath = await AuraPathPickerDialog.show(
      context,
      title: l.lpFileSaveAs,
      prompt: l.lpFileSaveAsPrompt,
      mode: ResourcePickMode.file,
      allowedExtensions: const ['eel', 'txt'],
      memorySlot: null, // 不记录到任何记忆和脚本库
    );
    if (selectedPath == null || selectedPath.trim().isEmpty) return;
    final file = File(selectedPath.trim());
    if (file.existsSync()) {
      if (!mounted) return;
      final name = file.uri.pathSegments.isNotEmpty
          ? file.uri.pathSegments.last
          : selectedPath;
      final confirm = await LiveprogLibraryDialog.confirmOverwrite(
        context,
        name,
      );
      if (!confirm) return;
    }
    try {
      await file.writeAsString(_code.text, encoding: utf8);
      _pristineCode = _code.text;
      widget.model.postNotice(l.lpSave);
    } catch (e, st) {
      swallow(e, st);
      widget.model.postNotice(l.lpSaveFailed, level: NoticeLevel.error);
    }
  }

  // --- 脚本库弹窗 ---

  void _openLibrary() {
    LiveprogLibraryDialog.show(
      context,
      model: widget.model,
      currentCode: _code.text,
      // UX-LIB-40：库内覆盖确认以「未保存」为口径，而非「未编译」。
      isCodeDirty: _hasUnsavedChanges,
      onSelectScript: (text, name) {
        _code.text = text;
        _pristineCode = text;
        _onCodeChanged(text);
      },
      onSavedCurrent: () => _pristineCode = _code.text,
    );
  }

  // --- 编辑下拉操作 ---

  void _handleEditAction(LiveprogEditAction action) {
    switch (action) {
      case LiveprogEditAction.findReplace:
        setState(() => _showFindReplace = !_showFindReplace);
        break;
      case LiveprogEditAction.toggleOutline:
        setState(() => _showOutline = !_showOutline);
        break;
      case LiveprogEditAction.format:
        _formatCode();
        break;
      case LiveprogEditAction.scrollToTop:
        _scrollToTop();
        break;
    }
  }

  void _openManual() {
    EelManualDialog.show(context, onInsertSnippet: _insertSnippet);
  }

  Future<void> _showCompactFullscreenEditor() async {
    // UX-LIB-31：全屏编辑器独立 FocusNode，不与内嵌编辑器抢焦点；
    // 补行号栏与字号缩放，Ln/Col 走 l10n。
    // M-24（2026-12-21）：节点上提到 State；打开期间 _gotoLine 选它，
    // 打开后 TextField autofocus 取得初始焦点。
    final fullscreenFocus = _fullscreenFocus;
    _fullscreenEditorOpen = true;
    try {
      await showDialog<void>(
        context: context,
        useSafeArea: true,
        barrierDismissible: false,
        builder: (dialogContext) {
          var showFindReplace = _showFindReplace;
          final p = paletteOf(dialogContext);
          final l = l10nOf(dialogContext);
          return StatefulBuilder(
            builder: (context, setDialogState) {
              final codeStyle = monoOf(
                p,
                size: _editorFontSize,
                color: p.text,
              ).copyWith(height: 1.5);
              final codeStrut = StrutStyle(
                fontFamily: codeStyle.fontFamily,
                fontSize: codeStyle.fontSize,
                height: codeStyle.height,
                forceStrutHeight: true,
              );
              final gutterFontSize = (_editorFontSize - 1.0).clamp(9.0, 22.0);
              final gutterWidth = LineNumberGutter.widthFor(
                lineCount: _code.text.split('\n').length,
                fontSize: gutterFontSize,
              );
              return Dialog.fullscreen(
                child: SafeArea(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: l.lpCollapseEditor,
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => Navigator.pop(dialogContext),
                          ),
                          Expanded(
                            child: Text(l.lpTitleEditor, style: sectionOf(p)),
                          ),
                          IconButton(
                            tooltip: l.lpEditFindReplace,
                            icon: Icon(
                              showFindReplace
                                  ? Icons.search_off_rounded
                                  : Icons.search_rounded,
                            ),
                            onPressed: () {
                              setDialogState(
                                () => showFindReplace = !showFindReplace,
                              );
                              setState(
                                () => _showFindReplace = showFindReplace,
                              );
                            },
                          ),
                        ],
                      ),
                      if (showFindReplace)
                        FindReplaceBar(
                          codeController: _code,
                          onTextModified: () => _onCodeChanged(_code.text),
                          onRevealOffset: _revealOffset,
                          onNotice: (t, {actionLabel, onAction}) =>
                              widget.model.postNotice(t,
                                  actionLabel: actionLabel,
                                  onAction: onAction),
                          onClose: () {
                            setDialogState(() => showFindReplace = false);
                            setState(() => _showFindReplace = false);
                          },
                        ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            final metrics = _resolveLineMetrics(
                              slot: 'fullscreen',
                              text: _code.text,
                              style: codeStyle,
                              strutStyle: codeStrut,
                              textWidth:
                                  (box.maxWidth -
                                      gutterWidth -
                                      _kEditorScrollbarGutter -
                                      AuraSpace.md * 2)
                                  .clamp(1.0, double.infinity),
                              textScaler: MediaQuery.textScalerOf(context),
                              fallbackLineAdvance: _calculateLineHeight(
                                codeStyle,
                              ),
                            );
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                LineNumberGutter(
                                  editorScrollCtrl: _fullscreenEditorScrollCtrl,
                                  metrics: metrics,
                                  errorLines: _code.errorLines,
                                  activeLine: _cursorLine,
                                  onSelectLine: _gotoLine,
                                  fontSize: gutterFontSize,
                                  editorFontSize: _editorFontSize,
                                ),
                                Expanded(
                                  child: Scrollbar(
                                    controller: _fullscreenEditorScrollCtrl,
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: Theme(
                                            data: Theme.of(context).copyWith(
                                              textSelectionTheme:
                                                  TextSelectionThemeData(
                                                    cursorColor: p.accent,
                                                    selectionColor: p.accent
                                                        .withValues(alpha: 0.28),
                                                    selectionHandleColor:
                                                        p.accent,
                                                  ),
                                            ),
                                            child: ScrollConfiguration(
                                              behavior:
                                                  const _EditorScrollBehavior(),
                                              child: TextField(
                                                autocorrect: false,
                                              enableSuggestions: false,
                                              smartDashesType:
                                                  SmartDashesType.disabled,
                                              smartQuotesType:
                                                  SmartQuotesType.disabled,
                                              controller: _code,
                                              focusNode: fullscreenFocus,
                                              autofocus: true,
                                              scrollController:
                                                  _fullscreenEditorScrollCtrl,
                                              maxLines: null,
                                              expands: true,
                                              style: codeStyle,
                                              strutStyle: codeStrut,
                                              cursorColor: p.accent,
                                              cursorWidth: 2.5,
                                              cursorRadius:
                                                  const Radius.circular(2),
                                              cursorOpacityAnimates: false,
                                              decoration: const InputDecoration(
                                                border: InputBorder.none,
                                                visualDensity:
                                                    VisualDensity.standard,
                                                contentPadding: EdgeInsets.all(
                                                  AuraSpace.md,
                                                ),
                                              ),
                                              onChanged: (text) {
                                                _onCodeChanged(text);
                                                setDialogState(() {});
                                              },
                                            )),
                                          ),
                                        ),
                                        const SizedBox(
                                          width: _kEditorScrollbarGutter,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                      SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AuraSpace.xs,
                            vertical: 2,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                // 监听 _code：选区/文本变化时 [行, 列] 与字数实时刷新
                                // （StatefulBuilder 本身不监听 controller）。
                                child: ValueListenableBuilder<TextEditingValue>(
                                  valueListenable: _code,
                                  builder: (context, value, _) {
                                    final (line, col) = _lineColFor(
                                      value.text,
                                      value.selection,
                                    );
                                    return Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: AuraSpace.sm,
                                      children: [
                                        Text(
                                          l.libLnCol(line, col),
                                          style: monoOf(
                                            p,
                                            size: 11,
                                            color: p.textDim,
                                          ),
                                        ),
                                        Text(
                                          l.lpChars(value.text.length),
                                          style: monoOf(
                                            p,
                                            size: 11,
                                            color: p.textDim,
                                          ),
                                        ),
                                        ..._editorFontButtons(
                                          context,
                                          p,
                                          l,
                                          onChanged: () => setDialogState(() {}),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                              IconButton(
                                tooltip: l.lpEditFormat,
                                icon: const Icon(
                                  Icons.format_align_left_rounded,
                                ),
                                onPressed: _formatCode,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      _fullscreenEditorOpen = false;
    }
  }

  void _insertSnippet(String snippet) {
    final prevValue = _code.value;
    final text = _code.text;
    final sel = _code.selection;
    if (!sel.isValid) {
      final newText = text.isEmpty ? snippet : '$text\n\n$snippet';
      _code.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
      _onCodeChanged(newText);
      _showSnippetUndo(prevValue);
      return;
    }
    final start = sel.start.clamp(0, text.length);
    final end = sel.end.clamp(0, text.length);
    final newText = text.replaceRange(start, end, snippet);
    _code.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + snippet.length),
    );
    _onCodeChanged(newText);
    _editorFocus.requestFocus();
    _showSnippetUndo(prevValue);
  }

  /// UX-LIB-41：插入片段后给撤销入口（选区被替换时尤其重要）。
  /// 2026-12-17：走 AppModel.postNotice → NoticeHost（不再自行 showSnackBar；
  /// 契约「全仓 showSnackBar 只许出现在 NoticeHost」）。
  void _showSnippetUndo(TextEditingValue prevValue) {
    final l = l10nOf(context);
    widget.model.postNotice(
      l.libSnippetInserted,
      actionLabel: l.libUndo,
      onAction: () {
        _code.value = prevValue;
        _onCodeChanged(prevValue.text);
      },
    );
  }

  Widget _buildCompileCapsule(
    BuildContext context,
    AuraPalette p,
    AppLocalizations l,
    AppModel m,
  ) {
    if (_compiling) {
      final lineCount = _code.text.split('\n').length;
      return _capsuleBody(
        p,
        p.accent,
        Icons.sync_rounded,
        '${l.lpCompilingScript} (Ln $lineCount)',
      );
    }

    final st = _tStatus;
    final err = _tError;
    final failed = st < 0 || (st == 0 && err != null);
    final ok = st == 1;
    final running = ok && _tEnabled;
    final slow = running && _tCompileMs >= 2000;

    String? tookStr;
    if (_tCompileMs >= 0) {
      tookStr = _tCompileMs >= 1000
          ? '${(_tCompileMs / 1000).toStringAsFixed(1)}s'
          : '${_tCompileMs}ms';
    }

    if (failed) {
      final mapped = switch (st) {
        0 => l.lpErrInitMissing,
        -1 => l.lpErrInitSyntax,
        -2 => l.lpErrSampleMissing,
        -3 => l.lpErrSampleSyntax,
        _ => null,
      };
      final t =
          '${l.lpStatusError}：${mapped ?? (err == null ? '' : localizeEngineError(err, l))}';
      // APP2-23（2026-12-20）：原文第二行同样过 scrub——内部配置名（gate.xxx）
      // 与盘符路径不得直达界面，与通知层（notice_host）口径一致；脱敏后为空
      // 则不显示第二行。
      return _capsuleBody(p, p.error, Icons.error_outline_rounded, t,
          err: err == null ? null : scrubEngineError(err));
    }

    if (ok) {
      if (_isCodeDirty) {
        final tookPart = tookStr != null
            ? ' · ${l.lpCompileTook(tookStr)}'
            : '';
        final runningOld = _tEnabled ? ' (${l.lpRunningOldCode})' : '';
        return _capsuleBody(
          p,
          p.warning,
          Icons.edit_note_rounded,
          '${l.lpUncompiled}$runningOld$tookPart${context.usesTouchInput ? '' : ' · Ctrl+Enter'}',
        );
      }
      if (running) {
        var t = l.lpStatusOk;
        if (tookStr != null) t = '$t · ${l.lpCompileTook(tookStr)}';
        if (slow) t = '$t · ${l.lpCompileSlow}';
        return _capsuleBody(
          p,
          slow ? p.warning : p.success,
          Icons.check_circle_outline_rounded,
          t,
        );
      } else {
        var t = l.lpCompileSuccess;
        if (tookStr != null) t = '$t ($tookStr)';
        t = '$t · ${l.lpCompiledIdle}';
        return _capsuleBody(p, p.accent, Icons.check_circle_outline_rounded, t);
      }
    }

    if (_isCodeDirty) {
      return _capsuleBody(
        p,
        p.textDim,
        Icons.help_outline_rounded,
        '${l.lpStatusIdle}${context.usesTouchInput ? '' : ' · Ctrl+Enter'}',
      );
    }
    return _capsuleBody(
      p,
      p.textDim,
      Icons.radio_button_unchecked_rounded,
      l.lpStatusIdle,
    );
  }

  Widget _buildTargetToggle(AuraPalette p, AppLocalizations l) {
    // 全面复审 S3（UI-3）：mcScript 能力门控的呈现半——MC 目标在
    // sysapo 下置灰不可点并常驻说明（拦截半在 _switchTarget）。
    final mcBlocked = !widget.model.modeCaps.mcScript;
    Widget pill(bool mc, String label, IconData icon) {
      final selected = _mc == mc;
      final disabled = mc && mcBlocked;
      return Builder(
        builder: (pillContext) => InkWell(
          // 目标切换（S2 补）：key 与几何都带上，录制才能区分「点了 MC
          // 还是 DSP」。这个 pill 在 sysapo 下会被置灰，故 controlHit 只在
          // 可点时上报——否则会录进一次用户其实点不动的操作。
          key: ValueKey('liveprog.target.${mc ? 'mc' : 'dsp'}'),
          onTap: disabled
              ? null
              : () {
                  DebugTrace.instance.controlHit(
                    'liveprog.target.${mc ? 'mc' : 'dsp'}',
                    context: pillContext,
                    widget: 'pill',
                    section: 'liveprog',
                    label: label,
                  );
                  _switchTarget(mc);
                },
          borderRadius: BorderRadius.circular(AuraRadius.sm),
          child: Container(
            height: pillContext.touchTargetAtLeast(28),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected
                  ? p.accent.withValues(alpha: 0.16)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AuraRadius.sm),
              border: Border.all(color: selected ? p.accent : p.hairline),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 13, color: selected ? p.accent : p.textDim),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: captionOf(p, color: selected ? p.accent : p.textDim),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // P3：窄屏下两枚胶囊 + 提示语横排会溢出，改 Wrap 折行（桌面单行不变）。
    final hint = mcBlocked
        ? Text(
            l.lpMcApoUnsupported,
            style: captionOf(p, color: p.warning),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )
        : _mc
        ? Text(
            l.lpMcHint,
            style: captionOf(p, color: p.textDim),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )
        : null;

    final pills = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        pill(false, l.lpTargetStereo, Icons.speaker_rounded),
        const SizedBox(width: 6),
        pill(true, l.lpTargetMultichannel, Icons.surround_sound_rounded),
      ],
    );

    // mobile/tablet 档（<900）一律分段控件：两枚胶囊宽度不可压缩，
    // 只按内容宽度判断会漏掉 480 这类"视口变大但内容仍紧"的档位。
    if (!context.isDesktop) {
      // 窄屏：两枚胶囊等分整行（分段控件形态），文字超长各自省略。
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: pill(false, l.lpTargetStereo, Icons.speaker_rounded),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: pill(
                  true,
                  l.lpTargetMultichannel,
                  Icons.surround_sound_rounded,
                ),
              ),
            ],
          ),
          if (hint != null) ...[const SizedBox(height: AuraSpace.xs), hint],
        ],
      );
    }

    return Row(
      children: [
        pills,
        const SizedBox(width: AuraSpace.sm),
        if (hint != null) Expanded(child: hint),
      ],
    );
  }

  Widget _buildMismatchBanner(AuraPalette p, AppLocalizations l, AppModel m) {
    if (!_tMismatch) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: p.warning.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.warning.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 14, color: p.warning),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              l.lpCodeMismatch,
              style: captionOf(p, color: p.warning),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  bool get _isNonDefaultFontSize =>
      (_editorFontSize - _kDefaultFontSize).abs() > 0.01;

  /// 字号缩放与复位按钮组（内嵌状态栏与全屏编辑器底栏共用同一组）。
  /// 仅非默认字号时显示复位按钮；保留 liveprog.fontReset key 与录制上报。
  List<Widget> _editorFontButtons(
    BuildContext context,
    AuraPalette p,
    AppLocalizations l, {
    VoidCallback? onChanged,
  }) {
    return [
      IconButton(
        tooltip: l.libEditorFontSmaller,
        icon: const Icon(Icons.text_decrease_rounded, size: 16),
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: context.touchTargetAtLeast(28),
          height: context.touchTargetAtLeast(28),
        ),
        onPressed: () {
          _zoomEditor(-0.5);
          onChanged?.call();
        },
      ),
      IconButton(
        tooltip: l.libEditorFontBigger,
        icon: const Icon(Icons.text_increase_rounded, size: 16),
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: context.touchTargetAtLeast(28),
          height: context.touchTargetAtLeast(28),
        ),
        onPressed: () {
          _zoomEditor(0.5);
          onChanged?.call();
        },
      ),
      if (_isNonDefaultFontSize)
        Tooltip(
          message:
              '${(_editorFontSize / _kDefaultFontSize * 100).round()}% (${l.liveprogFontReset})',
          child: Builder(
            builder: (resetContext) => IconButton(
              key: const ValueKey('liveprog.fontReset'),
              icon: Icon(
                Icons.restart_alt_rounded,
                size: 16,
                color: p.accent,
              ),
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: context.touchTargetAtLeast(28),
                height: context.touchTargetAtLeast(28),
              ),
              onPressed: () {
                DebugTrace.instance.controlHit(
                  'liveprog.fontReset',
                  context: resetContext,
                  widget: 'button',
                  section: 'liveprog',
                );
                _resetEditorFontSize();
                onChanged?.call();
              },
            ),
          ),
        ),
    ];
  }

  Widget _buildStatusBar(AuraPalette p, AppLocalizations l, AppModel m) {
    final st = _tStatus;
    final err = _tError;
    final failed = st < 0 || (st == 0 && err != null);

    final Widget statusBadge;
    if (_issues.isNotEmpty) {
      statusBadge = InkWell(
        onTap: () {
          setState(() => _showConsole = true);
          if (_issues.first.line > 0) _gotoLine(_issues.first.line);
        },
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        child: Container(
          constraints: BoxConstraints(
            minHeight: context.touchTargetAtLeast(17),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.warning_amber_rounded, size: 13, color: p.warning),
              const SizedBox(width: 4),
              Text(
                l.lpIssues(_issues.length),
                style: monoOf(p, size: 11, color: p.warning),
              ),
            ],
          ),
        ),
      );
    } else if (failed) {
      statusBadge = InkWell(
        onTap: () => setState(() => _showConsole = true),
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        child: Container(
          constraints: BoxConstraints(
            minHeight: context.touchTargetAtLeast(17),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 13, color: p.error),
              const SizedBox(width: 4),
              Text(l.lpStatusError, style: monoOf(p, size: 11, color: p.error)),
            ],
          ),
        ),
      );
    } else if (_isCodeDirty) {
      final runningOld = _tEnabled ? ' (${l.lpRunningOldCode})' : '';
      statusBadge = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.edit_note_rounded, size: 14, color: p.accent),
          const SizedBox(width: 4),
          Text(
            '${l.lpUncompiled}$runningOld',
            style: monoOf(p, size: 11, color: p.accent),
          ),
        ],
      );
    } else {
      statusBadge = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_outline_rounded, size: 13, color: p.success),
          const SizedBox(width: 4),
          Text(l.lpReady, style: monoOf(p, size: 11, color: p.success)),
        ],
      );
    }

    // 2026-12-27 用户裁定：状态（就绪/未编译/编译失败）右对齐；坐标、字符
    // 统计、字号调整左对齐。左侧指标放不下时在自身 Wrap 内换行，状态始终
    // 贴右缘。
    return Row(
      key: const ValueKey('liveprog-status-bar'),
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Wrap(
            key: const ValueKey('liveprog-status-metrics'),
            alignment: WrapAlignment.start,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AuraSpace.sm,
            runSpacing: 2,
            children: [
              Text(
                l.libLnCol(_cursorLine, _cursorCol),
                style: monoOf(p, size: 11, color: p.textDim),
              ),
              Text(
                l.lpChars(_code.text.length),
                style: monoOf(p, size: 11, color: p.textDim),
              ),
              // UX-LIB-26：触屏字号缩放按钮（桌面 Ctrl+滚轮之外的人口）；
              // 非默认字号时同一组内追加复位按钮（替代编辑区左上角悬浮 chip）。
              ..._editorFontButtons(context, p, l),
            ],
          ),
        ),
        const SizedBox(width: AuraSpace.sm),
        KeyedSubtree(
          key: const ValueKey('liveprog-status-badge'),
          child: statusBadge,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = AppLocalizations.of(context)!;
    final m = widget.model;

    final codeStyle = monoOf(
      p,
      size: _editorFontSize,
      color: p.text,
    ).copyWith(height: 1.5);
    final codeStrut = StrutStyle(
      fontFamily: codeStyle.fontFamily,
      fontSize: codeStyle.fontSize,
      height: codeStyle.height,
      forceStrutHeight: true,
    );
    final calculatedLineHeight = _calculateLineHeight(codeStyle);
    final gutterFontSize = (_editorFontSize - 1.0).clamp(9.0, 22.0);
    final lineCount = _code.text.split('\n').length;
    final gutterWidth = LineNumberGutter.widthFor(
      lineCount: lineCount,
      fontSize: gutterFontSize,
    );
    final textScaler = MediaQuery.textScalerOf(context);

    return Stack(
      fit: StackFit.passthrough,
      children: [
        PageScaffold(
      eyebrow: l.lpEyebrowDsp,
      title: l.lpTitleEditor,
      pageId: 'liveprog',
      hideHeaderOnCompact: true,
      children: [
        // ---- IDE 核心工作区卡片（目标切换 + 顶栏 + 编译提示条 + 编辑器
        //      + 状态行 + 控制台紧密组合）----
        // 2026-12-04（用户裁定）：立体声/多声道切换不再作为页面独立子项，
        // 收进编辑器卡内，消除 PageScaffold 卡片间距叠加造成的过大空隙。
        Container(
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(AuraRadius.md),
            border: Border.all(color: p.hairline),
          ),
          padding: const EdgeInsets.all(AuraSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 0. 编辑目标切换（方案 B）：立体声脚本 / 多声道脚本
              // 监听模型：页面在 IndexedStack 中保活，切换音频模式后
              // modeCaps.mcScript 变化必须立即刷新禁用态与提示，不能
              // 停留在首次构建时的 APO 判定。
              ListenableBuilder(
                listenable: m,
                builder: (_, _) => _buildTargetToggle(p, l),
              ),
              const SizedBox(height: 6),
              // 1. 顶栏工具行
              ListenableBuilder(
                listenable: m,
                builder: (_, _) => LiveprogIdeToolbar(
                  isApplied: _tEnabled,
                  isCompiling: _compiling,
                  isCodeDirty: _isCodeDirty,
                  hasCompiledSuccessfully:
                      _tStatus == 1 && _tError == null && !_isCodeDirty,
                  isConsoleOpen: _showConsole,
                  isOutlineOpen: _showOutline,
                  isFindReplaceOpen: _showFindReplace,
                  isEditorExpanded: _expandedEditor,
                  compactEditor: context.isMobile,
                  onToggleApply: _toggleApply,
                  onCompile: _compile,
                  onFileAction: _handleFileAction,
                  onOpenLibrary: _openLibrary,
                  onEditAction: _handleEditAction,
                  onOpenManual: _openManual,
                  onToggleConsole: () =>
                      setState(() => _showConsole = !_showConsole),
                  onNotice: (t) => widget.model.postNotice(t),
                  onToggleEditorExpand: () {
                    if (context.isMobile) {
                      _showCompactFullscreenEditor();
                    } else {
                      setState(() => _expandedEditor = !_expandedEditor);
                    }
                  },
                ),
              ),
              const SizedBox(height: 6),

              // 2. 编译信息提示条 (根据状态智能响应且高度针对)
              ListenableBuilder(
                listenable: m,
                builder: (_, _) => _buildCompileCapsule(context, p, l, m),
              ),

              // 3. 指纹漂移警告 (若有)
              ListenableBuilder(
                listenable: m,
                builder: (_, _) {
                  if (!_tMismatch) return const SizedBox.shrink();
                  return Column(
                    children: [
                      const SizedBox(height: 6),
                      _buildMismatchBanner(p, l, m),
                    ],
                  );
                },
              ),

              // 4. 查找与替换工具条
              if (_showFindReplace) ...[
                const SizedBox(height: 4),
                FindReplaceBar(
                  codeController: _code,
                  onTextModified: () => _onCodeChanged(_code.text),
                  onRevealOffset: _revealOffset,
                  onNotice: (t, {actionLabel, onAction}) =>
                      widget.model.postNotice(t,
                          actionLabel: actionLabel, onAction: onAction),
                  onClose: () => setState(() => _showFindReplace = false),
                ),
                const SizedBox(height: 4),
              ] else ...[
                const SizedBox(height: 6),
              ],

              // 5. 代码编辑器与大纲分栏
              Listener(
                onPointerSignal: _onEditorPointerSignal,
                child: Stack(
                  children: [
                    // 内嵌编辑区：滚轮在编辑器内滚动，到边不带动整页
                    //（2026-12-04 用户裁定，与插件/扫描目录同口径）。
                    ScrollTrap(
                      child: Container(
                        // UX-LIB-35：矮屏（横屏）编辑器高按屏高比例，
                        // 不再固定 420 靠整页滚动找光标。
                        height: _expandedEditor
                            ? 620
                            : (MediaQuery.sizeOf(context).height < 600
                                  ? (MediaQuery.sizeOf(context).height * 0.5)
                                        .clamp(240.0, 420.0)
                                  : 420),
                        decoration: BoxDecoration(
                          color: p.panelRaised,
                          borderRadius: BorderRadius.circular(AuraRadius.sm),
                          border: Border.all(color: p.hairline),
                        ),
                        child: LayoutBuilder(
                          builder: (context, box) {
                            // 编辑区文本可用宽度 = 内容区 − 大纲栏 − 行号栏 − 左右 contentPadding
                            // UX-LIB-35：窄屏大纲改覆盖层，不占编辑区宽度。
                            final inlineOutline =
                                _showOutline && box.maxWidth >= 600;
                            final editorTextWidth =
                                (box.maxWidth -
                                        (inlineOutline ? 201.0 : 0.0) -
                                        gutterWidth -
                                        _kEditorScrollbarGutter -
                                        AuraSpace.md * 2)
                                    .clamp(1.0, double.infinity);
                            final lineMetrics = _resolveLineMetrics(
                              slot: 'inline',
                              text: _code.text,
                              style: codeStyle,
                              strutStyle: codeStrut,
                              textWidth: editorTextWidth,
                              textScaler: textScaler,
                              fallbackLineAdvance: calculatedLineHeight,
                            );

                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (inlineOutline) ...[
                                  SizedBox(
                                    width: 200,
                                    child: CodeOutlinePanel(
                                      code: _code.text,
                                      activeLine: _cursorLine,
                                      onSelectLine: _gotoLine,
                                    ),
                                  ),
                                  VerticalDivider(
                                    width: 1,
                                    thickness: 1,
                                    color: p.hairline,
                                  ),
                                ],
                                LineNumberGutter(
                                  editorScrollCtrl: _editorScrollCtrl,
                                  metrics: lineMetrics,
                                  errorLines: _code.errorLines,
                                  activeLine: _cursorLine,
                                  onSelectLine: _gotoLine,
                                  fontSize: gutterFontSize,
                                  editorFontSize: _editorFontSize,
                                ),
                                Expanded(
                                  child: Scrollbar(
                                    controller: _editorScrollCtrl,
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: CallbackShortcuts(
                                            bindings:
                                                <
                                                  ShortcutActivator,
                                                  VoidCallback
                                                >{
                                                  const SingleActivator(
                                                    LogicalKeyboardKey.keyF,
                                                    control: true,
                                                  ): () {
                                                    setState(
                                                      () => _showFindReplace =
                                                          !_showFindReplace,
                                                    );
                                                  },
                                                  const SingleActivator(
                                                    LogicalKeyboardKey.keyS,
                                                    control: true,
                                                  ): _saveAs,
                                                  const SingleActivator(
                                                    LogicalKeyboardKey.enter,
                                                    control: true,
                                                  ): _compile,
                                                },
                                            child: Actions(
                                              actions: <Type, Action<Intent>>{
                                                _EelTabIntent: _EelTabAction(),
                                              },
                                              child: Shortcuts(
                                                shortcuts:
                                                    const <
                                                      ShortcutActivator,
                                                      Intent
                                                    >{
                                                      SingleActivator(
                                                        LogicalKeyboardKey.tab,
                                                      ): _EelTabIntent(
                                                        shift: false,
                                                      ),
                                                      SingleActivator(
                                                        LogicalKeyboardKey.tab,
                                                        shift: true,
                                                      ): _EelTabIntent(
                                                        shift: true,
                                                      ),
                                                    },
                                                child: Theme(
                                                  data: Theme.of(context).copyWith(
                                                    textSelectionTheme:
                                                        TextSelectionThemeData(
                                                          cursorColor: p.accent,
                                                          selectionColor: p
                                                              .accent
                                                              .withValues(
                                                                alpha: 0.28,
                                                              ),
                                                          selectionHandleColor:
                                                              p.accent,
                                                        ),
                                                  ),
                                                  child: ScrollConfiguration(
                                                    behavior:
                                                        const _EditorScrollBehavior(),
                                                    child: TextField(
                                                      autocorrect: false,
                                                      enableSuggestions: false,
                                                      smartDashesType:
                                                          SmartDashesType
                                                              .disabled,
                                                      smartQuotesType:
                                                          SmartQuotesType
                                                              .disabled,
                                                      controller: _code,
                                                      focusNode: _editorFocus,
                                                      scrollController:
                                                          _editorScrollCtrl,
                                                      maxLines: null,
                                                      expands: true,
                                                      style: codeStyle,
                                                      strutStyle: codeStrut,
                                                      cursorColor: p.accent,
                                                      cursorWidth: 2.5,
                                                      cursorRadius:
                                                          const Radius.circular(
                                                            2,
                                                          ),
                                                      cursorOpacityAnimates:
                                                          false,
                                                      decoration:
                                                          const InputDecoration(
                                                            isDense: true,
                                                            border: InputBorder
                                                                .none,
                                                            visualDensity:
                                                                VisualDensity
                                                                    .standard,
                                                            contentPadding:
                                                                EdgeInsets.all(
                                                                  AuraSpace.md,
                                                                ),
                                                          ),
                                                      onChanged: _onCodeChanged,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(
                                          width: _kEditorScrollbarGutter,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                    if (_showOutline && MediaQuery.sizeOf(context).width < 600)
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: 240,
                        child: Material(
                          elevation: 6,
                          color: p.panelRaised,
                          child: CodeOutlinePanel(
                            code: _code.text,
                            activeLine: _cursorLine,
                            onSelectLine: (line) {
                              _gotoLine(line);
                              setState(() => _showOutline = false);
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),

              // 6. 底部状态行
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: ListenableBuilder(
                  listenable: m,
                  builder: (_, _) => _buildStatusBar(p, l, m),
                ),
              ),

              // 7. 控制台与诊断输出面板（折叠/展开）
              if (_showConsole) ...[
                const SizedBox(height: 6),
                LiveprogConsolePanel(
                  model: m,
                  // UX-LIB-01：控制台按当前编辑目标显示状态/错误。
                  status: _tStatus,
                  error: _tError,
                  compileMs: _tCompileMs,
                  isCompiling: _compiling,
                  activeSliders: _activeSliders,
                  issues: _issues,
                  onGotoLine: _gotoLine,
                  onClose: () => setState(() => _showConsole = false),
                ),
              ],
            ],
          ),
        ),

        // ---- 脚本参数调节滑块面板 ----
        LiveprogSlidersPanel(
          model: m,
          activeSliders: _activeSliders,
          mcTarget: _mc,
        ),
      ],
    ),
        _TickerModeObserver(onChanged: _onTickerModeChanged),
      ],
    );
  }
}

/// 只订阅 TickerMode 的零尺寸探针：切页时仅它重建，不带动整页。
class _TickerModeObserver extends StatefulWidget {
  final ValueChanged<bool> onChanged;
  const _TickerModeObserver({required this.onChanged});

  @override
  State<_TickerModeObserver> createState() => _TickerModeObserverState();
}

class _TickerModeObserverState extends State<_TickerModeObserver> {
  bool? _last;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (_last == enabled) return;
    _last = enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChanged(enabled);
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/* ---- Tab 缩进意图 ---- */
class _EelTabIntent extends Intent {
  final bool shift;
  const _EelTabIntent({this.shift = false});
}

class _EelTabAction extends Action<_EelTabIntent> {
  _EelTabAction();

  @override
  Object? invoke(covariant _EelTabIntent intent) {
    final ctx = primaryFocus?.context;
    if (ctx != null) {
      final state = ctx.findAncestorStateOfType<_LiveprogPageState>();
      state?._insertTab(indentLess: intent.shift);
    }
    return null;
  }
}
