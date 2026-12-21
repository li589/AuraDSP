
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/features/chain_page.dart';
import 'package:auradsp_app/features/effects/compressor_ui_contract.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_zh.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_en.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_ja.dart';

void main() {
  group('Compressor & DDC (VDC) Chain & State Tests', () {
    test('kStageMeta exposes comp and ddc', () {
      final compMeta = kStageMeta.firstWhere((s) => s.id == 'comp');
      final ddcMeta = kStageMeta.firstWhere((s) => s.id == 'ddc');

      expect(compMeta.exposed, isTrue, reason: '压限器必须对外暴露为可控制节点');
      expect(ddcMeta.exposed, isTrue, reason: 'VDC/DDC 空间校正必须对外暴露为可控制节点');
    });

    test('stageLabelOf maps ddc and comp in zh/en/ja', () {
      final zh = AppLocalizationsZh();
      final en = AppLocalizationsEn();
      final ja = AppLocalizationsJa();

      expect(stageLabelOf(zh, 'ddc'), 'VDC 空间校正');
      expect(stageLabelOf(en, 'ddc'), 'VDC Spatial Correction');
      expect(stageLabelOf(ja, 'ddc'), 'VDC 空間補正');

      expect(stageLabelOf(zh, 'comp'), '动态压缩器');
      expect(stageLabelOf(en, 'comp'), 'Dynamic Compressor');
      expect(stageLabelOf(ja, 'comp'), 'ダイナミックコンプレッサー');
    });

    test('AppModel defaults for comp', () {
      final m = AppModel(testing: true);
      expect(m.compOn, isFalse);
      expect(m.compTimeconstant, 0.14);
      expect(m.compGranularity, 1);
      expect(m.compTfresolution, 1);
    expect(m.compKnee, 0.0);
    expect(m.compAttack, 0.14);
    expect(m.compRelease, 0.14);
    expect(m.compScHpf, 0.0);
      expect(m.isStageEnabled('comp'), isFalse);
    });

    test('AppModel stage toggle and latency fallback', () {
      final m = AppModel(testing: true);
      expect(m.isStageEnabled('comp'), isFalse);
      m.setCompEnabled(true);
      expect(m.isStageEnabled('comp'), isTrue);
      // 2026-10-19：comp 的 85ms 预设标称已删除，未实测前如实「未测量」，
      // 不冒充估算值。
      expect(m.componentLatency('comp').measured, isFalse);
      expect(m.componentLatency('comp').estimated, isFalse);

      m.setCompEnabled(false);
      expect(m.isStageEnabled('comp'), isFalse);
      expect(m.componentLatency('comp').ms, 0.0);

      m.setCompTimeconstant(0.25);
      expect(m.compTimeconstant, 0.25);

      m.setCompGranularity(2);
      expect(m.compGranularity, 2);

      m.setCompTfresolution(0);
      expect(m.compTfresolution, 0);
    });

    test('comp granularity 0..4 and TF resolution 0..3 are exposed', () {
      final m = AppModel(testing: true);
      m.setCompGranularity(4);
      m.setCompTfresolution(3);
      expect(m.compGranularity, 4);
      expect(m.compTfresolution, 3);

      final zh = AppLocalizationsZh();
      final en = AppLocalizationsEn();
      final ja = AppLocalizationsJa();
      for (final l in [zh, en, ja]) {
        expect(l.compGranularityUltraFine, isNotEmpty);
        expect(l.compGranularityMaximum, isNotEmpty);
        expect(l.compTfresZeroLatency, isNotEmpty);
      }
      final card = readRepoSource('lib/features/effects/comp_card.dart');
      expect(card.contains('l.compGranularityUltraFine'), isTrue);
      expect(card.contains('l.compGranularityMaximum'), isTrue);
      expect(card.contains('l.compTfresZeroLatency'), isTrue);
    });

    test('frequency reset leaves every band gain untouched', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setCompFreq(2, 1234.0);
      model.setCompGain(2, -0.91);
      final gainsBefore = List<double>.of(model.compGains);
      model.resetCompFrequencies();
      expect(model.compFreqs, equals(kCompDefaultFrequencies));
      expect(model.compGains, equals(gainsBefore));
    });

    test('frequency reset notifies once and sends only default frequencies', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setCompFreq(2, 1234.0);
      model.setCompGain(2, -0.91);
      model.setCompThreshold(-24.5);
      final gainsBefore = List<double>.of(model.compGains);
      model.sentParamsForTesting.clear();

      var notifications = 0;
      model.addListener(() => notifications++);
      model.resetCompFrequencies();

      expect(notifications, 1);
      expect(model.compFreqs, equals(kCompDefaultFrequencies));
      expect(model.compGains, equals(gainsBefore));
      expect(model.compThreshold, -24.5);
      expect(model.sentParamsForTesting, hasLength(7));
      expect(
        model.sentParamsForTesting.map((param) => param['id']),
        ['comp.freq1', 'comp.freq2', 'comp.freq3', 'comp.freq4',
          'comp.freq5', 'comp.freq6', 'comp.freq7'],
      );
      expect(
        model.sentParamsForTesting.map((param) => param['value']),
        kCompDefaultFrequencies,
      );
      expect(
        model.sentParamsForTesting.every(
          (param) => param['cmd'] == 'setParam' && param['isFloat'] == true,
        ),
        isTrue,
      );
      expect(
        model.sentParamsForTesting.where(
          (param) =>
              param['id'] == 'comp.threshold' ||
              (param['id'] as String).startsWith('comp.gain'),
        ),
        isEmpty,
      );
    });

    test('frequency ingress clamps without reordering band gains', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      final gains = [-0.10, -0.20, -0.30, -0.40, -0.50, -0.60, -0.70];
      for (var i = 0; i < 7; i++) {
        model.setCompGain(i, gains[i]);
      }
      model.setCompFreq(1, 400.0);
      model.setCompFreq(2, 200.0);
      expect(model.compFreqs, [95.0, 400.0, 401.0, 800.0, 1600.0, 3400.0, 7500.0]);
      expect(model.compGains, gains);
    });

    test('preset frequency normalization preserves gain index identity', () {
      final gains = [-0.10, -0.20, -0.30, -0.40, -0.50, -0.60, -0.70];
      final preset = AuraPreset(
        schemaVersion: PresetLibrary.schemaVersionCurrent,
        name: 'ReversedBands',
        createdAt: DateTime.now().toIso8601String(),
        params: {
          'comp': {
            'freq1': 400.0,
            'freq2': 200.0,
            for (var i = 0; i < 7; i++) 'gain${i + 1}': gains[i],
          },
        },
      );
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      PresetLibrary.apply(model, preset);
      expect(model.compFreqs, [400.0, 401.0, 402.0, 800.0, 1600.0, 3400.0, 7500.0]);
      expect(model.compGains, gains);
    });

    test('NaN threshold and ratio do not poison compressor state', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setCompThreshold(-24.0);
      model.setCompRatio(6.0);
      model.setCompThreshold(double.nan);
      model.setCompRatio(double.nan);
      expect(model.compThreshold, -24.0);
      expect(model.compRatio, 6.0);
    });

    test('Presets capture and apply comp state', () {
      final m1 = AppModel(testing: true);
      m1.setCompEnabled(true);
      m1.setCompThreshold(-24.0, forceFlush: true);
      m1.setCompRatio(6.0);
      m1.setCompKnee(6.0);
      m1.setCompMix(0.6);
      m1.setCompAttack(0.03);
      m1.setCompRelease(0.2);
      m1.setCompScHpf(120.0);
      m1.setCompMultiband(true);
      m1.setCompBandThreshold(1, -30.0);
      m1.setCompBandRatio(1, 8.0);
      m1.setCompBandAttack(1, 0.03);
      m1.setCompBandRelease(1, 0.2);
      m1.setCompBandSolo(1, true);
      m1.setCompTimeconstant(0.35);
      m1.setCompGranularity(2);
      m1.setCompTfresolution(0);
      m1.setCompFreq(2, 1234.0);
      m1.setCompGain(2, -0.77);

      final preset = PresetLibrary.snapshot(m1, name: 'CompTest');
      expect(preset.schemaVersion, 4);
      expect(preset.params['comp'], isNotNull);
      final compMap = preset.params['comp'] as Map<String, dynamic>;
      expect(compMap['enable'], isTrue);
      expect(compMap['threshold'], -24.0);
      expect(compMap['ratio'], 6.0);
      expect(compMap['knee'], 6.0);
      expect(compMap['mix'], 0.6);
      expect(compMap['attack'], 0.03);
      expect(compMap['release'], 0.2);
      expect(compMap['sc_hpf'], 120.0);
      expect(compMap['mb_enable'], isTrue);
      expect(compMap['band2.threshold'], -30.0);
      expect(compMap['band2.ratio'], 8.0);
      expect(compMap['band2.solo'], isTrue);
      expect(compMap['timeconstant'], 0.35);
      expect(compMap['granularity'], 2);
      expect(compMap['tfresolution'], 0);
      expect(compMap['freq3'], 1234.0);
      expect(compMap['gain3'], -0.77);
      expect(compMap.containsKey('algorithm'), isFalse);

      final m2 = AppModel(testing: true);
      expect(m2.compOn, isFalse);
      PresetLibrary.apply(m2, preset);
      expect(m2.compOn, isTrue);
      expect(m2.compThreshold, -24.0);
      expect(m2.compRatio, 6.0);
      expect(m2.compKnee, 6.0);
      expect(m2.compMix, 0.6);
      expect(m2.compAttack, 0.03);
      expect(m2.compRelease, 0.2);
      expect(m2.compScHpf, 120.0);
      expect(m2.compMultiband, isTrue);
      expect(m2.compBandThresholds[1], -30.0);
      expect(m2.compBandRatios[1], 8.0);
      expect(m2.compBandSolos[1], isTrue);
      expect(m2.compTimeconstant, 0.35);
      expect(m2.compGranularity, 2);
      expect(m2.compTfresolution, 0);
      expect(m2.compFreqs[2], 1234.0);
      expect(m2.compGains[2], -0.77);
    });

    test('legacy comp timeconstant migrates to attack/release', () {
      final m = AppModel(testing: true);
      final legacy = AuraPreset(
        schemaVersion: 4,
        name: 'LegacyComp',
        createdAt: '2026-12-17T00:00:00Z',
        params: {
          'comp': {'timeconstant': 0.35},
        },
      );
      PresetLibrary.apply(m, legacy);
      expect(m.compAttack, closeTo(0.35, 1e-9));
      expect(m.compRelease, closeTo(0.35, 1e-9));
    });
  });
}
