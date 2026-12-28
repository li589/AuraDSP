// app1_review_fixes_test.dart — 待处理列表 §3.4 里 App 侧「无需裁定」小项的
// 行为回归（2026-12-28 批次 5）。每条对应一个审查条目，注释里写了它钉住的
// 那一次改动；变异验证见 .ai/memory/2026-12-28.md。
//
//   APP1-37（残余）隔离名单读入即规范化      APP1-45  导入闸与列表闸同口径
//   APP1-65        采集失效后不报 active    APP1-111 默认层文件走 ResourceGate
//   APP1-120       subFolder 校验 + 开发候选开关
//   APP1-136       viz backend 非字符串不抛
//
// APP1-49 不在这里：displayName 首词候选是有意设计（脚本约定
// `slider1:…>dPreset` + `@init` 里 `dPreset = 18;`，由 liveprog_slider_realtime_sync_test
// 钉住），收紧改写范围属裁定。
import 'dart:io';
import 'dart:typed_data';

import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/defaults/defaults_layer.dart';
import 'package:auradsp_app/core/io/builtin_dirs.dart';
import 'package:auradsp_app/core/io/resource_gate.dart';
import 'package:auradsp_app/core/io/resource_locator.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:auradsp_app/engine/audio_out/pulse_context.dart';
import 'package:auradsp_app/engine/isolate/linux_probe_worker.dart';
import 'package:auradsp_app/engine/viz/viz_hub.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------- APP1-65 夹具

class _FakeCapture implements LinuxCaptureSource {
  _FakeCapture(this.device);

  @override
  String device;

  @override
  bool failed = false;

  @override
  void dispose() {}

  @override
  void fill(Float32List out, int frames, int deviceRate) {}
}

class _FakeProbeWorker extends LinuxProbeWorker {
  @override
  Future<Map<String, dynamic>> probe() async => {
        'ok': true,
        'snapshot': {
          'sinks': <String>[],
          'sources': <String>[],
          'driverLoaded': false,
        },
      };

  @override
  Future<void> close() async {}
}

class _QuietPulseService extends PulseContextService {}

bool _isAbsolute(String p) {
  if (Platform.isWindows) {
    return RegExp(r'^[A-Za-z]:[\\/]').hasMatch(p) ||
        p.startsWith(r'\\') ||
        p.startsWith('/');
  }
  return p.startsWith('/');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ---------------------------------------------------------- APP1-120
  group('APP1-120 资源定位器的 subFolder 与开发候选', () {
    test('只接受单段目录名；不合法时拿不到任何候选', () {
      for (final ok in ['convolver', 'ddc', 'liveprog', 'plugins', 'milkdrop']) {
        expect(ResourceLocator.isValidSubFolder(ok), isTrue, reason: ok);
        expect(ResourceLocator.candidateDirs(ok), isNotEmpty, reason: ok);
      }
      const bad = <String>[
        '', ' convolver', 'convolver ', '.', '..', '../x', 'a/b',
        r'a\b', 'C:x', 'a\u0000b', 'a\nb',
      ];
      for (final s in bad) {
        expect(ResourceLocator.isValidSubFolder(s), isFalse, reason: '[$s]');
        expect(ResourceLocator.candidateDirs(s), isEmpty, reason: '[$s]');
      }
    });

    test('开发候选关闭时不再追加 CWD 相对 assets，候选全是绝对路径', () {
      final sep = Platform.pathSeparator;
      final off = ResourceLocator.candidateDirs(
        'convolver',
        includeDevCandidates: false,
      );
      expect(off, isNotEmpty);
      expect(off.any((c) => c == 'assets${sep}convolver'), isFalse,
          reason: '正式包里 CWD 可被任意启动器指定，伪造的 assets/ 不能进候选');
      expect(off.any((c) => c.contains('..')), isFalse);
      expect(off.every(_isAbsolute), isTrue,
          reason: '非绝对候选：${off.where((c) => !_isAbsolute(c)).toList()}');

      final on = ResourceLocator.candidateDirs(
        'convolver',
        includeDevCandidates: true,
      );
      expect(on, contains('assets${sep}convolver'));
      expect(on, contains(['..', '..', 'assets', 'convolver'].join(sep)));
      expect(
        ResourceLocator.candidateDirs('convolver').length,
        on.length,
        reason: '留空取平台开关；flutter test 下开发候选恒开',
      );
    });
  });

  // ---------------------------------------------------------- APP1-136
  test('APP1-136 viz 帧的 backend 非字符串：不抛错，按没说处理回落 local', () {
    for (final bad in <Object>[7, true, 3.5, <String>['vaio'], <String, Object>{}]) {
      final f = VizWire.decode(<String, dynamic>{
        'spectrum': <num>[0.1],
        'l': -10.0,
        'r': -10.0,
        'backend': bad,
      });
      expect(f, isNotNull, reason: '$bad 不该让整帧解码抛错');
      expect(f!.backend, 'local');
    }
    expect(
      VizWire.decode(<String, dynamic>{
        'spectrum': <num>[0.1],
        'l': -10.0,
        'r': -10.0,
        'backend': 'vaio',
      })!.backend,
      'vaio',
    );
  });

  test('APP1-136 状态层：viz 帧 backend 非字符串不再被整帧丢弃，按 local 收', () {
    // 捕获链预期来源是 local，与平台无关（viz_source_governance_test 同款夹具）。
    final model = AppModel(testing: true);
    model.setAudioMode('vaio');
    model.setPipelineInput(AudioModes.inputWasapi);
    model.setPipelineOutput(AudioModes.outputWasapi);
    expect(model.expectedVizBackend, 'local');
    Map<String, dynamic> frame(Object? backend) => {
      'evt': 'viz',
      'backend': ?backend,
      'spectrum': List<double>.filled(32, 0.5),
      'eqIn': List<double>.filled(32, 0.5),
      'l': -6.0,
      'r': -6.0,
      'chCount': 2,
      'chLevels': List<double>.filled(2, -6.0),
      'stageCh': List<double>.filled(21 * 2, -6.0),
    };
    model.handleMessageForTesting(frame(7));
    expect(
      model.spectrum.value.any((e) => e != 0.0),
      isTrue,
      reason: '此前 `as String?` 抛 TypeError，分发器兜底把整帧丢弃——'
          '一个字段类型不对，这一拍的频谱/电平全没了',
    );
    expect(model.vizSource, 'local');
  });

  // ---------------------------------------------------------- APP1-111
  group('APP1-111 默认层与登记文件经 ResourceGate 读', () {
    late Directory root;
    late Directory data;
    late Directory install;
    String? prevBase;
    String? prevData;

    setUp(() {
      root = Directory.systemTemp.createTempSync('auradsp_b5_defaults_');
      data = Directory('${root.path}${Platform.pathSeparator}data')
        ..createSync(recursive: true);
      install = Directory('${root.path}${Platform.pathSeparator}install')
        ..createSync(recursive: true);
      prevBase = ConfigManager.baseDir;
      prevData = ConfigManager.dataDir;
      ConfigManager.baseDirOverride = data.path;
      ConfigManager.dataDirOverride = data.path;
      PlatformProfile.configureStorageDirs(builtinResourcesDir: install.path);
      BuiltinDirs.resetCacheForTesting();
    });

    tearDown(() {
      ConfigManager.baseDirOverride = prevBase;
      ConfigManager.dataDirOverride = prevData;
      PlatformProfile.configureStorageDirs();
      DefaultsLayer.resetForTesting();
      BuiltinDirs.resetCacheForTesting();
      root.deleteSync(recursive: true);
    });

    // 超过 JSON 上限、但远小于任何会撑爆内存的尺寸：抓的是「有没有上限」。
    String oversize(String json) =>
        json + ' ' * (ResourceGate.maxJsonBytes + 16);

    test('config.default.json 超限 → 整层作废', () {
      final d = Directory('${install.path}${Platform.pathSeparator}defaults')
        ..createSync(recursive: true);
      Directory('${d.path}${Platform.pathSeparator}presets')
          .createSync(recursive: true);
      File('${d.path}${Platform.pathSeparator}config.default.json')
          .writeAsStringSync(oversize('{"gate":{"threshold":0.2}}'));
      File('${d.path}${Platform.pathSeparator}presets${Platform.pathSeparator}'
              'a.json')
          .writeAsStringSync(
              '{"schemaVersion":4,"name":"A","parameters":{"gate":{}}}');
      DefaultsLayer.resetForTesting();
      expect(DefaultsLayer.configDefaults(), isEmpty);
      expect(DefaultsLayer.presetFiles(), isEmpty);
    });

    test('单个预设文件超限 → 整层作废（口径同坏 JSON）', () {
      final d = Directory('${install.path}${Platform.pathSeparator}defaults')
        ..createSync(recursive: true);
      Directory('${d.path}${Platform.pathSeparator}presets')
          .createSync(recursive: true);
      File('${d.path}${Platform.pathSeparator}config.default.json')
          .writeAsStringSync('{"gate":{"threshold":0.2}}');
      File('${d.path}${Platform.pathSeparator}presets${Platform.pathSeparator}'
              'big.json')
          .writeAsStringSync(
              oversize('{"schemaVersion":4,"name":"Big","parameters":{}}'));
      DefaultsLayer.resetForTesting();
      expect(DefaultsLayer.configDefaults(), isEmpty,
          reason: '此前超限文件照常整读，层内混着一个几个 GB 的字符串');
      expect(DefaultsLayer.presetFiles(), isEmpty);
    });

    test('尺寸正常的文件照常进层（上限没有误伤）', () {
      final d = Directory('${install.path}${Platform.pathSeparator}defaults')
        ..createSync(recursive: true);
      Directory('${d.path}${Platform.pathSeparator}presets')
          .createSync(recursive: true);
      File('${d.path}${Platform.pathSeparator}config.default.json')
          .writeAsStringSync('{"gate":{"threshold":0.2}}');
      File('${d.path}${Platform.pathSeparator}presets${Platform.pathSeparator}'
              'a.json')
          .writeAsStringSync(
              '{"schemaVersion":4,"name":"A","parameters":{"gate":{}}}');
      DefaultsLayer.resetForTesting();
      expect(DefaultsLayer.configDefaults()['gate'], {
        'threshold': 0.2,
      });
      expect(DefaultsLayer.presetFiles().keys, ['a.json']);
    });

    test('builtin_dirs.json 超限 → 空登记', () {
      // 登记文件的读取根就是 builtinResourcesDir 本身（不是它下面的 resources/）。
      final f = File('${install.path}${Platform.pathSeparator}builtin_dirs.json')
        ..writeAsStringSync(oversize(
            '{"version":1,"dirs":[{"kind":"convolver","rel":"resources/convolver"}]}'));
      expect(BuiltinDirs.load().byKind, isEmpty);

      // 对照：同一份内容不超限时必须读得出来，否则上面的「空」只是没读到文件。
      f.writeAsStringSync(
          '{"version":1,"dirs":[{"kind":"convolver","rel":"resources/convolver"}]}');
      BuiltinDirs.resetCacheForTesting();
      expect(BuiltinDirs.load()['convolver'], isNotNull);
    });
  });

  // ---------------------------------------------------------- APP1-37
  test('APP1-37 隔离名单读入即规范化：trim／小写／去空／去重，非字符串丢弃', () async {
    final sep = Platform.pathSeparator;
    final dataDir = Directory(ConfigManager.dataPath('plugin_data'));
    if (dataDir.existsSync()) dataDir.deleteSync(recursive: true);
    dataDir.createSync(recursive: true);
    final m = PluginManager();
    try {
      File(ConfigManager.dataPath(
        'plugin_data${sep}editor_quarantine.json',
      )).writeAsStringSync(
        '{"close":[" ZEBRA2 ", "", "zebra2", 42],'
        '"open":[" FabFilter "],"load":[]}',
      );
      await m.loadPluginTables();
      expect(m.closeQuarantine, ['zebra2'], reason: '空串在引擎侧匹配一切，大写永不命中');
      expect(m.openQuarantine, ['fabfilter']);
    } finally {
      m.dispose();
      if (dataDir.existsSync()) dataDir.deleteSync(recursive: true);
    }
  });

  // ---------------------------------------------------------- APP1-45
  group('APP1-45 预设导入闸', () {
    late Directory tmp;

    setUpAll(() async {
      await PresetLibrary.preloadFactoryAssets();
    });

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('auradsp_b5_import_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    Iterable<AuraPreset> userPresets() =>
        PresetLibrary.listAll().where((e) => !e.isFactory);

    test('无名预设（含只有空白名的）导入返回 null：列表不认的形态不落盘', () {
      final noName = File('${tmp.path}${Platform.pathSeparator}no_name.json')
        ..writeAsStringSync('{"schemaVersion":4}');
      final blank = File('${tmp.path}${Platform.pathSeparator}blank.json')
        ..writeAsStringSync('{"schemaVersion":4,"name":"   ","parameters":{}}');
      expect(PresetLibrary.importFromFile(noName.path), isNull);
      expect(PresetLibrary.importFromFile(blank.path), isNull,
          reason: '保存侧拒收空名时导入必须如实返回 null，不报成功');
      expect(
        userPresets().any((e) => e.name.trim().isEmpty),
        isFalse,
        reason: '此前会落成看得见文件、看不见条目的幽灵',
      );
    });

    test('具名的空 params 预设是合法形态（应用 = 恢复默认），照常导入', () {
      final reset = File('${tmp.path}${Platform.pathSeparator}reset.json')
        ..writeAsStringSync(
            '{"schemaVersion":4,"name":"B5 Reset Everything","parameters":{}}');
      final imported = PresetLibrary.importFromFile(reset.path);
      expect(imported, isNotNull);
      expect(imported!.params, isEmpty);
      expect(userPresets().any((e) => e.name == imported.name), isTrue);
      // 清掉本用例落盘的预设，不留给同进程的其它用例。
      expect(PresetLibrary.deletePreset(imported), isTrue);
      expect(userPresets().any((e) => e.name == imported.name), isFalse);
    });
  });

  // ---------------------------------------------------------- APP1-65
  test('APP1-65 采集失效后 reportStatus 不再报 active；换上健康源后恢复', () async {
    final events = <Map<String, dynamic>>[];
    final controller = LinuxModeController(
      getSource: () => null,
      setSource: (_) {},
      send: events.add,
      deviceRate: () => 48000,
      engineChannels: () => 2,
      probeWorkerFactory: _FakeProbeWorker.new,
      service: _QuietPulseService(),
    );
    final cap = _FakeCapture('alsa_input.test');
    controller.debugAttachCaptureForTesting(cap);
    await controller.reportStatusAsync();
    expect(events.last['active'], isTrue);
    expect(events.last['captureSource'], 'alsa_input.test');

    // 采集源先置失效标志、再回调 onFailed（两种真实采集源都是这个顺序）。
    cap.failed = true;
    await controller.reportStatusAsync();
    expect(
      events.last['active'],
      isFalse,
      reason: '采集对象还在但已失效：此前设置页一开又显示「已建立」，却恒静音',
    );

    controller.debugAttachCaptureForTesting(_FakeCapture('alsa_input.other'));
    await controller.reportStatusAsync();
    expect(events.last['active'], isTrue);
    await controller.dispose();
  });
}
