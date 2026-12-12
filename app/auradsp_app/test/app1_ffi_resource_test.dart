// APP1-73/76/78/123 源码契约（FFI 资源路径无注入接缝）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String read(String p) => File(p).readAsStringSync();

void main() {
  test('APP1-73 Pulse 宽度只认显式 sink，不探默认', () {
    final src = read('lib/engine/audio_out/audio_out_linux.dart');
    final init = src.substring(src.indexOf('void init('),
        src.indexOf("dbgLog('PULSE init: begin"));
    expect(init.contains('defaultSinkChannels'), isFalse);
    expect(init.contains('sinkChannelsFor'), isTrue);
  });

  test('APP1-76 drainInto finally 无条件 ReleaseBuffer', () {
    final src = read('lib/engine/audio_out/audio_in_wasapi.dart');
    final seg = src.substring(src.indexOf('int drainInto'));
    expect(seg.contains('finally'), isTrue);
    expect(seg.contains('releaseBufferFn(captureClient, frames)'), isTrue);
  });

  test('APP1-78 ALSA prepare 失败关闭并清 _pcm', () {
    for (final f in [
      'lib/engine/audio_out/audio_out_alsa.dart',
      'lib/engine/audio_out/audio_in_alsa.dart',
    ]) {
      final src = read(f);
      final seg = src.substring(src.indexOf('lib.prepare(_pcm)'));
      expect(seg.contains('_pcm = nullptr'), isTrue, reason: f);
    }
  });

  test('APP1-123 APO MapView 失败退避重试+关句柄', () {
    final src = read('lib/engine/audio_isolate_apo.dart');
    expect(src.contains('_noteMapFailure'), isTrue);
    expect(src.contains('map view failed'), isTrue);
    expect('_permFail = true;\n        dbgLog(\'apo publisher: map view failed\')'
        .allMatches(src)
        .length, 0);
  });
}
