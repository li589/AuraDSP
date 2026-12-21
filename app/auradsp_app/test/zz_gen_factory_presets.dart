// 一次性出厂预设生成器（zz_ 前缀，非门禁）
// 用法：flutter test test/zz_gen_factory_presets.dart
// 产物：
//   assets/presets/defaults.json        —— 全新 AppModel 的全量基线
//   assets/presets/factory/<name>.json   —— 基线深合并各出厂预设的显式声明
// 生成后本文件即完成使命（保留作溯源证据，不进 *_test.dart 门禁）。
// 生成只读源码声明、不读已提交产物（APP-35，2026-12-20）：dry-run 门禁
// （factory_assets_repro_test.dart）据此逐字节比对。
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
      pruned.addAll(
        _pruneToBaseline(
          merged[key] as Map<String, dynamic>,
          base[key] as Map<String, dynamic>,
          path,
        ),
      );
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
    // P1c：旧 timeconstant 语义已拆为 attack/release；出厂预设必须同步，
    // 否则深合并基线会带入默认 0.14，覆盖掉各预设的 0.12/0.22/0.30 等。
    'attack': timeconstant,
    'release': timeconstant,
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
  final String category;
  final String description;
  final Map<String, dynamic> comp;

  /// APP-35（2026-12-20）：非 comp 段的既有参数覆盖（相对基线的差异；深合并
  /// 基线之后、comp 覆盖之前应用）。
  ///
  /// 此前「既有」六份预设的非 comp 参数与分类/描述不在本文件里，而是每次
  /// 从已提交的出厂预设 JSON **读回自己的产物**再合并——生成不是从源码可
  /// 复现的，factory_assets_repro_test 对这六份的非 comp 部分恒真（资产被
  /// 改坏也会被原样再生）。现在差异显式写在这里，生成全程不读产物。
  final Map<String, dynamic> params;

  /// R-G04-4：非 comp 段的显式覆盖（深合并，comp 替换之后应用，
  /// 故也可改 comp 段的个别键）。
  final Map<String, dynamic> extra;

  const _FactoryPreset({
    required this.name,
    required this.category,
    required this.description,
    required this.comp,
    this.params = const {},
    this.extra = const {},
  });
}

final List<_FactoryPreset> _factories = [
  _FactoryPreset(
    name: 'Pop Vocal Clarity',
    category: '流行人声',
    description: '突出人声泛音与透亮度，注入适度三极管暖声与精致短混响',
    params: const {
      'bass': {'intensity': 0.0, 'cutoff': 110.0, 'harmonics': 0.2, 'subFloor': 30.0},
      'reverb': {
        'preset': -2,
        'decay': 0.3,
        'wet': 0.07,
        'roomSize': 1.0,
        'predelay': 20.0,
        'enable': true,
      },
      'tube': {'gain': 2.0, 'enable': true},
      'eq': {
        'presetName': 'vocal',
        'enable': true,
        'gains': [
          -2.0, -1.0, -1.5, -2.5, -3.0, -4.2, -2.3, -1.8, -2.6, -3.0, -2.9,
          -3.1, -3.9, -3.0, -3.0,
        ],
      },
      'stereo': {'mix': 0.0},
    },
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
    category: '重低音',
    description: '心理声学谐波强化，低频下潜强劲下沉，配合现代五极管动态饱和',
    params: const {
      'bass': {
        'intensity': 0.46,
        'mode': 1,
        'cutoff': 140.0,
        'harmonics': 0.2,
        'subFloor': 20.0,
        'gain': 6.9,
        'enable': true,
      },
      'tube': {'gain': 3.5, 'style': 1, 'enable': true},
      'eq': {
        'presetName': 'rock',
        'enable': true,
        'gains': [
          -0.5, 1.0, 1.0, 0.0, -0.8, -0.9, 0.2, 0.6, 0.2, 0.7, 1.6, 2.1, 2.1,
          2.3, 3.2,
        ],
      },
      'stereo': {'mix': 0.0},
      'post': {'gain': -1.5},
    },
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
    category: '空间声学',
    description: '大动态 3D 声学室模拟，深度去相关声场展宽，带来身临其境的音乐厅听感',
    params: const {
      'bass': {'intensity': 0.0, 'cutoff': 100.0, 'harmonics': 0.1},
      'reverb': {
        'preset': -2,
        'damp': 0.45,
        'wet': 0.15,
        'dry': 0.9,
        'roomSize': 1.8,
        'stereoWidth': 1.6,
        'predelay': 25.0,
        'outputGain': -6.0,
        'enable': true,
      },
      'tube': {'gain': 0.0},
      'eq': {
        'presetName': 'classical',
        'enable': true,
        'gains': [
          -1.0, 0.0, 0.0, 0.0, 0.626, -0.752, -1.638, -1.082, -0.578, -2.0,
          -2.0, -1.5, -1.336, -1.082, 1.315,
        ],
      },
      'stereo': {'mix': 0.65, 'on': true},
      'spatial': {'enable': true},
      'post': {'gain': 5.0},
    },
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
    category: '模拟复古',
    description: '模拟磁带温润饱和与电子管轻微二阶谐波染色，抚平数码生硬感',
    params: const {
      'bass': {
        'intensity': 0.25,
        'harmonics': 0.3,
        'subFloor': 30.0,
        'gain': 3.75,
        'enable': true,
      },
      'tube': {'gain': 4.0, 'style': 2, 'compensation': 0.5, 'enable': true},
      'eq': {
        'presetName': 'warm',
        'enable': true,
        'gains': [
          -1.1, -0.7, -0.8, -1.0, -1.0, -0.6, 0.1, 0.2, -0.3, -0.3, -0.2,
          -0.1, 0.5, 1.8, 5.0,
        ],
      },
      'stereo': {'mix': 0.0},
      'post': {'gain': -0.28},
    },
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
    category: '流行',
    description: '两端提升中间平缓的经典 Smile 调音，能量充沛，明快抓耳',
    params: const {
      'bass': {
        'intensity': 0.35,
        'cutoff': 130.0,
        'harmonics': 0.2,
        'gain': 5.25,
        'enable': true,
      },
      'tube': {'gain': 3.0, 'enable': true},
      'eq': {
        'presetName': 'smile',
        'enable': true,
        'gains': [
          1.4, 0.9, -0.1, -1.2, -2.5, -2.6, -1.0, 0.1, 0.2, 0.4, 1.1, 2.0,
          2.8, 3.8, 7.0,
        ],
      },
      'stereo': {'mix': 0.0},
      'post': {'gain': -1.5},
    },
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
    category: '专业监听',
    description: '全频带线性直通，零额外染色与平直响应，供母带与录音回放基准对比',
    params: const {
      'bass': {'intensity': 0.0},
      'tube': {'gain': 0.0},
      'stereo': {'mix': 0.0},
      'post': {'gain': 0.01},
    },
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
          'enable': true,
          'freq': 120.0,
          'q': 0.707,
          'gain': 3.0,
          'range': 6.0,
          'threshold': -30.0,
          'attack': 20.0,
          'release': 120.0,
        },
        'mid': {
          'enable': true,
          'freq': 1000.0,
          'q': 1.0,
          'gain': -2.0,
          'range': 5.0,
          'threshold': -28.0,
          'attack': 10.0,
          'release': 100.0,
        },
        'high': {
          'enable': true,
          'freq': 6000.0,
          'q': 0.707,
          'gain': 2.5,
          'range': 5.0,
          'threshold': -30.0,
          'attack': 2.0,
          'release': 120.0,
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
        'enable': true,
        'style': 0,
        'room': 0.8,
        'width': 1.3,
        'center': 0.8,
        'mix': 0.8,
        'elevation': 0.1,
        'binaural': false,
      },
      'reverb': {
        'enable': true,
        'preset': -2,
        'decay': 0.65,
        'damp': 0.45,
        'wet': 0.35,
        'dry': 1.0,
        'roomSize': 1.6,
        'stereoWidth': 1.2,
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
  // 全局归零（2026-12-04，用户请求）：一切效果器数值回中性并关闭，
  // 含后级限幅器——纯直通与重新调音的起点。visualizer 出厂节不参与应用。
  _FactoryPreset(
    name: 'All Effects Off',
    category: '工具',
    description: '全局归零：全部效果器参数回中性并关闭（含后级限幅），纯直通与重新调音的起点',
    comp: _compOverride(
      threshold: -30.0,
      ratio: 1.0,
      timeconstant: 0.20,
      granularity: 1,
      tfresolution: 1,
      gains: const [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    ),
    extra: const {
      'input': {'gain': 0.0, 'balanceL': 1.0, 'balanceR': 1.0},
      'bass': {
        'intensity': 0.0,
        'mode': 0,
        'cutoff': 120.0,
        'harmonics': 0.0,
        'harmonicBlend': 0.5,
        'subFloor': 25.0,
        'gain': 0.0,
        'autoGain': false,
        'outputGain': 0.0,
        'enable': false,
      },
      'reverb': {
        'preset': -1,
        'decay': 0.5,
        'damp': 0.5,
        'wet': 0.0,
        'dry': 1.0,
        'roomSize': 1.0,
        'stereoWidth': 1.0,
        'predelay': 0.0,
        'lfe': false,
        'autoGain': false,
        'outputGain': 0.0,
        'enable': false,
      },
      'tube': {
        'gain': 0.0,
        'style': 0,
        'compensation': 0.0,
        'mix': 1.0,
        'autoGain': false,
        'outputGain': 0.0,
        'oversample': true,
        'enable': false,
        'channels': 255,
      },
      'eq': {
        'presetName': 'flat',
        'bypass': false,
        'autoGain': false,
        'outputGain': 0.0,
        'enable': false,
        'channels': 255,
        'gains': [
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
          0.0,
        ],
      },
      'stereo': {
        'mix': 0.0,
        'bandUsed': false,
        'on': false,
        'band0': 0.5,
        'band1': 0.5,
        'band2': 0.5,
        'band3': 0.5,
        'band4': 0.5,
        'bands': [0.5, 0.5, 0.5, 0.5, 0.5],
      },
      'shelf': {'freq': 100.0, 'gain': 0.0, 'enable': false, 'channels': 255},
      'bassmono': {'freq': 120.0, 'enable': false, 'pairs': 1, 'merge': 0},
      'haas': {'delay': 12.0, 'mix': 0.0, 'side': 0, 'enable': false},
      'exciter': {
        'amount': 0.0,
        'hifreq': 5000.0,
        'even': 0.0,
        'oversample': true,
        'enable': false,
        'channels': 247,
      },
      'spatial': {
        'style': 0,
        'room': 0.7,
        'width': 1.0,
        'center': 0.8,
        'outgain': 0.0,
        'autoGain': false,
        'mix': 0.0,
        'elevation': 0.0,
        'binaural': false,
        'headAzim': 0.0,
        'headTrack': false,
        'enable': false,
      },
      'gate': {
        'threshold': -40.0,
        'attack': 10.0,
        'release': 100.0,
        'hysteresis': 3.0,
        'range': -60.0,
        'hold': 10.0,
        'autoGain': false,
        'enable': false,
        'channels': 255,
      },
      'deesser': {'freq': 6000.0, 'amount': 0.0, 'enable': false},
      'dyneq': {
        'attack': 2.0,
        'release': 120.0,
        'low': {
          'attack': 20.0,
          'release': 120.0,
          'enable': false,
          'freq': 120.0,
          'q': 0.707,
          'gain': 0.0,
          'range': 6.0,
          'threshold': -30.0,
        },
        'mid': {
          'attack': 10.0,
          'release': 100.0,
          'enable': false,
          'freq': 1000.0,
          'q': 1.0,
          'gain': 0.0,
          'range': 6.0,
          'threshold': -30.0,
        },
        'high': {
          'attack': 2.0,
          'release': 120.0,
          'enable': false,
          'freq': 6000.0,
          'q': 0.707,
          'gain': 0.0,
          'range': 6.0,
          'threshold': -30.0,
        },
        'enable': false,
        'channels': 247,
      },
      'loudness': {'amount': 0.0, 'enable': false, 'channels': 255},
      'filter': {
        'type': 0,
        'freq': 80.0,
        'q': 0.707,
        'enable': false,
        'channels': 255,
      },
      'convolver': {'mix': 0.0, 'enable': false},
      'ddc': {'enable': false},
      'arbmag': {
        'string': '',
        'autoGain': false,
        'outputGain': 0.0,
        'enable': false,
        'channels': 255,
      },
      // crossfeed：feed 的 schema 下限是 1.0 dB，且 mode 0（默认）会把
      // feed/fcut 归一为 4.5/700；「归零」在这里等于回到这组默认值 + 关闭。
      'crossfeed': {'fcut': 700.0, 'feed': 4.5, 'mode': 0, 'enable': false},
      'liveprog': {
        'enabled': false,
        'codeHash': '',
        'params': [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      },
      'liveprogmc': {
        'enabled': false,
        'codeHash': '',
        'params': [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      },
      'post': {
        'gain': 0.0,
        'limiterEnable': false,
        'release': 100.0,
        'threshold': -0.1,
        'link': true,
        'lookahead': false,
        'channels': 255,
        'channelTrims': [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      },
    },
  ),
];

/// 只在不同才落盘：正常套件里 zz_gen 与 dry-run 测试可能并行，
/// 相同内容重写会让后者读到截断中的文件。
void _writeIfChanged(String path, String content) {
  final file = File(path);
  if (file.existsSync() && file.readAsStringSync() == content) return;
  file.writeAsStringSync(content);
}

/// 生成到指定目录；可被 CI 的 dry-run 测试调用到临时目录。
///
/// APP-35（2026-12-20）：全程只读源码里的声明（基线快照 + `_factories`），
/// 不读任何已提交的出厂预设产物——生成是从源码可复现的，
/// factory_assets_repro_test 的逐字节比对因此才对全部 13 份有效。
void generateFactoryPresets(String outDir) {
  expect(_factories.length, 13);
  expect(
    _factories.map((factory) => '${factory.name}.json').toSet(),
    PresetLibrary.factoryAssetFiles.toSet(),
  );

  // 1. 基线：全新 model 快照
  final fresh = AppModel(testing: true);
  final baseSnap = PresetLibrary.snapshot(fresh, name: '__defaults__');
  expect(baseSnap.schemaVersion, PresetLibrary.schemaVersionCurrent);
  final base = baseSnap.params;

  // 2. 出厂预设：基线 + 显式声明（params → comp → extra）。
  Directory('$outDir/factory').createSync(recursive: true);

  final enc = JsonEncoder.withIndent('  ');
  _writeIfChanged(
    '$outDir/defaults.json',
    enc.convert({
      '_comment':
          'AuraDSP 出厂默认基线（ParamDefaults 的全量展开）。'
          '由 test/zz_gen_factory_presets.dart 生成，勿手改。',
      'schemaVersion': PresetLibrary.schemaVersionCurrent,
      'params': base,
    }),
  );

  for (final factory in _factories) {
    final merged = _deepMerge(base, factory.params);
    final pruned = _pruneToBaseline(merged, base);
    if (pruned.isNotEmpty) {
      debugPrintS('gen ${factory.name}: pruned orphan keys $pruned');
    }
    // P2：comp 基线含 mb_enable/7 段参数；出厂 override 只覆盖它显式
    // 声明的键，不能整段替换而丢掉新键。
    merged['comp'] = _deepMerge(
      base['comp'] as Map<String, dynamic>,
      factory.comp,
    );
    if (factory.extra.isNotEmpty) {
      final withExtra = _deepMerge(merged, factory.extra);
      merged
        ..clear()
        ..addAll(withExtra);
    }
    _writeIfChanged(
      '$outDir/factory/${factory.name}.json',
      enc.convert({
        'name': factory.name,
        'schemaVersion': PresetLibrary.schemaVersionCurrent,
        'isFactory': true,
        'category': factory.category,
        'description': factory.description,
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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('生成 defaults.json 与 13 个出厂预设 JSON', () {
    generateFactoryPresets('assets/presets');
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
