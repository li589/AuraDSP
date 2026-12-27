// lyrics_translation_test.dart — 歌词翻译显示回归（2026-12-27 用户反馈：
// 歌词不显示翻译）。覆盖空译文骨架过滤、auto 并发竞速的译文迟到升级、
// MediaSyncService 原地升级与 LyricView 渲染。
import 'dart:async';

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/visualizer_types.dart';
import 'package:auradsp_app/features/visualizer/lyrics/models/lyric_models.dart';
import 'package:auradsp_app/features/visualizer/lyrics/parsers/lrc_parser.dart';
import 'package:auradsp_app/features/visualizer/lyrics/services/media_sync_service.dart';
import 'package:auradsp_app/features/visualizer/lyrics/services/online_lyrics_service.dart';
import 'package:auradsp_app/features/visualizer/lyrics/views/lyric_view.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _until(bool Function() cond, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待超时：$what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _RaceLyricsService extends OnlineLyricsService {
  _RaceLyricsService() : super(preference: LyricsSource.auto);

  final Map<LyricsSource, Completer<LyricDocument?>> pending = {
    for (final s in LyricsSource.autoOrder) s: Completer<LyricDocument?>(),
  };

  @override
  Future<LyricDocument?> fetchFromSource(
    LyricsSource source,
    String track,
    String artist,
    Duration? duration,
  ) =>
      pending[source]!.future;
}

class _UpgradeOnlineLyricsService extends OnlineLyricsService {
  final Completer<LyricDocument> upgrade = Completer<LyricDocument>();

  @override
  Future<LyricDocument?> fetchLyrics({
    required String trackName,
    required String artistName,
    Duration? duration,
    bool force = false,
    void Function(LyricDocument doc)? onTranslation,
  }) async {
    final fallback = LrcParser.parse('[00:01.00]Original');
    Future<void>.microtask(() async {
      final up = await upgrade.future;
      onTranslation?.call(up);
    });
    return fallback;
  }
}

void main() {
  group('LrcParser 译文', () {
    test('空译文骨架行不参与匹配，也不产生空译文', () {
      final doc = LrcParser.parse(
        '[00:01.00]Hello\n[00:02.00]World',
        translationContent: '[00:01.00]\n[00:02.00]世界',
      );
      expect(doc.lines[0].translation, isNull);
      expect(doc.lines[0].hasTranslation, isFalse);
      expect(doc.lines[1].translation, '世界');
      expect(doc.lines[1].hasTranslation, isTrue);
      expect(doc.hasTranslation, isTrue);
    });

    test('全空译文文档不标记 hasTranslation', () {
      final doc = LrcParser.parse(
        '[00:01.00]Hello',
        translationContent: '[00:01.00]\n[00:02.00]   ',
      );
      expect(doc.lines.single.translation, isNull);
      expect(doc.hasTranslation, isFalse);
    });
  });

  group('OnlineLyricsService auto 译文升级', () {
    test('先返回无译文结果，带译文源迟到时回调并覆盖缓存', () async {
      final service = _RaceLyricsService();
      final upgrade = Completer<LyricDocument>();
      final future = service.fetchLyrics(
        trackName: 'Lemon',
        artistName: 'Artist',
        onTranslation: (d) {
          if (!upgrade.isCompleted) upgrade.complete(d);
        },
      );

      service.pending[LyricsSource.lrclib]!.complete(
        LrcParser.parse('[00:01.00]Original'),
      );
      final first = await future;
      expect(first, isNotNull);
      expect(first!.hasTranslation, isFalse);

      service.pending[LyricsSource.qq]!.complete(null);
      service.pending[LyricsSource.kugou]!.complete(null);
      service.pending[LyricsSource.netease]!.complete(
        LrcParser.parse(
          '[00:01.00]Original',
          translationContent: '[00:01.00]译文',
        ),
      );

      final upgraded = await upgrade.future;
      expect(upgraded.hasTranslation, isTrue);
      expect(upgraded.lines.single.translation, '译文');

      final cached = await service.fetchLyrics(
        trackName: 'Lemon',
        artistName: 'Artist',
      );
      expect(cached!.hasTranslation, isTrue);
      expect(cached.lines.single.translation, '译文');
    });

    test('带译文结果先到则直接返回，不再触发升级回调', () async {
      final service = _RaceLyricsService();
      var upgraded = false;
      final future = service.fetchLyrics(
        trackName: 'Lemon',
        artistName: 'Artist',
        onTranslation: (_) => upgraded = true,
      );

      service.pending[LyricsSource.netease]!.complete(
        LrcParser.parse(
          '[00:01.00]Original',
          translationContent: '[00:01.00]译文',
        ),
      );
      final doc = await future;
      expect(doc!.hasTranslation, isTrue);

      service.pending[LyricsSource.lrclib]!.complete(
        LrcParser.parse('[00:01.00]Original'),
      );
      service.pending[LyricsSource.qq]!.complete(null);
      service.pending[LyricsSource.kugou]!.complete(null);
      await Future<void>.delayed(Duration.zero);
      expect(upgraded, isFalse);
    });
  });

  test('MediaSyncService 收到迟到译文后原地升级当前歌词', () async {
    final online = _UpgradeOnlineLyricsService();
    final service = MediaSyncService(
      provider: MockMediaSessionProvider(),
      onlineService: online,
      hasSystemMediaSession: true,
    );
    addTearDown(service.dispose);

    await service.updateTrack(
      const MediaTrackMetadata(
        title: 'Song',
        artist: 'Artist',
        isPlaying: true,
      ),
    );
    expect(service.currentLyrics.value.hasTranslation, isFalse);

    online.upgrade.complete(
      LrcParser.parse(
        '[00:01.00]Original',
        translationContent: '[00:01.00]译文',
      ),
    );
    await _until(
      () => service.currentLyrics.value.hasTranslation,
      '迟到译文应升级当前歌词',
    );
    expect(service.currentLyrics.value.lines.single.translation, '译文');
    expect(service.lyricsState.value, LyricsSyncState.ready);
  });

  testWidgets('LyricView 显示非空译文，空译文不渲染占位', (tester) async {
    final doc = LrcParser.parse(
      '[00:01.00]Hello\n[00:02.00]World',
      translationContent: '[00:01.00]你好\n[00:02.00]',
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        home: Scaffold(
          body: LyricView(
            document: doc,
            activeIndex: 0,
            showTranslation: true,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('你好'), findsOneWidget);
    expect(find.text('World'), findsOneWidget);
    expect(find.text(''), findsNothing);
  });
}
