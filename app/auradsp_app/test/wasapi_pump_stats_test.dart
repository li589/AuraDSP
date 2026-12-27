// wasapi_pump_stats_test.dart — 批 I WASAPI 泵卡顿诊断统计器单测（2026-12-24）
import 'package:auradsp_app/engine/audio_out/wasapi_pump_stats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WasapiPumpStats', () {
    test('正常轮询/写入：无欠载/饿死/迟到，水位与帧数正确', () {
      final s = WasapiPumpStats();
      // 48k / 40ms 缓冲 = 1920 帧；每 5ms 轮询，写入 240 帧。
      const buf = 1920;
      var padding = 960; // 起始 20ms 水位
      var nowUs = 0;
      for (var i = 0; i < 20; i++) {
        s.onPoll(
          nowUs: nowUs,
          padding: padding,
          bufferFrames: buf,
          hasSource: true,
        );
        final avail = buf - padding;
        final frames = avail < 240 ? avail : 240;
        if (frames > 0) {
          padding += frames;
          s.onWrite(
            nowUs: nowUs,
            frames: frames,
            bufferFrames: buf,
            sampleRate: 48000,
          );
        }
        padding -= 240; // 设备每 5ms 消费 240 帧
        if (padding < 0) padding = 0;
        nowUs += 5000;
      }
      final snap = s.snapshot();
      expect(snap['polls'], 20);
      expect(snap['writes'], greaterThan(0));
      expect(snap['underruns'], 0);
      expect(snap['starved'], 0);
      expect(snap['stalls'], 0);
      final pump = snap['pumpIntervalMs'] as Map<String, Object?>;
      expect(pump['n'], 19);
      expect(pump['meanMs'], closeTo(5.0, 1e-6));
      expect(pump['maxMs'], closeTo(5.0, 1e-6));
      final gap = snap['writeGapMs'] as Map<String, Object?>;
      expect(gap['maxMs'], closeTo(5.0, 1e-6));
      final lvl = snap['bufferLevel'] as Map<String, Object?>;
      expect(lvl['minFrames'], isNotNull);
      expect(lvl['maxFrames'], lessThanOrEqualTo(buf));
      expect(lvl['avgFrames'], isNotNull);
      expect(lvl['minPct'], isNotNull);
      expect((lvl['histogram'] as Map<String, int>).values.reduce((a, b) => a + b),
          20);
      expect(s.summaryLine(), contains('polls=20'));
      expect(s.summaryLine(), contains('underruns=0'));
      expect(s.summaryLine(snap), s.summaryLine(),
          reason: '预计算快照与内部 snapshot 摘要一致');
    });

    test('泵迟到：间隔超过阈值计 stalls，分布记录 max/p95', () {
      final s = WasapiPumpStats(stallThresholdMs: 15.0);
      s.onPoll(nowUs: 0, padding: 100, bufferFrames: 1920, hasSource: true);
      s.onPoll(nowUs: 5000, padding: 100, bufferFrames: 1920, hasSource: true);
      s.onPoll(nowUs: 25000, padding: 100, bufferFrames: 1920, hasSource: true);
      s.onPoll(nowUs: 30000, padding: 100, bufferFrames: 1920, hasSource: true);
      final snap = s.snapshot();
      expect(snap['stalls'], 1);
      final pump = snap['pumpIntervalMs'] as Map<String, Object?>;
      expect(pump['n'], 3);
      expect(pump['maxMs'], closeTo(20.0, 1e-6));
      expect(pump['p95Ms'], closeTo(20.0, 1e-6));
      expect((pump['bucketsMs'] as Map<String, int>)['20-40'], 1);
    });

    test('欠载：有音源且已写入后 padding==0 才计数', () {
      final s = WasapiPumpStats();
      // 首次写入前 padding==0 不计（启动瞬间）。
      s.onPoll(nowUs: 0, padding: 0, bufferFrames: 1920, hasSource: true);
      expect(s.underruns, 0);
      s.onWrite(nowUs: 0, frames: 240, bufferFrames: 1920, sampleRate: 48000);
      // 写入后 padding==0 且有音源 → 欠载。
      s.onPoll(nowUs: 5000, padding: 0, bufferFrames: 1920, hasSource: true);
      expect(s.underruns, 1);
      // 无音源时 padding==0 不算欠载。
      s.onPoll(nowUs: 10000, padding: 0, bufferFrames: 1920, hasSource: false);
      expect(s.underruns, 1);
      // padding>0 不算。
      s.onPoll(nowUs: 15000, padding: 480, bufferFrames: 1920, hasSource: true);
      expect(s.underruns, 1);
    });

    test('饿死：写入间隔超过缓冲时长才计数', () {
      final s = WasapiPumpStats();
      // 48k / 1920 帧 = 40ms 缓冲。
      s.onWrite(nowUs: 0, frames: 240, bufferFrames: 1920, sampleRate: 48000);
      // 30ms 间隔 < 40ms 缓冲：不算饿死。
      s.onWrite(
          nowUs: 30000, frames: 240, bufferFrames: 1920, sampleRate: 48000);
      expect(s.starved, 0);
      // 再隔 50ms > 40ms 缓冲：设备缓冲必然被抽干。
      s.onWrite(
          nowUs: 80000, frames: 240, bufferFrames: 1920, sampleRate: 48000);
      expect(s.starved, 1);
      final gap = s.snapshot()['writeGapMs'] as Map<String, Object?>;
      expect(gap['n'], 2);
      expect(gap['maxMs'], closeTo(50.0, 1e-6));
    });

    test('reset 清零全部计数与分布', () {
      final s = WasapiPumpStats();
      s.onPoll(nowUs: 0, padding: 0, bufferFrames: 1920, hasSource: true);
      s.onWrite(nowUs: 0, frames: 240, bufferFrames: 1920, sampleRate: 48000);
      s.onPoll(nowUs: 50000, padding: 0, bufferFrames: 1920, hasSource: true);
      expect(s.polls, 2);
      expect(s.stalls, 1);
      expect(s.underruns, 1);
      s.reset();
      final snap = s.snapshot();
      expect(snap['polls'], 0);
      expect(snap['writes'], 0);
      expect(snap['underruns'], 0);
      expect(snap['starved'], 0);
      expect(snap['stalls'], 0);
      expect((snap['pumpIntervalMs'] as Map<String, Object?>)['n'], 0);
      expect((snap['bufferLevel'] as Map<String, Object?>)['minFrames'], isNull);
    });
  });
}
