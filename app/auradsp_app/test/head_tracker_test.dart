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
      data.setFloat64(0, 42.5, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), 42.5);
    });

    test('parses 6-float packet', () {
      final data = ByteData(24);
      data.setFloat32(0, -17.25, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), -17.25);
    });

    test('clamps yaw to +/-180', () {
      final data = ByteData(48);
      data.setFloat64(0, 999.0, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), 180.0);
      data.setFloat64(0, -999.0, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), -180.0);
    });

    test('rejects short/invalid packets', () {
      expect(parseOpenTrackYaw(List<int>.filled(8, 0)), isNull);
      final data = ByteData(48);
      data.setFloat64(0, double.nan, Endian.little);
      expect(parseOpenTrackYaw(data.buffer.asUint8List()), isNull);
    });
  });

  group('OpenTrack 6DoF pitch/roll parser', () {
    test('parses 6-double yaw/pitch/roll', () {
      final data = ByteData(48);
      for (var i = 0; i < 6; i++) {
        data.setFloat64(i * 8, 0.0, Endian.little);
      }
      data.setFloat64(0, 12.5, Endian.little);
      data.setFloat64(8, -7.5, Endian.little);
      data.setFloat64(16, 3.0, Endian.little);
      final pose = parseOpenTrackPose(data.buffer.asUint8List());
      expect(pose, isNotNull);
      expect(pose!.yaw, 12.5);
      expect(pose.pitch, -7.5);
      expect(pose.roll, 3.0);
    });

    test('parses 6-float packet and clamps pitch/roll to +/-80', () {
      final data = ByteData(24);
      data.setFloat32(0, -170.0, Endian.little);
      data.setFloat32(4, 120.0, Endian.little);
      data.setFloat32(8, -120.0, Endian.little);
      final pose = parseOpenTrackPose(data.buffer.asUint8List());
      expect(pose!.yaw, -170.0);
      expect(pose.pitch, 80.0);
      expect(pose.roll, -80.0);
    });

    test('rejects non-finite pitch/roll', () {
      final data = ByteData(48);
      data.setFloat64(0, 10.0, Endian.little);
      data.setFloat64(8, double.infinity, Endian.little);
      data.setFloat64(16, 0.0, Endian.little);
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
}
