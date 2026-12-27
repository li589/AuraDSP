/*
 * online_lyrics_service.dart — 在线同步歌词聚合检索（R6，2026-10-31）
 *
 * 支持多个后端，用户可在可视化高级面板中选择（默认 auto = 依次回退）：
 *   lrclib    LrcLib.net 开放库（国际曲库，exact-get + search 兜底）
 *   netease  网易云音乐公开检索/歌词接口（华语曲库）
 *   qq       QQ 音乐公开检索/歌词接口（华语曲库）
 *   kugou    酷狗音乐公开歌词检索/下载接口
 *
 * 只接受**带时间轴**的歌词（LrcParser 天然丢弃无时间戳行），避免逐行
 * 高亮错位；任何请求失败都留痕（swallow）并回退下一个源，绝不抛给 UI。
 * 测试可通过 preference 注入或子类覆写 fetchLyrics / fetchFromSource 完全离线。
 */
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show protected, visibleForTesting;

import '../../../../core/error_sink.dart';
import '../../../../core/visualizer_types.dart';
import '../models/lyric_models.dart';
import '../parsers/lrc_parser.dart';

/// 聚合在线歌词检索客户端
class OnlineLyricsService {
  OnlineLyricsService({this.preference = LyricsSource.auto});

  /// 当前用户选择的歌词来源（auto = [LyricsSource.autoOrder] 依次尝试）。
  LyricsSource preference;

  static final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4);

  static const String _ua =
      'AuraDSP-Lyrics-Client/1.0 (https://github.com/li589/AuraDSP)';

  /// 正缓存上限：长会话切歌时按 LRU 淘汰最久未用的歌词文档，
  /// 避免每个文档持有全部行文本导致内存单调增长（P2-8）。
  static const int _maxCacheEntries = 32;

  /// 负命中缓存上限：TTL 过期清理之外再兜一层容量上限，
  /// 防止大量无歌词曲目在 TTL 内把 Map 撑大。
  static const int _maxMissEntries = 128;

  final Map<String, LyricDocument> _cache = {};

  /// 负命中缓存：同一曲目在 TTL 内不再重复请求。
  /// 旧实现只缓存成功结果，某首歌没歌词时每次元数据抖动都会重新打网；
  /// 现在把「确实没有」也记住，避免 UI 反复进入 searching。
  final Map<String, DateTime> _missCache = {};
  static const Duration _missTtl = Duration(minutes: 3);

  /// 读取正缓存并刷新 LRU 顺序（Dart Map 保持插入序）。
  LyricDocument? _cacheLookup(String key) {
    final doc = _cache.remove(key);
    if (doc == null) return null;
    _cache[key] = doc;
    return doc;
  }

  /// 写入正缓存并淘汰最久未用条目。
  void _cacheStore(String key, LyricDocument doc) {
    _cache.remove(key);
    _cache[key] = doc;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// 负命中是否仍在 TTL 内；过期条目顺手移除。
  bool _isMissCached(String key, DateTime now) {
    final at = _missCache[key];
    if (at == null) return false;
    if (now.difference(at) >= _missTtl) {
      _missCache.remove(key);
      return false;
    }
    return true;
  }

  /// 记录负命中：先清过期条目，再按容量上限淘汰最旧记录。
  void _rememberMiss(String key, DateTime now) {
    _missCache.remove(key);
    _missCache[key] = now;
    _missCache.removeWhere((_, at) => now.difference(at) >= _missTtl);
    while (_missCache.length > _maxMissEntries) {
      _missCache.remove(_missCache.keys.first);
    }
  }

  /// auto 模式的单源预算（并发竞速）：弱网下每个源最多等 6s。
  /// 网易云/QQ/酷狗均为「检索 → 歌词」两次顺序请求，旧 3s 预算会在慢网
  /// 把本来能成功的源整套掐死（用户实测「经常加载不出来」）。
  static const Duration _sourceBudget = Duration(seconds: 6);

  /// auto 模式的总预算：并发竞速的最终兜底，防止异常源绕开单源预算。
  /// 须小于 MediaSyncService 的 8s 检索预算，给解析/回传留余量。
  static const Duration _totalBudget = Duration(seconds: 7);

  /// 切换来源后清空结果/负命中缓存，避免旧源的结论掩盖新源的真实检索。
  void clearCache() {
    _cache.clear();
    _missCache.clear();
  }

  /// APP2-136: 候选匹配评分。标题不符为负分（拒绝），
  /// 歌手/时长相符加分。
  @visibleForTesting
  static int candidateScore({
    required String track,
    required String artist,
    required String candTitle,
    String candArtist = '',
    int? candDurationSec,
    int? durationSec,
  }) {
    // 归一化：保留所有语言的**字母与数字**，剥离标点/空白。
    // 2026-12-12 修正（Codex review #46 P2）：原字符类
    //   [^a-z0-9\u4e00-\u9fff]
    // 只认 ASCII 与 CJK 统一汉字，把**假名 / 谚文 / 西里尔 / 阿拉伯文**
    // 等全部剥掉。当日文或韩文曲名归一化后变成空串时，下面的
    // `return 0` 会让评分器「不拒绝」——调用方按 >0 筛选就会接受
    // 搜索结果里的第一首，显示**别的歌**的歌词。
    // 改用 Unicode 属性类 \p{L}（任何语言的字母）与 \p{N}（数字）。
    String norm(String v) => v.toLowerCase().replaceAll(
          RegExp(r'[^\p{L}\p{N}]', unicode: true),
          '',
        );
    final t = norm(track);
    final ct = norm(candTitle);
    // 归一化后为空 = 无法比较。必须**明确拒绝**（-1），不能返回 0——
    // 0 会被调用方当作「可用但无加分」而接受。
    if (t.isEmpty || ct.isEmpty) return -1;
    var score = 0;
    if (ct == t) {
      score += 4;
    } else if (ct.contains(t) || t.contains(ct)) {
      score += 2;
    } else {
      return -1;
    }
    final a = norm(artist);
    final ca = norm(candArtist);
    if (a.isNotEmpty && ca.isNotEmpty) {
      if (ca == a || ca.contains(a) || a.contains(ca)) score += 2;
    }
    if (candDurationSec != null && durationSec != null && durationSec > 0) {
      final diff = (candDurationSec - durationSec).abs();
      if (diff <= 3) {
        score += 2;
      } else if (diff > 15) {
        score -= 2;
      }
    }
    return score;
  }

  /// 检索同步歌词（按 preference 分派；auto 模式依次回退）。
  /// [force] = 用户手动重试，跳过负命中缓存。
  /// [onTranslation] = auto 模式下先返回无译文结果后，带译文的源迟到时回调；
  /// 调用方据此原地升级当前歌词，不必让首屏歌词等待慢源。
  Future<LyricDocument?> fetchLyrics({
    required String trackName,
    required String artistName,
    Duration? duration,
    bool force = false,
    void Function(LyricDocument doc)? onTranslation,
  }) async {
    final cleanTrack = trackName.trim();
    final cleanArtist = artistName.trim();
    if (cleanTrack.isEmpty) return null;

    final queryKey =
        '${preference.id}|${cleanTrack.toLowerCase()}_${cleanArtist.toLowerCase()}|${duration?.inSeconds ?? 0}';
    final cached = _cacheLookup(queryKey);
    // APP2-136: 手动重试绕过正缓存，错歌词可刷新。
    if (cached != null && !force) return cached;
    if (!force && _isMissCached(queryKey, DateTime.now())) return null;

    final sources = preference == LyricsSource.auto
        ? LyricsSource.autoOrder
        : <LyricsSource>[preference];

    // auto 模式并发竞速：弱网下串行回退会逐个吃满超时（用户看到长时间
    // “加载歌词”）；并发后每个源最多 6s，任一源命中立即返回。
    //
    // 译文升级（2026-12-27 真机反馈）：LrcLib 最快但没有译文，若直接返回
    // 用户永远看不到翻译。首屏仍立即返回最快结果；带译文的源（网易云/QQ）
    // 迟到时覆盖缓存并通过 [onTranslation] 原地升级当前歌词。
    final completer = Completer<LyricDocument?>();
    var pending = sources.length;
    var initialTranslated = false;
    var upgraded = false;
    var callerDone = false;
    LyricDocument? pendingUpgrade;

    void settle(LyricDocument? doc) {
      pending--;
      if (doc != null && doc.isNotEmpty) {
        if (doc.hasTranslation) {
          _cacheStore(queryKey, doc);
          _missCache.remove(queryKey);
          if (!completer.isCompleted) {
            initialTranslated = true;
            completer.complete(doc);
            if (callerDone) {
              upgraded = true;
              onTranslation?.call(doc);
            }
          } else if (!initialTranslated && !upgraded) {
            if (callerDone) {
              upgraded = true;
              onTranslation?.call(doc);
            } else {
              pendingUpgrade = doc;
            }
          }
          return;
        }
        if (!completer.isCompleted) {
          _cacheStore(queryKey, doc);
          _missCache.remove(queryKey);
          completer.complete(doc);
        } else if (!initialTranslated && !upgraded) {
          // APP2-135: 总超时后迟到成功仍入正缓存，不记负命中。
          _cacheStore(queryKey, doc);
          _missCache.remove(queryKey);
        }
        return;
      }
      if (pending == 0 && !completer.isCompleted) completer.complete(null);
    }

    for (final source in sources) {
      fetchFromSource(source, cleanTrack, cleanArtist, duration)
          .timeout(_sourceBudget, onTimeout: () => null)
          .then(settle, onError: (e, st) {
        swallow(e, st);
        settle(null);
      });
    }

    final doc = await completer.future.timeout(
      _totalBudget,
      onTimeout: () {
        callerDone = true;
        return null;
      },
    );
    callerDone = true;
    if (pendingUpgrade != null && !initialTranslated && !upgraded) {
      upgraded = true;
      onTranslation?.call(pendingUpgrade!);
    }
    if (doc != null && doc.isNotEmpty) {
      _cacheStore(queryKey, doc);
      _missCache.remove(queryKey);
      return doc;
    }
    // 仍有源在途（总超时）时不记负命中，迟到结果由 settle 入缓存。
    if (pending == 0) _rememberMiss(queryKey, DateTime.now());
    return null;
  }

  /// 按来源分派实际网络检索。子类可覆写此方法在测试中完全离线，
  /// 同时复用 [fetchLyrics] 的缓存/LRU/负命中逻辑。
  @protected
  Future<LyricDocument?> fetchFromSource(
    LyricsSource source,
    String track,
    String artist,
    Duration? duration,
  ) =>
      switch (source) {
        LyricsSource.lrclib => _fetchFromLrcLib(track, artist, duration),
        LyricsSource.netease => _fetchFromNetEase(track, artist, duration),
        LyricsSource.qq => _fetchFromQqMusic(track, artist, duration),
        LyricsSource.kugou => _fetchFromKugou(track, artist, duration),
        LyricsSource.auto => Future<LyricDocument?>.value(null),
      };

  /* ---------------- 通用请求 ---------------- */

  /// 酷狗 song_search_v2 响应解析：取首条候选的 FileHash 与 Duration。
  @visibleForTesting
  static ({String hash, String? duration})? parseKugouSearch(
    Map<String, dynamic>? json, {
    String track = '',
    String artist = '',
    int? durationSec,
  }) {
    final lists = json?['data']?['lists'];
    if (lists is! List || lists.isEmpty) return null;
    Map? first;
    var bestScore = -2;
    for (final item in lists) {
      if (item is! Map) continue;
      final score = track.isEmpty
          ? 0
          : candidateScore(
              track: track,
              artist: artist,
              candTitle: '${item['SongName'] ?? item['FileName'] ?? ''}',
              candArtist: '${item['SingerName'] ?? ''}',
              candDurationSec: (item['Duration'] as num?)?.toInt(),
              durationSec: durationSec,
            );
      if (score > bestScore) {
        bestScore = score;
        first = item;
      }
    }
    if (first == null || bestScore < 0) return null;
    final hash = first['FileHash'];
    if (hash is! String || hash.isEmpty) return null;
    final duration = first['Duration'];
    return (hash: hash, duration: duration?.toString());
  }

  /// QQ 音乐 smartbox 联想检索响应解析：取首条歌曲的 mid。
  @visibleForTesting
  static String? parseQqSmartboxMid(Map<String, dynamic>? json,
      {String track = '', String artist = ''}) {
    final items = json?['data']?['song']?['itemlist'];
    if (items is! List || items.isEmpty) return null;
    Map? first;
    var bestScore = -2;
    for (final item in items) {
      if (item is! Map) continue;
      final score = track.isEmpty
          ? 0
          : candidateScore(
              track: track,
              artist: artist,
              candTitle: '${item['name'] ?? ''}',
              candArtist: '${item['singer'] ?? ''}',
            );
      if (score > bestScore) {
        bestScore = score;
        first = item;
      }
    }
    if (first == null || bestScore < 0) return null;
    final mid = first['mid'];
    return (mid is String && mid.isNotEmpty) ? mid : null;
  }

  static const int _maxBodyBytes = 1024 * 1024;

  /// APP2-135: 响应体字节上限，超限/超时中止请求。
  Future<String?> _readBodyCapped(
      HttpClientRequest req, HttpClientResponse resp, Duration timeout) async {
    final chunks = <int>[];
    try {
      await for (final chunk in resp.timeout(timeout)) {
        chunks.addAll(chunk);
        if (chunks.length > _maxBodyBytes) {
          req.abort();
          return null;
        }
      }
    } catch (e, st) {
      swallow(e, st);
      req.abort();
      return null;
    }
    return utf8.decode(chunks);
  }

  Future<Map<String, dynamic>?> _getJson(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    try {
      final req = await _client.getUrl(uri).timeout(timeout);
      req.headers.set('User-Agent', headers?['user-agent'] ?? _ua);
      headers?.forEach((k, v) {
        if (k != 'user-agent') req.headers.set(k, v);
      });
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        // 未消费的响应体可能阻塞连接回收；弱网下必须主动排空并限时。
        await resp.drain<void>().timeout(timeout, onTimeout: () {});
        return null;
      }
      final body = await _readBodyCapped(req, resp, timeout);
      if (body == null) return null;
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }

  /* ---------------- LrcLib ---------------- */

  Future<LyricDocument?> _fetchFromLrcLib(
    String trackName,
    String artistName,
    Duration? duration,
  ) async {
    final baseHeaders = {
      'user-agent': _ua,
    };

    // 1. 精确匹配（曲名 + 歌手 + 时长）
    final getUri = Uri.https('lrclib.net', '/api/get', {
      'track_name': trackName,
      if (artistName.isNotEmpty) 'artist_name': artistName,
      if (duration != null && duration.inSeconds > 0)
        'duration': duration.inSeconds.toString(),
    });
    final exact = await _getJson(getUri, headers: baseHeaders);
    final exactLrc = exact?['syncedLyrics'] as String?;
    if (exactLrc != null && exactLrc.trim().isNotEmpty) {
      return LrcParser.parse(exactLrc);
    }

    // 2. 模糊搜索兜底（精确匹配失败时取第一条带时间轴的候选）
    //    注意 /api/search 返回 JSON 数组，故走 _getJsonList。
    final searchUri = Uri.https('lrclib.net', '/api/search', {
      'track_name': trackName,
      if (artistName.isNotEmpty) 'artist_name': artistName,
    });
    final list = await _getJsonList(searchUri, headers: baseHeaders);
    if (list != null) {
      Map? best;
      var bestScore = -1;
      for (final item in list) {
        if (item is! Map) continue;
        final lrc = item['syncedLyrics'] as String?;
        if (lrc == null || lrc.trim().isEmpty) continue;
        final score = candidateScore(
          track: trackName,
          artist: artistName,
          candTitle: '${item['trackName'] ?? ''}',
          candArtist: '${item['artistName'] ?? ''}',
          candDurationSec: (item['duration'] as num?)?.toInt(),
          durationSec: duration?.inSeconds,
        );
        if (score > bestScore) {
          bestScore = score;
          best = item;
        }
      }
      if (best != null && bestScore >= 0) {
        final doc = LrcParser.parse(best['syncedLyrics'] as String);
        if (doc.isNotEmpty) return doc;
      }
    }
    return null;
  }

  Future<List<dynamic>?> _getJsonList(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    try {
      final req = await _client.getUrl(uri).timeout(timeout);
      req.headers.set('User-Agent', headers?['user-agent'] ?? _ua);
      headers?.forEach((k, v) {
        if (k != 'user-agent') req.headers.set(k, v);
      });
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        // 未消费的响应体可能阻塞连接回收；弱网下必须主动排空并限时。
        await resp.drain<void>().timeout(timeout, onTimeout: () {});
        return null;
      }
      final body = await _readBodyCapped(req, resp, timeout);
      if (body == null) return null;
      final decoded = jsonDecode(body);
      return decoded is List ? decoded : null;
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }

  /* ---------------- 网易云音乐 ---------------- */

  Future<LyricDocument?> _fetchFromNetEase(
    String trackName,
    String artistName,
    Duration? duration,
  ) async {
    final keyword = artistName.isNotEmpty ? '$trackName $artistName' : trackName;
    final headers = {
      'user-agent': 'Mozilla/5.0',
      'referer': 'https://music.163.com/',
      'cookie': 'os=pc; appver=2.0.3',
    };

    // 2026-12-27 实测：/api/search/get/web 已改为返回加密串（result 为 hex），
    // 解析不到 songs 导致网易云源整体失效、译文永远取不到；旧接口仍返回明文。
    final search = await _getJson(
      Uri.https('music.163.com', '/api/search/get', {
        's': keyword,
        'type': '1',
        'offset': '0',
        'total': 'true',
        'limit': '3',
      }),
      headers: headers,
    );
    final songs = search?['result']?['songs'] as List<dynamic>?;
    if (songs == null || songs.isEmpty) return null;
    Map? first;
    var bestScore = -1;
    for (final song in songs) {
      if (song is! Map) continue;
      final artists = song['artists'];
      final candArtist = artists is List && artists.isNotEmpty
          ? '${(artists.first as Map?)?['name'] ?? ''}'
          : '';
      final score = candidateScore(
        track: trackName,
        artist: artistName,
        candTitle: '${song['name'] ?? ''}',
        candArtist: candArtist,
        candDurationSec: ((song['duration'] as num?)?.toInt() ?? 0) ~/ 1000,
        durationSec: duration?.inSeconds,
      );
      if (score > bestScore) {
        bestScore = score;
        first = song;
      }
    }
    if (first == null || bestScore < 0) return null;
    final id = first['id'];
    if (id == null) return null;

    final lyric = await _getJson(
      Uri.https('music.163.com', '/api/song/lyric', {
        'id': '$id',
        'lv': '1',
        'kv': '1',
        'tv': '-1',
      }),
      headers: headers,
    );
    final rawLrc = lyric?['lrc']?['lyric'] as String?;
    if (rawLrc == null || rawLrc.trim().isEmpty) return null;
    final rawTrans = lyric?['tlyric']?['lyric'] as String?;
    return LrcParser.parse(
      rawLrc,
      translationContent:
          (rawTrans != null && rawTrans.trim().isNotEmpty) ? rawTrans : null,
    );
  }

  /* ---------------- QQ 音乐 ---------------- */

  Future<LyricDocument?> _fetchFromQqMusic(
    String trackName,
    String artistName,
    Duration? duration,
  ) async {
    final keyword = artistName.isNotEmpty ? '$trackName $artistName' : trackName;
    final headers = {
      'user-agent': 'Mozilla/5.0',
      'referer': 'https://y.qq.com',
    };

    // 2026-12 实测：旧接口 /soso/fcgi-bin/client_search_cp 恒返 500，
    // smartbox 联想检索仍可用（返回 song.itemlist[].mid）。
    final search = await _getJson(
      Uri.https('c.y.qq.com', '/splcloud/fcgi-bin/smartbox_new.fcg', {
        'key': keyword,
        'format': 'json',
      }),
      headers: headers,
    );
    final songMid = parseQqSmartboxMid(search, track: trackName, artist: artistName);
    if (songMid == null) return null;

    final lyric = await _getJson(
      Uri.https('c.y.qq.com', '/lyric/fcgi-bin/fcg_query_lyric_new.fcg', {
        'songmid': songMid,
        'format': 'json',
        'nobase64': '1',
      }),
      headers: headers,
    );
    final rawLrc = lyric?['lyric'] as String?;
    if (rawLrc == null || rawLrc.trim().isEmpty) return null;
    final rawTrans = lyric?['trans'] as String?;
    return LrcParser.parse(
      rawLrc,
      translationContent:
          (rawTrans != null && rawTrans.trim().isNotEmpty) ? rawTrans : null,
    );
  }

  /* ---------------- 酷狗音乐 ---------------- */

  Future<LyricDocument?> _fetchFromKugou(
    String trackName,
    String artistName,
    Duration? duration,
  ) async {
    final keyword = artistName.isNotEmpty ? '$trackName $artistName' : trackName;
    final headers = {
      'user-agent': 'Mozilla/5.0',
      'referer': 'https://www.kugou.com/',
    };

    // 1. 歌曲检索 → hash / 时长。
    // 2026-12 实测：旧 mobilecdn.kugou.com 的 TLS 证书主机名不匹配
    //（HandshakeException CERTIFICATE_VERIFY_FAILED），歌名义无反斜杠；
    // songsearch.kugou.com/song_search_v2 证书正常且返回同构结果。
    final search = await _getJson(
      Uri.https('songsearch.kugou.com', '/song_search_v2', {
        'keyword': keyword,
        'page': '1',
        'pagesize': '3',
        'platform': 'WebFilter',
        'userid': '-1',
        'clientver': '2000',
        'iscorrection': '1',
        'privilege_filter': '0',
      }),
      headers: headers,
    );
    final parsed = parseKugouSearch(search, track: trackName, artist: artistName, durationSec: duration?.inSeconds);
    if (parsed == null) return null;
    final hash = parsed.hash;
    final kugouDuration = parsed.duration;
    if (hash.isEmpty) return null;

    // 2. 歌词候选（返回 id + accesskey）
    final candidate = await _getJson(
      Uri.https('krcs.kugou.com', '/search', {
        'ver': '1',
        'man': 'yes',
        'client': 'mobi',
        'keyword': keyword,
        'duration': ?kugouDuration,
        'hash': hash,
      }),
      headers: headers,
    );
    final candidates = candidate?['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return null;
    final best = candidates.first;
    if (best is! Map) return null;
    final id = best['id'];
    final accessKey = best['accesskey'] as String?;
    if (id == null || accessKey == null || accessKey.isEmpty) return null;

    // 3. 下载歌词（base64 编码的 LRC 文本）
    final download = await _getJson(
      Uri.https('lyrics.kugou.com', '/download', {
        'ver': '1',
        'client': 'pc',
        'id': '$id',
        'accesskey': accessKey,
        'fmt': 'lrc',
        'charset': 'utf8',
      }),
      headers: headers,
    );
    final content = download?['content'] as String?;
    if (content == null || content.isEmpty) return null;
    try {
      final decoded = utf8.decode(base64.decode(content));
      final doc = LrcParser.parse(decoded);
      if (doc.isNotEmpty) return doc;
    } catch (e, st) {
      swallow(e, st);
    }
    return null;
  }
}
