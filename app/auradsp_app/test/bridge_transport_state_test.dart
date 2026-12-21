import 'package:auradsp_app/engine/isolate/bridge_file_transport.dart';
import 'package:auradsp_app/engine/isolate/vaio_format_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VAIO 捕获格式目标', () {
    test('11: 实际工作宽度统一为 2/8，与 matrix/discrete 无关', () {
      expect(vaioCaptureChannels(2), 2);
      expect(vaioCaptureChannels(4), 8);
      expect(vaioCaptureChannels(6), 8);
      expect(vaioCaptureChannels(8), 8);
      expect(vaioCaptureChannels(0), isNull);
      expect(vaioCaptureChannels(null), isNull);
      expect(vaioCaptureChannels(-999999), isNull);
    });

    test('12: 本地仅在输出活跃时取协商率，桥取真实 sr/ringSr', () {
      expect(
        vaioSyncRate(
          localOutputActive: true,
          localOutputRate: 44100,
          bridgeRingRate: 48000,
          bridgeOutputRate: 96000,
        ),
        44100,
      );
      expect(
        vaioSyncRate(
          localOutputActive: false,
          localOutputRate: 192000,
          bridgeRingRate: 48000,
          bridgeOutputRate: 96000,
        ),
        96000,
        reason: '桥引擎/WASAPI 输出率优先于环率与旧本地率',
      );
      expect(
        vaioSyncRate(
          localOutputActive: false,
          localOutputRate: 192000,
          bridgeRingRate: 48000,
          bridgeOutputRate: 0,
        ),
        48000,
      );
      expect(
        vaioSyncRate(
          localOutputActive: false,
          localOutputRate: 0,
          bridgeRingRate: 0,
          bridgeOutputRate: 0,
        ),
        isNull,
        reason: '无真实状态时不得回退到旧 engineRateHz/配置率',
      );
    });

    test('13: 仅成功提交快照，失败有界退避，目标变化仍受最小间隔约束', () {
      final sync = VaioFormatSyncState();
      expect(sync.shouldAttempt(nowMs: 1000, rate: 48000, channels: 8), isTrue);
      sync.onFailure(nowMs: 1000, rate: 48000, channels: 8);
      expect(sync.committedRate, 0);
      expect(sync.committedChannels, 0);
      expect(
        sync.shouldAttempt(nowMs: 1500, rate: 48000, channels: 8),
        isFalse,
      );
      expect(
        sync.shouldAttempt(nowMs: 3000, rate: 48000, channels: 8),
        isTrue,
        reason: '2s 初始退避后允许重试',
      );

      // 速率目标变化在初始退避到期后可立即尝试。
      expect(sync.shouldAttempt(nowMs: 3000, rate: 96000, channels: 8), isTrue);
      sync.onSuccess(rate: 96000, channels: 8);
      expect(sync.committedRate, 96000);
      expect(sync.committedChannels, 8);
      expect(
        sync.shouldAttempt(nowMs: 3100, rate: 96000, channels: 8),
        isFalse,
      );
      expect(sync.failureCount, 0);

      // 已成功的旧目标不会阻止新目标首次尝试。
      expect(sync.shouldAttempt(nowMs: 3100, rate: 44100, channels: 2), isTrue);
      sync.onFailure(nowMs: 3100, rate: 44100, channels: 2);
      sync.onFailure(nowMs: 5100, rate: 44100, channels: 2);
      expect(sync.failureCount, 2);
      expect(sync.nextAttemptAtMs, 9100);
    });

    test('13: 目标变化也不能绕过最小重试间隔', () {
      final sync = VaioFormatSyncState();
      expect(sync.shouldAttempt(nowMs: 1000, rate: 48000, channels: 8), isTrue);
      sync.onFailure(nowMs: 1000, rate: 48000, channels: 8);
      expect(
        sync.shouldAttempt(nowMs: 1500, rate: 96000, channels: 8),
        isFalse,
      );
      expect(sync.shouldAttempt(nowMs: 3000, rate: 96000, channels: 8), isTrue);
      sync.onFailure(nowMs: 3000, rate: 96000, channels: 8);
      expect(
        sync.shouldAttempt(nowMs: 3200, rate: 44100, channels: 2),
        isFalse,
      );
      expect(sync.shouldAttempt(nowMs: 5000, rate: 44100, channels: 2), isTrue);
    });

    test('13: 连续失败退避封顶 30s', () {
      final sync = VaioFormatSyncState();
      for (var i = 0; i < 10; i++) {
        sync.onFailure(nowMs: 0, rate: 48000, channels: 2);
      }
      expect(sync.failureCount, 10);
      expect(sync.nextAttemptAtMs, kVaioSyncRetryMaxMs);
    });

    test('桥新会话 reset 后，相同格式也必须重新确认', () {
      final sync = VaioFormatSyncState();
      sync.onSuccess(rate: 48000, channels: 8);
      expect(
        sync.shouldAttempt(nowMs: 1000, rate: 48000, channels: 8),
        isFalse,
      );
      sync.reset();
      expect(
        sync.shouldAttempt(nowMs: 1000, rate: 48000, channels: 8),
        isTrue,
      );
      sync.onFailure(nowMs: 1000, rate: 48000, channels: 8);
      sync.reset();
      expect(sync.failureCount, 0);
      expect(
        sync.shouldAttempt(nowMs: 1100, rate: 48000, channels: 8),
        isTrue,
      );
    });
  });

  group('桥文件传输提交', () {
    test('15: pause 失败保留播放基点与 paused=false，成功后才冻结', () {
      final t = BridgeFileTransportState()..commitStart(100, 1000);
      final beforeBase = t.baseFrame;
      final beforeStarted = t.startedAtMs;

      expect(t.completePause(-5, 5000), isFalse);
      expect(t.paused, isFalse);
      expect(t.baseFrame, beforeBase);
      expect(t.startedAtMs, beforeStarted);
      expect(
        t.positionFrames(totalFrames: 100000, sampleRate: 48000, nowMs: 2000),
        48100,
      );

      expect(t.completePause(0, 5000), isTrue);
      expect(t.paused, isTrue);
      expect(t.baseFrame, 5000);
      expect(
        t.positionFrames(totalFrames: 100000, sampleRate: 48000, nowMs: 9000),
        5000,
      );
    });

    test('15: resume 失败保留 paused/baseFrame，成功才重启墙钟', () {
      final t = BridgeFileTransportState()
        ..commitStart(100, 1000)
        ..completePause(0, 4000);

      expect(t.completeStart(-1, 4000, 5000), isFalse);
      expect(t.paused, isTrue);
      expect(t.baseFrame, 4000);
      expect(t.startedAtMs, 1000);

      expect(t.completeStart(0, 4000, 6000), isTrue);
      expect(t.paused, isFalse);
      expect(t.baseFrame, 4000);
      expect(t.startedAtMs, 6000);
      expect(
        t.positionFrames(totalFrames: 100000, sampleRate: 48000, nowMs: 7000),
        52000,
      );
    });

    test('15: seek 失败不移动基点；暂停 seek 只提交下次恢复位置', () {
      final t = BridgeFileTransportState()..commitStart(100, 1000);

      expect(t.completeStart(-5, 80000, 2000), isFalse);
      expect(t.baseFrame, 100);
      expect(t.startedAtMs, 1000);
      expect(t.paused, isFalse);

      expect(t.completeStart(0, 80000, 2000), isTrue);
      expect(t.baseFrame, 80000);
      expect(t.startedAtMs, 2000);

      t.completePause(0, 81000);
      t.commitPausedSeek(12345);
      expect(t.paused, isTrue);
      expect(t.baseFrame, 12345);
      expect(
        t.positionFrames(totalFrames: 100000, sampleRate: 48000, nowMs: 9000),
        12345,
      );
    });
  });
}
