import 'dart:io';

import 'package:auradsp_app/core/liveprog/equalizer_apo_parser.dart';
import 'package:auradsp_app/core/liveprog/rbj_biquad_generator.dart';
import 'package:flutter_test/flutter_test.dart';

/// 与 test/smoke/smoke_apo_multichannel.py 共用的多声道夹具输入。
const _fixtureInput = '''
Channel: all
Filter 1: ON PK Fc 1000 Hz Gain 6 dB Q 1.41
Channel: C
Filter 2: ON PK Fc 1000 Hz Gain -6 dB Q 1.41
Channel: RL
Filter 3: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
''';

const _fixturePath = 'test/fixtures/apo_multichannel_generated.eel';

/// 生成脚本（立体声 / 多声道由配置自动选路）。
String _gen(String text) =>
    RbjBiquadGenerator.generate(config: EqualizerApoParser.parse(text));

void main() {
  group('输出路径选择', () {
    test('只有 L / R / all → 立体声脚本（零回归）', () {
      final code = _gen('''
Channel: all
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
''');
      expect(code, isNot(contains('Target: multichannel')));
      expect(code, contains('spl0 *= gain_l;'));
      expect(code, contains('spl1 *= gain_r;'));
      expect(code, contains('g_f1_L.calc_peak'));
    });

    test('出现 C / LFE / RL / RR / SL / SR → 多声道脚本', () {
      const lanes = {
        'C': 'spl2 = f1_c.process_biquad(spl2);',
        'LFE': 'spl3 = f1_lfe.process_biquad(spl3);',
        'SL': 'spl4 = f1_sl.process_biquad(spl4);',
        'SR': 'spl5 = f1_sr.process_biquad(spl5);',
        'RL': 'spl6 = f1_rl8.process_biquad(spl6);',
        'RR': 'spl7 = f1_rr8.process_biquad(spl7);',
      };
      lanes.forEach((token, stmt) {
        final code = _gen('''
Channel: $token
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
''');
        expect(code, contains('Target: multichannel'), reason: token);
        expect(code, contains(stmt), reason: token);
      });
    });

    test('只有 all（= 当前布局全部声道）时仍走立体声脚本', () {
      final code = _gen('''
Channel: all
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
''');
      expect(code, isNot(contains('Target: multichannel')));
      expect(code, contains('g_f1_L.calc_peak'));
    });

    test('显式列全 8 声道仍走多声道脚本，不折叠为 all', () {
      final code = _gen('''
Channel: L R C LFE RL RR SL SR
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
''');
      expect(code, contains('Target: multichannel'));
      for (final lane in [2, 3, 4, 5, 6, 7]) {
        expect(code, contains('spl$lane'), reason: 'lane $lane');
      }
      expect(code, isNot(contains('spl0 = f1_a0.process_biquad(spl0);')),
          reason: '显式集合不得展开成 all 的 a0..a7 实例');
    });
  });

  group('多声道槽位映射', () {
    test('C → spl2，带 num_ch >= 6 门控', () {
      final code = _gen('''
Channel: C
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
''');
      expect(code, contains('(num_ch >= 6) ? ('));
      expect(code, contains('spl2 = f1_c.process_biquad(spl2);'));
      expect(code, contains('f1_c.calc_peak'));
    });

    test('LFE → spl3，SL / SR → spl4 / spl5', () {
      expect(_gen('Channel: LFE\nFilter 1: ON PK Fc 100 Hz Gain 3 dB Q 1\n'),
          contains('spl3 = f1_lfe.process_biquad(spl3);'));
      expect(_gen('Channel: SL\nFilter 1: ON PK Fc 100 Hz Gain 3 dB Q 1\n'),
          contains('spl4 = f1_sl.process_biquad(spl4);'));
      expect(_gen('Channel: SR\nFilter 1: ON PK Fc 100 Hz Gain 3 dB Q 1\n'),
          contains('spl5 = f1_sr.process_biquad(spl5);'));
    });

    test('RL / RR：8ch 用 spl6 / spl7，4ch 用 spl2 / spl3', () {
      final rl = _gen('Channel: RL\nFilter 1: ON PK Fc 100 Hz Gain 3 dB Q 1\n');
      expect(rl, contains('(num_ch == 8) ? ('));
      expect(rl, contains('spl6 = f1_rl8.process_biquad(spl6);'));
      expect(rl, contains('(num_ch == 4) ? ('));
      expect(rl, contains('spl2 = f1_rl4.process_biquad(spl2);'));

      final rr = _gen('Channel: RR\nFilter 1: ON PK Fc 100 Hz Gain 3 dB Q 1\n');
      expect(rr, contains('spl7 = f1_rr8.process_biquad(spl7);'));
      expect(rr, contains('spl3 = f1_rr4.process_biquad(spl3);'));
    });

    test('all → 写满 8 路（越界槽读 0 写丢弃，无害）', () {
      // 配置里同时出现多声道段 → 整体走多声道脚本，all 段覆盖全部 8 槽。
      final code = _gen('''
Channel: all
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
Channel: C
Filter 2: ON PK Fc 2000 Hz Gain -2 dB Q 1.41
''');
      for (var lane = 0; lane < 8; lane++) {
        expect(code, contains('f1_a$lane.calc_peak'), reason: 'lane $lane');
        expect(
          code,
          contains('spl$lane = f1_a$lane.process_biquad(spl$lane);'),
          reason: 'lane $lane',
        );
      }
    });
  });

  group('顺序与前级', () {
    test('同一槽上的多滤波器按文件顺序串接', () {
      final code = _gen('''
Channel: C
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
Filter 2: ON PK Fc 2000 Hz Gain -2 dB Q 1.41
''');
      final i1 = code.indexOf('spl2 = f1_c.process_biquad(spl2);');
      final i2 = code.indexOf('spl2 = f2_c.process_biquad(spl2);');
      expect(i1, greaterThan(0));
      expect(i2, greaterThan(i1), reason: '后一个滤波器必须排在后');
    });

    test('分声道前级只作用于对应槽', () {
      final code = _gen('''
Channel: C
Preamp: -3 dB
''');
      expect(code, contains('c_preamp_db = -3.0;'));
      expect(code, contains('gain_c = 10 ^ (c_preamp_db / 20);'));
      expect(code, contains('spl2 *= gain_c;'));
      expect(code, contains('(num_ch >= 6) ? ('));
    });

    test('RL/RR 前级为 8ch 与 4ch 目标都定义增益（不得留未定义变量）', () {
      final rl = _gen('''
Channel: RL
Preamp: -3 dB
''');
      expect(rl, contains('rl8_preamp_db = -3.0;'));
      expect(rl, contains('gain_rl8 = 10 ^ (rl8_preamp_db / 20);'));
      expect(rl, contains('rl4_preamp_db = -3.0;'));
      expect(rl, contains('gain_rl4 = 10 ^ (rl4_preamp_db / 20);'));
      expect(rl, contains('spl6 *= gain_rl8;'));
      expect(rl, contains('spl2 *= gain_rl4;'));
      // 有滤波器时走另一条定义分支（instances 非空），同样不能漏 rl4。
      final filtered = _gen('''
Channel: RL
Preamp: -3 dB
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
''');
      expect(filtered, contains('gain_rl4 = 10 ^ (rl4_preamp_db / 20);'));
      expect(filtered, contains('spl2 *= gain_rl4;'));
      for (final suffix in ['rl8', 'rl4']) {
        final used = RegExp('gain_$suffix').allMatches(rl).length;
        expect(used, greaterThanOrEqualTo(2),
            reason: 'gain_$suffix 必须至少定义一次并被引用一次');
      }

      final rr = _gen('''
Channel: RR
Preamp: -2 dB
''');
      expect(rr, contains('gain_rr8 = 10 ^ (rr8_preamp_db / 20);'));
      expect(rr, contains('gain_rr4 = 10 ^ (rr4_preamp_db / 20);'));
    });

    test('极小前级/参数输出定点十进制，不产生 EEL2 误读的指数记法', () {
      final code = _gen('Preamp: 0.0000001 dB\n');
      expect(code, isNot(contains('e-7')),
          reason: 'EEL2 会把 1e-7 读成 -7');
      expect(code, contains('0.0000001'));
    });

    test('多声道脚本头声明目标与声道映射', () {
      final code = _gen('Channel: C\nFilter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1\n');
      expect(code, contains('* Target: multichannel (liveprog.mc)'));
      expect(code, contains('8ch FL/FR/C/LFE/SL/SR/BL/BR'));
    });
  });

  group('夹具漂移保护（APO-IMP-1 S3）', () {
    test('生成器输出与入库夹具逐字一致（env AURA_APO_FIXTURE_WRITE=1 可重写）', () {
      final expected = RbjBiquadGenerator.generate(
        config: EqualizerApoParser.parse(_fixtureInput),
        presetName: 'APO multichannel fixture',
      );
      final f = File(_fixturePath);
      if (Platform.environment['AURA_APO_FIXTURE_WRITE'] == '1') {
        f.parent.createSync(recursive: true);
        f.writeAsStringSync(expected);
        // ignore: avoid_print
        print('已重写夹具：\$_fixturePath');
        return;
      }
      expect(
        f.existsSync(),
        isTrue,
        reason: '缺夹具 \$_fixturePath：用 AURA_APO_FIXTURE_WRITE=1 重跑本用例生成',
      );
      expect(
        f.readAsStringSync(),
        expected,
        reason: '生成器输出与夹具不一致——改了生成器必须重写夹具（否则 smoke 测的不是生成器的产物）',
      );
    });
  });
}
