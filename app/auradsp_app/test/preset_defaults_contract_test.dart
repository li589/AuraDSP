// 预设系统契约门禁（2026-10-28）
//
// 钉住三条最容易静默腐化的约定：
//   1. assets/presets/defaults.json 必须与 ParamRegistry 的当前全量快照逐键逐值
//      一致 —— 它缺席的键在 fullRewrite 下不会被复位，「全部复写」会静默失效
//      （2026-10-28 实测漏 4 键：bassmono.pairs / bassmono.merge / comp.mode /
//      post.channelTrims）。
//   2. 每个出厂预设的键集必须与 defaults 完全一致 —— 多出的是孤儿旧键
//      （曾是 tube.oversampling，现行 spec 键为 tube.oversample），少了的键
//      载入后取不到基线值。
//   3. routing（全部 spec 带 sessionOnly）不得出现在预设/快照/指纹里 ——
//      它只随 SessionMemory 走，否则载入预设会清空用户的输出设备与 ASIO 配置
//      并即时落盘。
//
// 另：出厂资产清单（代码侧常量）与资产目录必须双向一致 —— pubspec 按目录打包，
// 只放文件不登记 = 编译通过但永不落盘。
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

const String _defaultsPath = 'assets/presets/defaults.json';
const String _factoryDir = 'assets/presets/factory';

const List<double> _defaultCompFrequencies = [
  95.0,
  200.0,
  400.0,
  800.0,
  1600.0,
  3400.0,
  7500.0,
];

const Map<String, Map<String, dynamic>> _factoryCompContracts = {
  'Pop Vocal Clarity.json': {
    'threshold': -20.0,
    'ratio': 3.0,
    'timeconstant': 0.12,
    'granularity': 2,
    'tfresolution': 1,
    'gains': [-0.20, -0.30, -0.40, -0.35, -0.25, -0.15, -0.10],
  },
  'Rock Bass Impact.json': {
    'threshold': -16.0,
    'ratio': 4.0,
    'timeconstant': 0.22,
    'granularity': 1,
    'tfresolution': 1,
    'gains': [-0.15, -0.25, -0.35, -0.30, -0.20, -0.10, -0.05],
  },
  'Symphonic Concert Hall.json': {
    'threshold': -22.0,
    'ratio': 2.5,
    'timeconstant': 0.30,
    'granularity': 2,
    'tfresolution': 2,
    'gains': [-0.15, -0.20, -0.25, -0.25, -0.20, -0.15, -0.10],
  },
  'Vintage Vinyl Tube.json': {
    'threshold': -24.0,
    'ratio': 2.0,
    'timeconstant': 0.18,
    'granularity': 2,
    'tfresolution': 0,
    'gains': [-0.20, -0.25, -0.30, -0.25, -0.20, -0.15, -0.10],
  },
  'V-Shape Smile Hi-Fi.json': {
    'threshold': -18.0,
    'ratio': 3.5,
    'timeconstant': 0.16,
    'granularity': 3,
    'tfresolution': 3,
    'gains': [-0.30, -0.25, -0.15, -0.10, -0.15, -0.25, -0.30],
  },
  'Studio Flat Monitor.json': {
    'threshold': -30.0,
    'ratio': 1.5,
    'timeconstant': 0.20,
    'granularity': 1,
    'tfresolution': 1,
    'gains': [-0.05, -0.05, -0.05, -0.05, -0.05, -0.05, -0.05],
  },
  'Vocal Glue.json': {
    'threshold': -18.0,
    'ratio': 3.0,
    'timeconstant': 0.18,
    'granularity': 2,
    'tfresolution': 1,
    'gains': [-0.25, -0.35, -0.45, -0.40, -0.30, -0.20, -0.15],
  },
  'Master Bus Control.json': {
    'threshold': -12.0,
    'ratio': 6.0,
    'timeconstant': 0.25,
    'granularity': 1,
    'tfresolution': 1,
    'gains': [-0.20, -0.25, -0.30, -0.35, -0.30, -0.25, -0.20],
  },
  // R-G04-4：四份创意预设的 comp 段（非压缩预设取中性值）。
  'Dynamic Tone Control.json': {
    'threshold': -30.0,
    'ratio': 1.5,
    'timeconstant': 0.20,
    'granularity': 1,
    'tfresolution': 1,
    'gains': [-0.05, -0.05, -0.05, -0.05, -0.05, -0.05, -0.05],
  },
  'Immersive Acoustic Stage.json': {
    'threshold': -30.0,
    'ratio': 1.5,
    'timeconstant': 0.20,
    'granularity': 1,
    'tfresolution': 1,
    'gains': [-0.05, -0.05, -0.05, -0.05, -0.05, -0.05, -0.05],
  },
  'Bus Compressor Glue.json': {
    'threshold': -20.0,
    'ratio': 2.5,
    'timeconstant': 0.25,
    'granularity': 2,
    'tfresolution': 1,
    'gains': [-0.15, -0.20, -0.25, -0.25, -0.20, -0.15, -0.10],
  },
  'Bass Mono Focus.json': {
    'threshold': -30.0,
    'ratio': 1.5,
    'timeconstant': 0.20,
    'granularity': 1,
    'tfresolution': 1,
    'gains': [-0.05, -0.05, -0.05, -0.05, -0.05, -0.05, -0.05],
  },
  // 全局归零：comp 取完全中性（比例 1.0 = 不压缩，七段增益 0）。
  'All Effects Off.json': {
    'threshold': -30.0,
    'ratio': 1.0,
    'timeconstant': 0.20,
    'granularity': 1,
    'tfresolution': 1,
    'gains': [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
  },
};

Map<String, dynamic> _readDefaultsParams() {
  final json =
      jsonDecode(File(_defaultsPath).readAsStringSync()) as Map<String, dynamic>;
  return (json['params'] as Map).cast<String, dynamic>();
}

/// 展平成 `节.子节.键 -> 值`，用于双向比对键集。
Map<String, dynamic> _flatten(Map<String, dynamic> m, [String prefix = '']) {
  final out = <String, dynamic>{};
  m.forEach((k, v) {
    if (v is Map) {
      out.addAll(_flatten(Map<String, dynamic>.from(v), '$prefix$k.'));
    } else {
      out['$prefix$k'] = v;
    }
  });
  return out;
}

String _describe(dynamic v) {
  if (v is List) return '[${v.length}]';
  return '$v';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await PresetLibrary.preloadFactoryAssets();
  });

  group('预设基线契约：defaults.json ↔ ParamRegistry', () {
    test('defaults asset is schema v4 with real compressor parameters', () {
      final json = jsonDecode(
        File(_defaultsPath).readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(json['schemaVersion'], 4);
      final comp = ((json['params'] as Map)['comp'] as Map);
      expect(comp['threshold'], isA<num>());
      expect(comp['ratio'], isA<num>());
      expect(comp.containsKey('algorithm'), isFalse);
      for (var i = 1; i <= 7; i++) {
        expect(comp['freq$i'], isA<num>());
        expect(comp['gain$i'], isA<num>());
      }
    });

    test(
      'thirteen factory assets are schema v4 with exact compressor contracts',
      () {
        final files = Directory(_factoryDir)
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.json'))
            .toList();
        expect(files.length, 13);
        expect(
          files.map((f) => f.path.split(RegExp(r'[\\/]')).last).toSet(),
          _factoryCompContracts.keys.toSet(),
        );
        expect(
          PresetLibrary.factoryAssetFiles.toSet(),
          _factoryCompContracts.keys.toSet(),
        );

        final encoder = JsonEncoder.withIndent('  ');
        for (final f in files) {
          final name = f.path.split(RegExp(r'[\\/]')).last;
          // 换行是 checkout 产物不是文件内容：.gitattributes 为
          // text=auto，Windows 默认 autocrlf 的检出是 CRLF，而
          // 「稳定格式」断言的对象是 JSON 排版本身——先归一化
          // 再比（2026-12-01 J6b 定罪：GH windows 机恒红、
          // 开发机因 core.eol=lf 无感）。
          final raw = f.readAsStringSync().replaceAll('\r\n', '\n');
          final obj = jsonDecode(raw) as Map<String, dynamic>;
          expect(raw, encoder.convert(obj), reason: '$name 必须保持稳定 JSON 格式');
          expect(obj['schemaVersion'], 4, reason: name);
          final comp = ((obj['params'] as Map)['comp'] as Map);
          final expected = _factoryCompContracts[name]!;
          expect(comp.containsKey('algorithm'), isFalse, reason: name);
          expect(comp['threshold'], expected['threshold'], reason: name);
          expect(comp['ratio'], expected['ratio'], reason: name);
          expect(comp['timeconstant'], expected['timeconstant'], reason: name);
          expect(comp['granularity'], expected['granularity'], reason: name);
          expect(comp['tfresolution'], expected['tfresolution'], reason: name);
          expect(comp['enable'], isFalse, reason: name);
          expect(comp['autoGain'], isFalse, reason: name);
          expect(comp['mode'], 0, reason: name);
          expect(comp['channels'], 255, reason: name);
          expect(comp['outputGain'], 0.0, reason: name);
          expect(
            [for (var i = 1; i <= 7; i++) comp['freq$i']],
            _defaultCompFrequencies,
            reason: name,
          );
          expect(
            [for (var i = 1; i <= 7; i++) comp['gain$i']],
            expected['gains'],
            reason: name,
          );
        }
      },
    );

    test('键集双向一致（无缺键、无孤儿键），且值等于全新模型的默认值', () {
      final fresh = PresetLibrary.snapshot(
        AppModel(testing: true),
        name: '__contract__',
      ).params;
      final live = _flatten(fresh);
      final disk = _flatten(_readDefaultsParams());

      final missing = live.keys.where((k) => !disk.containsKey(k)).toList()
        ..sort();
      final extra = disk.keys.where((k) => !live.containsKey(k)).toList()
        ..sort();
      expect(missing, isEmpty,
          reason: 'defaults.json 缺这些键 → fullRewrite 下它们不会被复位。'
              '请跑 `flutter test test/zz_gen_factory_presets.dart` 重生成');
      expect(extra, isEmpty,
          reason: 'defaults.json 多出这些键 → 注册表已删除/改名，属基线腐化。'
              '请跑 `flutter test test/zz_gen_factory_presets.dart` 重生成');

      final valueDiff = <String>[];
      live.forEach((k, v) {
        final d = disk[k];
        if (v is num && d is num) {
          if ((v.toDouble() - d.toDouble()).abs() > 1e-9) {
            valueDiff.add('$k: live=$v disk=$d');
          }
        } else if (v is List && d is List) {
          if (v.length != d.length) {
            valueDiff.add('$k: len ${v.length} != ${d.length}');
          } else {
            for (var i = 0; i < v.length; i++) {
              final a = v[i], b = d[i];
              if (a is num && b is num) {
                if ((a.toDouble() - b.toDouble()).abs() > 1e-9) {
                  valueDiff.add('$k[$i]: live=$a disk=$b');
                  break;
                }
              } else if (a != b) {
                valueDiff.add('$k[$i]: live=$a disk=$b');
                break;
              }
            }
          }
        } else if (_describe(v) != _describe(d)) {
          valueDiff.add('$k: live=${_describe(v)} disk=${_describe(d)}');
        }
      });
      expect(valueDiff, isEmpty,
          reason: '基线值漂移 → 载入全局预设会把参数复位成旧默认值');
    });

    test('每个出厂预设的键集与 defaults 完全一致', () {
      final base = _flatten(_readDefaultsParams()).keys.toSet();
      final files = Directory(_factoryDir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.json'))
          .toList();
      expect(files, isNotEmpty);

      for (final f in files) {
        final obj =
            jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        final presetParams =
            ((obj['params'] ?? obj['parameters']) as Map?)?.cast<String, dynamic>();
        expect(presetParams, isNotNull, reason: '${f.path} 缺 params 节');
        final keys = _flatten(presetParams!).keys.toSet();
        final extra = (keys.difference(base).toList()..sort());
        final missing = (base.difference(keys).toList()..sort());
        expect(extra, isEmpty,
            reason: '${f.path} 含默认基线没有的孤儿键（spec 已改名/删除？）');
        expect(missing, isEmpty,
            reason: '${f.path} 缺默认基线有的键（载入后取不到基线值）');
      }
    });

    test('Symphonic Concert Hall 的展宽描述与实际开关一致', () {
      final file = File('$_factoryDir/Symphonic Concert Hall.json');
      final obj = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final params = (obj['params'] as Map).cast<String, dynamic>();
      final stereo = (params['stereo'] as Map).cast<String, dynamic>();
      expect(stereo['on'], isTrue);
      expect((stereo['mix'] as num).toDouble(), greaterThan(0.5));
      // ENG-3：分类「空间声学」、描述自称「3D 声学室模拟…声场展宽」，
      // spatial 段不得整体关闭（此前 enable=false 只消了一半矛盾：
      // stereo 展宽在、3D 空间段却是关的）。
      final spatial = (params['spatial'] as Map).cast<String, dynamic>();
      expect(spatial['enable'], isTrue,
          reason: 'Symphonic Concert Hall 描述为 3D 声学展宽，spatial 必须启用');
    });

    test('出厂预设已清理 IEEE 尾数且 Flat Monitor 恢复限幅', () {
      final names = [
        'Studio Flat Monitor.json',
        'Symphonic Concert Hall.json',
        'Vintage Vinyl Tube.json',
      ];
      for (final name in names) {
        final raw = File('$_factoryDir/$name').readAsStringSync();
        expect(raw, isNot(matches(RegExp(r'-?\d+\.\d{7,}'))),
            reason: '$name 仍残留未舍入浮点尾数');
      }
      final flat = jsonDecode(
        File('$_factoryDir/Studio Flat Monitor.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final flatPost =
          ((flat['params'] as Map)['post'] as Map).cast<String, dynamic>();
      expect((flatPost['gain'] as num).toDouble(), 0.01);
      expect(flatPost['limiterEnable'], isTrue);

      final vintage = jsonDecode(
        File('$_factoryDir/Vintage Vinyl Tube.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final vintagePost =
          ((vintage['params'] as Map)['post'] as Map).cast<String, dynamic>();
      expect((vintagePost['gain'] as num).toDouble(), -0.28);

      final symphonic = jsonDecode(
        File('$_factoryDir/Symphonic Concert Hall.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final eq = ((symphonic['params'] as Map)['eq'] as Map)
          .cast<String, dynamic>();
      expect(eq['gains'], [
        -1.0, 0.0, 0.0, 0.0, 0.626, -0.752, -1.638, -1.082,
        -0.578, -2.0, -2.0, -1.5, -1.336, -1.082, 1.315,
      ]);
    });

    test('出厂资产清单与资产目录双向一致', () {
      final registered = PresetLibrary.factoryAssetFiles.toSet();
      final onDisk = Directory(_factoryDir)
          .listSync()
          .whereType<File>()
          .map((f) => f.path.split(RegExp(r'[\\/]')).last)
          .where((n) => n.toLowerCase().endsWith('.json'))
          .toSet();

      expect(registered.difference(onDisk), isEmpty,
          reason: '清单登记了但资产目录没有该文件');
      expect(onDisk.difference(registered), isEmpty,
          reason: '资产目录有该文件但没登记进 _factoryAssetFiles → '
              'pubspec 会把整目录打包，但 ensureInitialized 不会落盘，'
              '表现为「新出厂预设编译通过却永远不出现」');
    });
  });

  group('会话级参数（sessionOnly）不得进入预设系统', () {
    test('snapshot 不采集 routing 节', () {
      final m = AppModel(testing: true)
        ..setPipelineInputDevice('Mic (USB Audio)')
        ..setPipelineOutputDevice('Speakers (Realtek)')
        ..setAsioBufSize(512);
      final snap = PresetLibrary.snapshot(m, name: '__contract_route__');
      expect(snap.params.containsKey('routing'), isFalse,
          reason: 'routing 全节 sessionOnly，只随 SessionMemory 持久化');
    });

    test('指纹不受音频模式切换影响（不误报「自定义（未保存）」）', () {
      final m = AppModel(testing: true);
      final preset = AuraPreset(
        name: '__contract_dirty__',
        createdAt: DateTime.now().toIso8601String(),
        params: {'gate': {'threshold': 0.2}},
      );
      PresetLibrary.apply(m, preset);
      expect(m.evaluatePresetDirty(), isFalse);
      m.setAudioMode('asio');
      expect(m.evaluatePresetDirty(), isFalse,
          reason: '音频模式是路由/会话级状态，不该把预设标脏');
    });

    test('apply 忽略预设里携带的 routing（旧版用户预设也不得改动设备）', () {
      final m = AppModel(testing: true)
        ..setPipelineInputDevice('Mic (USB Audio)')
        ..setPipelineOutputDevice('Speakers (Realtek)')
        ..setAsioBufSize(512)
        ..setAsioOutPair(3);

      final legacy = AuraPreset(
        name: '__contract_legacy_route__',
        createdAt: DateTime.now().toIso8601String(),
        params: {
          'gate': {'threshold': 0.5},
          // 2026-10-28 之前的 snapshot 会带上这一节
          'routing': {
            'pipelineInputDevice': '',
            'pipelineOutputDevice': '',
            'pipelineInputEnabled': false,
            'pipelineOutputEnabled': false,
            'asioBufSize': 0,
            'asioOutPair': 0,
            'vaioOutputEndpoint': '',
            'apoTargetEndpoint': '',
            'monitorMirroring': true,
          },
        },
      );
      PresetLibrary.apply(m, legacy);

      expect(m.pipelineInputDevice, 'Mic (USB Audio)');
      expect(m.pipelineOutputDevice, 'Speakers (Realtek)');
      expect(m.config.asioBufSize, 512);
      expect(m.config.asioOutPair, 3);
      expect(m.config.monitorMirroring, isTrue);
    });

    test('出厂预设载入后复位 DSP 参数、保留路由与设备', () {
      final m = AppModel(testing: true)
        ..setPipelineOutputDevice('Speakers (Realtek)')
        ..setAsioBufSize(512)
        ..setBassmonoPairs(0x0F)
        ..setBassmonoMerge(1)
        ..setCompMode(1);

      final pop = PresetLibrary.listAll()
          .firstWhere((p) => p.name == 'Pop Vocal Clarity');
      PresetLibrary.apply(m, pop);

      // 路由：原样保留
      expect(m.pipelineOutputDevice, 'Speakers (Realtek)');
      expect(m.config.asioBufSize, 512);
      // 曾经的复位盲区：现在必须回到基线
      final base = _flatten(_readDefaultsParams());
      expect(m.bassmonoPairs, base['bassmono.pairs']);
      expect(m.bassmonoMerge, base['bassmono.merge']);
      expect(m.compMode, base['comp.mode']);
      // 应用即归零
      expect(m.presetDirty, isFalse);
    });

    test('v8 及更早会话丢弃旧锚点，v9 起正常采纳', () {
      final m = AppModel(testing: true);
      SessionMemory.restoreMemoryImage(m, {
        'version': 6,
        'appliedPresetFingerprint': 'stale-anchor-from-v6',
        'presetDirty': true,
      });
      expect(
        m.appliedPresetFingerprint,
        PresetLibrary.fingerprintOf(m),
        reason: 'v6 旧锚点必须丢弃，并由恢复后的当前状态重新锚定',
      );
      expect(m.presetDirty, isFalse);

      final v8 = AppModel(testing: true);
      SessionMemory.restoreMemoryImage(v8, {
        'version': 8,
        'appliedPresetFingerprint': 'stale-anchor-from-v8',
        'presetDirty': true,
      });
      expect(
        v8.appliedPresetFingerprint,
        PresetLibrary.fingerprintOf(v8),
        reason: 'v8 comp 语义早于真实 threshold/ratio，旧锚点必须丢弃并重锚',
      );
      expect(v8.presetDirty, isFalse);

      // v9 起正常采纳
      final m2 = AppModel(testing: true);
      SessionMemory.restoreMemoryImage(m2, {
        'version': 9,
        'appliedPresetFingerprint': 'anchor-v9',
        'presetDirty': true,
      });
      expect(m2.appliedPresetFingerprint, 'anchor-v9');
      expect(m2.presetDirty, isTrue);
    });
  });

  group('全局归零出厂预设：All Effects Off', () {
    test('载入后一切效果关闭、参数归中性（含后级限幅）', () {
      // 先制造「多效果开启 + 参数偏置」的现场，证明该预设是真复写，
      // 而不是碰巧与全新模型默认值一致。
      final m = AppModel(testing: true)
        ..bassOn = true
        ..eqOn = true
        ..compOn = true
        ..stereoOn = true
        ..tubeOn = true
        ..xfeedOn = true
        ..gateOn = true
        ..limiterOn = true
        ..bassIntensity = 0.9
        ..tubeGain = 9.0
        ..stereoMix = 1.0
        ..postGain = 3.0;

      final preset = PresetLibrary.listAll()
          .firstWhere((p) => p.name == 'All Effects Off');
      expect(PresetLibrary.apply(m, preset), 0, reason: '不应有节被跳过');

      // 全部效果开关关闭。
      expect(m.bassOn, isFalse);
      expect(m.eqOn, isFalse);
      expect(m.compOn, isFalse);
      expect(m.stereoOn, isFalse);
      expect(m.stereoBandUsed, isFalse);
      expect(m.shelfOn, isFalse);
      expect(m.bassmonoOn, isFalse);
      expect(m.haasOn, isFalse);
      expect(m.spatialOn, isFalse);
      expect(m.exciterOn, isFalse);
      expect(m.gateOn, isFalse);
      expect(m.deesserOn, isFalse);
      expect(m.dyneqOn, isFalse);
      expect(m.loudnessOn, isFalse);
      expect(m.filterOn, isFalse);
      expect(m.tubeOn, isFalse);
      expect(m.xfeedOn, isFalse);
      expect(m.convEnabled, isFalse);
      expect(m.ddcOn, isFalse);
      expect(m.arbmagOn, isFalse);
      expect(m.lpEnabled, isFalse);
      expect(m.lpMcEnabled, isFalse);
      expect(m.fvOn, isFalse, reason: 'reverbPreset == -1');
      expect(m.limiterOn, isFalse, reason: '后级限幅同样归零关闭');

      // 关键参数归中性（0 增益 / 0 混合 / 不压缩）。
      expect(m.inputGain, 0.0);
      expect(m.bassIntensity, 0.0);
      expect(m.bassGain, 0.0);
      expect(m.tubeGain, 0.0);
      expect(m.stereoMix, 0.0);
      expect(m.haasMix, 0.0);
      expect(m.spatialMix, 0.0);
      expect(m.convMix, 0.0);
      expect(m.exciterAmount, 0.0);
      expect(m.deesserAmount, 0.0);
      expect(m.loudnessAmount, 0.0);
      expect(m.xfeedMode, 0, reason: '交叉馈送回到默认模式');
      expect(m.xfeedFeed, 4.5, reason: 'feed 下限 1.0 dB，mode 0 归一为 4.5');
      expect(m.postGain, 0.0);
      expect(m.fvWet, 0.0);
      expect(m.compRatio, 1.0, reason: '比例 1.0 = 不压缩');
      expect(m.compGains, everyElement(0.0));
    });
  });
}
