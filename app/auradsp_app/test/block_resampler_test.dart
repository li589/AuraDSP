// block_resampler_test.dart — 引擎率≠设备率时的流式输出重采样。
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:auradsp_app/engine/isolate/block_resampler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('同率直通并保留样本', () {
    final r = BlockResampler();
    final src = Float32List.fromList([0.1, -0.2, 0.3, -0.4]);
    final dst = Float32List(4);
    final n = r.process(src, 2, 48000, 48000, 2, dst, 2);
    expect(n, 2);
    for (var i = 0; i < 4; i++) {
      expect(dst[i], closeTo(src[i], 1e-6));
    }
  });

  test('48k→44.1k 变块长跨块保持连续相位且常量信号不抖动', () {
    final r = BlockResampler();
    r.configure(48000, 44100);
    const ch = 2;
    final chunks = [512, 137, 1024, 480, 300];
    var totalIn = 0;
    var totalOut = 0;
    for (final devFrames in chunks) {
      final inFrames = r.inputFramesFor(devFrames, 48000, 44100);
      final src = Float32List(inFrames * ch);
      for (var i = 0; i < inFrames; i++) {
        src[i * ch] = 0.5;
        src[i * ch + 1] = -0.25;
      }
      final dst = Float32List(devFrames * ch);
      final n = r.process(src, inFrames, 48000, 44100, ch, dst, devFrames);
      expect(n, devFrames);
      for (var i = 0; i < n * ch; i++) {
        expect(dst[i], closeTo(i.isEven ? 0.5 : -0.25, 1e-5));
      }
      totalIn += inFrames;
      totalOut += n;
      expect(r.phase.abs(), lessThanOrEqualTo(0.5 + 1e-9));
    }
    final expectedRatio = 48000 / 44100;
    expect(totalIn / totalOut, closeTo(expectedRatio, 0.01));
  });

  test('48k→96k 升采样输出帧数正确且正弦连续', () {
    final r = BlockResampler();
    r.configure(48000, 96000);
    const ch = 1;
    var inIdx = 0;
    final out = <double>[];
    for (var b = 0; b < 20; b++) {
      final devFrames = 256;
      final inFrames = r.inputFramesFor(devFrames, 48000, 96000);
      final src = Float32List(inFrames);
      for (var i = 0; i < inFrames; i++) {
        src[i] = math.sin(2 * math.pi * 1000 * (inIdx + i) / 48000);
      }
      inIdx += inFrames;
      final dst = Float32List(devFrames);
      final n = r.process(src, inFrames, 48000, 96000, ch, dst, devFrames);
      expect(n, devFrames);
      for (var i = 0; i < n; i++) {
        out.add(dst[i]);
      }
    }
    expect(out.length, 20 * 256);
    for (var i = 1; i < out.length; i++) {
      expect((out[i] - out[i - 1]).abs(), lessThan(0.2));
    }
    expect(out.reduce(math.max), greaterThan(0.9));
    expect(out.reduce(math.min), lessThan(-0.9));
  });

  test('声道数变化不重置相位（同率切换 2ch→8ch）', () {
    final r = BlockResampler();
    r.configure(48000, 44100);
    final n1 = r.inputFramesFor(441, 48000, 44100);
    final src2 = Float32List(n1 * 2);
    final dst2 = Float32List(441 * 2);
    r.process(src2, n1, 48000, 44100, 2, dst2, 441);
    final phaseAfter2 = r.phase;
    final n8 = r.inputFramesFor(441, 48000, 44100);
    final src8 = Float32List(n8 * 8);
    final dst8 = Float32List(441 * 8);
    r.process(src8, n8, 48000, 44100, 8, dst8, 441);
    expect(r.phase.abs(), lessThanOrEqualTo(0.5 + 1e-9));
    expect((r.phase - phaseAfter2).abs(), lessThanOrEqualTo(1.0 + 1e-9));
  });
}
