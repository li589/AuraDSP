// W-02 第一批反馈（2026-12-29）：Windows 默认管线模式、旧配置
// sysapo × pipeline 混合态收口，以及测试源结束后恢复捕获链。
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Windows 模式一致性（2026-12-29 owner 第一批反馈）', () {
    test('鲜装默认配置收口为管线 vaio（WASAPI-WASAPI 捕获链）', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      expect(m.audioMode, 'vaio');
      expect(m.modeCategory, AudioModes.categoryPipeline);
      expect(m.config.audioMode, 'vaio');
      expect(m.modeCaps.pluginProcessing, PluginProcessing.local);
      expect(m.pluginManager.apoShadow, isFalse,
          reason: '默认不再是 APO 影子，第三方插件走本地链');
    });

    test('旧配置 audioMode=sysapo × modeCategory=pipeline 启动迁移', () {
      final prev = ConfigManager.baseDir;
      final dir = Directory.systemTemp.createTempSync('auradsp_mode_fix_');
      addTearDown(() {
        ConfigManager.baseDirOverride = prev;
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      ConfigManager.baseDirOverride = dir.path;
      final json = AppConfig().toJson();
      final audio = json['audio'] as Map<String, dynamic>;
      audio['audioMode'] = 'sysapo';
      audio['modeCategory'] = AudioModes.categoryPipeline;
      audio['attachmentMode'] = AudioModes.attachSysApo;
      audio['pipelineInput'] = AudioModes.inputWasapi;
      audio['pipelineOutput'] = AudioModes.outputWasapi;
      File(ConfigManager.configPath).writeAsStringSync(jsonEncode(json));

      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      expect(m.audioMode, 'vaio');
      expect(m.modeCategory, AudioModes.categoryPipeline);
      expect(m.config.audioMode, 'vaio');
      expect(m.pluginManager.apoShadow, isFalse);
      final saved = ConfigManager.load();
      expect(saved.audioMode, 'vaio', reason: '迁移结果落盘');
      expect(saved.modeCategory, AudioModes.categoryPipeline);
    });

    test('旧会话 sysapo × pipeline 恢复后同样收口', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      final ok = SessionMemory.restoreMemoryImage(m, {
        'version': SessionMemory.schemaVersion,
        'audioMode': 'sysapo',
        'modeCategory': AudioModes.categoryPipeline,
        'attachmentMode': AudioModes.attachSysApo,
        'pipelineInput': AudioModes.inputWasapi,
        'pipelineOutput': AudioModes.outputWasapi,
      });
      expect(ok, isTrue);
      expect(m.audioMode, 'vaio');
      expect(m.modeCategory, AudioModes.categoryPipeline);
      expect(m.config.audioMode, 'vaio');
      expect(m.pluginManager.apoShadow, isFalse);
    });

    test('测试源停止后自动恢复 WASAPI-WASAPI 捕获链', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.config.pipelineInput = AudioModes.inputWasapi;
      m.config.pipelineOutput = AudioModes.outputWasapi;
      m.config.pipelineInputDevice = 'in-endpoint';
      m.config.pipelineOutputDevice = 'out-endpoint';
      m.handleMessageForTesting(
          {'evt': 'capturestatus', 'active': true, 'note': ''});
      expect(m.captureActive, isTrue);

      m.setSource('tone');
      m.handleMessageForTesting(
          {'evt': 'capturestatus', 'active': false, 'note': ''});
      m.handleMessageForTesting({
        'evt': 'playing',
        'playing': true,
        'sourceReqId': m.debugSourceReqId,
      });
      expect(m.captureActive, isFalse);

      m.sentPipelineCommandsForTesting.clear();
      m.setSource('stop');
      m.handleMessageForTesting({
        'evt': 'playing',
        'playing': false,
        'sourceReqId': m.debugSourceReqId,
      });
      final caps = m.sentPipelineCommandsForTesting
          .where((c) => c['cmd'] == 'capturemode')
          .toList();
      expect(caps, hasLength(1));
      expect(caps.single['on'], isTrue);
    });

    test('测试源启动失败同样恢复捕获链', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.config.pipelineInputDevice = 'in-endpoint';
      m.config.pipelineOutputDevice = 'out-endpoint';
      m.handleMessageForTesting(
          {'evt': 'capturestatus', 'active': true, 'note': ''});
      m.setSource('file', path: '/x/missing.wav');
      m.handleMessageForTesting(
          {'evt': 'capturestatus', 'active': false, 'note': ''});
      m.sentPipelineCommandsForTesting.clear();
      m.handleMessageForTesting({
        'evt': 'sourceStartFailed',
        'sourceReqId': m.debugSourceReqId,
      });
      expect(m.playing, isFalse);
      expect(m.sourceKind, '');
      expect(m.pipelineChain, PipelineChain.capture);
      expect(m.captureActive, isFalse);
      expect(m.config.pipelineInputEnabled, isTrue);
      expect(m.config.pipelineOutputEnabled, isTrue);
      final caps = m.sentPipelineCommandsForTesting
          .where((c) => c['cmd'] == 'capturemode')
          .toList();
      expect(caps, hasLength(1));
      expect(caps.single['on'], isTrue);
    });

    test('非捕获链或总闸关闭时停止测试源不误起 capturemode', () {
      final vaio = AppModel(testing: true);
      addTearDown(vaio.dispose);
      vaio.config.pipelineInput = AudioModes.inputVaio;
      vaio.config.pipelineOutput = AudioModes.outputWasapi;
      vaio.sentPipelineCommandsForTesting.clear();
      vaio.setSource('tone');
      vaio.setSource('stop');
      vaio.handleMessageForTesting({
        'evt': 'playing',
        'playing': false,
        'sourceReqId': vaio.debugSourceReqId,
      });
      expect(
          vaio.sentPipelineCommandsForTesting
              .where((c) => c['cmd'] == 'capturemode'),
          isEmpty);

      final off = AppModel(testing: true);
      addTearDown(off.dispose);
      off.setPipelineInputEnabled(false);
      off.sentPipelineCommandsForTesting.clear();
      off.setSource('tone');
      off.setSource('stop');
      off.handleMessageForTesting({
        'evt': 'playing',
        'playing': false,
        'sourceReqId': off.debugSourceReqId,
      });
      expect(
          off.sentPipelineCommandsForTesting
              .where((c) => c['cmd'] == 'capturemode'),
          isEmpty);
    });
  }, skip: !PlatformProfile.isWindows
      ? 'Windows 模式/桥链专属：默认 vaio 与捕获链在非 Windows 归一为平台模式'
      : null);
}
