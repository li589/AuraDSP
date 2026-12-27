// APP1-43/69/128。
import 'dart:io';
import 'dart:typed_data';

import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:flutter_test/flutter_test.dart';

// 临时文件放每条用例独占的一次性目录（系统保证唯一名），目录内用递增序号。
// 此前用微秒时间戳拼文件名：Windows 系统时钟刻度较粗，同一刻度内的两次
// writeRaw 会拿到同一路径，先结束的那条用例删掉文件后，另一条的 teardown
// 就报 PathNotFoundException（2026-12-27 本机全量门禁首跑即如此，重试才过）。
late Directory _tmp;
var _seq = 0;

String writeRaw(List<int> bytes) {
  final f = File('${_tmp.path}${Platform.pathSeparator}app1_wav_${_seq++}.wav');
  f.writeAsBytesSync(bytes);
  return f.path;
}

List<int> wavHeader({required int fmtTag, required int ch, int fmtSz = 16}) {
  final h = BytesBuilder();
  void u16(int v) => h.add([v & 0xFF, (v >> 8) & 0xFF]);
  void u32(int v) =>
      h.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  h.add('RIFF'.codeUnits);
  u32(36 + ch * 2);
  h.add('WAVE'.codeUnits);
  h.add('fmt '.codeUnits);
  u32(fmtSz);
  u16(fmtTag);
  u16(ch);
  u32(48000);
  u32(48000 * ch * 2);
  u16(ch * 2);
  u16(16);
  h.add('data'.codeUnits);
  u32(ch * 2);
  for (var c = 0; c < ch; c++) {
    u16(c == 6 ? 16384 : 0); // 仅 BL 有信号（7.1 第 7 声道）
  }
  return h.toBytes();
}

void main() {
  setUp(() {
    _tmp = Directory.systemTemp.createTempSync('aura_app1_wav_');
    _seq = 0;
  });
  tearDown(() {
    if (_tmp.existsSync()) _tmp.deleteSync(recursive: true);
  });

  test('APP1-128 畸形 fmt 不 RangeError、非 PCM 拒绝', () {
    // fmt sz 声称 16 但文件截断
    expect(decodeWavFile(writeRaw(wavHeader(fmtTag: 1, ch: 2).sublist(0, 30))),
        isNull);
    // fmtTag=6 (a-law) 不是 PCM/float
    expect(decodeWavFile(writeRaw(wavHeader(fmtTag: 6, ch: 2))), isNull);
    expect(decodeWavFile(writeRaw(const [])), isNull);
    expect(decodeWavFile(writeRaw(List.filled(100, 0))), isNull);
  });

  test('APP1-128 7.1 fold 含后环绕 BL', () {
    final d = decodeWavFile(writeRaw(wavHeader(fmtTag: 1, ch: 8)));
    expect(d, isNotNull);
    expect(d!.data[0], greaterThan(0.1), reason: 'BL 不得被丢弃');
  });

  test('WAV 源文件超过 maxBytes 时先拒绝整读', () {
    final path = writeRaw(wavHeader(fmtTag: 1, ch: 2));
    final length = File(path).lengthSync();
    expect(decodeWavFile(path, maxBytes: length - 1), isNull,
        reason: '超限文件不得进入整文件解码');
    expect(decodeWavFile(path, maxBytes: length), isNotNull);
    expect(decodeWavFile(path, maxBytes: 0), isNotNull,
        reason: 'maxBytes=0 是测试/内部“不限制”口径');
  });

  test('播放源解码走 worker isolate：返回 fold/raw PCM 且失败可回传', () async {
    final path = writeRaw(wavHeader(fmtTag: 1, ch: 8));
    final result = await decodePlaybackSourceOffThread(
      path: path,
      mp3: false,
      maxBytes: 1 << 20,
    );
    expect(result['ok'], isTrue);
    expect(result['mp3'], isFalse);
    expect(result['fold'], isA<Float32List>());
    expect((result['fold'] as Float32List).length, 2,
        reason: '8ch 1 帧 fold 成 stereo 1 帧');
    expect(result['raw'], isA<Float32List>());
    expect((result['raw'] as Float32List).length, 8);
    expect(result['channels'], 8);
    expect(result['rawChannels'], 8);

    final missing = await decodePlaybackSourceOffThread(
      path: '${Directory.systemTemp.path}/auradsp_missing_audio.wav',
      mp3: false,
      maxBytes: 1 << 20,
    );
    expect(missing['ok'], isFalse);
  });

  test('音频 isolate 的 source 分支不得直接调用同步解码', () {
    final src = File('lib/engine/audio_isolate.dart').readAsStringSync();
    final start = src.indexOf("case 'source':");
    final end = src.indexOf("case 'sourceparam':");
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    final body = src.substring(start, end);
    expect(body.contains('decodeWavFile('), isFalse);
    expect(body.contains('decodeMp3File('), isFalse);
    expect(body.contains('decodePlaybackSourceOffThread('), isTrue);
    expect(body.contains('reqId != sourceRequestId'), isTrue,
        reason: '异步解码返回后必须按 sourceReqId 丢弃旧结果');
  });

  test('APP1-43/69 源码契约', () {
    final session = File('lib/core/session_memory.dart').readAsStringSync();
    expect(session.contains("'lpMcSliderValues'"), isTrue);
    expect(session.contains("session['lpMcSliderValues']"), isTrue);
    for (final f in [
      'lib/engine/audio_vaio_bridge.dart',
      'lib/engine/audio_vbridge.dart',
      'lib/engine/audio_abridge.dart',
    ]) {
      final src = File(f).readAsStringSync();
      final load = src.substring(src.indexOf('static'), src.indexOf('detect()'));
      expect(load.indexOf('assertBridgeAbi'),
          lessThan(load.indexOf('_cached =')),
          reason: '$f 校验后才写缓存');
    }
  });
}
