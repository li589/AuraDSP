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

/// IEEE float32 WAV（format=3，bits=32）——NaN/Inf 采样只能由它携带。
Uint8List _wavF32({
  required int sampleRate,
  required int channels,
  required List<double> samples,
}) {
  final bytes = Uint8List(44 + samples.length * 4);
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
  bd.setUint16(20, 3, Endian.little); // IEEE float
  bd.setUint16(22, channels, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * channels * 4, Endian.little);
  bd.setUint16(32, channels * 4, Endian.little);
  bd.setUint16(34, 32, Endian.little);
  fourcc(36, 'data');
  bd.setUint32(40, samples.length * 4, Endian.little);
  for (var i = 0; i < samples.length; ++i) {
    bd.setFloat32(44 + i * 4, samples[i], Endian.little);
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

  void writeManifest(Object manifest) {
    File('${dir.path}/manifest.json').writeAsStringSync(jsonEncode(manifest));
  }

  /// 抛出 message 含 [sub] 的 HrtfProfileException（解析器的唯一合法失败形态）。
  Matcher hrirError(String sub) => throwsA(isA<HrtfProfileException>()
      .having((e) => e.message, 'message', contains(sub)));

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

  test('拒绝缺 manifest / left 与 right 采样率不一致（各自指出原因）', () async {
    await expectLater(
        () => HrtfProfile.loadDirectory(dir.path), hrirError('缺少 manifest.json'));
    File('${dir.path}/l.wav').writeAsBytesSync(_wav(
        sampleRate: 44100, channels: 1, samples: [1.0]));
    File('${dir.path}/r.wav').writeAsBytesSync(_wav(
        sampleRate: 48000, channels: 1, samples: [1.0]));
    File('${dir.path}/manifest.json').writeAsStringSync('''
{"version":1,"directions":[
  {"az":0,"el":0,"left":"l.wav","right":"r.wav"}
]}''');
    await expectLater(() => HrtfProfile.loadDirectory(dir.path),
        hrirError('directions[0] L/R 采样率不一致'));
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

  // 缺口#21（2026-12-20；批 C13 + D12/APP-22）：此前解析器的拒绝分支只有
  // 「路径越界 / 超大文件 / 无完整帧」有专项用例，角度越界、方向数、taps
  // 超限、非双声道、AHR1 截断等分支要么没测、要么只断言「抛了某种异常」。
  // 下面逐分支断言到 message，并用「合法输入全字段往返」钉住成功路径。
  group('解析器拒绝分支逐条钉住', () {
    late List<Map<String, Object>> oneBoth;

    setUp(() {
      File('${dir.path}/both.wav').writeAsBytesSync(_wav(
        sampleRate: 48000,
        channels: 2,
        samples: [0.1, -0.1, 0.2, -0.2],
      ));
      oneBoth = [
        {'az': 0, 'el': 0, 'file': 'both.wav'}
      ];
    });

    test('角度越界：上下界之外（含 ±Inf 字面量）都拒绝并指出第几项；边界值放行', () async {
      const bad = <String>[
        '"az":180.5,"el":0',
        '"az":-180.5,"el":0',
        '"az":0,"el":90.5',
        '"az":0,"el":-90.5',
        // jsonDecode 把 1e999 读成 double.infinity：区间比较必须把它挡住。
        '"az":1e999,"el":0',
        '"az":0,"el":-1e999',
      ];
      for (final entry in bad) {
        File('${dir.path}/manifest.json').writeAsStringSync(
            '{"version":1,"directions":[{"az":0,"el":0,"file":"both.wav"},'
            '{$entry,"file":"both.wav"}]}');
        await expectLater(() => HrtfProfile.loadDirectory(dir.path),
            hrirError('directions[1] 角度越界'),
            reason: entry);
      }
      writeManifest({
        'version': 1,
        'directions': [
          {'az': -180, 'el': -90, 'file': 'both.wav'},
          {'az': 180, 'el': 90, 'file': 'both.wav'},
        ],
      });
      final p = await HrtfProfile.loadDirectory(dir.path);
      expect(p.dirs, [-180.0, -90.0, 180.0, 90.0]);
    });

    test('方向数：33 项拒绝；恰好 32 项放行', () async {
      Map<String, Object> entry(int i) =>
          {'az': i * 10 - 160, 'el': 0, 'file': 'both.wav'};
      writeManifest({
        'version': 1,
        'directions': [for (var i = 0; i < 33; i++) entry(i)],
      });
      await expectLater(() => HrtfProfile.loadDirectory(dir.path),
          hrirError('方向数 33 超过上限 32'));
      writeManifest({
        'version': 1,
        'directions': [for (var i = 0; i < 32; i++) entry(i)],
      });
      final p = await HrtfProfile.loadDirectory(dir.path);
      expect(p.count, HrtfProfile.maxDirections);
      expect(p.dirs.length, HrtfProfile.maxDirections * 2);
    });

    test('taps：129 拒绝；Inf 字面量按非法 taps 拒绝而不是抛原生错误；不足补到 minTaps', () async {
      writeManifest({
        'version': 1,
        'taps': HrtfProfile.maxTaps + 1,
        'directions': oneBoth,
      });
      await expectLater(() => HrtfProfile.loadDirectory(dir.path),
          hrirError('taps 必须 ≤ 128'));
      // toInt() 对 Inf 抛的是 UnsupportedError——必须先被解析器自己的检查拦下。
      File('${dir.path}/manifest.json').writeAsStringSync(
          '{"version":1,"taps":1e999,"directions":[{"az":0,"el":0,'
          '"file":"both.wav"}]}');
      await expectLater(
          () => HrtfProfile.loadDirectory(dir.path), hrirError('taps 非法'));
      writeManifest({'version': 1, 'taps': 2, 'directions': oneBoth});
      final p = await HrtfProfile.loadDirectory(dir.path);
      expect(p.taps, HrtfProfile.minTaps);
    });

    test('file 指向单声道 WAV：拒绝（不拿首通道凑成双耳）', () async {
      File('${dir.path}/mono.wav').writeAsBytesSync(_wav(
          sampleRate: 48000, channels: 1, samples: [0.5, 0.5]));
      writeManifest({
        'version': 1,
        'directions': [
          {'az': 0, 'el': 0, 'file': 'mono.wav'}
        ],
      });
      await expectLater(() => HrtfProfile.loadDirectory(dir.path),
          hrirError('必须是双声道 WAV（L/R），当前 1ch'));
    });

    test('各方向之间采样率不一致：拒绝（即使每个方向自身 L/R 一致）', () async {
      File('${dir.path}/other.wav').writeAsBytesSync(_wav(
          sampleRate: 44100, channels: 2, samples: [0.1, -0.1]));
      writeManifest({
        'version': 1,
        'directions': [
          {'az': 0, 'el': 0, 'file': 'both.wav'},
          {'az': 90, 'el': 0, 'file': 'other.wav'},
        ],
      });
      await expectLater(() => HrtfProfile.loadDirectory(dir.path),
          hrirError('各方向 WAV 采样率必须一致（48000 vs 44100）'));
    });

    test('引用的 WAV 不存在：明确报「不存在」', () async {
      writeManifest({
        'version': 1,
        'directions': [
          {'az': 0, 'el': 0, 'file': 'nope.wav'}
        ],
      });
      await expectLater(
          () => HrtfProfile.loadDirectory(dir.path), hrirError('WAV 不存在'));
    });

    test('WAV 采样率越出引擎契约（<8k / >192k）：解析期拒绝；8k 与 192k 放行', () async {
      for (final rate in [0, 4000, 192001, 400000]) {
        File('${dir.path}/both.wav').writeAsBytesSync(_wav(
            sampleRate: rate, channels: 2, samples: [0.1, -0.1]));
        writeManifest({'version': 1, 'directions': oneBoth});
        await expectLater(() => HrtfProfile.loadDirectory(dir.path),
            hrirError('WAV 采样率非法'),
            reason: 'sampleRate=$rate 不得通过解析');
      }
      for (final rate in [8000, 192000]) {
        File('${dir.path}/both.wav').writeAsBytesSync(_wav(
            sampleRate: rate, channels: 2, samples: [0.1, -0.1]));
        final p = await HrtfProfile.loadDirectory(dir.path);
        expect(p.sampleRate, rate);
      }
    });

    test('float32 WAV 含 NaN/Inf 采样：拒绝；全有限的 float32 照常解析', () async {
      for (final v in [double.nan, double.infinity, double.negativeInfinity]) {
        File('${dir.path}/both.wav').writeAsBytesSync(_wavF32(
            sampleRate: 48000, channels: 2, samples: [0.1, 0.2, v, 0.3]));
        writeManifest({'version': 1, 'directions': oneBoth});
        await expectLater(() => HrtfProfile.loadDirectory(dir.path),
            hrirError('WAV 含非有限采样'),
            reason: 'sample=$v');
      }
      File('${dir.path}/both.wav').writeAsBytesSync(_wavF32(
          sampleRate: 48000, channels: 2, samples: [0.25, -0.5, 0.125, 0.0]));
      final p = await HrtfProfile.loadDirectory(dir.path);
      expect(p.left, [0.25, 0.125, 0, 0, 0, 0, 0, 0]);
      expect(p.right, [-0.5, 0, 0, 0, 0, 0, 0, 0]);
    });

    test('name 类型兜底：非字符串/空白 name 不抛 TypeError，回退 fallbackName 或默认名', () async {
      const badNames = <Object>[123, true, ['x'], {'a': 1}, '   ', ''];
      for (final bad in badNames) {
        writeManifest({'version': 1, 'name': bad, 'directions': oneBoth});
        final p =
            await HrtfProfile.loadDirectory(dir.path, fallbackName: 'FB');
        expect(p.name, 'FB', reason: 'name=$bad');
      }
      writeManifest({'version': 1, 'name': 123, 'directions': oneBoth});
      expect((await HrtfProfile.loadDirectory(dir.path)).name,
          'Imported HRIR');
      writeManifest({'version': 1, 'directions': oneBoth});
      expect((await HrtfProfile.loadDirectory(dir.path)).name,
          'Imported HRIR');
    });

    test('绝对路径 / UNC：访问文件系统之前就拒绝（目标不存在也报路径拒绝）', () async {
      final bad = <String>[
        if (Platform.isWindows)
          r'C:\auradsp_no_such_dir_zz\outside.wav'
        else
          '/auradsp_no_such_dir_zz/outside.wav',
        r'\\host.invalid\share\outside.wav',
      ];
      for (final path in bad) {
        writeManifest({
          'version': 1,
          'directions': [
            {'az': 0, 'el': 0, 'file': path}
          ],
        });
        // 若先去探了文件，「WAV 不存在」就会盖掉真正的拒绝原因；UNC 还会
        // 触发一次网络访问。两条拒绝文案都算对，只要不是读文件之后的错误。
        await expectLater(
            () => HrtfProfile.loadDirectory(dir.path),
            throwsA(isA<HrtfProfileException>().having((e) => e.message,
                'message', anyOf(contains('HRIR 包内'), contains('越出 HRIR 目录')))),
            reason: path);
      }
    });

    test('符号链接逃逸：包内链接指向包外文件/目录必须拒绝；包内→包内与「根目录本身是链接」放行',
        () async {
      final outside = Directory.systemTemp.createTempSync('hrtf_out_');
      addTearDown(() {
        try {
          outside.deleteSync(recursive: true);
        } catch (_) {}
      });
      File('${outside.path}/outside.wav').writeAsBytesSync(_wav(
          sampleRate: 48000, channels: 2, samples: [0.9, -0.9]));
      // 根目录下再放一份真实文件，供「根目录本身是链接」的子用例使用。
      Directory('${outside.path}/real_pkg').createSync();
      File('${outside.path}/real_pkg/inner.wav').writeAsBytesSync(_wav(
          sampleRate: 48000, channels: 2, samples: [0.3, -0.3]));

      // RV22-APP-52：只有第一个 tryLink 失败才整例 skip（本机无链接
      // 权限）；已证明能建链接后，后续失败是真失败，不得把跑过一半的
      // 安全用例标成 skip 掩盖覆盖缺口。
      var linkProven = false;
      Link? tryLink(String linkPath, String target) {
        final link = Link(linkPath);
        try {
          link.createSync(target);
          linkProven = true;
          return link;
        } on FileSystemException catch (e) {
          if (linkProven) rethrow;
          // Windows 未开开发者模式/非管理员：建不了符号链接，本机无从验证。
          markTestSkipped('无法创建符号链接（${e.osError?.errorCode}）');
          return null;
        }
      }

      // 1) 文件链接 → 包外文件
      final outLink =
          tryLink('${dir.path}/link_file.wav', '${outside.path}/outside.wav');
      if (outLink == null) return;
      expect(outLink.existsSync(), isTrue, reason: '前提：链接已建立');
      writeManifest({
        'version': 1,
        'directions': [
          {'az': 0, 'el': 0, 'file': 'link_file.wav'}
        ],
      });
      await expectLater(() => HrtfProfile.loadDirectory(dir.path),
          hrirError('越出 HRIR 目录'));

      // 2) 目录链接 → 包外目录，manifest 经由链接目录引用包外文件
      final dirLink = tryLink('${dir.path}/link_dir', outside.path);
      if (dirLink == null) return;
      expect(Directory(dirLink.path).existsSync(), isTrue,
          reason: '前提：目录链接已建立（目标须是目录）');
      writeManifest({
        'version': 1,
        'directions': [
          {'az': 0, 'el': 0, 'file': 'link_dir/outside.wav'}
        ],
      });
      await expectLater(() => HrtfProfile.loadDirectory(dir.path),
          hrirError('越出 HRIR 目录'));

      // 3) 包内 → 包内：合法用法（多方向复用同一份 WAV）
      final okLink = tryLink('${dir.path}/ok_link.wav', '${dir.path}/both.wav');
      if (okLink == null) return;
      writeManifest({
        'version': 1,
        'directions': [
          {'az': 0, 'el': 0, 'file': 'both.wav'},
          {'az': 30, 'el': 0, 'file': 'ok_link.wav'},
        ],
      });
      final p = await HrtfProfile.loadDirectory(dir.path);
      expect(p.count, 2);
      expect(p.left[8], closeTo(0.1, 1e-4), reason: '包内链接读到的应是包内文件');

      // 4) 用户选的包目录本身就是链接：解析后的根与文件同处真实目录，放行
      final pkgLink =
          tryLink('${dir.path}/pkg_link', '${outside.path}/real_pkg');
      if (pkgLink == null) return;
      expect(Directory(pkgLink.path).existsSync(), isTrue,
          reason: '前提：目录链接已建立');
      File('${outside.path}/real_pkg/manifest.json').writeAsStringSync(jsonEncode({
        'version': 1,
        'directions': [
          {'az': 0, 'el': 0, 'file': 'inner.wav'}
        ],
      }));
      final viaLink = await HrtfProfile.loadDirectory(pkgLink.path);
      expect(viaLink.left[0], closeTo(0.3, 1e-4));
    });
  });

  test('AHR1：任意位置截断都抛 HrtfProfileException（不越界读）；头部字段非法各自拒绝', () {
    final p = HrtfProfile(
      name: 'x',
      sampleRate: 48000,
      taps: 8,
      dirs: Float32List.fromList([0, 0, 90, 20]),
      left: Float32List(16),
      right: Float32List(16),
    );
    final bytes = p.toBytes();
    expect(bytes.length, 20 + 4 * 4 + 64 + 64);
    for (var n = 0; n < bytes.length; n++) {
      expect(() => HrtfProfile.fromBytes(Uint8List.sublistView(bytes, 0, n)),
          throwsA(isA<HrtfProfileException>()),
          reason: '截断到 $n 字节必须是 HrtfProfileException，不能是 RangeError');
    }
    expect(HrtfProfile.fromBytes(bytes).count, 2);
    // 尾部多出的字节忽略（不按「数据不完整」反向误判）。
    final padded = Uint8List(bytes.length + 8)..setRange(0, bytes.length, bytes);
    expect(HrtfProfile.fromBytes(padded).count, 2);

    Uint8List patched(int off, int value) {
      final b = Uint8List.fromList(bytes);
      ByteData.sublistView(b).setUint32(off, value, Endian.little);
      return b;
    }

    final cases = <(Uint8List, String)>[
      (patched(4, 2), '版本不支持'),
      (patched(8, 0), '方向数非法'),
      (patched(8, HrtfProfile.maxDirections + 1), '方向数非法'),
      (patched(12, HrtfProfile.minTaps - 1), 'taps 非法'),
      (patched(12, HrtfProfile.maxTaps + 1), 'taps 非法'),
    ];
    for (final c in cases) {
      expect(() => HrtfProfile.fromBytes(c.$1),
          throwsA(isA<HrtfProfileException>()
              .having((e) => e.message, 'message', contains(c.$2))),
          reason: c.$2);
    }
    final badMagic = Uint8List.fromList(bytes);
    badMagic[0] = 0x42;
    expect(() => HrtfProfile.fromBytes(badMagic), hrirError('magic 不匹配'));
  });

  test('合法输入全字段往返：name/sampleRate/taps/count/dirs/left/right（目录 → AHR1）', () async {
    // 方向 0：立体声文件；方向 1：L/R 单声道分文件（右耳比左耳长）。
    File('${dir.path}/d0.wav').writeAsBytesSync(_wav(
        sampleRate: 44100,
        channels: 2,
        samples: [0.25, -0.25, 0.5, -0.125, 0.0625, -0.5]));
    File('${dir.path}/d1_l.wav').writeAsBytesSync(_wav(
        sampleRate: 44100, channels: 1, samples: [0.125, 0.0]));
    final rightSamples = List<double>.filled(4, 0.0);
    rightSamples[3] = -0.25;
    File('${dir.path}/d1_r.wav').writeAsBytesSync(_wav(
        sampleRate: 44100, channels: 1, samples: rightSamples));
    writeManifest({
      'version': 1,
      'name': '  Round Trip  ',
      'taps': 8,
      'directions': [
        {'az': -180, 'el': 90, 'file': 'd0.wav'},
        {'az': 179.5, 'el': -45, 'left': 'd1_l.wav', 'right': 'd1_r.wav'},
      ],
    });
    final p = await HrtfProfile.loadDirectory(dir.path);
    expect(p.name, 'Round Trip', reason: 'name 取 trim 后的值');
    expect(p.sampleRate, 44100);
    expect(p.taps, 8);
    expect(p.count, 2);
    expect(p.dirs, [-180.0, 90.0, 179.5, -45.0]);
    expect(p.left.sublist(0, 8), [0.25, 0.5, 0.0625, 0, 0, 0, 0, 0]);
    expect(p.right.sublist(0, 8), [-0.25, -0.125, -0.5, 0, 0, 0, 0, 0]);
    expect(p.left.sublist(8, 16), [0.125, 0, 0, 0, 0, 0, 0, 0]);
    expect(p.right.sublist(8, 16), [0, 0, 0, -0.25, 0, 0, 0, 0]);

    // AHR1 不存 name（落盘的是「已保存的 profile」）；其余字段逐样本一致。
    final back = HrtfProfile.fromBytes(p.toBytes());
    expect(back.name, 'Saved HRIR');
    expect(back.sampleRate, p.sampleRate);
    expect(back.taps, p.taps);
    expect(back.count, p.count);
    expect(back.dirs, p.dirs);
    expect(back.left, p.left);
    expect(back.right, p.right);
  });

  test('AHR1 恢复拒绝超大、非法采样率、NaN/Inf 与越界方向', () {
    final p = HrtfProfile(
      name: 'x',
      sampleRate: 48000,
      taps: 8,
      dirs: Float32List.fromList([0, 0]),
      left: Float32List(8),
      right: Float32List(8),
    );
    final bytes = p.toBytes();
    Uint8List patched(int off, int value) {
      final b = Uint8List.fromList(bytes);
      ByteData.sublistView(b).setUint32(off, value, Endian.little);
      return b;
    }

    expect(
      () => HrtfProfile.fromBytes(
        Uint8List(HrtfProfile.maxSerializedBytes + 1),
      ),
      throwsA(isA<HrtfProfileException>()),
    );
    for (final rate in [0, 7999, 192001]) {
      expect(
        () => HrtfProfile.fromBytes(patched(16, rate)),
        throwsA(isA<HrtfProfileException>()),
        reason: 'rate=$rate',
      );
    }
    // dirs[0] 的首个 float32 位于 offset 20。
    final nanDir = Uint8List.fromList(bytes);
    ByteData.sublistView(nanDir).setFloat32(20, double.nan, Endian.little);
    expect(() => HrtfProfile.fromBytes(nanDir),
        throwsA(isA<HrtfProfileException>()));
    final infLeft = Uint8List.fromList(bytes);
    final leftOff = 20 + 2 * 4;
    ByteData.sublistView(infLeft).setFloat32(leftOff, double.infinity,
        Endian.little);
    expect(() => HrtfProfile.fromBytes(infLeft),
        throwsA(isA<HrtfProfileException>()));
    final badDir = Uint8List.fromList(bytes);
    ByteData.sublistView(badDir).setFloat32(20, 181, Endian.little);
    expect(() => HrtfProfile.fromBytes(badDir),
        throwsA(isA<HrtfProfileException>()));
  });
}
