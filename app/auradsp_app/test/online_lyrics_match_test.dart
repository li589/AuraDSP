import 'package:auradsp_app/features/visualizer/lyrics/services/online_lyrics_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('APP2-136 候选评分：标题/歌手/时长匹配优先', () {
    final good = OnlineLyricsService.candidateScore(
        track: 'Song', artist: 'Singer',
        candTitle: 'song', candArtist: 'Singer',
        candDurationSec: 200, durationSec: 202);
    final bad = OnlineLyricsService.candidateScore(
        track: 'Song', artist: 'Singer',
        candTitle: 'Other', candArtist: 'Someone',
        candDurationSec: 90, durationSec: 202);
    expect(good, greaterThan(bad));
    expect(bad, lessThan(0));
  });

  test('APP2-136 非拉丁文字（假名/谚文/西里尔）不得被归一化成空串', () {
    // 2026-12-12（Codex review #46 P2）：原归一化正则只认 ASCII 与 CJK
    // 统一汉字，日文假名 / 韩文谚文 / 西里尔会被全部剥掉 → 双方都成空串 →
    // 评分器返回 0（而非拒绝）→ 调用方按 >0 筛选时接受第一个结果，
    // 显示**别的歌**的歌词。
    const cases = <List<String>>[
      ['夜に駆ける', '夜に駆ける'], // 日文：含假名
      ['사랑을 했다', '사랑을 했다'], // 韩文谚文
      ['Катюша', 'Катюша'], // 西里尔
    ];
    for (final c in cases) {
      final same = OnlineLyricsService.candidateScore(
        track: c[0],
        artist: '',
        candTitle: c[1],
      );
      expect(same, greaterThan(0),
          reason: '同一首非拉丁曲名应被识别为匹配：${c[0]}');

      final other = OnlineLyricsService.candidateScore(
        track: c[0],
        artist: '',
        candTitle: '完全不同的曲名',
      );
      expect(other, lessThan(0),
          reason: '不相关的非拉丁曲名必须被拒绝：${c[0]} vs 完全不同的曲名');
    }
  });

  test('APP2-136 归一化后为空时拒绝而非返回 0', () {
    // 纯符号曲名归一化后为空 —— 无法比较，必须返回负值（拒绝）。
    // 返回 0 会让调用方当作「可用」而接受。
    final sym = OnlineLyricsService.candidateScore(
      track: '!!!',
      artist: '',
      candTitle: '???',
    );
    expect(sym, lessThan(0));
  });
}
