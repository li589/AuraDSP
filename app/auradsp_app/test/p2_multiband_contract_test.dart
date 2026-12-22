// P2 专用契约：50 个多段参数在 engine / APO / Dart registry 三方一致。
// 旧 param_contract_test 对程序化 compBandSpecs 采用临时过滤，本文件把
// 56 条段参数（含每段 knee）和 comp.mb_enable 重新钉死。
import 'dart:io';
import 'dart:convert';

import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/apo_param_index.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String rel) => File(rel).readAsStringSync();

void main() {
  test('engine table exposes 50 multiband ids', () {
    final engine = _read('../../engine/engine_param_table.h');
    expect(engine, contains('PARAM_BOOL("comp.mb_enable"'));
    for (var b = 1; b <= 7; b++) {
      for (final k in ['threshold', 'ratio', 'knee', 'attack', 'release']) {
        expect(engine, contains('"comp.band$b.$k"'));
      }
      for (final k in ['enable', 'solo', 'mute']) {
        expect(engine, contains('"comp.band$b.$k"'));
      }
    }
  });

  test('APO ≥v13 slots append contiguously after sc_hpf', () {
    final h = _read('../../core/desktop/windows-drivers/03_system_apo/ApoParamIndex.h');
    final shared = _read('../../core/desktop/windows-drivers/03_system_apo/ApoShared.h');
    final sharedVersion = int.parse(
      RegExp(r'#define APO_PARAMS_VERSION (\d+)u').firstMatch(shared)!.group(1)!,
    );
    expect(sharedVersion, greaterThanOrEqualTo(13));
    expect(kApoParamBlockVersion, greaterThanOrEqualTo(13));
    expect(kApoParamBlockVersion, sharedVersion);
    expect(h, contains('APO_BLOCK_USED_BYTES'));
    // 段参数必须紧跟 sc_hpf 连续追加；不硬编码绝对槽位，避免其它模块
    // 在 comp 之前追加参数时误报。
    final sc = kApoNumParamIndex['comp.sc_hpf']!;
    final mb = kApoNumParamIndex['comp.mb_enable']!;
    final last = kApoNumParamIndex['comp.band7.mute']!;
    expect(mb, sc + 1);
    expect(last, mb + 49);
    final knee1 = kApoNumParamIndex['comp.band1.knee']!;
    final knee7 = kApoNumParamIndex['comp.band7.knee']!;
    expect(knee1, greaterThan(last));
    expect(knee7, knee1 + 6);
    expect(kApoNumParamCount, greaterThanOrEqualTo(last + 1));
  });

  test('Dart registry exposes exactly 56 band specs plus mb switch', () {
    expect(ParamRegistry.compBandSpecs, hasLength(56));
    expect(ParamRegistry.compMbEnable.id, 'comp.mb_enable');
    expect(ParamRegistry.compMbEnable.defaultValue, false);
    for (var b = 1; b <= 7; b++) {
      final base = (b - 1) * 8;
      expect(ParamRegistry.compBandSpecs[base].id, 'comp.band$b.threshold');
      expect(ParamRegistry.compBandSpecs[base + 1].id, 'comp.band$b.ratio');
      expect(ParamRegistry.compBandSpecs[base + 2].id, 'comp.band$b.knee');
      expect(ParamRegistry.compBandSpecs[base + 3].id, 'comp.band$b.attack');
      expect(ParamRegistry.compBandSpecs[base + 4].id, 'comp.band$b.release');
      expect(ParamRegistry.compBandSpecs[base + 5].id, 'comp.band$b.enable');
      expect(ParamRegistry.compBandSpecs[base + 6].id, 'comp.band$b.solo');
      expect(ParamRegistry.compBandSpecs[base + 7].id, 'comp.band$b.mute');
    }
  });

  test('AppModel defaults are MB-off with seven neutral bands', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    expect(m.compMultiband, isFalse);
    expect(m.compBandThresholds, everyElement(-18.0));
    expect(m.compBandRatios, everyElement(4.0));
    expect(m.compBandKnees, everyElement(0.0));
    expect(m.compBandAttacks, everyElement(0.14));
    expect(m.compBandReleases, everyElement(0.14));
    expect(m.compBandEnables, everyElement(true));
    expect(m.compBandSolos, everyElement(false));
    expect(m.compBandMutes, everyElement(false));
  });

  test('factory presets no longer carry retired comp.timeconstant', () {
    for (final name in ['Pop Vocal Clarity', 'Rock Bass Impact']) {
      final raw = jsonDecode(
        _read('assets/presets/factory/$name.json'),
      ) as Map<String, dynamic>;
      final comp = (raw['params'] as Map<String, dynamic>)['comp']
          as Map<String, dynamic>;
      expect(comp.containsKey('timeconstant'), isFalse,
          reason: '$name must not carry the retired comp.timeconstant');
      expect(comp['attack'], isA<num>(), reason: name);
      expect(comp['release'], isA<num>(), reason: name);
    }
  });
}
