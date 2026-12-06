// 在线歌词源线格式解析回归（2026-12-06）
//
// 背景：桌面版歌词「经常加载不出来」。实测两处硬伤：
//   1) 酷狗搜索主机 mobilecdn.kugou.com 的 TLS 证书主机名不匹配
//      （HandshakeException CERTIFICATE_VERIFY_FAILED），该源永远失败；
//      改用 songsearch.kugou.com/song_search_v2（FileHash/Duration）。
//   2) QQ 旧检索接口 client_search_cp 恒返 500；改用 smartbox 联想检索
//      （song.itemlist[].mid）。
// 本测试钉住两条新线格式的解析，防止字段名回归。
import 'package:auradsp_app/features/visualizer/lyrics/services/online_lyrics_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('kugou song_search_v2', () {
    test('解析 data.lists[].FileHash / Duration', () {
      final parsed = OnlineLyricsService.parseKugouSearch({
        'status': 1,
        'data': {
          'lists': [
            {'FileHash': 'B3A52A7A958BF0AED0EBFBA2E9A818B7', 'Duration': 269},
            {'FileHash': 'EB2CD30DD7258994F008E6DBDCE79024'},
          ],
        },
      });
      expect(parsed, isNotNull);
      expect(parsed!.hash, 'B3A52A7A958BF0AED0EBFBA2E9A818B7');
      expect(parsed.duration, '269');
    });

    test('旧 mobilecdn 的 data.info 形态不再被接受', () {
      expect(
        OnlineLyricsService.parseKugouSearch({
          'data': {
            'info': [
              {'hash': 'OLD'},
            ],
          },
        }),
        isNull,
      );
    });

    test('空列表 / 缺字段返回 null', () {
      expect(OnlineLyricsService.parseKugouSearch(null), isNull);
      expect(OnlineLyricsService.parseKugouSearch({'data': <String, dynamic>{}}),
          isNull);
      expect(
        OnlineLyricsService.parseKugouSearch({
          'data': {
            'lists': [
              {'Duration': 1},
            ],
          },
        }),
        isNull,
      );
    });
  });

  group('qq smartbox', () {
    test('解析 data.song.itemlist[].mid', () {
      expect(
        OnlineLyricsService.parseQqSmartboxMid({
          'code': 0,
          'data': {
            'song': {
              'itemlist': [
                {'name': '晴天', 'mid': '0039MnYb0qxYhV'},
              ],
            },
          },
        }),
        '0039MnYb0qxYhV',
      );
    });

    test('空结果返回 null', () {
      expect(OnlineLyricsService.parseQqSmartboxMid(null), isNull);
      expect(
        OnlineLyricsService.parseQqSmartboxMid({
          'data': {
            'song': {'itemlist': <dynamic>[]},
          },
        }),
        isNull,
      );
    });
  });
}
