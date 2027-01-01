// fold51_test.dart — Phase 2 5.1 混缩回归：解码层 Dolby fold 系数。
// 声道序 WAVE 标准：5.1 = L R C LFE LS RS；4ch = L R LS RS；3ch = L R C。
//
// TST2-50：旧用例六声道同值/对称取值，C/LS/RS 互换与左右镜像在
// 期望值上不可见，容差 0.002 约为 16-bit 量化步长（1/32768）的
// 65 倍。现改为逐声道冲激（单声道 0.5、其余 0）直接解出每声道
// 到 L/R 的系数 + 互异值混合帧；输入取小 dyadic 分数，写入
// round(v*32768) 与解码 /32768 互逆，逐值精确，容差收到
// float32 量级。（*32767 对 0.625 不精确：20479.375→20479，
// 差 1/32768，曾致 stereo 用例红。）
// 临时文件走唯一目录并在 tearDownAll 清理（并行跑不串扰）。
import 'dart:io';
import 'dart:typed_data';

import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:flutter_test/flutter_test.dart';

const double _kC = 0.70710678; // 生产 audio_wav.dart 的 fold 系数
const double _tol = 1e-6;

final List<Directory> _tempDirs = <Directory>[];

String _writeWav(int ch, List<List<double>> frames) {
  final n = frames.length;
  final data = BytesBuilder();
  for (final fr in frames) {
    for (var c = 0; c < ch; c++) {
      final v =
          (fr[c].clamp(-1.0, 1.0) * 32768).round().clamp(-32768, 32767);
      data.add([(v & 0xFF), ((v >> 8) & 0xFF)]);
    }
  }
  final raw = data.toBytes();
  final h = BytesBuilder();
  void u32(int v) => h.add([
        v & 0xFF,
        ((v >> 8) & 0xFF),
        ((v >> 16) & 0xFF),
        ((v >> 24) & 0xFF)
      ]);
  void u16(int v) => h.add([v & 0xFF, ((v >> 8) & 0xFF)]);
  h.add('RIFF'.codeUnits);
  u32(36 + raw.length);
  h.add('WAVE'.codeUnits);
  h.add('fmt '.codeUnits);
  u32(16);
  u16(1);
  u16(ch);
  u32(48000);
  u32(48000 * ch * 2);
  u16(ch * 2);
  u16(16);
  h.add('data'.codeUnits);
  u32(raw.length);
  final all = BytesBuilder()
    ..add(h.toBytes())
    ..add(raw);
  final dir = Directory.systemTemp.createTempSync('fold51_');
  _tempDirs.add(dir);
  final f = File('${dir.path}${Platform.pathSeparator}fold51_${ch}ch_${n}f.wav');
  f.writeAsBytesSync(all.toBytes());
  return f.path;
}

/// 单声道冲激帧组：第 i 帧只有声道 i 为 0.5，其余为 0。
List<List<double>> _impulses(int ch) => List<List<double>>.generate(
      ch,
      (i) => List<double>.generate(ch, (c) => c == i ? 0.5 : 0.0),
    );

void main() {
  tearDownAll(() {
    for (final dir in _tempDirs) {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('5.1 fold: per-channel impulse coefficients (L R C LFE LS RS)', () {
    final d = decodeWavFile(_writeWav(6, _impulses(6)))!;
    // 每帧 [Lout, Rout]：L→(1,0) R→(0,1) C→(k,k) LFE→丢弃(0,0)
    // LS→(k,0) RS→(0,k)。第 9 轮 owner 裁定 LFE 不混入 L/R（2ch 下
    // LFE 段静音不亮灯），与 engine/chain/channel_map.h 同口径。
    const expected = <List<double>>[
      [0.5, 0.0],
      [0.0, 0.5],
      [0.5 * _kC, 0.5 * _kC],
      [0.0, 0.0],
      [0.5 * _kC, 0.0],
      [0.0, 0.5 * _kC],
    ];
    for (var i = 0; i < 6; i++) {
      expect(d.data[i * 2], closeTo(expected[i][0], _tol),
          reason: '声道 $i 到 L 的系数');
      expect(d.data[i * 2 + 1], closeTo(expected[i][1], _tol),
          reason: '声道 $i 到 R 的系数');
    }
  });

  test('5.1 fold: distinct mixed frame (LFE discarded)', () {
    // 六声道互异（含符号）：L .125 R -.375 C .25 LFE -.5 LS .375 RS -.125
    // LFE -.5 不参与折叠（否则 L/R 各被拉低 .25）。
    final d = decodeWavFile(_writeWav(6, [
      [0.125, -0.375, 0.25, -0.5, 0.375, -0.125]
    ]))!;
    expect(
      d.data[0],
      closeTo(0.125 + 0.25 * _kC + 0.375 * _kC, _tol),
    );
    expect(
      d.data[1],
      closeTo(-0.375 + 0.25 * _kC - 0.125 * _kC, _tol),
    );
  });

  test('7.1 fold: per-channel impulse matches owner round-9 order', () {
    // 7.1 测试文件 2ch 折叠期望：FL→L、FR→R、C→L+R、LFE→静音、
    // SL→L、SR→R、BL→L、BR→R（每帧一个声道 0.5 冲激）。
    final d = decodeWavFile(_writeWav(8, _impulses(8)))!;
    const expected = <List<double>>[
      [0.5, 0.0],
      [0.0, 0.5],
      [0.5 * _kC, 0.5 * _kC],
      [0.0, 0.0],
      [0.5 * _kC, 0.0],
      [0.0, 0.5 * _kC],
      [0.5 * _kC, 0.0],
      [0.0, 0.5 * _kC],
    ];
    for (var i = 0; i < 8; i++) {
      expect(d.data[i * 2], closeTo(expected[i][0], _tol),
          reason: '7.1 声道 $i 到 L');
      expect(d.data[i * 2 + 1], closeTo(expected[i][1], _tol),
          reason: '7.1 声道 $i 到 R');
    }
  });

  test('5ch fold: no LFE, surrounds shift forward (L R C LS RS)', () {
    final d = decodeWavFile(_writeWav(5, _impulses(5)))!;
    const expected = <List<double>>[
      [0.5, 0.0],
      [0.0, 0.5],
      [0.5 * _kC, 0.5 * _kC],
      [0.5 * _kC, 0.0], // LS 在下标 3，不得按 LFE 的 0.5 系数折
      [0.0, 0.5 * _kC],
    ];
    for (var i = 0; i < 5; i++) {
      expect(d.data[i * 2], closeTo(expected[i][0], _tol),
          reason: '5ch 声道 $i 到 L');
      expect(d.data[i * 2 + 1], closeTo(expected[i][1], _tol),
          reason: '5ch 声道 $i 到 R');
    }
  });

  test('quad/3ch/mono fold: per-channel impulse coefficients', () {
    var d = decodeWavFile(_writeWav(4, _impulses(4)))!;
    const quad = <List<double>>[
      [0.5, 0.0],
      [0.0, 0.5],
      [0.5 * _kC, 0.0], // LS 只进 L
      [0.0, 0.5 * _kC], // RS 只进 R
    ];
    for (var i = 0; i < 4; i++) {
      expect(d.data[i * 2], closeTo(quad[i][0], _tol), reason: 'quad $i→L');
      expect(d.data[i * 2 + 1], closeTo(quad[i][1], _tol),
          reason: 'quad $i→R');
    }
    d = decodeWavFile(_writeWav(3, [
      [0.375, -0.125, 0.25]
    ]))!;
    expect(d.data[0], closeTo(0.375 + 0.25 * _kC, _tol));
    expect(d.data[1], closeTo(-0.125 + 0.25 * _kC, _tol));
    d = decodeWavFile(_writeWav(1, [
      [-0.375]
    ]))!;
    expect(d.data[0], closeTo(-0.375, _tol));
    expect(d.data[1], closeTo(-0.375, _tol));
  });

  test('stereo passes through bit-near-identical', () {
    final d = decodeWavFile(_writeWav(2, [
      [0.375, -0.625]
    ]))!;
    expect(d.data[0], closeTo(0.375, _tol));
    expect(d.data[1], closeTo(-0.625, _tol));
  });

  test('raw decode preserves channels for passthrough', () {
    const frame = [0.125, -0.25, 0.375, -0.5, 0.0625, -0.1875];
    final p = _writeWav(6, [frame]);
    final folded = decodeWavFile(p)!;
    expect(folded.channels, 6);
    final raw = decodeWavFile(p, fold: false)!;
    expect(raw.channels, 6);
    expect(raw.data.length, 6);
    for (var i = 0; i < 6; i++) {
      expect(raw.data[i], closeTo(frame[i], _tol), reason: 'raw 声道 $i');
    }
  });

  test('fillRaw is bit-exact at unity ratio', () {
    final frames = [
      [0.125, -0.25, 0.375, -0.5, 0.0625, -0.1875],
      [0.5, -0.375, 0.25, -0.125, 0.1875, -0.0625],
      [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    ];
    final p = _writeWav(6, frames);
    final raw = decodeWavFile(p, fold: false)!;
    final src = FileSource(Float32List(0), 48000,
        raw: raw.data, rawCh: 6)
      ..fileCh = 6;
    final out = Float32List(2 * 6);
    src.fillRaw(out, 2, 48000);
    // 与 fill() 同口径：_pos 到 total-1 即回绕（末帧跳过不断尾）。
    for (var i = 0; i < 12; i++) {
      expect(out[i], closeTo(raw.data[i], 1e-6));
    }
  });
}
