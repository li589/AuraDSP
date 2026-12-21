// EqualizerAPO 导入健壮性回归（2026-12-19，批 B）。
//
// 对应审查条目 APP1-12（声道路由与作用域）、APP1-13（滤波器形态）、
// APP1-41（数值合法域）与生成器 Infinity 崩溃。
//
// 口径：失败关闭——拿不准的内容宁可少导入并逐条说明，不把不确定的滤波器
// 串到 L/R 上。四条防线各自可独立判红（变异验证时逐条还原旧行为）：
//   B1 声道目标：仅 all / L / R 生效，其余声道段整段跳过；
//   B2 作用域指令：Device / Include / Copy 无法求值 → 其后内容不导入；
//   B3 滤波器形态：按类型解析键值对，未知类型不再默认成 PK；
//   B4 数值合法域：越界拒收；生成器对直接构造的非法对象再守一次。
import 'package:auradsp_app/core/liveprog/equalizer_apo_parser.dart';
import 'package:auradsp_app/core/liveprog/rbj_biquad_generator.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _msgs(ApoConfiguration c) =>
    c.issues.map((i) => i.message).toList();

List<int> _lines(ApoConfiguration c) => c.issues.map((i) => i.line).toList();

const _pk = 'Filter 1: ON PK Fc 1000 Hz Gain -3.5 dB Q 1.41';

void main() {
  group('B1 声道目标（APP1-12）', () {
    test('Channel: RL RR 不再判成 all，段内滤波器整段跳过', () {
      // 原实现：chStr 同时含 L 与 R 即判 all，后置声道的均衡被串到 L/R。
      final c = EqualizerApoParser.parse('Channel: RL RR\n$_pk\n');
      expect(c.filters, isEmpty, reason: '后置声道段不得进入 L/R 均衡');
      expect(_msgs(c).first, contains('Unsupported channel target'));
      expect(_lines(c), [1, 2], reason: '指令行与被跳过的行各记一条');
    });

    test('孤立声道 C / SUB / LFE / SL 的段同样跳过', () {
      for (final ch in ['C', 'SUB', 'LFE', 'SL', 'SR', 'BC']) {
        final c = EqualizerApoParser.parse('Channel: $ch\n$_pk\n');
        expect(c.filters, isEmpty, reason: 'Channel: $ch');
        expect(_msgs(c).first, contains('Unsupported channel target'),
            reason: 'Channel: $ch');
      }
    });

    test('all / L / R / LEFT / RIGHT / L R 照常导入', () {
      final all = EqualizerApoParser.parse('Channel: all\n$_pk\n');
      expect(all.globalFilters, hasLength(1));
      expect(all.issues, isEmpty);

      final both = EqualizerApoParser.parse('Channel: L R\n$_pk\n');
      expect(both.globalFilters, hasLength(1));
      expect(both.issues, isEmpty);

      final left = EqualizerApoParser.parse('Channel: LEFT\n$_pk\n');
      expect(left.leftFilters, hasLength(1));
      expect(left.issues, isEmpty);

      final right = EqualizerApoParser.parse('Channel: R\n$_pk\n');
      expect(right.rightFilters, hasLength(1));
      expect(right.issues, isEmpty);
    });

    test('不支持的声道段在下一条 Channel: 处结束', () {
      final c = EqualizerApoParser.parse('''
Channel: C
$_pk
Channel: all
$_pk
''');
      expect(c.globalFilters, hasLength(1), reason: 'all 段的滤波器应保留');
      expect(c.filters.single.channel, ApoTargetChannel.all);
    });

    test('不支持的声道段内的 Preamp 同样不计入', () {
      final c = EqualizerApoParser.parse('''
Preamp: -1 dB
Channel: SUB
Preamp: -6 dB
''');
      expect(c.globalPreamp, -1, reason: 'SUB 段的前级不得落到全局');
      expect(c.leftPreamp, 0);
      expect(c.rightPreamp, 0);
    });

    test('Channel: 空值记语法错误，作用域保持不变', () {
      final c = EqualizerApoParser.parse('Channel: L\nChannel:\n$_pk\n');
      expect(c.leftFilters, hasLength(1));
      expect(_msgs(c), ['Malformed channel syntax']);
    });
  });

  group('B2 作用域指令（APP1-12）', () {
    test('Device: 之后的内容不导入且逐条记 issue', () {
      final c = EqualizerApoParser.parse('''
Device: Speakers
$_pk
Filter 2: ON PK Fc 2000 Hz Gain 1 dB Q 1.41
''');
      expect(c.filters, isEmpty, reason: '设备作用域无法求值，不得按 all 收录');
      expect(_msgs(c).first, contains('Unsupported scope directive'));
      expect(_msgs(c).first, contains('Device'));
      expect(_lines(c), [1, 2, 3]);
    });

    test('Include: 之后的内容不导入', () {
      final c = EqualizerApoParser.parse('Include: example.txt\n$_pk\n');
      expect(c.filters, isEmpty);
      expect(_msgs(c).first, contains('Include'));
    });

    test('Copy: 之后的内容不导入', () {
      final c = EqualizerApoParser.parse('Copy: R=L\n$_pk\n');
      expect(c.filters, isEmpty);
      expect(_msgs(c).first, contains('Copy'));
    });

    test('作用域指令之前的滤波器保留', () {
      final c = EqualizerApoParser.parse('$_pk\nDevice: X\nFilter 2: ON PK Fc 2000 Hz Gain 1 dB Q 1.41\n');
      expect(c.filters, hasLength(1));
      expect(c.filters.single.freq, 1000);
    });

    test('Channel: 不能解除作用域阻断', () {
      final c = EqualizerApoParser.parse('Device: X\nChannel: all\n$_pk\n');
      expect(c.filters, isEmpty);
    });

    test('指令后的空行与注释不产生 issue', () {
      final c = EqualizerApoParser.parse('Device: X\n\n# comment\n; c2\n');
      expect(c.issues, hasLength(1));
    });
  });

  group('B3 滤波器形态（APP1-13）', () {
    test('LS / HS 无 Q、LP / HP / BP / NO 无 Gain 的官方简写可导入', () {
      final c = EqualizerApoParser.parse('''
Filter 1: ON LS Fc 105 Hz Gain 5.5 dB
Filter 2: ON HP Fc 20 Hz
Filter 3: ON LP Fc 20000 Hz Q 0.707
Filter 4: ON BP Fc 1000 Hz Q 2
Filter 5: ON NO Fc 60 Hz Q 10
''');
      expect(c.issues, isEmpty, reason: _msgs(c).join(' | '));
      expect(c.filters.map((f) => f.type).toList(), [
        ApoFilterType.lowShelf,
        ApoFilterType.highPass,
        ApoFilterType.lowPass,
        ApoFilterType.bandPass,
        ApoFilterType.notch,
      ]);
      expect(c.filters[0].q, 0.707, reason: '省略 Q 取 RBJ 默认 0.707');
      expect(c.filters[1].gainDb, 0);
      expect(c.filters[3].freq, 1000);
    });

    test('键值对顺序无关，kHz 单位可识别', () {
      final c = EqualizerApoParser.parse(
          'Filter: ON PK Q 1.41 Fc 1 kHz Gain -3 dB\n');
      expect(c.issues, isEmpty, reason: _msgs(c).join(' | '));
      final f = c.filters.single;
      expect(f.freq, 1000);
      expect(f.gainDb, -3);
      expect(f.q, 1.41);
    });

    test('未知类型不再默认成 PK，而是跳过并记 issue', () {
      final c = EqualizerApoParser.parse('Filter 1: ON IIR Fc 1000 Hz Q 1.41\n');
      expect(c.filters, isEmpty, reason: '不认识的滤波器不得按峰值均衡进链');
      expect(_msgs(c).single, contains('Unknown filter type'));
      expect(_msgs(c).single, contains('IIR'));
    });

    test('未知参数键拒收（不猜测）', () {
      final c = EqualizerApoParser.parse(
          'Filter 1: ON LSC Fc 105 Hz Gain 3 dB S 12 dB\n');
      expect(c.filters, isEmpty);
      expect(_msgs(c).single, contains('Unknown filter parameter'));
    });

    test('缺 Fc 拒收', () {
      final c = EqualizerApoParser.parse('Filter 1: ON PK Gain 3 dB Q 1.41\n');
      expect(c.filters, isEmpty);
      expect(_msgs(c).single, contains('Missing Fc'));
    });

    test('重复键按语法错误拒收', () {
      final c = EqualizerApoParser.parse(
          'Filter 1: ON PK Fc 1000 Hz Fc 2000 Hz Gain 3 dB Q 1.41\n');
      expect(c.filters, isEmpty);
      expect(_msgs(c).single, 'Malformed filter syntax');
    });

    test('OFF 滤波器保留编号且不参与生成', () {
      final c = EqualizerApoParser.parse('''
Filter 1: OFF PK Fc 500 Hz Gain 5 dB Q 1
Filter 2: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
''');
      expect(c.filters.map((f) => f.index).toList(), [1, 2]);
      expect(c.filters[0].enabled, isFalse);
      final code = RbjBiquadGenerator.generate(config: c);
      expect(code.contains('500.0'), isFalse);
      expect(code.contains('calc_peak'), isTrue);
    });
  });

  group('B4 数值合法域（APP1-41）', () {
    test('Fc <= 0 或 > 96000 Hz 拒收', () {
      for (final fc in ['0', '-100', '96001']) {
        final c = EqualizerApoParser
            .parse('Filter 1: ON PK Fc $fc Hz Gain 3 dB Q 1.41\n');
        expect(c.filters, isEmpty, reason: 'Fc $fc');
        expect(_msgs(c).single, contains('Fc out of range'), reason: 'Fc $fc');
      }
      final edge = EqualizerApoParser
          .parse('Filter 1: ON PK Fc 96000 Hz Gain 3 dB Q 1.41\n');
      expect(edge.filters, hasLength(1), reason: '边界值合法');
    });

    test('Q <= 0 或 > 100 拒收（Q=0 会让系数变成 NaN）', () {
      for (final q in ['0', '-1', '100.5']) {
        final c = EqualizerApoParser
            .parse('Filter 1: ON PK Fc 1000 Hz Gain 3 dB Q $q\n');
        expect(c.filters, isEmpty, reason: 'Q $q');
        expect(_msgs(c).single, contains('Q out of range'), reason: 'Q $q');
      }
    });

    test('Gain 越界拒收', () {
      for (final g in ['-60.5', '40.5', '-300']) {
        final c = EqualizerApoParser
            .parse('Filter 1: ON PK Fc 1000 Hz Gain $g dB Q 1.41\n');
        expect(c.filters, isEmpty, reason: 'Gain $g');
        expect(_msgs(c).single, contains('Gain out of range'),
            reason: 'Gain $g');
      }
    });

    test('旧实现「记 issue 但仍收录」的坏行不再进链', () {
      final c = EqualizerApoParser.parse('Filter 1: ON PK Fc 0 Hz Gain 3 dB Q 0\n');
      expect(c.filters, isEmpty);
      expect(c.activeFilters, isEmpty);
    });

    test('Preamp 非数值记 issue 且不改变增益', () {
      final c = EqualizerApoParser.parse('Preamp: abc dB\nPreamp: -3 dB\n');
      expect(c.globalPreamp, -3);
      expect(_msgs(c), ['Malformed preamp syntax']);
    });

    test('解析结果全部通过 hasValidNumbers', () {
      final c = EqualizerApoParser.parse('''
Preamp: -4.5 dB
Filter 1: ON PK Fc 32 Hz Gain 3.0 dB Q 1.41
Filter 2: ON HSC Fc 8000 Hz Gain 2.0 dB Q 0.71
Filter 3: ON LP Fc 20000 Hz
''');
      expect(c.issues, isEmpty);
      expect(c.filters.every((f) => f.hasValidNumbers), isTrue);
    });

    test('生成器对直接构造的非法滤波器不再抛错：Infinity / NaN / Q=0 丢弃', () {
      // 原实现：_formatNum 对 Infinity 调 roundToDouble 抛 UnsupportedError，
      // 对话框 _recompute 无 try → 整个转换器崩在输入过程中。
      ApoFilter f(int i, {double? freq, double? gain, double? q}) => ApoFilter(
            index: i,
            enabled: true,
            type: ApoFilterType.peaking,
            freq: freq ?? 1000,
            gainDb: gain ?? 0,
            q: q ?? 1.41,
            channel: ApoTargetChannel.all,
            rawText: '',
          );
      final cfg = ApoConfiguration(filters: [
        f(1),
        f(2, freq: double.infinity),
        f(3, freq: double.nan),
        f(4, q: 0),
        f(5, gain: double.infinity),
      ]);
      late String code;
      expect(() => code = RbjBiquadGenerator.generate(config: cfg),
          returnsNormally);
      expect(code.contains('Infinity'), isFalse);
      expect(code.contains('NaN'), isFalse);
      expect('.calc_peak('.allMatches(code).length, 2,
          reason: '只剩 1 个合法滤波器 × L/R 两路');
      expect(code, contains('Skipped Invalid Filters: 4'));
    });

    test('生成器对非有限 Preamp 不再抛错', () {
      const cfg = ApoConfiguration(globalPreamp: double.infinity);
      late String code;
      expect(() => code = RbjBiquadGenerator.generate(config: cfg),
          returnsNormally);
      expect(code.contains('Infinity'), isFalse);
    });
  });
}
