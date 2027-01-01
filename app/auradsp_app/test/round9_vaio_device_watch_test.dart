// 第 9 轮 W-03：VAIO/WASAPI 设备与格式热跟随、虚拟麦克风自激守卫口径、
// 非 7.1 系统配置下的声道能力钳制。
import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

const _voicemeeterIn1 = '{0.0.0.00000000}.{cd39f242-b935-4940-8b30-f6a1cec602f0}';
const _voicemeeterInput = '{0.0.0.00000000}.{fc054010-3125-44bd-828a-f40f8c9ecaea}';
const _auraVaioRender = '{0.0.0.00000000}.{719fb4d0-255a-4b93-80f9-05b8c2e3ed17}';
const _physicalA = '{0.0.0.00000000}.{aaaaaaaa-1111-2222-3333-444444444444}';
const _physicalB = '{0.0.0.00000000}.{bbbbbbbb-1111-2222-3333-444444444444}';

Map<String, dynamic> _scan({
  required String defaultRender,
  String defaultCapture = '{0.0.1.00000000}.{a4741141-e548-451f-b089-ab97f3c33271}',
  int voicemeeterRate = 48000,
  int voicemeeterCh = 8,
  int vaioCh = 8,
}) =>
    {
      'defaultRender': defaultRender,
      'defaultCapture': defaultCapture,
      'endpoints': [
        {
          'id': _voicemeeterIn1,
          'name': 'Voicemeeter In 1 (VB-Audio Voicemeeter VAIO)',
          'direction': 'render',
          'state': 1,
          'rate': 48000,
          'ch': 8,
          'bits': 24,
        },
        {
          'id': _voicemeeterInput,
          'name': 'Voicemeeter Input (VB-Audio Voicemeeter VAIO)',
          'direction': 'render',
          'state': 1,
          'rate': voicemeeterRate,
          'ch': voicemeeterCh,
          'bits': 24,
        },
        {
          'id': _auraVaioRender,
          'name': '扬声器 (AuraVAIO Virtual Audio Device)',
          'direction': 'render',
          'state': 1,
          'rate': 48000,
          'ch': vaioCh,
          'bits': 16,
        },
        {
          'id': _physicalA,
          'name': '扬声器 (USB Audio Device)',
          'direction': 'render',
          'state': 1,
          'rate': 48000,
          'ch': 2,
          'bits': 16,
        },
        {
          'id': _physicalB,
          'name': '耳机 (D600)',
          'direction': 'render',
          'state': 1,
          'rate': 44100,
          'ch': 2,
          'bits': 16,
        },
      ],
    };

AppModel _model({String input = 'wasapi', String output = 'vaio'}) {
  final m = AppModel(testing: true);
  m.audioMode = 'vaio';
  m.config.audioMode = 'vaio';
  m.config.modeCategory = AudioModes.categoryPipeline;
  m.config.pipelineInput = input;
  m.config.pipelineOutput = output;
  m.config.pipelineInputDevice = '';
  m.config.pipelineOutputDevice = '';
  m.config.monitorMirroring = true;
  m.config.vaioOutputEndpoint = '';
  return m;
}

void main() {
  group('第 9 轮 W-03：默认端点/格式变化热跟随', () {
    test('VAIO 输出链：输入默认 + 默认设备刷新不误判自激，不误停虚拟麦克风', () {
      final m = _model(input: 'wasapi', output: 'vaio');
      addTearDown(m.dispose);
      m.applyDeviceScanForTesting(
          _scan(defaultRender: _voicemeeterIn1), seq: 1);
      m.captureActive = true;
      m.sentPipelineCommandsForTesting.clear();
      m.applyDeviceScanForTesting(
          _scan(defaultRender: _voicemeeterIn1), seq: 2);
      expect(m.captureActive, isTrue,
          reason: '输出轴为 VAIO 时 WASAPI 输出字段只是镜像目标，不得把主链判成自激');
      expect(
          m.sentPipelineCommandsForTesting
              .where((c) => c['cmd'] == 'capturemode' && c['on'] == false),
          isEmpty);
    });

    test('WASAPI-WASAPI 双默认仍是真自激：刷新后停链', () {
      final m = _model(input: 'wasapi', output: 'wasapi');
      addTearDown(m.dispose);
      m.applyDeviceScanForTesting(
          _scan(defaultRender: _voicemeeterIn1), seq: 1);
      m.captureActive = true;
      m.sentPipelineCommandsForTesting.clear();
      m.applyDeviceScanForTesting(
          _scan(defaultRender: _voicemeeterIn1), seq: 2);
      expect(m.captureActive, isFalse);
      expect(
          m.sentPipelineCommandsForTesting.any((c) =>
              c['cmd'] == 'capturemode' && c['on'] == false),
          isTrue);
    });

    test('捕获链运行中系统默认输出切换 → 自动 capturerestart', () {
      final m = _model(input: 'wasapi', output: 'vaio');
      addTearDown(m.dispose);
      m.config.vaioOutputEndpoint = 'Voicemeeter Input (VB-Audio Voicemeeter VAIO)';
      m.applyDeviceScanForTesting(
          _scan(defaultRender: _voicemeeterIn1), seq: 1);
      m.captureActive = true;
      m.sentPipelineCommandsForTesting.clear();
      m.applyDeviceScanForTesting(
          _scan(defaultRender: _physicalA), seq: 2);
      expect(m.captureActive, isTrue);
      expect(
          m.sentPipelineCommandsForTesting
              .where((c) => c['cmd'] == 'capturerestart'),
          isNotEmpty);
    });

    test('镜像端点默认格式变化（48k/8ch → 44.1k/2ch）→ 自动 capturerestart', () {
      final m = _model(input: 'wasapi', output: 'vaio');
      addTearDown(m.dispose);
      m.config.vaioOutputEndpoint = 'Voicemeeter Input (VB-Audio Voicemeeter VAIO)';
      m.applyDeviceScanForTesting(
          _scan(defaultRender: _voicemeeterIn1), seq: 1);
      m.captureActive = true;
      m.sentPipelineCommandsForTesting.clear();
      m.applyDeviceScanForTesting(
          _scan(
            defaultRender: _voicemeeterIn1,
            voicemeeterRate: 44100,
            voicemeeterCh: 2,
          ),
          seq: 2);
      expect(
          m.sentPipelineCommandsForTesting
              .where((c) => c['cmd'] == 'capturerestart'),
          isNotEmpty);
    });

    test('VAIO 桥运行中默认物理输出切换 → 自动 vaiorestart', () {
      final m = _model(input: 'vaio', output: 'vaio');
      addTearDown(m.dispose);
      m.vaioActive = true;
      m.applyDeviceScanForTesting(_scan(defaultRender: _physicalA), seq: 1);
      m.sentPipelineCommandsForTesting.clear();
      m.applyDeviceScanForTesting(_scan(defaultRender: _physicalB), seq: 2);
      expect(
          m.sentPipelineCommandsForTesting
              .where((c) => c['cmd'] == 'vaiorestart'),
          isNotEmpty);
    });

    test('VAIO 桥显式落点格式变化 → 自动 vaiorestart；镜像关时默认变化不重启', () {
      final m = _model(input: 'vaio', output: 'vaio');
      addTearDown(m.dispose);
      m.config.vaioOutputEndpoint = 'Voicemeeter Input (VB-Audio Voicemeeter VAIO)';
      m.vaioActive = true;
      m.applyDeviceScanForTesting(_scan(defaultRender: _physicalA), seq: 1);
      m.sentPipelineCommandsForTesting.clear();
      m.applyDeviceScanForTesting(
          _scan(
            defaultRender: _physicalA,
            voicemeeterRate: 44100,
            voicemeeterCh: 2,
          ),
          seq: 2);
      expect(
          m.sentPipelineCommandsForTesting
              .where((c) => c['cmd'] == 'vaiorestart'),
          isNotEmpty);
      m.sentPipelineCommandsForTesting.clear();
      m.config.monitorMirroring = false;
      m.applyDeviceScanForTesting(_scan(defaultRender: _physicalB), seq: 3);
      expect(
          m.sentPipelineCommandsForTesting
              .where((c) => c['cmd'] == 'vaiorestart'),
          isEmpty);
    });
  });

  group('第 9 轮 W-03：非 7.1 系统配置声道能力口径', () {
    test('VAIO→VAIO 镜像端点为立体声时，能力仍按 VAIO 端点 8ch 不钳制', () {
      final m = _model(input: 'vaio', output: 'vaio');
      addTearDown(m.dispose);
      m.config.vaioOutputEndpoint = 'Voicemeeter Input (VB-Audio Voicemeeter VAIO)';
      m.applyDeviceScanForTesting(
          _scan(
            defaultRender: _physicalA,
            voicemeeterCh: 2,
            vaioCh: 8,
          ),
          seq: 1);
      m.config.channelsCountMode = 1;
      m.config.channelsCount = 8;
      expect(m.effectiveManualChannelCount, 8);
    });

    test('WASAPI→VAIO 输入 8ch、镜像 2ch 时，虚拟麦克风能力按 8ch', () {
      final m = _model(input: 'wasapi', output: 'vaio');
      addTearDown(m.dispose);
      m.config.pipelineInputDevice = _voicemeeterIn1;
      m.config.vaioOutputEndpoint = 'Voicemeeter Input (VB-Audio Voicemeeter VAIO)';
      m.applyDeviceScanForTesting(
          _scan(
            defaultRender: _physicalA,
            voicemeeterCh: 2,
            vaioCh: 8,
          ),
          seq: 1);
      m.config.channelsCountMode = 1;
      m.config.channelsCount = 8;
      expect(m.effectiveManualChannelCount, 8);
    });

    test('VAIO→WASAPI 物理主路 2ch 时仍按主路钳制为 2ch', () {
      final m = _model(input: 'vaio', output: 'wasapi');
      addTearDown(m.dispose);
      m.config.vaioOutputEndpoint = 'Voicemeeter Input (VB-Audio Voicemeeter VAIO)';
      m.applyDeviceScanForTesting(
          _scan(
            defaultRender: _physicalA,
            voicemeeterCh: 2,
            vaioCh: 8,
          ),
          seq: 1);
      m.config.channelsCountMode = 1;
      m.config.channelsCount = 8;
      expect(m.effectiveManualChannelCount, 2);
    });

    test('VAIO 渲染端点被系统设为 4ch 时，VAIO→VAIO 能力跟随 4ch', () {
      final m = _model(input: 'vaio', output: 'vaio');
      addTearDown(m.dispose);
      m.applyDeviceScanForTesting(
          _scan(
            defaultRender: _physicalA,
            voicemeeterCh: 8,
            vaioCh: 4,
          ),
          seq: 1);
      m.config.channelsCountMode = 1;
      m.config.channelsCount = 8;
      expect(m.effectiveManualChannelCount, 4);
    });
  });

  test('capturerestart 强制重建输出/镜像（默认端点变更时 id 同为 '' 也重开）', () {
    final src = readRepoSource('lib/engine/audio_isolate.dart');
    final i = src.indexOf("case 'capturerestart':");
    final seg = src.substring(i, src.indexOf("case 'vbmode':", i));
    expect(seg, contains('forceOutputRebuild: true'));
    final win = readRepoSource('lib/engine/audio_isolate_windows.dart');
    expect(win, contains('bool forceOutputRebuild = false'));
    expect(win, contains('forceOutputRebuild ||'));
    expect(win, isNot(contains('mirror refused')));
  });

  group('第 9 轮 W-03：运行期端点指纹纯函数', () {
    test('默认别名解析后格式/身份变化必变，同扫描恒等', () {
      final devices1 = [
        const AudioDeviceItem(
            id: _voicemeeterIn1,
            name: 'In1',
            isRender: true,
            rate: 48000,
            ch: 8,
            bits: 24),
        const AudioDeviceItem(
            id: _auraVaioRender,
            name: '扬声器 (AuraVAIO Virtual Audio Device)',
            isRender: true,
            rate: 48000,
            ch: 8,
            bits: 16),
      ];
      String sig(List<AudioDeviceItem> ds, String def) =>
          captureRuntimeSignatureOf(
            devices: ds,
            defaultRenderId: def,
            inputDevice: '',
            outputDevice: '',
            outputVaio: true,
            monitorMirroring: false,
            vaioOutputEndpoint: '',
          );
      expect(sig(devices1, _voicemeeterIn1), sig(devices1, _voicemeeterIn1));
      expect(sig(devices1, _voicemeeterIn1),
          isNot(sig(devices1, _physicalA)));
      final devices2 = [
        const AudioDeviceItem(
            id: _voicemeeterIn1,
            name: 'In1',
            isRender: true,
            rate: 44100,
            ch: 2,
            bits: 16),
        devices1[1],
      ];
      expect(sig(devices1, _voicemeeterIn1),
          isNot(sig(devices2, _voicemeeterIn1)));
    });

    test('VAIO 镜像指纹：镜像关恒等，开时落点/格式/默认变化必变', () {
      final devices1 = [
        const AudioDeviceItem(
            id: _voicemeeterInput,
            name: 'Voicemeeter Input',
            isRender: true,
            rate: 48000,
            ch: 8,
            bits: 24),
      ];
      String sig(List<AudioDeviceItem> ds, String def,
              {bool mirror = true}) =>
          vaioMirrorRuntimeSignatureOf(
            devices: ds,
            defaultRenderId: def,
            monitorMirroring: mirror,
            vaioOutputEndpoint: 'Voicemeeter Input',
            actualOutputName: '',
          );
      expect(sig(devices1, _physicalA, mirror: false), 'off');
      expect(sig(devices1, _physicalA), sig(devices1, _physicalB));
      final devices2 = [
        const AudioDeviceItem(
            id: _voicemeeterInput,
            name: 'Voicemeeter Input',
            isRender: true,
            rate: 44100,
            ch: 2,
            bits: 16),
      ];
      expect(sig(devices1, _physicalA), isNot(sig(devices2, _physicalA)));
    });
  });
}
