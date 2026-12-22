// EqualizerAPO 导入健壮性回归（2026-12-21 owner 裁定口径，ADR-016）。
//
// 对应审查条目 APP1-12（声道路由与作用域）、APP1-13（滤波器形态）、
// APP1-41（数值合法域）与生成器 Infinity 崩溃。
//
// 口径（2026-12-21 修订）：
//   B1 声道模型：Channel: 支持 L / R / C / LFE / RL / RR / SL / SR / all；
//      不认识的标识符（含数字声道号）整段跳过并记 issue——不得当成 all。
//   B2 作用域指令：Device / Include / Copy 不受支持，按三策略处置
//      （丢弃之后内容 / 丢弃作用域内容 / 无视限定词）。
//   B3 滤波器形态：按类型解析键值对，未知类型不再默认成 PK。
//   B4 数值合法域：越界拒收并记 outOfRange；生成器对直接构造的非法对象再守一次。
import 'package:auradsp_app/core/liveprog/equalizer_apo_parser.dart';
import 'package:auradsp_app/core/liveprog/rbj_biquad_generator.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _msgs(ApoConfiguration c) =>
    c.issues.map((i) => i.message).toList();

List<ApoIssueKind> _kinds(ApoConfiguration c) =>
    c.issues.map((i) => i.kind).toList();

const _pk = 'Filter 1: ON PK Fc 1000 Hz Gain -3.5 dB Q 1.41';

void main() {
  group('B1 声道模型（APP1-12，2026-12-21 口径）', () {
    test('Channel: all / L / R 照常导入', () {
      final all = EqualizerApoParser.parse('Channel: all\n$_pk\n');
      expect(all.filters, hasLength(1));
      expect(all.filters.single.allChannels, isTrue);
      expect(all.issues, isEmpty);

      final left = EqualizerApoParser.parse('Channel: L\n$_pk\n');
      expect(left.filters.single.channels, {ApoChannel.left});
      expect(left.filters.single.allChannels, isFalse);

      final right = EqualizerApoParser.parse('Channel: R\n$_pk\n');
      expect(right.filters.single.channels, {ApoChannel.right});
      expect(right.issues, isEmpty);
    });

    test('Channel: L R 是左右两声道，不再等同 all', () {
      final c = EqualizerApoParser.parse('Channel: L R\n$_pk\n');
      expect(c.filters.single.channels, {ApoChannel.left, ApoChannel.right});
      expect(c.filters.single.allChannels, isFalse);
      expect(c.requiresMultichannel, isFalse);
    });

    test('显式列全 8 个声道不等于 all，仍需多声道脚本', () {
      final c = EqualizerApoParser.parse(
        'Channel: L R C LFE RL RR SL SR\n$_pk\n',
      );
      expect(c.filters.single.allChannels, isFalse,
          reason: '只有 ALL token 才可折叠为 all');
      expect(c.filters.single.channels, ApoChannel.values.toSet());
      expect(c.requiresMultichannel, isTrue);
    });

    test('多声道标识符逐个解析，并判定需要多声道脚本', () {
      const cases = {
        'C': ApoChannel.center,
        'LFE': ApoChannel.lfe,
        'RL': ApoChannel.rearLeft,
        'RR': ApoChannel.rearRight,
        'SL': ApoChannel.sideLeft,
        'SR': ApoChannel.sideRight,
      };
      cases.forEach((token, channel) {
        final c = EqualizerApoParser.parse('Channel: $token\n$_pk\n');
        expect(c.filters.single.channels, {channel}, reason: token);
        expect(c.requiresMultichannel, isTrue, reason: token);
        expect(c.issues, isEmpty, reason: token);
      });
    });

    test('未知标识符（RC / 数字声道号 / SUB）整段跳过并记 issue', () {
      for (final bad in ['RC', 'SUB', '1', '1 2', 'L RC']) {
        final c = EqualizerApoParser.parse('Channel: $bad\n$_pk\n');
        expect(c.filters, isEmpty, reason: '拿不准的段落不得当成 all：$bad');
        expect(_kinds(c).first, ApoIssueKind.unsupportedChannel, reason: bad);
        expect(_msgs(c).first, contains('Unsupported channel target'));
      }
    });

    test('不支持的声道段在下一条 Channel: 处结束', () {
      final c = EqualizerApoParser.parse('''
Channel: RC
$_pk
Channel: all
$_pk
''');
      expect(c.filters, hasLength(1), reason: 'all 段的滤波器应保留');
      expect(c.filters.single.allChannels, isTrue);
    });

    test('不支持的声道段内的 Preamp 不计入', () {
      final c = EqualizerApoParser.parse('''
Preamp: -1 dB
Channel: SUB
Preamp: -6 dB
''');
      expect(c.globalPreamp, -1, reason: 'SUB 段的前级不得落到全局');
      expect(c.channelPreamp, isEmpty);
    });

    test('多声道段的 Preamp 按声道累加', () {
      final c = EqualizerApoParser.parse('''
Channel: C
Preamp: -2 dB
Preamp: -3 dB
''');
      expect(c.channelPreamp[ApoChannel.center], -5);
      expect(c.preampFor(ApoChannel.center), -5);
      expect(c.preampFor(ApoChannel.left), 0);
      expect(c.requiresMultichannel, isTrue, reason: '声道前级也算多声道');
    });

    test('Channel: 空值整段跳过（RV22-APP-26 失败关闭，不保留旧段）', () {
      final c = EqualizerApoParser.parse('Channel: L\nChannel:\n$_pk\n');
      expect(c.filters, isEmpty,
          reason: '空值后滤波器不得静默归到旧声道 L');
      expect(c.issues.first.kind, ApoIssueKind.unsupportedChannel);
    });
  });

  group('B2 作用域指令三策略（APP1-12，2026-12-21 口径）', () {
    test('scanDirectives 列出全部不受支持指令（与策略无关）', () {
      final hits = EqualizerApoParser.scanDirectives('''
Device: Speakers
Include: extra.txt
Copy: R=L
$_pk
''');
      expect(hits.map((h) => h.name).toList(), ['Device', 'Include', 'Copy']);
      expect(hits.map((h) => h.line).toList(), [1, 2, 3]);
    });

    test('丢弃之后内容：指令之后的滤波器一律不导入', () {
      for (final directive in ['Device: Speakers', 'Include: x.txt', 'Copy: R=L']) {
        final c = EqualizerApoParser.parse(
          '$directive\n$_pk\nFilter 2: ON PK Fc 2000 Hz Gain 1 dB Q 1.41\n',
          directivePolicy: ApoDirectivePolicy.dropAfter,
        );
        expect(c.filters, isEmpty, reason: directive);
        expect(_kinds(c).first, ApoIssueKind.unsupportedDirective,
            reason: directive);
        expect(c.droppedRanges, isNotEmpty, reason: directive);
      }
    });

    test('丢弃之后内容：指令之前的滤波器保留', () {
      final c = EqualizerApoParser.parse(
        '$_pk\nDevice: X\nFilter 2: ON PK Fc 2000 Hz Gain 1 dB Q 1.41\n',
        directivePolicy: ApoDirectivePolicy.dropAfter,
      );
      expect(c.filters, hasLength(1));
      expect(c.filters.single.freq, 1000);
      expect(c.droppedRanges.single.start, 2);
    });

    test('丢弃之后内容：Channel: 不能解除作用域阻断', () {
      final c = EqualizerApoParser.parse(
        'Device: X\nChannel: all\n$_pk\n',
        directivePolicy: ApoDirectivePolicy.dropAfter,
      );
      expect(c.filters, isEmpty);
    });

    test('丢弃作用域内容：Device: 之前的内容导入，设备作用域内容丢弃', () {
      final c = EqualizerApoParser.parse(
        '$_pk\nDevice: X\nFilter 2: ON PK Fc 2000 Hz Gain 1 dB Q 1.41\n',
        directivePolicy: ApoDirectivePolicy.dropScope,
      );
      expect(c.filters, hasLength(1), reason: '设备作用域之前的滤波器应保留');
      expect(c.filters.single.freq, 1000);
      expect(c.droppedRanges, hasLength(1));
      expect(c.droppedRanges.single.start, 2);
    });

    test('丢弃作用域内容：Include / Copy 只跳过本行，后续照常导入', () {
      for (final directive in ['Include: x.txt', 'Copy: R=L']) {
        final c = EqualizerApoParser.parse(
          '$directive\n$_pk\n',
          directivePolicy: ApoDirectivePolicy.dropScope,
        );
        expect(c.filters, hasLength(1), reason: directive);
        expect(_kinds(c).first, ApoIssueKind.unsupportedDirective,
            reason: directive);
      }
    });

    test('丢弃作用域内容：多条 Device: 各自开启一段被丢弃的作用域', () {
      final c = EqualizerApoParser.parse('''
$_pk
Device: A
Filter 2: ON PK Fc 2000 Hz Gain 1 dB Q 1.41
Device: B
Filter 3: ON PK Fc 3000 Hz Gain 1 dB Q 1.41
''',
        directivePolicy: ApoDirectivePolicy.dropScope,
      );
      expect(c.filters, hasLength(1), reason: '两段设备作用域都不导入');
      // RV22-APP-31 逐行记账后连续丢弃行合并为一段区间（2-5）。
      expect(c.droppedRanges.single.toString(), '2-5');
    });

    test('无视限定词：指令行忽略，后续内容继续导入', () {
      for (final directive in ['Device: X', 'Include: x.txt', 'Copy: R=L']) {
        final c = EqualizerApoParser.parse(
          '$directive\n$_pk\n',
          directivePolicy: ApoDirectivePolicy.ignore,
        );
        expect(c.filters, hasLength(1), reason: directive);
        expect(_kinds(c).first, ApoIssueKind.unsupportedDirective,
            reason: directive);
        expect(c.droppedRanges, isEmpty, reason: directive);
      }
    });

    test('三策略 × 三指令矩阵：导入结果符合各自语义', () {
      const text = 'Device: X\n$_pk\n';
      final after = EqualizerApoParser.parse(
        text,
        directivePolicy: ApoDirectivePolicy.dropAfter,
      );
      final scope = EqualizerApoParser.parse(
        text,
        directivePolicy: ApoDirectivePolicy.dropScope,
      );
      final ignore = EqualizerApoParser.parse(
        text,
        directivePolicy: ApoDirectivePolicy.ignore,
      );
      expect(after.filters, isEmpty);
      expect(scope.filters, isEmpty, reason: 'Device 作用域内的内容被丢弃');
      expect(ignore.filters, hasLength(1));
    });

    test('指令后的空行与注释不产生 issue', () {
      final c = EqualizerApoParser.parse(
        'Device: X\n\n# comment\n; c2\n',
        directivePolicy: ApoDirectivePolicy.dropAfter,
      );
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
      expect(_kinds(c).single, ApoIssueKind.unknownFilterType);
      expect(_msgs(c).single, contains('Unknown filter type'));
      expect(_msgs(c).single, contains('IIR'));
    });

    test('未知参数键拒收（不猜测）', () {
      final c = EqualizerApoParser.parse(
          'Filter 1: ON LSC Fc 105 Hz Gain 3 dB S 12 dB\n');
      expect(c.filters, isEmpty);
      expect(_kinds(c).single, ApoIssueKind.unknownParameter);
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
        expect(_kinds(c).single, ApoIssueKind.outOfRange, reason: 'Fc $fc');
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
        expect(_kinds(c).single, ApoIssueKind.outOfRange, reason: 'Q $q');
        expect(_msgs(c).single, contains('Q out of range'), reason: 'Q $q');
      }
    });

    test('Gain 越界拒收', () {
      for (final g in ['-60.5', '40.5', '-300']) {
        final c = EqualizerApoParser
            .parse('Filter 1: ON PK Fc 1000 Hz Gain $g dB Q 1.41\n');
        expect(c.filters, isEmpty, reason: 'Gain $g');
        expect(_kinds(c).single, ApoIssueKind.outOfRange, reason: 'Gain $g');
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
            allChannels: true,
            channels: const {},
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
