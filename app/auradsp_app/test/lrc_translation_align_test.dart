// lrc_translation_align_test.dart — LRC 翻译对齐的 offset 口径（APP2-140，批 D5，
// 2026-12-20）。
//
// 一行实际唱出的时刻 = 原始时间戳 − 所在文件的 [offset:]（与 findLineIndex 同号）。
// 此前 _mergeTranslation 用「叠加译文 offset」的时间定位候选行，却拿两侧的原始
// 时间戳判 350ms 阈值：任一文件带 [offset:] 就系统性错配，offset ≥ 350ms 时全部丢失。
import 'package:auradsp_app/features/visualizer/lyrics/parsers/lrc_parser.dart';
import 'package:flutter_test/flutter_test.dart';

const _orig = '[00:01.00] one\n[00:02.00] two\n[00:03.00] three\n';

String _lrc(List<String> stamps, List<String> texts, {String? offset}) =>
    [
      if (offset != null) '[offset:$offset]',
      for (var i = 0; i < stamps.length; i++) '[${stamps[i]}] ${texts[i]}',
    ].join('\n');

void main() {
  group('翻译与原文的 offset 都计入对齐', () {
    test('无 offset：基线对齐不受影响', () {
      final doc = LrcParser.parse(
        _orig,
        translationContent: _lrc(['00:01.00', '00:02.00', '00:03.00'], ['一', '二', '三']),
      );
      expect(doc.lines.map((l) => l.translation).toList(), ['一', '二', '三']);
    });

    test('译文带 [offset:+500]：原始时间戳差 500ms，实际时间对齐 → 必须合并', () {
      // 正 offset 让歌词提前：译文的原始时间戳比原文晚 500ms，唱出来是同一时刻。
      final doc = LrcParser.parse(
        _orig,
        translationContent: _lrc(
            ['00:01.50', '00:02.50', '00:03.50'], ['一', '二', '三'],
            offset: '+500'),
      );
      expect(doc.lines.map((l) => l.translation).toList(), ['一', '二', '三'],
          reason: '按原始时间戳算差 500ms 会被 350ms 阈值全部拒掉');
    });

    test('原文带 [offset:-400]：原文实际唱出更晚 → 与译文的 1.4s 行合并', () {
      final doc = LrcParser.parse(
        _lrc(['00:01.00', '00:02.00', '00:03.00'], ['one', 'two', 'three'],
            offset: '-400'),
        translationContent:
            _lrc(['00:01.40', '00:02.40', '00:03.40'], ['一', '二', '三']),
      );
      expect(doc.lines.map((l) => l.translation).toList(), ['一', '二', '三']);
    });

    test('两侧都有 offset：各扣各的', () {
      final doc = LrcParser.parse(
        _lrc(['00:02.00'], ['hello'], offset: '+250'),
        translationContent: _lrc(['00:01.50'], ['你好'], offset: '-250'),
      );
      // 原文有效 1.75s；译文有效 1.50 − (−0.25) = 1.75s。
      expect(doc.lines.single.translation, '你好');
    });

    test('实际时间差 351ms：不合并（不得退回原始时间戳口径把 350ms 的错位当成对齐）', () {
      // 原始时间戳完全相同（差 0），但译文整体提前了 360ms → 实际错位 360ms。
      final doc = LrcParser.parse(
        '[00:02.00] hello\n',
        translationContent: _lrc(['00:02.00'], ['你好'], offset: '+360'),
      );
      expect(doc.lines.single.translation, isNull);
    });
  });

  group('容差与候选行', () {
    test('实际时间差恰为 350ms 仍合并', () {
      final doc = LrcParser.parse(
        '[00:02.00] hello\n',
        translationContent: _lrc(['00:02.35'], ['你好']),
      );
      expect(doc.lines.single.translation, '你好');
    });

    test('实际时间差 351ms 不合并', () {
      final doc = LrcParser.parse(
        '[00:02.00] hello\n',
        translationContent: _lrc(['00:02.351'], ['你好']),
      );
      expect(doc.lines.single.translation, isNull);
    });

    test('间隙里取实际时间最近的译文行，而不是「当时正在唱的上一行」', () {
      // 旧实现用 findLineIndex 定位：2.0s 落在 1.0s 行的时间窗里 → 候选是 1.0s 行
      // → 差 1000ms 被拒，而更近的 2.2s 行从未被考虑。
      final doc = LrcParser.parse(
        '[00:02.00] hello\n',
        translationContent: _lrc(['00:01.00', '00:02.20'], ['早', '你好']),
      );
      expect(doc.lines.single.translation, '你好');
    });

    test('各行只合并各自的译文，不会串行', () {
      final doc = LrcParser.parse(
        _orig,
        translationContent: _lrc(
            ['00:01.10', '00:02.90'], ['一', '三']),
      );
      expect(doc.lines[0].translation, '一');
      expect(doc.lines[1].translation, isNull, reason: '2.0s 行离两条都超过 350ms');
      expect(doc.lines[2].translation, '三');
    });
  });
}
