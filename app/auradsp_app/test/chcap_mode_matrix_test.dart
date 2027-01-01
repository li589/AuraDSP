// chcap_mode_matrix_test.dart — 第四十五轮 S2/S3：分模式声道
// 能力矩阵（状态侧唯一权威 _capabilityChForMode，经显示钳制面
// displayChannelCount 观测——与 isolate 生效口径同源）。
//
// 背景：r44 把桥 viz 流几何喂进钳制器形成棘轮死锁（VAIO 切
// 7.1 回 2.0、5.1 后回不去）。r45 能力只认设备事实：
// sysapo=选中端点 / vb=协商 / capture 链=min{入，出} /
// vaio 链=min{8, VAIO 端点自身格式}（第 9 轮：镜像端点不参与钳制） /
// asio 与 auto 不由状态侧钳。
import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:auradsp_app/engine/local_channel_policy.dart';
import 'package:auradsp_app/platform/platform_profile.dart';

const _in20 = '{0.0.1.00000000}.{aaaaaaa1-0000-0000-0000-000000000001}';
const _out20 = '{0.0.0.00000000}.{bbbbbbb2-0000-0000-0000-000000000002}';
const _out71 = '{0.0.0.00000000}.{ccccccc3-0000-0000-0000-000000000003}';

AppModel _vaioModel({String outName = '', int outCh = 0}) {
  final m = AppModel(testing: true);
  m.audioMode = 'vaio';
  m.config.audioMode = 'vaio';
  m.config.modeCategory = 'pipeline';
  m.config.pipelineInput = 'vaio';
  m.config.pipelineOutput = 'vaio';
  m.config.vaioOutputEndpoint = outName;
  m.wasapiDevices = outName.isEmpty
      ? const []
      : [
          AudioDeviceItem(
              id: _out71, name: outName, isRender: true, ch: outCh),
        ];
  m.setChannelsCountMode(1);
  return m;
}

void main() {
  group('isolate 生效声道重派', () {
    test('APP1-06 能力为空时下发清除值 8，撤销旧模式钳制', () {
      expect(capabilityCommandChannels(null), 8);
      expect(capabilityCommandChannels(2), 2);
      expect(capabilityCommandChannels(6), 6);
    });

    test('8→6 能力钳制把 6 发给 ASIO，且不改写用户 8', () {
      final applied = <int>[];
      final apo = <double>[];
      final asio = <double>[];
      final bridge = <double>[];
      dispatchChannelsToCapability(
        userChCount: 8,
        capabilityCh: 6,
        applyEngineChannels: (ch) {
          applied.add(ch);
          return ch;
        },
        publishApo: apo.add,
        publishAsio: asio.add,
        publishBridge: bridge.add,
      );
      expect(applied, [6]);
      expect(apo, [6.0]);
      expect(asio, [6.0]);
      expect(bridge, [6.0]);
    });

    test('ASIO 序列化使用生效 6，镜像仍保留用户 8', () {
      final mirror = <String, ({bool isFloat, double value})>{
        'channels.count': (isFloat: false, value: 8.0),
      };
      expect(
        serializeAsioParamPayload(mirror, const {}, effectiveChannels: 6),
        'channels.count=6',
      );
      expect(mirror['channels.count']!.value, 8.0);
    });
  });

  group('第四十五轮 S2：分模式声道能力矩阵', () {
    test('VAIO 未选输出端点：本体 8，不钳（症状 1 回归）', () {
      final m = _vaioModel();
      m.setChannelsCount(8);
      expect(m.displayChannelCount, 8);
    });

    test('VAIO 镜像端点双声道：不参与主链能力钳制（第 9 轮）', () {
      final m = _vaioModel(outName: 'Stereo Speakers', outCh: 2);
      m.setChannelsCount(8);
      expect(m.displayChannelCount, 8);
    });

    test('VAIO 输出端点 7.1：设 8 得 8、设 6 得 6（症状 3 回归）', () {
      final m = _vaioModel(outName: '7.1 Speakers', outCh: 8);
      m.setChannelsCount(8);
      expect(m.displayChannelCount, 8);
      m.setChannelsCount(6);
      expect(m.displayChannelCount, 6);
      m.setChannelsCount(8);
      expect(m.displayChannelCount, 8);
    });

    // 2026-12-02 user 口径补齐：VAIO 伴随监听模式的生效声道 =
    // min{输入（VAIO 端点自身格式）, 输出（监听端点）, 用户设置}。
    // 此前 VAIO 链只取监听输出一侧，VAIO 端点被系统设成 2 声道
    // 时能力仍报 8。此用例：监听端点 7.1、VAIO 端点格式 2 声道
    // → 能力必须钳到 2。
    test('VAIO 端点自身格式 2 声道：按端点 min 钳到 2', () {
      final m = _vaioModel(outName: '7.1 Speakers', outCh: 8);
      m.wasapiDevices = const [
        AudioDeviceItem(
            id: _out71, name: '7.1 Speakers', isRender: true, ch: 8),
        AudioDeviceItem(
            id: '{0.0.0.00000000}.{ddddddd4-0000-0000-0000-000000000004}',
            name: 'AuraVAIO Virtual Speaker',
            isRender: true,
            ch: 2),
      ];
      m.setChannelsCount(8);
      expect(m.displayChannelCount, 2);
    });

    test('capture 链（WASAPI 入+出）：取两设备 min', () {
      final m = AppModel(testing: true);
      m.audioMode = 'vaio'; // 管线合成模式 id（链由 in/out 决定）
      m.config.audioMode = 'vaio';
      m.config.modeCategory = 'pipeline';
      m.config.pipelineInput = 'wasapi';
      m.config.pipelineOutput = 'wasapi';
      m.config.pipelineInputDevice = _in20;
      m.config.pipelineOutputDevice = _out71;
      m.wasapiDevices = const [
        AudioDeviceItem(id: _in20, name: 'In', isRender: false, ch: 2),
        AudioDeviceItem(id: _out71, name: 'Out', isRender: true, ch: 8),
      ];
      m.setChannelsCountMode(1);
      m.setChannelsCount(8);
      expect(m.displayChannelCount, 2); // 入侧 2 为低
      // 入换 8、出换 6：低侧轮到输出。
      m.config.pipelineOutputDevice = _out20;
      m.wasapiDevices = const [
        AudioDeviceItem(id: _in20, name: 'In', isRender: false, ch: 8),
        AudioDeviceItem(id: _out20, name: 'Out', isRender: true, ch: 6),
      ];
      expect(m.displayChannelCount, 6);
    });

    test('VB：未协商不钳（8），协商 6 后钳到 6（S3）', () {
      final m = AppModel(testing: true);
      m.audioMode = 'vbcallback';
      m.config.audioMode = 'vbcallback';
      m.config.modeCategory = 'attachment';
      m.setChannelsCountMode(1);
      m.setChannelsCount(8);
      expect(m.displayChannelCount, 8);
      m.vbNegotiatedCh = 6;
      expect(m.displayChannelCount, 6);
      m.vbNegotiatedCh = 8;
      expect(m.displayChannelCount, 8);
    });

    // 2026-12-10 偶发「进 VB 后恒双声道」配套：协商宽必须随离开
    // VB 清空（契约 null = 桥未运行）。旧实现只在心跳里更新，
    // 桥若未跑到下一条状态，再进 VB 会带旧宽当能力。
    test('离开 VB 清空协商宽，再进入按未协商（8）起步', () {
      final m = AppModel(testing: true);
      m.audioMode = 'vbcallback';
      m.config.audioMode = 'vbcallback';
      m.config.modeCategory = 'attachment';
      m.config.attachmentMode = AudioModes.attachVoicemeeterApi;
      m.setChannelsCountMode(1);
      m.setChannelsCount(8);
      m.vbNegotiatedCh = 6;
      expect(m.displayChannelCount, 6);
      m.setAudioMode('vaio');
      expect(m.vbNegotiatedCh, isNull);
      expect(m.displayChannelCount, 8);
    });

    test('手动值高于能力：effectiveManualChannelCount 诚实钳到能力', () {
      final m = _vaioModel(outName: 'Stereo Speakers', outCh: 2);
      m.wasapiDevices = const [
        AudioDeviceItem(
            id: _out20, name: 'Stereo Speakers', isRender: true, ch: 2),
        AudioDeviceItem(
            id: '{0.0.0.00000000}.{eeeeeee5-0000-0000-0000-000000000005}',
            name: '扬声器 (AuraVAIO Virtual Audio Device)',
            isRender: true,
            ch: 2),
      ];
      m.setChannelsCount(8);
      expect(m.effectiveManualChannelCount, 2);
      m.setChannelsCount(6);
      expect(m.effectiveManualChannelCount, 2);
      m.setChannelsCount(2);
      expect(m.effectiveManualChannelCount, 2);
    });

    test('ASIO 链：状态侧不钳（isolate 预置为真源）', () {
      final m = AppModel(testing: true);
      m.audioMode = 'asio';
      m.config.audioMode = 'asio';
      m.config.modeCategory = 'pipeline';
      m.config.pipelineInput = 'wasapi';
      m.config.pipelineOutput = 'asio_client';
      m.setChannelsCountMode(1);
      m.setChannelsCount(8);
      expect(m.displayChannelCount, 8);
    });
  }, skip: PlatformProfile.isWindows ? false : '声道能力矩阵/APO 三态为 Windows 管线语义，非 Windows 不执行');

  group('第四十六轮 S1：流真值按生效宽钳制', () {
    AppModel sysapo({required int epCh, required int mode, int count = 8}) {
      final m = AppModel(testing: true);
      m.audioMode = 'sysapo';
      m.config.audioMode = 'sysapo';
      m.apoKnownEndpoints = [
        {'id': _out71, 'name': 'Test EP'},
      ];
      m.config.apoTargetEndpoint = _out71;
      m.wasapiDevices = [
        AudioDeviceItem(id: _out71, name: 'Test EP', isRender: true, ch: epCh),
      ];
      m.setChannelsCountMode(mode);
      m.setChannelsCount(count);
      return m;
    }

    test('APO 手动 5.1 + 7.1 端点：流报 8 显示钳到 6（反馈 2）', () {
      final m = sysapo(epCh: 8, mode: 1, count: 6);
      expect(m.clampStreamChForDisplay(8), 6);
      m.noteStreamChannelCount(8);
      expect(m.displayChannelCount, 6);
    });

    test('APO 手动 7.1：流报 8 显示 8；改数即变（反馈 1）', () {
      final m = sysapo(epCh: 8, mode: 1, count: 8);
      expect(m.clampStreamChForDisplay(8), 8);
      m.setChannelsCount(4);
      expect(m.clampStreamChForDisplay(8), 4);
    });

    test('APO 自动：流宽不超端点能力时原样', () {
      final m = sysapo(epCh: 8, mode: 0);
      expect(m.clampStreamChForDisplay(8), 8);
      expect(m.clampStreamChForDisplay(6), 6);
    });

    test('VAIO 手动 5.1 未选输出：流报 8 钳到 6', () {
      final m = _vaioModel();
      m.setChannelsCount(6);
      expect(m.clampStreamChForDisplay(8), 6);
    });
  }, skip: PlatformProfile.isWindows ? false : '声道能力矩阵/APO 三态为 Windows 管线语义，非 Windows 不执行');

  group('第四十六轮 S3：APO 三态状态机（状态层）', () {
    test('排队切换：空→勾→空', () {
      final m = AppModel(testing: true);
      m.toggleApoChecked(_out71, true);
      expect(m.apoCheckedEndpoints.contains(_out71), isTrue);
      m.toggleApoChecked(_out71, false);
      expect(m.apoCheckedEndpoints.contains(_out71), isFalse);
    });

    test('未附加端点不接受锁定', () {
      final m = AppModel(testing: true);
      m.toggleApoLocked(_out71);
      expect(m.apoLockedEndpoints.contains(_out71), isFalse);
    });

    test('已附加端点锁定可逆（第四十七轮 S1：叉再点回暗勾）', () {
      final m = AppModel(testing: true);
      m.apoInstalledEndpoints = [
        {'EndpointId': _out71, 'DeviceName': 'Test EP'},
      ];
      expect(m.apoEndpointAttached(_out71), isTrue);
      m.toggleApoLocked(_out71);
      expect(m.apoLockedEndpoints.contains(_out71), isTrue);
      m.toggleApoLocked(_out71);
      expect(m.apoLockedEndpoints.contains(_out71), isFalse);
    });

    test('一键卸载只卸带叉（第四十八轮 S2：目标集=锁定∩已附加）', () {
      final m = AppModel(testing: true);
      m.apoInstalledEndpoints = [
        {'EndpointId': _out71, 'DeviceName': 'EP A'},
        {'EndpointId': _in20, 'DeviceName': 'EP B'},
      ];
      // 都没标叉：目标集为空（不卸任何端点）
      expect(m.apoDetachLockedTargets(), isEmpty);
      // 只标 B：目标集只有 B，A 保持已附加
      m.toggleApoLocked(_in20);
      expect(m.apoDetachLockedTargets(), [_in20]);
      // A 也标叉：两者都进目标集
      m.toggleApoLocked(_out71);
      expect(m.apoDetachLockedTargets().toSet(), {_out71, _in20});
      // A 取消标叉：又只剩 B
      m.toggleApoLocked(_out71);
      expect(m.apoDetachLockedTargets(), [_in20]);
    });
  }, skip: PlatformProfile.isWindows ? false : '声道能力矩阵/APO 三态为 Windows 管线语义，非 Windows 不执行');
}
