import 'dart:io';

import 'package:auradsp_app/core/android_processing_mode.dart';
import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/visualizer_types.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

/// state.dart 入口 + lib/core/state/ 全部 part 文件拼成的单一库源码。
///
/// 2026-10-22 拆分：AppModel 方法陆续迁入 part 文件的
/// `extension ... on AppModel`。源码形状不变量断言必须覆盖整个库
/// （与 param_contract_test._readStateLibrary 同构）。
String _readStateLibrary() {
  // 锚定包根 + 剥注释（TST2-16）：注释里的字样不能满足源码断言。
  final src = readRepoSource('lib/core/state.dart');
  final dir = Directory('${packageRoot().path}/lib/core/state');
  if (!dir.existsSync()) {
    throw StateError('lib/core/state 目录不存在（${dir.path}）');
  }
  final files = dir
      .listSync()
      .whereType<File>()
      .where((e) => e.path.endsWith('.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final parts = [
    for (final e in files) stripSourceComments(e.readAsStringSync()),
  ];
  return [src, ...parts].join('\n');
}

const _seededCompressor = <String, dynamic>{
  'enable': true,
  'threshold': -31.0,
  'ratio': 9.0,
  'granularity': 4,
  'tfresolution': 3,
  'autoGain': true,
  'outputGain': 5.0,
  'mode': 1,
  'channels': 1,
  'freq1': 111.0,
  'freq2': 222.0,
  'freq3': 333.0,
  'freq4': 444.0,
  'freq5': 555.0,
  'freq6': 666.0,
  'freq7': 777.0,
  'gain1': -1.0,
  'gain2': -1.0,
  'gain3': -1.0,
  'gain4': -1.0,
  'gain5': -1.0,
  'gain6': -1.0,
  'knee': 6.0,
  'mix': 0.5,
  'attack': 0.05,
  'release': 0.2,
  'sc_hpf': 120.0,
  'mb_enable': true,
  'band1.threshold': -30.0,
  'band1.ratio': 9.0,
  'band1.knee': 3.0,
  'band1.attack': 0.05,
  'band1.release': 0.2,
  'band1.enable': true,
  'band1.solo': false,
  'band1.mute': false,
  'band2.threshold': -30.0,
  'band2.ratio': 9.0,
  'band2.knee': 3.0,
  'band2.attack': 0.05,
  'band2.release': 0.2,
  'band2.enable': true,
  'band2.solo': false,
  'band2.mute': false,
  'band3.threshold': -30.0,
  'band3.ratio': 9.0,
  'band3.knee': 3.0,
  'band3.attack': 0.05,
  'band3.release': 0.2,
  'band3.enable': true,
  'band3.solo': false,
  'band3.mute': false,
  'band4.threshold': -30.0,
  'band4.ratio': 9.0,
  'band4.knee': 3.0,
  'band4.attack': 0.05,
  'band4.release': 0.2,
  'band4.enable': true,
  'band4.solo': false,
  'band4.mute': false,
  'band5.threshold': -30.0,
  'band5.ratio': 9.0,
  'band5.knee': 3.0,
  'band5.attack': 0.05,
  'band5.release': 0.2,
  'band5.enable': true,
  'band5.solo': false,
  'band5.mute': false,
  'band6.threshold': -30.0,
  'band6.ratio': 9.0,
  'band6.knee': 3.0,
  'band6.attack': 0.05,
  'band6.release': 0.2,
  'band6.enable': true,
  'band6.solo': false,
  'band6.mute': false,
  'band7.threshold': -30.0,
  'band7.ratio': 9.0,
  'band7.knee': 3.0,
  'band7.attack': 0.05,
  'band7.release': 0.2,
  'band7.enable': true,
  'band7.solo': false,
  'band7.mute': false,
  'gain7': -1.0,
};

ParamSection get _compressorSection => ParamRegistry.sections
    .singleWhere((section) => section.name == 'comp');

AppModel _modelWithSeededCompressor() {
  final model = AppModel(testing: true);
  for (final spec in _compressorSection.specs) {
    spec.write(model, spec.cast(_seededCompressor[spec.key]));
  }
  return model;
}

void _expectCompressorValues(AppModel model, Map<String, dynamic> expected) {
  for (final spec in _compressorSection.specs) {
    expect(spec.read(model), expected[spec.key], reason: spec.id);
  }
}

void _expectReanchored(AppModel model, String staleAnchor) {
  expect(model.appliedPresetFingerprint, isNot(staleAnchor));
  expect(model.appliedPresetFingerprint, PresetLibrary.fingerprintOf(model));
  expect(model.presetPartiallyApplied, isTrue,
      reason: '结构损坏/坏节恢复属于部分应用');
  expect(model.presetDirty, isTrue);
  expect(model.evaluatePresetDirty(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 出厂预设/默认基线资产预载：让全文件走生产语义（apply 全量复写）。
  setUpAll(() async {
    await PresetLibrary.preloadFactoryAssets();
  });

  group('AppConfig & ConfigManager Tests', () {
    test('Default AppConfig matches specification', () {
      final cfg = AppConfig();
      expect(cfg.sampleRate, 48000);
      expect(cfg.maxBlockFrames, 1024);
      expect(cfg.stereoWidenMax, 0.75);
      expect(cfg.vizFps, AppConfig.defaultVizFps);
      expect(cfg.autoRestoreSession, isTrue);
    });

    test('AppConfig JSON round-trip preserves all values', () {
      final original = AppConfig(
        sampleRate: 96000,
        maxBlockFrames: 2048,
        stereoWidenMax: 0.85,
        vizFps: 60,
        vizFftSize: 8192,
        locale: 'en',
        themeId: 'aurora',
        autoRestoreSession: false,
        autoSaveDebounceMs: 300,
        maxIrDurationSeconds: 45.0,
        maxFileSizeMb: 128.0,
      );

      final json = original.toJson();
      final restored = AppConfig.fromJson(json);

      expect(restored.sampleRate, 96000);
      expect(restored.maxBlockFrames, 2048);
      expect(restored.stereoWidenMax, 0.85);
      expect(restored.vizFps, 60);
      expect(restored.vizFftSize, 8192);
      expect(restored.locale, 'en');
      expect(restored.themeId, 'aurora');
      expect(restored.autoRestoreSession, isFalse);
      expect(restored.autoSaveDebounceMs, 300);
      expect(restored.maxIrDurationSeconds, 45.0);
      expect(restored.maxFileSizeMb, 128.0);
    });

    // P1/F-08 契约测试：toJson/fromJson 是手写镜像，字段一旦漏读或漏写，
    // 用户改过的配置会在重启后静默丢回默认值。这里用"全键 sentinel JSON"
    // 做双向精确对账：
    //   - fromJson 漏读某键 → 该字段回落默认值，toJson 输出 ≠ sentinel；
    //   - toJson 漏写某键 → 输出缺键（或值不符），≠ sentinel。
    // 所有 sentinel 值都刻意不同于字段默认值，保证漏读能被观察到。
    // 新增持久化字段时必须同步补进本 sentinel，否则本测试失败。
    test('AppConfig toJson/fromJson covers every persisted key (contract)',
        () {
      final sentinel = <String, dynamic>{
        // v4（全面复审 S3，2026-11-11）：asioOutPair 语义统一为起始
        // 声道偏移，config 版本随迁移阶梯抬至 4。
        'version': 4,
        'audio': <String, dynamic>{
          'sampleRate': 44100,
          'maxBlockFrames': 512,
          'audioMode': 'asio',
          // B5b：Shizuku per-app 处理名单（uid 列表）持久化键。
          'androidCaptureUids': <int>[],
          // 普通独占说明确认标记（首次 3 秒阅读，确认后落盘）。
          'rootlessExclusiveNoticeSeen': false,
          'linuxAudioBackend': 'alsa',
          'alsaOutputDevice': 'hw:1,0',
          'alsaCaptureDevice': 'hw:2,0',
          // LNX-REV-02 新增键：默认 ''（跟随系统默认），哨兵取
          // 一个 sink 名形态值。
          'linuxOutputSink': 'sentinel-sink',
      'channelsCountMode': 1,
      'channelsCount': 8,
      'headTrackerPort': 4242,
          // audioMode=asio 的构造默认是 pipeline；这里取另一个合法值。
          'modeCategory': 'attachment',
          'attachmentMode': 'voicemeeter_api',
          'pipelineInput': 'vaio',
          'pipelineOutput': 'asio_client',
          // ASIO 重构 S1 新增键：默认 'client'，哨兵取非默认 'virtual'。
          'asioFlavor': 'virtual',
          // S3 新增键：默认 ''，哨兵取一个端点 id 形态值。
          'asioRenderEndpoint': '{0.0.0.00000000}.{sentinel-endpoint}',
          'pipelineInputDevice': 'sentinel-in-device',
          'pipelineOutputDevice': 'sentinel-out-device',
          'pipelineInputEnabled': false,
          'pipelineOutputEnabled': false,
          'apoTargetEndpoint': 'sentinel-apo',
          'monitorMirroring': true,
          'asioDriver': 'Sentinel ASIO',
          'asioBufSize': 256,
          'asioOutPair': 3,
          'vbBusMask': 0x0F,
          'vbPluginGroupMask': 0x03,
          'vbAutoProtect': false,
          'vaioOutputEndpoint': 'sentinel-vaio',
          'vizFps': 60,
          'vizFftSize': 8192,
          'stereoWidenMax': 0.9,
        },
        'ui': <String, dynamic>{
          'locale': 'en',
          'themeId': 'aurora',
          'autoRestoreSession': false,
          'ambientSpectrum': false,
          // UX-LIB-26 新增键：默认 12.5，哨兵取非默认 16.0。
          'liveprogEditorFontSize': 16.0,
          // 第十二轮 A1 新增键：默认 true，哨兵取非默认 false，
          // 同时防漏读（回落默认）与漏写（键缺失）。
          'closeToTray': false,
          // 第四十四轮 S4 新增键：默认 false，哨兵取非默认 true。
          'debugMode': true,
          'autoSaveDebounceMs': 250,
        },
        'safety': <String, dynamic>{
          'maxIrDurationSeconds': 12.5,
          'maxFileSizeMb': 100.0,
        },
        'paths': <String, dynamic>{
          'pluginScanDirs': [
            {'path': 'sentinel-plugins-a', 'enabled': false, 'builtin': true},
            {'path': 'sentinel-plugins-b', 'enabled': true, 'builtin': false},
          ],
          'pluginScanDirsSeeded': true,
          'customScriptDirs': ['sentinel-scripts'],
        },
        'visualizer': <String, dynamic>{
          'style': 'tornado',
          'colorTheme': 'aurora',
          'sensitivity': 2.5,
          'decayRate': 0.3,
          'gravity': 3.0,
          'barCount': 64,
          'lineWidth': 2.5,
          'bloom': 0.8,
          'showGrid': false,
          'showPeaks': false,
          'showDbScale': false,
          'showLyrics': true,
          'showTranslation': false,
          'lyricsSource': 'kugou',
          'milkdropPresetPath': 'sentinel-preset.milk',
          // 每方案覆盖表（2026-11-23）：空表也必须原样往返。
          'perStyle': <String, dynamic>{},
        },
      };

      final restored = AppConfig.fromJson(
        Map<String, dynamic>.from(sentinel),
      );
      // 精确相等：既查漏读（值回落默认）也查漏写（键缺失/值不符）。
      expect(restored.toJson(), sentinel);
    });

    test('ConfigManager file persistence works', () {
      final cfg = ConfigManager.load();
      expect(cfg, isNotNull);
      cfg.stereoWidenMax = 0.80;
      final saved = ConfigManager.save(cfg);
      expect(saved, isTrue);

      final reloaded = ConfigManager.load();
      expect(reloaded.stereoWidenMax, 0.80);

      // 恢复默认
      final reset = ConfigManager.resetToDefaults();
      expect(reset.stereoWidenMax, 0.75);
    });
  });

  group('PresetLibrary v4 & Factory Presets Tests', () {
    test('current preset schema is v4 and new presets default to it', () {
      final preset = AuraPreset(
        name: '__schema_default__',
        createdAt: DateTime.now().toIso8601String(),
        params: const <String, dynamic>{},
      );
      expect(PresetLibrary.schemaVersionCurrent, 4);
      expect(preset.schemaVersion, 4);
    });

    test('SES-1: apply isolates a section with bad value types', () {
      final m = AppModel(testing: true);
      final preset = AuraPreset(
        schemaVersion: 4,
        name: '__ses1__',
        createdAt: DateTime.now().toIso8601String(),
        params: <String, dynamic>{
          'eq': {'gains': ['loud']},
          'post': {'gain': 1.5},
          'chainOrder': 'post,eq',
        },
      );
      expect(() => PresetLibrary.apply(m, preset), returnsNormally);
      // 好节照常生效，坏节被跳过
      expect(m.postGain, 1.5);
      // apply 末尾的 chainOrder / 命名 / 指纹必须执行（未被坏节中断）
      // SES-4 后 chainOrder 入口规范化：'post' 非 vendor 级被丢弃，
      // 余级收敛为默认规范形——有值即证明 apply 末尾段已执行。
      expect(m.graphOrder,
          'tube,comp,bass,eq,arbmag,convolver,ddc,liveprog,crossfeed,stereo,reverb,output');
      expect(m.activePresetName, '__ses1__');
      expect(m.presetDirty, isTrue,
          reason: '坏节被跳过属于部分应用，必须标脏而不是伪装完整成功');
      expect(m.presetPartiallyApplied, isTrue);
      expect(m.appliedPresetFingerprint, PresetLibrary.fingerprintOf(m));
    });

    test('SES-1b: skipped section leaves no partially written values', () {
      // preSpecs 中的后置项类型错误：前序合法值不得写入（不能留混合态）。
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      expect(m.xfeedFcut, 700.0);
      final badPre = AuraPreset(
        schemaVersion: 4,
        name: '__ses1b_pre__',
        createdAt: DateTime.now().toIso8601String(),
        params: <String, dynamic>{
          'crossfeed': {'fcut': 1000.0, 'feed': 8.0, 'mode': 'bad'},
        },
      );
      expect(() => PresetLibrary.apply(m, badPre), returnsNormally);
      expect(m.xfeedFcut, 700.0,
          reason: '节内后置值类型错误时，前序合法值也不得落盘成混合态');
      expect(m.presetPartiallyApplied, isTrue);
      expect(m.presetDirty, isTrue);
      // postSpecs（开关）类型错误同样必须在任何写入之前拦截。
      final m2 = AppModel(testing: true);
      addTearDown(m2.dispose);
      final badPost = AuraPreset(
        schemaVersion: 4,
        name: '__ses1b_post__',
        createdAt: DateTime.now().toIso8601String(),
        params: <String, dynamic>{
          'crossfeed': {'fcut': 1000.0, 'enable': 'bad'},
        },
      );
      expect(() => PresetLibrary.apply(m2, badPost), returnsNormally);
      expect(m2.xfeedFcut, 700.0);
      expect(m2.xfeedOn, isFalse);
      expect(m2.presetPartiallyApplied, isTrue);
    });

    test('Factory presets are auto-initialized and available', () {
      final presets = PresetLibrary.listAll();
      final factoryPresets = presets.where((p) => p.isFactory).toList();

      expect(factoryPresets.length, 13);
      final names = factoryPresets.map((p) => p.name).toSet();
      expect(names, {
        'Pop Vocal Clarity',
        'Rock Bass Impact',
        'Symphonic Concert Hall',
        'Vintage Vinyl Tube',
        'V-Shape Smile Hi-Fi',
        'Studio Flat Monitor',
        'Vocal Glue',
        'Master Bus Control',
        'Dynamic Tone Control',
        'Immersive Acoustic Stage',
        'Bus Compressor Glue',
        'Bass Mono Focus',
        'All Effects Off',
      });
    });

    test('SES-5: one structurally malformed user preset cannot abort listAll',
        () {
      final dir = Directory(PresetLibrary.userDir)
        ..createSync(recursive: true);
      final sep = Platform.pathSeparator;
      final bad = File('${dir.path}${sep}AAA_SES5_Bad.json');
      final good = File('${dir.path}${sep}ZZZ_SES5_Good.json');
      // 结构畸形：parameters 是数组而非 Map（JSON 语法本身合法）。
      bad.writeAsStringSync(
          '{"schemaVersion":4,"name":"SES5 Bad","parameters":[]}');
      good.writeAsStringSync('{"schemaVersion":4,"name":"SES5 Good",'
          '"createdAt":"2026-11-30T00:00:00.000",'
          '"parameters":{"post":{"gain":0.5}}}');
      try {
        final all = PresetLibrary.listAll();
        expect(all.any((p) => p.name == 'SES5 Good'), isTrue,
            reason: '坏文件不得中断同目录其余预设的扫描');
        // 坏文件应被隔离（改名 .corrupt-*），不再每次启动重复中招
        expect(bad.existsSync(), isFalse);
        expect(
          dir
              .listSync()
              .whereType<File>()
              .any((f) => f.path.contains('AAA_SES5_Bad.json.corrupt-')),
          isTrue,
        );
      } finally {
        for (final f in dir.listSync().whereType<File>()) {
          if (f.path.contains('SES5')) {
            try {
              f.deleteSync();
            } catch (_) {}
          }
        }
      }
    });

    test('SES-3: legacy v1-v3 user presets are cleaned up, not hidden',
        () {
      final dir = Directory(PresetLibrary.userDir)
        ..createSync(recursive: true);
      final sep = Platform.pathSeparator;
      final legacy = File('${dir.path}${sep}AAA_SES3_Legacy.json');
      final good = File('${dir.path}${sep}ZZZ_SES3_Good.json');
      // 软件未发布、不存在存量用户（用户裁定 2026-11-30）：旧版预设
      // 不迁移不隔离，扫描即清理——此前 ==4 硬门令其静默不可见、
      // 不可删、永久留置。
      legacy.writeAsStringSync('{"schemaVersion":3,"name":"SES3 Legacy",'
          '"createdAt":"2026-11-01T00:00:00.000",'
          '"parameters":{"post":{"gain":0.5}}}');
      good.writeAsStringSync('{"schemaVersion":4,"name":"SES3 Good",'
          '"createdAt":"2026-11-30T00:00:00.000",'
          '"parameters":{"post":{"gain":0.5}}}');
      try {
        final all = PresetLibrary.listAll();
        expect(all.any((p) => p.name == 'SES3 Legacy'), isFalse);
        expect(all.any((p) => p.name == 'SES3 Good'), isTrue);
        // 旧版文件被直接清理：原名消失且不留 .corrupt 隔离件
        expect(legacy.existsSync(), isFalse,
            reason: '旧版用户预设应在扫描时被清理');
        expect(
          dir
              .listSync()
              .whereType<File>()
              .any((f) => f.path.contains('AAA_SES3_Legacy')),
          isFalse,
        );
        expect(good.existsSync(), isTrue);
      } finally {
        for (final f in dir.listSync().whereType<File>()) {
          if (f.path.contains('SES3')) {
            try {
              f.deleteSync();
            } catch (_) {}
          }
        }
      }
    });

    test('SES-3: legacy preset-shaped file in root dir is cleaned up', () {
      final dir = Directory(PresetLibrary.baseDir)..createSync(recursive: true);
      final sep = Platform.pathSeparator;
      final legacy = File('${dir.path}${sep}SES3_RootLegacy.json');
      final notPreset = File('${dir.path}${sep}SES3_NotAPreset.json');
      legacy.writeAsStringSync('{"schemaVersion":2,"name":"SES3 Root",'
          '"parameters":{"post":{"gain":0.5}}}');
      notPreset.writeAsStringSync('{"someConfig":true}');
      try {
        final all = PresetLibrary.listAll();
        expect(all.any((p) => p.name == 'SES3 Root'), isFalse);
        expect(legacy.existsSync(), isFalse,
            reason: '根目录旧版预设形态文件应被清理');
        expect(notPreset.existsSync(), isTrue,
            reason: '非预设形态的配置文件不得误删');
      } finally {
        for (final f in [legacy, notPreset]) {
          try {
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
        }
      }
    });

    test('RV22-APP-18 同名第三方 JSON 不被删/覆盖，空 params 预设可见可删',
        () {
      final dir = Directory(PresetLibrary.userDir)
        ..createSync(recursive: true);
      final sep = Platform.pathSeparator;
      // 第三方文件：同名 + 任意 params，无 schemaVersion、无已知节名。
      final third = File('${dir.path}${sep}RV22_third.json');
      third.writeAsStringSync(
          '{"name":"RV22 Shared","params":{"whatever":{"x":1}}}');
      // 存量空 params 预设：带 schemaVersion。
      final empty = File('${dir.path}${sep}RV22_empty.json');
      empty.writeAsStringSync('{"schemaVersion":4,"name":"RV22 Empty",'
          '"createdAt":"2026-12-22T00:00:00.000","parameters":{}}');
      try {
        final shared = AuraPreset(
          name: 'RV22 Shared',
          createdAt: DateTime.now().toIso8601String(),
          params: const {},
        );
        expect(PresetLibrary.deletePreset(shared), isFalse,
            reason: '第三方同名 JSON 不是预设，不得被 delete 全删');
        expect(third.existsSync(), isTrue);

        final all = PresetLibrary.listAll();
        final foundEmpty =
            all.where((p) => p.name == 'RV22 Empty').toList();
        expect(foundEmpty, hasLength(1),
            reason: '空 params 存量预设必须可见');
        expect(PresetLibrary.deletePreset(foundEmpty.first), isTrue,
            reason: '空 params 预设必须可删');
        expect(empty.existsSync(), isFalse);
      } finally {
        for (final f in [third, empty]) {
          try {
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
        }
      }
    });

    test('Factory presets cannot be deleted', () {
      final factoryPresets =
          PresetLibrary.listAll().where((p) => p.isFactory).toList();
      expect(factoryPresets.isNotEmpty, isTrue);

      final target = factoryPresets.first;
      final result = PresetLibrary.deletePreset(target);
      expect(result, isFalse); // 出厂预设只读受保护
    });

    test('User preset save, list, export, import, and delete cycle', () {
      final userPreset = AuraPreset(
        schemaVersion: 4,
        name: 'Unit_Test_Preset_Alpha',
        category: 'Test',
        description: 'Automated test preset',
        author: 'Tester',
        createdAt: DateTime.now().toIso8601String(),
        isFactory: false,
        params: {
          'bass': {'enable': true, 'intensity': 0.75},
          'tube': {'enable': true, 'gain': 5.0},
          'eq': {'bandsCount': 10, 'presetName': 'rock'},
        },
      );

      // 1. 保存用户预设
      final saved = PresetLibrary.saveUserPreset(userPreset);
      expect(saved, isTrue);

      // 2. 列出并确认存在
      final all = PresetLibrary.listAll();
      final found = all.where((p) => p.name == 'Unit_Test_Preset_Alpha').toList();
      expect(found.isNotEmpty, isTrue);
      expect(found.first.isFactory, isFalse);

      // 3. 导出到临时文件
      final tmpExport = '${Directory.systemTemp.path}${Platform.pathSeparator}alpha_export.json';
      final exported = PresetLibrary.exportToFile(found.first, tmpExport);
      expect(exported, isTrue);
      expect(File(tmpExport).existsSync(), isTrue);

      // 4. 从临时文件导入（2026-10-28：同名不覆盖 → 改名加序号）
      final imported = PresetLibrary.importFromFile(tmpExport);
      expect(imported, isNotNull);
      expect(imported!.name, startsWith('Unit_Test_Preset_Alpha'),
          reason: '导入的外部文件不得静默覆盖用户已有同名预设');
      expect(imported.name, isNot('Unit_Test_Preset_Alpha'));
      expect(imported.params.isNotEmpty, isTrue);

      // 5. 删除用户预设（含导入副本）
      final deleted = PresetLibrary.deletePreset(found.first);
      expect(deleted, isTrue);
      expect(PresetLibrary.deletePreset(imported), isTrue,
          reason: '带序号的导入副本必须能按名称定位并删除（文件名对账不能依赖归一化猜测）');

      // 清理临时文件
      try {
        File(tmpExport).deleteSync();
      } catch (_) {}
    });
  });

  group('SessionMemory Tests', () {
    test('SessionMemory file path is well-formed', () {
      expect(SessionMemory.sessionPath, contains('session_state.json'));
    });

    test('flutter test runs sandboxed, never touches the real user dir', () {
      // 前提：flutter test 进程自带 FLUTTER_TEST=true（§13.4.26 根治）。
      // 若此断言失败，说明运行环境变了，沙箱承诺即失效。
      expect(Platform.environment['FLUTTER_TEST'], 'true');
      // 沙箱必须落在系统临时目录，而非真实 %APPDATA%/AuraDSP。
      expect(ConfigManager.baseDir.startsWith(Directory.systemTemp.path),
          isTrue);
      expect(SessionMemory.sessionPath.startsWith(ConfigManager.baseDir),
          isTrue);
      // 显式覆盖仍优先（plugin_manager_test 依赖此语义），且可恢复回沙箱。
      final sandbox = ConfigManager.baseDir;
      ConfigManager.baseDirOverride = Directory.systemTemp.path;
      expect(ConfigManager.baseDir, Directory.systemTemp.path);
      ConfigManager.baseDirOverride = null;
      expect(ConfigManager.baseDir.startsWith(Directory.systemTemp.path),
          isTrue);
      expect(ConfigManager.baseDir, isNot(Directory.systemTemp.path));
      expect(ConfigManager.baseDir, isNot(sandbox));
    });

    test('SessionMemory v9 round-trips real compressor parameters', () {
      final prev = ConfigManager.baseDir;
      final dir = Directory.systemTemp.createTempSync('auradsp_session_v9_');
      ConfigManager.baseDirOverride = dir.path;
      try {
        const frequencies = [
          110.0,
          220.0,
          440.0,
          880.0,
          1760.0,
          3520.0,
          7700.0,
        ];
        const gains = [-0.11, -0.22, -0.33, -0.44, -0.55, -0.66, -0.77];
        final source = AppModel(testing: true)
          ..setCompEnabled(true)
          ..setCompThreshold(-24.0)
          ..setCompRatio(6.0)
          ..setGraphOrder('comp,eq,output');
        source.appliedPresetFingerprint = PresetLibrary.fingerprintOf(source);
        for (var i = 0; i < 7; i++) {
          source.setCompFreq(i, frequencies[i]);
          source.setCompGain(i, gains[i]);
        }
        source.setFloat('post.gain', 1.25);
        source.evaluatePresetDirty();
        final anchor = source.appliedPresetFingerprint;
        expect(source.presetDirty, isTrue);

        expect(SessionMemory.save(source), isTrue);
        final session = SessionMemory.load()!;
        expect(session['version'], SessionMemory.schemaVersion);
        expect(session['presetDirty'], isTrue);
        expect(session['appliedPresetFingerprint'], anchor);
        final comp = ((session['parameters'] as Map)['comp'] as Map);
        expect(comp['threshold'], -24.0);
        expect(comp['ratio'], 6.0);
        expect(comp.containsKey('algorithm'), isFalse);
        for (var i = 0; i < 7; i++) {
          expect(comp['freq${i + 1}'], frequencies[i]);
          expect(comp['gain${i + 1}'], gains[i]);
        }

        final restored = AppModel(testing: true);
        SessionMemory.restoreMemoryImage(restored, session);
        expect(restored.compOn, isTrue);
        expect(restored.compThreshold, -24.0);
        expect(restored.compRatio, 6.0);
        expect(restored.compFreqs, frequencies);
        expect(restored.compGains, gains);
        expect(restored.postGain, 1.25);
        // SES-4：setGraphOrder 入口已规范化（'comp,eq,output' 收敛
        // 为默认规范形），保存/恢复往返保持规范形不变。
        expect(restored.graphOrder,
            'tube,comp,bass,eq,arbmag,convolver,ddc,liveprog,crossfeed,stereo,reverb,output');
        expect(restored.appliedPresetFingerprint, anchor);
        expect(restored.presetDirty, isTrue);
        expect(restored.evaluatePresetDirty(), isTrue);
      } finally {
        ConfigManager.baseDirOverride = prev;
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('RV22-APP-18 名字缺失/为空时阵营与 partial 不采纳', () {
      for (final name in <Object?>[null, '']) {
        final m = AppModel(testing: true);
        addTearDown(m.dispose);
        final ok = SessionMemory.restoreMemoryImage(m, {
          'version': SessionMemory.schemaVersion,
          'activePresetName': name,
          'activePresetIsFactory': true,
          'presetPartial': true,
        });
        expect(ok, isTrue);
        expect(m.activePresetName, isNull, reason: 'name=$name');
        expect(m.activePresetIsFactory, isNull,
            reason: '无名时阵营不得采纳（name=$name）');
        expect(m.presetPartiallyApplied, isFalse);
      }
    });

    test('非当前 schema / 缺版本会话一律拒绝，不应用字段/参数/锚点', () {
      for (final version in <Object?>[
        -1,
        8,
        9,
        11,
        9.5,
        double.nan,
        double.infinity,
        '10',
        null,
      ]) {
        final restored = AppModel(testing: true)
          ..setCompEnabled(true)
          ..setCompThreshold(-31.0)
          ..setCompRatio(9.0);
        restored.setFloat('post.gain', 2.75);
        restored.config.asioOutPair = 5;
        restored.activePresetName = 'keep';
        restored.appliedPresetFingerprint = 'stale-anchor';
        restored.presetDirty = true;

        final ok = SessionMemory.restoreMemoryImage(restored, {
          'version': version,
          'activePresetName': 'Rejected',
          'asioOutPair': 1,
          'appliedPresetFingerprint': 'stale-anchor',
          'presetDirty': true,
          'parameters': {
            'post': {'gain': 1.25},
          },
        });
        expect(ok, isFalse, reason: 'version=$version');
        expect(restored.postGain, 2.75);
        expect(restored.compOn, isTrue);
        expect(restored.compThreshold, -31.0);
        expect(restored.compRatio, 9.0);
        expect(restored.config.asioOutPair, 5);
        expect(restored.activePresetName, 'keep');
        expect(restored.appliedPresetFingerprint, 'stale-anchor');
        expect(restored.presetDirty, isTrue);
      }
    });

    test('缺 version 字段的会话同样拒绝（不再做无版本兼容回放）', () {
      final restored = AppModel(testing: true)..setFloat('post.gain', 2.75);
      final ok = SessionMemory.restoreMemoryImage(restored, {
        'activePresetName': 'Rejected',
        'parameters': {
          'post': {'gain': 1.25},
        },
      });
      expect(ok, isFalse);
      expect(restored.postGain, 2.75);
      expect(restored.activePresetName, isNull);
    });

    test('v10 参数/fingerprintSchema 匹配时采纳保存的锚点与脏标记', () {
      final prev = ConfigManager.baseDir;
      final dir = Directory.systemTemp.createTempSync('auradsp_v10_anchor_');
      ConfigManager.baseDirOverride = dir.path;
      try {
        final source = AppModel(testing: true)
          ..setBassIntensity(0.6)
          ..setFloat('post.gain', 1.25);
        source.appliedPresetFingerprint = PresetLibrary.fingerprintOf(source);
        source.presetDirty = false;
        expect(SessionMemory.save(source), isTrue);
        final session = SessionMemory.load()!;
        final anchor = session['appliedPresetFingerprint'] as String;

        final restored = AppModel(testing: true);
        final ok = SessionMemory.restoreMemoryImage(restored, session);
        expect(ok, isTrue);
        expect(restored.activePresetName, isNull);
        expect(restored.postGain, 1.25);
        expect(restored.appliedPresetFingerprint, anchor);
        expect(restored.presetDirty, isFalse);
        expect(restored.evaluatePresetDirty(), isFalse);
      } finally {
        ConfigManager.baseDirOverride = prev;
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('v10 fingerprintSchema 不匹配（预设键集变了）时重锚，不回放旧锚点', () {
      final restored = AppModel(testing: true)..setFloat('post.gain', 2.75);
      restored.appliedPresetFingerprint = 'stale-schema-anchor';
      restored.presetDirty = true;

      final ok = SessionMemory.restoreMemoryImage(restored, {
        'version': SessionMemory.schemaVersion,
        'fingerprintSchema': 'schema-from-an-older-key-set',
        'appliedPresetFingerprint': 'stale-schema-anchor',
        'presetDirty': true,
        'parameters': {
          'post': {'gain': 1.25},
        },
      });

      expect(ok, isTrue);
      expect(restored.postGain, 1.25);
      expect(restored.appliedPresetFingerprint,
          PresetLibrary.fingerprintOf(restored));
      expect(restored.presetDirty, isFalse);
      expect(restored.presetPartiallyApplied, isFalse);
      expect(restored.evaluatePresetDirty(), isFalse);
    });

    test('SES-1: v10 restore with a bad-typed section still re-anchors', () {
      final restored = AppModel(testing: true);
      final ok = SessionMemory.restoreMemoryImage(restored, {
        'version': SessionMemory.schemaVersion,
        'activePresetName': 'Ses1',
        'appliedPresetFingerprint': 'saved-anchor',
        'presetDirty': true,
        'parameters': {
          'eq': {'gains': ['loud']},
          'post': {'gain': 1.25},
        },
      });
      expect(ok, isTrue);
      expect(restored.postGain, 1.25);
      expect(restored.appliedPresetFingerprint,
          PresetLibrary.fingerprintOf(restored));
      expect(restored.presetDirty, isTrue,
          reason: '坏节恢复属于部分应用，必须保留可见的脏状态');
      expect(restored.presetPartiallyApplied, isTrue);
      expect(restored.evaluatePresetDirty(), isTrue);
    });

    for (final entry in <String, Object?>{
      'string': 'not-a-map',
      'list': <Object?>[],
      'null': null,
    }.entries) {
      test('v10 malformed ${entry.key} parameters replay nothing and reanchor',
          () {
        final restored = _modelWithSeededCompressor();
        restored.appliedPresetFingerprint = 'stale-v10-non-map-anchor';
        restored.presetDirty = true;

        final ok = SessionMemory.restoreMemoryImage(restored, {
          'version': SessionMemory.schemaVersion,
          'appliedPresetFingerprint': 'stale-v10-non-map-anchor',
          'presetDirty': true,
          'parameters': entry.value,
        });
        expect(ok, isTrue);
        _expectCompressorValues(restored, _seededCompressor);
        _expectReanchored(restored, 'stale-v10-non-map-anchor');
      });

      test('v10 applies valid sections and reanchors after a malformed '
          '${entry.key} section', () {
        final restored = _modelWithSeededCompressor();
        restored.appliedPresetFingerprint = 'stale-v10-section-anchor';
        restored.presetDirty = true;

        final ok = SessionMemory.restoreMemoryImage(restored, {
          'version': SessionMemory.schemaVersion,
          'appliedPresetFingerprint': 'stale-v10-section-anchor',
          'presetDirty': true,
          'parameters': {
            'bass': entry.value,
            'post': {'gain': 1.25},
            'comp': {'enable': false, 'threshold': -24.0, 'ratio': 6.0},
          },
        });
        expect(ok, isTrue);
        expect(restored.postGain, 1.25);
        expect(restored.compOn, isFalse);
        expect(restored.compThreshold, -24.0);
        expect(restored.compRatio, 6.0);
        _expectReanchored(restored, 'stale-v10-section-anchor');
      });
    }

    test('v10 rejects map-valued chainOrder and reanchors valid sections', () {
      final restored = _modelWithSeededCompressor();
      restored.setGraphOrder('output,eq,comp');
      restored.setFloat('post.gain', 2.75);
      restored.appliedPresetFingerprint = 'stale-v10-chain-order-anchor';
      restored.presetDirty = true;

      final ok = SessionMemory.restoreMemoryImage(restored, {
        'version': SessionMemory.schemaVersion,
        'appliedPresetFingerprint': 'stale-v10-chain-order-anchor',
        'presetDirty': true,
        'parameters': {
          'chainOrder': {'invalid': true},
          'post': {'gain': 1.25},
        },
      });
      expect(ok, isTrue);
      expect(restored.postGain, 1.25);
      expect(restored.graphOrder,
          'tube,bass,eq,comp,arbmag,convolver,ddc,liveprog,crossfeed,stereo,reverb,output',
          reason: 'map-valued chainOrder must not be replayed as a section');
      _expectReanchored(restored, 'stale-v10-chain-order-anchor');
    });

    test('SES-4: chainOrder 重复/未知/残缺/超长串在 setGraphOrder 与会话回放两处都规范化',
        () {
      // APP-35（2026-12-20）恢复：c33afb3b 的 SES-4 红测在后续预设改造中被
      // 删掉，只剩「规范化后的值往返不变」的间接断言——规范化本身失效
      //（引擎拒收、链保持旧序）不会再有测试变红。
      //
      // 'eq,eq,bogus,comp'：重复 eq、未知 bogus、残缺其余 9 级。
      // 规范形 = vendorSubsequenceOf 的收敛序 + ',output'：
      // 保序去重、丢未知、缺失按默认相对序回插（tube/bass 插在 eq 前，
      // comp 按 want=1 落在 bass 之后）。
      const canonical = 'tube,bass,eq,comp,arbmag,convolver,ddc,'
          'liveprog,crossfeed,stereo,reverb,output';
      final direct = AppModel(testing: true);
      addTearDown(direct.dispose);
      direct.setGraphOrder('eq,eq,bogus,comp');
      expect(direct.graphOrder, canonical);

      // 超长垃圾串同样收敛到有界规范形（默认序），不得无界落盘。
      const defaultCanonical = 'tube,comp,bass,eq,arbmag,convolver,ddc,'
          'liveprog,crossfeed,stereo,reverb,output';
      final garbage = 'eq,${'x' * 5000}';
      direct.setGraphOrder(garbage);
      expect(direct.graphOrder, defaultCanonical);
      expect(direct.graphOrder!.length, lessThan(200));

      // 会话回放走同一入口：存档里的脏 chainOrder 不得原样进模型。
      final restored = AppModel(testing: true);
      addTearDown(restored.dispose);
      final ok = SessionMemory.restoreMemoryImage(restored, {
        'version': SessionMemory.schemaVersion,
        'parameters': {
          'chainOrder': 'eq,eq,bogus,comp',
          'post': {'gain': 0.5},
        },
      });
      expect(ok, isTrue);
      expect(restored.graphOrder, canonical);
      expect(restored.postGain, 0.5, reason: '同批的普通参数照常回放');
    });

    test('守护：apply() 写 activePresetName（预设高亮依赖），会话回放不得污染成 __restored__', () {
      final m = AppModel(testing: true);
      expect(m.activePresetName, isNull);
      final snap = PresetLibrary.snapshot(m, name: '__pollution_probe__');
      PresetLibrary.apply(m, snap);
      // apply 的副作用契约：成功应用后记住预设名，效果页据此高亮。
      expect(m.activePresetName, '__pollution_probe__');

      // 会话恢复路径：restoreMemoryImage 借道名为 '__restored__' 的哑预设，
      // 但最后必须把名字还原成会话里存的那个（否则启动后预设高亮永远不命中）。
      final m2 = AppModel(testing: true);
      m2.activePresetName = 'My_Night_Mode';
      expect(SessionMemory.save(m2), isTrue);
      final session = SessionMemory.load()!;
      final m3 = AppModel(testing: true);
      SessionMemory.restoreMemoryImage(m3, session);
      expect(m3.activePresetName, 'My_Night_Mode',
          reason: 'restoreMemoryImage 必须绕开 apply 的 activePresetName 污染');
    });

    test('守护：音频引擎选择随会话记忆（四种 Windows 模式 round-trip）', () {
      for (final mode in AudioModes.windows) {
        final m = AppModel(testing: true);
        // 2026-12-29 模式一致性收口：裸写 audioMode 会造出
        // audioMode × modeCategory 混合态（恢复时按类别重算不再
        // 保留裸值）；此处直接写一致字段而不经 setAudioMode，避免
        // persistRoutingChange 污染共享沙箱 config。
        m.audioMode = mode;
        m.config.audioMode = mode;
        m.config.modeCategory = AudioModes.categoryForMode(mode);
        if (m.config.modeCategory == AudioModes.categoryAttachment) {
          m.config.attachmentMode = mode == 'vbcallback'
              ? AudioModes.attachVoicemeeterApi
              : AudioModes.attachSysApo;
        }
        if (mode == 'asio') {
          m.config.pipelineOutput = AudioModes.outputAsioClient;
        } else if (mode == 'vaio') {
          m.config.pipelineOutput = AudioModes.outputWasapi;
        }
        expect(SessionMemory.save(m), isTrue, reason: 'mode=$mode');
        final session = SessionMemory.load()!;
        expect(session['audioMode'], mode, reason: 'mode=$mode');
        final m2 = AppModel(testing: true);
        SessionMemory.restoreMemoryImage(m2, session);
        expect(m2.audioMode, AudioModes.normalize(mode),
            reason: 'mode=$mode 重启后必须回到关闭前选择的引擎');
      }
    });

    test('守护：管线输入/输出与 APO 目标随会话记忆 round-trip（第五轮 S1）', () {
      final m = AppModel(testing: true);
      m.config.pipelineInput = 'vaio';
      m.config.pipelineOutput = 'wasapi';
      m.config.pipelineInputDevice = 'dev-in-id';
      m.config.pipelineOutputDevice = 'dev-out-id';
      m.config.apoTargetEndpoint = 'speaker-endpoint-id';
      m.config.vaioOutputEndpoint = 'vaio-out-name';
      expect(SessionMemory.save(m), isTrue);
      final session = SessionMemory.load()!;
      expect(session['pipelineInput'], 'vaio');
      expect(session['pipelineOutput'], 'wasapi');
      expect(session['apoTargetEndpoint'], 'speaker-endpoint-id');
      final m2 = AppModel(testing: true);
      SessionMemory.restoreMemoryImage(m2, session);
      expect(m2.config.pipelineInput, 'vaio',
          reason: '重启后输入选择必须回到关闭前（第五轮项 4）');
      expect(m2.config.pipelineInputDevice, 'dev-in-id');
      expect(m2.config.pipelineOutputDevice, 'dev-out-id');
      expect(m2.config.apoTargetEndpoint, 'speaker-endpoint-id',
          reason: 'APO 附加目标不得在重启后变回未选（第五轮项 6）');
      expect(m2.config.vaioOutputEndpoint, 'vaio-out-name');
    });

    test('不变量：模式/管线类 setter 一律经 persistRoutingChange 落盘（第五轮 S1）', () {
      // persistRoutingChange 内部走 scheduleAutoSave 防抖，_testing 下
      // 短路，功能断言不可达——与既有先例同模式，以源码形状钉住：
      // ① 两个模式文件里不得再有裸 ConfigManager.save(config)；
      // ② 关键 setter 的函数体窗口内必须出现 persistRoutingChange。
      final lib = _readStateLibrary();
      final modes = readRepoSource('lib/core/state/state_audio_modes.dart');
      final vbAsio = readRepoSource('lib/core/state/state_vb_asio.dart');
      expect(modes.contains('ConfigManager.save(config)'), isFalse,
          reason: 'state_audio_modes 不得裸存 config（session 会过期）');
      expect(vbAsio.contains('ConfigManager.save(config)'), isFalse,
          reason: 'state_vb_asio 不得裸存 config（session 会过期）');
      final defBody = extractBodyAfter(lib, 'void persistRoutingChange({bool userEdit = true})');
      expect(defBody.contains('ConfigManager.save(config)'), isTrue);
      expect(defBody.contains('scheduleAutoSave(userEdit: userEdit)'), isTrue,
          reason: 'persistRoutingChange 必须同时刷 session 快照');
      const setters = [
        'void setAudioMode(String id)',
        'void setModeCategory(String category)',
        'void setAttachmentMode(String mode)',
        'void setPipelineInput(String inType)',
        'void setPipelineOutput(String outType)',
        'void setPipelineInputDevice(String device)',
        'void setPipelineOutputDevice(String device)',
        'void setPipelineInputEnabled(bool enabled)',
        'void setPipelineOutputEnabled(bool enabled)',
        'void setApoTargetEndpoint(String endpoint)',
        'void setMonitorMirroring(bool enabled)',
        'void setAsioDriver(String name)',
        'void setAsioBufSize(int frames)',
        'void setAsioOutPair(int ch)',
        'void setVaioOutputEndpoint(String endpoint)',
      ];
      for (final sig in setters) {
        // 真实函数体（括号配对）：后一个 setter 的落盘不能冒充本
        // setter 的，固定窗口截断也不会误报（TST2-16）。
        final body = extractBodyAfter(lib, sig);
        expect(body.contains('persistRoutingChange()'), isTrue,
            reason: '$sig 必须经 persistRoutingChange 落盘（第五轮 S1）');
      }
    });

    test('守护：测试音状态不落盘（关闭前开着 440Hz，重启必须默认关闭）', () {
      final m = AppModel(testing: true);
      m.setSource('tone');
      expect(m.sourceKind, 'tone');
      expect(m.playing, isTrue);
      expect(SessionMemory.save(m), isTrue);
      final payload = File(SessionMemory.sessionPath).readAsStringSync();
      // 载荷里不得出现测试音状态：sourceKind 不在序列化集，'tone' 值也不得出现
      expect(payload.contains('sourceKind'), isFalse);
      expect(payload.contains('"tone"'), isFalse);
      // 重启路径双保险：restore 后 playing/sourceKind 保持全新安装默认
      final m2 = AppModel(testing: true);
      SessionMemory.restoreMemoryImage(m2, SessionMemory.load()!);
      expect(m2.playing, isFalse);
      expect(m2.sourceKind, '');
    });

    test('v2 config migrates vizFps to the render-friendly default', () {
      final prev = ConfigManager.baseDir;
      final dir = Directory.systemTemp.createTempSync('auradsp_cfgmig_');
      ConfigManager.baseDirOverride = dir.path;
      try {
        File(ConfigManager.configPath)
            .writeAsStringSync('{"version":2,"audio":{"vizFps":30}}');
        final cfg = ConfigManager.load();
        expect(cfg.vizFps, AppConfig.defaultVizFps);
        // 迁移后落盘为当前版本（v3=vizFps 阶梯、v4=asioOutPair 语义
        // 阶梯，全面复审 S3），避免每次启动重复迁移
        expect(File(ConfigManager.configPath).readAsStringSync(),
            contains('"version": 4'));
      } finally {
        ConfigManager.baseDirOverride = prev;
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      }
    });
  });

  group('Preset dirty tracking：偏离即自定义/未保存（2026-10-16 决策 #3）', () {
    test('apply 后不脏；任意一点偏离 → evaluatePresetDirty 翻 true', () {
      final m = AppModel(testing: true);
      final snap = PresetLibrary.snapshot(m, name: '__dirty_base__');
      PresetLibrary.apply(m, snap);
      expect(m.activePresetName, '__dirty_base__');
      expect(m.appliedPresetFingerprint, isNotNull);
      expect(m.evaluatePresetDirty(), isFalse);
      expect(m.presetDirty, isFalse);

      // 一点偏离（单个滑块）即脏
      m.setFloat('post.gain', 1.25);
      expect(m.evaluatePresetDirty(), isTrue);
      expect(m.presetDirty, isTrue);
    });

    test('saveAsUserPreset 保存即锚定：脏标记归零，再偏离又脏', () {
      final m = AppModel(testing: true);
      final snap = PresetLibrary.snapshot(m, name: '__dirty_base__');
      PresetLibrary.apply(m, snap);
      m.setFloat('post.gain', 1.25);
      expect(m.evaluatePresetDirty(), isTrue);

      final prev = ConfigManager.baseDir;
      final dir = Directory.systemTemp.createTempSync('auradsp_dirty_');
      ConfigManager.baseDirOverride = dir.path;
      try {
        expect(m.saveAsUserPreset('My_Custom_1'), 'My_Custom_1');
      } finally {
        ConfigManager.baseDirOverride = prev;
      }
      expect(m.presetDirty, isFalse);
      expect(m.appliedPresetFingerprint, PresetLibrary.fingerprintOf(m),
          reason: '保存即锚定：锚点 = 当前状态');
      m.setFloat('post.gain', 2.0);
      expect(m.evaluatePresetDirty(), isTrue);
      try {
        Directory(dir.path).deleteSync(recursive: true);
      } catch (_) {}
    });

    test('SessionMemory v5：脏态与锚点随会话持久化，重启后仍是「未保存」', () {
      final prev = ConfigManager.baseDir;
      final dir = Directory.systemTemp.createTempSync('auradsp_dirty2_');
      ConfigManager.baseDirOverride = dir.path;
      try {
        final m = AppModel(testing: true);
        final snap = PresetLibrary.snapshot(m, name: '__dirty_v5__');
        PresetLibrary.apply(m, snap);
        m.setFloat('post.gain', 1.25);
        m.evaluatePresetDirty();
        expect(m.presetDirty, isTrue);
        final anchor = m.appliedPresetFingerprint;

        expect(SessionMemory.save(m), isTrue);
        final session = SessionMemory.load()!;
        // v7（2026-10-28）：routing 移出预设/指纹，锚点算法变更 → 版本抬一位，
        // 恢复端据此丢弃 v6 及更早的锚点（否则升级后误显「自定义（未保存）」）。
        // v8（全面复审 S3，2026-11-11）：asioOutPair 语义迁移 → 恢复端对
        // v7 及更早会话中的该值做一次性映射，故落盘版本为 8。
        expect(session['version'], SessionMemory.schemaVersion);
        expect(session['presetDirty'], isTrue);
        expect(session['appliedPresetFingerprint'], anchor);

        // 模拟重启：全新模型回放会话
        final m2 = AppModel(testing: true);
        SessionMemory.restoreMemoryImage(m2, session);
        expect(m2.presetDirty, isTrue,
            reason: '未保存的自定义态重启后必须仍显示「未保存」');
        expect(m2.appliedPresetFingerprint, anchor);
        // 回放后的状态与原偏离状态一致 → 再评估仍脏（不是误报）
        expect(m2.evaluatePresetDirty(), isTrue);
      } finally {
        ConfigManager.baseDirOverride = prev;
        try {
          Directory(dir.path).deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('会话回放不误清脏态：restoreMemoryImage 用会话锚点覆盖 apply 的锚点', () {
      // 防回归：apply() 末尾会把指纹锚到回放后的状态（= 不脏），
      // restoreMemoryImage 必须随后用会话里存的锚点/脏标记覆盖。
      final prev = ConfigManager.baseDir;
      final dir = Directory.systemTemp.createTempSync('auradsp_dirty3_');
      ConfigManager.baseDirOverride = dir.path;
      try {
        final m = AppModel(testing: true);
        final snap = PresetLibrary.snapshot(m, name: '__dirty_v5__');
        PresetLibrary.apply(m, snap);
        m.setFloat('post.gain', 1.25);
        m.evaluatePresetDirty();
        SessionMemory.save(m);
        final session = SessionMemory.load()!;
        final anchor = session['appliedPresetFingerprint'] as String;
        expect(anchor, isNot(PresetLibrary.fingerprintOf(m)),
            reason: '偏离态的指纹必须不同于锚点');

        final m2 = AppModel(testing: true);
        SessionMemory.restoreMemoryImage(m2, session);
        expect(m2.appliedPresetFingerprint, anchor,
            reason: 'apply 在回放里把锚点改成了回放态指纹，必须被会话锚点覆盖');
      } finally {
        ConfigManager.baseDirOverride = prev;
        try {
          Directory(dir.path).deleteSync(recursive: true);
        } catch (_) {}
      }
    });
  });

  group('Readback: 防抖对账不变量（2026-10-16 决策 #4，源码形状钉住）', () {
    // _testing 构造不拉 isolate，功能断言不可达；与 E1 探针同一模式，
    // 以源码形状钉住三条不变量。
    test('scheduleAutoSave 的防抖回调 = 保存 + 回读，且编辑即盖 _lastEditAt', () {
      final src = _readStateLibrary();
      final body = extractBodyAfter(src, 'void scheduleAutoSave({bool userEdit = true})');
      expect(body.contains('_lastEditAt'), isTrue,
          reason: '编辑即盖时间戳，回读过期判定的依据');
      expect(body.contains('saveSessionNow()'), isTrue,
          reason: '防抖回调必须经统一保存入口（失败可留痕）');
      expect(body.contains('scheduleReadback()'), isTrue,
          reason: '风暴平息后必须回读对账（决策 #4）');
    });

    test('APP1-46: 预设 apply 期间抑制 autosave，部分应用不排保存', () {
      final src = _readStateLibrary();
      final sched = extractBodyAfter(
          src, 'void scheduleAutoSave({bool userEdit = true})');
      expect(sched.contains('if (_isApplyingPreset) return;'), isTrue,
          reason: 'apply 期间 setter 触发的 autosave 必须被抑制');
      final load = extractBodyAfter(src, 'int loadPreset(AuraPreset preset)');
      expect(load.contains('_isApplyingPreset = true;'), isTrue);
      expect(load.contains('_isApplyingPreset = false;'), isTrue);
      final partialAt = load.indexOf('if (skipped > 0)');
      final saveAt = load.indexOf('scheduleAutoSave();');
      expect(partialAt, greaterThan(-1));
      expect(saveAt, greaterThan(partialAt));
      final partialBody = load.substring(partialAt, saveAt);
      expect(partialBody.contains('return skipped;'), isTrue,
          reason: '部分应用分支必须在 scheduleAutoSave 之前返回');
      expect(partialBody.contains('_debounceSaveTimer?.cancel();'), isTrue,
          reason: '部分应用还要取消此前排队的防抖保存');
    });

    test('scheduleReadback 有 _testing/_isReplayingSession 短路 + 置 pending', () {
      final src = _readStateLibrary();
      final body = extractBodyAfter(src, 'void scheduleReadback()');
      expect(body.contains('_testing || _isReplayingSession'), isTrue,
          reason: '测试构造/会话回放不得发回读');
      expect(body.contains('_readbackPending = true'), isTrue);
      expect(body.contains("'getParams'"), isTrue);
    });

    test("'params' 分支顶部有过期守卫：编辑晚于回读发出 → 丢弃该轮", () {
      // 复核 2026-12-17：E1 拆分后 `case 'params':` 在分发器与族方法各出现
      // 一次，indexOf 会命中分发器单行，窗口横跨 8 个事件族方法（实测
      // 41.8k 字符 / 1363 行），断言退化为"窗口内存在"。改为直接取
      // `_onParams` 方法体，恢复"守卫在分支顶部"的可证伪性。
      final src = _readStateLibrary();
      final body = extractBodyAfter(src, 'void _onParams(Map raw)');
      expect(body.contains("_readbackPending"), isTrue,
          reason: '守卫必须位于 _onParams 方法内');
      expect(body.contains('_lastEditAt > _readbackRequestedAt'), isTrue);
      final guardAt = body.indexOf('_readbackPending');
      final bassAt = body.indexOf('bassOn =');
      expect(bassAt, greaterThan(0), reason: '_onParams 应有 bassOn 采用点');
      expect(guardAt, lessThan(bassAt),
          reason: '守卫必须位于采用任何引擎值之前（方法体内顺序断言）');
    });
  });

  // ---------------------------------------------------------------------
  // 回归测试：以下三条对应已修复的高危缺陷，删除任一会让缺陷复活。
  // ---------------------------------------------------------------------
  group('Regressions: stereo band mirror / preset apply symmetry / EQ curve push', () {
    test('stereo.bandN 镜像生效（正则必须以裸美元符收尾，不能写成反斜杠转义）', () {
      final m = AppModel(testing: true);
      // 修复前：RegExp(r'^stereo\.band([1-5])\$') 匹配的是字面美元符，
      // 于是 stereoBands 永不更新、stereoBandUsed 永远 false。
      expect(m.stereoBandUsed, isFalse);
      m.setFloat('stereo.band1', 0.8);
      expect(m.stereoBands[0], closeTo(0.8, 1e-9));
      expect(m.stereoBandUsed, isTrue);
      m.setFloat('stereo.band5', 0.25);
      expect(m.stereoBands[4], closeTo(0.25, 1e-9));

      // 不应误伤其它同族 id
      m.setFloat('post.gain', 1.5);
      expect(m.postGain, closeTo(1.5, 1e-9));
    });

    test('apply() 读回 snapshot 写出的全部区块（shelf/convolver/ddc/crossfeed）', () {
      final m = AppModel(testing: true);
      // 先把四个效果全部打开，模拟"用户当前开着这些效果"
      m.setInt('shelf.enable', 1);
      m.setInt('convolver.enable', 1);
      m.setInt('ddc.enable', 1);
      m.setInt('crossfeed.enable', 1);
      m.setFloat('shelf.freq', 80.0);
      m.setFloat('shelf.gain', 6.0);
      expect(m.shelfOn, isTrue);

      final preset = AuraPreset(
        name: '__regress_flat__',
        createdAt: DateTime.now().toIso8601String(),
        params: {
          'shelf': {'enable': false, 'freq': 120.0, 'gain': 0.0},
          'convolver': {'enable': false, 'mix': 0.4},
          'ddc': {'enable': false},
          'crossfeed': {'enable': false},
        },
      );
      PresetLibrary.apply(m, preset);

      // 修复前 apply() 完全不读这四节 → 上面打开的效果全部保持开启，
      // "平直监听"预设关不掉搁架。
      expect(m.shelfOn, isFalse);
      expect(m.shelfFreq, closeTo(120.0, 1e-9));
      expect(m.shelfGain, closeTo(0.0, 1e-9));
      expect(m.convEnabled, isFalse);
      expect(m.convMix, closeTo(0.4, 1e-9));
      expect(m.ddcOn, isFalse);
      expect(m.xfeedOn, isFalse);
    });

    test('apply() 后 eqGains 真正落到 model（裸字段赋值不再吞掉增益）', () {
      final m = AppModel(testing: true);
      final gains = List<double>.filled(15, 0.0);
      gains[0] = -6.0;
      gains[7] = 9.0;
      gains[14] = 3.0;
      final preset = AuraPreset(
        name: '__regress_eq__',
        createdAt: DateTime.now().toIso8601String(),
        params: {
          'eq': {'bandsCount': 15, 'q': 1.414, 'gains': gains, 'enable': true},
        },
      );
      PresetLibrary.apply(m, preset);
      expect(m.eqGains[0], closeTo(-6.0, 1e-9));
      expect(m.eqGains[7], closeTo(9.0, 1e-9));
      expect(m.eqGains[14], closeTo(3.0, 1e-9));
    });

    test('apply() 对称读回 stereo.bandUsed（setStereoMix 副作用不得覆盖快照值）', () {
      // 方向一：用户调过分带 → 恢复后仍 true
      final m1 = AppModel(testing: true);
      m1.setStereoBand(2, 0.5);
      final snap1 = PresetLibrary.snapshot(m1, name: '__regress_band_used__');
      final t1 = AppModel(testing: true)..stereoBandUsed = false;
      PresetLibrary.apply(t1, snap1);
      expect(t1.stereoBandUsed, isTrue);
      expect(t1.stereoBands[2], closeTo(0.5, 1e-9));

      // 方向二：从未调过分带（bandUsed=false）→ 恢复后不得被强制置 true。
      // 修复前：apply 的 mix 分支调 setStereoMix，其副作用 bandUsed=true，
      // 而快照值无人读回 → 每个人都被切成 per-band 展宽模式，
      // 与全新安装（bandUsed=false）行为不一致。
      final m2 = AppModel(testing: true);
      expect(m2.stereoBandUsed, isFalse);
      final snap2 = PresetLibrary.snapshot(m2, name: '__regress_band_unused__');
      final t2 = AppModel(testing: true)..stereoBandUsed = true;
      PresetLibrary.apply(t2, snap2);
      expect(t2.stereoBandUsed, isFalse,
          reason: 'setStereoMix 自带 bandUsed=true 副作用，必须由快照值覆盖');
    });

    test('apply() reverb preset=-1 分支：全局预设基线复写 / 自有预设缺键不碰', () {
      // 出厂风格的最小 reverb 节：只关混响，不带任何 customParam
      final preset = AuraPreset(
        name: '__regress_reverb_off__',
        createdAt: DateTime.now().toIso8601String(),
        params: {
          'reverb': {'enable': false, 'preset': -1},
        },
      );

      // 全局预设（fullRewrite=true，默认）：缺键由 defaults.json 基线补全复写，
      // 用户自调值被复位为出厂默认（0.5/0.35/1.2）。
      final m = AppModel(testing: true);
      m.setReverbCustomParam('decay', 0.9);
      m.setReverbCustomParam('wet', 0.8);
      m.setReverbCustomParam('roomSize', 2.2);
      PresetLibrary.apply(m, preset);
      expect(m.isSpatialReverbOn, isFalse);
      expect(m.fvDecay, closeTo(0.5, 1e-9));
      expect(m.fvWet, closeTo(0.35, 1e-9));
      expect(m.fvRoomSize, closeTo(1.2, 1e-9));

      // 效果器自有预设（fullRewrite=false）：只应用实际携带的键，
      // 缺键不碰用户自调值（钉住 F2 按键守卫：?? 硬编码兜底不得复活）。
      final m2 = AppModel(testing: true);
      m2.setReverbCustomParam('decay', 0.9);
      m2.setReverbCustomParam('wet', 0.8);
      m2.setReverbCustomParam('roomSize', 2.2);
      PresetLibrary.apply(m2, preset, fullRewrite: false);
      expect(m2.isSpatialReverbOn, isFalse);
      expect(m2.fvDecay, closeTo(0.9, 1e-9));
      expect(m2.fvWet, closeTo(0.8, 1e-9));
      expect(m2.fvRoomSize, closeTo(2.2, 1e-9));

      // 显式携带的键仍必须写入；未携带的键保持现值
      final preset2 = AuraPreset(
        name: '__regress_reverb_partial__',
        createdAt: DateTime.now().toIso8601String(),
        params: {
          'reverb': {'enable': false, 'preset': -1, 'decay': 0.3},
        },
      );
      PresetLibrary.apply(m2, preset2, fullRewrite: false);
      expect(m2.fvDecay, closeTo(0.3, 1e-9));
      expect(m2.fvWet, closeTo(0.8, 1e-9));
    });

    test('resetConfig 连带清除会话记忆（恢复默认 = 全部归零）', () {
      final m = AppModel(testing: true);
      m.setGateEnabled(true);
      expect(SessionMemory.save(m), isTrue);
      expect(File(SessionMemory.sessionPath).existsSync(), isTrue);
      m.resetConfig();
      expect(File(SessionMemory.sessionPath).existsSync(), isFalse,
          reason: 'resetConfig 后会话文件必须删除，否则下次启动旧参数全回来');
      // 2026-12-18：只删文件不够——dispose 曾把旧状态重新写回。
      expect(m.sessionSaveSuppressedForTesting, isTrue);
      expect(m.gateOn, isFalse, reason: 'reset 必须复位模型 DSP 参数');
      expect(m.postGain, 0.0);
      expect(m.activePresetName, isNull);
      expect(m.presetDirty, isFalse);
    });

    test('clearSessionMemory 取消防抖并抑制退出保存，直到下一次编辑', () {
      final m = AppModel(testing: true);
      expect(SessionMemory.save(m), isTrue);
      expect(File(SessionMemory.sessionPath).existsSync(), isTrue);
      m.clearSessionMemory();
      expect(File(SessionMemory.sessionPath).existsSync(), isFalse);
      expect(m.sessionSaveSuppressedForTesting, isTrue);
    });

    test('不变量：setGraphOrder 挂自动保存、两处回放均有守卫（_testing 短路 → 源码审计）', () {
      // scheduleAutoSave 在 _testing/_isReplayingSession 下短路，功能断言
      // 不可达，只能以源码形状钉住不变量（与 E1 探针同一模式）。
      final src = _readStateLibrary();

      final i = src.indexOf('void setGraphOrder(String order) {');
      expect(i, greaterThan(-1), reason: '找不到 setGraphOrder 定义');
      final j = src.indexOf('\n  }', i);
      final body = src.substring(i, j);
      expect(body.contains('scheduleAutoSave'), isTrue,
          reason: 'setGraphOrder 必须持久化 chainOrder（snapshot 已采集），'
              '否则处理链重排重启即丢');

      final guardCount =
          RegExp(r'_isReplayingSession = true').allMatches(src).length;
      expect(guardCount, 3,
          reason: 'replaySessionToEngine、构造期 restoreMemoryImage 与 '
              'resetConfig 三处都必须置守卫，缺一即启动/复位自写');
    });
  });

  group('Liveprog v2: 会话/预设带回使能与滑块', () {
    test('snapshot 携带 liveprog{enabled,params,codeHash}（schemaVersion 4）',
        () {
      final m = AppModel(testing: true);
      m.lpEnabled = true;
      m.lpParams[0] = 0.7;
      m.lpCode = '@init\nx = 1;\n@sample\nspl0 = 1;\n';
      final snap = PresetLibrary.snapshot(m, name: '__lp__');
      expect(snap.schemaVersion, 4);
      final lp = snap.params['liveprog'] as Map<String, dynamic>;
      expect(lp['enabled'], isTrue);
      expect((lp['params'] as List)[0], closeTo(0.7, 1e-9));
      expect((lp['codeHash'] as String).isNotEmpty, isTrue);
    });

    test('apply 恢复使能与滑块；指纹一致 → mismatch 为 false', () {
      final m = AppModel(testing: true);
      const code = '@init\nx = 1;\n@sample\nspl0 = 1;\n';
      m.lpCode = code;
      final src = AppModel(testing: true)
        ..lpCode = code
        ..lpEnabled = true;
      src.lpParams[2] = 0.5;
      final snap = PresetLibrary.snapshot(src, name: '__lp_src__');
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__lp_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.lpEnabled, isTrue);
      expect(m.lpParams[2], closeTo(0.5, 1e-9));
      expect(m.lpPresetCodeMismatch, isFalse);
    });

    test('apply 时编辑器代码与存档不一致 → mismatch 为 true', () {
      final m = AppModel(testing: true)..lpCode = '@init\ny = 2;\n@sample\nspl0 = 1;\n';
      final preset = AuraPreset(
        name: '__lp_mismatch__',
        createdAt: DateTime.now().toIso8601String(),
        params: {
          'liveprog': {
            'enabled': true,
            'params': List<double>.filled(8, 0.0),
            'codeHash': 'deadbeef',
          },
        },
      );
      PresetLibrary.apply(m, preset);
      expect(m.lpEnabled, isTrue);
      expect(m.lpPresetCodeMismatch, isTrue);
    });

    test('无 liveprog 节的全局预设：使能/滑块复位默认，脚本正文（会话级）保留', () {
      // 2026-10-16 语义定版：全局预设全部复写。lpCode 属会话级资源态，
      // 不在预设 params 内，故不随预设复写。
      final m = AppModel(testing: true)
        ..lpEnabled = true
        ..lpCode = 'keepme';
      m.lpParams[0] = 0.9;
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__legacy__',
              createdAt: DateTime.now().toIso8601String(),
              params: {
                'post': {'gain': 1.0, 'limiterEnable': true},
              }));
      expect(m.lpEnabled, isFalse, reason: '缺节 = 复位默认（关闭）');
      expect(m.lpCode, 'keepme', reason: '脚本正文是会话级资源，不随预设复写');
      expect(m.lpParams[0], isNot(closeTo(0.9, 1e-9)));
    });

    test('效果器自有预设（fullRewrite=false）：liveprog 缺省节不碰脚本态', () {
      final m = AppModel(testing: true)
        ..lpEnabled = true
        ..lpCode = 'keepme';
      m.lpParams[0] = 0.9;
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__scoped__',
              createdAt: DateTime.now().toIso8601String(),
              params: {
                'post': {'gain': 1.0, 'limiterEnable': true},
              }),
          fullRewrite: false);
      expect(m.lpEnabled, isTrue);
      expect(m.lpCode, 'keepme');
      expect(m.lpParams[0], closeTo(0.9, 1e-9));
    });

    test('setLiveprogCode 采纳声明默认值；同签名重应用保留用户值', () {
      final m = AppModel(testing: true);
      const code = 'slider1:1.5<0,2,0.01>vol\n@init\nx = 1;\n@sample\n'
          'spl0 *= slider1;\n';
      m.setLiveprogCode(code);
      expect(m.lpParams[0], closeTo(1.5, 1e-9));
      // 用户把滑块拉到 0.2 后只改注释重应用 → 保留用户值
      m.setLiveprogParam(0, 0.2);
      m.setLiveprogCode('$code// touched\n');
      expect(m.lpParams[0], closeTo(0.2, 1e-9));
      // 声明变化 → 采纳新默认值
      m.setLiveprogCode(code.replaceFirst('slider1:1.5', 'slider1:0.8'));
      expect(m.lpParams[0], closeTo(0.8, 1e-9));
    });

    test('unload 保留 lpCode，只关使能', () {
      final m = AppModel(testing: true)
        ..lpEnabled = true
        ..lpCode = 'keepme'
        ..lpStatus = 1;
      m.unloadLiveprog();
      expect(m.lpEnabled, isFalse);
      expect(m.lpStatus, 0);
      expect(m.lpCode, 'keepme');
    });
  });

  group('Liveprog v3: 脚本入口 FileGate L1', () {
    Directory makeTempDir() =>
        Directory.systemTemp.createTempSync('auradsp_lp_gate_');

    test('gateCheck：正常放行，超限/坏编码隔离', () {
      final d = makeTempDir();
      try {
        final ok = File('${d.path}${Platform.pathSeparator}a.eel')
          ..writeAsStringSync('@init\nx = 1;\n@sample\nspl0 = 1;\n');
        expect(LiveprogLibrary.gateCheck(ok), isNull);

        final big = File('${d.path}${Platform.pathSeparator}big.eel')
          ..writeAsBytesSync(List<int>.filled(
              LiveprogLibrary.maxScriptBytes + 1, 0x20));
        expect(LiveprogLibrary.gateCheck(big), 'tooLarge');

        final bad = File('${d.path}${Platform.pathSeparator}bad.eel')
          ..writeAsBytesSync([0xFF, 0xFE, 0x00, 0x41]);
        expect(LiveprogLibrary.gateCheck(bad), 'unreadable');
      } finally {
        d.deleteSync(recursive: true);
      }
    });

    test('listAll 跳过坏文件并计数，不中断整批', () {
      final d = makeTempDir();
      try {
        File('${d.path}${Platform.pathSeparator}good.eel')
            .writeAsStringSync('@init\nx = 1;\n@sample\nspl0 = 1;\n');
        File('${d.path}${Platform.pathSeparator}evil.eel')
            .writeAsBytesSync([0xFF, 0xFE]);
        final items = LiveprogLibrary.listAll([d.path]);
        expect(items.any((e) => e.name == 'good.eel'), isTrue);
        expect(items.any((e) => e.name == 'evil.eel'), isFalse);
        expect(LiveprogLibrary.lastSkipped, 1);
      } finally {
        d.deleteSync(recursive: true);
      }
    });

    test('deletePath：库外拒绝，库内删除，不存在幂等成功', () {
      final d = makeTempDir();
      try {
        // 库外路径一律拒绝
        expect(
            LiveprogLibrary.deletePath(
                '${d.path}${Platform.pathSeparator}x.eel', []),
            isFalse);
        // 库内（登记为外部目录）可删
        final f = File('${d.path}${Platform.pathSeparator}y.eel')
          ..writeAsStringSync('x');
        expect(LiveprogLibrary.deletePath(f.path, [d.path]), isTrue);
        expect(f.existsSync(), isFalse);
        // 不存在视为成功
        expect(LiveprogLibrary.deletePath(f.path, [d.path]), isTrue);
      } finally {
        d.deleteSync(recursive: true);
      }
    });

    test('renamePath：遍历名拒绝，同目录先写后删，目标存在拒绝', () {
      final d = makeTempDir();
      try {
        final old = File('${d.path}${Platform.pathSeparator}a.eel')
          ..writeAsStringSync('@init\nx = 1;\n@sample\nspl0 = 1;\n');
        expect(
            LiveprogLibrary.renamePath(old.path, '../evil.eel', [d.path]),
            isFalse);
        expect(old.existsSync(), isTrue);
        expect(
            LiveprogLibrary.renamePath(old.path, 'b.eel', [d.path]), isTrue);
        expect(old.existsSync(), isFalse);
        expect(
            File('${d.path}${Platform.pathSeparator}b.eel').existsSync(),
            isTrue);
        // 目标已存在 → 拒绝（调用方弹覆盖确认，不静默覆盖）
        final c = File('${d.path}${Platform.pathSeparator}c.eel')
          ..writeAsStringSync('c');
        expect(
            LiveprogLibrary.renamePath(
                '${d.path}${Platform.pathSeparator}b.eel', 'c.eel', [d.path]),
            isFalse);
        expect(c.readAsStringSync(), 'c');
      } finally {
        d.deleteSync(recursive: true);
      }
    });
  });

  group('BassMono: 低频单声道化', () {
    test('默认值：关闭 + 120Hz', () {
      final m = AppModel(testing: true);
      expect(m.bassmonoOn, isFalse);
      expect(m.bassmonoFreq, closeTo(120.0, 1e-9));
      expect(m.isStageEnabled('bassmono'), isFalse);
    });

    test('分频点钳位 20~300Hz', () {
      final m = AppModel(testing: true);
      m.setBassmonoFreq(10);
      expect(m.bassmonoFreq, closeTo(20.0, 1e-9));
      m.setBassmonoFreq(500);
      expect(m.bassmonoFreq, closeTo(300.0, 1e-9));
      m.setBassmonoFreq(80);
      expect(m.bassmonoFreq, closeTo(80.0, 1e-9));
    });

    test('toggleStage 翻转独立开关位', () {
      final m = AppModel(testing: true);
      m.toggleStage('bassmono');
      expect(m.bassmonoOn, isTrue);
      m.toggleStage('bassmono');
      expect(m.bassmonoOn, isFalse);
    });

    test('snapshot/apply 对称恢复使能与分频点', () {
      final src = AppModel(testing: true)
        ..setBassmonoEnabled(true)
        ..setBassmonoFreq(200);
      final snap = PresetLibrary.snapshot(src, name: '__bm__');
      final bm = snap.params['bassmono'] as Map<String, dynamic>;
      expect(bm['enable'], isTrue);
      expect((bm['freq'] as num).toDouble(), closeTo(200.0, 1e-9));

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__bm_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.bassmonoOn, isTrue);
      expect(m.bassmonoFreq, closeTo(200.0, 1e-9));
    });

    test('无 bassmono 节的全局预设：开关复位默认（关闭）', () {
      // 2026-10-16 语义定版：全局预设全部复写，缺节 = 复位默认。
      final m = AppModel(testing: true)..setBassmonoEnabled(true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__legacy__',
              createdAt: DateTime.now().toIso8601String(),
              params: {
                'post': {'gain': 0.0, 'limiterEnable': true},
              }));
      expect(m.bassmonoOn, isFalse);
    });
  });

  group('Haas: 差分环绕', () {
    test('默认值：关闭 + 12ms + 全湿', () {
      final m = AppModel(testing: true);
      expect(m.haasOn, isFalse);
      expect(m.haasDelayMs, closeTo(12.0, 1e-9));
      expect(m.haasMix, closeTo(1.0, 1e-9));
      expect(m.isStageEnabled('haas'), isFalse);
    });

    test('延迟/混合钳位', () {
      final m = AppModel(testing: true);
      m.setHaasDelay(-5);
      expect(m.haasDelayMs, closeTo(0.0, 1e-9));
      m.setHaasDelay(40);
      expect(m.haasDelayMs, closeTo(25.0, 1e-9));
      m.setHaasMix(1.5);
      expect(m.haasMix, closeTo(1.0, 1e-9));
      m.setHaasMix(-0.5);
      expect(m.haasMix, closeTo(0.0, 1e-9));
    });

    test('toggleStage 翻转独立开关位', () {
      final m = AppModel(testing: true);
      m.toggleStage('haas');
      expect(m.haasOn, isTrue);
      m.toggleStage('haas');
      expect(m.haasOn, isFalse);
    });

    test('snapshot/apply 对称恢复三字段', () {
      final src = AppModel(testing: true)
        ..setHaasEnabled(true)
        ..setHaasDelay(8)
        ..setHaasMix(0.6);
      final snap = PresetLibrary.snapshot(src, name: '__hs__');
      final hs = snap.params['haas'] as Map<String, dynamic>;
      expect(hs['enable'], isTrue);
      expect((hs['delay'] as num).toDouble(), closeTo(8.0, 1e-9));
      expect((hs['mix'] as num).toDouble(), closeTo(0.6, 1e-9));

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__hs_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.haasOn, isTrue);
      expect(m.haasDelayMs, closeTo(8.0, 1e-9));
      expect(m.haasMix, closeTo(0.6, 1e-9));
    });

    test('延迟侧切换：setHaasSide 归一 0/1 且快照恢复', () {
      final m = AppModel(testing: true);
      expect(m.haasSide, 0);
      m.setHaasSide(1);
      expect(m.haasSide, 1);
      m.setHaasSide(9);
      expect(m.haasSide, 1);
      m.setHaasSide(0);
      expect(m.haasSide, 0);

      final src = AppModel(testing: true)
        ..setHaasEnabled(true)
        ..setHaasSide(1);
      final snap = PresetLibrary.snapshot(src, name: '__hs_side__');
      final hs = snap.params['haas'] as Map<String, dynamic>;
      expect(hs['side'], 1);

      final m2 = AppModel(testing: true);
      PresetLibrary.apply(
          m2,
          AuraPreset(
              name: '__hs_side_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m2.haasSide, 1);
    });

    test('延迟不再有标称随设定值走（2026-10-19：删除预设标称）', () {
      final m = AppModel(testing: true)
        ..setHaasEnabled(true)
        ..setHaasDelay(15);
      // 旧行为：componentLatency('haas') 把设定值 15ms 冒充「≈标称」。
      // 新行为：诚实「未测量」——点 ↻ 后由引擎真探针（携带当前延迟值）
      // 实测；未实测绝不编数字。
      expect(m.componentLatency('haas').ms, 0.0);
      expect(m.componentLatency('haas').measured, isFalse);
      expect(m.componentLatency('haas').estimated, isFalse);
      m.setHaasEnabled(false);
      expect(m.componentLatency('haas').ms, 0.0);
    });
  });

  group('Exciter: 激励器', () {
    test('默认值：关闭 + 0.3 + 5kHz', () {
      final m = AppModel(testing: true);
      expect(m.exciterOn, isFalse);
      expect(m.exciterAmount, closeTo(0.3, 1e-9));
      expect(m.exciterHifreq, closeTo(5000.0, 1e-9));
      expect(m.isStageEnabled('exciter'), isFalse);
    });

    test('量/分频钳位', () {
      final m = AppModel(testing: true);
      m.setExciterAmount(2.0);
      expect(m.exciterAmount, closeTo(1.0, 1e-9));
      m.setExciterAmount(-1.0);
      expect(m.exciterAmount, closeTo(0.0, 1e-9));
      m.setExciterHifreq(1000);
      expect(m.exciterHifreq, closeTo(3000.0, 1e-9));
      m.setExciterHifreq(20000);
      expect(m.exciterHifreq, closeTo(10000.0, 1e-9));
    });

    test('toggleStage 翻转独立开关位', () {
      final m = AppModel(testing: true);
      m.toggleStage('exciter');
      expect(m.exciterOn, isTrue);
      m.toggleStage('exciter');
      expect(m.exciterOn, isFalse);
    });

    test('snapshot/apply 对称恢复三字段', () {
      final src = AppModel(testing: true)
        ..setExciterEnabled(true)
        ..setExciterAmount(0.7)
        ..setExciterHifreq(8000);
      final snap = PresetLibrary.snapshot(src, name: '__ex__');
      final ex = snap.params['exciter'] as Map<String, dynamic>;
      expect(ex['enable'], isTrue);
      expect((ex['amount'] as num).toDouble(), closeTo(0.7, 1e-9));
      expect((ex['hifreq'] as num).toDouble(), closeTo(8000.0, 1e-9));

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__ex_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.exciterOn, isTrue);
      expect(m.exciterAmount, closeTo(0.7, 1e-9));
      expect(m.exciterHifreq, closeTo(8000.0, 1e-9));
    });

    test('无 exciter 节：全局预设复位开关，效果器自有预设不碰', () {
      final m = AppModel(testing: true)..setExciterEnabled(true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__legacy__',
              createdAt: DateTime.now().toIso8601String(),
              params: {
                'post': {'gain': 0.0, 'limiterEnable': true},
              }));
      // 2026-10-16 语义定版：全局预设全部复写，缺节 = 复位默认（关闭）。
      expect(m.exciterOn, isFalse);

      // 效果器自有预设（fullRewrite=false）：缺 exciter 节不碰本效果器状态。
      final m2 = AppModel(testing: true)..setExciterEnabled(true);
      PresetLibrary.apply(
          m2,
          AuraPreset(
              name: '__own__',
              createdAt: DateTime.now().toIso8601String(),
              params: {
                'post': {'gain': 0.0, 'limiterEnable': true},
              }),
          fullRewrite: false);
      expect(m2.exciterOn, isTrue);
    });
  });

  group('DyneQ: 全参数动态EQ', () {
    test('默认值：全关 + 包络 2ms/120ms', () {
      final m = AppModel(testing: true);
      expect(m.dyneqOn, isFalse);
      expect(m.dyneqLowOn || m.dyneqMidOn || m.dyneqHighOn, isFalse);
      expect(m.dyneqAttackMs, closeTo(2.0, 1e-9));
      expect(m.dyneqReleaseMs, closeTo(120.0, 1e-9));
      expect(m.isStageEnabled('dyneq'), isFalse);
    });

    test('分段钳位', () {
      final m = AppModel(testing: true);
      m.setDyneqLowFreq(1.0);
      expect(m.dyneqLowFreq, closeTo(20.0, 1e-9));
      m.setDyneqMidQ(99.0);
      expect(m.dyneqMidQ, closeTo(10.0, 1e-9));
      m.setDyneqHighQ(0.1);
      expect(m.dyneqHighQ, closeTo(0.5, 1e-9));
      m.setDyneqMidRange(-5.0);
      expect(m.dyneqMidRange, closeTo(0.0, 1e-9));
      m.setDyneqLowThreshold(-99.0);
      expect(m.dyneqLowThreshold, closeTo(-60.0, 1e-9));
    });

    test('toggleStage 翻转总开关', () {
      final m = AppModel(testing: true);
      m.toggleStage('dyneq');
      expect(m.dyneqOn, isTrue);
      m.toggleStage('dyneq');
      expect(m.dyneqOn, isFalse);
    });

    test('Issue #4：graph.order 只留 12 个 vendor id（保序去杂）', () {
      expect(
        AppModel.filterVendorOrder('gate,tube,dyneq,filter,output'),
        'tube,output',
      );
      expect(
        AppModel.filterVendorOrder(
            'gate,filter,bassmono,tube,comp,bass,eq,arbmag,convolver,ddc,liveprog,crossfeed,stereo,haas,exciter,reverb,loudness,output'),
        'tube,comp,bass,eq,arbmag,convolver,ddc,liveprog,crossfeed,stereo,reverb,output',
      );
    });

    test('snapshot/apply 对称恢复三段', () {
      final src = AppModel(testing: true)
        ..setDyneqEnabled(true)
        ..setDyneqMidEnabled(true)
        ..setDyneqMidFreq(2000)
        ..setDyneqMidRange(12)
        ..setDyneqHighThreshold(-20);
      final snap = PresetLibrary.snapshot(src, name: '__dq__');
      final dq = snap.params['dyneq'] as Map<String, dynamic>;
      expect(dq['enable'], isTrue);
      expect(((dq['mid'] as Map)['freq'] as num).toDouble(), closeTo(2000.0, 1e-9));
      expect(((dq['mid'] as Map)['range'] as num).toDouble(), closeTo(12.0, 1e-9));
      expect(((dq['high'] as Map)['threshold'] as num).toDouble(), closeTo(-20.0, 1e-9));
      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__dq_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.dyneqOn, isTrue);
      expect(m.dyneqMidOn, isTrue);
      expect(m.dyneqMidFreq, closeTo(2000.0, 1e-9));
      expect(m.dyneqMidRange, closeTo(12.0, 1e-9));
      expect(m.dyneqHighThreshold, closeTo(-20.0, 1e-9));
    });

    test('无 dyneq 节：全局预设复位开关，效果器自有预设不碰', () {
      final m = AppModel(testing: true)..setDyneqEnabled(true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__legacy__',
              createdAt: DateTime.now().toIso8601String(),
              params: {
                'post': {'gain': 0.0, 'limiterEnable': true},
              }));
      // 2026-10-16 语义定版：全局预设全部复写，缺节 = 复位默认（关闭）。
      expect(m.dyneqOn, isFalse);

      // 效果器自有预设（fullRewrite=false）：缺 dyneq 节不碰本效果器状态。
      final m2 = AppModel(testing: true)..setDyneqEnabled(true);
      PresetLibrary.apply(
          m2,
          AuraPreset(
              name: '__own__',
              createdAt: DateTime.now().toIso8601String(),
              params: {
                'post': {'gain': 0.0, 'limiterEnable': true},
              }),
          fullRewrite: false);
      expect(m2.dyneqOn, isTrue);
    });
  });

  group('P-010: 每效果输出增益门 + 自动补偿', () {
    test('setter 下发引擎参数（镜像闭环）', () {
      final m = AppModel(testing: true);
      // setBassOutputGain 走 setFloat → mirror 回写同一字段
      m.setBassOutputGain(6.0);
      expect(m.bassOutputGain, closeTo(6.0, 1e-9));
      m.setBassOutputGain(99.0);
      expect(m.bassOutputGain, closeTo(6.0, 1e-9)); // 钳位 [-12,6]
      m.setBassOutputGain(-99.0);
      expect(m.bassOutputGain, closeTo(-12.0, 1e-9));
      m.setBassAutoGain(true);
      expect(m.bassAutoGain, isTrue);
    });

    test('五效果全部有独立字段与钳位', () {
      final m = AppModel(testing: true);
      for (final setter in [
        (double v) => m.setEqOutputGain(v),
        (double v) => m.setTubeOutputGain(v),
        (double v) => m.setCompOutputGain(v),
        (double v) => m.setReverbOutputGain(v),
      ]) {
        setter(9.0);
      }
      expect(m.eqOutputGain, closeTo(6.0, 1e-9));
      expect(m.tubeOutputGain, closeTo(6.0, 1e-9));
      expect(m.compOutputGain, closeTo(6.0, 1e-9));
      expect(m.reverbOutputGain, closeTo(6.0, 1e-9));
    });

    test('arbmag 有独立字段与钳位', () {
      final m = AppModel(testing: true);
      m.setArbmagOutputGain(12.0);
      expect(m.arbmagOutputGain, closeTo(6.0, 1e-9));
      m.setArbmagOutputGain(-20.0);
      expect(m.arbmagOutputGain, closeTo(-12.0, 1e-9));
      m.setArbmagAutoGain(true);
      expect(m.arbmagAutoGain, isTrue);
    });

    test('snapshot/apply 对称恢复 autoGain + outputGain', () {
      final src = AppModel(testing: true)
        ..setBassAutoGain(true)
        ..setBassOutputGain(4.5)
        ..setEqAutoGain(true)
        ..setEqOutputGain(-3.0)
        ..setArbmagAutoGain(true)
        ..setArbmagOutputGain(-1.5)
        ..setArbmagString('GraphicEQ: 20 0; 20000 0');
      final snap = PresetLibrary.snapshot(src, name: '__ag__');
      final bass = snap.params['bass'] as Map<String, dynamic>;
      expect(bass['autoGain'], isTrue);
      expect((bass['outputGain'] as num).toDouble(), closeTo(4.5, 1e-9));

      final arb = snap.params['arbmag'] as Map<String, dynamic>;
      expect(arb['autoGain'], isTrue);
      expect((arb['outputGain'] as num).toDouble(), closeTo(-1.5, 1e-9));
      expect(arb['string'], 'GraphicEQ: 20 0; 20000 0');

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__ag_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.bassAutoGain, isTrue);
      expect(m.bassOutputGain, closeTo(4.5, 1e-9));
      expect(m.eqAutoGain, isTrue);
      expect(m.eqOutputGain, closeTo(-3.0, 1e-9));
      expect(m.arbmagAutoGain, isTrue);
      expect(m.arbmagOutputGain, closeTo(-1.5, 1e-9));
      expect(m.arbmagString, 'GraphicEQ: 20 0; 20000 0');
    });

    test('Crossfeed: 默认值、模式联动与自定义分频/衰减', () {
      final m = AppModel(testing: true);
      expect(m.xfeedOn, isFalse);
      expect(m.xfeedMode, 0);
      expect(m.xfeedFcut, closeTo(700.0, 1e-9));
      expect(m.xfeedFeed, closeTo(4.5, 1e-9));

      // 切换 Chu Moy 预设
      m.setCrossfeedMode(1);
      expect(m.xfeedMode, 1);
      expect(m.xfeedFcut, closeTo(700.0, 1e-9));
      expect(m.xfeedFeed, closeTo(6.0, 1e-9));

      // 切换 Jan Meier 预设
      m.setCrossfeedMode(2);
      expect(m.xfeedMode, 2);
      expect(m.xfeedFcut, closeTo(650.0, 1e-9));
      expect(m.xfeedFeed, closeTo(9.5, 1e-9));

      // 自定义分频点与馈送量，联动切为自定义模式 3
      m.setCrossfeedFcut(800.0);
      expect(m.xfeedMode, 3);
      expect(m.xfeedFcut, closeTo(800.0, 1e-9));

      m.setCrossfeedFeed(7.5);
      expect(m.xfeedMode, 3);
      expect(m.xfeedFeed, closeTo(7.5, 1e-9));

      // 验证快照与恢复对称性
      m.setCrossfeedEnabled(true);
      final snap = PresetLibrary.snapshot(m, name: '__xf_snap__');
      final xf = snap.params['crossfeed'] as Map<String, dynamic>;
      expect(xf['enable'], isTrue);
      expect(xf['mode'], 3);
      expect(xf['fcut'], closeTo(800.0, 1e-9));
      expect(xf['feed'], closeTo(7.5, 1e-9));

      // 重置并恢复
      m.setCrossfeedMode(0);
      m.setCrossfeedEnabled(false);
      PresetLibrary.apply(m, snap);
      expect(m.xfeedOn, isTrue);
      expect(m.xfeedMode, 3);
      expect(m.xfeedFcut, closeTo(800.0, 1e-9));
      expect(m.xfeedFeed, closeTo(7.5, 1e-9));
    });

    test('SpatialReverb: setReverbCustomParam 调整干湿比不误关混响', () {
      final m = AppModel(testing: true);
      m.selectReverbPreset(0); // 大音乐厅
      expect(m.isSpatialReverbOn, isTrue);

      // 用户拖动干湿比滑块
      m.setReverbCustomParam('wet', 0.6);
      expect(m.reverbPreset, -2); // 变为自定义模式
      expect(m.fvOn, isTrue);
      expect(m.fvWet, closeTo(0.6, 1e-9));
      expect(m.isSpatialReverbOn, isTrue); // 仍旧保持开启，绝不误关闭！
    });
  });

  group('Gate + Deesser', () {
    test('默认值', () {
      final m = AppModel(testing: true);
      expect(m.gateOn, isFalse);
      expect(m.gateThreshold, closeTo(-40.0, 1e-9));
      expect(m.gateAttackMs, closeTo(10.0, 1e-9));
      expect(m.gateReleaseMs, closeTo(100.0, 1e-9));
      expect(m.gateAutoGain, isFalse);
      expect(m.deesserOn, isFalse);
      expect(m.deesserFreq, closeTo(6000.0, 1e-9));
      expect(m.deesserAmount, closeTo(0.5, 1e-9));
      expect(m.deesserThreshold, closeTo(-26.0, 1e-9));
      expect(m.isStageEnabled('gate'), isFalse);
    });

    test('钳位', () {
      final m = AppModel(testing: true);
      m.setGateThreshold(-100);
      expect(m.gateThreshold, closeTo(-60.0, 1e-9));
      m.setGateThreshold(10);
      expect(m.gateThreshold, closeTo(0.0, 1e-9));
      m.setGateAttack(0);
      expect(m.gateAttackMs, closeTo(1.0, 1e-9));
      m.setGateRelease(9999);
      expect(m.gateReleaseMs, closeTo(500.0, 1e-9));
      m.setDeesserFreq(100);
      expect(m.deesserFreq, closeTo(2000.0, 1e-9));
      m.setDeesserAmount(5);
      expect(m.deesserAmount, closeTo(1.0, 1e-9));
      m.setDeesserThreshold(-100);
      expect(m.deesserThreshold, closeTo(-48.0, 1e-9));
      m.setDeesserThreshold(0);
      expect(m.deesserThreshold, closeTo(-6.0, 1e-9));
    });

    test('toggleStage 翻转 gate', () {
      final m = AppModel(testing: true);
      m.toggleStage('gate');
      expect(m.gateOn, isTrue);
      expect(m.isStageEnabled('gate'), isTrue);
      m.toggleStage('gate');
      expect(m.gateOn, isFalse);
    });

    test('snapshot/apply 对称恢复 gate + deesser', () {
      final src = AppModel(testing: true)
        ..setGateEnabled(true)
        ..setGateThreshold(-35)
        ..setGateAttack(20)
        ..setGateRelease(200)
        ..setGateAutoGain(true)
        ..setDeesserEnabled(true)
        ..setDeesserFreq(7500)
        ..setDeesserAmount(0.8)
        ..setDeesserThreshold(-34.5);
      final snap = PresetLibrary.snapshot(src, name: '__gate__');
      final g = snap.params['gate'] as Map<String, dynamic>;
      expect(g['enable'], isTrue);
      expect((g['threshold'] as num).toDouble(), closeTo(-35.0, 1e-9));
      expect(g['autoGain'], isTrue);
      final d = snap.params['deesser'] as Map<String, dynamic>;
      expect(d['enable'], isTrue);
      expect((d['freq'] as num).toDouble(), closeTo(7500.0, 1e-9));
      expect((d['threshold'] as num).toDouble(), closeTo(-34.5, 1e-9));

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__gate_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.gateOn, isTrue);
      expect(m.gateThreshold, closeTo(-35.0, 1e-9));
      expect(m.gateReleaseMs, closeTo(200.0, 1e-9));
      expect(m.gateAutoGain, isTrue);
      expect(m.deesserOn, isTrue);
      expect(m.deesserFreq, closeTo(7500.0, 1e-9));
      expect(m.deesserAmount, closeTo(0.8, 1e-9));
      expect(m.deesserThreshold, closeTo(-34.5, 1e-9));
    });
  });

  group('Bass v3.1: ViPER 三模式 + 心理声学接线', () {
    // 注意：AppModel 构造会 spawn 真实 isolate，其 getParams 回读（float32）
    // 可能竞态覆盖字段；非二进制精确常量（0.35/0.7/0.707/0.8）一律用 1e-6。
    test('mode 宏写入谐波配方（不再碰 shelf）', () {
      final m = AppModel(testing: true);
      m.setBassMode(1);
      expect(m.bassMode, 1);
      expect(m.bassHarmonics, closeTo(0.35, 1e-6));
      expect(m.bassHarmonicBlend, closeTo(0.5, 1e-9));
      m.setBassMode(2);
      expect(m.bassHarmonics, closeTo(0.7, 1e-6));
      expect(m.bassHarmonicBlend, closeTo(0.7, 1e-6));
      m.setBassMode(0);
      expect(m.bassHarmonics, closeTo(0.0, 1e-9));
    });

    test('谐波三滑块下发引擎（不再是死控件）', () {
      final m = AppModel(testing: true);
      m.setBassHarmonics(0.6);
      expect(m.bassHarmonics, closeTo(0.6, 1e-9));
      m.setBassHarmonicBlend(0.4);
      expect(m.bassHarmonicBlend, closeTo(0.4, 1e-9));
      m.setBassSubFloor(15);
      expect(m.bassSubFloor, closeTo(15.0, 1e-9));
      m.setBassCutoff(200);
      expect(m.bassCutoff, closeTo(200.0, 1e-9));
    });

    test('F-19 subfreq 与 cutoff 联动（sub < cutoff，不再静默改值）', () {
      final m = AppModel(testing: true);
      // 先降 cutoff 到下限 30，再设 subfreq=40 → 被钳到 29（< cutoff）。
      m.setBassCutoff(30);
      m.setBassSubFloor(40);
      expect(m.bassSubFloor, closeTo(29.0, 1e-9));
      expect(m.bassSubFloor < m.bassCutoff, isTrue);
      // 正常组合不受影响。
      m.setBassCutoff(200);
      m.setBassSubFloor(40);
      expect(m.bassSubFloor, closeTo(40.0, 1e-9));
      // 降 cutoff 到 30 → subFloor 联动压到 29。
      m.setBassCutoff(30);
      expect(m.bassSubFloor, closeTo(29.0, 1e-9));
      // cutoff 越界钳到 [30,300]。
      m.setBassCutoff(5);
      expect(m.bassCutoff, closeTo(30.0, 1e-9));
      m.setBassCutoff(999);
      expect(m.bassCutoff, closeTo(300.0, 1e-9));
    });

    test('snapshot/apply 对称（含谐波三件套）', () {
      final src = AppModel(testing: true)
        ..setBassMode(2)
        ..setBassIntensity(0.6)
        ..setBassCutoff(140)
        ..setBassHarmonics(0.75)
        ..setBassHarmonicBlend(0.65)
        ..setBassSubFloor(20);
      final snap = PresetLibrary.snapshot(src, name: '__bass31__');
      final b = snap.params['bass'] as Map<String, dynamic>;
      expect(b['mode'], 2);
      expect((b['harmonics'] as num).toDouble(), closeTo(0.75, 1e-9));

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__bass31_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.bassMode, 2);
      expect(m.bassHarmonics, closeTo(0.75, 1e-9));
      expect(m.bassHarmonicBlend, closeTo(0.65, 1e-9));
      expect(m.bassSubFloor, closeTo(20.0, 1e-9));
    });
  });

  group('Filter: 独立滤波器', () {
    test('默认值 + 钳位 + 开关', () {
      final m = AppModel(testing: true);
      expect(m.filterOn, isFalse);
      expect(m.filterType, 0);
      expect(m.filterFreq, closeTo(80.0, 1e-9));
      expect(m.filterQ, closeTo(0.707, 1e-6)); // 见 Bass v3.1 组注：防 isolate 回读竞态
      m.setFilterType(9);
      expect(m.filterType, 2);
      m.setFilterFreq(1);
      expect(m.filterFreq, closeTo(20.0, 1e-9));
      m.setFilterQ(99);
      expect(m.filterQ, closeTo(10.0, 1e-9));
      m.toggleStage('filter');
      expect(m.filterOn, isTrue);
      expect(m.isStageEnabled('filter'), isTrue);
    });

    test('snapshot/apply 对称', () {
      final src = AppModel(testing: true)
        ..setFilterEnabled(true)
        ..setFilterType(1)
        ..setFilterFreq(200)
        ..setFilterQ(1.0);
      final snap = PresetLibrary.snapshot(src, name: '__ft__');
      final f = snap.params['filter'] as Map<String, dynamic>;
      expect(f['enable'], isTrue);
      expect(f['type'], 1);

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__ft_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.filterOn, isTrue);
      expect(m.filterType, 1);
      expect(m.filterFreq, closeTo(200.0, 1e-9));
      expect(m.filterQ, closeTo(1.0, 1e-9));
    });
  });

  group('Loudness: 响度补偿', () {
    test('默认值 + 钳位 + 开关', () {
      final m = AppModel(testing: true);
      expect(m.loudnessOn, isFalse);
      expect(m.loudnessAmount, closeTo(0.5, 1e-9));
      m.setLoudnessAmount(5);
      expect(m.loudnessAmount, closeTo(1.0, 1e-9));
      m.setLoudnessAmount(-1);
      expect(m.loudnessAmount, closeTo(0.0, 1e-9));
      m.toggleStage('loudness');
      expect(m.loudnessOn, isTrue);
      expect(m.isStageEnabled('loudness'), isTrue);
    });

    test('snapshot/apply 对称', () {
      final src = AppModel(testing: true)
        ..setLoudnessEnabled(true)
        ..setLoudnessAmount(0.8);
      final snap = PresetLibrary.snapshot(src, name: '__ld__');
      final ld = snap.params['loudness'] as Map<String, dynamic>;
      expect(ld['enable'], isTrue);
      expect((ld['amount'] as num).toDouble(), closeTo(0.8, 1e-6)); // 防 isolate 回读竞态

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__ld_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.loudnessOn, isTrue);
      expect(m.loudnessAmount, closeTo(0.8, 1e-6)); // 防 isolate 回读竞态
    });
  });

  group('Legacy stages: 快照/恢复往返', () {
    test('tube/stereo/shelf/input/limiter/bass/comp/fv 全节往返', () {
      final src = AppModel(testing: true)
        ..setTubeEnabled(true)
        ..setTubeGain(6.0)
        ..setStereoEnabled(true)
        ..setStereoMix(0.5)
        ..setInt('shelf.enable', 1)
        ..setFloat('shelf.freq', 100.0)
        ..setFloat('shelf.gain', 6.0)
        ..setInputGain(-6.0)
        ..setInputBalanceL(0.5)
        ..setInt('limiter.enable', 1)
        ..setFloat('post.gain', 6.0)
        ..setBassIntensity(0.5)
        ..setCompEnabled(true)
        ..setCompGranularity(2)
        ..setFreeverbEnabled(true)
        ..setReverbCustomParam('wet', 0.5);
      final snap = PresetLibrary.snapshot(src, name: '__legacy__');

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__legacy_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      expect(m.tubeOn, isTrue);
      expect(m.tubeGain, closeTo(6.0, 1e-9));
      expect(m.stereoOn, isTrue);
      expect(m.stereoMix, closeTo(0.5, 1e-9));
      expect(m.shelfOn, isTrue);
      expect(m.shelfFreq, closeTo(100.0, 1e-9));
      expect(m.inputGain, closeTo(-6.0, 1e-9));
      expect(m.inputBalanceL, closeTo(0.5, 1e-9));
      expect(m.limiterOn, isTrue);
      expect(m.postGain, closeTo(6.0, 1e-9));
      expect(m.bassIntensity, closeTo(0.5, 1e-9));
      expect(m.compOn, isTrue);
      expect(m.compGranularity, 2);
      expect(m.fvOn, isTrue);
      expect(m.fvWet, closeTo(0.5, 1e-9));
    });

    test('F-06 输入平衡 3..8：预设往返 + 会话回放全量下发', () async {
      final src = AppModel(testing: true);
      for (var c = 3; c <= 8; c++) {
        src.setParamById('input.balance.$c', 0.5 + c * 0.1);
      }
      final snap = PresetLibrary.snapshot(src, name: '__input_bal__');
      final input = snap.params['input'] as Map<String, dynamic>;
      expect((input['balance3'] as num).toDouble(), closeTo(0.8, 1e-9));
      expect((input['balance8'] as num).toDouble(), closeTo(1.3, 1e-9));

      final m = AppModel(testing: true);
      PresetLibrary.apply(
          m,
          AuraPreset(
              name: '__input_bal_apply__',
              createdAt: DateTime.now().toIso8601String(),
              params: snap.params));
      for (var c = 3; c <= 8; c++) {
        expect(m.mirrorFloat('input.balance.$c', 1.0),
            closeTo(0.5 + c * 0.1, 1e-9));
      }
      m.sentParamsForTesting.clear();
      await m.replaySessionToEngine();
      for (var c = 3; c <= 8; c++) {
        final hits = m.sentParamsForTesting
            .where((e) => e['id'] == 'input.balance.$c')
            .toList();
        expect(hits, isNotEmpty, reason: '会话回放缺 input.balance.$c');
        expect((hits.last['value'] as num).toDouble(),
            closeTo(0.5 + c * 0.1, 1e-9));
      }
      src.dispose();
      m.dispose();
    });

    test('自定义态下 enable 不得切回 preset（regression：wet 曾被 0.45 覆盖）', () {
      final m = AppModel(testing: true);
      m.setReverbCustomParam('wet', 0.5);
      m.setReverbCustomParam('decay', 0.7);
      expect(m.reverbPreset, -2);
      // 自定义态重复 enable：只开开关，不许碰参数
      m.setSpatialReverbEnabled(true);
      expect(m.fvWet, closeTo(0.5, 1e-9));
      expect(m.fvDecay, closeTo(0.7, 1e-9));
      expect(m.reverbPreset, -2);
    });

    test('Issue #3 方案A：自定义态关开关落 -1，开回来恢复 -2 与参数', () {
      final m = AppModel(testing: true);
      m.setReverbCustomParam('wet', 0.5);
      m.setReverbCustomParam('decay', 0.7);
      expect(m.reverbPreset, -2);
      expect(m.fvOn, isTrue);
      // 关：引擎唯一开关落 -1，参数不动
      m.setSpatialReverbEnabled(false);
      expect(m.reverbPreset, -1);
      expect(m.fvOn, isFalse);
      expect(m.fvWet, closeTo(0.5, 1e-9));
      expect(m.fvDecay, closeTo(0.7, 1e-9));
      // 开：恢复自定义，不许串入 preset 0
      m.setSpatialReverbEnabled(true);
      expect(m.reverbPreset, -2);
      expect(m.fvOn, isTrue);
      expect(m.fvWet, closeTo(0.5, 1e-9));
      expect(m.fvDecay, closeTo(0.7, 1e-9));
    });

    test('非自定义态关开关落 -1，开回上次预设（不再固定 0）', () {
      final m = AppModel(testing: true);
      m.selectReverbPreset(3);
      expect(m.reverbPreset, 3);
      m.setSpatialReverbEnabled(false);
      expect(m.reverbPreset, -1);
      expect(m.fvOn, isFalse);
      m.setSpatialReverbEnabled(true);
      expect(m.reverbPreset, 3);
    });
  });

  // ---------------------------------------------------------------------
  // 字符串回读三 id（预设 §8.1 / 调研 §1）：引擎 get_param 字符串路径 +
  // isolate 转发 + state 对账消费。源码形状钉死（isolate 闭包不可直接驱动）。
  // ---------------------------------------------------------------------
  group('字符串回读（eq.curve / arbmag.string / liveprog.code）', () {
    test('isolate getParams 转发三串且带独立 cap', () {
      final src = readRepoSource('lib/engine/isolate/audio_control_ops.dart');
      // 源码格式化（换行、参数分行）不应让契约失效：比较前去掉空白。
      final srcNoWs = src.replaceAll(RegExp(r'\s+'), '');
      expect(
          srcNoWs.contains(
              "AuraDspLib.getString(p,h,'liveprog.code',256*1024,)"),
          isTrue,
          reason: 'liveprog.code 回读（cap 256 KiB，与 set 上限一致）');
      expect(
          srcNoWs.contains(
              "AuraDspLib.getString(p,h,'arbmag.string',256*1024,)"),
          isTrue,
          reason: 'arbmag.string 回读（cap 256 KiB）');
      expect(srcNoWs.contains("AuraDspLib.getString(p,h,'eq.curve',4096)"),
          isTrue, reason: 'eq.curve 回读（cap 4 KiB = set 侧上限，不浪费大缓冲）');
      // 三键必须随 'evt':'params' 一并发出
      expect(src.contains("'lpCode': lpCodeRb"), isTrue);
      expect(src.contains("'arbmagString': arbmagRb"), isTrue);
      expect(src.contains("'eqCurve': eqCurveRb"), isTrue);
      // R7（2026-12-06 全库审查）：id 分配经所有权容器统一释放。旧实现靠
      // finally 里的手工白名单（此前的 iArbN, iLpCode… 断言），实测漏放
      // 62 个变量；三个字符串 id 也不再预分配（getString 内部自建并释放）。
      expect(src.contains('final idArena = NativeIdArena();'), isTrue,
          reason: 'id 分配必须经所有权容器（审查 R7）');
      expect(src.contains('idArena.dispose();'), isTrue,
          reason: 'finally 统一释放全部登记 id');
      expect(src.contains('for (final q in ['), isFalse,
          reason: '手工白名单式释放不得回潮（R7 的结构性根因）');
    });

    test('state params 分支消费三键（lpCode 只补空 / arbmag 采纳 / eqCurve 存对账字段）', () {
      final src = _readStateLibrary();
      final i = src.indexOf("case 'params':");
      expect(i, greaterThan(-1));
      // 回读块距 case 头超过 9000 字符（params 分支先逐字段赋值），故守卫断言
      // 直接对整文件做 contains；排序断言只看回读块局部窗口。
      // lpCode 只在本地为空时补位——绝不覆盖编辑器内容（v2 铁律）
      expect(src.contains('lpCode == null || lpCode!.isEmpty'), isTrue,
          reason: 'lpCode 补位必须守卫本地为空（编辑器内容即真相）');
      // arbmagString 非空即采纳（引擎是已应用曲线真相源）
      expect(src.contains('rbArb is String && rbArb.isNotEmpty'), isTrue);
      // eqCurve 存独立对账字段，不回灌 eqGains/eqFreqs
      expect(src.contains('engineEqCurve = rbEq.isEmpty ? null : rbEq'), isTrue);
      final rbIdx = src.indexOf('final rbEq');
      expect(rbIdx, greaterThan(-1));
      final rbWindow = src.substring(rbIdx, rbIdx + 1500);
      expect(rbWindow.contains('eqGains ='), isFalse,
          reason: '字符串回读不得回写 eqGains（避免与用户拖拽打架）');
    });

    test('getString 是读缓冲包装（不加导出符号：走既有 getParam）', () {
      final src =
          File('lib/engine/auradsp_ffi.dart').readAsStringSync();
      final i = src.indexOf('static String? getString(');
      expect(i, greaterThan(-1));
      final body = src.substring(i, i + 700);
      expect(body.contains('lib.getParam(handle, idp, vp.cast(), capBytes + 1)'),
          isTrue, reason: '必须经既有 get_param（bytes = cap+1 满足 len+1 契约）');
      expect(body.contains('if (rc != 0) return null'), isTrue,
          reason: 'E_PARAM（超 cap）→ null，调用方按 null 跳过');
    });

    test('engineEqCurve 字段存在且不进 snapshot（纯对账，不持久化）', () {
      final m = AppModel(testing: true);
      expect(m.engineEqCurve, isNull);
      m.engineEqCurve = '20:0;1000:3;20000:0';
      final snap = PresetLibrary.snapshot(m, name: 't');
      final flat = snap.params.toString();
      expect(flat.contains('20:0;1000:3'), isFalse,
          reason: 'engineEqCurve 是引擎回显缓存，不入预设/会话 schema');
      m.dispose();
    });
  });

  group('Issue #2 测试隔离', () {
    test('testing 构造不拉 isolate、不落 session', () {
      final dir = Directory.systemTemp.createTempSync('auradsp_iso2_');
      try {
        ConfigManager.baseDirOverride = dir.path;
        final m = AppModel(testing: true);
        // setter 照常走本地 mirror（回读值不断言引擎，只断言内存态）。
        m.setTubeGain(6.0);
        expect(m.tubeGain, closeTo(6.0, 1e-9));
        // isolate 从未拉起：连接态恒为 connecting。
        expect(m.conn, EngineConn.connecting);
        // session 绝不落盘（构造回放 + 防抖自动保存 + dispose 全跳过）。
        m.dispose();
        expect(File('${dir.path}${Platform.pathSeparator}session_state.json').existsSync(), isFalse);
      } finally {
        ConfigManager.baseDirOverride = null;
      }
    });
  });

  // P3-2（2026-10-28）：枚举结果为空时此前会塞 3~2 条带「Realtek / USB Audio
  // Device」名字的伪造设备。启动初期用户选中即写入 config 并落盘，语义是
  // 「选了一个不存在的设备」。设备面板自带「默认设备」项与失效项兜底。
  group('P3-2: 设备列表不伪造', () {
    test('无枚举结果时两个列表都为空，且不含任何硬编码厂商名', () {
      final m = AppModel(testing: true);
      m.wasapiDevices = <AudioDeviceItem>[];
      m.vaioDetectInfo = <String, dynamic>{};
      expect(m.filteredWasapiInputs, isEmpty);
      expect(m.filteredWasapiOutputs, isEmpty);
      final all = <AudioDeviceItem>[
        ...m.filteredWasapiInputs,
        ...m.filteredWasapiOutputs,
      ];
      expect(
        all.any((d) => d.name.toLowerCase().contains('realtek')),
        isFalse,
        reason: '不得把厂商名当占位数据写进设备列表',
      );
    });

    test('有真实设备时按渲染/录制拆分，并过滤虚拟驱动自身', () {
      final m = AppModel(testing: true);
      m.wasapiDevices = <AudioDeviceItem>[
        const AudioDeviceItem(
            id: 'a', name: 'Speakers (USB DAC)', isRender: true),
        const AudioDeviceItem(
            id: 'b', name: 'AuraVAIO Virtual', isRender: true),
        const AudioDeviceItem(id: 'c', name: 'Mic (USB)', isRender: false),
      ];
      expect(
        m.filteredWasapiOutputs.map((e) => e.name).toList(),
        ['Speakers (USB DAC)'],
      );
      // 输入侧允许环回（播放端点内录），故 render 端点也在列表里；
      // 两个列表共同的行为是「只过滤虚拟驱动自身」。
      expect(
        m.filteredWasapiInputs.map((e) => e.name).toList(),
        ['Speakers (USB DAC)', 'Mic (USB)'],
      );
    });
  });

  group('可视化配置持久化（2026-10-31）', () {
    const custom = VisualizerConfig(
      style: VisualizerStyle.tornado,
      colorTheme: VisualizerColorTheme.aurora,
      sensitivity: 2.2,
      barCount: 64,
      showLyrics: true,
      lyricsSource: LyricsSource.kugou,
    );

    test('config.json round-trip 保留全部可视化参数', () {
      final cfg = AppConfig(visualizerConfig: custom);
      final restored = AppConfig.fromJson(cfg.toJson());
      expect(restored.visualizerConfig.style, VisualizerStyle.tornado);
      expect(restored.visualizerConfig.colorTheme, VisualizerColorTheme.aurora);
      expect(restored.visualizerConfig.sensitivity, 2.2);
      expect(restored.visualizerConfig.barCount, 64);
      expect(restored.visualizerConfig.showLyrics, isTrue);
      expect(restored.visualizerConfig.lyricsSource, LyricsSource.kugou);
    });

    test('预设快照包含 visualizer 节，应用后可完整恢复', () {
      final m = AppModel(testing: true)..setVisualizerConfig(custom);
      final snap = PresetLibrary.snapshot(m, name: '__viz_preset__');
      expect((snap.params['visualizer'] as Map).containsKey('style'), isTrue,
          reason: '可视化参数必须进入预设快照，否则预设不完整');
      // 逐键对齐：VisualizerConfig 新增字段若忘了注册 ParamSpec，
      // 这里会红（防止「新增可视化参数只进 config 不进预设」的静默缺口）。
      expect(
        (snap.params['visualizer'] as Map).keys.toSet(),
        const VisualizerConfig().toJson().keys.toSet(),
        reason: 'visualizer 节键集必须与 VisualizerConfig.toJson 完全一致',
      );

      final m2 = AppModel(testing: true);
      PresetLibrary.apply(
        m2,
        AuraPreset(
          name: '__viz_preset__',
          createdAt: DateTime.now().toIso8601String(),
          params: snap.params,
        ),
      );
      expect(m2.visualizerConfig.value.style, VisualizerStyle.tornado);
      expect(m2.visualizerConfig.value.sensitivity, 2.2);
      expect(m2.visualizerConfig.value.lyricsSource, LyricsSource.kugou);
      expect(m2.visualizerConfig.value.showLyrics, isTrue);
    });

    test('会话记忆保存并恢复可视化配置', () {
      final m = AppModel(testing: true)..setVisualizerConfig(custom);
      expect(SessionMemory.save(m), isTrue);

      final session = SessionMemory.load();
      expect(session, isNotNull);
      expect(session!['visualizer'], isA<Map>());
      expect((session['visualizer'] as Map)['style'], 'tornado');

      final m2 = AppModel(testing: true);
      SessionMemory.restoreMemoryImage(m2, session);
      expect(m2.visualizerConfig.value.style, VisualizerStyle.tornado);
      expect(m2.visualizerConfig.value.lyricsSource, LyricsSource.kugou);
      expect(m2.visualizerConfig.value.barCount, 64);
    });

    test('根目录配置文件不会被当成幽灵预设', () {
      // 预设根目录同时住着 config.json / session_state.json / file_paths.json……
      // 旧实现把根目录下**所有** *.json 当预设 → listAll 里出现删不掉的
      // "Unnamed" 条目；点选即 params 为空 → 全量复写 = 静默恢复出厂。
      final sep = Platform.pathSeparator;
      final root = ConfigManager.baseDir;
      final probes = <String, String>{
        'config.json': '{"sampleRate":48000,"maxBlockFrames":1024}',
        'session_state.json': '{"ok":true}',
        'file_paths.json': '{"lastIr":"C:/ir.wav"}',
        'empty_params.json': '{"name":"Broken","parameters":{}}',
      };
      final written = <File>[];
      probes.forEach((name, content) {
        final f = File('$root$sep$name');
        f.writeAsStringSync(content);
        written.add(f);
      });
      addTearDown(() {
        for (final f in written) {
          if (f.existsSync()) f.deleteSync();
        }
      });

      final all = PresetLibrary.listAll();
      expect(
        all.where((p) => probes.keys.any(
            (n) => p.name == n || p.name == n.replaceAll('.json', ''))),
        isEmpty,
        reason: '非预设 JSON 不得进入预设列表',
      );
      expect(all.any((p) => p.name == 'Broken'), isFalse,
          reason: 'parameters 为空的条目不是有效预设');
      expect(all.any((p) => p.name == 'Unnamed'), isFalse,
          reason: '"Unnamed" 是旧实现给无 name 文件补的默认名，属幽灵预设特征');
    });

    test('出厂预设应用不覆盖用户可视化偏好', () {
      final m = AppModel(testing: true)..setVisualizerConfig(custom);
      final factory = PresetLibrary.listAll().where((p) => p.isFactory).toList();
      expect(factory, isNotEmpty, reason: '出厂预设资产应已落盘');
      for (final p in factory) {
        PresetLibrary.apply(m, p);
        expect(m.visualizerConfig.value.style, VisualizerStyle.tornado,
            reason: '出厂预设 ${p.name} 不得重置可视化风格');
        expect(m.visualizerConfig.value.colorTheme, VisualizerColorTheme.aurora,
            reason: '出厂预设 ${p.name} 不得重置可视化配色');
        expect(m.visualizerConfig.value.showLyrics, isTrue,
            reason: '出厂预设 ${p.name} 不得关闭歌词');
      }
    });
  });

  group('预设/记忆修复回归（2026-12-18）', () {


    test('非 v10 会话文件在 load 阶段隔离并返回 null', () {
      final dir = Directory.systemTemp.createTempSync('auradsp_v9_');
      final prev = ConfigManager.baseDir;
      ConfigManager.baseDirOverride = dir.path;
      try {
        Directory(File(SessionMemory.sessionPath).parent.path)
            .createSync(recursive: true);
        File(SessionMemory.sessionPath).writeAsStringSync(
            '{"version":9,"parameters":{"post":{"gain":1.25}}}');
        expect(SessionMemory.load(), isNull);
        final quarantined = dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.contains('session_state.json.corrupt-'))
            .toList();
        expect(quarantined, hasLength(1));
        expect(quarantined.single.readAsStringSync(), contains('"version":9'));
      } finally {
        ConfigManager.baseDirOverride = prev;
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('可视化编辑不会把已载入的工厂预设标脏（指纹不含 visualizer）', () {
      final m = AppModel(testing: true);
      final factory = PresetLibrary.listAll().where((p) => p.isFactory).first;
      m.loadPreset(factory);
      expect(m.presetDirty, isFalse);
      m.setVisualizerConfig(
        m.config.visualizerConfig.copyWith(
          style: VisualizerStyle.tornado,
          colorTheme: VisualizerColorTheme.aurora,
        ),
      );
      expect(m.evaluatePresetDirty(), isFalse);
    });

    test('systemFx 模式部分应用会记账并阻止「干净已载入」高亮', () {
      final m = AppModel(testing: true)
        ..audioMode = AndroidProcessingMode.systemFx.id;
      final factory = PresetLibrary.listAll().where((p) => p.isFactory).first;
      final skipped = m.loadPreset(factory);
      expect(skipped, greaterThan(0));
      expect(m.presetDirty, isTrue,
          reason: '部分应用不得再按名字高亮为当前预设');
    });

    test('点号键兼容嵌套写法；应用不修改调用方 params', () {
      final nested = AuraPreset(
        name: '__nested_comp__',
        createdAt: DateTime.now().toIso8601String(),
        params: {
          'comp': {
            'band1': {'threshold': -20.0},
          },
        },
      );
      final m = AppModel(testing: true);
      PresetLibrary.apply(m, nested, fullRewrite: false);
      expect(m.compBandThresholds[0], closeTo(-20.0, 1e-9));
      expect((nested.params['comp'] as Map).length, 1,
          reason: '应用只操作副本，不得给调用方预设补键');
    });

    test('与出厂同名的保存自动改名，避免两个同名项', () {
      final dir = Directory.systemTemp.createTempSync('auradsp_shadow_');
      final prev = ConfigManager.baseDir;
      ConfigManager.baseDirOverride = dir.path;
      try {
        final m = AppModel(testing: true);
        final saved = m.saveAsUserPreset('Pop Vocal Clarity');
        expect(saved, 'Pop Vocal Clarity (2)');
        final all = PresetLibrary.listAll();
        expect(all.where((p) => p.name == saved), hasLength(1));
        expect(all.where((p) => p.name == 'Pop Vocal Clarity'), hasLength(1),
            reason: '原出厂项只能有一份');
      } finally {
        ConfigManager.baseDirOverride = prev;
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      }
    });
  });
}
