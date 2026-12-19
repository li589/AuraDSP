// hrtf_profile_test.dart — 用户 HRIR 目录解析/持久化契约（Phase 2）
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:auradsp_app/core/hrtf_profile.dart';
import 'package:flutter_test/flutter_test.dart';

/// 生成最小的 16-bit PCM WAV（单/双声道）。
Uint8List _wav({
  required int sampleRate,
  required int channels,
  required List<double> samples,
}) {
  final bytes = Uint8List(44 + samples.length * 2);
  final bd = ByteData.sublistView(bytes);
  void fourcc(int off, String s) {
    for (var i = 0; i < 4; i++) {
      bd.setUint8(off + i, s.codeUnitAt(i));
    }
  }

  fourcc(0, 'RIFF');
  bd.setUint32(4, bytes.length - 8, Endian.little);
  fourcc(8, 'WAVE');
  fourcc(12, 'fmt ');
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little); // PCM
  bd.setUint16(22, channels, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * channels * 2, Endian.little);
  bd.setUint16(32, channels * 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  fourcc(36, 'data');
  bd.setUint32(40, samples.length * 2, Endian.little);
  for (var i = 0; i < samples.length; ++i) {
    bd.setInt16(44 + i * 2, (samples[i] * 32767).round(), Endian.little);
  }
  return bytes;
}

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('hrtf_test_');
  });
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('manifest + stereo WAV 解析', () async {
    File('${dir.path}/both.wav').writeAsBytesSync(_wav(
      sampleRate: 48000,
      channels: 2,
      samples: [0.1, -0.1, 0.2, -0.2],
    ));
    File('${dir.path}/manifest.json').writeAsStringSync('''
{"version":1,"name":"Test HRIR","taps":8,"directions":[
  {"az":0,"el":0,"file":"both.wav"}
]}''');
    final p = await HrtfProfile.loadDirectory(dir.path);
    expect(p.name, 'Test HRIR');
    expect(p.sampleRate, 48000);
    expect(p.taps, 8);
    expect(p.count, 1);
    expect(p.left[0], closeTo(0.1, 1e-4));
    expect(p.left[1], closeTo(0.2, 1e-4));
    expect(p.right[0], closeTo(-0.1, 1e-4));
    expect(p.right[1], closeTo(-0.2, 1e-4));
    // 不足 taps 的部分补零
    expect(p.left[7], 0.0);
  });

  test('left/right 单声道分文件 + 方向角度', () async {
    File('${dir.path}/l.wav').writeAsBytesSync(_wav(
      sampleRate: 44100,
      channels: 1,
      samples: [0.5, 0.0],
    ));
    File('${dir.path}/r.wav').writeAsBytesSync(_wav(
      sampleRate: 44100,
      channels: 1,
      samples: [0.0, 0.5],
    ));
    File('${dir.path}/manifest.json').writeAsStringSync('''
{"version":1,"name":"LR","directions":[
  {"az":-90,"el":10,"left":"l.wav","right":"r.wav"}
]}''');
    final p = await HrtfProfile.loadDirectory(dir.path);
    expect(p.dirs[0], -90);
    expect(p.dirs[1], 10);
    expect(p.left[0], closeTo(0.5, 1e-4));
    expect(p.right[1], closeTo(0.5, 1e-4));
  });

  test('AHR1 字节往返', () async {
    final p = HrtfProfile(
      name: 'x',
      sampleRate: 48000,
      taps: 8,
      dirs: Float32List.fromList([0, 0, 90, 20]),
      left: Float32List(16),
      right: Float32List(16),
    );
    p.left[3] = 0.25;
    final back = HrtfProfile.fromBytes(p.toBytes());
    expect(back.count, 2);
    expect(back.taps, 8);
    expect(back.sampleRate, 48000);
    expect(back.left[3], 0.25);
  });

  test('拒绝缺 manifest / 采样率不一致 / 越界角度', () async {
    expect(
        () => HrtfProfile.loadDirectory(dir.path),
        throwsA(isA<HrtfProfileException>()));
    File('${dir.path}/l.wav').writeAsBytesSync(_wav(
        sampleRate: 44100, channels: 1, samples: [1.0]));
    File('${dir.path}/r.wav').writeAsBytesSync(_wav(
        sampleRate: 48000, channels: 1, samples: [1.0]));
    File('${dir.path}/manifest.json').writeAsStringSync('''
{"version":1,"directions":[
  {"az":0,"el":0,"left":"l.wav","right":"r.wav"}
]}''');
    expect(
        () => HrtfProfile.loadDirectory(dir.path),
        throwsA(isA<HrtfProfileException>()));
  });

  test('manifest 路径不得越出 HRIR 包（文件真实存在也必须拒绝）', () async {
    final outside = Directory.systemTemp.createTempSync('hrtf_out_');
    addTearDown(() {
      try {
        outside.deleteSync(recursive: true);
      } catch (_) {}
    });
    File('${outside.path}/outside.wav').writeAsBytesSync(_wav(
      sampleRate: 48000,
      channels: 2,
      samples: [0.1, -0.1, 0.2, -0.2],
    ));
    final sibling =
        outside.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final badPaths = <String>[
      '${outside.path}${Platform.pathSeparator}outside.wav', // 绝对路径
      '../$sibling/outside.wav', // 相对越界（修复前会被真实读入）
      r'C:\Windows\outside.wav', // 盘符
      r'\\server\share\outside.wav', // UNC
    ];
    for (final bad in badPaths) {
      File('${dir.path}/manifest.json').writeAsStringSync(jsonEncode({
        'version': 1,
        'taps': 16,
        'directions': [
          {'az': 0, 'el': 0, 'file': bad},
        ],
      }));
      await expectLater(
          () => HrtfProfile.loadDirectory(dir.path),
          throwsA(isA<HrtfProfileException>()),
          reason: 'manifest 路径越界必须拒绝: $bad');
    }
  });

  test('拒绝超过 4 MiB 的 WAV（有效 WAV 头 + 超大 data）', () async {
    const int total = 4 * 1024 * 1024 + 1;
    final bytes = Uint8List(total);
    final bd = ByteData.sublistView(bytes);
    void fourcc(int off, String s) {
      for (var i = 0; i < 4; i++) {
        bd.setUint8(off + i, s.codeUnitAt(i));
      }
    }

    fourcc(0, 'RIFF');
    bd.setUint32(4, total - 8, Endian.little);
    fourcc(8, 'WAVE');
    fourcc(12, 'fmt ');
    bd.setUint32(16, 16, Endian.little);
    bd.setUint16(20, 1, Endian.little); // PCM
    bd.setUint16(22, 2, Endian.little); // stereo
    bd.setUint32(24, 48000, Endian.little);
    bd.setUint32(28, 48000 * 2 * 2, Endian.little);
    bd.setUint16(32, 4, Endian.little);
    bd.setUint16(34, 16, Endian.little);
    fourcc(36, 'data');
    bd.setUint32(40, total - 44, Endian.little);
    File('${dir.path}/big.wav').writeAsBytesSync(bytes);
    File('${dir.path}/manifest.json').writeAsStringSync(jsonEncode({
      'version': 1,
      'taps': 128,
      'directions': [
        {'az': 0, 'el': 0, 'file': 'big.wav'},
      ],
    }));
    await expectLater(
        () => HrtfProfile.loadDirectory(dir.path),
        throwsA(isA<HrtfProfileException>().having(
            (e) => e.message, 'message', contains('过大'))));
  });

  test('超过 maxTaps 的 WAV 只取前 128 帧', () async {
    final samples = List<double>.filled(400, 0.0); // 200 帧立体声
    samples[0] = 0.5;
    samples[1] = -0.5;
    File('${dir.path}/long.wav').writeAsBytesSync(_wav(
      sampleRate: 48000,
      channels: 2,
      samples: samples,
    ));
    File('${dir.path}/manifest.json').writeAsStringSync(jsonEncode({
      'version': 1,
      'directions': [
        {'az': 0, 'el': 0, 'file': 'long.wav'},
      ],
    }));
    final p = await HrtfProfile.loadDirectory(dir.path);
    expect(p.taps, HrtfProfile.maxTaps);
    expect(p.left.length, HrtfProfile.maxTaps);
    expect(p.left[0], closeTo(0.5, 1e-4));
    expect(p.right[0], closeTo(-0.5, 1e-4));
  });

  test('拒绝无完整采样帧的 WAV（空 data 与不完整帧）', () async {
    final empty = _wav(sampleRate: 48000, channels: 2, samples: const []);
    final partial = Uint8List(empty.length + 1)
      ..setRange(0, empty.length, empty);
    final pbd = ByteData.sublistView(partial);
    pbd.setUint32(4, partial.length - 8, Endian.little);
    // 立体声 16-bit 一帧 4 字节，1 字节凑不成完整帧。
    pbd.setUint32(40, 1, Endian.little);
    for (final entry in {'empty.wav': empty, 'partial.wav': partial}.entries) {
      File('${dir.path}/${entry.key}').writeAsBytesSync(entry.value);
      File('${dir.path}/manifest.json').writeAsStringSync(jsonEncode({
        'version': 1,
        'directions': [
          {'az': 0, 'el': 0, 'file': entry.key},
        ],
      }));
      await expectLater(
          () => HrtfProfile.loadDirectory(dir.path),
          throwsA(isA<HrtfProfileException>().having(
              (e) => e.message, 'message', contains('无完整采样帧'))),
          reason: entry.key);
    }
  });

  test('默认 taps 取左右耳较长者，不截断右耳', () async {
    File('${dir.path}/l.wav').writeAsBytesSync(_wav(
      sampleRate: 48000,
      channels: 1,
      samples: [0.1, 0.2],
    ));
    final rightSamples = List<double>.filled(20, 0.0);
    rightSamples[19] = 0.5;
    File('${dir.path}/r.wav').writeAsBytesSync(_wav(
      sampleRate: 48000,
      channels: 1,
      samples: rightSamples,
    ));
    File('${dir.path}/manifest.json').writeAsStringSync(jsonEncode({
      'version': 1,
      'directions': [
        {'az': 0, 'el': 10, 'left': 'l.wav', 'right': 'r.wav'},
      ],
    }));
    final p = await HrtfProfile.loadDirectory(dir.path);
    expect(p.taps, 20,
        reason: '缺省 taps 必须由左右耳两者取长，不能只看左耳');
    expect(p.right[19], closeTo(0.5, 1e-4));
    expect(p.left[2], 0.0);
  });

  test('读取前拒绝超大 manifest.json', () async {
    File('${dir.path}/manifest.json').writeAsStringSync(jsonEncode({
      'version': 1,
      'name': 'x' * (64 * 1024),
      'directions': [],
    }));
    await expectLater(
        () => HrtfProfile.loadDirectory(dir.path),
        throwsA(isA<HrtfProfileException>().having(
            (e) => e.message, 'message', contains('manifest.json 过大'))));
  });
}
