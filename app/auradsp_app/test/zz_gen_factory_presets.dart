// 一次性出厂预设生成器（zz_ 前缀，非门禁）
// 用法：flutter test test/zz_gen_factory_presets.dart
// 产物：
//   assets/presets/defaults.json        —— 全新 AppModel 的全量基线
//   assets/presets/factory/<name>.json   —— 基线深合并各出厂预设原文（preset 键优先）
// 生成后本文件即完成使命（保留作溯源证据，不进 *_test.dart 门禁）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/state.dart';

Map<String, dynamic> _deepMerge(
  Map<dynamic, dynamic> base,
  Map<dynamic, dynamic> over,
) {
  final out = Map<String, dynamic>.from(base);
  over.forEach((k, v) {
    if (v is Map && out[k] is Map) {
      out[k] = _deepMerge(out[k] as Map<dynamic, dynamic>, v);
    } else {
      out[k] = v;
    }
  });
  return out;
}

/// SES-10（2026-11-30 增量审查）：合并后按基线键集剪枝。
/// 此前 existing-first 深合并会把已从注册表删除的旧键从旧文件
/// 里「复活」进新产物（契约测试只能在事后抓到）。基线快照是
/// 键集的单一真相：existing 只许覆盖共有键的值，不许带入基线
/// 没有的键。返回被剪掉的键路径供生成日志明示，不静默丢弃。
List<String> _pruneToBaseline(
  Map<String, dynamic> merged,
  Map<String, dynamic> base, [
  String prefix = '',
]) {
  final pruned = <String>[];
  for (final key in merged.keys.toList()) {
    final path = prefix.isEmpty ? key : '$prefix.$key';
    if (!base.containsKey(key)) {
      merged.remove(key);
      pruned.add(path);
    } else if (merged[key] is Map<String, dynamic> &&
        base[key] is Map<String, dynamic>) {
      pruned.addAll(_pruneToBaseline(
        merged[key] as Map<String, dynamic>,
        base[key] as Map<String, dynamic>,
        path,
      ));
    }
  }
  return pruned;
}

Map<String, dynamic> _compOverride({
  required double threshold,
  required double ratio,
  required double timeconstant,
  required int granularity,
  required int tfresolution,
  required List<double> gains,
}) {
  assert(gains.length == 7);
  return <String, dynamic>{
    'threshold': threshold,
    'ratio': ratio,
    'timeconstant': timeconstant,
    'granularity': granularity,
    'tfresolution': tfresolution,
    'autoGain': false,
    'outputGain': 0.0,
    'mode': 0,
    'enable': false,
    'channels': 255,
    'freq1': 95.0,
    'freq2': 200.0,
    'freq3': 400.0,
    'freq4': 800.0,
    'freq5': 1600.0,
    'freq6': 3400.0,
    'freq7': 7500.0,
    'gain1': gains[0],
    'gain2': gains[1],
    'gain3': gains[2],
    'gain4': gains[3],
    'gain5': gains[4],
    'gain6': gains[5],
    'gain7': gains[6],
  };
}

class _FactoryPreset {
  final String name;
  final String? category;
  final String? description;
  final Map<String, dynamic> comp;

  /// R-G04-4：非 comp 段的显式覆盖（深合并，comp 替换之后应用，
  /// 故也可改 comp 段的个别键）。既有 8 份为空，保持原行为。
  final Map<String, dynamic> extra;

  const _FactoryPreset({
    required this.name,
    required this.comp,
    this.category,
    this.description,
    this.extra = const {},
  });
}

final List<_FactoryPreset> _factories = [
  _FactoryPreset(
    name: 'Pop Vocal Clarity',
    comp: _compOverride(
      threshold: -20.0,
      ratio: 3.0,
      timeconstant: 0.12,
      granularity: 2,
      tfresolution: 1,
      gains: const [-0.20, -0.30, -0.40, -0.35, -0.25, -0.15, -0.10],
    ),
  ),
  _FactoryPreset(
    name: 'Rock Bass Impact',
    comp: _compOverride(
      threshold: -16.0,
      ratio: 4.0,
      timeconstant: 0.22,
      granularity: 1,
      tfresolution: 1,
      gains: const [-0.15, -0.25, -0.35, -0.30, -0.20, -0.10, -0.05],
    ),
  ),
  _FactoryPreset(
    name: 'Symphonic Concert Hall',
    comp: _compOverride(
      threshold: -22.0,
      ratio: 2.5,
      timeconstant: 0.30,
      granularity: 2,
      tfresolution: 2,
      gains: const [-0.15, -0.20, -0.25, -0.25, -0.20, -0.15, -0.10],
    ),
  ),
  _FactoryPreset(
    name: 'Vintage Vinyl Tube',
    comp: _compOverride(
      threshold: -24.0,
      ratio: 2.0,
      timeconstant: 0.18,
      granularity: 2,
      tfresolution: 0,
      gains: const [-0.20, -0.25, -0.30, -0.25, -0.20, -0.15, -0.10],
    ),
  ),
  _FactoryPreset(
    name: 'V-Shape Smile Hi-Fi',
    comp: _compOverride(
      threshold: -18.0,
      ratio: 3.5,
      timeconstant: 0.16,
      granularity: 3,
      tfresolution: 3,
      gains: const [-0.30, -0.25, -0.15, -0.10, -0.15, -0.25, -0.30],
    ),
  ),
  _FactoryPreset(
    name: 'Studio Flat Monitor',
    comp: _compOverride(
      threshold: -30.0,
      ratio: 1.5,
      timeconstant: 0.20,
      granularity: 1,
      tfresolution: 1,
      gains: const [-0.05, -0.05, -0.05, -0.05, -0.05, -0.05, -0.05],
    ),
  ),
  _FactoryPreset(
    name: 'Vocal Glue',
    category: '动态压限器',
    description: '保守人声胶合起点：真实阈值/比例与七段独立增益，听感待试听确认',
    comp: _compOverride(
      threshold: -18.0,
      ratio: 3.0,
      timeconstant: 0.18,
      granularity: 2,
      tfresolution: 1,
      gains: const [-0.25, -0.35, -0.45, -0.40, -0.30, -0.20, -0.15],
    ),
  ),
  _FactoryPreset(
    name: 'Master Bus Control',
    category: '动态压限器',
    description: '保守母线控制起点：真实阈值/比例与七段独立增益，听感待试听确认',
    comp: _compOverride(
      threshold: -12.0,
      ratio: 6.0,
      timeconstant: 0.25,
      granularity: 1,
      tfresolution: 1,
      gains: const [-0.20, -0.25, -0.30, -0.35, -0.30, -0.25, -0.20],
    ),
  ),
  // —— R-G04-4（2026-12-01）：四份创意预设，各只展示一个高级模块。
  // comp 段对非压缩预设取中性值（与 Studio Flat Monitor 同），且
  // 按既有契约 enable=false；展示段经 extra 显式启用。
  _FactoryPreset(
    name: 'Dynamic Tone Control',
    category: '动态均衡',
    description: '动态均衡起点：低/中/高三段按电平自动伸缩，听感待试听确认',
    comp: _compOverride(
      threshold: -30.0,
      ratio: 1.5,
      timeconstant: 0.20,
      granularity: 1,
      tfresolution: 1,
      gains: const [-0.05, -0.05, -0.05, -0.05, -0.05, -0.05, -0.05],
    ),
    extra: const {
      'dyneq': {
        'enable': true,
        'low': {
          'enable': true, 'freq': 120.0, 'q': 0.707, 'gain': 3.0,
          'range': 6.0, 'threshold': -30.0, 'attack': 20.0, 'release': 120.0,
        },
        'mid': {
          'enable': true, 'freq': 1000.0, 'q': 1.0, 'gain': -2.0,
          'range': 5.0, 'threshold': -28.0, 'attack': 10.0, 'release': 100.0,
        },
        'high': {
          'enable': true, 'freq': 6000.0, 'q': 0.707, 'gain': 2.5,
          'range': 5.0, 'threshold': -30.0, 'attack': 2.0, 'release': 120.0,
        },
      },
    },
  ),
  _FactoryPreset(
    name: 'Immersive Acoustic Stage',
    category: '空间混响',
    description: '空间与混响协同的沉浸声场起点（非双耳），听感待试听确认',
    comp: _compOverride(
      threshold: -30.0,
      ratio: 1.5,
      timeconstant: 0.20,
      granularity: 1,
      tfresolution: 1,
      gains: const [-0.05, -0.05, -0.05, -0.05, -0.05, -0.05, -0.05],
    ),
    extra: const {
      'spatial': {
        'enable': true, 'style': 0, 'room': 0.8, 'width': 1.3,
        'center': 0.8, 'mix': 0.8, 'elevation': 0.1, 'binaural': false,
      },
      'reverb': {
        'enable': true, 'preset': -2, 'decay': 0.65, 'damp': 0.45,
        'wet': 0.35, 'dry': 1.0, 'roomSize': 1.6, 'stereoWidth': 1.2,
        'predelay': 20.0,
      },
    },
  ),
  _FactoryPreset(
    name: 'Bus Compressor Glue',
    category: '动态压限器',
    description: '保守母线胶合起点：低比率慢时间常数；按出厂惯例压缩段默认关闭，加载后手动开启，听感待试听确认',
    comp: _compOverride(
      threshold: -20.0,
      ratio: 2.5,
      timeconstant: 0.25,
      granularity: 2,
      tfresolution: 1,
      gains: const [-0.15, -0.20, -0.25, -0.25, -0.20, -0.15, -0.10],
    ),
  ),
  _FactoryPreset(
    name: 'Bass Mono Focus',
    category: '低音管理',
    description: '低频单声道聚焦起点：120Hz 以下仅 FL/FR 配对合并，听感待试听确认',
    comp: _compOverride(
      threshold: -30.0,
      ratio: 1.5,
      timeconstant: 0.20,
      granularity: 1,
      tfresolution: 1,
      gains: const [-0.05, -0.05, -0.05, -0.05, -0.05, -0.05, -0.05],
    ),
    extra: const {
      'bassmono': {'enable': true, 'freq': 120.0, 'pairs': 1, 'merge': 0},
    },
  ),
];

Map<String, dynamic> _readExistingParams(String name) {
  final file = File('assets/presets/factory/$name.json');
  if (!file.existsSync()) return <String, dynamic>{};
  final obj = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final raw = obj['params'] ?? obj['parameters'];
  if (raw is! Map) return <String, dynamic>{};
  final params = Map<String, dynamic>.from(raw);
  // 旧 comp 段可能含宏派生值；生成只保留其他效果参数，comp 始终由上面的
  // 完整显式 override 替换，绝不读取旧 comp 值覆盖新基线。
  params.remove('comp');
  return params;
}

Map<String, dynamic>? _readExistingMetadata(String name) {
  final file = File('assets/presets/factory/$name.json');
  if (!file.existsSync()) return null;
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('生成 defaults.json 与 12 个出厂预设 JSON', () {
    expect(_factories.length, 12);
    expect(
      _factories.map((factory) => '${factory.name}.json').toSet(),
      PresetLibrary.factoryAssetFiles.toSet(),
    );

    // 1. 基线：全新 model 快照
    final fresh = AppModel(testing: true);
    final baseSnap = PresetLibrary.snapshot(fresh, name: '__defaults__');
    expect(baseSnap.schemaVersion, PresetLibrary.schemaVersionCurrent);
    final base = baseSnap.params;

    // 2. 出厂预设：保留六个既有预设的非 comp 参数；两个新预设从当前基线起步。
    const outDir = 'assets/presets';
    Directory('$outDir/factory').createSync(recursive: true);

    final enc = JsonEncoder.withIndent('  ');
    File('$outDir/defaults.json').writeAsStringSync(
      enc.convert({
        '_comment':
            'AuraDSP 出厂默认基线（ParamDefaults 的全量展开）。'
            '由 test/zz_gen_factory_presets.dart 生成，勿手改。',
        'schemaVersion': PresetLibrary.schemaVersionCurrent,
        'params': base,
      }),
    );

    for (final factory in _factories) {
      final existing = _readExistingMetadata(factory.name);
      final merged = _deepMerge(base, _readExistingParams(factory.name));
      final pruned = _pruneToBaseline(merged, base);
      if (pruned.isNotEmpty) {
        debugPrintS('gen ${factory.name}: pruned orphan keys $pruned');
      }
      merged['comp'] = factory.comp;
      if (factory.extra.isNotEmpty) {
        final withExtra = _deepMerge(merged, factory.extra);
        merged
          ..clear()
          ..addAll(withExtra);
      }
      File('$outDir/factory/${factory.name}.json').writeAsStringSync(
        enc.convert({
          'name': factory.name,
          'schemaVersion': PresetLibrary.schemaVersionCurrent,
          'isFactory': true,
          'category': factory.category ?? existing?['category'] ?? 'General',
          'description': factory.description ?? existing?['description'] ?? '',
          'params': merged,
        }),
      );
      debugPrintS(
        'gen ${factory.name}: sections=${merged.length} '
        'leaves=${_countLeaves(merged)}',
      );
    }

    final generated = Directory('$outDir/factory')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.json'))
        .map((f) => f.path.split(RegExp(r'[\\/]')).last)
        .toSet();
    expect(
      generated,
      _factories.map((factory) => '${factory.name}.json').toSet(),
    );
    debugPrintS('DONE');
  }, timeout: const Timeout(Duration(minutes: 2)));
}

int _countLeaves(dynamic n) {
  if (n is Map) return n.values.fold(0, (a, v) => a + _countLeaves(v));
  if (n is List) return n.fold(0, (a, v) => a + _countLeaves(v));
  return 1;
}

// 一次性生成工具，允许直接 print 输出进度。
// ignore: avoid_print
void debugPrintS(String s) => print(s);
