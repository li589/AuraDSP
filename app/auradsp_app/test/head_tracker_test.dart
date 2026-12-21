import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/head_tracker.dart';

/// 条件轮询（TST2-51）：超时必须判红——旧版静默 return，
/// 条件永不成立时靠后续断言兜底，多处还没有终断言。
Future<void> _until(bool Function() cond, {int timeoutMs = 3000}) async {
  final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('_until 超时（${timeoutMs}ms）：条件未成立');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('OpenTrack UDP yaw parser', () {
    test('parses 6-double packet', () {
      final data = ByteData(48);
      data.setFloat64(0, 5.0, Endian.little); // x 平移（cm）不消费
      data.setFloat64(24, 42.5, Endian.little); // yaw
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), 42.5);
    });

    test('parses 6-float packet', () {
      final data = ByteData(24);
      data.setFloat32(0, -3.0, Endian.little); // x
      data.setFloat32(12, -17.25, Endian.little); // yaw
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), -17.25);
    });

    test('clamps yaw to +/-180', () {
      final data = ByteData(48);
      data.setFloat64(24, 999.0, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), 180.0);
      data.setFloat64(24, -999.0, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), -180.0);
    });

    test('rejects short/invalid packets', () {
      expect(parseOpenTrackYaw(List<int>.filled(8, 0)), isNull);
      final data = ByteData(48);
      data.setFloat64(24, double.nan, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), isNull);
    });
  });

  group('OpenTrack 6DoF pitch/roll parser', () {
    test('parses 6-double yaw/pitch/roll', () {
      final data = ByteData(48);
      for (var i = 0; i < 6; i++) {
        data.setFloat64(i * 8, 0.0, Endian.little);
      }
      // OpenTrack 真实布局 x,y,z,yaw,pitch,roll（RV18-APP-01）
      data.setFloat64(0, 10.0, Endian.little); // x cm
      data.setFloat64(8, -4.0, Endian.little); // y cm
      data.setFloat64(16, 2.0, Endian.little); // z cm
      data.setFloat64(24, 12.5, Endian.little); // yaw
      data.setFloat64(32, -7.5, Endian.little); // pitch
      data.setFloat64(40, 3.0, Endian.little); // roll
      final pose = parseOpenTrackPose(data.buffer.asUint8List());
      expect(pose, isNotNull);
      expect(pose!.yaw, 12.5);
      expect(pose.pitch, -7.5);
      expect(pose.roll, 3.0);
    });

    test('parses 6-float packet and clamps pitch/roll to +/-80', () {
      final data = ByteData(24);
      data.setFloat32(0, 8.0, Endian.little); // x
      data.setFloat32(12, -170.0, Endian.little); // yaw
      data.setFloat32(16, 120.0, Endian.little); // pitch
      data.setFloat32(20, -120.0, Endian.little); // roll
      final pose = parseOpenTrackPose(data.buffer.asUint8List());
      expect(pose!.yaw, -170.0);
      expect(pose.pitch, 80.0);
      expect(pose.roll, -80.0);
    });

    test('rejects non-finite pitch/roll', () {
      final data = ByteData(48);
      data.setFloat64(24, 10.0, Endian.little);
      data.setFloat64(32, double.infinity, Endian.little);
      data.setFloat64(40, 0.0, Endian.little);
      expect(parseOpenTrackPose(data.buffer.asUint8List()), isNull);
    });
  });

  group('启停一致性（APP-1 / APP-2，2026-11-30 增量审查）', () {
    test('APP-2: stop() during a pending start() wins', () async {
      final tracker = HeadTracker();
      final started = tracker.start(port: 0, onYaw: (_) {});
      // bind 尚在途时立刻 stop —— 旧实现里 _socket 还是 null，
      // stop 是空操作，bind 落地后跟踪器照样常驻监听。
      await tracker.stop();
      final ok = await started;
      expect(ok, isFalse, reason: '被 stop 取代的 start 不得报成功');
      expect(tracker.isRunning, isFalse);
    });

    test('APP-2: a later start() supersedes an in-flight start()', () async {
      final tracker = HeadTracker();
      final first = tracker.start(port: 0, onYaw: (_) {});
      final second = tracker.start(port: 0, onYaw: (_) {});
      expect(await first, isFalse);
      expect(await second, isTrue);
      expect(tracker.isRunning, isTrue);
      await tracker.stop();
      expect(tracker.isRunning, isFalse);
    });

    // params 回读处理器对载荷形状有硬要求（多处无条件 cast），
    // 必须发完整载荷——形状与 param_schema_test 的 fakeParamsMsg 对齐。
    Map<String, Object> paramsMsg(int headTrack) => {
          'evt': 'params',
          'bassEnable': 1,
          'bassGain': 6.0,
          'reverbPreset': 2,
          'stereoMix': 0.5,
          'eqEnable': 1,
          'postGain': -2.0,
          'limiterEnable': 1,
          'channelsMode': 0,
          'lpEnable': 1,
          'lpStatus': 1,
          'convEnable': 0,
          'convReady': 0,
          'convFrames': 0,
          'convChannels': 0,
          'convSrcRate': 0,
          'convPeak': 0.0,
          'tubeEnable': 1,
          'xfeedEnable': 1,
          'stereoBandUsed': 1,
          'convMix': 1.0,
          'ddcEnable': 0,
          'ddcReady': 0,
          'shelfEnable': 1,
          'shelfFreq': 120.0,
          'shelfGain': 3.0,
          'bassmonoEnable': 1,
          'bassmonoFreq': 150.0,
          'haasEnable': 1,
          'haasDelay': 15.0,
          'haasMix': 0.8,
          'haasSide': 1,
          'inputGain': 2.5,
          'inputBalanceL': 0.9,
          'inputBalanceR': 0.85,
          'tubeGain': 8.0,
          'stereoEnable': 1,
          'stereoBands': [0.1, 0.2, 0.3, 0.4, 0.5],
          'fvRoomSize': 1.5,
          'fvWidth': 1.8,
          'eqBandsCount': 10,
          'eqFilter': 1,
          'eqInterp': 1,
          'eqQ': 3.2,
          'bassMode': 2,
          'bassIntensity': 0.75,
          'lpParams': [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8],
          'chainOrder': 'tube,comp,bass,eq,reverb,post',
          'spatialHeadTrack': headTrack,
        };

    test('APP-1: engine readback flipping spatialHeadTrack syncs the tracker',
        () async {
      final m = AppModel(testing: true);
      m.setSpatialHeadTrack(true);
      await _until(() => m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isTrue);

      // 引擎回读把字段翻成关：跟踪器必须跟随停止（旧实现只写字段，
      // UDP 4242 继续监听并回写方位，UI 显示关、实际在跟踪）。
      m.handleMessageForTesting(paramsMsg(0));
      expect(m.spatialHeadTrack, isFalse);
      expect(m.headTrackerRunningForTesting, isFalse);

      // 反向：回读翻成开，跟踪器应启动。
      m.handleMessageForTesting(paramsMsg(1));
      expect(m.spatialHeadTrack, isTrue);
      await _until(() => m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isTrue);

      m.setSpatialHeadTrack(false);
      await _until(() => !m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isFalse);
    });
  });

  group('RV18-APP-05 并发 start/改端口', () {
    test('bind 在途时改端口，最终监听新端口且头追保持开', () async {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.setHeadTrackerPort(45901);
      m.setSpatialHeadTrack(true);
      // bind 尚在途立刻改端口：旧实现只在 isRunning 时重启，
      // 新端口永不生效。
      m.setHeadTrackerPort(45902);
      await _until(() => m.headTrackerBoundPortForTesting == 45902);
      expect(m.spatialHeadTrack, isTrue,
          reason: '被取代的先发 start 失败不得关掉后发者');
      m.setSpatialHeadTrack(false);
    });

    test('快速开→关→开收尾为开且监听在位', () async {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.setHeadTrackerPort(45903);
      m.setSpatialHeadTrack(true);
      m.setSpatialHeadTrack(false);
      m.setSpatialHeadTrack(true);
      await _until(() => m.headTrackerRunningForTesting);
      // 给先发 start 的失败回调落定窗口，字段不得被误关。
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(m.spatialHeadTrack, isTrue);
      expect(m.headTrackerRunningForTesting, isTrue);
      m.setSpatialHeadTrack(false);
    });
  });

  group('R-H04 契约钉死（快速开关 / 预设应用 / 回读无回声）', () {
    // 与 APP-1 组同形状的完整回读载荷（处理器多处无条件 cast）。
    Map<String, Object> paramsMsg(int headTrack) => {
          'evt': 'params',
          'bassEnable': 1,
          'bassGain': 6.0,
          'reverbPreset': 2,
          'stereoMix': 0.5,
          'eqEnable': 1,
          'postGain': -2.0,
          'limiterEnable': 1,
          'channelsMode': 0,
          'lpEnable': 1,
          'lpStatus': 1,
          'convEnable': 0,
          'convReady': 0,
          'convFrames': 0,
          'convChannels': 0,
          'convSrcRate': 0,
          'convPeak': 0.0,
          'tubeEnable': 1,
          'xfeedEnable': 1,
          'stereoBandUsed': 1,
          'convMix': 1.0,
          'ddcEnable': 0,
          'ddcReady': 0,
          'shelfEnable': 1,
          'shelfFreq': 120.0,
          'shelfGain': 3.0,
          'bassmonoEnable': 1,
          'bassmonoFreq': 150.0,
          'haasEnable': 1,
          'haasDelay': 15.0,
          'haasMix': 0.8,
          'haasSide': 1,
          'inputGain': 2.5,
          'inputBalanceL': 0.9,
          'inputBalanceR': 0.85,
          'tubeGain': 8.0,
          'stereoEnable': 1,
          'stereoBands': [0.1, 0.2, 0.3, 0.4, 0.5],
          'fvRoomSize': 1.5,
          'fvWidth': 1.8,
          'eqBandsCount': 10,
          'eqFilter': 1,
          'eqInterp': 1,
          'eqQ': 3.2,
          'bassMode': 2,
          'bassIntensity': 0.75,
          'lpParams': [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8],
          'chainOrder': 'tube,comp,bass,eq,reverb,post',
          'spatialHeadTrack': headTrack,
        };

    test('快速开→关连打后状态收敛且无孤儿监听（关后可再开）', () async {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      // 8 次快速翻转、以关收尾：bind 在途的 start 必须被后续
      // stop 压掉，最终字段与监听状态都为关。
      for (var i = 0; i < 8; i++) {
        m.setSpatialHeadTrack(i.isEven);
      }
      await _until(() => !m.headTrackerRunningForTesting);
      // 采样观察窗口：给在途 bind 落定的机会，期间监听不得
      // 迟到复活（「一段时间不发生」只能采样观察，不能轮询到真）。
      final observeUntil =
          DateTime.now().add(const Duration(milliseconds: 200));
      while (DateTime.now().isBefore(observeUntil)) {
        expect(m.headTrackerRunningForTesting, isFalse,
            reason: '快速关后监听不得迟到复活');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(m.spatialHeadTrack, isFalse);
      expect(m.headTrackerRunningForTesting, isFalse,
          reason: '快速关后不得有孤儿 UDP 监听残留');

      // 再开能成功 bind = 上一个 socket 已确实释放（无孤儿占位）。
      m.setSpatialHeadTrack(true);
      await _until(() => m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isTrue);
      m.setSpatialHeadTrack(false);
      await _until(() => !m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isFalse);
    });

    test('预设快照/应用带动跟踪器启停（hostOwned 经 spec setter）', () async {
      final src = AppModel(testing: true);
      addTearDown(src.dispose);
      src.setSpatialHeadTrack(true);
      await _until(() => src.headTrackerRunningForTesting);
      final snapOn = PresetLibrary.snapshot(src, name: 'h04-on');
      src.setSpatialHeadTrack(false);
      await _until(() => !src.headTrackerRunningForTesting);
      final snapOff = PresetLibrary.snapshot(src, name: 'h04-off');

      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      expect(m.spatialHeadTrack, isFalse);
      PresetLibrary.apply(m, snapOn);
      expect(m.spatialHeadTrack, isTrue);
      await _until(() => m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isTrue,
          reason: '应用含 headTrack=1 的预设必须启动跟踪器');

      PresetLibrary.apply(m, snapOff);
      expect(m.spatialHeadTrack, isFalse);
      await _until(() => !m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isFalse,
          reason: '应用 headTrack=0 的预设必须停止跟踪器');
    });

    test('回读翻转只同步跟踪器、不回发 DSP 写入（无回声）', () async {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.setSpatialHeadTrack(true);
      await _until(() => m.headTrackerRunningForTesting);
      expect(m.debugPendingSentIds, contains('spatial.headtrack'),
          reason: '用户开启应产生一次真实下发（oracle 自检）');
      // 引擎 ACK 消费待确认项。
      m.handleMessageForTesting(
          {'evt': 'paramResult', 'rc': 0, 'id': 'spatial.headtrack'});
      expect(m.debugPendingSentIds, isNot(contains('spatial.headtrack')));

      // 回读翻成关：字段与跟踪器跟随，但不得回发 setInt。
      m.handleMessageForTesting(paramsMsg(0));
      expect(m.spatialHeadTrack, isFalse);
      await _until(() => !m.headTrackerRunningForTesting);
      expect(m.debugPendingSentIds, isNot(contains('spatial.headtrack')),
          reason: '回读镜像不得回声写入引擎');

      // 回读翻成开：同理。
      m.handleMessageForTesting(paramsMsg(1));
      expect(m.spatialHeadTrack, isTrue);
      await _until(() => m.headTrackerRunningForTesting);
      expect(m.debugPendingSentIds, isNot(contains('spatial.headtrack')),
          reason: '回读镜像不得回声写入引擎');

      m.setSpatialHeadTrack(false);
      await _until(() => !m.headTrackerRunningForTesting);
      expect(m.headTrackerRunningForTesting, isFalse);
    });
  });

  group('L-33 关闭/开启自动跟随一并清侧倾（2026-12-20）', () {
    test('关闭后侧倾归零；方位/俯仰（有手动滑块）保持原值', () async {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.setHeadTrackerPort(45905);
      m.setSpatialHeadRoll(-37.5);
      m.setSpatialHeadAzim(15.0);
      m.setSpatialHeadPitch(-6.0);
      expect(m.spatialHeadRoll, -37.5, reason: '前提：侧倾非零');

      m.setSpatialHeadTrack(false);
      // 侧倾没有手动控件：保留上次值 = 引擎持续应用一个用户无从修正的倾斜。
      expect(m.spatialHeadRoll, 0.0, reason: '关闭自动跟随后侧倾必须清零');
      expect(m.spatialHeadAzim, 15.0, reason: '方位有滑块，不受影响');
      expect(m.spatialHeadPitch, -6.0, reason: '俯仰有滑块，不受影响');
      expect(m.debugPendingSentIds, contains('spatial.headroll'),
          reason: '清零必须真实下发引擎');
    });

    test('开启时三轴都归零（收到跟踪数据前保持 0°）', () async {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.setHeadTrackerPort(45906);
      m.setSpatialHeadRoll(22.0);
      m.setSpatialHeadAzim(15.0);
      m.setSpatialHeadPitch(-6.0);

      m.setSpatialHeadTrack(true);
      expect(m.spatialHeadRoll, 0.0);
      expect(m.spatialHeadAzim, 0.0);
      expect(m.spatialHeadPitch, 0.0);
      m.setSpatialHeadTrack(false);
      await _until(() => !m.headTrackerRunningForTesting);
    });
  });

  group('APP-37 回中丢弃节流队列里的旧姿态（批 D17，2026-12-21）', () {
    test('回中前已排队的那一帧不再派发', () async {
      final tracker = HeadTracker();
      final yaws = <double>[];
      expect(await tracker.start(port: 45907, onYaw: yaws.add), isTrue);
      addTearDown(tracker.stop);
      final sender =
          await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(sender.close);
      Uint8List packet(double yaw) {
        final data = ByteData(48);
        for (var i = 0; i < 6; i++) {
          data.setFloat64(i * 8, 0.0, Endian.little);
        }
        data.setFloat64(24, yaw, Endian.little);
        return data.buffer.asUint8List();
      }

      void send(double yaw) {
        sender.send(packet(yaw), InternetAddress.loopbackIPv4, tracker.boundPort!);
      }

      // 回环 UDP 偶发丢包（实测 3 次里有 1 次整秒收不到）：每一步都重发到
      // 前提成立，不赌「一发必到」。
      Future<void> sendUntil(bool Function() ready, double yaw) async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (!ready()) {
          if (DateTime.now().isAfter(deadline)) {
            fail('收包异常：5s 内前提未成立');
          }
          send(yaw);
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      // 1. 首包立即派发。
      await sendUntil(() => yaws.isNotEmpty, 10.0);
      // 2. 等节流窗口过去，下一包又能立即派发。
      await Future<void>.delayed(const Duration(milliseconds: 60));
      // 3. 连发 20°：落在窗口里的那包被压进节流队列——用探针确认「确有
      // 排队帧」，不靠 sleep 猜收包时机。
      await sendUntil(
          () => yaws.length >= 2 && tracker.hasPendingPoseForTesting, 20.0);
      final dispatchedBefore = yaws.length;
      tracker.recenter();
      expect(tracker.hasPendingPoseForTesting, isFalse,
          reason: '回中必须丢弃队列里按旧偏移算好的那一帧');
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(yaws.length, dispatchedBefore,
          reason: '回中前排队的 20°（按旧偏移算好）不得在新零点后再派发');

      // 4. 回中之后的新包照常派发，且按新零点（20°）归零。
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final before = yaws.length;
      await sendUntil(() => yaws.length > before, 20.0);
      expect(yaws.last, closeTo(0.0, 1e-9));
    });
  });
}
