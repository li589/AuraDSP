// system_fx 效果门控（细审 2026-12-05 #13）。
//
// 进入系统全局模式时不可映射的效果会被快照关闭；这里钉住三条
// 「重新开启」的绕过路径都已被堵上：
//   1. 链序卡片 toggleStage；
//   2. LiveProg 页面/回放的使能请求；
//   3. PresetLibrary.apply 的整节写入。
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('system_fx 效果门控', () {
    test('链序卡不得重新开启不可映射的 stage', () {
      final m = AppModel(testing: true);
      m.audioMode = 'system_fx';
      m.setConvolverEnabled(false);
      m.setLiveprogEnabled(false);

      m.toggleStage('convolver');
      expect(m.convEnabled, isFalse);
      m.toggleStage('liveprog');
      expect(m.lpEnabled, isFalse);
      m.toggleStage('tube');
      expect(m.tubeOn, isFalse);
      m.dispose();
    });

    test('LiveProg 使能请求在 system_fx 下被矫正为关闭', () {
      final m = AppModel(testing: true);
      m.audioMode = 'system_fx';

      m.setLiveprogEnabled(true);
      expect(m.lpEnabled, isFalse);
      m.setLiveprogMcEnabled(true);
      expect(m.lpMcEnabled, isFalse);
      m.dispose();
    });

    test('预设应用在 system_fx 下跳过未映射效果节', () {
      final preset = AuraPreset(
        name: 'gate-test',
        createdAt: '2026-12-06T00:00:00',
        params: {
          'convolver': {'enable': true},
          'liveprog': {'enabled': true},
        },
      );

      final m = AppModel(testing: true);
      m.audioMode = 'system_fx';
      PresetLibrary.apply(m, preset, fullRewrite: false);
      expect(m.convEnabled, isFalse);
      expect(m.lpEnabled, isFalse);
      m.dispose();

      // 对照：非 system_fx 模式下同一预预设照常生效。
      final n = AppModel(testing: true);
      n.audioMode = 'vaio';
      PresetLibrary.apply(n, preset, fullRewrite: false);
      expect(n.convEnabled, isTrue);
      expect(n.lpEnabled, isTrue);
      n.dispose();
    });
  });
}
