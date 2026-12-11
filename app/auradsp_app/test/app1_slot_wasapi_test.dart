// APP1-67/75 源码契约。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String read(String p) => File(p).readAsStringSync();

void main() {
  test('APP1-67 超时兜底 unload 离线程，不堵音频 isolate', () {
    final src = read('lib/engine/audio_slots.dart');
    final seg = src.substring(src.indexOf('_forceUnloadStuckSlot'));
    expect(seg.contains('Isolate.run'), isTrue);
    expect(seg.contains('pluginSlotUnloadWrap'), isTrue);
  });

  test('APP1-75 WASAPI COM Release + init 失败清理', () {
    for (final f in [
      'lib/engine/audio_out/audio_out_wasapi.dart',
      'lib/engine/audio_out/audio_in_wasapi.dart',
    ]) {
      final src = read(f);
      expect(src.contains('void dispose()'), isTrue, reason: f);
      expect(src.contains('_comRelease'), isTrue, reason: f);
      expect(src.contains('dispose();\n      rethrow;'), isTrue, reason: f);
    }
  });
}
