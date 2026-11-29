import 'dart:math' as math;

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/compressor_ui_contract.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

const _kMinFrequency = 20.0;
const _kMaxFrequency = 20000.0;
const _kMinGain = -1.2;
const _kMaxGain = 1.2;
const _kHitRadius = 16.0;
const _kFrequencyGap = 1.0;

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

/// Returns the nearest node within 16 logical pixels, or null for empty space.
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
    final node = Offset(
      compFreqToX(frequencies[i], size.width),
      compGainToY(gains[i], size.height),
    );
    final distance = (position - node).distance;
    if (distance <= _kHitRadius && distance < nearestDistance) {
      nearest = i;
      nearestDistance = distance;
    }
  }
  return nearest;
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
  Offset? _lastDragPosition;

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

  void _onPanStart(DragStartDetails details, Size size) {
    final index = compHitTestNode(
      details.localPosition,
      size,
      widget.frequencies,
      widget.gains,
    );
    setState(() {
      _draggedIndex = index;
      if (index != null) _selectedIndex = index;
      _lastDragPosition = details.localPosition;
    });
  }

  void _onPanUpdate(DragUpdateDetails details, Size size) {
    final index = _draggedIndex;
    if (index == null) return;
    final previous = _lastDragPosition ?? details.localPosition;
    final position = details.localPosition;

    if (position.dy != previous.dy) {
      widget.onGainChanged(index, compYToGain(position.dy, size.height));
    }
    if (widget.freeFrequency && position.dx != previous.dx) {
      final frequency = compXToFreq(position.dx, size.width);
      widget.onFrequencyChanged(index, _clampFrequency(index, frequency));
    }
    _lastDragPosition = position;
    setState(() {});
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

        return MouseRegion(
          cursor: _hoveredIndex == null
              ? SystemMouseCursors.basic
              : SystemMouseCursors.grab,
          onHover: (event) {
            final index = compHitTestNode(
              event.localPosition,
              size,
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
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            dragStartBehavior: DragStartBehavior.down,
            onTapDown: (details) {
              setState(() {
                _selectedIndex = compHitTestNode(
                  details.localPosition,
                  size,
                  widget.frequencies,
                  widget.gains,
                );
              });
            },
            onPanStart: (details) => _onPanStart(details, size),
            onPanUpdate: (details) => _onPanUpdate(details, size),
            onPanEnd: (_) => _finishDrag(),
            onPanCancel: _finishDrag,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  painter: _CompBandPainter(
                    palette: palette,
                    frequencies: widget.frequencies,
                    gains: widget.gains,
                    activeIndex: activeIndex,
                  ),
                ),
                if (activeIndex != null && size.width > 8 && size.height > 26)
                  _NodeReadout(
                    palette: palette,
                    index: activeIndex,
                    frequency: widget.frequencies[activeIndex],
                    gain: widget.gains[activeIndex],
                    size: size,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _NodeReadout extends StatelessWidget {
  final AuraPalette palette;
  final int index;
  final double frequency;
  final double gain;
  final Size size;

  const _NodeReadout({
    required this.palette,
    required this.index,
    required this.frequency,
    required this.gain,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final width = math.min(190.0, size.width - 8);
    final nodeX = compFreqToX(frequency, size.width);
    final nodeY = compGainToY(gain, size.height);
    final left = (nodeX + 10).clamp(4.0, math.max(4.0, size.width - width - 4));
    final preferredTop = nodeY < 36 ? nodeY + 12 : nodeY - 34;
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
            'B${index + 1} · $frequencyLabel · $gainLabel',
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
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = palette.panelRaised.withValues(alpha: 0.65),
    );

    final gridPaint = Paint()
      ..color = palette.vizGrid
      ..strokeWidth = 1;
    for (final frequency in const [
      20.0,
      50.0,
      100.0,
      200.0,
      500.0,
      1000.0,
      2000.0,
      5000.0,
      10000.0,
      20000.0,
    ]) {
      final x = compFreqToX(frequency, size.width);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (final gain in const [-1.2, -0.6, 0.0, 0.6, 1.2]) {
      final y = compGainToY(gain, size.height);
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        gain == 0
            ? (Paint()
                ..color = palette.textDim.withValues(alpha: 0.45)
                ..strokeWidth = 1.2)
            : gridPaint,
      );
    }

    final points = <Offset>[
      for (var i = 0; i < math.min(frequencies.length, gains.length); i++)
        Offset(
          compFreqToX(frequencies[i], size.width),
          compGainToY(gains[i], size.height),
        ),
    ];
    if (points.length > 1) {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = palette.accent.withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    for (var i = 0; i < points.length; i++) {
      final active = i == activeIndex;
      canvas.drawCircle(
        points[i],
        active ? 6 : 4.5,
        Paint()..color = active ? palette.accent2 : palette.accent,
      );
      canvas.drawCircle(
        points[i],
        active ? 6 : 4.5,
        Paint()
          ..color = palette.bg
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    _drawAxisLabels(canvas, size);
  }

  void _drawAxisLabels(Canvas canvas, Size size) {
    for (final entry in const [
      (20.0, '20 Hz', false),
      (100.0, '100 Hz', true),
      (1000.0, '1 kHz', true),
      (10000.0, '10 kHz', true),
      (20000.0, '20 kHz', false),
    ]) {
      final painter = _labelPainter(entry.$2, palette.textDim);
      final x = compFreqToX(entry.$1, size.width);
      final left = entry.$3 ? x + 4 : x - painter.width - 4;
      painter.paint(canvas, Offset(left, size.height - 14));
    }
    for (final entry in const [
      (1.2, '+1.20'),
      (0.0, '0.00'),
      (-1.2, '-1.20'),
    ]) {
      final painter = _labelPainter(entry.$2, palette.textDim);
      final y = compGainToY(entry.$1, size.height);
      painter.paint(
        canvas,
        Offset(
          size.width - painter.width - 4,
          (y - 6).clamp(0, size.height - 12),
        ),
      );
    }
  }

  TextPainter _labelPainter(String text, Color color) => TextPainter(
    text: TextSpan(
      text: text,
      style: monoOf(palette, size: 9, color: color.withValues(alpha: 0.7)),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  bool shouldRepaint(covariant _CompBandPainter oldDelegate) {
    return oldDelegate.palette != palette ||
        oldDelegate.activeIndex != activeIndex ||
        !listEquals(oldDelegate.frequencies, frequencies) ||
        !listEquals(oldDelegate.gains, gains);
  }
}
