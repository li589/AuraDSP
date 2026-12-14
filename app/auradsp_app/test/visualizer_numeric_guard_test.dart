import 'package:auradsp_app/features/visualizer/controllers/cava_feature_engine.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_themes.dart';
import 'package:auradsp_app/features/visualizer/controllers/peak_physics_engine.dart';
import 'package:auradsp_app/features/visualizer/controllers/waveform_synthesizer.dart';
import 'package:auradsp_app/features/visualizer/styles/style_tornado.dart';
import 'dart:ui' as ui;

import 'package:auradsp_app/features/visualizer/styles/style_fluid.dart';
import 'package:auradsp_app/features/visualizer/styles/style_spectrum_bars.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('APP2-107 三频按比例取样，64 段 treble 取高段', () {
    final bands = List<double>.filled(64, 0.0);
    bands[57] = 0.9; // 28/31 比例位置：28/31*63=56.9，四舍五入取 57
    final t = triBandEnergy(bands);
    expect(t.treble, closeTo(0.3, 1e-9));
    expect(t.bass, 0.0);
    final bands32 = List<double>.filled(32, 0.0)..[28] = 0.9;
    expect(triBandEnergy(bands32).treble, closeTo(0.3, 1e-9));
  });

  test('APP2-104 NaN 输入不毒化 CAVA/Peak/Waveform', () {
    final cava = CavaFeatureEngine();
    cava.process(List.filled(32, double.nan));
    final out = cava.process(List.filled(32, 0.5));
    expect(out.every((v) => v.isFinite), isTrue);

    final peak = PeakPhysicsEngine();
    peak.update(List.filled(32, double.nan));
    final peaks = peak.update(List.filled(32, 0.5));
    expect(peaks.every((v) => v.isFinite), isTrue);

    final wave = WaveformSynthesizer();
    wave.update(List.filled(32, double.nan),
        levelLDbfs: double.nan, levelRDbfs: double.infinity);
    wave.update(List.filled(32, 0.5), levelLDbfs: -6, levelRDbfs: -6);
    expect(wave.waveL.every((v) => v.isFinite), isTrue);
  });

  test('APP2-102 色相取模不饱和', () {
    expect(tornadoHueIndex(0.0), 0);
    expect(tornadoHueIndex(1.0), 0);
    expect(tornadoHueIndex(2.5), tornadoHueIndex(0.5));
    expect(tornadoHueIndex(double.nan), 0);
  });

  test('APP2-131 bloom=1 流体与空 bands 频谱柱 paint 不抛', () {
    const palette = VisualizerPalette(
      primary: Color(0xFF00E5FF),
      secondary: Color(0xFFFF007F),
      peak: Color(0xFFFFFFFF),
      grid: Color(0x1A00E5FF),
      glow: Color(0x8000E5FF),
      gradient: [Color(0xFF0055FF), Color(0xFF00E5FF)],
    );
    void paintIt(CustomPainter painter) {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), const Size(320, 180));
      recorder.endRecording().dispose();
    }

    paintIt(
      FluidDynamicsPainter(
        bands: const [],
        palette: palette,
        bloom: 1.0,
        animationTime: 0,
      ),
    );
    paintIt(
      SpectrumBarsPainter(
        bands: const [],
        peaks: const [],
        palette: palette,
        showGrid: true,
        showPeaks: true,
        bloom: 1.0,
      ),
    );
  });
}
