// APP1-17/18/22/27/28。
import 'dart:io';

import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('APP1-17 就绪前插件命令进暂存队列不静默丢失', () {
    final m = AppModel(testing: true);
    m.pluginManager.loadPlugin(
      PluginMetadata.fromJson({
        'id': 'x',
        'name': 'X',
        'path': '/tmp/x.vst3',
        'format': 'VST3',
        'isCompatible': true,
      }),
      slot: 0,
    );
    expect(m.debugPreReadyCommandCount, 1,
        reason: 'commandSender 直发 _toIso 会在重启窗口静默丢命令');
  });

  test('APP1-17 槽 busy 看门狗超时解楔', () async {
    final m = PluginManager(commandSender: (_) {});
    m.slotBusyTimeout = const Duration(milliseconds: 10);
    m.loadPlugin(
      PluginMetadata.fromJson({
        'id': 'x',
        'name': 'X',
        'path': '/tmp/x.vst3',
        'format': 'VST3',
        'isCompatible': true,
      }),
      slot: 1,
    );
    expect(m.isSlotBusy(1), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(m.isSlotBusy(1), isFalse, reason: '无回执不得永久 busy');
  });

  test('APP1-27 SystemFx 签名含 freqs 与 bassCutoff', () {
    Map<String, Object?> p({double freq = 100, double cutoff = 80}) => {
          'freqs': [freq, 200.0],
          'gains': [0.0, 0.0],
          'preampDb': 0.0,
          'bassOn': true,
          'bassGain': 1.0,
          'bassCutoff': cutoff,
          'compOn': false,
          'compThreshold': 0.0,
          'compRatio': 1.0,
          'compTimeconstant': 0.0,
          'limiterOn': false,
          'limiterThreshold': 0.0,
          'limiterReleaseMs': 0.0,
        };
    expect(systemFxSignature(p()), isNot(systemFxSignature(p(freq: 120))));
    expect(
        systemFxSignature(p()), isNot(systemFxSignature(p(cutoff: 90))));
  });

  test('APP1-18/22/28 源码契约', () {
    final state = File('lib/core/state.dart').readAsStringSync();
    expect(state.contains('if (!_testing) unloadLinuxVirtualSinkOnExit();'),
        isTrue,
        reason: 'flutter test dispose 不得卸真 App 虚拟声卡');
    final events =
        File('lib/core/state/state_events.dart').readAsStringSync();
    // E1（2026-12-16）拆分后 `case 'vaiostatus':` 在分发器（单行转发）与
    // `_onBackendStatus`（case 体）各出现一次 —— 取后者（lastIndexOf）看
    // 真 body 窗口。两者之间（vaiostatus → vaiodetect）是同一级别的 case。
    final vaio = events.substring(events.lastIndexOf("case 'vaiostatus':"),
        events.lastIndexOf("case 'vaiodetect':"));
    expect(vaio.contains('channelsCount = c;'), isFalse,
        reason: '自动档桥宽不得写回手动镜像');
    final eq = File('lib/core/state/state_eq.dart').readAsStringSync();
    expect(eq.contains('_pendingEqCurve = null;'), isTrue);
    expect(
        eq.contains('curve == eqResponseCurve'), isTrue);
  });
}
