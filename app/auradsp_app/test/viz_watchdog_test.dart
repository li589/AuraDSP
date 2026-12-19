import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

/// 构造确定状态的模型：捕获链（wasapi 进/出）使预期 viz
/// 来源恒为 local（无 backend 键的帧）。不显式设定的话，
/// 构造会读机器存量配置，预期来源随环境漂移、帧被来源
/// 治理丢弃（r49 门首跑实证，与 viz_source_governance
/// 同口径处理）。
AppModel _model() {
  final m = AppModel(testing: true);
  m.setAudioMode('vaio');
  m.setPipelineInput(AudioModes.inputWasapi);
  m.setPipelineOutput(AudioModes.outputWasapi);
  return m;
}

/// 第四十九轮 S4：统一可视化清屏机制——切换即清屏（链路
/// 重组汇合点 applyPipelineChain）+ 看门狗断流/静默清屏。
Map<String, dynamic> _vizFrame({required double level, required double spec}) =>
    {
      'evt': 'viz',
      'spectrum': List<double>.filled(32, spec),
      'l': level,
      'r': level,
    };

void main() {
  group('可视化清屏（第四十九轮 S4）', () {
    test('断流 >3s 看门狗清屏；3s 内不清；清后不重复清', () {
      final m = _model();
      final t0 = DateTime.now();
      m.handleMessageForTesting(_vizFrame(level: -10, spec: 0.5));
      expect(m.levelL.value, -10);
      expect(m.spectrum.value.first, 0.5);
      m.vizWatchdogTick(t0.add(const Duration(seconds: 2)));
      expect(m.levelL.value, -10, reason: '3s 内不断定断流');
      m.vizWatchdogTick(t0.add(const Duration(seconds: 4)));
      expect(m.levelL.value, -90, reason: '断流超 3s 清屏');
      expect(m.spectrum.value.every((v) => v == 0.0), isTrue);
      // 已清零态再拍：保持清零、不抛错。
      m.vizWatchdogTick(t0.add(const Duration(seconds: 30)));
      expect(m.levelL.value, -90);
    });

    test('持续静默帧 >3s 清屏（GR/峰值残留兜底）', () {
      final m = _model();
      m.handleMessageForTesting(_vizFrame(level: -10, spec: 0.5));
      expect(m.levelL.value, -10);
      m.handleMessageForTesting(_vizFrame(level: -120, spec: 0.0));
      // 静默帧本身已把电平压平；看门狗在静默持续超 3s 后
      // 统一清屏（含频谱与逐级表回落）。
      m.vizWatchdogTick(DateTime.now().add(const Duration(seconds: 4)));
      expect(m.levelL.value, -90, reason: '清屏地板 -90（区别于帧内 -120）');
      expect(m.stageLevelsL.value.every((v) => v == -90.0), isTrue);
    });

    test('有声帧持续到达时看门狗不清屏', () {
      final m = _model();
      m.handleMessageForTesting(_vizFrame(level: -10, spec: 0.5));
      m.vizWatchdogTick(DateTime.now().add(const Duration(seconds: 1)));
      expect(m.levelL.value, -10);
    });

    test('decode-null 帧不刷新看门狗到达时刻', () {
      // 复核 2026-12-17：_vizLastFrameAt 曾在 VizWire.decode 之前刷新，
      // 缺 l/r 的帧虽被拒仍把 stale 计时清零 → 看门狗永久失明、旧画面冻结。
      final m = _model();
      m.handleMessageForTesting(_vizFrame(level: -10, spec: 0.5));
      expect(m.levelL.value, -10);
      // 代际/来源合法但缺 l/r：VizWire.decode 返回 null。
      m.handleMessageForTesting(<String, dynamic>{
        'evt': 'viz',
        'spectrum': List<double>.filled(32, 0.5),
      });
      m.vizWatchdogTick(DateTime.now().add(const Duration(seconds: 4)));
      expect(m.levelL.value, -90,
          reason: '被拒帧不得刷新到达时刻，断流超 3s 必须清屏');
    });

    test('链路重组（applyPipelineChain）即清屏', () {
      final m = _model();
      m.handleMessageForTesting(_vizFrame(level: -10, spec: 0.5));
      expect(m.levelL.value, -10);
      m.applyPipelineChain();
      expect(m.levelL.value, -90, reason: '切换即清屏，不等新源首帧');
      expect(m.spectrum.value.every((v) => v == 0.0), isTrue);
    },
        skip: PlatformProfile.supportsBridges
            ? false
            : '非桥平台 applyPipelineChain 入口空转，无可验行为');
  });
}
