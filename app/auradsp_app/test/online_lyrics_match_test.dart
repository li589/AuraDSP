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
}
