/*
 * liveprog_sliders_panel.dart — EEL2 编辑器底部内嵌三类参数调节面板
 *
 * 紧随控制台下方，提供自适应参数调节与统一边框质感。
 * 分成三类可切换：
 * 1. 脚本参数 (Script Sliders)：自适应识别代码中全部变量（slider1..8 实时联动引擎，自定义变量展示初值与范围）
 * 2. 输入通道 (Input Channels, 8 通道)：8 声道统一架构前级平衡 (0.0~2.0x) 与全局输入增益 (-15dB~+15dB)
 * 3. 输出通道 (Output Channels, 8 通道)：8 声道后级独立增益补偿 (-15dB~+15dB) 与全局输出增益 (-15dB~+15dB)
 */
import 'package:material_ui/material_ui.dart';

import '../../../core/design.dart';
import '../../../core/param_schema.dart';
import '../../../core/state.dart';
import '../../../core/theme.dart';
import '../../../core/ui_helpers.dart';
import '../../../l10n/gen/app_localizations.dart';
import '../../../ui/widgets.dart';
import '../eel_editor_support.dart';

/// APP2-67: 枚举值域为 minVal + index*step，索引须扣除 minVal。
int enumIndexForValue(
  double value, {
  required double minVal,
  required double step,
  required int count,
}) {
  if (count <= 0) return 0;
  final s = step.isFinite && step > 0 ? step : 1.0;
  if (!value.isFinite || !minVal.isFinite) return 0;
  return ((value - minVal) / s).round().clamp(0, count - 1);
}

double enumValueForIndex(
  int index, {
  required double minVal,
  required double step,
}) {
  final s = step.isFinite && step > 0 ? step : 1.0;
  final base = minVal.isFinite ? minVal : 0.0;
  return base + index * s;
}

/// APP2-68: 步长网格以 minVal 为锚；非有限输入安全降级。
double snapSliderValue(
  double raw, {
  required double minVal,
  required double maxVal,
  required double step,
}) {
  final lo = minVal.isFinite ? minVal : 0.0;
  var hi = maxVal.isFinite ? maxVal : lo + 1.0;
  if (hi < lo) hi = lo;
  if (raw.isNaN) return lo;
  final clamped = raw.clamp(lo, hi);
  if (!step.isFinite || step <= 0) return clamped;
  final snapped = lo + ((clamped - lo) / step).round() * step;
  return snapped.clamp(lo, hi);
}

class LiveprogSlidersPanel extends StatefulWidget {
  final AppModel model;
  final Map<int, EelSliderMeta> activeSliders;

  /// 方案 B：true 时脚本滑块读写多声道脚本级（liveprogmc.paramN），
  /// 与立体声脚本滑块完全独立；输入/输出通道页签与目标无关。
  final bool mcTarget;

  /// 脚本滑块开始/结束拖动（大脚本拖动期间编辑器延后同步代码文本）。
  final ValueChanged<bool>? onSliderDragChanged;

  const LiveprogSlidersPanel({
    super.key,
    required this.model,
    required this.activeSliders,
    this.mcTarget = false,
    this.onSliderDragChanged,
  });

  @override
  State<LiveprogSlidersPanel> createState() => _LiveprogSlidersPanelState();
}

class _LiveprogSlidersPanelState extends State<LiveprogSlidersPanel> {
  int _selectedTab = 0; // 0: script, 1: input, 2: output
  bool _expanded = true;

  static const _channels8 = ['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR'];

  /// UX-LIB-25：声道码全称 tooltip。
  String _channelName(AppLocalizations l, String code) => switch (code) {
    'FL' => l.libChannelFL,
    'FR' => l.libChannelFR,
    'C' => l.libChannelC,
    'LFE' => l.libChannelLFE,
    'SL' => l.libChannelSL,
    'SR' => l.libChannelSR,
    'BL' => l.libChannelBL,
    _ => l.libChannelBR,
  };

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = AppLocalizations.of(context)!;
    final m = widget.model;

    final scriptSliders = widget.activeSliders.values.toList()
      ..sort((a, b) => a.index.compareTo(b.index));

    final compact = context.isCompactWidth;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? AuraSpace.xs : AuraSpace.sm),
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(color: p.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 顶部标题与三类切换页签栏
          Row(
            children: [
              Icon(Icons.tune_rounded, size: 14, color: p.accent),
              const SizedBox(width: AuraSpace.xs),
              // 三类切换 Pill 页签
              // P3：窄屏三枚页签会挤爆表头，改用 Expanded + FittedBox 等比缩放，
              // 保证三档全部可见且右侧复位/折叠按钮始终可达；桌面无缩放。
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  // UX-LIB-30：页签横向滚动，不再 FittedBox 等比缩小
                  // 文字与触控区（窄屏+大字体时尤其）。
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Container(
                      height: context.touchTargetAtLeast(28),
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: p.panel,
                        borderRadius: BorderRadius.circular(AuraRadius.sm),
                        border: Border.all(color: p.hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildPillTab(
                            index: 0,
                            label: l.lpTabScriptSliders,
                            count: scriptSliders.length,
                            palette: p,
                          ),
                          const SizedBox(width: 2),
                          _buildPillTab(
                            index: 1,
                            label: l.lpTabInputChannels,
                            palette: p,
                          ),
                          const SizedBox(width: 2),
                          _buildPillTab(
                            index: 2,
                            label: l.lpTabOutputChannels,
                            palette: p,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(width: compact ? 2 : AuraSpace.sm),
              if (_expanded) ...[
                if (_selectedTab == 0 && scriptSliders.isNotEmpty) ...[
                  _buildResetButton(
                    tooltip: l.lpResetAll,
                    palette: p,
                    onTap: () {
                      for (final meta in scriptSliders) {
                        widget.mcTarget
                            ? m.setLiveprogMcSliderVal(
                                meta.index,
                                meta.defaultVal,
                                meta: meta,
                              )
                            : m.setLiveprogSliderVal(
                                meta.index,
                                meta.defaultVal,
                                meta: meta,
                              );
                      }
                    },
                  ),
                ] else if (_selectedTab == 1) ...[
                  _buildResetButton(
                    tooltip: l.lpResetAll,
                    palette: p,
                    onTap: () {
                      m.setParam(ParamRegistry.inputGain, 0.0);
                      m.setParam(ParamRegistry.inputBalanceL, 1.0);
                      m.setParam(ParamRegistry.inputBalanceR, 1.0);
                      for (var c = 2; c < 8; c++) {
                        m.setParamById('input.balance.${c + 1}', 1.0);
                      }
                    },
                  ),
                ] else if (_selectedTab == 2) ...[
                  _buildResetButton(
                    tooltip: l.lpResetAll,
                    palette: p,
                    onTap: () {
                      m.setFloat('post.gain', 0.0);
                      for (var c = 0; c < 8; c++) {
                        m.setFloat('post.gain.c$c', 0.0);
                      }
                    },
                  ),
                ],
                SizedBox(width: compact ? 0 : AuraSpace.xs),
              ],
              IconButton(
                icon: Icon(
                  _expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: p.textDim,
                ),
                padding: EdgeInsets.zero,
                // RV22-APP-29：compact 是宽度档，触屏手机恰落此档——
                // 命中区不得被宽度档压回 32 绕过 touchTargetAtLeast(44)。
                constraints: BoxConstraints.tightFor(
                  width: compact && !context.usesTouchInput
                      ? 32
                      : context.touchTargetAtLeast(28),
                  height: compact && !context.usesTouchInput
                      ? 32
                      : context.touchTargetAtLeast(28),
                ),
                tooltip: _expanded ? l.lpSlidersCollapse : l.lpSlidersExpand,
                onPressed: () => setState(() => _expanded = !_expanded),
              ),
            ],
          ),

          if (_expanded) ...[
            SizedBox(height: compact ? 4 : AuraSpace.xs),
            Divider(color: p.hairline, height: 1),
            SizedBox(height: compact ? AuraSpace.xs : AuraSpace.sm),
            ListenableBuilder(
              listenable: m,
              builder: (context, _) {
                switch (_selectedTab) {
                  case 0:
                    return _buildScriptSlidersTab(
                      p: p,
                      l: l,
                      m: m,
                      scriptSliders: scriptSliders,
                    );
                  case 1:
                    return _buildInputChannelsTab(p: p, l: l, m: m);
                  case 2:
                  default:
                    return _buildOutputChannelsTab(p: p, l: l, m: m);
                }
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPillTab({
    required int index,
    required String label,
    int? count,
    required AuraPalette palette,
  }) {
    final isSelected = _selectedTab == index;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => _selectedTab = index),
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        child: AnimatedContainer(
          duration: AuraDur.fast,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: isSelected
                ? palette.accent.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AuraRadius.xs),
            border: isSelected
                ? Border.all(
                    color: palette.accent.withValues(alpha: 0.45),
                    width: 1,
                  )
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style:
                    monoOf(
                      palette,
                      size: 11,
                      color: isSelected ? palette.accent : palette.textDim,
                    ).copyWith(
                      fontWeight: FontWeight.normal,
                    ),
              ),
              if (count != null) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 0.5,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? palette.accent.withValues(alpha: 0.25)
                        : palette.hairline,
                    borderRadius: BorderRadius.circular(AuraRadius.xs),
                  ),
                  child: Text(
                    '$count',
                    style: monoOf(
                      palette,
                      size: 9.5,
                      color: isSelected ? palette.accent : palette.textDim,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResetButton({
    required String tooltip,
    required AuraPalette palette,
    required VoidCallback onTap,
  }) {
    return IconButton(
      icon: const Icon(Icons.refresh_rounded, size: 14),
      color: palette.textDim,
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      // RV22-APP-29：同折叠钮，compact+触屏保持 44 命中区。
      constraints: BoxConstraints.tightFor(
        width: context.isCompactWidth && !context.usesTouchInput
            ? 32
            : context.touchTargetAtLeast(28),
        height: context.isCompactWidth && !context.usesTouchInput
            ? 32
            : context.touchTargetAtLeast(28),
      ),
      // UX-LIB-17：全部复位先确认（与折叠钮相邻、误触丢全部滑块值）。
      onPressed: () async {
        final l = AppLocalizations.of(context)!;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(l.lpResetAll),
            content: Text(l.libResetAllConfirmBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l.dlgCancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l.lpResetAll),
              ),
            ],
          ),
        );
        if (ok == true) onTap();
      },
    );
  }

  // ---- Tab 0: 脚本参数 ----
  Widget _buildScriptSlidersTab({
    required AuraPalette p,
    required AppLocalizations l,
    required AppModel m,
    required List<EelSliderMeta> scriptSliders,
  }) {
    if (scriptSliders.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(
          vertical: AuraSpace.lg,
          horizontal: AuraSpace.sm,
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.tune_outlined, size: 28, color: p.textDim),
            const SizedBox(height: AuraSpace.xs),
            Text(l.lpNoScriptSliders, style: captionOf(p)),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final meta in scriptSliders)
          _LpSliderRow(
            model: m,
            meta: meta,
            val: widget.mcTarget
                ? m.getLiveprogMcSliderVal(meta.index, meta.defaultVal)
                : m.getLiveprogSliderVal(meta.index, meta.defaultVal),
            onChanged: (v) => widget.mcTarget
                ? m.setLiveprogMcSliderVal(meta.index, v, meta: meta)
                : m.setLiveprogSliderVal(meta.index, v, meta: meta),
            onDragChanged: widget.onSliderDragChanged,
          ),
      ],
    );
  }

  // ---- Tab 1: 输入通道 (8 声道) ----
  Widget _buildInputChannelsTab({
    required AuraPalette p,
    required AppLocalizations l,
    required AppModel m,
  }) {
    final inGain = m.inputGain;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              l.lpInputMasterGain,
              style: monoOf(
                p,
                size: 11,
                color: p.text,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            InfoBadge(message: l.lpInputTrimHint),
            const Spacer(),
            Text(
              inGain > 0
                  ? '+${inGain.toStringAsFixed(1)} dB'
                  : '${inGain.toStringAsFixed(1)} dB',
              style: monoOf(
                p,
                size: 11,
                color: inGain.abs() > 0.01 ? p.accent : p.textDim,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          ),
          child: Slider(
            value: inGain.clamp(-15.0, 15.0),
            min: -15.0,
            max: 15.0,
            onChanged: (v) => m.setParam(ParamRegistry.inputGain, v),
          ),
        ),
        const SizedBox(height: 4),
        Divider(color: p.hairline, height: 1),
        const SizedBox(height: AuraSpace.xs),
        for (var c = 0; c < 8; c++) ...[
          _buildInputChannelBalanceRow(
            p: p,
            m: m,
            channelIndex: c,
            channelCode: _channels8[c],
          ),
        ],
      ],
    );
  }

  Widget _buildInputChannelBalanceRow({
    required AuraPalette p,
    required AppModel m,
    required int channelIndex,
    required String channelCode,
  }) {
    double bal;
    if (channelIndex == 0) {
      bal = m.getParam(ParamRegistry.inputBalanceL);
    } else if (channelIndex == 1) {
      bal = m.getParam(ParamRegistry.inputBalanceR);
    } else {
      bal = m.mirrorFloat('input.balance.${channelIndex + 1}', 1.0);
    }
    bal = bal.clamp(0.0, 2.0);

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          SizedBox(
            width: 50,
            child: Tooltip(
              message: _channelName(
                AppLocalizations.of(context)!,
                channelCode,
              ),
              child: Text(
              channelCode,
              style:
                  monoOf(
                    p,
                    size: 11,
                    color: (bal - 1.0).abs() > 0.01 ? p.accent : p.textDim,
                  ).copyWith(
                    fontWeight: FontWeight.normal,
                  ),
              ),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 5.5,
                ),
              ),
              child: Slider(
                value: bal,
                min: 0.0,
                max: 2.0,
                onChanged: (v) {
                  if (channelIndex == 0) {
                    m.setParam(ParamRegistry.inputBalanceL, v);
                  } else if (channelIndex == 1) {
                    m.setParam(ParamRegistry.inputBalanceR, v);
                  } else {
                    m.setParamById('input.balance.${channelIndex + 1}', v);
                  }
                },
              ),
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(
              '${bal.toStringAsFixed(2)}x',
              textAlign: TextAlign.right,
              style: monoOf(
                p,
                size: 11,
                color: (bal - 1.0).abs() > 0.01 ? p.text : p.textDim,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---- Tab 2: 输出通道 (8 声道) ----
  Widget _buildOutputChannelsTab({
    required AuraPalette p,
    required AppLocalizations l,
    required AppModel m,
  }) {
    final postGain = m.postGain;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              l.lpOutputMasterGain,
              style: monoOf(
                p,
                size: 11,
                color: p.text,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            InfoBadge(message: l.lpOutputGainHint),
            const Spacer(),
            Text(
              postGain > 0
                  ? '+${postGain.toStringAsFixed(1)} dB'
                  : '${postGain.toStringAsFixed(1)} dB',
              style: monoOf(
                p,
                size: 11,
                color: postGain.abs() > 0.01 ? p.accent : p.textDim,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          ),
          child: Slider(
            value: postGain.clamp(-15.0, 15.0),
            min: -15.0,
            max: 15.0,
            onChanged: (v) => m.setFloat('post.gain', v),
          ),
        ),
        const SizedBox(height: 4),
        Divider(color: p.hairline, height: 1),
        const SizedBox(height: AuraSpace.xs),
        for (var c = 0; c < 8; c++) ...[
          _buildOutputChannelTrimRow(
            p: p,
            m: m,
            channelIndex: c,
            channelCode: _channels8[c],
          ),
        ],
      ],
    );
  }

  Widget _buildOutputChannelTrimRow({
    required AuraPalette p,
    required AppModel m,
    required int channelIndex,
    required String channelCode,
  }) {
    final trim = m
        .mirrorFloat('post.gain.c$channelIndex', 0.0)
        .clamp(-15.0, 15.0);

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          SizedBox(
            width: 50,
            child: Tooltip(
              message: _channelName(
                AppLocalizations.of(context)!,
                channelCode,
              ),
              child: Text(
              channelCode,
              style:
                  monoOf(
                    p,
                    size: 11,
                    color: trim.abs() > 0.01 ? p.accent : p.textDim,
                  ).copyWith(
                    fontWeight: FontWeight.normal,
                  ),
              ),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 5.5,
                ),
              ),
              child: Slider(
                value: trim,
                min: -15.0,
                max: 15.0,
                onChanged: (v) => m.setFloat('post.gain.c$channelIndex', v),
              ),
            ),
          ),
          SizedBox(
            width: 58,
            child: Text(
              trim > 0
                  ? '+${trim.toStringAsFixed(1)} dB'
                  : '${trim.toStringAsFixed(1)} dB',
              textAlign: TextAlign.right,
              style: monoOf(
                p,
                size: 11,
                color: trim.abs() > 0.01 ? p.text : p.textDim,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// UX-LIB-30：点按读数输入数值（触屏精调兜底）。
Future<double?> _promptSliderValue(
  BuildContext context, {
  required double current,
  required double minVal,
  required double maxVal,
  required String display,
}) async {
  final l = AppLocalizations.of(context)!;
  final ctrl = TextEditingController(text: display);
  final result = await showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l.libSliderValueInput),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            autocorrect: false,
            enableSuggestions: false,
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            onSubmitted: (v) =>
                Navigator.of(ctx).pop(double.tryParse(v.trim())),
          ),
          const SizedBox(height: 6),
          Text(l.libSliderValueRange(minVal.toString(), maxVal.toString())),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(l.dlgCancel),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(ctx).pop(double.tryParse(ctrl.text.trim())),
          child: Text(l.libSliderValueInput),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (result == null || !result.isFinite) return null;
  return result.clamp(minVal, maxVal);
}

class _LpSliderRow extends StatelessWidget {
  final AppModel model;
  final EelSliderMeta meta;
  final double val;
  final ValueChanged<double> onChanged;
  final ValueChanged<bool>? onDragChanged;

  const _LpSliderRow({
    required this.model,
    required this.meta,
    required this.val,
    required this.onChanged,
    this.onDragChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    var minVal = meta.minVal.isFinite ? meta.minVal : 0.0;
    var maxVal = meta.maxVal.isFinite ? meta.maxVal : minVal + 1.0;
    if (minVal > maxVal) {
      final tmp = minVal;
      minVal = maxVal;
      maxVal = tmp;
    } else if (minVal == maxVal) {
      maxVal = minVal + 1.0;
    }
    final displayName = meta.displayName.isNotEmpty
        ? meta.displayName
        : meta.rawName;
    final rawName = meta.rawName;
    final currentVal = val.isFinite ? val.clamp(minVal, maxVal) : minVal;

    final isEnum = meta.enumOptions.isNotEmpty;

    // 枚举选项下拉框交互
    if (isEnum) {
      final selectedInt = enumIndexForValue(
        currentVal,
        minVal: minVal,
        step: meta.step,
        count: meta.enumOptions.length,
      );
      // UX-LIB-36：窄屏枚举行改上下布局（与数值行同口径），
      // 下拉不再被固定标签挤到约 80dp。
      final compactEnum = context.isCompactWidth;
      final enumLabel = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: p.accent,
                    ),
                  ),
                  Text(rawName, style: monoOf(p, size: 9.5, color: p.textDim)),
                ],
      );
      final enumDropdown = Container(
        height: context.touchTargetAtLeast(32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: p.panel,
                  borderRadius: BorderRadius.circular(AuraRadius.xs),
                  border: Border.all(color: p.hairline),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int>(
                    value: selectedInt,
                    isExpanded: true,
                    dropdownColor: p.panelRaised,
                    icon: Icon(
                      Icons.arrow_drop_down_rounded,
                      size: 18,
                      color: p.accent,
                    ),
                    style: monoOf(p, size: 11.5, color: p.text),
                    items: [
                      for (int i = 0; i < meta.enumOptions.length; i++)
                        DropdownMenuItem<int>(
                          value: i,
                          child: Text(
                            meta.enumOptions[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (newIdx) {
                      if (newIdx != null) {
                onChanged(
                  enumValueForIndex(newIdx, minVal: minVal, step: meta.step),
                );
                      }
                    },
                  ),
                ),
      );
      final enumIndex = SizedBox(
              width: 50,
              child: Text(
                '#$selectedInt',
                textAlign: TextAlign.right,
                style: monoOf(
                  p,
                  size: 11,
                  color: p.accent,
                ).copyWith(fontWeight: FontWeight.bold),
              ),
      );
      return Padding(
        padding: const EdgeInsets.only(bottom: AuraSpace.xs + 2),
        child: compactEnum
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: enumLabel),
                      enumIndex,
                    ],
            ),
                  const SizedBox(height: 4),
                  enumDropdown,
                ],
              )
            : Row(
                children: [
                  SizedBox(width: 150, child: enumLabel),
                  const SizedBox(width: AuraSpace.sm),
                  Expanded(child: enumDropdown),
                  const SizedBox(width: AuraSpace.sm),
                  enumIndex,
          ],
        ),
      );
    }

    // 普通数值滑块交互（支持 step 步长吸附与合理 divisions）
    final step = meta.step.isFinite && meta.step > 0 ? meta.step : 0.01;
    final totalSteps = ((maxVal - minVal) / step).round();
    final int? divisions = (totalSteps >= 2 && totalSteps <= 200)
        ? totalSteps
        : null;
    final tickPositions = auraTickPositions(
      min: minVal,
      max: maxVal,
      divisions: divisions,
      step: step,
    );

    String valueDisplay;
    if (step >= 1.0 && (minVal % 1.0 == 0) && (maxVal % 1.0 == 0)) {
      valueDisplay = currentVal.round().toString();
    } else if (step >= 0.1) {
      valueDisplay = currentVal.toStringAsFixed(1);
    } else {
      valueDisplay = currentVal.toStringAsFixed(2);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: AuraSpace.xs + 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = context.isCompactWidth;
          final label = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: p.accent,
                ),
              ),
              Text(rawName, style: monoOf(p, size: 9.5, color: p.textDim)),
            ],
          );
          final slider = SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
              trackShape: AuraTickSliderTrackShape(
                tickPositions: tickPositions,
              ),
              tickMarkShape: SliderTickMarkShape.noTickMark,
            ),
            child: Slider(
              value: currentVal,
              min: minVal,
              max: maxVal,
              divisions: divisions,
              onChangeStart: (_) => onDragChanged?.call(true),
              onChangeEnd: (_) => onDragChanged?.call(false),
              onChanged: (raw) {
                onChanged(
                  snapSliderValue(
                    raw,
                    minVal: minVal,
                    maxVal: maxVal,
                    step: meta.step,
                  ),
                );
              },
            ),
          );
          final value = SizedBox(
            width: 70,
            child: InkWell(
              // UX-LIB-30：点按输入数值；双击复位到声明默认值。
              onTap: () async {
                final v = await _promptSliderValue(
                  context,
                  current: currentVal,
                  minVal: minVal,
                  maxVal: maxVal,
                  display: valueDisplay,
                );
                if (v != null) {
                  onChanged(
                    snapSliderValue(
                      v,
                      minVal: minVal,
                      maxVal: maxVal,
                      step: meta.step,
                    ),
                  );
                }
              },
              onDoubleTap: () =>
                  onChanged(meta.defaultVal.clamp(minVal, maxVal)),
              child: Container(
                constraints: BoxConstraints(
                  minHeight: context.touchTargetAtLeast(20),
                ),
                alignment: Alignment.centerRight,
                child: Text(
                  valueDisplay,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoOf(p, size: 11, color: p.text),
                ),
              ),
            ),
          );
          if (compact) {
            return Column(
              children: [
                Row(
                  children: [
                    Expanded(child: label),
                    value,
                  ],
                ),
                SizedBox(height: constraints.maxWidth < 360 ? 0 : 2),
                slider,
              ],
            );
          }
          return Row(
            children: [
              SizedBox(width: 150, child: label),
              const SizedBox(width: AuraSpace.sm),
              Expanded(child: slider),
              const SizedBox(width: AuraSpace.sm),
              value,
            ],
          );
        },
      ),
    );
  }
}
