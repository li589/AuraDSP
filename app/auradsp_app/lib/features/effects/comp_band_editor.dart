import 'dart:math' as math;

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/compressor_ui_contract.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

const _kMinFrequency = 20.0;
const _kMaxFrequency = 20000.0;
const _kMinGain = -1.2;
const _kMaxGain = 1.2;
const _kHitRadius = 24.0; // UX-FX-34 命中半径放大
const _kFrequencyGap = 1.0;
const _kPlotLeft = 14.0;
const _kPlotRight = 56.0;
const _kPlotTop = 12.0;
const _kPlotBottom = 28.0;
const _kAxisLabelHeight = 12.0;
const _kAxisLabelGap = 6.0;

/// Maps a compressor crossover frequency onto the logarithmic plot axis.
double compFreqToX(double frequency, double width) {
  if (width <= 0) return 0;
  final clamped = frequency.clamp(_kMinFrequency, _kMaxFrequency).toDouble();
  final logMin = math.log(_kMinFrequency);
  final logMax = math.log(_kMaxFrequency);
  return ((math.log(clamped) - logMin) / (logMax - logMin)) * width;
}

/// Maps a plot x-coordinate back to a frequency in hertz.
double compXToFreq(double x, double width) {
  if (width <= 0) return _kMinFrequency;
  final logMin = math.log(_kMinFrequency);
  final logMax = math.log(_kMaxFrequency);
  final t = (x / width).clamp(0.0, 1.0);
  return math.exp(logMin + t * (logMax - logMin));
}

/// Maps a compressor coefficient onto the plot's vertical axis.
double compGainToY(double gain, double height) {
  if (height <= 0) return 0;
  final clamped = gain.clamp(_kMinGain, _kMaxGain).toDouble();
  return (1.0 - (clamped - _kMinGain) / (_kMaxGain - _kMinGain)) * height;
}

/// Maps a plot y-coordinate back to a compressor coefficient.
double compYToGain(double y, double height) {
  if (height <= 0) return 0;
  final t = (1.0 - y / height).clamp(0.0, 1.0);
  return _kMinGain + t * (_kMaxGain - _kMinGain);
}

/// Plot bounds inside the editor, leaving room for readable axis gutters.
Rect compPlotRect(Size size) {
  if (!size.isFinite || size.isEmpty) return Rect.zero;
  final left = math.min(_kPlotLeft, size.width / 3);
  // 窄屏（用户裁定 2026-12-04）：纵轴标签已收成一位小数，右侧留白
  // 无需 56px——收到 46（标签最宽 + 安全余量），避免图示右侧空一大块。
  final rightBase = size.width < 480 ? 46.0 : _kPlotRight;
  final right = math.min(rightBase, size.width / 3);
  final top = math.min(_kPlotTop, size.height / 3);
  final bottom = math.min(_kPlotBottom, size.height / 3);
  return Rect.fromLTRB(
    left,
    top,
    math.max(left, size.width - right),
    math.max(top, size.height - bottom),
  );
}

Offset _compNodeOffset(
  int index,
  List<double> frequencies,
  List<double> gains,
  Size plotSize,
) => Offset(
  compFreqToX(frequencies[index], plotSize.width),
  compGainToY(gains[index], plotSize.height),
);

/// Returns the nearest node within the hit radius, or null for empty space.
int? compHitTestNode(
  Offset position,
  Size size,
  List<double> frequencies,
  List<double> gains,
) {
  if (size.width <= 0 || size.height <= 0) return null;
  final count = math.min(frequencies.length, gains.length);
  int? nearest;
  var nearestDistance = double.infinity;
  for (var i = 0; i < count; i++) {
    final node = _compNodeOffset(i, frequencies, gains, size);
    final distance = (position - node).distance;
    if (distance <= _kHitRadius && distance < nearestDistance) {
      nearest = i;
      nearestDistance = distance;
    }
  }
  return nearest;
}

/// UX-FX-22/34：pan 只在按下命中节点时认领，空白纵拖让给页面滚动。
class _CompNodePanRecognizer extends PanGestureRecognizer {
  _CompNodePanRecognizer({required this.hitNode});
  final bool Function(Offset localPosition) hitNode;
  @override
  void addPointer(PointerDownEvent event) {
    if (!hitNode(event.localPosition)) return;
    super.addPointer(event);
  }
}

/// Seven-node compressor crossover/coefficient editor.
///
/// Frequency movement is optional so the same graph can represent either fixed
/// crossovers or user-positioned ones. A dragged band keeps its list identity;
/// neighbor limits prevent it from crossing another band.
class CompBandEditor extends StatefulWidget {
  final List<double> frequencies;
  final List<double> gains;
  final bool freeFrequency;
  final void Function(int index, double value) onFrequencyChanged;
  final void Function(int index, double value) onGainChanged;

  const CompBandEditor({
    super.key,
    required this.frequencies,
    required this.gains,
    required this.freeFrequency,
    required this.onFrequencyChanged,
    required this.onGainChanged,
  }) : assert(
         frequencies.length == kCompDefaultFrequencies.length,
         'CompBandEditor requires seven frequencies',
       ),
       assert(
         gains.length == frequencies.length,
         'CompBandEditor requires one gain per frequency',
       );

  @override
  State<CompBandEditor> createState() => _CompBandEditorState();
}

class _CompBandEditorState extends State<CompBandEditor> {
  int? _hoveredIndex;
  int? _selectedIndex;
  int? _draggedIndex;
  int? _doubleTapIndex;
  Offset? _lastDragPosition;
  // UX-FX-34：双击重置前快照，非空显示撤销。
  List<double>? _undoFreqs;
  List<double>? _undoGains;

  int? get _activeIndex {
    final index = _draggedIndex ?? _selectedIndex ?? _hoveredIndex;
    if (index == null ||
        index < 0 ||
        index >= widget.frequencies.length ||
        index >= widget.gains.length) {
      return null;
    }
    return index;
  }

  double _clampFrequency(int index, double frequency) {
    var lower = _kMinFrequency;
    var upper = _kMaxFrequency;
    if (index > 0) lower = widget.frequencies[index - 1] + _kFrequencyGap;
    if (index < widget.frequencies.length - 1) {
      upper = widget.frequencies[index + 1] - _kFrequencyGap;
    }
    return frequency.clamp(lower, math.max(lower, upper)).toDouble();
  }

  void _onPanStart(DragStartDetails details, Rect plotRect) {
    final index = compHitTestNode(
      details.localPosition - plotRect.topLeft,
      plotRect.size,
      widget.frequencies,
      widget.gains,
    );
    setState(() {
      _draggedIndex = index;
      _doubleTapIndex = null;
      if (index != null) _selectedIndex = index;
      _lastDragPosition = details.localPosition - plotRect.topLeft;
    });
  }

  void _onPanUpdate(DragUpdateDetails details, Rect plotRect) {
    final index = _draggedIndex;
    if (index == null) return;
    final previous =
        _lastDragPosition ?? details.localPosition - plotRect.topLeft;
    final position = details.localPosition - plotRect.topLeft;

    if (position.dy != previous.dy) {
      widget.onGainChanged(index, compYToGain(position.dy, plotRect.height));
    }
    if (widget.freeFrequency && position.dx != previous.dx) {
      final frequency = compXToFreq(position.dx, plotRect.width);
      widget.onFrequencyChanged(index, _clampFrequency(index, frequency));
    }
    _lastDragPosition = position;
    setState(() {});
  }

  void _onDoubleTapDown(TapDownDetails details, Rect plotRect) {
    final index = compHitTestNode(
      details.localPosition - plotRect.topLeft,
      plotRect.size,
      widget.frequencies,
      widget.gains,
    );
    setState(() {
      _doubleTapIndex = index;
      if (index != null) _selectedIndex = index;
    });
  }

  void _onDoubleTap() {
    final index = _doubleTapIndex;
    _doubleTapIndex = null;
    if (index == null) return;
    setState(() {
      _undoFreqs = List<double>.of(widget.frequencies);
      _undoGains = List<double>.of(widget.gains);
    });
    widget.onFrequencyChanged(
      index,
      _clampFrequency(index, kCompDefaultFrequencies[index]),
    );
    widget.onGainChanged(index, kCompDefaultGains[index]);
  }

  void _onDoubleTapCancel() {
    _doubleTapIndex = null;
  }

  void _finishDrag() {
    setState(() {
      _draggedIndex = null;
      _lastDragPosition = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = paletteOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (!size.isFinite || size.isEmpty) return const SizedBox.shrink();
        final activeIndex = _activeIndex;
        final plotRect = compPlotRect(size);

        return MouseRegion(
          cursor: _hoveredIndex == null
              ? SystemMouseCursors.basic
              : SystemMouseCursors.grab,
          onHover: (event) {
            final index = compHitTestNode(
              event.localPosition - plotRect.topLeft,
              plotRect.size,
              widget.frequencies,
              widget.gains,
            );
            if (index != _hoveredIndex) {
              setState(() => _hoveredIndex = index);
            }
          },
          onExit: (_) {
            if (_hoveredIndex != null) {
              setState(() => _hoveredIndex = null);
            }
          },
          child: Focus(
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              final idx = _activeIndex ?? 0;
              if (idx >= widget.gains.length) {
                return KeyEventResult.ignored;
              }
              final key = event.logicalKey;
              if (key == LogicalKeyboardKey.arrowUp ||
                  key == LogicalKeyboardKey.arrowDown) {
                final d = key == LogicalKeyboardKey.arrowUp ? 0.05 : -0.05;
                widget.onGainChanged(
                    idx,
                    (widget.gains[idx] + d)
                        .clamp(_kMinGain, _kMaxGain)
                        .toDouble());
                setState(() => _selectedIndex = idx);
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowLeft ||
                  key == LogicalKeyboardKey.arrowRight) {
                final next = (idx +
                        (key == LogicalKeyboardKey.arrowRight ? 1 : -1))
                    .clamp(0, widget.gains.length - 1);
                setState(() => _selectedIndex = next);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Listener(
              onPointerSignal: (signal) {
                if (signal is! PointerScrollEvent) return;
                final idx = _activeIndex;
                if (idx == null) return;
                final dir = signal.scrollDelta.dy > 0 ? -1 : 1;
                widget.onGainChanged(
                    idx,
                    (widget.gains[idx] + dir * 0.05)
                        .clamp(_kMinGain, _kMaxGain)
                        .toDouble());
              },
              child: Semantics(
                label: activeIndex != null
                    ? 'B${activeIndex + 1} '
                        '${widget.frequencies[activeIndex].round()} Hz '
                        '${widget.gains[activeIndex].toStringAsFixed(2)}'
                    : null,
                child: RawGestureDetector(
                  gestures: {
                    _CompNodePanRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                            _CompNodePanRecognizer>(
                      () => _CompNodePanRecognizer(
                          hitNode: (pos) =>
                              compHitTestNode(pos - plotRect.topLeft,
                                  plotRect.size, widget.frequencies,
                                  widget.gains) !=
                              null),
                      (r) {
                        r.onStart = (d) => _onPanStart(d, plotRect);
                        r.onUpdate = (d) => _onPanUpdate(d, plotRect);
                        r.onEnd = (_) => _finishDrag();
                        r.onCancel = _finishDrag;
                      },
                    ),
                  },
                  child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            dragStartBehavior: DragStartBehavior.down,
            onTapDown: (details) {
              setState(() {
                _selectedIndex = compHitTestNode(
                  details.localPosition - plotRect.topLeft,
                  plotRect.size,
                  widget.frequencies,
                  widget.gains,
                );
              });
            },
            onDoubleTapDown: (details) => _onDoubleTapDown(details, plotRect),
            onDoubleTap: _onDoubleTap,
            onDoubleTapCancel: _onDoubleTapCancel,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fromRect(
                  rect: plotRect,
                  child: CustomPaint(
                    painter: _CompBandPainter(
                      palette: palette,
                      frequencies: widget.frequencies,
                      gains: widget.gains,
                      activeIndex: activeIndex,
                    ),
                  ),
                ),
                ..._axisLabels(palette, size, plotRect),
                if (_undoFreqs != null)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Material(
                      color: palette.panelRaised,
                      borderRadius: BorderRadius.circular(AuraRadius.xs),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AuraRadius.xs),
                        onTap: () {
                          final f = _undoFreqs!;
                          final g = _undoGains!;
                          for (var i = 0; i < f.length; i++) {
                            widget.onFrequencyChanged(i, f[i]);
                            widget.onGainChanged(i, g[i]);
                          }
                          setState(() {
                            _undoFreqs = null;
                            _undoGains = null;
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.undo_rounded,
                                  size: 14, color: palette.accent),
                              const SizedBox(width: 4),
                              Text(AppLocalizations.of(context)?.fxUndo ?? 'Undo',
                                  style: monoOf(palette,
                                      size: 11, color: palette.text)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (activeIndex != null && size.width > 8 && size.height > 26)
                  _NodeReadout(
                    palette: palette,
                    index: activeIndex,
                    frequency: widget.frequencies[activeIndex],
                    gain: widget.gains[activeIndex],
                    size: size,
                    plotRect: plotRect,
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
}

List<Widget> _axisLabels(AuraPalette palette, Size size, Rect plotRect) {
  final style = monoOf(
    palette,
    size: 9,
    color: palette.textDim.withValues(alpha: 0.78),
  );
  final maxTop = math.max(0.0, size.height - _kAxisLabelHeight);
  final frequencyTop = (plotRect.bottom + _kAxisLabelGap)
      .clamp(0.0, maxTop)
      .toDouble();
  final ticks = _frequencyTicks(plotRect.width);

  return [
    for (var i = 0; i < ticks.length; i++)
      if (i == 0)
        Positioned(
          left: plotRect.left,
          top: frequencyTop,
          child: IgnorePointer(child: Text(ticks[i].$2, style: style)),
        )
      else if (i == ticks.length - 1)
        Positioned(
          right: size.width - plotRect.right,
          top: frequencyTop,
          child: IgnorePointer(child: Text(ticks[i].$2, style: style)),
        )
      else if (i == ticks.length - 2 && plotRect.width >= 380)
        Positioned(
          right:
              size.width -
              (plotRect.left + compFreqToX(ticks[i].$1, plotRect.width)),
          top: frequencyTop,
          child: IgnorePointer(child: Text(ticks[i].$2, style: style)),
        )
      else
        Positioned(
          left: plotRect.left + compFreqToX(ticks[i].$1, plotRect.width),
          top: frequencyTop,
          child: FractionalTranslation(
            translation: const Offset(-0.5, 0),
            child: IgnorePointer(child: Text(ticks[i].$2, style: style)),
          ),
        ),
    // 纵轴系数标签：宽/窄屏统一一位小数（用户裁定 2026-12-04）。
    for (final entry in const [(1.2, '+1.2'), (0.0, '0.0'), (-1.2, '-1.2')])
      Positioned(
        left: plotRect.right + _kAxisLabelGap,
        top:
            (plotRect.top +
                    compGainToY(entry.$1, plotRect.height) -
                    _kAxisLabelHeight / 2)
                .clamp(0.0, maxTop)
                .toDouble(),
        child: IgnorePointer(child: Text(entry.$2, style: style)),
      ),
  ];
}

List<(double, String)> _frequencyTicks(double plotWidth) {
  const all = [
    (20.0, '20 Hz'),
    (100.0, '100 Hz'),
    (1000.0, '1 kHz'),
    (10000.0, '10 kHz'),
    (20000.0, '20 kHz'),
  ];
  if (plotWidth >= 620) return all;
  if (plotWidth >= 380) {
    return [all[0], all[1], all[2], all[4]];
  }
  if (plotWidth >= 200) return [all[0], all[2], all[4]];
  if (plotWidth >= 100) return [all[0], all[4]];
  return const [(20000.0, '20 kHz')];
}

class _NodeReadout extends StatelessWidget {
  final AuraPalette palette;
  final int index;
  final double frequency;
  final double gain;
  final Size size;
  final Rect plotRect;

  const _NodeReadout({
    required this.palette,
    required this.index,
    required this.frequency,
    required this.gain,
    required this.size,
    required this.plotRect,
  });

  @override
  Widget build(BuildContext context) {
    final width = math.min(190.0, size.width - 8);
    final node =
        plotRect.topLeft +
        Offset(
          compFreqToX(frequency, plotRect.width),
          compGainToY(gain, plotRect.height),
        );
    final left = (node.dx + 10).clamp(
      4.0,
      math.max(4.0, size.width - width - 4),
    );
    final preferredTop = node.dy < 36 ? node.dy + 12 : node.dy - 34;
    final top = preferredTop.clamp(4.0, math.max(4.0, size.height - 26));
    final frequencyLabel = frequency >= 1000
        ? '${(frequency / 1000).toStringAsFixed(1)} kHz'
        : '${frequency.round()} Hz';
    final gainLabel = '${gain >= 0 ? '+' : ''}${gain.toStringAsFixed(2)}';

    return Positioned(
      left: left.toDouble(),
      top: top.toDouble(),
      child: IgnorePointer(
        child: Container(
          width: width,
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: palette.panel.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: palette.hairline),
          ),
          child: Text(
            'B${index + 1} · $frequencyLabel · ${AppLocalizations.of(context)?.fxCompWeight ?? 'Weight'} $gainLabel',
            style: monoOf(palette, size: 10, color: palette.text),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

class _CompBandPainter extends CustomPainter {
  final AuraPalette palette;
  final List<double> frequencies;
  final List<double> gains;
  final int? activeIndex;

  _CompBandPainter({
    required this.palette,
    required List<double> frequencies,
    required List<double> gains,
    required this.activeIndex,
  }) : frequencies = List<double>.unmodifiable(frequencies),
       gains = List<double>.unmodifiable(gains);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    const radius = Radius.circular(8);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bounds, radius),
      Paint()..color = palette.panelRaised.withValues(alpha: 0.62),
    );

    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(bounds, radius));

    final minorGrid = Paint()
      ..color = palette.vizGrid.withValues(alpha: 0.42)
      ..strokeWidth = 0.7;
    for (final frequency in const [
      20.0,
      50.0,
      200.0,
      500.0,
      2000.0,
      5000.0,
      20000.0,
    ]) {
      final x = compFreqToX(frequency, size.width);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), minorGrid);
    }
    final majorGrid = Paint()
      ..color = palette.vizGrid.withValues(alpha: 0.78)
      ..strokeWidth = 0.9;
    for (final frequency in const [100.0, 1000.0, 10000.0]) {
      final x = compFreqToX(frequency, size.width);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), majorGrid);
    }
    for (final gain in const [-1.2, -0.6, 0.6, 1.2]) {
      final y = compGainToY(gain, size.height);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), minorGrid);
    }
    final zeroY = compGainToY(0, size.height);
    canvas.drawLine(
      Offset(0, zeroY),
      Offset(size.width, zeroY),
      Paint()
        ..color = palette.textDim.withValues(alpha: 0.52)
        ..strokeWidth = 1.2,
    );

    final points = <Offset>[
      for (var i = 0; i < math.min(frequencies.length, gains.length); i++)
        _compNodeOffset(i, frequencies, gains, size),
    ];
    if (points.length > 1) {
      final curve = Path()..moveTo(points.first.dx, points.first.dy);
      for (var i = 1; i < points.length; i++) {
        final start = points[i - 1];
        final end = points[i];
        final middleX = (start.dx + end.dx) / 2;
        curve.cubicTo(middleX, start.dy, middleX, end.dy, end.dx, end.dy);
      }
      final fill = Path.from(curve)
        ..lineTo(points.last.dx, zeroY)
        ..lineTo(points.first.dx, zeroY)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              palette.accent.withValues(alpha: 0.02),
              palette.accent.withValues(alpha: 0.11),
            ],
          ).createShader(bounds),
      );
      canvas.drawPath(
        curve,
        Paint()
          ..color = palette.accent.withValues(alpha: 0.82)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    canvas.restore();

    for (var i = 0; i < points.length; i++) {
      final active = i == activeIndex;
      if (active) {
        canvas.drawCircle(
          points[i],
          11,
          Paint()..color = palette.accent.withValues(alpha: 0.06),
        );
        canvas.drawCircle(
          points[i],
          7.5,
          Paint()..color = palette.accent.withValues(alpha: 0.13),
        );
      }
      final nodeRadius = active ? 5.0 : 4.0;
      canvas.drawCircle(
        points[i],
        nodeRadius,
        Paint()..color = active ? palette.accent2 : palette.accent,
      );
      canvas.drawCircle(
        points[i],
        nodeRadius,
        Paint()
          ..color = palette.bg
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      canvas.drawCircle(
        points[i],
        active ? 2.0 : 1.6,
        Paint()..color = palette.bg.withValues(alpha: 0.96),
      );
    }

    canvas.drawRRect(
      RRect.fromRectAndRadius(bounds, radius),
      Paint()
        ..color = palette.hairline.withValues(alpha: 0.8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _CompBandPainter oldDelegate) {
    return oldDelegate.palette != palette ||
        oldDelegate.activeIndex != activeIndex ||
        !listEquals(oldDelegate.frequencies, frequencies) ||
        !listEquals(oldDelegate.gains, gains);
  }
}
