/*
 * effects_page.dart — 控制页：对齐 engine_api 参数模型 v1
 *
 * 规范落地：
 * - Phase 1: 视觉降噪与术语规整，废除品质档拦截
 * - Phase 2: 空间混响二合一，双向状态机联动，3D 声学室动态尺寸映射
 * - Phase 3: 多段交互式 EQ 频谱面板与发光 Q 旋钮
 * - Phase 4: 低音重构（谐波注入）、电子管模拟器卡片与组件级微型延迟徽标
 */
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/channel_layout.dart';
import '../core/debug/debug_trace.dart';
import '../core/effect_registry.dart'
    show kEffectStageById, vendorSubsequenceOf;
import '../core/design.dart';
import '../core/nav.dart';
import '../core/param_schema.dart';
import '../core/io/resource_gate.dart';
import '../core/selection/resource_library.dart';
import '../core/spatial_stage_layout.dart';
import '../ui/resource_library_dialog.dart';
import '../core/path_memory.dart';
import '../core/notice.dart';
import '../core/state.dart';
import '../core/theme.dart';
import '../platform/adapters.dart';
import '../platform/platform_profile.dart';
import '../core/ui_helpers.dart';
import '../engine/auradsp_ffi.dart' show kVizChannelMax;
import '../l10n/gen/app_localizations.dart';
import 'chrome.dart';
import 'effects/compressor_ui_contract.dart';
import 'effects/dyneq_curve.dart';
import 'interactive_eq.dart';
import 'widgets.dart';

part 'effects/input_card.dart';
part 'effects/gate_card.dart';
part 'effects/dyneq_card.dart';
part 'effects/filter_card.dart';
part 'effects/deesser_card.dart';
part 'effects/comp_card.dart';
part 'effects/bass_card.dart';
part 'effects/cards_common.dart';
part 'effects/reverb_card.dart';
part 'effects/bass_shaping_card.dart';
part 'effects/convolver_card.dart';
part 'effects/ddc_card.dart';
part 'effects/eq_card.dart';
part 'effects/arbmag_card.dart';
part 'effects/crossfeed_card.dart';
part 'effects/stereo_card.dart';
part 'effects/haas_card.dart';
part 'effects/spatial_card.dart';
part 'effects/spatial_stage_view.dart';
part 'effects/exciter_card.dart';
part 'effects/loudness_card.dart';
part 'effects/tube_card.dart';
part 'effects/post_card.dart';
part 'effects/channel_routing_selector.dart';
part 'effects/pair_route_selector.dart';
part 'effects/gain_reduction_meter.dart';

/// 单张效果卡的元数据：分类、类内序号、构造函数（P1/F-03 单一事实源）。
///
/// [category] 为 null 表示"共享卡别名"（如 bassmono/shelf 复用低音塑形卡），
/// 只用于 [kEffectCardIndex] 查序号，不进入分类列表。
/// [index] 为 null 表示该类不编号（空间卡）。
class _EffectCardSpec {
  final String id;
  final String? category;
  final String? index;
  final Widget Function(AppModel) builder;

  const _EffectCardSpec(this.id, this.category, this.index, this.builder);
}

// ---- 卡片构造器（switch 分支收敛为表驱动）------------------------------
Widget _buildInputCard(AppModel m) => _InputCard(model: m);
Widget _buildGateCard(AppModel m) => _GateCard(model: m);
Widget _buildFilterCard(AppModel m) => _FilterCard(model: m);
Widget _buildDeesserCard(AppModel m) => _DeesserCard(model: m);
Widget _buildBassShapingCard(AppModel m) => _BassShapingCard(model: m);
Widget _buildCompressorCard(AppModel m) => _CompressorCard(model: m);
Widget _buildDyneCard(AppModel m) => _DyneCard(model: m);
Widget _buildLoudnessCard(AppModel m) => _LoudnessCard(model: m);
Widget _buildBassCard(AppModel m) => _BassCard(model: m);
Widget _buildEqualizerCard(AppModel m) => _EqualizerCard(model: m);
Widget _buildArbmagCard(AppModel m) => _ArbmagCard(model: m);
Widget _buildStereoCard(AppModel m) => _StereoCard(model: m);
Widget _buildCrossfeedCard(AppModel m) => _CrossfeedCard(model: m);
Widget _buildHaasCard(AppModel m) => _HaasCard(model: m);
Widget _buildConvolverCard(AppModel m) => _ConvolverCard(model: m);
Widget _buildDdcCard(AppModel m) => _DdcCard(model: m);
Widget _buildSpatialCard(AppModel m) => _SpatialCard(model: m);
Widget _buildSpatialReverbCard(AppModel m) => _SpatialReverbCard(model: m);
Widget _buildExciterCard(AppModel m) => _ExciterCard(model: m);
Widget _buildTubeCard(AppModel m) => _TubeCard(model: m);
Widget _buildPostCard(AppModel m) => _PostCard(model: m);

/// 效果器卡片序号**单一真相**：**每类内**从 1 纯数字递增（类由标题行下拉
/// 标明，卡片序号只在本类内计数，故无前缀）。空间卡单独成类、不编号。
///
/// 历史坑：序号原本硬编码在 20 个卡片文件里、各写各的，结果出现 5 个 '00'
/// （input/gate/filter/dyneq 都算 0 号）、2 个 '02'、2 个 '06'，新增或调整
/// 卡片时也无人同步——用户看到的就是「序号全是乱的」。
/// 现在只允许改这一处；卡片侧一律写 `index: kEffectCardIndex['<id>']`。
/// 空间卡去编号（index 传 null，含其内部 5 张搬入子卡）。
///
/// 注意：这是**页面分区序号**，不是处理链顺序。链上顺序见 ChainPage 的
/// kDefaultCoreOrder 与「处理顺序」页，两者不必相同。
const List<_EffectCardSpec> _effectCards = [
  // 前置整形（front）
  _EffectCardSpec('input', 'front', '1', _buildInputCard),
  _EffectCardSpec('filter', 'front', '2', _buildFilterCard),
  _EffectCardSpec('deesser', 'front', '3', _buildDeesserCard),
  _EffectCardSpec('gate', 'front', '4', _buildGateCard),
  _EffectCardSpec('bass_shaping', 'front', '5', _buildBassShapingCard),
  // 共享卡别名：bassmono/shelf 复用低音塑形卡（同序号，不入分类）
  _EffectCardSpec('bassmono', null, '5', _buildBassShapingCard),
  _EffectCardSpec('shelf', null, '5', _buildBassShapingCard),
  // 核心处理（core）
  _EffectCardSpec('comp', 'core', '1', _buildCompressorCard),
  _EffectCardSpec('dyneq', 'core', '2', _buildDyneCard),
  _EffectCardSpec('loudness', 'core', '3', _buildLoudnessCard),
  _EffectCardSpec('bass', 'core', '4', _buildBassCard),
  _EffectCardSpec('eq', 'core', '5', _buildEqualizerCard),
  _EffectCardSpec('arbmag', 'core', '6', _buildArbmagCard),
  // 立体声专用（stereo_only）
  _EffectCardSpec('stereo', 'stereo_only', '1', _buildStereoCard),
  _EffectCardSpec('crossfeed', 'stereo_only', '2', _buildCrossfeedCard),
  _EffectCardSpec('haas', 'stereo_only', '3', _buildHaasCard),
  _EffectCardSpec('convolver', 'stereo_only', '4', _buildConvolverCard),
  _EffectCardSpec('ddc', 'stereo_only', '5', _buildDdcCard),
  // 空间效果（spatial）：单独成类，不编号
  _EffectCardSpec('spatial', 'spatial', null, _buildSpatialCard),
  _EffectCardSpec('reverb', 'spatial', null, _buildSpatialReverbCard),
  // 激励与输出（late）
  _EffectCardSpec('exciter', 'late', '1', _buildExciterCard),
  _EffectCardSpec('tube', 'late', '2', _buildTubeCard),
  _EffectCardSpec('post', 'late', '3', _buildPostCard),
];

/// 卡片 id → 类内序号（由 [_effectCards] 派生，禁止另行手写）。
final Map<String, String?> kEffectCardIndex = {
  for (final e in _effectCards) e.id: e.index,
};

/// 效果分类（标题行右侧下拉过滤；无"全部"，按类分页展示）。
/// 顺序 = [_effectCards] 中分类首次出现顺序（front→core→stereo_only→
/// spatial→late），下拉项直接消费该顺序。
final Map<String, List<String>> kEffectCategories = () {
  final categories = <String, List<String>>{};
  for (final e in _effectCards) {
    final category = e.category;
    if (category == null) continue;
    categories.putIfAbsent(category, () => []).add(e.id);
  }
  return categories;
}();

final Map<String, _EffectCardSpec> _effectCardById = {
  for (final e in _effectCards) e.id: e,
};

/// UX-FX-13/14/15：手写小控件触屏命中区抬到 44（视觉件居中不变）。
Widget _fxHitBox(BuildContext context, Widget child, {double base = 24}) {
  final min = context.touchTargetAtLeast(base);
  return ConstrainedBox(
    constraints: BoxConstraints(minHeight: min, minWidth: min),
    child: Center(widthFactor: 1, heightFactor: 1, child: child),
  );
}

/// 离屏页（IndexedStack + TickerMode=false）不订阅模型通知：
/// 保活页在其它页拖动滑块/收事件时不再整页重建。
final Listenable _silentListenable = Listenable.merge(const <Listenable>[]);

class EffectsPage extends StatelessWidget {
  final AppModel model;
  const EffectsPage({super.key, required this.model});

  String _categoryLabel(AppLocalizations l, String id) {
    return switch (id) {
      'front' => l.fxCatFront,
      'core' => l.fxCatCore,
      'stereo_only' => l.fxCatStereoOnly,
      'spatial' => l.fxCatSpatial,
      'late' => l.fxCatLate,
      _ => l.fxCatCore,
    };
  }

  Widget _cardFor(String id, AppModel model) =>
      (_effectCardById[id] ?? _effectCardById['input']!).builder(model);

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    // 下拉顺序由卡片注册表派生（分类首次出现顺序）。
    final order = kEffectCategories.keys;
    // 外壳 IndexedStack 离屏页包在 TickerMode(false) 中；独立测试/当前页
    // TickerMode 为 true，行为不变。离屏时换静默 Listenable，避免模型
    // 通知驱动整页卡片重建。
    final active = TickerMode.valuesOf(context).enabled;
    final listenable = active ? model : _silentListenable;
    return PageScaffold(
      eyebrow: l.pageEffectsEyebrow,
      title: l.pageEffectsTitle,
      pageId: 'effects',
      trailing: ListenableBuilder(
        listenable: listenable,
        builder: (_, _) => SizedBox(
          // UX-FX-05：宽度随文字缩放自适应，窄屏不与标题争宽。
          width: (168 * MediaQuery.textScalerOf(context).scale(1))
              .clamp(140.0, 220.0),
          child: AuraDropdown<String>(
            key: const ValueKey('effects.category'),
            traceSection: 'effects',
            value: model.effectsCategory,
            isExpanded: true,
            items: [
              for (final id in order)
                DropdownMenuItem<String>(
                  value: id,
                  child: Text(
                    _categoryLabel(l, id),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) {
              if (v != null) model.setEffectsCategory(v);
            },
          ),
        ),
      ),
      children: [
        ListenableBuilder(
          listenable: listenable,
          builder: (_, _) {
            final ids =
                kEffectCategories[model.effectsCategory] ??
                kEffectCategories['front']!;
            // 卡片间留空（用户反馈：全类连排过密无间距）。
            // 卡片列表由本 builder 统一重建；离屏时 listenable 为静默，
            // 不再随模型通知重建整类卡片。
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < ids.length; i++) ...[
                  KeyedSubtree(
                    key: ValueKey(ids[i]),
                    child: _cardFor(ids[i], model),
                  ),
                  if (i < ids.length - 1) const SizedBox(height: AuraSpace.md),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: AuraSpace.md),
      ],
    );
  }
}

/* ---- 00 Input Stage (输入级：常驻不可关闭、总增益旋钮、DSP 输入/输出电平对比、高级区条形声道平衡) ---- */

/* ---- 参数滑块 ---- */

class ValueSlider extends StatefulWidget {
  final String label;

  /// 录制/自动化定位 id。参数化滑块传 `param.<id>`；手写滑块为空时退回
  /// 旧的 `slider.<label>`（后者会随本地化变化，只作兼容兜底）。
  final String? controlId;
  final String? controlSection;

  /// 引擎参数 id（`ParamSlider` 传 `param.id`）：写进 `control.hit` 的 `param`
  /// 字段，UI→DSP 链路核对据此与 `param.send` / `engine.ack` 对账。手写滑块
  /// 没有 `ParamSpec`，不传。
  final String? controlParam;
  final double value;
  final double defaultValue;
  final double min, max;
  final int? divisions;

  /// UX-FX-11：步进吸附（ParamSpec.step）。拖动/滚轮/数值输入的结果
  /// 一律吸附到 step 网格，读数与实际值一致。不改参数值语义。
  final double? step;

  /// UX-FX-12：对数刻度。null = 自动（Hz/ms 且 max/min ≥ 10 时启用，
  /// 频率/时间低端才调得准）；只改 UI 映射，不改参数值语义。
  final bool? logScale;
  final String unit;
  /// 数值输入框使用的显示单位换算（如 attack 底层秒 → 弹窗毫秒）。
  final double editScale;
  final String? editUnit;
  final bool enabled;
  final String Function(double)? format;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangedEnd;
  final VoidCallback? onResetToDefault;
  final bool overridden;
  final String? overriddenNote;

  /// 标签旁问号徽标的说明文案（null 不渲染；用于替代滑块下方常驻 hint 行）
  final String? infoMessage;

  const ValueSlider({
    super.key,
    required this.label,
    this.controlId,
    this.controlSection,
    this.controlParam,
    required this.value,
    required this.defaultValue,
    required this.min,
    required this.max,
    this.divisions,
    this.step,
    this.logScale,
    required this.unit,
    this.editScale = 1.0,
    this.editUnit,
    required this.onChanged,
    this.onChangedEnd,
    this.onResetToDefault,
    this.enabled = true,
    this.format,
    this.overridden = false,
    this.overriddenNote,
    this.infoMessage,
  });

  /// 是否使用对数刻度（UI 映射与回放坐标换算共用同一判据）。
  bool get isLogScale =>
      logScale ??
      ((unit == 'Hz' || unit == 'ms') && min > 0 && max / min >= 10);

  /// 参数值 → Slider 归一化位置（0..1），线性/对数与渲染映射一致。
  double fractionForValue(double v) {
    final c = v.clamp(min, max).toDouble();
    if (!isLogScale) return (c - min) / (max - min);
    return (math.log(c) - math.log(min)) /
        (math.log(max) - math.log(min));
  }

  @override
  State<ValueSlider> createState() => _ValueSliderState();
}

class _ValueSliderState extends State<ValueSlider> {
  double? _dragging;

  bool get _log => widget.isLogScale;

  double _snap(double v) {
    var out = v.clamp(widget.min, widget.max).toDouble();
    final step = widget.step;
    if (step != null && step > 0) {
      out = widget.min + ((out - widget.min) / step).round() * step;
      out = double.parse(out.toStringAsFixed(6));
      out = out.clamp(widget.min, widget.max).toDouble();
    }
    return out;
  }

  double _toSlider(double v) {
    final c = v.clamp(widget.min, widget.max).toDouble();
    if (!_log) return c;
    return (math.log(c) - math.log(widget.min)) /
        (math.log(widget.max) - math.log(widget.min));
  }

  double _fromSlider(double t) {
    if (!_log) return _snap(t);
    final v = math.exp(
        math.log(widget.min) +
            t.clamp(0.0, 1.0) * (math.log(widget.max) - math.log(widget.min)));
    return _snap(v);
  }

  int? get _divisions {
    if (widget.divisions != null) return widget.divisions;
    final step = widget.step;
    if (step == null || step <= 0 || _log) return null;
    final n = ((widget.max - widget.min) / step).round();
    return (n >= 1 && n <= 1000) ? n : null;
  }

  void _emit(double v, {bool end = false}) {
    final snapped = _snap(v);
    if (end) {
      widget.onChangedEnd?.call(snapped);
    } else {
      widget.onChanged(snapped);
    }
  }

  /// UX-FX-18：点读数弹出数值输入（带范围校验与 step 吸附）。
  Future<void> _editValue(BuildContext context) async {
    if (!widget.enabled) return;
    final l = l10nOf(context);
    final scale = widget.editScale == 0.0 ? 1.0 : widget.editScale;
    final editValue = widget.value * scale;
    final editMin = widget.min * scale;
    final editMax = widget.max * scale;
    final editUnit = widget.editUnit ?? widget.unit;
    // 按换算后的显示步长决定小数位：kHz 输入（scale=0.001、step=1Hz）
    // 需 3 位才能无损显示 95Hz=0.095kHz，避免初值四舍五入后误提交。
    final displayStep =
        (widget.step != null && widget.step! > 0 ? widget.step! : 1.0) *
        scale.abs();
    final editDecimals = displayStep < 0.01
        ? 3
        : (displayStep < 1 ? 2 : 1);
    var editText = editValue.toStringAsFixed(editDecimals);
    final result = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${widget.label} ($editUnit)'),
        content: TextFormField(
          initialValue: editText,
          autofocus: true,
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true, signed: true),
          decoration: InputDecoration(
            // RV22-APP-44：提示小数位与初值同口径（editDecimals），
            // 范围 <0.01 时不再显示误导的 0.00；负 editScale 时
            // editMin/editMax 互换，提示恒为小–大。
            hintText: l.fxValueRangeHint(
                math.min(editMin, editMax).toStringAsFixed(editDecimals),
                math.max(editMin, editMax).toStringAsFixed(editDecimals)),
          ),
          onChanged: (s) => editText = s,
          onFieldSubmitted: (s) =>
              Navigator.of(ctx).pop(double.tryParse(s.trim())),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l.dlgCancel),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(ctx).pop(double.tryParse(editText.trim())),
            child: Text(l.fxApply),
          ),
        ],
      ),
    );
    if (result != null && result.isFinite) {
      final underlying = result / scale;
      _emit(underlying);
      _emit(underlying, end: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final displayed = _dragging ?? widget.value;
    final fmt = widget.format ?? (v) => v.toStringAsFixed(1);
    final isCustom = (widget.value - widget.defaultValue).abs() > 1e-4;

    final raw = fmt(displayed).trim();
    final u = widget.unit.trim();
    final bool alreadyHasUnit =
        u.isEmpty ||
        raw.endsWith(u) ||
        raw.endsWith('dB') ||
        raw.endsWith('Hz') ||
        raw.endsWith('kHz') ||
        raw.endsWith('%') ||
        raw.endsWith('ms') ||
        raw.endsWith('s') ||
        raw.endsWith(':1');
    final readoutText = alreadyHasUnit ? raw : '$raw $u';

    final labelRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          // UX-FX-04：标签截断时 Tooltip/长按可看全称。
          child: Tooltip(
            message: widget.label,
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: labelOf(p, color: widget.enabled ? p.text : p.textDim),
            ),
          ),
        ),
        if (widget.infoMessage != null) ...[
          const SizedBox(width: AuraSpace.xxs),
          InfoBadge(message: widget.infoMessage!),
        ],
      ],
    );

    // UX-FX-18：读数可点按输入数值；命中高触屏抬到 44。
    final readoutWidget = Semantics(
      button: true,
      label: '${widget.label} $readoutText',
      child: InkWell(
        onTap: widget.enabled ? () => _editValue(context) : null,
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        child: _fxHitBox(
          context,
          Text(
            readoutText,
            maxLines: 1,
            textAlign: TextAlign.right,
            style:
                monoOf(p, size: 12, color: widget.enabled ? p.text : p.textDim),
          ),
          base: 0, // 指针环境不撑高，触屏抬到 44
        ),
      ),
    );

    final resetButton = widget.onResetToDefault == null
        ? null
        : Tooltip(
            message: l10nOf(context).sliderResetTip,
            child: Semantics(
              button: true,
              label: l10nOf(context).sliderResetTip,
              child: InkWell(
                // 复核（2026-12-17）：复位图标此前不查 enabled，禁用态滑块
                // 仍可通过它写入参数（与 §3.3 禁用语义不一致）。
                onTap: widget.enabled ? widget.onResetToDefault : null,
                borderRadius: BorderRadius.circular(AuraRadius.xs),
                child: _fxHitBox(
                  context,
                  Icon(
                    Icons.refresh_rounded,
                    size: 14,
                    color:
                        isCustom ? p.accent : p.textDim.withValues(alpha: 0.3),
                  ),
                  base: 26,
                ),
              ),
            ),
          );

    final traceId = widget.controlId ?? 'slider.${widget.label}';
    if (widget.controlId != null) {
      DebugTrace.instance.registerControl(traceId, kind: 'slider');
    }
    final tickPositions = auraTickPositions(
      min: widget.min,
      max: widget.max,
      divisions: widget.divisions,
      step: widget.step,
      logScale: _log,
    );
    final sliderWidget = Builder(
      builder: (sliderContext) => Listener(
        // UX-FX-26：桌面滚轮悬停调参（按 step 步进，对数刻度按比例）。
        onPointerSignal: (signal) {
          if (!widget.enabled ||
              signal is! PointerScrollEvent ||
              signal.scrollDelta.dy == 0) {
            return;
          }
          // 悬停滑块时滚轮只改数值，不再同时滚动整页。
          consumePointerScroll(signal, () {
            final dir = signal.scrollDelta.dy > 0 ? -1 : 1;
            final step = widget.step ??
                (_log ? 0 : (widget.max - widget.min) / 100);
            final next = _log
                ? widget.value * (dir > 0 ? 1.05 : 1 / 1.05)
                : widget.value + dir * step;
            _emit(next);
            _emit(next, end: true);
          });
        },
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackShape: AuraTickSliderTrackShape(
              tickPositions: tickPositions,
            ),
            tickMarkShape: SliderTickMarkShape.noTickMark,
            // 刻度点必须与轨道形成对比；主题未配置 tick 色时旧实现
            // 回退到轨道色，导致空间效果等滑块看不到粒度（2026-12-27）。
            activeTickMarkColor: p.accentContrast,
            inactiveTickMarkColor: p.textDim,
            disabledActiveTickMarkColor:
                p.accentContrast.withValues(alpha: 0.3),
            disabledInactiveTickMarkColor: p.textDim.withValues(alpha: 0.3),
          ),
          child: Slider(
            key: widget.controlId == null ? null : ValueKey(traceId),
            value: _toSlider(displayed),
            min: _log ? 0 : widget.min,
            max: _log ? 1 : widget.max,
            divisions: _divisions,
            onChanged: widget.enabled
                ? (t) {
                    final v = _fromSlider(t);
                    setState(() => _dragging = v);
                    DebugTrace.instance.controlHit(
                      traceId,
                      context: sliderContext,
                      widget: widget.controlId == null ? 'rawSlider' : 'slider',
                      section: widget.controlSection ?? 'effects',
                      param: widget.controlParam,
                      label: widget.label,
                      value: v,
                    );
                    widget.onChanged(v);
                  }
                : null,
            onChangeEnd: widget.enabled
                ? (t) {
                    final v = _fromSlider(t);
                    setState(() => _dragging = null);
                    widget.onChangedEnd?.call(v);
                  }
                : null,
          ),
        ),
      ),
    );

    Widget buildColumn(bool compact) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (compact) ...[
          Row(
            children: [
              Expanded(child: labelRow),
              const SizedBox(width: AuraSpace.sm),
              readoutWidget,
              if (resetButton != null) ...[
                const SizedBox(width: AuraSpace.xxs),
                resetButton,
              ],
            ],
          ),
          sliderWidget,
        ] else
          Row(
            children: [
              SizedBox(width: 140, child: labelRow),
              Expanded(child: sliderWidget),
              // UX-FX-04：读数不再 FittedBox 缩小，允许撑宽。
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 60),
                child: readoutWidget,
              ),
              if (resetButton != null) ...[
                const SizedBox(width: AuraSpace.xs),
                resetButton,
              ],
            ],
          ),
        if (widget.overridden && widget.overriddenNote != null)
          Padding(
            padding: EdgeInsets.only(left: compact ? 0 : 140),
            child: Text(
              widget.overriddenNote!,
              style: captionOf(p, color: p.warning),
            ),
          ),
      ],
    );

    final scopeCompact = AuraCompactScope.maybeOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AuraSpace.xxs),
      child: scopeCompact != null
          ? buildColumn(scopeCompact)
          : LayoutBuilder(
              builder: (context, constraints) {
                // UX-FX-04/30：compact 断点随文字缩放提前触发两行布局。
                final scaler = MediaQuery.textScalerOf(context).scale(1);
                final compact =
                    constraints.maxWidth < 380 * scaler.clamp(1, 1.6);
                return buildColumn(compact);
              },
            ),
    );
  }
}
