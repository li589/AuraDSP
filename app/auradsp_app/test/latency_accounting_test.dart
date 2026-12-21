// latency_accounting_test.dart — 延迟口径回归：引擎单源、路径独立、无双计
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('延迟口径：设备路径 + 引擎核心 + 插件', () {
    test('组件实测只影响卡片，不进入总延迟（防核心双计）', () {
      final m = AppModel(testing: true);
      m.bypass = false;
      m.engineCoreLatencyMs = 74.6667;
      m.pathLatencyMs = 10.6667;
      m.pluginManager.onPluginSlotStatus(0, {
        'hasActive': true,
        'status': 2,
        'latency': 96,
        'plugin': {
          'name': 'TestEQ',
          'vendor': 'Test',
          'format': 'vst3',
          'category': 'EQ',
          'path': '/vst/test.vst3',
        },
      }, PluginInsertStage.preDsp);

      m.compOn = true;
      m.debugSetMeasuredLatency('comp', 33.5208);

      // 卡片：实测值可见
      expect(m.componentLatency('comp').measured, isTrue);
      expect(m.componentLatency('comp').ms, closeTo(33.5208, 0.001));

      // 总延迟：仍是 引擎核心 74.6667 + 插件 2.0，不重复加 comp 实测
      expect(m.coreChainLatencyMs, closeTo(74.6667, 0.001));
      expect(m.pluginChainLatencyMs, closeTo(2.0, 0.001));
      expect(m.fullChainLatencyMs, closeTo(76.6667, 0.001));
      expect(m.latencyMs, closeTo(87.3334, 0.001));
    });

    test('设备缓冲路径由 bufferFrames/deviceRate 给出，不与引擎值混用', () {
      final m = AppModel(testing: true);
      m.info = EngineInfo(2, 'test', 48000, 2, 480);
      expect(m.deviceBufferLatencyMs, closeTo(10.0, 0.001));
      m.pathLatencyMs = m.deviceBufferLatencyMs;
      m.engineCoreLatencyMs = 74.6667;
      expect(m.latencyMs, closeTo(84.6667, 0.001));
    });

    test('旁路时算法链为 0，只剩设备路径', () {
      final m = AppModel(testing: true);
      m.bypass = true;
      m.pathLatencyMs = 10.6667;
      m.engineCoreLatencyMs = 74.6667;
      m.pluginManager.onPluginSlotStatus(0, {
        'hasActive': true,
        'status': 2,
        'latency': 96,
        'plugin': {
          'name': 'TestEQ',
          'vendor': 'Test',
          'format': 'vst3',
          'category': 'EQ',
          'path': '/vst/test.vst3',
        },
      }, PluginInsertStage.preDsp);
      expect(m.fullChainLatencyMs, 0.0);
      expect(m.coreChainLatencyMs, 0.0);
      expect(m.latencyMs, closeTo(10.6667, 0.001));
    });
  });
}
