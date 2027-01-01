// Android 无 Root 捕获端口与电源开关语义的契约测试（M-A3）。
//
// 只测 Dart 侧：原生泵的真实验证在 D2 真机（计划书 §10.4 口径）。
// 这里钉住三件容易回归的事：
//   1. 原生回的成功/拒绝/异常必须翻译成准确的三态，不能把拒绝当成功；
//   2. 引擎句柄为 0 时不许白调原生（否则原生要在 RT 线程上兜底）；
//   3. 电源开关在 Android 上必须走捕获，而不是只切旁路（否则用户点了
//      "开"却没有声音，因为根本没有音频进来）。
import 'dart:async';

import 'package:auradsp_app/core/android_processing_mode.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/platform/capture/android_audio_capture.dart';
import 'package:auradsp_app/platform/port/audio_capture.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('com.auradsp/capture');

/// 假端口：记录调用并按预设返回。
class _FakeCapture implements AudioCapturePort {
  _FakeCapture({
    this.supported = true,
    this.result = const CaptureStartResult.ok(),
    this.exclusiveAvailable = true,
  });

  @override
  final bool supported;
  CaptureStartResult result;
  bool exclusiveAvailable;
  int startCalls = 0;
  int stopCalls = 0;
  int canExclusiveCalls = 0;
  int lastHandle = -1;
  int lastFrames = -1;
  int lastRate = -1;
  String? lastOutput;
  bool? lastMuteMedia;
  bool? lastMuteSessions;
  List<int>? lastUids;
  final StreamController<CaptureStatus> _c =
      StreamController<CaptureStatus>.broadcast();

  @override
  Stream<CaptureStatus> get changes => _c.stream;

  void push(CaptureStatus s) => _c.add(s);

  @override
  Future<bool> canExclusive() async {
    canExclusiveCalls++;
    return exclusiveAvailable;
  }

  @override
  Future<String?> exclusiveOutput() async {
    canExclusiveCalls++;
    return exclusiveAvailable ? 'notification' : null;
  }

  @override
  Future<CaptureStartResult> start(int engineHandle,
      {int frames = 256,
      int sampleRate = 48000,
      String output = 'music',
      bool muteMedia = false,
      List<int> uids = const <int>[],
      bool muteSessions = false}) async {
    startCalls++;
    lastHandle = engineHandle;
    lastFrames = frames;
    lastRate = sampleRate;
    lastOutput = output;
    lastMuteMedia = muteMedia;
    lastMuteSessions = muteSessions;
    lastUids = uids;
    return result;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<CaptureStatus> status() async => CaptureStatus.idle;
}

class _DeferredCapture extends _FakeCapture {
  final List<Completer<CaptureStartResult>> pending = [];

  @override
  Future<CaptureStartResult> start(int engineHandle,
      {int frames = 256,
      int sampleRate = 48000,
      String output = 'music',
      bool muteMedia = false,
      List<int> uids = const <int>[],
      bool muteSessions = false}) {
    startCalls++;
    final c = Completer<CaptureStartResult>();
    pending.add(c);
    return c.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
  });

  group('AndroidAudioCapture 通道契约', () {
    test('原生回 started=true → 成功', () async {
      messenger.setMockMethodCallHandler(_channel, (call) async {
        expect(call.method, 'start');
        final args = call.arguments as Map;
        expect(args['handle'], 1234);
        expect(args['frames'], 256);
        expect(args['sampleRate'], 48000);
        return {'started': true, 'error': null};
      });
      final port = AndroidAudioCapture();
      final r = await port.start(1234);
      expect(r.started, isTrue);
      expect(r.error, isNull);
    });

    test('用户拒绝 → started=false 且保留 denied 短码', () async {
      messenger.setMockMethodCallHandler(_channel, (call) async {
        return {'started': false, 'error': 'denied'};
      });
      final port = AndroidAudioCapture();
      final r = await port.start(999);
      expect(r.started, isFalse);
      expect(r.error, 'denied');
    });

    test('句柄为 0 时不打通道（原生无需在 RT 线程兜底）', () async {
      var touched = false;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        touched = true;
        return {'started': true};
      });
      final port = AndroidAudioCapture();
      final r = await port.start(0);
      expect(r.started, isFalse);
      expect(r.error, 'no_engine');
      expect(touched, isFalse);
    });

    test('PlatformException → started=false，错误串透出', () async {
      messenger.setMockMethodCallHandler(_channel, (call) async {
        throw PlatformException(code: 'capture_start_failed', message: 'boom');
      });
      final port = AndroidAudioCapture();
      final r = await port.start(7);
      expect(r.started, isFalse);
      expect(r.error, 'boom');
    });

    test('原生推 state → changes 流出且捕获态可查', () async {
      messenger.setMockMethodCallHandler(_channel, (call) async => null);
      final port = AndroidAudioCapture();
      final seen = <CaptureStatus>[];
      final sub = port.changes.listen(seen.add);

      const codec = StandardMethodCodec();
      Future<void> push(Map<String, Object?> payload) async {
        await messenger.handlePlatformMessage(
          'com.auradsp/capture',
          codec.encodeMethodCall(MethodCall('state', payload)),
          (_) {},
        );
      }

      await push({'capturing': true, 'error': null});
      await push({'capturing': false, 'error': 'projection_stopped'});
      await Future<void>.delayed(Duration.zero);

      expect(seen.length, 2);
      expect(seen[0].capturing, isTrue);
      expect(seen[1].capturing, isFalse);
      expect(seen[1].error, 'projection_stopped');
      await sub.cancel();
    });
  });

  group('AppModel.powerOn 显示语义', () {
    test('捕获平台：捕获未跑时即使未旁路也不许显示开启', () {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      expect(m.bypass, isFalse, reason: '默认旁路位是 false');
      expect(m.captureOn, isFalse);
      expect(m.powerOn, isFalse,
          reason: 'MEDIA_PROJECTION 授权不可持久化，冷启动必须显式关闭');
      m.captureOn = true;
      expect(m.powerOn, isTrue);
    });

    test('非捕获平台：仍以引擎旁路位为准', () {
      final fake = _FakeCapture(supported: false);
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      expect(m.powerOn, isTrue);
      m.bypass = true;
      expect(m.powerOn, isFalse);
    });
  });

  group('AppModel.togglePower 语义', () {
    test('无捕获能力的平台：等价于切旁路', () async {
      final fake = _FakeCapture(supported: false);
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      final before = m.bypass;
      await m.togglePower();
      expect(m.bypass, !before);
      expect(fake.startCalls, 0);
    });

    test('引擎未就绪（handle=0）不发起捕获，只提示', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      expect(m.engineHandle, 0);
      await m.togglePower();
      expect(fake.startCalls, 0);
      expect(m.captureOn, isFalse);
    });

    test('捕获成功：解除旁路并靠 48k/256 帧起泵', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.bypass = true;
      await m.togglePower();
      expect(fake.startCalls, 1);
      expect(fake.lastHandle, 0x1234);
      expect(fake.lastRate, 48000);
      expect(fake.lastFrames, 256);
      expect(m.captureOn, isTrue);
      expect(m.bypass, isFalse, reason: '捕获起来了就必须真的在出声');
    });

    test('捕获中再点：停捕获并回旁路', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      await m.togglePower();
      expect(m.captureOn, isTrue);
      await m.togglePower();
      expect(fake.stopCalls, 1);
      expect(m.captureOn, isFalse);
      expect(m.bypass, isTrue);
    });

    test('用户拒绝授权：不进入捕获态，旁路保持不变', () async {
      final fake = _FakeCapture(
          result: const CaptureStartResult(false, 'denied'));
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.bypass = true;
      await m.togglePower();
      expect(m.captureOn, isFalse);
      expect(m.bypass, isTrue);
    });

    test('第 9 轮：捕获中切模式自动停捕获并回旁路/关电源', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless';
      await m.togglePower();
      expect(m.captureOn, isTrue);
      expect(m.powerOn, isTrue);
      expect(m.bypass, isFalse);

      m.setAudioMode('rootless_attach');
      await Future<void>.delayed(Duration.zero);
      expect(fake.stopCalls, 1);
      expect(m.captureOn, isFalse);
      expect(m.bypass, isTrue);
      expect(m.powerOn, isFalse);
    });

    test('系统撤销投射：捕获态归零且自动回旁路', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      await m.togglePower();
      expect(m.bypass, isFalse);
      fake.push(const CaptureStatus(false, 'projection_stopped'));
      await Future<void>.delayed(Duration.zero);
      expect(m.captureOn, isFalse);
      expect(m.bypass, isTrue, reason: '捕获被掐掉后不能还挂着处理中的假象');
    });
  });

  group('AppModel.togglePower 独占语义（B5a）', () {
    test('rootless 且前置满足：通知流输出 + 压零媒体 + exclusive 置位', () async {
      final fake = _FakeCapture(exclusiveAvailable: true);
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless';
      await m.togglePower();
      expect(fake.canExclusiveCalls, 1);
      expect(fake.lastOutput, 'notification');
      expect(fake.lastMuteMedia, isTrue);
      expect(fake.lastMuteSessions, isFalse);
      expect(m.captureExclusive, isTrue);
    });

    test('rootless 但前置不满足：阻止启动（不再回落混音造成双重音频）', () async {
      final fake = _FakeCapture(exclusiveAvailable: false);
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless';
      await m.togglePower();
      // 2026-12-04 用户裁定：独占不可用时必须明确阻止，不允许静默混音。
      expect(fake.lastOutput, isNull, reason: '不应发起任何捕获');
      expect(fake.lastMuteMedia, isNull, reason: '未启动就不存在 mute 参数');
      expect(m.captureExclusive, isFalse);
      expect(m.captureOn, isFalse);
    });

    test('非 rootless 模式不询问独占，输出走媒体流并逐会话静音原声', () async {
      final fake = _FakeCapture(exclusiveAvailable: true);
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless_shizuku';
      await m.togglePower();
      expect(fake.canExclusiveCalls, 0);
      expect(fake.lastOutput, 'music');
      expect(fake.lastMuteMedia, isFalse);
      expect(fake.lastMuteSessions, isTrue);
    });

    test('rootless_attach：抓全部应用、逐会话静音原声、不压媒体流音量', () async {
      final fake = _FakeCapture(exclusiveAvailable: true);
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless_attach';
      await m.togglePower();
      expect(fake.canExclusiveCalls, 0);
      expect(fake.startCalls, 1);
      expect(fake.lastOutput, 'music');
      expect(fake.lastMuteMedia, isFalse);
      expect(fake.lastMuteSessions, isTrue);
      expect(fake.lastUids, isEmpty);
      expect(m.captureExclusive, isFalse);
    });

    test('停止捕获：exclusive 归零', () async {
      final fake = _FakeCapture(exclusiveAvailable: true);
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless';
      await m.togglePower();
      expect(m.captureExclusive, isTrue);
      await m.togglePower();
      expect(m.captureExclusive, isFalse);
    });

    test('运行中独占失效（原生推 exclusive=false）：状态跟随且保持捕获', () async {
      final fake = _FakeCapture(exclusiveAvailable: true);
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless';
      await m.togglePower();
      expect(m.captureExclusive, isTrue);
      fake.push(const CaptureStatus(true, null));
      await Future<void>.delayed(Duration.zero);
      expect(m.captureExclusive, isFalse);
      expect(m.captureOn, isTrue, reason: '独占失效不等于停止捕获');
    });

    test('原生推 exclusive=true：状态如实跟随', () async {
      final fake = _FakeCapture(exclusiveAvailable: false);
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless';
      await m.togglePower();
      expect(m.captureExclusive, isFalse);
      fake.push(const CaptureStatus(true, null, exclusive: true));
      await Future<void>.delayed(Duration.zero);
      expect(m.captureExclusive, isTrue);
    });
  });

  group('AppModel.togglePower Shizuku（B5b）', () {
    test('就绪 + 白名单：按 uids 启动捕获并逐会话静音原声', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless_shizuku';
      m.androidModeProbe =
          const ModeProbeResult(shizukuRunning: true, shizukuGranted: true);
      m.config.androidCaptureUids = [10086, 10010];
      await m.togglePower();
      expect(fake.startCalls, 1);
      expect(fake.lastUids, [10086, 10010]);
      expect(fake.lastOutput, 'music');
      expect(fake.lastMuteMedia, isFalse);
      expect(fake.lastMuteSessions, isTrue);
    });

    test('未就绪：回退全量附加（空 uids + 逐会话静音原声）并如实提示', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless_shizuku';
      m.config.androidCaptureUids = [10086];
      await m.togglePower();
      expect(fake.startCalls, 1);
      expect(fake.lastUids, isEmpty, reason: '未就绪必须回退全量捕获');
      expect(fake.lastMuteSessions, isTrue);
    });

    test('Root 模式：不发起捕获（走效果 attach，尚未实装）', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'root';
      await m.togglePower();
      expect(fake.startCalls, 0);
      expect(m.captureOn, isFalse);
    });

    test('正常从通知栏停捕获（error=null）：captureOn 归零且回置 bypass=true', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      await m.togglePower();
      expect(m.captureOn, isTrue);
      expect(m.bypass, isFalse);

      fake.push(const CaptureStatus(false, null, exclusive: false));
      await Future<void>.delayed(Duration.zero);
      expect(m.captureOn, isFalse);
      expect(m.bypass, isTrue);
    });

    test('AppModel.dispose() 释放仍在运行的捕获', () async {
      final fake = _FakeCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      m.engineHandle = 0x1234;
      await m.togglePower();
      expect(m.captureOn, isTrue);
      final beforeStop = fake.stopCalls;

      m.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(m.captureOn, isFalse);
      expect(fake.stopCalls, greaterThan(beforeStop));
    });

    test('旧 start 被新 start 取代且新失败：无主捕获必须 stop', () async {
      final fake = _DeferredCapture();
      final m = AppModel(testing: true, audioCapture: fake);
      addTearDown(m.dispose);
      m.engineHandle = 0x1234;
      m.audioMode = 'rootless';

      final first = m.togglePower();
      await Future<void>.delayed(Duration.zero);
      final second = m.togglePower();
      await Future<void>.delayed(Duration.zero);
      expect(fake.pending.length, 2);

      fake.pending[0].complete(const CaptureStartResult.ok());
      await first;
      expect(fake.stopCalls, 0, reason: '第二次 start 仍在飞，由它结算');

      fake.pending[1].complete(
        const CaptureStartResult(false, 'start_failed'),
      );
      await second;
      await Future<void>.delayed(Duration.zero);
      expect(fake.stopCalls, greaterThanOrEqualTo(1),
          reason: '新 start 失败后旧 started=true 捕获不能成孤儿');
      expect(m.captureOn, isFalse);
    });
  });
}
