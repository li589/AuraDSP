// linux_channel_map_test.dart — APP1-74 Linux Pulse/ALSA 声道散射/下混表。
import 'dart:io';
import 'dart:typed_data';

import 'package:auradsp_app/engine/audio_out/linux_channel_map.dart';
import 'package:flutter_test/flutter_test.dart';

const double k = 0.70710678;

Float32List _frame(List<double> values) => Float32List.fromList(values);

Float32List _apply(int srcCh, int dstCh, List<double> src,
    {bool alsaDeviceOrder = false}) {
  final out = Float32List(dstCh);
  LinuxChannelPlan.forWidths(srcCh, dstCh, alsaDeviceOrder: alsaDeviceOrder)
      .writeFloat(_frame(src), 0, out, 0, 1);
  return out;
}

void main() {
  group('LinuxChannelPlan scatter (src < dst)', () {
    test('2 -> 6 places FL/FR at 0/1 and silences the rest', () {
      expect(_apply(2, 6, [1, 2]), equals([1, 2, 0, 0, 0, 0]));
    });

    test('4 -> 6 places BL/BR at stream positions 4/5', () {
      expect(_apply(4, 6, [1, 2, 3, 4]), equals([1, 2, 0, 0, 3, 4]));
    });

    test('4 -> 8 places BL/BR at stream positions 6/7', () {
      expect(_apply(4, 8, [1, 2, 3, 4]),
          equals([1, 2, 0, 0, 0, 0, 3, 4]));
    });

    test('6 -> 8 keeps 0..5 and silences 6/7', () {
      expect(_apply(6, 8, [1, 2, 3, 4, 5, 6]),
          equals([1, 2, 3, 4, 5, 6, 0, 0]));
    });
  });

  group('LinuxChannelPlan downmix (src > dst)', () {
    test('8 -> 6 folds BL/BR into SL/SR at -3 dB', () {
      final out = _apply(8, 6, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(out[0], 1);
      expect(out[1], 2);
      expect(out[2], 3);
      expect(out[3], 4);
      expect(out[4], closeTo(5 + 7 * k, 1e-6));
      expect(out[5], closeTo(6 + 8 * k, 1e-6));
    });

    test('8 -> 4 keeps BL/BR and folds SL/SR plus C into L/R', () {
      final out = _apply(8, 4, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(out[0], closeTo(1 + 3 * k, 1e-6));
      expect(out[1], closeTo(2 + 3 * k, 1e-6));
      expect(out[2], closeTo(7 + 5 * k, 1e-6));
      expect(out[3], closeTo(8 + 6 * k, 1e-6));
    });

    test('6 -> 4 maps SL/SR to BL/BR and folds C into L/R', () {
      final out = _apply(6, 4, [1, 2, 3, 4, 5, 6]);
      expect(out[0], closeTo(1 + 3 * k, 1e-6));
      expect(out[1], closeTo(2 + 3 * k, 1e-6));
      expect(out[2], 5);
      expect(out[3], 6);
    });

    test('8 -> 2 folds C/SL/SR/BL/BR into L/R', () {
      final out = _apply(8, 2, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(out[0], closeTo(1 + (3 + 5 + 7) * k, 1e-6));
      expect(out[1], closeTo(2 + (3 + 6 + 8) * k, 1e-6));
    });

    test('4 -> 2 folds BL/BR into L/R', () {
      final out = _apply(4, 2, [1, 2, 3, 4]);
      expect(out[0], closeTo(1 + 3 * k, 1e-6));
      expect(out[1], closeTo(2 + 4 * k, 1e-6));
    });
  });

  group('ALSA 8ch device order (FL FR C LFE BL BR SL SR)', () {
    test('equal width swaps SL/SR with BL/BR', () {
      expect(_apply(8, 8, [1, 2, 3, 4, 5, 6, 7, 8], alsaDeviceOrder: true),
          equals([1, 2, 3, 4, 7, 8, 5, 6]));
    });

    test('4 -> 8 places BL/BR at ALSA device 4/5', () {
      expect(_apply(4, 8, [1, 2, 3, 4], alsaDeviceOrder: true),
          equals([1, 2, 0, 0, 3, 4, 0, 0]));
    });

    test('6 -> 8 places SL/SR at ALSA device 6/7', () {
      expect(_apply(6, 8, [1, 2, 3, 4, 5, 6], alsaDeviceOrder: true),
          equals([1, 2, 3, 4, 0, 0, 5, 6]));
    });
  });

  test('Int16 path clamps and quantizes', () {
    final src = _frame([2.0, -2.0, 0.5, 0.0]);
    final dst = Int16List(4);
    LinuxChannelPlan.forWidths(4, 4).writeInt16(src, 0, dst, 0, 1);
    expect(dst, equals([32767, -32767, 16384, 0]));
  });

  test('Pulse/ALSA write paths route unequal widths through the shared plan',
      () {
    final pulse =
        File('lib/engine/audio_out/audio_out_linux.dart').readAsStringSync();
    final alsa =
        File('lib/engine/audio_out/audio_out_alsa.dart').readAsStringSync();
    expect(pulse, contains('LinuxChannelPlan.forWidths'));
    expect(pulse, contains('_planFor(srcCh, outCh).writeFloat'));
    expect(alsa, contains('LinuxChannelPlan.forWidths'));
    expect(alsa, contains('alsaDeviceOrder: true'));
  });
}
