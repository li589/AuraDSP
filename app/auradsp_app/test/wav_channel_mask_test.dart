// wav_channel_mask_test.dart — WAV 解码按 dwChannelMask 归一到引擎规范序。
//
// WAVE_FORMAT_EXTENSIBLE 的 7.1 Surround（0x63F）文件按 Windows 位序
// FL FR C LFE BL BR SL SR 存放，引擎规范序为 FL FR C LFE SL SR BL BR；
// 7ch（0x70F）BC 在 Windows 位序先于 SL/SR。raw 直通必须重排，否则
// 8 宽设备上 SL/SR 与 BL/BR 对调。普通 PCM（无掩码）保持既有规范序。
import 'dart:io';
import 'dart:typed_data';

import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:flutter_test/flutter_test.dart';

final List<Directory> _tempDirs = <Directory>[];

String _writeWav(
  int ch,
  int mask,
  List<List<double>> frames, {
  bool extensible = true,
}) {
  final data = BytesBuilder();
  for (final fr in frames) {
    for (var c = 0; c < ch; c++) {
      final v = (fr[c] * 32768).round().clamp(-32768, 32767);
      data.add([v & 0xFF, (v >> 8) & 0xFF]);
    }
  }
  final raw = data.toBytes();
  final h = BytesBuilder();
  void u16(int v) => h.add([v & 0xFF, (v >> 8) & 0xFF]);
  void u32(int v) => h.add([
        v & 0xFF,
        (v >> 8) & 0xFF,
        (v >> 16) & 0xFF,
        (v >> 24) & 0xFF,
      ]);
  h.add('RIFF'.codeUnits);
  u32(4 + 8 + (extensible ? 40 : 16) + 8 + raw.length);
  h.add('WAVE'.codeUnits);
  h.add('fmt '.codeUnits);
  u32(extensible ? 40 : 16);
  u16(extensible ? 0xFFFE : 1);
  u16(ch);
  u32(48000);
  u32(48000 * ch * 2);
  u16(ch * 2);
  u16(16);
  if (extensible) {
    u16(22);
    u16(16);
    u32(mask);
    const pcmGuid = [
      0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
      0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71,
    ];
    h.add(pcmGuid);
  }
  h.add('data'.codeUnits);
  u32(raw.length);
  final all = BytesBuilder()
    ..add(h.toBytes())
    ..add(raw);
  final dir = Directory.systemTemp.createTempSync('wavmask_');
  _tempDirs.add(dir);
  final f = File('${dir.path}${Platform.pathSeparator}mask_${ch}ch_$mask.wav');
  f.writeAsBytesSync(all.toBytes());
  return f.path;
}

void main() {
  tearDownAll(() {
    for (final dir in _tempDirs) {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('8ch 7.1 Surround (0x63F) raw 按规范序重排 SL/SR 与 BL/BR', () {
    final vals = List<double>.generate(8, (i) => (i + 1) / 16.0);
    final path = _writeWav(8, 0x63F, [vals]);
    final d = decodeWavFile(path, fold: false);
    expect(d, isNotNull);
    expect(d!.channels, 8);
    final want = [
      vals[0], vals[1], vals[2], vals[3],
      vals[6], vals[7], vals[4], vals[5],
    ];
    for (var c = 0; c < 8; c++) {
      expect(d.data[c], closeTo(want[c], 1e-6), reason: 'ch$c');
    }
  });

  test('7ch 6.1 (0x70F) raw 把 BC 从 Windows 第 5 位移到规范末位', () {
    final vals = List<double>.generate(7, (i) => (i + 1) / 16.0);
    final path = _writeWav(7, 0x70F, [vals]);
    final d = decodeWavFile(path, fold: false);
    expect(d, isNotNull);
    expect(d!.channels, 7);
    final want = [
      vals[0], vals[1], vals[2], vals[3],
      vals[5], vals[6], vals[4],
    ];
    for (var c = 0; c < 7; c++) {
      expect(d.data[c], closeTo(want[c], 1e-6), reason: 'ch$c');
    }
  });

  test('6ch 5.1 back (0x3F) raw 保持规范序（槽 4/5 为环绕对）', () {
    final vals = List<double>.generate(6, (i) => (i + 1) / 16.0);
    final path = _writeWav(6, 0x3F, [vals]);
    final d = decodeWavFile(path, fold: false);
    expect(d, isNotNull);
    for (var c = 0; c < 6; c++) {
      expect(d!.data[c], closeTo(vals[c], 1e-6), reason: 'ch$c');
    }
  });

  test('普通 PCM 6ch（无掩码）保持既有 L R C LFE LS RS 顺序', () {
    final vals = List<double>.generate(6, (i) => (i + 1) / 16.0);
    final path = _writeWav(6, 0, [vals], extensible: false);
    final d = decodeWavFile(path, fold: false);
    expect(d, isNotNull);
    for (var c = 0; c < 6; c++) {
      expect(d!.data[c], closeTo(vals[c], 1e-6), reason: 'ch$c');
    }
  });
}
