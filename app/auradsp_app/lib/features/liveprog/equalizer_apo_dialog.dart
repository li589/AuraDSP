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
import 'dart:convert' show utf8;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/design.dart';
import '../../core/io/resource_gate.dart';
import '../../core/liveprog/equalizer_apo_parser.dart';
import '../../core/liveprog/rbj_biquad_generator.dart';
import '../../core/notice.dart';
import '../../core/path_memory.dart';
import '../../core/theme.dart';
import '../../core/ui_helpers.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/aura_dialog.dart';
import '../widgets.dart';

class EqualizerApoDialog extends StatefulWidget {
  final String? initialText;

  /// 打开文件读取失败时的回调（全面复审 S1，UI-14）：对话框本身
  /// 无 AppModel 引用，失败反馈由调用方接线，避免静默无反应。
  final VoidCallback? onReadError;

  /// 提示消息回调（APO-IMP-1 S4）：数值超限拒收等事件经调用方投进
  /// AppModel.postNotice → NoticeHost（app 唯一瞬时通知呈现点，
  /// 见 features/notice_host.dart 的契约：投递方禁止再自行 SnackBar）。
  final void Function(String message, NoticeLevel level)? onNotice;

  /// 是否允许产出多声道脚本（APO-IMP-1 S4）：由调用方按
  /// AppModel.modeCaps.mcScript 传入——sysapo 下 MC 脚本不入参数块。
  final bool allowMultichannel;

  const EqualizerApoDialog({
    super.key,
    this.initialText,
    this.onReadError,
    this.onNotice,
    this.allowMultichannel = true,
  });

  static Future<ApoDialogResult?> show(
    BuildContext context, {
    String? initialText,
    VoidCallback? onReadError,
    void Function(String message, NoticeLevel level)? onNotice,
    bool allowMultichannel = true,
  }) {
    return showDialog<ApoDialogResult?>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => EqualizerApoDialog(
        initialText: initialText,
        onReadError: onReadError,
        onNotice: onNotice,
        allowMultichannel: allowMultichannel,
      ),
    );
  }

  @override
  State<EqualizerApoDialog> createState() => _EqualizerApoDialogState();
}

class _EqualizerApoDialogState extends State<EqualizerApoDialog> {
  late final ApoInputEditingController _inputCtrl;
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

  /// 生成物超过引擎 1MiB 上限/滤波器数量超过 UI 上限：禁用 Apply 并提示。
  bool _outputLimitExceeded = false;

  /// 不受支持的作用域指令的处理策略（APO-IMP-1 S4）——默认丢弃之后内容。
  ApoDirectivePolicy _policy = ApoDirectivePolicy.dropAfter;

  /// 当前策略下仍需用户知情的不受支持指令清单（RV22-APP-31）。
  List<ApoDirectiveHit> _directives = const [];

  /// 当前配置是否需要多声道脚本（liveprog.mc）。
  bool _multichannel = false;

  /// 上次弹过的超限提示指纹（避免同一批行反复弹）。
  String _lastOutOfRangeKey = '';

  /// 重算写着色集合时抑制文本监听器（RV22-APP-22）：着色 notify 不得
  /// 经监听器再排一次防抖重算。
  bool _suppressInputListener = false;

  /// 0 有效滤波器且有不支持指令（RV22-APP-23）：导入结果近空，
  /// 禁用 Apply 并明示，避免误以为导入成功覆盖编辑器。
  bool get _noFilterUnsupported =>
      _parsedConfig.activeFilters.isEmpty &&
      _parsedConfig.issues
          .any((i) => i.kind == ApoIssueKind.unsupportedDirective);

  @override
  void initState() {
    super.initState();
    _inputCtrl = ApoInputEditingController(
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
    if (_suppressInputListener) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) _recompute();
    });
  }

  void _recompute() {
    // RV22-APP-22：立即重算（清屏/选文件/切策略/开关）与待触发防抖互斥，
    // 取消待触发的那次，避免同一文本解析两遍。
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final text = _inputCtrl.text;
    final config = EqualizerApoParser.parse(
      text,
      directivePolicy: _policy,
    );
    final tooManyFilters =
        config.activeFilters.length > RbjBiquadGenerator.maxActiveFilters;
    var generated = '';
    var outputLimitExceeded = tooManyFilters;
    if (!tooManyFilters && !config.inputTooLarge) {
      generated = RbjBiquadGenerator.generate(
        config: config,
        channelSwap: _swapChannels,
        invertPolarity: _invertPolarity,
      );
      if (utf8.encode(generated).length > RbjBiquadGenerator.maxOutputBytes) {
        outputLimitExceeded = true;
      }
    }

    // 行内着色分层：拒收（红）与被策略跳过（琥珀）。
    final rejected = <int>{};
    final skipped = <int>{};
    for (final issue in config.issues) {
      // 聚合 issue 展开行区间着色（行数已被解析前闸门封顶）。
      final lines = [
        for (var ln = issue.line; ln <= issue.lastLine; ln++) ln,
      ];
      switch (issue.kind) {
        case ApoIssueKind.outOfRange:
        case ApoIssueKind.malformedSyntax:
        case ApoIssueKind.unknownFilterType:
        case ApoIssueKind.unknownParameter:
        case ApoIssueKind.inputTooLarge:
          rejected.addAll(lines);
        case ApoIssueKind.unsupportedChannel:
        case ApoIssueKind.skippedByPolicy:
          skipped.addAll(lines);
        case ApoIssueKind.unsupportedDirective:
        case ApoIssueKind.unknownDirective:
          break;
      }
    }

    setState(() {
      _parsedConfig = config;
      _generatedCode = outputLimitExceeded ? '' : generated;
      _outputLimitExceeded = outputLimitExceeded;
      // RV22-APP-31：清单按当前策略模拟，已在丢弃区间内的指令不多报。
      _directives =
          EqualizerApoParser.scanDirectives(text, policy: _policy);
      _multichannel = config.requiresMultichannel;
      _suppressInputListener = true;
      _inputCtrl.errorLines = rejected;
      _inputCtrl.skippedLines = skipped;
      _suppressInputListener = false;
    });

    _notifyOutOfRange(rejected);
  }

  /// 数值超限拒收 → 弹一次提示（同一批行不重复弹）。
  void _notifyOutOfRange(Set<int> rejectedLines) {
    final outOfRange = _parsedConfig.issues
        .where((i) => i.kind == ApoIssueKind.outOfRange)
        .map((i) => i.line)
        .toList()
      ..sort();
    if (outOfRange.isEmpty) {
      _lastOutOfRangeKey = '';
      return;
    }
    final key = outOfRange.join(',');
    if (key == _lastOutOfRangeKey) return;
    _lastOutOfRangeKey = key;
    // 延后到帧后：initState 阶段 context 尚不能用于 inherited 查找（l10n）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l = l10nOf(context);
      widget.onNotice?.call(
        l.lpApoOutOfRangeNotice(outOfRange.length, outOfRange.join('、')),
        NoticeLevel.warning,
      );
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
    if (!renderEditable.attached) return;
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

  /// 策略选项（互斥单选）。
  Widget _policyChoice(
    AuraPalette p,
    ApoDirectivePolicy policy,
    String label,
  ) {
    final selected = _policy == policy;
    // RV22-APP-30：单选选中态不能只靠图标，补 Semantics selected。
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
      onTap: () {
        if (_policy == policy) return;
        setState(() => _policy = policy);
        _recompute();
      },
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
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 15,
              color: selected ? p.accent : p.textDim,
            ),
            const SizedBox(width: 4),
            Text(label, style: captionOf(p)),
          ],
        ),
      ),
      ),
    );
  }

  /// 当前策略的后果说明。
  String _policyHint(AppLocalizations l) => switch (_policy) {
        ApoDirectivePolicy.dropAfter => l.lpApoPolicyDropAfterHint,
        ApoDirectivePolicy.dropScope => l.lpApoPolicyDropScopeHint,
        ApoDirectivePolicy.ignore => l.lpApoPolicyIgnoreHint,
      };

  /// RV22-APP-30：输入非空且非默认示例时，清屏/选文件覆盖先确认
  /// （触屏无 Ctrl+Z，误触即丢粘贴内容）。
  bool get _inputIsUserContent =>
      _inputCtrl.text.trim().isNotEmpty &&
      _inputCtrl.text != _defaultExample;

  Future<bool> _confirmDiscardInput(String body) async {
    if (!_inputIsUserContent) return true;
    final l = l10nOf(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.lpApoClearConfirmTitle),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l.dlgCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l.pathPickerConfirm),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _loadExample() async {
    final l = l10nOf(context);
    if (!await _confirmDiscardInput(l.lpApoReplaceConfirmBody)) return;
    if (!mounted) return;
    _inputCtrl.text = _defaultExample;
    _recompute();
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
      if (!await _confirmDiscardInput(l.lpApoReplaceConfirmBody)) return;
      if (!mounted) return;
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
      // RV22-APP-30：开关选中态补 Semantics checked。
      return Semantics(
        button: true,
        checked: value,
        child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        // RV18-APP-31：触屏撑到 44dp 后子行须垂直居中。此前 Container
        // minHeight+padding 使子行贴顶；改定高 SizedBox+Row 居中
        //（Container alignment 会在 Wrap 里撑满可用高，勿用）。
        child: Container(
          height: context.touchTargetAtLeast(22),
          padding: const EdgeInsets.symmetric(horizontal: 6),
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
          // RV22-APP-24：高度随视口（含键盘 inset 与对话框外边距）收缩，
          // 下限不再钉死 220；内容整体可滚动，矮高下状态条/策略卡/编辑区
          // 挤不下时滚动到达而非 RenderFlex overflow，Apply 在 actions
          // 区恒可达。
          final inset = auraDialogInset(dialogCtx);
          final viewInsets = MediaQuery.viewInsetsOf(dialogCtx);
          final dialogWidth = (size.width - 24).clamp(240.0, 880.0);
          final dialogHeight =
              (size.height - viewInsets.bottom - inset.vertical - 160)
                  .clamp(140.0, 520.0);
          // 编辑区高度：桌面按剩余空间填满，矮高/窄屏给可用下限后靠滚动。
          final nonEditorEstimate = 76.0 +
              (_directives.isNotEmpty ? 210.0 : 0.0) +
              (_multichannel ? 24.0 : 0.0) +
              36.0;
          final editorHeight = (dialogHeight - nonEditorEstimate)
              .clamp(size.width < 600 ? 260.0 : 180.0, 520.0);
          return SizedBox(
            width: dialogWidth,
            height: dialogHeight,
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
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
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Wrap(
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
                          // 输出目标徽标（APO-IMP-1 S4）：多声道配置 → 多声道脚本
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _multichannel
                                    ? Icons.surround_sound_rounded
                                    : Icons.speaker_rounded,
                                size: 14,
                                color: _multichannel ? p.accent : p.textDim,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _multichannel
                                    ? l.lpApoTargetMultichannel
                                    : l.lpApoTargetStereo,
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
                      ),
                      const SizedBox(width: AuraSpace.xs),
                      IconButton(
                        tooltip: l.libClear,
                        icon: const Icon(
                          Icons.cleaning_services_rounded,
                          size: 14,
                        ),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: BoxConstraints.tightFor(
                          width: context.touchTargetAtLeast(26),
                          height: context.touchTargetAtLeast(26),
                        ),
                        onPressed: () async {
                          if (!await _confirmDiscardInput(
                            l.lpApoClearConfirmBody,
                          )) {
                            return;
                          }
                          _inputCtrl.clear();
                          _recompute();
                        },
                      ),
                    ],
                  ),
                ),

                // 多声道提示（APO-IMP-1 S4）：徽标旁说明将产出多声道脚本。
                if (_multichannel)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AuraSpace.xs),
                    child: Row(
                      children: [
                        Icon(
                          Icons.surround_sound_rounded,
                          size: 14,
                          color: p.accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            l.lpApoMultichannelDetectedHint,
                            style: captionOf(p).copyWith(color: p.accent),
                          ),
                        ),
                      ],
                    ),
                  ),
                // 不受支持的作用域指令：提示 + 三选一策略（APO-IMP-1 S4）
                if (_directives.isNotEmpty)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: AuraSpace.xs),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: p.panelRaised,
                      borderRadius: BorderRadius.circular(AuraRadius.sm),
                      border: Border.all(
                        color: p.warning.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 14,
                              color: p.warning,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                l.lpApoUnsupportedDirectiveTitle,
                                style: captionOf(p).copyWith(color: p.warning),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l.lpApoUnsupportedDirectiveHint,
                          style: captionOf(p).copyWith(color: p.textDim),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _directives
                              .map((d) => '${d.name}: (line ${d.line})')
                              .join('   '),
                          style: monoOf(p, size: 10.5, color: p.textDim),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: AuraSpace.sm,
                          runSpacing: 4,
                          children: [
                            _policyChoice(
                              p,
                              ApoDirectivePolicy.dropAfter,
                              l.lpApoPolicyDropAfter,
                            ),
                            _policyChoice(
                              p,
                              ApoDirectivePolicy.dropScope,
                              l.lpApoPolicyDropScope,
                            ),
                            _policyChoice(
                              p,
                              ApoDirectivePolicy.ignore,
                              l.lpApoPolicyIgnore,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _policyHint(l),
                          style: captionOf(p).copyWith(color: p.textDim),
                        ),
                        if (_parsedConfig.droppedRanges.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            l.lpApoDroppedSummary(
                              _parsedConfig.droppedRanges
                                  .map((r) => r.toString())
                                  .join(', '),
                            ),
                            style: captionOf(p).copyWith(color: p.textDim),
                          ),
                        ],
                      ],
                    ),
                  ),

                // Narrow viewports stack input and generated preview vertically.
                SizedBox(
                  height: editorHeight,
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
                    if (_parsedConfig.inputTooLarge) ...[
                      Icon(
                        Icons.error_outline_rounded,
                        size: 14,
                        color: p.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          l.lpApoInputTooLarge,
                          style: captionOf(p).copyWith(color: p.warning),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ] else if (_multichannel && !widget.allowMultichannel) ...[
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 14,
                        color: p.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          l.lpApoMcUnsupported,
                          style: captionOf(p).copyWith(color: p.warning),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ] else if (_outputLimitExceeded) ...[
                      Icon(
                        Icons.error_outline_rounded,
                        size: 14,
                         color: p.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          l.lpApoOutputTooLarge,
                          style: captionOf(p).copyWith(color: p.warning),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ] else if (_noFilterUnsupported) ...[
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 14,
                        color: p.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          l.lpApoNoFiltersUnsupported,
                          style: captionOf(p).copyWith(color: p.warning),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ] else if (_parsedConfig.hasIssues) ...[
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
                          // RV22-APP-30：点击区套触屏最小命中高。
                          onTap: () {
                            if (_parsedConfig.issues.length > 1 &&
                                !_showAllIssues) {
                              setState(() => _showAllIssues = true);
                            }
                            _selectInputLine(_parsedConfig.issues.first.line);
                          },
                        child: Container(
                          constraints: BoxConstraints(
                            minHeight: context.touchTargetAtLeast(19),
                          ),
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _showAllIssues
                                ? _parsedConfig.issues
                                      .map(
                                        (i) =>
                                            '${l.lpApoParseError(i.line, i.message)}'
                                            '${i.count > 1 ? ' (\u00d7${i.count})' : ''}',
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
            ),
          );
        },
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: p.accent,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: AuraSpace.sm,
                  vertical: AuraSpace.xs,
                ),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _loadExample,
              child: Text(l.libApoExample),
            ),
            const SizedBox(width: AuraSpace.xs),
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
          ],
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
              onPressed:
                  (_generatedCode.trim().isEmpty ||
                          _outputLimitExceeded ||
                          _parsedConfig.inputTooLarge ||
                          _noFilterUnsupported ||
                          (_multichannel && !widget.allowMultichannel))
                  ? null
                  : () => Navigator.of(context).pop(
                        ApoDialogResult(_generatedCode, _multichannel),
                      ),
              child: Text(l.lpApoApply),
            ),
          ],
        ),
      ],
    );
  }
}

/// 对话框返回值：生成的脚本 + 输出目标（true = 多声道 liveprog.mc）。
class ApoDialogResult {
  final String code;
  final bool multichannel;

  const ApoDialogResult(this.code, this.multichannel);
}

/// APO 输入框控制器：按行着色。
///
/// 拒收行（数值超界 / 语法错 / 未知类型）红底 + 波浪下划线；被策略跳过的行
/// 琥珀底（用户在输入过程中就能看出哪些行没被导入）。样式对齐 EEL 编辑器的
/// `EelSyntaxTextEditingController.errorLines`（见 features/liveprog/
/// eel_editor_support.dart）。
class ApoInputEditingController extends TextEditingController {
  ApoInputEditingController({super.text});

  Set<int> _errorLines = const {};
  Set<int> _skippedLines = const {};

  Set<int> get errorLines => _errorLines;

  set errorLines(Set<int> value) {
    // 不能按引用比较：_recompute 每次都新建 Set，即使行号集合完全
    // 相同也会 notify，进而经监听器重新排入 150ms 重算，形成永不
    // 停止的「重算 → notify → 重算」循环（2026-12-21 APP 高危）。
    if (!setEquals(_errorLines, value)) {
      _errorLines = value;
      notifyListeners();
    }
  }

  Set<int> get skippedLines => _skippedLines;

  set skippedLines(Set<int> value) {
    if (!setEquals(_skippedLines, value)) {
      _skippedLines = value;
      notifyListeners();
    }
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final textVal = text;
    if (textVal.isEmpty) {
      return TextSpan(style: style, text: '');
    }
    const errorDecoration = TextStyle(
      backgroundColor: Color(0x38FF4D4D),
      decoration: TextDecoration.underline,
      decorationColor: Color(0xFFFF4D4D),
      decorationStyle: TextDecorationStyle.wavy,
    );
    const skippedDecoration = TextStyle(backgroundColor: Color(0x2EFFB74D));

    final spans = <TextSpan>[];
    var line = 1;
    for (final m in RegExp(r'[^\n]*\n|[^\n]+$').allMatches(textVal)) {
      final piece = m.group(0)!;
      var s = style;
      if (_errorLines.contains(line)) {
        s = (s ?? const TextStyle()).merge(errorDecoration);
      }
      if (_skippedLines.contains(line)) {
        s = (s ?? const TextStyle()).merge(skippedDecoration);
      }
      spans.add(TextSpan(text: piece, style: s));
      line++;
    }
    return TextSpan(style: style, children: spans);
  }
}
