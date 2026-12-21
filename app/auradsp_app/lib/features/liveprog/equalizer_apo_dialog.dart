/*
 * equalizer_apo_dialog.dart — EqualizerAPO 预设转换为 EEL2 交互对话框
 *
 * Clean-Room 原则实现：
 * - 支持外部 .txt 文件加载或直接文本粘贴
 * - 实时解析滤波器指令与 Preamp 增益
 * - 支持声道互换 (L <-> R) 与极性反转 (180°) 配置
 * - 即时双栏预览：原始配置 vs 生成的 EEL2 脚本
 * - 一键填入编辑器
 */

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/design.dart';
import '../../core/io/resource_gate.dart';
import '../../core/liveprog/equalizer_apo_parser.dart';
import '../../core/liveprog/rbj_biquad_generator.dart';
import '../../core/path_memory.dart';
import '../../core/theme.dart';
import '../../core/ui_helpers.dart';
import '../../ui/aura_dialog.dart';
import '../widgets.dart';

class EqualizerApoDialog extends StatefulWidget {
  final String? initialText;

  /// 打开文件读取失败时的回调（全面复审 S1，UI-14）：对话框本身
  /// 无 AppModel 引用，失败反馈由调用方接线，避免静默无反应。
  final VoidCallback? onReadError;

  const EqualizerApoDialog({super.key, this.initialText, this.onReadError});

  static Future<String?> show(
    BuildContext context, {
    String? initialText,
    VoidCallback? onReadError,
  }) {
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => EqualizerApoDialog(
        initialText: initialText,
        onReadError: onReadError,
      ),
    );
  }

  @override
  State<EqualizerApoDialog> createState() => _EqualizerApoDialogState();
}

class _EqualizerApoDialogState extends State<EqualizerApoDialog> {
  late final TextEditingController _inputCtrl;
  final FocusNode _inputFocus = FocusNode(debugLabel: 'equalizer_apo.input');
  final GlobalKey _inputKey = GlobalKey(debugLabel: 'equalizer_apo.inputField');
  // 错误行定位要驱动输入框自己的滚动（见 _revealInputOffset）。
  final ScrollController _inputScroll = ScrollController();
  Timer? _debounceTimer;
  bool _swapChannels = false;
  bool _invertPolarity = false;

  ApoConfiguration _parsedConfig = const ApoConfiguration();
  String _generatedCode = '';
  bool _showAllIssues = false;

  @override
  void initState() {
    super.initState();
    _inputCtrl = TextEditingController(
      text: widget.initialText ?? _defaultExample,
    );
    _inputCtrl.addListener(_onInputChanged);
    _recompute();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _inputCtrl.removeListener(_onInputChanged);
    _inputCtrl.dispose();
    _inputFocus.dispose();
    _inputScroll.dispose();
    super.dispose();
  }

  static const _defaultExample = '''Preamp: -4.5 dB
Filter 1: ON PK Fc 32 Hz Gain 3.0 dB Q 1.41
Filter 2: ON PK Fc 64 Hz Gain 2.0 dB Q 1.41
Filter 3: ON PK Fc 1000 Hz Gain -2.5 dB Q 2.00
Filter 4: ON HSC Fc 8000 Hz Gain 2.0 dB Q 0.71
''';

  void _onInputChanged() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) _recompute();
    });
  }

  void _recompute() {
    final text = _inputCtrl.text;
    final config = EqualizerApoParser.parse(text);
    final generated = RbjBiquadGenerator.generate(
      config: config,
      channelSwap: _swapChannels,
      invertPolarity: _invertPolarity,
    );

    setState(() {
      _parsedConfig = config;
      _generatedCode = generated;
    });
  }

  void _selectInputLine(int line) {
    final text = _inputCtrl.text;
    var offset = 0;
    for (var i = 1; i < line; i++) {
      final nl = text.indexOf('\n', offset);
      if (nl < 0) {
        offset = text.length;
        break;
      }
      offset = nl + 1;
    }
    final end = text.indexOf('\n', offset);
    _inputCtrl.selection = TextSelection(
      baseOffset: offset,
      extentOffset: end < 0 ? text.length : end,
    );
    // L-40：只设选区既不获焦也不滚动，长文件里错误行仍在视口外——点了
    // 看起来「没反应」。先获焦，再把该行滚进输入框视口。
    _inputFocus.requestFocus();
    // 滚动延后到下一帧：多条错误时首次点击会先展开全部（底部行变高、
    // 输入框变矮），按新布局算位置才准。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _revealInputOffset(offset);
    });
  }

  /// 把输入框里 [offset] 处的那一行滚进视口（已在视口内则不动）。
  ///
  /// 直接驱动输入框自己的 [_inputScroll]，不走两条看似可行的近路
  /// （2026-12-19 实测都不动）：`RenderObject.showOnScreen` 经
  /// `RenderViewport.showOnScreen` 时尊重 `allowImplicitScrolling`，而
  /// TextField 内部滚动默认不允许隐式滚动，调用一路冒泡到外层；错误行的
  /// InkWell 不抢焦点，输入框原本已获焦时 requestFocus 是空操作，框架也
  /// 不会因焦点变化而滚。Flutter 3.50 的 EditableText 上方没有 Scrollable
  /// 元素，所以滚动控制器必须显式挂到 TextField 上。
  void _revealInputOffset(int offset) {
    final editableElement = _findEditableText();
    if (editableElement == null) return;
    final state = (editableElement as StatefulElement).state;
    if (state is! EditableTextState || !_inputScroll.hasClients) return;
    final renderEditable = state.renderEditable;
    if (renderEditable == null || !renderEditable.attached) return;
    final caret =
        renderEditable.getLocalRectForCaret(TextPosition(offset: offset));
    // 光标矩形与滚动位置同属输入框的内容坐标系（Flutter 3.50 实测：
    // RenderEditable 上方既无 Scrollable 也无 RenderAbstractViewport，
    // 视口高度只能取 position.viewportDimension）。
    final position = _inputScroll.position;
    final top = caret.top - position.pixels;
    final bottom = caret.bottom - position.pixels;
    final extent = position.viewportDimension;
    const margin = 8.0;
    double? target;
    if (top < margin) {
      target = position.pixels + top - margin;
    } else if (bottom > extent - margin) {
      target = position.pixels + bottom - extent + margin;
    }
    if (target == null) return;
    target = target.clamp(position.minScrollExtent, position.maxScrollExtent);
    position.animateTo(
      target,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    );
  }

  /// 输入框内部的 [EditableText] 元素（TextField 不对外暴露其滚动与光标）。
  Element? _findEditableText() {
    final root = _inputKey.currentContext;
    if (root is! Element) return null;
    Element? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget is EditableText) {
        found = element;
        return;
      }
      element.visitChildElements(visit);
    }

    visit(root);
    return found;
  }

  Future<void> _pickFile() async {
    final l = l10nOf(context);
    final path = await AuraPathPickerDialog.show(
      context,
      title: l.lpApoOpenFile,
      allowedExtensions: ['txt'],
      memorySlot: PathMemory.slotLastScriptDir,
    );
    if (path != null && mounted) {
      final read = ResourceGate.readText(path);
      if (!read.ok) {
        // 全面复审 S1（UI-14）：读失败不再静默（与 LiveProg 导入
        // 失败有通知的口径对齐，经回调外发）。
        widget.onReadError?.call();
        return;
      }
      _inputCtrl.text = read.text!;
      _recompute();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);

    Widget optionToggle({
      required bool value,
      required String label,
      required VoidCallback onTap,
    }) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          constraints: BoxConstraints(
            minHeight: context.touchTargetAtLeast(19),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                value
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
                size: 15,
                color: value ? p.accent : p.textDim,
              ),
              const SizedBox(width: 4),
              Text(label, style: captionOf(p)),
            ],
          ),
        ),
      );
    }

    return AlertDialog(
      insetPadding: auraDialogInset(context),
      backgroundColor: p.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AuraRadius.md),
        side: BorderSide(color: p.hairline),
      ),
      titlePadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        AuraSpace.md,
        AuraSpace.md,
        AuraSpace.xs,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: AuraSpace.md),
      actionsPadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        AuraSpace.xs,
        AuraSpace.md,
        AuraSpace.md,
      ),
      title: Row(
        children: [
          Icon(Icons.auto_fix_high_rounded, size: 20, color: p.accent),
          const SizedBox(width: AuraSpace.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l.lpApoDialogTitle, style: sectionOf(p)),
                Text(l.lpApoDialogDesc, style: captionOf(p)),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 16),
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: context.touchTargetAtLeast(28),
              height: context.touchTargetAtLeast(28),
            ),
            tooltip: l.dlgClose,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: Builder(
        builder: (dialogCtx) {
          final size = MediaQuery.sizeOf(dialogCtx);
          // UX-LIB-33：下限随视口收缩，横屏矮高不溢出。
          final dialogWidth = (size.width - 24).clamp(240.0, 880.0);
          final dialogHeight = (size.height - 160).clamp(220.0, 520.0);
          return SizedBox(
            width: dialogWidth,
            height: dialogHeight,
            child: Column(
              children: [
                // 状态条：左右拉伸占满一行，与下方编辑器等宽。
                // 摘要与两个开关同排 Wrap 排布，窄屏自动换行不挤压。
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.symmetric(vertical: AuraSpace.xs),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: p.panelRaised,
                    borderRadius: BorderRadius.circular(AuraRadius.sm),
                    border: Border.all(color: p.hairline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AuraSpace.md,
                        runSpacing: 4,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.tune_rounded,
                                size: 14,
                                color: p.accent,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                l.lpApoFiltersDetected(
                                  _parsedConfig.activeFilters.length,
                                ),
                                style: monoOf(p, size: 11, color: p.text),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.volume_up_rounded,
                                size: 14,
                                color: Color(0xFF79C0FF),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                l.lpApoPreampDetected(
                                  _parsedConfig.globalPreamp.toStringAsFixed(1),
                                ),
                                style: monoOf(p, size: 11, color: p.text),
                              ),
                            ],
                          ),
                          // 声道互换开关
                          optionToggle(
                            value: _swapChannels,
                            label: l.lpApoSwapChannels,
                            onTap: () {
                              setState(() => _swapChannels = !_swapChannels);
                              _recompute();
                            },
                          ),
                          // 极性反转开关
                          optionToggle(
                            value: _invertPolarity,
                            label: l.lpApoInvertPolarity,
                            onTap: () {
                              setState(
                                () => _invertPolarity = !_invertPolarity,
                              );
                              _recompute();
                            },
                          ),
                        ],
                      ),
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AuraSpace.sm,
                        children: [
                          if (_inputCtrl.text == _defaultExample)
                            Chip(
                              label: Text(l.libApoExample),
                              visualDensity: VisualDensity.compact,
                            ),
                          IconButton(
                            tooltip: l.libClear,
                            icon: const Icon(Icons.clear_rounded, size: 16),
                            constraints: BoxConstraints.tightFor(
                              width: context.touchTargetAtLeast(32),
                              height: context.touchTargetAtLeast(32),
                            ),
                            onPressed: () {
                              _inputCtrl.clear();
                              _recompute();
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Narrow viewports stack input and generated preview vertically.
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final stacked = size.width < 600;
                      final input = Container(
                        decoration: BoxDecoration(
                          color: p.panelRaised,
                          borderRadius: BorderRadius.circular(AuraRadius.sm),
                          border: Border.all(color: p.hairline),
                        ),
                        child: TextField(
                          key: _inputKey,
                          focusNode: _inputFocus,
                          scrollController: _inputScroll,
                          autocorrect: false,
                        enableSuggestions: false,
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
                          controller: _inputCtrl,
                          maxLines: null,
                          expands: true,
                          style: monoOf(p, size: 11.5, color: p.text),
                          decoration: InputDecoration(
                            hintText: l.lpApoPasteHint,
                            hintStyle: captionOf(
                              p,
                            ).copyWith(color: p.textDim.withValues(alpha: 0.5)),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.all(AuraSpace.sm),
                          ),
                        ),
                      );
                      final preview = Container(
                        padding: const EdgeInsets.all(AuraSpace.sm),
                        decoration: BoxDecoration(
                          color: p.panelRaised,
                          borderRadius: BorderRadius.circular(AuraRadius.sm),
                          border: Border.all(color: p.hairline),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.code_rounded,
                                  size: 13,
                                  color: p.textDim,
                                ),
                                const SizedBox(width: 4),
                                Text(l.lpApoPreview, style: captionOf(p)),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Expanded(
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  _generatedCode,
                                  style: monoOf(p, size: 11, color: p.text),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );

                      if (stacked) {
                        return Column(
                          children: [
                            Expanded(child: input),
                            const SizedBox(height: AuraSpace.sm),
                            Expanded(flex: 5, child: preview),
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(flex: 4, child: input),
                          const SizedBox(width: AuraSpace.sm),
                          Expanded(flex: 5, child: preview),
                        ],
                      );
                    },
                  ),
                ),

                // 底部状态与异常报错行（左下角显示异常报错）
                const SizedBox(height: AuraSpace.xs),
                Row(
                  children: [
                    if (_parsedConfig.hasIssues) ...[
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 14,
                        color: p.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: InkWell(
                          // UX-LIB-10：点错误行定位到输入对应行；
                          // 多条时点开看全部。
                          onTap: () {
                            if (_parsedConfig.issues.length > 1 &&
                                !_showAllIssues) {
                              setState(() => _showAllIssues = true);
                            }
                            _selectInputLine(_parsedConfig.issues.first.line);
                          },
                        child: Text(
                            _showAllIssues
                                ? _parsedConfig.issues
                                      .map(
                                        (i) => l.lpApoParseError(
                                          i.line,
                                          i.message,
                                        ),
                                      )
                                      .join('\n')
                                : '${l.lpApoParseError(_parsedConfig.issues.first.line, _parsedConfig.issues.first.message)}'
                          '${_parsedConfig.issues.length > 1 ? " (+${_parsedConfig.issues.length - 1})" : ""}',
                          style: captionOf(p).copyWith(color: p.warning),
                            maxLines: _showAllIssues ? 6 : 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ),
                    ] else if (_parsedConfig.activeFilters.isEmpty) ...[
                      Icon(
                        Icons.info_outline_rounded,
                        size: 14,
                        color: p.textDim,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          l.lpApoNoFiltersPreampOnly,
                          style: captionOf(p).copyWith(color: p.textDim),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ] else ...[
                      const Spacer(),
                    ],
                  ],
                ),
              ],
            ),
          );
        },
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        OutlinedButton.icon(
          icon: const Icon(Icons.file_open_rounded, size: 14),
          label: Text(l.lpApoImportFile),
          style: OutlinedButton.styleFrom(
            foregroundColor: p.accent,
            side: BorderSide(color: p.accent.withValues(alpha: 0.4)),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(
              horizontal: AuraSpace.md,
              vertical: AuraSpace.xs,
            ),
          ),
          onPressed: _pickFile,
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l.dlgCancel, style: labelOf(p)),
            ),
            const SizedBox(width: AuraSpace.xs),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: p.accentContrast,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: AuraSpace.md,
                  vertical: AuraSpace.xs,
                ),
              ),
              onPressed: _generatedCode.trim().isEmpty
                  ? null
                  : () => Navigator.of(context).pop(_generatedCode),
              child: Text(l.lpApoApply),
            ),
          ],
        ),
      ],
    );
  }
}
