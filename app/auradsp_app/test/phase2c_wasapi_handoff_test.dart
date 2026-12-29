// Phase 2c：WASAPI COM 创建移控制面 worker、音频 isolate 轻量 wrapper。
import 'dart:ffi';

import 'package:auradsp_app/engine/audio_out/audio_out_wasapi.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

void main() {
  test('WavFormatEx.fromFields 保留协商格式字段', () {
    final f = WavFormatEx.fromFields(
      formatTag: 0xFFFE,
      channels: 8,
      sampleRate: 48000,
      bitsPerSample: 32,
      isFloat: true,
      channelMask: 0x63F,
    );
    expect(f.formatTag, 0xFFFE);
    expect(f.channels, 8);
    expect(f.sampleRate, 48000);
    expect(f.bitsPerSample, 32);
    expect(f.isFloat, isTrue);
    expect(f.channelMask, 0x63F);
  });

  test('WavFormatEx.read 解析 WAVEFORMATEXTENSIBLE dwChannelMask 且 cloneWithRate 保留', () {
    final p = calloc<Uint8>(40);
    try {
      final b = p.asTypedList(40);
      void u16(int o, int v) {
        b[o] = v & 0xFF;
        b[o + 1] = (v >> 8) & 0xFF;
      }

      void u32(int o, int v) {
        b[o] = v & 0xFF;
        b[o + 1] = (v >> 8) & 0xFF;
        b[o + 2] = (v >> 16) & 0xFF;
        b[o + 3] = (v >> 24) & 0xFF;
      }

      u16(0, 0xFFFE);
      u16(2, 8);
      u32(4, 48000);
      u32(8, 48000 * 8 * 4);
      u16(12, 32);
      u16(14, 32);
      u16(16, 22);
      u16(18, 32);
      u32(20, 0x63F);
      const floatGuid = [
        0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
        0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71,
      ];
      for (var i = 0; i < floatGuid.length; i++) {
        b[24 + i] = floatGuid[i];
      }
      final f = WavFormatEx.read(p.cast());
      expect(f.formatTag, 0xFFFE);
      expect(f.channels, 8);
      expect(f.sampleRate, 48000);
      expect(f.bitsPerSample, 32);
      expect(f.isFloat, isTrue);
      expect(f.channelMask, 0x63F);
      final cloned = f.cloneWithRate(44100);
      try {
        final f2 = WavFormatEx.read(cloned.cast());
        expect(f2.sampleRate, 44100);
        expect(f2.channelMask, 0x63F);
        expect(f2.isFloat, isTrue);
      } finally {
        malloc.free(cloned);
      }
    } finally {
      calloc.free(p);
    }
  });

  test('Phase 2c/3 源码契约：COM 创建在专用 WASAPI worker，音频 isolate 只绑定原始指针', () {
    final worker = stripSourceComments(
        readRepoSource('lib/engine/isolate/wasapi_com_worker.dart'));
    expect(worker, contains("op == 'wasapiCreateOut'"));
    expect(worker, contains("op == 'wasapiCreateCapture'"));
    expect(worker, contains('out.detachRaw()'));
    expect(worker, contains('cap.detachRaw()'));
    expect(worker, contains('requestTimeout'));
    expect(worker, contains('_abandonWorker()'));

    final control = stripSourceComments(
        readRepoSource('lib/engine/isolate/audio_control_worker.dart'));
    expect(control, isNot(contains("op == 'wasapiCreateOut'")),
        reason: 'WASAPI COM 创建不得复用控制面 worker 队列');
    expect(control, isNot(contains("op == 'wasapiCreateCapture'")));

    final out = stripSourceComments(
        readRepoSource('lib/engine/audio_out/audio_out_wasapi.dart'));
    expect(out, contains('WasapiOut.fromRaw('));
    expect(out, contains('Map<String, dynamic> detachRaw()'));
    expect(out, contains('WavFormatEx.fromFields('));

    final cap = stripSourceComments(
        readRepoSource('lib/engine/audio_out/audio_in_wasapi.dart'));
    expect(cap, contains('WasapiCapture.fromRaw('));
    expect(cap, contains('Map<String, dynamic> detachRaw()'));

    final win = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate_windows.dart'));
    expect(win, contains('wasapiCreateOut'));
    expect(win, contains('wasapiCreateCapture'));
    expect(win, contains('Future<void> attach('));
    expect(win, contains('Future<void> detach('));
    expect(win, contains('Future<bool> reinitOutput('));
    expect(win, contains('_serialize('));

    final iso = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    expect(iso, contains('windowsCapture.request = wasapiComRequest;'));
    expect(iso, contains('WasapiComWorker? wasapiComWorker;'));
    expect(iso, contains('wasapiComWorker = WasapiComWorker();'));
    expect(iso, contains('await wasapiComWorker?.close();'));
    expect(iso, contains('await windowsCapture.attach('));
    expect(iso, contains('await windowsCapture.detach('));
    expect(iso, contains('Future<T> runModeOp<T>('));
    expect(iso, contains('await runModeOp(() async {'));
    expect(iso, contains('await runModeOp(() => windowsCapture.reinitOutput())'));
    for (final marker in const [
      "case 'capturemode':",
      "case 'capturerestart':",
      "case 'vbmode':",
      "case 'asiomode':",
      "case 'asiorestart':",
      "case 'vaiomode':",
      "case 'vaiorestart':",
    ]) {
      final start = iso.indexOf(marker);
      expect(start, greaterThanOrEqualTo(0), reason: '缺少 $marker');
      final next = iso.indexOf("case '", start + marker.length);
      final seg = next > start ? iso.substring(start, next) : iso.substring(start);
      expect(seg, contains('runModeOp('),
          reason: '$marker 必须经 runModeOp 串行化');
    }
    final recycle = extractBodyAfter(
        iso, 'Future<void> recycleDeadBridge(String backend, Map<String, dynamic> st)');
    expect(recycle, contains('runModeOp('));
  });
}
