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

    test('延迟相关参数变化会清掉该组件的 measured（触发卡片重测）', () {
      final m = AppModel(testing: true);
      m.debugSetMeasuredLatency('haas', 12.0);
      m.debugSetMeasuredLatency('comp', 33.5208);
      expect(m.componentLatency('haas').measured, isTrue);
      expect(m.componentLatency('comp').measured, isTrue);

      m.setHaasDelay(25.0);
      expect(m.componentLatency('haas').measured, isFalse,
          reason: 'haas 延迟是纯延迟线，设定值变化必须重新测');

      m.setInt('comp.tfresolution', 0);
      expect(m.componentLatency('comp').measured, isFalse,
          reason: 'comp 的 FFT 延迟随 tfresolution 变，必须重新测');
    });

    test('post 与 limiter 共用同一份实测（别名不分叉）', () {
      final m = AppModel(testing: true);
      m.debugSetMeasuredLatency('limiter', 1.4792);
      final post = m.componentLatency('post');
      final limiter = m.componentLatency('limiter');
      expect(post.measured, isTrue);
      expect(post.ms, closeTo(1.4792, 0.001));
      expect(limiter.ms, closeTo(post.ms, 0.001));
      expect(post.mode, limiter.mode);
    });

    test('实测覆盖引擎分组件表；无实测时回退引擎表', () {
      final m = AppModel(testing: true);
      m.engineComponentLatencyMs.addAll({
        'comp': 74.6667,
        'reverb': 30.0,
        'convolver': 10.0,
        'limiter': 1.4792,
        'shelf': 0.0,
        'bassmono': 0.0,
      });
      m.compOn = true;
      // 实测成功后，卡片显示实测值；引擎表保留为 fallback。
      m.debugSetMeasuredLatency('comp', 33.5208);
      expect(m.componentLatency('comp').ms, closeTo(33.5208, 0.001));
      expect(m.componentLatency('comp').estimated, isFalse);
      expect(m.componentLatency('comp').measured, isTrue);
      m.invalidateMeasuredLatency('comp');
      expect(m.componentLatency('comp').ms, closeTo(74.6667, 0.001));
      expect(m.componentLatency('comp').estimated, isTrue);
      expect(m.componentLatency('comp').measured, isFalse);
      expect(m.componentLatency('reverb').ms, closeTo(30.0, 0.001));
      expect(m.componentLatency('convolver').ms, closeTo(10.0, 0.001));
      expect(m.componentLatency('limiter').ms, closeTo(1.4792, 0.001));
      expect(m.componentLatency('post').ms, closeTo(1.4792, 0.001));
      expect(m.componentLatency('bass_shaping').ms, 0.0);
      // 总延迟仍只由引擎核心 + 插件决定
      expect(m.fullChainLatencyMs, m.engineCoreLatencyMs + m.pluginChainLatencyMs);
    });
  });
}
