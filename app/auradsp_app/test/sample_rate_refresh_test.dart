// sample_rate_refresh_test.dart — 输出设备切换后采样率显示刷新。
//
// WASAPI 捕获链：输出设备拒绝引擎率并回落原生率时，outputInfo 事件
// 更新设备实际率（deviceRate）但保留引擎处理率（engineRate）；泵负责
// 重采样。VAIO 桥：vaiostatus 的 sr（物理输出 mix 率）变化必须刷新
// engineRate / outputDeviceRate 并通知 UI。
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _readyEvt({
  int deviceRate = 48000,
  int deviceCh = 2,
  int engineRate = 48000,
}) => {
      'evt': 'ready',
      'abi': 1,
      'version': 'test',
      'deviceRate': deviceRate,
      'deviceCh': deviceCh,
      'bufferFrames': 512,
      'latencyMs': 0.0,
      'engineRate': engineRate,
      'handle': 0,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('outputInfo 刷新设备实际率但不改变 DSP 引擎率', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.handleMessageForTesting(_readyEvt(deviceRate: 48000, engineRate: 48000));
    expect(m.outputDeviceRate, 48000);
    expect(m.engineRate, 48000);
    expect(m.deviceRate, 48000);

    m.handleMessageForTesting({
      'evt': 'outputInfo',
      'deviceRate': 44100,
      'deviceCh': 8,
      'bufferFrames': 1024,
      'engineRate': 48000,
    });
    expect(m.info?.deviceRate, 44100);
    expect(m.info?.deviceCh, 8);
    expect(m.info?.engineRate, 48000);
    expect(m.outputDeviceRate, 44100);
    expect(m.engineRate, 48000, reason: '引擎仍按 48000 处理');
    expect(m.deviceRate, 48000, reason: 'DSP 换算使用引擎率');
  });

  test('ready 带 engineRate 时与设备率分离（设备拒绝请求率场景）', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.handleMessageForTesting(
      _readyEvt(deviceRate: 44100, engineRate: 48000),
    );
    expect(m.outputDeviceRate, 44100);
    expect(m.engineRate, 48000);
    expect(m.deviceRate, 48000);
  });

  test('VAIO vaiostatus sr 变化刷新采样率并通知 UI', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.handleMessageForTesting(_readyEvt());
    var notified = 0;
    m.addListener(() => notified++);

    m.handleMessageForTesting({
      'evt': 'vaiostatus',
      'running': true,
      'sr': 48000,
      'ringSr': 48000,
      'channels': 2,
      'outCh': 8,
      'outBits': 32,
      'frames': 1,
      'startRc': 0,
      'note': '',
    });
    expect(m.vaioActive, isTrue);
    expect(m.engineRate, 48000);
    expect(m.outputDeviceRate, 48000);
    final before = notified;

    m.handleMessageForTesting({
      'evt': 'vaiostatus',
      'running': true,
      'sr': 44100,
      'ringSr': 48000,
      'channels': 2,
      'outCh': 8,
      'outBits': 32,
      'frames': 2,
      'startRc': 0,
      'note': '',
    });
    expect(m.engineRate, 44100, reason: 'VAIO 桥内引擎按物理输出 mix 率重建');
    expect(m.outputDeviceRate, 44100);
    expect(m.info?.engineRate, 44100);
    expect(m.info?.deviceRate, 44100);
    expect(notified, greaterThan(before), reason: 'sr 变化必须通知 UI 刷新');

    // 桥停：resumeWasapi 后 isolate 发 outputInfo 恢复本地输出率。
    m.handleMessageForTesting({
      'evt': 'vaiostatus',
      'running': false,
      'note': '',
    });
    m.handleMessageForTesting({
      'evt': 'outputInfo',
      'deviceRate': 48000,
      'deviceCh': 2,
      'bufferFrames': 512,
      'engineRate': 48000,
    });
    expect(m.engineRate, 48000);
    expect(m.outputDeviceRate, 48000);
  });
}
