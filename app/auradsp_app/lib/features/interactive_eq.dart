/*
 * interactive_eq.dart — 多段交互式图形均衡器 (Interactive Multi-Band EQ)
 *
 * 规范落地 (§3)：
 * 1. 7/10/15/31 段规格切换与风格预设
 * 2. 交互式多段频响曲线：Catmull-Rom 插值、节点拖曳、双击归零/拉平、悬停浮标
 * 3. 背后叠加实时输出 32 带 FFT 频谱柱状光晕
 * 4. 外置 Q-Factor 环形发光旋钮
 * 5. 高级折叠面板：FIR/IIR 架构与 Makima/PCHIP 插值器
 *
 * 2026-12-06 窄屏重设计：控制项收成下拉、频谱为纯展示（无控制点/
 * 无 Q 旋钮），点击频谱在弹窗内编辑（实时预览，完成保留，取消/
 * 点外部回滚）；宽屏保持原交互。
 */

import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PanGestureRecognizer, PointerScrollEvent;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../core/design.dart';
import '../core/nav.dart';
import '../core/state.dart';
import '../core/theme.dart';
import '../core/ui_helpers.dart';
import '../engine/auradsp_ffi.dart';
import 'chrome.dart';
import 'widgets.dart';


/// APP2-15: 半径内取距离最近的节点（31 段时节点可重叠）。
int? nearestEqNodeIndex(List<Offset> nodes, Offset pos,
    {double radius = 24.0}) {
  int? best;
  var bestDist = radius;
  for (var i = 0; i < nodes.length; i++) {
    final d = (pos - nodes[i]).distance;
    if (d <= bestDist) {
      bestDist = d;
      best = i;
    }
  }
  return best;
}

/// UX-FX-22：pan 只在按下命中节点时认领手势，空白处纵拖让给页面滚动。
class _NodePanRecognizer extends PanGestureRecognizer {
  _NodePanRecognizer({required this.hitNode});
  final bool Function(Offset localPosition) hitNode;
  @override
  void addPointer(event) {
    if (!hitNode(event.localPosition)) {
      // 不认领：手势留给外层滚动容器。
      return;
    }
    super.addPointer(event);
  }
}

class InteractiveSpectrumEQPanel extends StatefulWidget {
  final AppModel model;
  const InteractiveSpectrumEQPanel({super.key, required this.model});

  @override
  State<InteractiveSpectrumEQPanel> createState() =>
      _InteractiveSpectrumEQPanelState();
}

class _InteractiveSpectrumEQPanelState
    extends State<InteractiveSpectrumEQPanel> {
  /// 用户点击选中的频点（持久选中，区别于短暂的悬停）。
  /// 宽屏下选中浮框与 Q 旋钮都跟随它；点空白处清除。
  int? _selectedIndex;

  /// UX-FX-32：「平直」拉平前的快照，非空时显示撤销入口。
  List<double>? _undoGains;
  String? _undoPreset;

  void _flattenWithUndo() {
    final m = widget.model;
    // 本来已经平直：不做任何操作，也不显示撤销。
    if (m.eqGains.every((g) => g.abs() < 1e-6)) {
      if (_undoGains != null) {
        setState(() {
          _undoGains = null;
          _undoPreset = null;
        });
      }
      return;
    }
    setState(() {
      _undoGains = List<double>.of(m.eqGains);
      _undoPreset = m.eqPresetName;
    });
    m.flattenEq();
  }

  void _undoFlatten() {
    final gains = _undoGains;
    if (gains == null) return;
    widget.model.restoreEqBands(
        gains, List<double>.of(widget.model.eqQs), _undoPreset ?? 'custom');
    setState(() {
      _undoGains = null;
      _undoPreset = null;
    });
  }

  Widget? _undoChip(BuildContext context) {
    if (_undoGains == null) return null;
    return AuraChip(
      // 2026-12-16：补 ValueKey —— 录制链路要求每个可点控件有稳定
      // key（ui_trace_contract 检查「特效页基础控件都带 ValueKey」）。
      // 注意：写不带泛型的 ValueKey(...)，契约脚本按 `ValueKey(` 匹配。
      key: const ValueKey('eq.undoFlatten'),
      l10nOf(context).fxUndo,
      icon: Icons.undo_rounded,
      onTap: _undoFlatten,
    );
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    return context.isMobile
        ? _buildCompact(context, model)
        : _buildWide(context, model);
  }

  int? _validSelection() {
    final idx = _selectedIndex;
    final m = widget.model;
    if (idx == null ||
        idx < 0 ||
        idx >= m.eqFrequencies.length ||
        idx >= m.eqGains.length ||
        idx >= m.eqQs.length) {
      return null;
    }
    return idx;
  }

  /* ---- 宽屏：原有布局，画布抽成 _EqCanvas 供弹窗复用 ---- */
  Widget _buildWide(BuildContext context, AppModel model) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final sel = _validSelection();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ---- 顶层控制栏：频段规格切换 + 预设风格 + 动作按键 ----
        Wrap(
          spacing: AuraSpace.sm,
          runSpacing: AuraSpace.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // 频段规格前导标签与帮助气泡
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l.eqModeLabel, style: labelOf(p, color: p.text)),
                const SizedBox(width: 4),
                InfoBadge(message: l.eqModeTooltip),
              ],
            ),
            const SizedBox(width: AuraSpace.xs),
            // 频段规格切换
            for (final b in const [7, 10, 15, 31])
              AuraChoiceChip(
                // 录制 id 用段数本身作后缀（7/10/15/31 是固定规格）。
                key: ValueKey('eq.bandsCount#$b'),
                traceSection: 'eq',
                label: l.eqBands(b),
                selected: model.eqBandsCount == b,
                onTap: () => model.setEqBandsCount(b),
              ),
            const SizedBox(width: AuraSpace.xs),
            Container(width: 1, height: 18, color: p.hairline),
            const SizedBox(width: AuraSpace.xs),
            // 预设风格选择
            _PresetDropdown(model: model),
            // 动作按钮：平直复位与旁路对比
            // 宽 / 窄两套布局互斥，同一动作共用一个录制 id。
            AuraChip(
              l.eqFlat,
              key: const ValueKey('eq.flat'),
              traceSection: 'eq',
              icon: Icons.horizontal_rule_rounded,
              onTap: _flattenWithUndo,
            ),
            if (_undoChip(context) != null) _undoChip(context)!,
            AuraChip(
              l.eqBypass,
              key: const ValueKey('eq.bypass'),
              traceSection: 'eq',
              icon: model.eqBypass
                  ? Icons.compare_rounded
                  : Icons.compare_outlined,
              selected: model.eqBypass,
              onTap: model.toggleEqBypass,
            ),
          ],
        ),
        const SizedBox(height: AuraSpace.md),

        // ---- 核心主体区：频谱响应画布 + 外置发光 Q 旋钮 ----
        Container(
          height: 220,
          decoration: BoxDecoration(
            color: p.panelRaised.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(AuraRadius.md),
            border: Border.all(color: p.hairline),
          ),
          child: Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(AuraRadius.md),
                  ),
                  child: _EqCanvas(
                    model: model,
                    selectedIndex: sel,
                    onSelected: (i) => setState(() => _selectedIndex = i),
                  ),
                ),
              ),
              // 分隔线
              Container(width: 1, height: double.infinity, color: p.hairline),
              // Q 旋钮：调节当前选中频点的 Q（无选中时置灰禁用）。
              // 每个频点自有 Q 值，不再是全局旋钮——见 AppModel.eqQs。
              SizedBox(
                width: 96,
                child: ListenableBuilder(
                  listenable: model,
                  builder: (context, _) {
                    final qSel = _validSelection();
                    return Opacity(
                      opacity: qSel != null ? 1.0 : 0.4,
                      child: IgnorePointer(
                        ignoring: qSel == null,
                        child: _RotaryQKnob(
                          q: qSel != null
                              ? model.eqQs[qSel]
                              : ParamDefaults.eqQ,
                          caption: qSel != null
                              ? _freqLabel(model.eqFrequencies[qSel])
                              : '—',
                          onChanged: (v) {
                            if (qSel != null) model.setEqBandQ(qSel, v);
                          },
                          onReset: () {
                            if (qSel != null) {
                              model.setEqBandQ(qSel, ParamDefaults.eqQ);
                            }
                          },
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        if (sel != null) ...[
          const SizedBox(height: AuraSpace.xs),
          Row(
            children: [
              Text(_freqLabel(model.eqFrequencies[sel]),
                  style: monoOf(p, size: 11, color: p.text)),
              Expanded(
                child: Slider(
                  value: model.eqGains[sel].clamp(-18.0, 18.0),
                  min: -18,
                  max: 18,
                  divisions: 72,
                  onChanged: (v) => model.setEqBandGain(sel, v),
                ),
              ),
              Text(
                  '${model.eqGains[sel] >= 0 ? '+' : ''}'
                  '${model.eqGains[sel].toStringAsFixed(1)} dB',
                  style: monoOf(p, size: 11, color: p.textDim)),
            ],
          ),
        ],
        if (model.eqBypass) ...[
          const SizedBox(height: AuraSpace.sm),
          Text(
            l.eqBypassOn,
            style: monoOf(p, size: 11, color: p.warning),
          ),
        ],
      ],
    );
  }

  /* ---- 窄屏：两行下拉 + 纯展示频谱，点击进弹窗编辑 ---- */
  Widget _buildCompact(BuildContext context, AppModel model) {
    final p = paletteOf(context);
    final l = l10nOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(l.eqModeLabel, style: labelOf(p, color: p.text)),
            const SizedBox(width: 4),
            InfoBadge(message: l.eqModeTooltip),
            const Spacer(),
            SizedBox(
              width: 96,
              child: AuraDropdown<int>(
                key: const ValueKey('eq.bandsCount'),
                traceSection: 'eq',
                value: model.eqBandsCount,
                height: 30,
                items: [
                  for (final b in const [7, 10, 15, 31])
                    DropdownMenuItem<int>(
                      value: b,
                      child: Text(
                        l.eqBands(b),
                        style: monoOf(p, size: 11, color: p.text),
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) model.setEqBandsCount(v);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: AuraSpace.sm),
        Row(
          children: [
            Text(l.eqPresetLabel, style: labelOf(p, color: p.text)),
            const Spacer(),
            _PresetDropdown(model: model),
          ],
        ),
        const SizedBox(height: AuraSpace.sm),
        Container(
          height: 200,
          decoration: BoxDecoration(
            color: p.panelRaised.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(AuraRadius.md),
            border: Border.all(color: p.hairline),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AuraRadius.md),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 纯展示：无控制点、无 Q 旋钮、无手势的频谱与曲线。
                _EqCanvas(
                  model: model,
                  showNodes: false,
                  selectedIndex: null,
                ),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const Key('eq-spectrum-display'),
                    onTap: () => _openEditorDialog(context),
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            l.eqTapEditHint,
            style: monoOf(p, size: 11.5, color: p.textDim),
          ),
        ),
        if (model.eqBypass) ...[
          const SizedBox(height: AuraSpace.xs),
          Text(
            l.eqBypassOn,
            style: monoOf(p, size: 11, color: p.warning),
          ),
        ],
      ],
    );
  }

  /// 窄屏编辑弹窗：打开即实时预览；完成保留，取消 / 点外部 / 返回键
  /// 全部回滚到打开前的增益、Q 与预设标签。
  Future<void> _openEditorDialog(BuildContext context) async {
    final model = widget.model;
    final gains0 = List<double>.of(model.eqGains);
    final qs0 = List<double>.of(model.eqQs);
    final preset0 = model.eqPresetName;
    final bypass0 = model.eqBypass;
    final done = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _EqEditDialog(model: model),
    );
    if (done != true) {
      model.restoreEqBands(gains0, qs0, preset0);
      if (model.eqBypass != bypass0) model.toggleEqBypass();
    }
  }
}

/* ---- 预设风格下拉菜单 ---- */

class _PresetDropdown extends StatelessWidget {
  final AppModel model;
  const _PresetDropdown({required this.model});

  /// 预设 id → 展示名（展示名走 l10n，不能是 const）。
  static List<(String, String)> _presetsOf(BuildContext context) {
    final l = l10nOf(context);
    return [
      ('flat', l.eqPresetFlat),
      ('pop', l.eqPresetPop),
      ('rock', l.eqPresetRock),
      ('jazz', l.eqPresetJazz),
      ('classical', l.eqPresetClassical),
      ('vocal', l.eqPresetVocal),
      ('smile', l.eqPresetSmile),
      ('bass_boost', l.eqPresetBass),
      ('treble_boost', l.eqPresetTreble),
      ('electronic', l.eqPresetElectronic),
      ('hiphop', l.eqPresetHiphop),
      ('acoustic', l.eqPresetAcoustic),
      ('metal', l.eqPresetMetal),
      ('podcast', l.eqPresetPodcast),
    ];
  }

  /// [用户裁定 2026-11-30] 组合匹配：当前增益必须逐点等于某内置预设
  /// 才显示该预设名，否则显示「自定义」。不信任可能陈旧的 eqPresetName
  /// ——全局预设应用或绕过 setter 的写入都会留下旧名字（用户实测
  /// "改了曲线仍显示摇滚"）。容差 0.05 dB 吸收浮点/序列化误差。
  static const List<String> _styleIds = [
    'flat', 'pop', 'rock', 'jazz', 'classical', 'vocal', 'smile',
    'bass_boost', 'treble_boost', 'electronic', 'hiphop', 'acoustic',
    'metal', 'podcast',
  ];

  String _matchedStyle(AppModel model) {
    final gains = model.eqGains;
    if (gains.isEmpty) return 'custom';
    for (final style in _styleIds) {
      final recipe = eqPresetCurveFor(style, model.eqFrequencies);
      if (recipe.length != gains.length) continue;
      var same = true;
      for (var i = 0; i < gains.length; i++) {
        if ((recipe[i] - gains[i]).abs() > 0.05) {
          same = false;
          break;
        }
      }
      if (same) return style;
    }
    return 'custom';
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final presets = _presetsOf(context);
    final curId = _matchedStyle(model);
    final cur = presets.firstWhere(
      (e) => e.$1 == curId,
      orElse: () => ('custom', l10nOf(context).eqPresetCustom),
    );

    // PopupMenuButton 菜单本身按可用高度纵向滚动，移动端不显示滚动条。
    return PopupMenuButton<String>(
      tooltip: l10nOf(context).eqPresetPick,
      color: p.panelRaised,
      elevation: 6,
      constraints: const BoxConstraints(maxHeight: 420),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        side: BorderSide(color: p.hairline),
      ),
      onSelected: model.applyEqPreset,
      itemBuilder: (context) => [
        for (final item in presets)
          PopupMenuItem<String>(
            value: item.$1,
            child: Row(
              children: [
                if (item.$1 == curId)
                  Icon(Icons.check_rounded, size: 14, color: p.accent)
                else
                  const SizedBox(width: 14),
                const SizedBox(width: 6),
                Text(item.$2, style: monoOf(p, size: 12)),
              ],
            ),
          ),
      ],
      child: Container(
        // UX-FX-15：触屏触发器命中高 ≥44。
        padding: EdgeInsets.symmetric(
            horizontal: 10, vertical: context.usesTouchInput ? 13 : 4),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(AuraRadius.xs),
          border: Border.all(color: p.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.tune_rounded, size: 13, color: p.accent),
            const SizedBox(width: 6),
            Text(cur.$2, style: monoOf(p, size: 11, color: p.text)),
            const SizedBox(width: 4),
            Icon(Icons.arrow_drop_down_rounded, size: 16, color: p.textDim),
          ],
        ),
      ),
    );
  }
}

/* ---- 选中频点的半透明选区条 ---- */

/// 跟随选中频点的背景选区条：通栏上下顶格（像剪辑软件里的框选），
/// 不显示任何文字。宽度即该点 Q 对应的带宽（Q 越小越宽），
/// 位置与宽度由调用方通过 AnimatedPositioned 做动画，这里只负责“长相”。
class _SelectionStrip extends StatelessWidget {
  final AuraPalette palette;

  const _SelectionStrip({required this.palette});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(6),
        border: Border(
          left: BorderSide(
            color: palette.accent.withValues(alpha: 0.65),
            width: 1.5,
          ),
          right: BorderSide(
            color: palette.accent.withValues(alpha: 0.65),
            width: 1.5,
          ),
        ),
      ),
    );
  }
}

/* ---- 外置发光 Q 旋钮 (Rotary Q Knob) ---- */

class _RotaryQKnob extends StatefulWidget {
  final double q;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;

  /// 旋钮下方的小字说明（当前选中频点的频率；无选中时为 '—'）。
  final String caption;

  const _RotaryQKnob({
    required this.q,
    required this.onChanged,
    required this.onReset,
    this.caption = '',
  });

  @override
  State<_RotaryQKnob> createState() => _RotaryQKnobState();
}

class _RotaryQKnobState extends State<_RotaryQKnob> {
  Offset? _dragStart;
  double? _dragStartQ;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);

    // UX-FX-16：竖拖+横拖、滚轮、可见重置钮；对数映射缩短全程行程。
    return Listener(
      onPointerSignal: (signal) {
        if (signal is PointerScrollEvent) {
          final dir = signal.scrollDelta.dy > 0 ? -1 : 1;
          widget.onChanged(
              (widget.q * (dir > 0 ? 1.1 : 1 / 1.1)).clamp(0.3, 10.0));
        }
      },
      child: GestureDetector(
      onDoubleTap: widget.onReset,
      onPanStart: (details) {
        _dragStart = details.localPosition;
        _dragStartQ = widget.q;
      },
      onPanUpdate: (details) {
        if (_dragStart != null && _dragStartQ != null) {
          final d = (_dragStart!.dy - details.localPosition.dy) +
              (details.localPosition.dx - _dragStart!.dx);
          final newQ =
              (_dragStartQ! * math.exp(d / 110.0)).clamp(0.3, 10.0);
          widget.onChanged(newQ);
        }
      },
      onPanEnd: (_) {
        _dragStart = null;
        _dragStartQ = null;
      },
      onPanCancel: () {
        _dragStart = null;
        _dragStartQ = null;
      },
      child: Tooltip(
        message: l.eqQTip,
        child: Container(
          color: Colors.transparent,
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CustomPaint(
                size: const Size(60, 60),
                painter: _KnobPainter(q: widget.q, palette: p),
              ),
              const SizedBox(height: 6),
              Text(
                widget.q.toStringAsFixed(2),
                style: monoOf(p, size: 12, color: p.accent),
              ),
              const SizedBox(height: 2),
              Text(
                widget.caption.isNotEmpty ? widget.caption : l.eqQFactor,
                style: captionOf(p).copyWith(fontSize: 10),
              ),
              // UX-FX-16：可见重置入口（双击复位触屏不可发现）。
              Semantics(
                button: true,
                label: l.sliderResetTip,
                child: InkWell(
                  onTap: widget.onReset,
                  borderRadius: BorderRadius.circular(AuraRadius.xs),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: context.usesTouchInput ? 13 : 4),
                    child: Icon(Icons.refresh_rounded,
                        size: 14, color: p.textDim),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _KnobPainter extends CustomPainter {
  final double q;
  final AuraPalette palette;
  const _KnobPainter({required this.q, required this.palette});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 4;

    // 轨道角度：-135° 到 +135° (总计 270°)
    const startAngle = 135.0 * math.pi / 180.0;
    const sweepTotal = 270.0 * math.pi / 180.0;

    // 绘制灰色底环轨道
    final trackPaint = Paint()
      ..color = palette.hairline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepTotal,
      false,
      trackPaint,
    );

    // 计算当前比例 (0.3 ~ 10.0 对数映射)
    final logMin = math.log(0.3);
    final logMax = math.log(10.0);
    final ratio = ((math.log(q) - logMin) / (logMax - logMin)).clamp(0.0, 1.0);
    final sweep = sweepTotal * ratio;

    // 绘制高亮发光弧
    final activePaint = Paint()
      ..color = palette.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweep,
      false,
      activePaint,
    );

    // 绘制中心旋钮圆盘
    final discPaint = Paint()
      ..color = palette.panel
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, radius - 6, discPaint);

    final discBorder = Paint()
      ..color = palette.hairline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawCircle(center, radius - 6, discBorder);

    // 绘制指针指示点
    final currentAngle = startAngle + sweep;
    final dotX = center.dx + (radius - 11) * math.cos(currentAngle);
    final dotY = center.dy + (radius - 11) * math.sin(currentAngle);
    final dotPaint = Paint()..color = palette.accent;
    canvas.drawCircle(Offset(dotX, dotY), 2.5, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _KnobPainter oldDelegate) =>
      oldDelegate.q != q || oldDelegate.palette != palette;
}

/* ---- 可交互频谱画布（宽屏与窄屏弹窗共用） ---- */

/// 频谱 + 曲线 + 节点。选中、拖拽、双击归零/拉平都在这里；
/// [showNodes] 为 false 时退化为纯展示（窄屏卡片预览）。
class _EqCanvas extends StatefulWidget {
  final AppModel model;
  final bool showNodes;
  final int? selectedIndex;
  final ValueChanged<int?>? onSelected;

  /// 增益被本画布修改后回调（弹窗用它刷新底部的增益/Q 读数）。
  final VoidCallback? onEdited;

  /// 是否允许直接拖拽节点/双击改增益。窄屏弹窗禁用（只允许选择，
  /// 增益改由下方滑块与左右箭头调节）。
  final bool allowDrag;

  const _EqCanvas({
    required this.model,
    this.showNodes = true,
    this.selectedIndex,
    this.onSelected,
    this.onEdited,
    this.allowDrag = true,
  });

  @override
  State<_EqCanvas> createState() => _EqCanvasState();
}

class _EqCanvasState extends State<_EqCanvas> {
  int? _hoveredIndex;
  int? _draggedIndex;
  Offset? _hoverPos;

  /// UX-FX-32：双击归零/拉平前的快照，非空时画布右上显示撤销。
  List<double>? _undoGains;
  String? _undoPreset;

  void _snapshotForUndo() {
    _undoGains = List<double>.of(widget.model.eqGains);
    _undoPreset = widget.model.eqPresetName;
  }

  /// 上一次选区条的几何（无选中时保持不动，供下次选中时平滑飞入）。
  double _boxLeft = 0.0;
  double _boxW = 96.0;

  int? _valid(int? idx) {
    final m = widget.model;
    if (idx == null ||
        idx < 0 ||
        idx >= m.eqFrequencies.length ||
        idx >= m.eqGains.length ||
        idx >= m.eqQs.length) {
      return null;
    }
    return idx;
  }

  int? get _effectiveSelection => _valid(_draggedIndex ?? widget.selectedIndex);

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final model = widget.model;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;

        final canvasStack = Stack(
          fit: StackFit.expand,
          children: [
            // R2（2026-10-23）：effects 页离屏时不订阅
            // 30fps EQ 输入谱（IndexedStack 保活 = 本页
            // 仍在树上）。回页即恢复。
            ValueListenableBuilder<AppPage>(
              valueListenable: model.visiblePage,
              builder: (context, page, _) {
                // 纯展示与弹窗编辑都只在效果页可见。
                if (page != AppPage.effects) {
                  return const SizedBox.expand();
                }
                return ListenableBuilder(
                  listenable: Listenable.merge([
                    model.eqInSpectrum,
                    model,
                  ]),
                  builder: (context, _) {
                    return CustomPaint(
                      size: Size(w, h),
                      painter: _SpectrumEQPainter(
                        textScale: MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6),
                        palette: p,
                        // 背景柱画的是**均衡器输出**频谱，不是整链输出：
                        // EQ 之后的 vendor 混响/MC FDN/卷积/插件全都混在
                        // model.spectrum 里，拿它当背景，用户看到的根本不是
                        // 均衡器输出的东西。EQ 在 vendor 单体链内部拿不到
                        // 输出 tap，于是按 |Y| = |X|·|H_eq| 用 EQ 输入谱
                        // （eqInSpectrum）+ 实测响应合成，见
                        // AppModel.eqOutputSpectrum。
                        spectrumBands: model.eqOutputSpectrum(),
                        frequencies: model.eqFrequencies,
                        gains: model.eqGains,
                        qs: model.eqQs,
                        hoveredIndex: widget.showNodes
                            ? (_draggedIndex ?? _hoveredIndex)
                            : null,
                        selectedIndex:
                            widget.showNodes ? _effectiveSelection : null,
                        hoverPos: widget.showNodes ? _hoverPos : null,
                        isBypassed: !model.isEqActive,
                        measuredResponse: model.eqResponseDb,
                        measuredForCurve: model.eqResponseCurve,
                        expectedResponseCurve:
                            model.currentEqCurveSignature,
                        responseFMax: model.eqResponseFMax,
                        showNodes: widget.showNodes,
                      ),
                    );
                  },
                );
              },
            ),
            // 选中频点的半透明选区条：上下顶格（定格为背景），
            // 位置/宽度随选中自动动画，宽度即该点 Q 对应的带宽
            //（Q 越小越宽），不拦截手势。
            if (widget.showNodes)
              ListenableBuilder(
                listenable: model,
                builder: (context, _) {
                  final sel = _effectiveSelection;
                  if (sel != null) {
                    final f = model.eqFrequencies[sel];
                    final q = model.eqQs[sel];
                    final nx = _freqToX(f, w);
                    final oct = _qBandwidthOctaves(q);
                    final stripW =
                        (oct * (w / _logOctaves)).clamp(20.0, w * 0.8);
                    _boxLeft = (nx - stripW / 2)
                        .clamp(0.0, math.max(0.0, w - stripW));
                    _boxW = stripW;
                  }
                  return AnimatedPositioned(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    left: _boxLeft,
                    top: 0,
                    width: _boxW,
                    height: h,
                    child: AnimatedOpacity(
                      opacity: sel != null ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 160),
                      child: IgnorePointer(
                        child: _SelectionStrip(palette: p),
                      ),
                    ),
                  );
                },
              ),
          ],
        );

        if (!widget.showNodes) return canvasStack;

        // UX-FX-24：键盘方向键微调、滚轮调增益（Ctrl+滚轮调 Q）、语义标签。
        final selIdx = _effectiveSelection;
        return Focus(
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            final idx = _effectiveSelection ?? 0;
            if (idx >= model.eqGains.length) return KeyEventResult.ignored;
            final key = event.logicalKey;
            if (key == LogicalKeyboardKey.arrowUp ||
                key == LogicalKeyboardKey.arrowDown) {
              final d = key == LogicalKeyboardKey.arrowUp ? 0.5 : -0.5;
              model.setEqBandGain(idx, model.eqGains[idx] + d);
              widget.onSelected?.call(idx);
              widget.onEdited?.call();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowLeft ||
                key == LogicalKeyboardKey.arrowRight) {
              final n = model.eqGains.length;
              final next = (idx +
                      (key == LogicalKeyboardKey.arrowRight ? 1 : -1))
                  .clamp(0, n - 1);
              widget.onSelected?.call(next);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Listener(
            onPointerSignal: (signal) {
              if (signal is! PointerScrollEvent) return;
              final idx = _effectiveSelection;
              if (idx == null || idx >= model.eqGains.length) return;
              final dir = signal.scrollDelta.dy > 0 ? -1 : 1;
              if (HardwareKeyboard.instance.isControlPressed) {
                model.setEqBandQ(
                    idx,
                    (model.eqQs[idx] * (dir > 0 ? 1.1 : 1 / 1.1))
                        .clamp(0.3, 10.0));
              } else {
                model.setEqBandGain(idx, model.eqGains[idx] + dir * 0.5);
              }
              widget.onEdited?.call();
            },
            child: Semantics(
              label: selIdx != null && selIdx < model.eqFrequencies.length
                  ? '${_freqLabel(model.eqFrequencies[selIdx])} '
                      '${model.eqGains[selIdx].toStringAsFixed(1)} dB'
                  : l10nOf(context).eqMultiBand,
              child: MouseRegion(
          onHover: (e) {
            final idx = _hitTestNode(e.localPosition, w, h);
            setState(() {
              _hoveredIndex = idx;
              _hoverPos = e.localPosition;
            });
          },
          onExit: (_) {
            setState(() {
              _hoveredIndex = null;
              _hoverPos = null;
            });
          },
          child: RawGestureDetector(
            gestures: widget.allowDrag
                ? {
                    _NodePanRecognizer:
                        GestureRecognizerFactoryWithHandlers<_NodePanRecognizer>(
                      () => _NodePanRecognizer(
                          hitNode: (pos) => _hitTestNode(pos, w, h) != null),
                      (r) {
                        r.onStart = (details) {
                          final idx = _hitTestNode(details.localPosition, w, h);
                          if (idx != null) {
                            setState(() {
                              _draggedIndex = idx;
                              _hoverPos = details.localPosition;
                            });
                            widget.onSelected?.call(idx);
                          }
                        };
                        // UX-FX-23：只改按下命中的节点，不跟随悬停节点。
                        r.onUpdate = (details) {
                          final idx = _draggedIndex;
                          if (idx != null && idx < model.eqGains.length) {
                            model.setEqBandGain(
                                idx, _yToGain(details.localPosition.dy, h));
                            widget.onEdited?.call();
                            setState(() => _hoverPos = details.localPosition);
                          }
                        };
                        r.onEnd = (_) => setState(() => _draggedIndex = null);
                        r.onCancel = () => setState(() => _draggedIndex = null);
                      },
                    ),
                  }
                : const {},
            child: GestureDetector(
            onTapDown: (details) {
              // 单击选中频点（持久选中，浮框与 Q 旋钮跟随）；
              // 点空白处清除选中。
              final idx = _hitTestNode(details.localPosition, w, h);
              widget.onSelected?.call(idx);
            },
            onDoubleTapDown: widget.allowDrag
                ? (details) {
                    final idx = _hitTestNode(details.localPosition, w, h);
                    if (idx != null) {
                      // 双击单个节点：归零并选中（本来就是 0 则无操作）
                      if (model.eqGains[idx].abs() < 1e-6) return;
                      setState(_snapshotForUndo);
                      model.setEqBandGain(idx, 0.0);
                      widget.onSelected?.call(idx);
                      widget.onEdited?.call();
                    } else {
                      // 双击画布空白：拉平整条曲线并清除选中（本来就平直无操作）
                      if (model.eqGains.every((g) => g.abs() < 1e-6)) return;
                      setState(_snapshotForUndo);
                      model.flattenEq();
                      widget.onSelected?.call(null);
                      widget.onEdited?.call();
                    }
                  }
                : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                canvasStack,
                if (_undoGains != null)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Material(
                      color: p.panelRaised,
                      borderRadius: BorderRadius.circular(AuraRadius.xs),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AuraRadius.xs),
                        onTap: () {
                          final gains = _undoGains!;
                          widget.model.restoreEqBands(
                            gains,
                            List<double>.of(widget.model.eqQs),
                            _undoPreset ?? 'custom',
                          );
                          setState(() {
                            _undoGains = null;
                            _undoPreset = null;
                          });
                          widget.onEdited?.call();
                        },
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: context.usesTouchInput ? 13 : 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.undo_rounded,
                                  size: 14, color: p.accent),
                              const SizedBox(width: 4),
                              Text(l10nOf(context).fxUndo,
                                  style: monoOf(p, size: 11, color: p.text)),
                            ],
                          ),
                        ),
                      ),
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
      },
    );
  }

  int? _hitTestNode(Offset pos, double width, double height) {
    final freqs = widget.model.eqFrequencies;
    final gains = widget.model.eqGains;
    final n = freqs.length < gains.length ? freqs.length : gains.length;
    return nearestEqNodeIndex(
      [
        for (var i = 0; i < n; i++)
          Offset(_freqToX(freqs[i], width), _gainToY(gains[i], height)),
      ],
      pos,
    );
  }
}

/* ---- 窄屏编辑弹窗：完整可调频谱 + 底部单条 Q 滑块 ---- */

class _EqEditDialog extends StatefulWidget {
  final AppModel model;
  const _EqEditDialog({required this.model});

  @override
  State<_EqEditDialog> createState() => _EqEditDialogState();
}

class _EqEditDialogState extends State<_EqEditDialog> {
  int? _selected;

  @override
  void initState() {
    super.initState();
    final n = widget.model.eqFrequencies.length;
    _selected = n == 0 ? null : n ~/ 2;
  }

  static double _qToRatio(double q) =>
      (math.log(q.clamp(0.3, 10.0)) - math.log(0.3)) /
      (math.log(10.0) - math.log(0.3));

  static double _ratioToQ(double r) => 0.3 *
      math.pow(10.0 / 0.3, r.clamp(0.0, 1.0)).toDouble();

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final m = widget.model;
    final size = MediaQuery.sizeOf(context);
    final sel = (_selected != null &&
            _selected! >= 0 &&
            _selected! < m.eqFrequencies.length &&
            _selected! < m.eqGains.length &&
            _selected! < m.eqQs.length)
        ? _selected
        : null;
    final q = sel != null ? m.eqQs[sel] : ParamDefaults.eqQ;

    return AlertDialog(
      backgroundColor: p.panel,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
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
      contentPadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        AuraSpace.sm,
        AuraSpace.md,
        AuraSpace.md,
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        AuraSpace.md,
        AuraSpace.xs,
        AuraSpace.md,
        AuraSpace.md,
      ),
      title: Row(
        children: [
          Icon(Icons.equalizer_rounded, size: 20, color: p.accent),
          const SizedBox(width: AuraSpace.xs),
          Expanded(
            child: Text(
              l.eqMultiBand,
              style: sectionOf(p).copyWith(fontSize: 16),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: (size.width - 96).clamp(220.0, 520.0),
        // RV22-APP-36（UX-FX-29 口径）：高度下限随屏高收敛——下限取
        // min(200, 可用高)，矮屏不再被 200 硬下限顶出可用高；内容区
        // 可滚动，固定行（增益/Q/按钮）在矮屏/大字号下不溢出。
        height: (size.height * 0.62).clamp(
          math.min(200.0, math.max(0.0, size.height - 190)),
          math.max(0.0, size.height - 190),
        ),
        child: SingleChildScrollView(
          child: SizedBox(
            height: math.max(
              (size.height * 0.62).clamp(
                math.min(200.0, math.max(0.0, size.height - 190)),
                math.max(0.0, size.height - 190),
              ),
              280.0,
            ),
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: p.panelRaised.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(AuraRadius.sm),
                  border: Border.all(color: p.hairline),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AuraRadius.sm),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // 窄屏禁拖拽：只能点选频段，增益交给下方滑块/左右箭头。
                      _EqCanvas(
                        model: m,
                        selectedIndex: sel,
                        onSelected: (i) => setState(() => _selected = i),
                        onEdited: () => setState(() {}),
                        allowDrag: false,
                      ),
                      Positioned(
                        left: 4,
                        bottom: 4,
                        child: _BandStepArrow(
                          key: const ValueKey('eq.prevBand'),
                          icon: Icons.chevron_left_rounded,
                          enabled: sel != null && sel > 0,
                          onTap: () {
                            if (sel == null || sel <= 0) return;
                            setState(() => _selected = sel - 1);
                          },
                        ),
                      ),
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: _BandStepArrow(
                          key: const ValueKey('eq.nextBand'),
                          icon: Icons.chevron_right_rounded,
                          enabled: sel != null &&
                              sel < m.eqFrequencies.length - 1,
                          onTap: () {
                            if (sel == null) return;
                            final next = (sel + 1).clamp(
                                0, m.eqFrequencies.length - 1);
                            setState(() => _selected = next);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: AuraSpace.sm),
            Row(
              children: [
                Text(
                  l.eqGain,
                  style: monoOf(p, size: 11, color: p.text),
                ),
                const SizedBox(width: AuraSpace.sm),
                Text(
                  sel != null
                      ? '${m.eqGains[sel] >= 0 ? '+' : ''}'
                          '${m.eqGains[sel].toStringAsFixed(1)} dB'
                      : '—',
                  style: monoOf(p, size: 11, color: p.textDim),
                ),
                const Spacer(),
                Text(
                  sel != null ? _freqLabel(m.eqFrequencies[sel]) : '—',
                  style: monoOf(p, size: 11, color: p.text),
                ),
              ],
            ),
            SizedBox(
              height: context.touchTargetAtLeast(36),
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: p.accent,
                  inactiveTrackColor: p.hairline,
                  thumbColor: p.accent,
                  overlayColor: p.accent.withValues(alpha: 0.12),
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 14),
                  showValueIndicator: ShowValueIndicator.never,
                ),
                child: Slider(
                  key: const ValueKey('eq.gainSlider'),
                  value: sel != null
                      ? m.eqGains[sel].clamp(-18.0, 18.0)
                      : 0.0,
                  min: -18,
                  max: 18,
                  divisions: 72,
                  onChanged: sel == null
                      ? null
                      : (v) {
                          m.setEqBandGain(sel, v);
                          setState(() {});
                        },
                ),
              ),
            ),
            Row(
              children: [
                const Spacer(),
                Text(
                  'Q ${q.toStringAsFixed(2)}',
                  style: monoOf(p, size: 11, color: p.accent),
                ),
              ],
            ),
            SizedBox(
              height: context.touchTargetAtLeast(36),
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: p.accent,
                  inactiveTrackColor: p.hairline,
                  thumbColor: p.accent,
                  overlayColor: p.accent.withValues(alpha: 0.12),
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 14),
                  showValueIndicator: ShowValueIndicator.never,
                ),
                child: Slider(
                  value: _qToRatio(q),
                  onChanged: sel == null
                      ? null
                      : (r) {
                          m.setEqBandQ(sel, _ratioToQ(r));
                          setState(() {});
                        },
                ),
              ),
            ),
            const SizedBox(height: AuraSpace.sm),
            // 复位 / 旁路 与 取消 / 完成 同行：左侧动作、右侧对话框按钮。
            // （AlertDialog.actions 走 IntrinsicWidth，AuraChip 内含
            // LayoutBuilder 无法测固有宽度，故整行放在 content 底部。）
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    // RV22-APP-35：chips 改 Wrap 换行，不再 FittedBox
                    // 整体缩放（窄屏/长文案时命中区随视觉一起缩）。
                    child: Wrap(
                      spacing: AuraSpace.sm,
                      runSpacing: AuraSpace.xs,
                      children: [
                        AuraChip(
                          l.eqFlat,
                          key: const ValueKey('eq.flat'),
                          icon: Icons.horizontal_rule_rounded,
                          onTap: m.flattenEq,
                        ),
                        AuraChip(
                          l.eqBypass,
                          key: const ValueKey('eq.bypass'),
                          icon: m.eqBypass
                              ? Icons.compare_rounded
                              : Icons.compare_outlined,
                          selected: m.eqBypass,
                          onTap: () {
                            m.toggleEqBypass();
                            setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: AuraSpace.xs),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: context.usesTouchInput
                        ? VisualDensity.standard
                        : VisualDensity.compact,
                    tapTargetSize: context.usesTouchInput
                        ? MaterialTapTargetSize.padded
                        : MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    // RV22-APP-35：触屏命中高抬到 44（误触取消会回滚
                    // 全部编辑，命中区不能只有 32）。
                    minimumSize: Size(0, context.touchTargetAtLeast(32)),
                  ),
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(l.dlgCancel, style: labelOf(p)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: p.accentContrast,
                    visualDensity: context.usesTouchInput
                        ? VisualDensity.standard
                        : VisualDensity.compact,
                    tapTargetSize: context.usesTouchInput
                        ? MaterialTapTargetSize.padded
                        : MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: AuraSpace.xs,
                    ),
                    // RV22-APP-35：触屏命中高抬到 44。
                    minimumSize: Size(0, context.touchTargetAtLeast(32)),
                  ),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(l.eqEditDone),
                ),
              ],
            ),
          ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 窄屏均衡器弹窗的频段切换箭头（左下/右下）。
class _BandStepArrow extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;
  const _BandStepArrow({
    super.key,
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Material(
      color: p.panel.withValues(alpha: 0.85),
      shape: CircleBorder(side: BorderSide(color: p.hairline)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: context.touchTargetAtLeast(32),
          height: context.touchTargetAtLeast(32),
          child: Icon(
            icon,
            size: 18,
            color: enabled ? p.accent : p.textDim.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }
}

/* ---- 核心画布绘制器 (CustomPainter) ---- */

class _SpectrumEQPainter extends CustomPainter {
  final double textScale;
  final AuraPalette palette;
  final List<double> spectrumBands;
  final List<double> frequencies;
  final List<double> gains;

  /// 与 [frequencies] 等长对齐的每点 Q 值，用于提示读数。
  final List<double> qs;
  final int? hoveredIndex;

  /// 持久选中的频点：只加强描边，不弹提示（提示框由 overlay 浮框负责）。
  final int? selectedIndex;
  final Offset? hoverPos;
  final bool isBypassed;

  /// false = 纯展示：不画控制点/悬停浮标（窄屏卡片预览）。
  final bool showNodes;

  /// 引擎实测的幅度响应（dB，对数均分，起点 20Hz，上限见 [responseFMax]）。
  ///
  /// null 或与当前曲线不匹配时，[_drawResponseCurve] 回退到本地 smoothstep
  /// 近似 —— 探针约 29ms 且只在拖拽停下后触发，拖拽过程中必然拿不到新值，
  /// 所以近似不是「旧代码」，而是必要的实时降级路径。
  final List<double>? measuredResponse;

  /// [measuredResponse] 对应的曲线签名。
  final String? measuredForCurve;

  /// 当前应显示的曲线签名；与 [measuredForCurve] 不一致时，
  /// 即使有实测响应也不得使用，必须回退本地近似。
  final String? expectedResponseCurve;

  /// [measuredResponse] 的实际上限频率；为空时按默认 20000Hz 处理。
  final double? responseFMax;

  const _SpectrumEQPainter({
    this.textScale = 1,
    required this.palette,
    required this.spectrumBands,
    required this.frequencies,
    required this.gains,
    required this.qs,
    required this.hoveredIndex,
    required this.selectedIndex,
    required this.hoverPos,
    required this.isBypassed,
    required this.expectedResponseCurve,
    this.responseFMax,
    this.measuredResponse,
    this.measuredForCurve,
    this.showNodes = true,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. 绘制网格与标尺线
    _drawGrid(canvas, w, h);

    // 2. 绘制背后 32 带 FFT 频谱光晕柱
    _drawSpectrumBands(canvas, w, h);

    // 3. 绘制平滑频响曲线与渐变光晕填充
    _drawResponseCurve(canvas, w, h);

    // 4. 绘制各中心频点手柄与悬停高亮
    if (showNodes) _drawNodes(canvas, w, h);
  }

  void _drawGrid(Canvas canvas, double w, double h) {
    final gridPaint = Paint()
      ..color = palette.vizGrid.withValues(alpha: 0.35)
      ..strokeWidth = 1.0;

    final zeroPaint = Paint()
      ..color = palette.textDim.withValues(alpha: 0.25)
      ..strokeWidth = 1.0;

    // 水平增益标尺线：+18, +12, +6, 0, -6, -12, -18 dB
    const dbLines = [18.0, 12.0, 6.0, 0.0, -6.0, -12.0, -18.0];
    for (final db in dbLines) {
      final y = _gainToY(db, h);
      canvas.drawLine(
        Offset(0, y),
        Offset(w, y),
        db == 0.0 ? zeroPaint : gridPaint,
      );
    }

    // 垂直频率标尺线：100Hz, 1kHz, 10kHz
    const fLines = [100.0, 1000.0, 10000.0];
    for (final f in fLines) {
      final x = _freqToX(f, w);
      canvas.drawLine(Offset(x, 0), Offset(x, h), gridPaint);
    }

    // 标尺文字
    _drawText(canvas, '+18dB', Offset(4, 4), palette.textDim.withValues(alpha: 0.5));
    _drawText(canvas, '0dB', Offset(4, _gainToY(0, h) - 12), palette.textDim.withValues(alpha: 0.5));
    _drawText(canvas, '-18dB', Offset(4, h - 16), palette.textDim.withValues(alpha: 0.5));

    _drawText(canvas, '100Hz', Offset(_freqToX(100, w) + 4, h - 16), palette.textDim.withValues(alpha: 0.5));
    _drawText(canvas, '1kHz', Offset(_freqToX(1000, w) + 4, h - 16), palette.textDim.withValues(alpha: 0.5));
    _drawText(canvas, '10kHz', Offset(_freqToX(10000, w) + 4, h - 16), palette.textDim.withValues(alpha: 0.5));
  }

  void _drawSpectrumBands(Canvas canvas, double w, double h) {
    if (spectrumBands.isEmpty) return;

    final barCount = math.min(32, spectrumBands.length);
    final barW = (w / (barCount * 1.35)).clamp(3.0, 14.0);

    // 单次构建全画布共用纵向渐变 Shader，消除柱子循环内的重复分配与合批打断
    final barShader = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [
        palette.accent.withValues(alpha: 0.02),
        palette.accent.withValues(alpha: 0.18),
      ],
    ).createShader(Rect.fromLTWH(0, 0, w, h));

    final barPaint = Paint()
      ..shader = barShader
      ..style = PaintingStyle.fill;

    final tipPaint = Paint()
      ..color = palette.accent.withValues(alpha: 0.45)
      ..strokeWidth = 1.5;

    for (var i = 0; i < barCount; i++) {
      final val = spectrumBands[i].clamp(0.0, 1.0);
      if (val <= 0.005) continue;

      // 在对数频率轴上均匀分布
      final t = (i + 0.5) / barCount;
      final x = t * w;
      final barH = val * (h * 0.85);
      final y = h - barH;

      final rect = Rect.fromLTWH(x - barW / 2, y, barW, barH);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(2)),
        barPaint,
      );

      // 顶部高亮微光横线
      canvas.drawLine(
        Offset(x - barW / 2, y),
        Offset(x + barW / 2, y),
        tipPaint,
      );
    }
  }

  void _drawResponseCurve(Canvas canvas, double w, double h) {
    if (frequencies.isEmpty || gains.isEmpty) return;

    // 对画布采样 160 个点。优先用引擎实测响应 —— 它是 makima + 最小相位 IR
    // + FFT 卷积真正产生的幅度（实测与本地 smoothstep 近似最大差 2.61 dB）；
    // 拿不到时才退回本地插值。探针约 29ms 且只在拖拽停下后触发，拖拽过程中
    // 必然拿不到新值，所以本地插值不是「旧代码」，而是必要的实时降级路径。
    const samples = 160;
    final currentMeasured = measuredResponse;
    final curvePoints = <Offset>[];

    for (var i = 0; i <= samples; i++) {
      final t = i / samples;
      final x = t * w;
      final f = _xToFreq(x, w);
      double g;
      if (currentMeasured != null &&
          currentMeasured.length >= 2 &&
          measuredForCurve == expectedResponseCurve) {
        // 探针按对数均分取样，这里用统一映射反查并线性内插。
        g = VizBands.responseDbAt(currentMeasured, f,
            responseFMax: responseFMax);
      } else {
        g = _interpolateGain(f);
      }
      if (isBypassed) g = 0.0;
      final y = _gainToY(g, h);
      curvePoints.add(Offset(x, y));
    }

    if (curvePoints.length < 2) return;

    // 绘制曲线填充路径（从曲线到 0dB 基准线）
    final zeroY = _gainToY(0.0, h);
    final fillPath = Path()..moveTo(curvePoints.first.dx, zeroY);
    for (final pt in curvePoints) {
      fillPath.lineTo(pt.dx, pt.dy);
    }
    fillPath.lineTo(curvePoints.last.dx, zeroY);
    fillPath.close();

    final fillGradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        palette.accent.withValues(alpha: isBypassed ? 0.02 : 0.14),
        palette.accent.withValues(alpha: 0.0),
      ],
    );
    final fillPaint = Paint()
      ..shader = fillGradient.createShader(Rect.fromLTWH(0, 0, w, h))
      ..style = PaintingStyle.fill;
    canvas.drawPath(fillPath, fillPaint);

    // 绘制曲线描边
    final strokePath = Path()..moveTo(curvePoints.first.dx, curvePoints.first.dy);
    for (var i = 1; i < curvePoints.length; i++) {
      strokePath.lineTo(curvePoints[i].dx, curvePoints[i].dy);
    }

    final strokePaint = Paint()
      ..color = isBypassed
          ? palette.textDim.withValues(alpha: 0.5)
          : palette.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(strokePath, strokePaint);
  }

  void _drawNodes(Canvas canvas, double w, double h) {
    for (var i = 0; i < frequencies.length; i++) {
      if (i >= gains.length) break;
      final f = frequencies[i];
      final g = isBypassed ? 0.0 : gains[i];
      final nx = _freqToX(f, w);
      final ny = _gainToY(g, h);
      final isHovered = hoveredIndex == i;
      final isSelected = selectedIndex == i;
      final emphasized = isHovered || isSelected;

      final radius = emphasized ? 7.5 : 5.0;

      // 外圈光晕
      if (isHovered && !isBypassed) {
        final glowPaint = Paint()
          ..color = palette.accent.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
        canvas.drawCircle(Offset(nx, ny), radius + 4, glowPaint);
      }

      // 内心实底
      final corePaint = Paint()
        ..color = palette.panel
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(nx, ny), radius, corePaint);

      // 外环强调圈
      final ringPaint = Paint()
        ..color = isBypassed
            ? palette.textDim
            : (emphasized ? palette.accent : palette.accent.withValues(alpha: 0.85))
        ..style = PaintingStyle.stroke
        ..strokeWidth = emphasized ? 2.5 : 1.8;
      canvas.drawCircle(Offset(nx, ny), radius, ringPaint);

      // 如果当前正在悬停/拖拽，绘制浮动读数微标（含该点 Q）
      if (isHovered) {
        final fStr = f >= 1000
            ? '${(f / 1000).toStringAsFixed(1)} kHz'
            : '${f.round()} Hz';
        final gStr = '${g >= 0 ? '+' : ''}${g.toStringAsFixed(1)} dB';
        final qStr = i < qs.length ? ' · Q${qs[i].toStringAsFixed(2)}' : '';
        final tipText = '$fStr : $gStr$qStr';
        _drawTooltipBadge(canvas, tipText, Offset(nx, ny - 24), palette, Size(w, h));
      }
    }
  }

  double _interpolateGain(double freq) {
    if (frequencies.isEmpty || gains.isEmpty) return 0.0;
    if (freq <= frequencies.first) return gains.first;
    if (freq >= frequencies.last) return gains.last;

    var idx = 0;
    while (idx < frequencies.length - 1 && frequencies[idx + 1] < freq) {
      idx++;
    }

    final f0 = frequencies[idx];
    final f1 = frequencies[idx + 1];
    final g0 = gains[idx];
    final g1 = gains[idx + 1];

    final lf0 = math.log(f0);
    final lf1 = math.log(f1);
    final lft = math.log(freq);
    final t = (lft - lf0) / (lf1 - lf0);

    // 三次平滑插值 (Smoothstep)
    final s = t * t * (3.0 - 2.0 * t);
    return g0 + s * (g1 - g0);
  }

  void _drawTooltipBadge(Canvas canvas, String text, Offset center,
      AuraPalette palette, Size size) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'monospace',
          fontFamilyFallback: kMonoFallback,
          fontSize: 10 * textScale,
          fontWeight: FontWeight.w600,
          color: palette.accentContrast,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final padH = 6.0;
    final padV = 3.0;
    final bw = tp.width + padH * 2;
    final bh = tp.height + padV * 2;
    // UX-FX-31：浮标钳制在画布内，顶部放不下翻到节点下方。
    var cy = center.dy;
    if (cy - bh / 2 < 2) cy = center.dy + 48;
    final cx = center.dx.clamp(bw / 2 + 2, math.max(bw / 2 + 2, size.width - bw / 2 - 2));
    final rect = Rect.fromCenter(
      center: Offset(cx.toDouble(), cy.clamp(bh / 2 + 2, size.height - bh / 2 - 2).toDouble()),
      width: bw,
      height: bh,
    );

    final bgPaint = Paint()..color = palette.accent;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(4)),
      bgPaint,
    );

    tp.paint(canvas, Offset(rect.left + padH, rect.top + padV));
  }

  void _drawText(Canvas canvas, String text, Offset pos, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'monospace',
          fontFamilyFallback: kMonoFallback,
          fontSize: 9 * textScale,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pos);
  }

  @override
  bool shouldRepaint(covariant _SpectrumEQPainter oldDelegate) => true;
}

/* ---- 辅助频率与增益转换函数 ---- */

/// Q → 带宽（倍频程）：教科书参量均衡定义，
/// N = 2·asinh(1/2Q)/ln2。Q=10 时约 0.14 倍频程，Q=0.3 时约 2.4 倍频程。
double _qBandwidthOctaves(double q) {
  final qq = q.clamp(0.3, 10.0);
  return 2.0 * _asinh(1.0 / (2.0 * qq)) / math.ln2;
}

double _asinh(double x) => math.log(x + math.sqrt(x * x + 1.0));

/// 画布横轴总跨度（20Hz..20kHz，约 9.97 倍频程），用于把带宽换算成像素。
const double _logOctaves = 9.966;

String _freqLabel(double f) => f >= 1000
    ? '${(f / 1000).toStringAsFixed(1)} kHz'
    : '${f.round()} Hz';

double _freqToX(double freq, double width) {
  final logMin = math.log(20.0);
  final logMax = math.log(20000.0);
  final clamped = freq.clamp(20.0, 20000.0);
  return ((math.log(clamped) - logMin) / (logMax - logMin)) * width;
}

double _xToFreq(double x, double width) {
  final logMin = math.log(20.0);
  final logMax = math.log(20000.0);
  final t = (x / width).clamp(0.0, 1.0);
  return math.exp(logMin + t * (logMax - logMin));
}

double _gainToY(double gain, double height) {
  final clamped = gain.clamp(-18.0, 18.0);
  return (1.0 - (clamped + 18.0) / 36.0) * height;
}

double _yToGain(double y, double height) {
  final t = (1.0 - y / height).clamp(0.0, 1.0);
  return (t * 36.0) - 18.0;
}
