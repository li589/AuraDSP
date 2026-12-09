import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('测试源状态（第四十四轮 S4）', () {
    test('文件路径跨源保留：切波形不卸载、切回续播', () {
      final m = AppModel(testing: true);
      m.setSource('file', path: '/x/a.wav');
      expect(m.sourceKind, 'file');
      expect(m.sourcePath, '/x/a.wav');
      expect(m.sourceExt, 'wav');
      m.setSource('tone');
      expect(m.sourceKind, 'tone');
      expect(m.sourcePath, '/x/a.wav', reason: '已选文件保留');
      m.toggleFilePlay();
      expect(m.sourceKind, 'file', reason: '以保留路径重新起播');
    });

    test('波形与文件互斥：任一起播替换当前源', () {
      final m = AppModel(testing: true);
      m.setSource('file', path: '/x/b.mp3');
      m.toggleWave();
      expect(m.waveActive, isTrue);
      expect(m.sourceKind, 'tone');
      m.toggleWave();
      expect(m.sourceKind, '', reason: '再按停波形');
      expect(m.sourcePath, '/x/b.mp3', reason: '停后文件仍保留');
    });

    test('波形类别切换：粉噪↔tone 整源重发、tone 内换形保 kind', () {
      final m = AppModel(testing: true);
      m.setWaveShape('sine');
      m.toggleWave();
      expect(m.sourceKind, 'tone');
      m.setWaveShape('pink');
      expect(m.sourceKind, 'pink');
      expect(m.waveShape, 'pink');
      m.setWaveShape('square');
      expect(m.sourceKind, 'tone');
      expect(m.waveShape, 'square');
      m.setWaveShape('triangle');
      expect(m.sourceKind, 'tone', reason: 'tone 内换形不重发整源');
      expect(m.waveShape, 'triangle');
    });

    test('频率钳制 20–20000', () {
      final m = AppModel(testing: true);
      m.setWaveFreq(99999);
      expect(m.waveFreq, 20000);
      m.setWaveFreq(5);
      expect(m.waveFreq, 20);
      m.setWaveFreq(440);
      expect(m.waveFreq, 440);
    });

    test('文件暂停态与定位比率钳制', () {
      final m = AppModel(testing: true);
      m.setSource('file', path: '/x/c.wav');
      m.setSourcePaused(true);
      expect(m.sourcePaused, isTrue);
      m.toggleFilePlay();
      expect(m.sourcePaused, isFalse, reason: '播放/暂停切换');
      m.seekSource(1.5);
      expect(m.sourcePosRatio, 1);
      m.seekSource(-0.2);
      expect(m.sourcePosRatio, 0);
    });

    test('调试模式开关写 config', () {
      final m = AppModel(testing: true);
      expect(m.config.debugMode, isFalse);
      m.setDebugMode(true);
      expect(m.config.debugMode, isTrue);
      m.setDebugMode(false);
      expect(m.config.debugMode, isFalse);
    });

    test('ASIO 链路下测试源一律无效：输入/输出任一端 ASIO（第五十轮 S2 订正）',
        () {
      final m = AppModel(testing: true);
      // 管线类别基线：vaio 模式 + WASAPI 输入/输出（capture 链）。
      m.setAudioMode('vaio');
      m.setPipelineInput(AudioModes.inputWasapi);
      m.setPipelineOutput(AudioModes.outputWasapi);
      expect(m.asioInChain, isFalse);
      m.setSource('tone');
      expect(m.sourceKind, 'tone', reason: '非 ASIO 链正常起播');

      // 输入切 ASIO 驱动：合成模式仍 vaio、合成链已是 ASIO
      // 桥链（第四十九轮旧谓词在此落空）——在播源被汇合点
      // 停掉，新起播全数被拦，stop 永远放行。
      m.setPipelineInput(AudioModes.inputAsioDriver);
      expect(m.audioMode, 'vaio', reason: '输入 ASIO 不改合成模式');
      expect(m.asioInChain, isTrue);
      expect(m.sourceKind, '', reason: '切入 ASIO 链即停在播源');
      m.setSource('tone');
      expect(m.sourceKind, '', reason: '波形源起播被拦');
      m.setSource('pink');
      expect(m.sourceKind, '', reason: '粉噪起播被拦');
      m.setSource('file', path: '/x/a.wav');
      expect(m.sourceKind, '', reason: '文件源起播被拦');
      m.toggleWave();
      expect(m.sourceKind, '', reason: 'toggleWave 同样被拦');
      m.setSource('stop');
      expect(m.sourceKind, '', reason: 'stop 永远放行');

      // 输入切回 WASAPI 恢复起播；输出切 ASIO 客户端同口径。
      m.setPipelineInput(AudioModes.inputWasapi);
      expect(m.asioInChain, isFalse);
      m.setSource('tone');
      expect(m.sourceKind, 'tone', reason: '离开 ASIO 链恢复起播');
      m.setPipelineOutput(AudioModes.outputAsioClient);
      expect(m.asioInChain, isTrue, reason: '输出 ASIO 客户端同为 ASIO 链');
      expect(m.sourceKind, '', reason: '输出切 ASIO 同样停源');
      m.setSource('tone');
      expect(m.sourceKind, '', reason: '输出 ASIO 下起播被拦');
    },
        // CI J6 首跑实证（r50/r51 收口 CI 双红）：本用例基线
        // `setAudioMode('vaio')` 在非 Windows 主机会被
        // AudioModes.normalize 归一为 Linux 默认模式（'virtual'，
        // 2026-12-09 前为 'system'）——vaio/asio 不在 Linux
        // 模式集合内，audioMode 断言必落空。
        // 与 WINDOWS_ONLY 同口径显式跳过，Linux 范式的 ASIO 拦截
        // 由 Linux 专属路径覆盖。
        skip: !PlatformProfile.isWindows
            ? 'Windows 范式专属：vaio/asio 模式不在 Linux 选项集'
            : null);
  });
}
