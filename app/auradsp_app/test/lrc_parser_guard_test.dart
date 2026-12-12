import 'package:auradsp_app/features/visualizer/lyrics/parsers/lrc_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('APP2-139 元数据同行歌词不丢、行内时间戳保留', () {
    final doc = LrcParser.parse('[ti:Song][00:01.00]hello [00:02.00] world');
    expect(doc.title, 'Song');
    expect(doc.lines.length, 1);
    expect(doc.lines.first.text, contains('hello'));
    expect(doc.lines.first.text, contains('[00:02.00]'));
  });

  test('APP2-139 音节标签前文本保留、多时间戳音节平移', () {
    final doc = LrcParser.parse(
        '[00:01.00][00:11.00]pre <00:01.50>word <00:02.00>next');
    expect(doc.lines.length, 2);
    expect(doc.lines.first.text, contains('pre'));
    final second = doc.lines[1];
    expect(second.syllables, isNotNull);
    expect(second.syllables!.first.startTime,
        const Duration(seconds: 11));
    expect(second.syllables![1].startTime,
        const Duration(seconds: 11, milliseconds: 500));
  });
}
