import 'dart:async';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/gestures.dart' show PointerScrollEvent;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/features/visualizer/lyrics/models/lyric_models.dart';
import 'package:auradsp_app/features/visualizer/lyrics/parsers/lrc_parser.dart';
import 'package:auradsp_app/features/visualizer/lyrics/services/media_sync_service.dart';
import 'package:auradsp_app/features/visualizer/lyrics/services/online_lyrics_service.dart';
import 'package:auradsp_app/features/visualizer/lyrics/views/lyric_view.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/ui_helpers.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_types.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_stage.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_hud.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';

/// 条件轮询等待（TST2-51）：固定 sleep 在负载下假红、且下界断言
/// 假绿。轮询到条件成立为止，超时 fail 判红。
Future<void> _until(bool Function() cond, String what,
    {Duration timeout = const Duration(seconds: 5)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待超时（${timeout.inSeconds}s）：$what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// 离线歌词源：单元测试不得触网，检索结果完全由用例注入
class _FakeOnlineLyricsService extends OnlineLyricsService {
  final LyricDocument? document;

  _FakeOnlineLyricsService([this.document]);

  @override
  Future<LyricDocument?> fetchLyrics({
    required String trackName,
    required String artistName,
    Duration? duration,
    bool force = false,
    void Function(LyricDocument doc)? onTranslation,
  }) async => document;
}

/// 可手动控制完成时机的歌词源：用于验证慢速检索不会被同曲轮询作废
class _DeferredOnlineLyricsService extends OnlineLyricsService {
  final Completer<LyricDocument?> completer = Completer<LyricDocument?>();
  int calls = 0;

  @override
  Future<LyricDocument?> fetchLyrics({
    required String trackName,
    required String artistName,
    Duration? duration,
    bool force = false,
    void Function(LyricDocument doc)? onTranslation,
  }) {
    calls++;
    return completer.future;
  }
}

/// 计数用离线源：验证换源后立即重试
class _CountingOnlineLyricsService extends OnlineLyricsService {
  int calls = 0;
  bool? lastForce;

  @override
  Future<LyricDocument?> fetchLyrics({
    required String trackName,
    required String artistName,
    Duration? duration,
    bool force = false,
    void Function(LyricDocument doc)? onTranslation,
  }) async {
    calls++;
    lastForce = force;
    return null;
  }
}

/// 可注入曲目文档的离线源：走真实 fetchLyrics 缓存/LRU 路径，
/// 仅覆写 fetchFromSource 避免触网。
class _MapOnlineLyricsService extends OnlineLyricsService {
  _MapOnlineLyricsService(this.docs) : super(preference: LyricsSource.lrclib);

  final Map<String, LyricDocument> docs;
  final List<String> calls = [];

  @override
  Future<LyricDocument?> fetchFromSource(
    LyricsSource source,
    String track,
    String artist,
    Duration? duration,
  ) async {
    calls.add(track);
    return docs[track];
  }
}

/// 永不返回的歌词源：验证弱网/挂起时检索预算能收敛 UI 状态
class _HangingOnlineLyricsService extends OnlineLyricsService {
  final Completer<LyricDocument?> never = Completer<LyricDocument?>();
  int calls = 0;

  @override
  Future<LyricDocument?> fetchLyrics({
    required String trackName,
    required String artistName,
    Duration? duration,
    bool force = false,
    void Function(LyricDocument doc)? onTranslation,
  }) {
    calls++;
    return never.future;
  }
}

void main() {
  group('LrcParser Tests', () {
    const sampleLrc = '''
[ti:Aura Symphony]
[ar:AuraDSP Ensemble]
[al:Spatial Dimensions]
[offset:100]
[00:02.00]First intro melody begins
[00:05.50]Second verse echoing in stereo
[00:10.00]Chorus rising high above the clouds
''';

    const sampleTranslation = '''
[00:02.00]第一段前奏旋律响起
[00:05.50]第二段主歌在立体声中回荡
[00:10.00]副歌穿透云层高亢升起
''';

    test('Parses metadata tags and standard timestamp lines', () {
      final doc = LrcParser.parse(sampleLrc);

      expect(doc.title, 'Aura Symphony');
      expect(doc.artist, 'AuraDSP Ensemble');
      expect(doc.album, 'Spatial Dimensions');
      expect(doc.offset, const Duration(milliseconds: 100));
      expect(doc.lines.length, 3);

      expect(doc.lines[0].startTime, const Duration(seconds: 2));
      expect(doc.lines[0].text, 'First intro melody begins');
      expect(
        doc.lines[1].startTime,
        const Duration(seconds: 5, milliseconds: 500),
      );
      expect(doc.lines[2].startTime, const Duration(seconds: 10));
    });

    test('Merges bilingual translation lines accurately', () {
      final doc = LrcParser.parse(
        sampleLrc,
        translationContent: sampleTranslation,
      );

      expect(doc.lines[0].translation, '第一段前奏旋律响起');
      expect(doc.lines[1].translation, '第二段主歌在立体声中回荡');
      expect(doc.lines[2].translation, '副歌穿透云层高亢升起');
    });

    test('Binary search findLineIndex', () {
      final doc = LrcParser.parse(sampleLrc);

      // Before first line
      expect(doc.findLineIndex(const Duration(seconds: 1)), 0);
      // During second line
      expect(doc.findLineIndex(const Duration(seconds: 7)), 1);
      // During chorus
      expect(doc.findLineIndex(const Duration(seconds: 12)), 2);
    });

    test('Parses syllable-level enhanced karaoke tags', () {
      const karaokeLrc = '''
[00:01.00]<00:01.00>Au<00:01.30>ra<00:01.60>DSP<00:02.00>
''';
      final doc = LrcParser.parse(karaokeLrc);
      expect(doc.lines.length, 1);
      final line = doc.lines.first;
      expect(line.isKaraoke, isTrue);
      expect(line.syllables!.length, 3);
      expect(line.syllables![0].text, 'Au');
      expect(line.syllables![1].text, 'ra');
      expect(line.syllables![2].text, 'DSP');
    });
  });

  group('MediaSyncService Tests', () {
    test('同曲元数据抖动 / 短暂 empty 不重复检索（2026-11-01 回归）', () async {
      final online = _CountingOnlineLyricsService();
      final service = MediaSyncService(
        provider: MockMediaSessionProvider(),
        onlineService: online,
        hasSystemMediaSession: true,
      );
      const track = MediaTrackMetadata(
        title: 'Song',
        artist: 'Artist',
        isPlaying: true,
        position: Duration(seconds: 1),
        duration: Duration(minutes: 3),
      );

      await service.updateTrack(track);
      expect(online.calls, 1);

      // 同一首歌：大小写/首尾空白抖动不得触发第二次检索
      await service.updateTrack(
        track.copyWith(title: '  SONG  ', artist: ' artist '),
      );
      expect(online.calls, 1);

      // 播放器短暂返回 empty：宽限期内保留当前曲目与歌词
      await service.updateTrack(MediaTrackMetadata.empty);
      expect(service.currentTrack.value.hasContent, isTrue);
      expect(online.calls, 1);

      // empty 恢复为同一首歌：仍不得重复检索
      await service.updateTrack(track);
      expect(online.calls, 1);

      // 手动重试必须绕过负命中缓存
      await service.retryLyrics();
      expect(online.calls, 2);
      expect(online.lastForce, isTrue);

      service.dispose();
    });

    test('检索挂起时按预算收敛为 notFound，不永久 searching', () async {
      final online = _HangingOnlineLyricsService();
      final service = MediaSyncService(
        provider: MockMediaSessionProvider(),
        onlineService: online,
        hasSystemMediaSession: true,
        searchBudget: const Duration(milliseconds: 50),
      );
      const track = MediaTrackMetadata(
        title: 'Slow Network',
        artist: 'Artist',
        isPlaying: true,
      );

      await service.updateTrack(track);
      expect(online.calls, 1);
      expect(service.lyricsState.value, LyricsSyncState.notFound);

      service.dispose();
    });

    test('Track and playback state updates', () async {
      final service = MediaSyncService(
        provider: MockMediaSessionProvider(),
        onlineService: _FakeOnlineLyricsService(),
      );

      const track = MediaTrackMetadata(
        title: 'Cyberpulse',
        artist: 'Neon Wave',
        duration: Duration(minutes: 3, seconds: 30),
        position: Duration(seconds: 15),
        isPlaying: true,
      );

      service.updatePlaybackState(
        position: const Duration(seconds: 15),
        isPlaying: true,
      );
      await service.updateTrack(track);

      final doc = LrcParser.parse('''
[00:10.00]Line 1
[00:20.00]Line 2
''');
      service.loadLyricDocument(doc);

      expect(service.currentLyrics.value.lines.length, 2);
      expect(service.activeLineIndex.value, 0);

      service.dispose();
    });

    test(
      'AutoSync with MockMediaSessionProvider emits track and updates lyrics',
      () async {
        final doc = LrcParser.parse('''
[00:00.00]First line
[00:03.00]Second line
''');
        final mockProvider = MockMediaSessionProvider();
        final service = MediaSyncService(
          provider: mockProvider,
          onlineService: _FakeOnlineLyricsService(doc),
        );
        service.startAutoSync();

        mockProvider.emitTrack(
          const MediaTrackMetadata(
            title: 'Song',
            artist: 'Artist',
            position: Duration(seconds: 4),
            isPlaying: true,
          ),
        );

        await _until(
          () => service.activeLineIndex.value == 1,
          'position=4s 应精确落到第二行（index 1）',
        );
        expect(service.currentTrack.value.title, 'Song');
        expect(service.currentLyrics.value.lines.length, 2);

        service.dispose();
      },
    );

    test(
      'Single-track loop rewind re-anchors instead of being swallowed',
      () async {
        final doc = LrcParser.parse('''
[00:00.00]Intro
[00:01.00]Verse 1
[00:02.00]Verse 2
''');
        final mockProvider = MockMediaSessionProvider();
        final service = MediaSyncService(
          provider: mockProvider,
          onlineService: _FakeOnlineLyricsService(doc),
        );
        service.startAutoSync();

        // 曲末：最后一行亮起
        mockProvider.emitTrack(
          const MediaTrackMetadata(
            title: 'Loop Song',
            artist: 'Artist',
            position: Duration(seconds: 3),
            isPlaying: true,
          ),
        );
        await _until(
          () => service.activeLineIndex.value == 2,
          'position=3s 应精确落到末行（index 2）',
        );

        // 部分播放器在循环切换瞬间短暂上报 paused
        mockProvider.emitTrack(
          const MediaTrackMetadata(
            title: 'Loop Song',
            artist: 'Artist',
            position: Duration(seconds: 3),
            isPlaying: false,
          ),
        );
        // paused 快照被消费后行指针仍停在末行（不前进不回退）。
        await _until(
          () => service.currentTrack.value.isPlaying == false,
          'paused 快照应被消费',
        );
        expect(service.activeLineIndex.value, 2);

        // 回绕：position 跳回曲首。旧实现恢复分支取 max(position, estimated)
        // 会把回绕吞掉，单调时钟停在曲末，歌词钉在最后一行。
        mockProvider.emitTrack(
          const MediaTrackMetadata(
            title: 'Loop Song',
            artist: 'Artist',
            position: Duration.zero,
            isPlaying: true,
          ),
        );
        await _until(
          () => service.activeLineIndex.value == 0,
          'loop rewind to 0 must re-anchor the clock',
        );

        mockProvider.emitTrack(
          const MediaTrackMetadata(
            title: 'Loop Song',
            artist: 'Artist',
            position: Duration(seconds: 1),
            isPlaying: true,
          ),
        );
        // 行指针由 50ms ticker 刷新：轮询到精确行号，超时判红。
        await _until(
          () => service.activeLineIndex.value == 1,
          'position=1s 应精确落到 index 1',
        );

        service.dispose();
      },
    );

    test(
      'VIZ-6: resume with small snapshot lag must not count pause time',
      () async {
        final service = MediaSyncService(
          provider: MockMediaSessionProvider(),
          onlineService: _CountingOnlineLyricsService(),
          hasSystemMediaSession: true,
        );
        MediaTrackMetadata snap({required bool playing, required double sec}) =>
            MediaTrackMetadata(
              title: 'Song',
              artist: 'Artist',
              isPlaying: playing,
              position: Duration(milliseconds: (sec * 1000).round()),
              duration: const Duration(minutes: 3),
            );

        await service.updateTrack(snap(playing: true, sec: 10));
        await service.updateTrack(snap(playing: false, sec: 10));
        // 暂停期快照稀疏：1.2s 内无新快照到达。此等待是被测的
        // 「暂停时长」本身（模拟流逝时间），不是等条件，不能轮询替代。
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        // 恢复播放，SMTC 快照小幅滞后（9.6 < 单调估计 10.0）。
        await service.updateTrack(snap(playing: true, sec: 9.6));
        await _until(
          () => service.currentTrack.value.isPlaying,
          '恢复播放快照应被消费',
        );
        // 显示位置应留在单调估计附近（≈10.0），不得把暂停的 1.2s
        // 整段计入播放进度（≈11.2）。
        final shown = service.displayPosition;
        expect(
          shown,
          lessThan(const Duration(milliseconds: 10600)),
          reason: 'pause duration leaked into playback position: $shown',
        );
        expect(shown, greaterThan(const Duration(milliseconds: 9400)));
        service.dispose();
      },
    );

    test('SMTC zero-timeline protection preserves clock progression for NetEase CloudMusic', () async {
      final doc = LrcParser.parse('''
[00:00.00]Intro
[00:01.00]Verse 1
[00:02.00]Verse 2
''');
      final mockProvider = MockMediaSessionProvider();
      final service = MediaSyncService(
        provider: mockProvider,
        onlineService: _FakeOnlineLyricsService(doc),
      );
      service.startAutoSync();

      // 1. Initial track arrival with position 0
      mockProvider.emitTrack(
        const MediaTrackMetadata(
          title: 'NetEase Song',
          artist: 'Artist',
          position: Duration.zero,
          isPlaying: true,
        ),
      );

      await _until(
        () => service.currentLyrics.value.lines.length == 3,
        '歌词应已加载',
      );
      expect(service.activeLineIndex.value, 0);

      // 2. Simulate subsequent NetEase SMTC poll still reporting position 0 while song is playing.
      // Clock must continue to advance, not get reset to zero!
      // 轮询到精确的第二行（旧版固定等 1.1s 后只断言 >=1，
      // 跳到末行也绿）；首次到达必须是 index 1。
      await _until(
        () => service.activeLineIndex.value >= 1,
        '单调时钟应推进到第二行',
      );
      expect(service.activeLineIndex.value, 1,
          reason: '首次推进必须精确落到 index 1，不得跳行');
      mockProvider.emitTrack(
        const MediaTrackMetadata(
          title: 'NetEase Song',
          artist: 'Artist',
          position: Duration.zero,
          isPlaying: true,
        ),
      );

      // position=0 的陈旧轮询不得把行指针打回曲首：采样观察一个
      // ticker 周期以上，行号恒为 1（下一行在 2s 处，未到）。
      final observeUntil =
          DateTime.now().add(const Duration(milliseconds: 150));
      while (DateTime.now().isBefore(observeUntil)) {
        expect(service.activeLineIndex.value, 1,
            reason: '零时间轴轮询不得重置单调时钟');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      service.dispose();
    });

    test(
      'Same-track polling does not discard slow online lyric results',
      () async {
        final provider = MockMediaSessionProvider();
        final online = _DeferredOnlineLyricsService();
        final service = MediaSyncService(
          provider: provider,
          onlineService: online,
        );

        const track = MediaTrackMetadata(
          title: 'Slow Song',
          artist: 'Artist',
          position: Duration(seconds: 5),
          isPlaying: true,
        );

        final first = service.updateTrack(track);
        // 模拟 SMTC 每秒轮询再次上报同一曲目（真实场景下会导致慢速检索被作废）
        final second = service.updateTrack(
          track.copyWith(position: const Duration(seconds: 6)),
        );
        expect(service.lyricsState.value, LyricsSyncState.searching);
        expect(online.calls, 1);

        online.completer.complete(
          LrcParser.parse('''
[00:00.00]First line
[00:05.00]Second line
'''),
        );
        await first;
        await second;

        expect(service.currentLyrics.value.lines.length, 2);
        expect(service.lyricsState.value, LyricsSyncState.ready);
        expect(service.activeLineIndex.value, greaterThanOrEqualTo(0));

        service.dispose();
      },
    );

    test(
      'Exposes no-media and not-found states for visible UI feedback',
      () async {
        final service = MediaSyncService(
          provider: MockMediaSessionProvider(),
          onlineService: _FakeOnlineLyricsService(),
        );

        expect(service.lyricsState.value, LyricsSyncState.idle);

        await service.updateTrack(MediaTrackMetadata.empty);
        expect(service.lyricsState.value, LyricsSyncState.noMedia);

        await service.updateTrack(
          const MediaTrackMetadata(
            title: 'Unknown Track',
            artist: 'Nobody',
            isPlaying: true,
          ),
        );
        expect(service.lyricsState.value, LyricsSyncState.notFound);
        expect(service.currentLyrics.value.isEmpty, isTrue);

        service.dispose();
      },
    );

    test('Stale SMTC snapshot never rewinds the active lyric line', () async {
      final doc = LrcParser.parse('''
[00:00.00]A
[00:01.00]B
[00:02.00]C
''');
      final provider = MockMediaSessionProvider();
      final service = MediaSyncService(
        provider: provider,
        onlineService: _FakeOnlineLyricsService(doc),
      );
      service.startAutoSync();

      const track = MediaTrackMetadata(
        title: 'Poller',
        artist: 'Artist',
        position: Duration.zero,
        isPlaying: true,
      );
      provider.emitTrack(track);
      await _until(
        () => service.activeLineIndex.value >= 1,
        '播放推进到第二行',
      );
      expect(service.activeLineIndex.value, 1,
          reason: '首次推进必须精确落到 index 1');

      // 同曲轮询上报一个明显滞后的位置（快照滞后约 1s），不得让行指针回退
      provider.emitTrack(
        track.copyWith(position: const Duration(milliseconds: 200)),
      );
      // 采样观察：行号不得跌回 0，且最终精确推进到末行 index 2。
      await _until(
        () {
          expect(service.activeLineIndex.value, greaterThanOrEqualTo(1),
              reason: '陈旧快照不得让行指针回退');
          return service.activeLineIndex.value == 2;
        },
        '行指针应继续精确推进到末行 index 2',
      );

      service.dispose();
    });

    test('Calibrating a line survives subsequent same-track polls', () async {
      final doc = LrcParser.parse('''
[00:00.00]Zero
[00:10.00]Ten
[00:20.00]Twenty
''');
      final service = MediaSyncService(
        provider: MockMediaSessionProvider(),
        onlineService: _FakeOnlineLyricsService(doc),
      );

      const track = MediaTrackMetadata(
        title: 'Manual',
        artist: 'Artist',
        position: Duration(seconds: 5),
        isPlaying: true,
      );
      await service.updateTrack(track);
      service.loadLyricDocument(doc);
      expect(service.activeLineIndex.value, 0);

      service.calibrateToLine(2);
      expect(service.activeLineIndex.value, 2);

      // 播放器继续每秒上报旧时间轴，校准偏移必须保留，行指针不得被拉回
      await service.updateTrack(
        track.copyWith(position: const Duration(seconds: 5)),
      );
      // 采样观察多个 ticker 周期：校准偏移保留，行号恒为 2。
      final observeUntil =
          DateTime.now().add(const Duration(milliseconds: 150));
      while (DateTime.now().isBefore(observeUntil)) {
        expect(service.activeLineIndex.value, 2,
            reason: '同曲轮询不得拉回校准后的行指针');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      service.dispose();
    });

    // 回归（2026-12-14 owner 实测）：歌词定在第一行、手动滚走又跳回。
    // 部分播放器 SMTC 时间轴冻结（Position 恒 0），旧实现只比较「快照 vs
    // 单调时钟」，每 3s 把时钟拨回冻结位置 → 行指针永远到不了第二行。
    test('冻结时间轴持续轮询不再把行指针钉回首行（>3s）', () async {
      final doc = LrcParser.parse('''
[00:00.00]L0
[00:01.00]L1
[00:02.00]L2
[00:03.00]L3
[00:04.00]L4
[00:05.00]L5
''');
      final mockProvider = MockMediaSessionProvider();
      final service = MediaSyncService(
        provider: mockProvider,
        onlineService: _FakeOnlineLyricsService(doc),
      );
      service.startAutoSync();

      const frozen = MediaTrackMetadata(
        title: 'Frozen Timeline',
        artist: 'Artist',
        position: Duration.zero,
        isPlaying: true,
      );
      mockProvider.emitTrack(frozen);
      await _until(
        () => service.currentLyrics.value.lines.length == 6,
        '歌词加载',
      );

      // 每 80ms 一次静止快照，远超旧实现的 3s 回拨窗口：单调时钟必须
      // 继续前进到第 4 行，而不是被反复拨回 0。
      final pump = Timer.periodic(const Duration(milliseconds: 80), (_) {
        mockProvider.emitTrack(frozen);
      });
      try {
        await _until(
          () => service.activeLineIndex.value >= 4,
          '冻结快照下单调时钟应继续推进到第 4 行',
          timeout: const Duration(seconds: 8),
        );
      } finally {
        pump.cancel();
      }

      // 再采样 400ms：行指针不得回退（旧实现在此之前已被拨回 0）。
      final observeUntil =
          DateTime.now().add(const Duration(milliseconds: 400));
      while (DateTime.now().isBefore(observeUntil)) {
        expect(service.activeLineIndex.value, greaterThanOrEqualTo(4),
            reason: '冻结时间轴不得回拨行指针');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      service.dispose();
    });

    test('快照锚点决议：冻结/重复快照保持单调时钟，真实回拖与前跳才重锚', () {
      Duration? decide({
        required bool playingNow,
        required bool wasPlaying,
        required Duration reported,
        required Duration estimated,
        Duration? previousReport,
      }) =>
          MediaSyncService.resolveSnapshotAnchor(
            playingNow: playingNow,
            wasPlaying: wasPlaying,
            reported: reported,
            estimated: estimated,
            previousReport: previousReport,
          );

      // 播放中，快照恒 0（与上一帧相同）：保持时钟（null 表示不重锚）。
      expect(
        decide(
          playingNow: true,
          wasPlaying: true,
          reported: Duration.zero,
          estimated: const Duration(seconds: 30),
          previousReport: Duration.zero,
        ),
        isNull,
      );
      // 首次同曲快照（无上一帧）：同样不反向锚定。
      expect(
        decide(
          playingNow: true,
          wasPlaying: true,
          reported: Duration.zero,
          estimated: const Duration(seconds: 30),
        ),
        isNull,
      );
      // 快照之间真实回拖（30s → 10s）：必须重锚。
      expect(
        decide(
          playingNow: true,
          wasPlaying: true,
          reported: const Duration(seconds: 10),
          estimated: const Duration(seconds: 35),
          previousReport: const Duration(seconds: 30),
        ),
        const Duration(seconds: 10),
      );
      // 真实前跳（seek）：必须重锚。
      expect(
        decide(
          playingNow: true,
          wasPlaying: true,
          reported: const Duration(minutes: 2),
          estimated: const Duration(seconds: 10),
          previousReport: const Duration(seconds: 9),
        ),
        const Duration(minutes: 2),
      );
      // 暂停时冻结快照：保持估计并刷新时钟基，不得跳回 0。
      expect(
        decide(
          playingNow: false,
          wasPlaying: true,
          reported: Duration.zero,
          estimated: const Duration(seconds: 20),
          previousReport: Duration.zero,
        ),
        const Duration(seconds: 20),
      );
      // 暂停中拖拽 seek（快照变化且明显偏离）：跟随快照。
      expect(
        decide(
          playingNow: false,
          wasPlaying: true,
          reported: const Duration(seconds: 40),
          estimated: const Duration(seconds: 20),
          previousReport: const Duration(seconds: 20),
        ),
        const Duration(seconds: 40),
      );
    });

    test('stopAutoSync cancels lyric ticker and freezes playback clock', () async {
      final doc = LrcParser.parse('''
[00:00.00]L0
[00:00.10]L1
[00:00.20]L2
[00:00.30]L3
[00:00.40]L4
''');
      final service = MediaSyncService(
        provider: MockMediaSessionProvider(),
        onlineService: _FakeOnlineLyricsService(doc),
      );
      addTearDown(service.dispose);

      service.updatePlaybackState(position: Duration.zero, isPlaying: true);
      service.loadLyricDocument(doc);
      await _until(
        () => service.activeLineIndex.value >= 1,
        '50ms ticker 应推进歌词行',
      );

      service.stopAutoSync();
      final frozenIndex = service.activeLineIndex.value;
      final frozenPos = service.displayPosition;
      await Future<void>.delayed(const Duration(milliseconds: 180));
      expect(
        service.activeLineIndex.value,
        frozenIndex,
        reason: 'stopAutoSync 必须取消 50ms 行同步 ticker',
      );
      expect(
        service.displayPosition,
        frozenPos,
        reason: 'stopAutoSync 后播放时钟应冻结，不再随真实时间推进',
      );

      // 若 _isPlaying 未复位，calibrateToLine 会重新拉起 ticker。
      service.calibrateToLine(0);
      await Future<void>.delayed(const Duration(milliseconds: 180));
      expect(
        service.activeLineIndex.value,
        0,
        reason: 'stopAutoSync 后校准不得重新启动 ticker',
      );
    });

    test('播放中无时间轴广播时单调时钟仍推进，stopAutoSync 才冻结', () async {
      final doc = LrcParser.parse('''
[00:00.00]L0
[00:00.10]L1
[00:00.20]L2
[00:00.30]L3
''');
      final service = MediaSyncService(
        provider: MockMediaSessionProvider(),
        onlineService: _FakeOnlineLyricsService(doc),
      );
      addTearDown(service.dispose);

      service.loadLyricDocument(doc);
      service.updatePlaybackState(position: Duration.zero, isPlaying: true);
      // 模拟不广播时间轴的播放器：此后不再 updatePlaybackState。
      await _until(
        () => service.activeLineIndex.value >= 1,
        '无时间轴广播时 50ms ticker 仍应推进歌词行',
      );
      expect(
        service.displayPosition,
        greaterThanOrEqualTo(const Duration(milliseconds: 120)),
        reason: '播放中无快照时 displayPosition 必须按单调时钟推进',
      );

      service.stopAutoSync();
      final frozen = service.displayPosition;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(
        service.displayPosition,
        frozen,
        reason: '只有 stopAutoSync 才冻结时钟',
      );
    });
  });

  group('OnlineLyricsService cache', () {
    LyricDocument doc(String text) => LrcParser.parse('[00:00.00]$text');

    test('positive cache is bounded LRU and refreshes recency on hit', () async {
      final docs = {
        for (var i = 0; i < 40; i++) 'track$i': doc('line$i'),
      };
      final service = _MapOnlineLyricsService(docs);

      for (var i = 0; i < 32; i++) {
        expect(
          await service.fetchLyrics(trackName: 'track$i', artistName: 'a'),
          isNotNull,
        );
      }
      expect(service.calls.length, 32);

      // 命中 track0 刷新其 LRU 位置，不触发新检索。
      expect(
        await service.fetchLyrics(trackName: 'track0', artistName: 'a'),
        isNotNull,
      );
      expect(service.calls.length, 32);

      // 写入第 33 首：淘汰最久未用的 track1，而不是刚命中的 track0。
      expect(
        await service.fetchLyrics(trackName: 'track32', artistName: 'a'),
        isNotNull,
      );
      expect(service.calls.length, 33);
      expect(
        await service.fetchLyrics(trackName: 'track0', artistName: 'a'),
        isNotNull,
      );
      expect(service.calls.length, 33);
      expect(
        await service.fetchLyrics(trackName: 'track1', artistName: 'a'),
        isNotNull,
      );
      expect(service.calls.length, 34);
    });

    test('miss cache dedupes, force bypasses, clear resets', () async {
      final service = _MapOnlineLyricsService({});
      expect(
        await service.fetchLyrics(trackName: 'missing', artistName: 'a'),
        isNull,
      );
      expect(service.calls.length, 1);
      expect(
        await service.fetchLyrics(trackName: 'missing', artistName: 'a'),
        isNull,
      );
      expect(service.calls.length, 1);
      expect(
        await service.fetchLyrics(
          trackName: 'missing',
          artistName: 'a',
          force: true,
        ),
        isNull,
      );
      expect(service.calls.length, 2);
      service.clearCache();
      expect(
        await service.fetchLyrics(trackName: 'missing', artistName: 'a'),
        isNull,
      );
      expect(service.calls.length, 3);
    });

    test('force bypasses positive cache and refreshes document', () async {
      final docs = {'track': doc('old')};
      final service = _MapOnlineLyricsService(docs);
      final first = await service.fetchLyrics(
        trackName: 'track',
        artistName: 'a',
      );
      expect(first!.lines.first.text, 'old');
      docs['track'] = doc('new');
      final cached = await service.fetchLyrics(
        trackName: 'track',
        artistName: 'a',
      );
      expect(cached!.lines.first.text, 'old');
      final forced = await service.fetchLyrics(
        trackName: 'track',
        artistName: 'a',
        force: true,
      );
      expect(forced!.lines.first.text, 'new');
      expect(service.calls.length, 2);
    });
  });

  group('LyricView Widget Tests', () {
    testWidgets('Renders empty state when document is empty', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          // 空状态文案已走 l10n（UX-VIZ-11），须挂 delegates 并钉 en 文案
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const Scaffold(
            body: LyricView(document: LyricDocument.empty, activeIndex: -1),
          ),
        ),
      );

      expect(find.text('No lyrics loaded'), findsOneWidget);
    });

    // 回归（2026-11-12 定罪）：LyricView 曾误用 extension<AuraPalette>()
    // 取 palette —— 注册的扩展类型是 design.dart 的 _Aura 包装类，
    // 该查找恒为 null、恒回退 auraDark，浅色主题下歌词恒为近白
    // 文字压浅色遮罩。本用例钉死：浅色主题下当前行必须用浅色
    // palette 的正文色、非当前行用其 0.88 透明度。
    testWidgets('Lyric colors follow the LIGHT palette (no dark fallback)', (
      tester,
    ) async {
      final doc = LrcParser.parse('''
[00:01.00]Hello world
[00:05.00]Welcome to AuraDSP
''');

      await tester.pumpWidget(
        MaterialApp(
          theme: withAuraExtension(ThemeData.light(), auraLight),
          home: Scaffold(body: LyricView(document: doc, activeIndex: 1)),
        ),
      );

      TextStyle styleOf(String text) => tester
          .widgetList<AnimatedDefaultTextStyle>(
            find.ancestor(
              of: find.text(text),
              matching: find.byType(AnimatedDefaultTextStyle),
            ),
          )
          .first
          .style;

      expect(styleOf('Welcome to AuraDSP').color, auraLight.text);
      expect(
        styleOf('Hello world').color,
        auraLight.text.withValues(alpha: 0.88),
      );
    });

    testWidgets('Renders lines and highlights active line', (tester) async {
      final doc = LrcParser.parse('''
[00:01.00]Hello world
[00:05.00]Welcome to AuraDSP
''');

      await tester.pumpWidget(
        MaterialApp(
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: Scaffold(body: LyricView(document: doc, activeIndex: 1)),
        ),
      );

      expect(find.text('Hello world'), findsOneWidget);
      expect(find.text('Welcome to AuraDSP'), findsOneWidget);
    });

    testWidgets('Hover reveals calibrate action and taps the hovered line', (
      tester,
    ) async {
      final doc = LrcParser.parse('''
[00:01.00]Hello world
[00:05.00]Welcome to AuraDSP
''');
      int? calibrated;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: Scaffold(
            body: SizedBox(
              height: 360,
              child: LyricView(
                document: doc,
                activeIndex: 0,
                onLineCalibrate: (i) => calibrated = i,
              ),
            ),
          ),
        ),
      );

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      await gesture.moveTo(tester.getCenter(find.text('Hello world')));
      await tester.pump(const Duration(milliseconds: 200));

      // 悬停行右侧出现校准按钮；点击后回调携带该行下标
      final icon = find.byIcon(Icons.my_location_rounded).first;
      expect(icon, findsOneWidget);
      await tester.tap(icon);
      await tester.pump();

      expect(calibrated, 0);
    });

    testWidgets('点歌词行不触发校准，只有右侧定位圆标触发', (tester) async {
      final doc = LrcParser.parse('''
[00:01.00]Hello world
[00:05.00]Welcome to AuraDSP
''');
      int? calibrated;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: Scaffold(
            body: SizedBox(
              height: 360,
              child: LyricView(
                document: doc,
                activeIndex: 0,
                onLineCalibrate: (i) => calibrated = i,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Hello world'));
      await tester.pump();
      expect(calibrated, isNull, reason: '点歌词行不得跳转/校准');

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.text('Hello world')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byIcon(Icons.my_location_rounded).first);
      await tester.pump();
      expect(calibrated, 0, reason: '只有右侧定位圆标触发校准');
    });

    testWidgets('触屏定位圆标仅在用户活动后显示并自动隐藏', (tester) async {
      final doc = LrcParser.parse('''
[00:01.00]Hello world
[00:05.00]Welcome to AuraDSP
''');

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: AuraInputScope(
            child: Scaffold(
              body: SizedBox(
                height: 360,
                child: LyricView(
                  document: doc,
                  activeIndex: 0,
                  onLineCalibrate: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      double iconOpacity() => tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byIcon(Icons.my_location_rounded).first,
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;

      expect(iconOpacity(), 0.0, reason: '触屏初始不显示定位圆标');

      await tester.tapAt(tester.getCenter(find.text('Hello world')));
      await tester.pump();
      expect(iconOpacity(), 0.55, reason: '用户点击屏幕后显示定位圆标');

      await tester.pump(const Duration(seconds: 3));
      expect(iconOpacity(), 0.0, reason: '无操作后定位圆标自动隐藏');
    });

    testWidgets('歌词自动滚动不显示滚动条，用户拖动才显示', (tester) async {
      final buffer = StringBuffer();
      for (var i = 0; i < 40; i++) {
        buffer.writeln('[00:${(i * 2).toString().padLeft(2, '0')}.00]Line $i');
      }
      final doc = LrcParser.parse(buffer.toString());

      Widget build(int active) => MaterialApp(
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            height: 320,
            child: LyricView(document: doc, activeIndex: active),
          ),
        ),
      );

      await tester.pumpWidget(build(0));
      await tester.pump();

      Color? thumbColor() => tester
          .widget<ScrollbarTheme>(find.byType(ScrollbarTheme))
          .data
          .thumbColor
          ?.resolve(const <WidgetState>{});

      expect(thumbColor(), Colors.transparent);

      // 程序自动滚动到新行：不得显示滚动条。
      await tester.pumpWidget(build(20));
      await tester.pump(const Duration(milliseconds: 400));
      expect(thumbColor(), Colors.transparent, reason: '歌词自动滚动不显示滚动条');

      // 用户拖动：短暂显示滚动条，随后自动隐藏。
      await tester.drag(find.byType(ListView), const Offset(0, -120));
      await tester.pump();
      expect(thumbColor(), isNot(Colors.transparent), reason: '用户拖动时显示滚动条');
      await tester.pump(const Duration(seconds: 1));
      expect(thumbColor(), Colors.transparent, reason: '停止拖动后滚动条自动隐藏');
    });

    testWidgets('末尾当前行仍可滚到居中位置', (tester) async {
      final buffer = StringBuffer();
      for (var i = 0; i < 40; i++) {
        buffer.writeln('[00:${(i * 2).toString().padLeft(2, '0')}.00]Line $i');
      }
      final doc = LrcParser.parse(buffer.toString());

      Widget build(int active) => MaterialApp(
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            height: 320,
            child: LyricView(document: doc, activeIndex: active),
          ),
        ),
      );

      await tester.pumpWidget(build(0));
      await tester.pump();
      await tester.pumpWidget(build(39));
      await tester.pumpAndSettle();

      final viewRect = tester.getRect(find.byType(LyricView));
      final lineRect = tester.getRect(find.text('Line 39'));
      final expectedCenter = viewRect.top + viewRect.height * 0.45;
      expect(
        (lineRect.center.dy - expectedCenter).abs(),
        lessThan(40),
        reason: '末尾当前行应滚到居中位置，而不是卡在底部',
      );
    });

    // UX-VIZ-17：不再松手 900ms 自动拉回（浏览歌词会被拽走），
    // 改为显示「回到当前行」按钮，用户点按才归位。
    testWidgets('当前行离开可视区后显示回到当前行按钮，点按归位（R2）',
        (tester) async {
      final buffer = StringBuffer();
      for (var i = 0; i < 40; i++) {
        buffer.writeln('[00:${(i * 2).toString().padLeft(2, '0')}.00]Line $i');
      }
      final doc = LrcParser.parse(buffer.toString());

      await tester.pumpWidget(
        MaterialApp(
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              height: 320,
              child: LyricView(document: doc, activeIndex: 5),
            ),
          ),
        ),
      );
      await tester.pump();

      // 手动向下滚很远：当前行（第 5 行）离开可视区
      await tester.drag(find.byType(ListView), const Offset(0, -900));
      await tester.pump();

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(
        scrollable.position.pixels,
        greaterThan(150),
        reason: '前置条件：手动滚动应已远离起始位置',
      );

      // 松手后不再自动拉回：等 1200ms 仍停留在浏览位置，
      // 且「回到当前行」按钮出现（默认 locale en 文案）
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.pump();
      expect(
        scrollable.position.pixels,
        greaterThan(150),
        reason: '浏览期间不得被自动拽回当前行',
      );
      final backButton = find.text('Back to current line');
      expect(backButton, findsOneWidget);

      // 点按按钮才归位到当前行
      await tester.tap(backButton);
      await tester.pumpAndSettle();

      final viewRect = tester.getRect(find.byType(LyricView));
      final lineRect = tester.getRect(find.text('Line 5'));
      expect(lineRect.top, greaterThanOrEqualTo(viewRect.top - 1));
      expect(
        lineRect.bottom,
        lessThanOrEqualTo(viewRect.bottom + 1),
        reason: '当前行必须回到可视区内',
      );
    });

    // 回归（2026-12-14 owner 实测「歌词定在第一行」）：当前行切换必须
    // 驱动列表滚到新行，而不是停在首行。
    testWidgets('切换当前行会把列表滚到新行（不得钉在首行）', (tester) async {
      final buffer = StringBuffer();
      for (var i = 0; i < 40; i++) {
        buffer.writeln('[00:${(i * 2).toString().padLeft(2, '0')}.00]Line $i');
      }
      final doc = LrcParser.parse(buffer.toString());

      Widget build(int active) => MaterialApp(
            theme: withAuraExtension(ThemeData.dark(), auraDark),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                height: 320,
                child: LyricView(document: doc, activeIndex: active),
              ),
            ),
          );

      await tester.pumpWidget(build(0));
      await tester.pump();

      await tester.pumpWidget(build(10));
      await tester.pump();
      await tester.pumpAndSettle();

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(
        scrollable.position.pixels,
        greaterThan(100),
        reason: '切到第 10 行必须滚离首行',
      );

      final viewRect = tester.getRect(find.byType(LyricView));
      final lineRect = tester.getRect(find.text('Line 10'));
      expect(lineRect.top, greaterThanOrEqualTo(viewRect.top - 1));
      expect(
        lineRect.bottom,
        lessThanOrEqualTo(viewRect.bottom + 1),
        reason: '新当前行必须落在可视区内',
      );

      // 再切到第 20 行：必须继续跟随，而不是卡在第一次的位置。
      await tester.pumpWidget(build(20));
      await tester.pump();
      await tester.pumpAndSettle();
      final lineRect20 = tester.getRect(find.text('Line 20'));
      expect(lineRect20.top, greaterThanOrEqualTo(viewRect.top - 1));
      expect(
        lineRect20.bottom,
        lessThanOrEqualTo(viewRect.bottom + 1),
        reason: '后续行切换同样必须跟随',
      );
    });

    // 回归（2026-12-14 owner 实测「手动调位置来回跳」）：当前行仍在
    // 可视区内时，手动滚动后的延迟归位不得抢回用户的位置。
    testWidgets('当前行仍可见时手动滚动位置不被抢走', (tester) async {
      final buffer = StringBuffer();
      for (var i = 0; i < 40; i++) {
        buffer.writeln('[00:${(i * 2).toString().padLeft(2, '0')}.00]Line $i');
      }
      final doc = LrcParser.parse(buffer.toString());

      Widget build(int active) => MaterialApp(
            theme: withAuraExtension(ThemeData.dark(), auraDark),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                height: 320,
                child: LyricView(document: doc, activeIndex: active),
              ),
            ),
          );

      await tester.pumpWidget(build(0));
      await tester.pump();
      // 先让第 3 行成为当前行并居中。
      await tester.pumpWidget(build(3));
      await tester.pump();
      await tester.pumpAndSettle();

      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      // 小幅上滚：当前行仍在可视区内。
      await tester.drag(find.byType(ListView), const Offset(0, -24));
      await tester.pumpAndSettle();
      final before = scrollable.position.pixels;

      // 越过 900ms 归位判定：不许抢回居中位置。
      await tester.pump(const Duration(milliseconds: 1300));
      await tester.pumpAndSettle();
      final after = scrollable.position.pixels;
      expect((after - before).abs(), lessThan(2),
          reason: '当前行仍可见时不得抢回滚动位置');
    });
  });

  group('VisualizerStage Lyrics Overlay', () {
    testWidgets('Shows visible status and actions when enabled without media', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 560);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final service = MediaSyncService(
        provider: MockMediaSessionProvider(),
        onlineService: _FakeOnlineLyricsService(),
      );
      addTearDown(service.dispose);

      final spectrum = ValueNotifier<List<double>>(
        List<double>.filled(32, 0.0),
      );
      final level = ValueNotifier<double>(-60.0);
      addTearDown(spectrum.dispose);
      addTearDown(level.dispose);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: Scaffold(
            body: VisualizerStage(
              playing: false,
              spectrum: spectrum,
              levelL: level,
              levelR: level,
              config: const VisualizerConfig(showLyrics: true),
              onStyleChanged: (_) {},
              onToggleStageMode: () {},
              onDisplayModeChanged: (_) {},
              onToggleLyrics: () {},
              onOpenDrawer: () {},
              onOpenLocalLrc: () {},
              mediaSync: service,
              emptyText: 'No audio',
              active: false,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // 头部与空态卡片都应给出可见文案，而不是整层被隐藏
      expect(find.text('No active media session'), findsWidgets);
      // 2026-10-31：居中空态不再放「重新获取 / 本地 LRC」按钮——
      // 两个入口只在歌词层右上角的图标里（避免干扰沉浸视效）。
      expect(find.text('Retry'), findsNothing);
      expect(find.text('Local LRC'), findsNothing);
    });

    testWidgets(
      'fullscreen hides the lyrics header after idle, restore keeps it',
      (tester) async {
        tester.view.physicalSize = const Size(900, 560);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = MediaSyncService(
          provider: MockMediaSessionProvider(),
          onlineService: _FakeOnlineLyricsService(),
        );
        addTearDown(service.dispose);

        final spectrum = ValueNotifier<List<double>>(
          List<double>.filled(32, 0.0),
        );
        final level = ValueNotifier<double>(-60.0);
        addTearDown(spectrum.dispose);
        addTearDown(level.dispose);

        Widget stage(VisualizerDisplayMode mode) => MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: Scaffold(
            body: VisualizerStage(
              playing: false,
              spectrum: spectrum,
              levelL: level,
              levelR: level,
              config: const VisualizerConfig(showLyrics: true),
              displayMode: mode,
              onStyleChanged: (_) {},
              onToggleStageMode: () {},
              onDisplayModeChanged: (_) {},
              onToggleLyrics: () {},
              onOpenDrawer: () {},
              onOpenLocalLrc: () {},
              mediaSync: service,
              emptyText: 'No audio',
              active: false,
            ),
          ),
        );

        // 全屏档：静止超过 HUD 自动隐退时长后，歌词头部（重试/本地 LRC/
        // 关闭三个操作入口所在的标题行）随之收起（2026-12-06 user 裁定）。
        await tester.pumpWidget(stage(VisualizerDisplayMode.stage));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byTooltip('Retry'), findsOneWidget);

        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byTooltip('Retry'), findsNothing);

        // 还原档：头部不随 HUD 隐退，始终可见。
        await tester.pumpWidget(stage(VisualizerDisplayMode.restore));
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byTooltip('Retry'), findsOneWidget);
      },
    );

    testWidgets(
      '全屏自动隐藏光标在歌词滚动/悬停歌词行时保持隐藏',
      (tester) async {
        tester.view.physicalSize = const Size(900, 560);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final buffer = StringBuffer();
        for (var i = 0; i < 40; i++) {
          final sec = (i * 2).toString().padLeft(2, '0');
          buffer.writeln('[00:$sec.00]Line $i');
        }
        final service = MediaSyncService(
          provider: MockMediaSessionProvider(),
          onlineService: _FakeOnlineLyricsService(),
          hasSystemMediaSession: false,
        );
        addTearDown(service.dispose);
        service.currentLyrics.value = LrcParser.parse(buffer.toString());
        service.activeLineIndex.value = 0;

        final spectrum = ValueNotifier<List<double>>(
          List<double>.filled(32, 0.0),
        );
        final level = ValueNotifier<double>(-60.0);
        addTearDown(spectrum.dispose);
        addTearDown(level.dispose);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: withAuraExtension(ThemeData.dark(), auraDark),
            home: Scaffold(
              body: VisualizerStage(
                playing: false,
                spectrum: spectrum,
                levelL: level,
                levelR: level,
                config: const VisualizerConfig(
                  showLyrics: true,
                  showTranslation: true,
                ),
                displayMode: VisualizerDisplayMode.immersive,
                onStyleChanged: (_) {},
                onToggleStageMode: () {},
                onDisplayModeChanged: (_) {},
                onToggleLyrics: () {},
                onOpenDrawer: () {},
                onOpenLocalLrc: () {},
                mediaSync: service,
                emptyText: 'No audio',
                active: true,
              ),
            ),
          ),
        );
        await tester.pump();

        final center = tester.getCenter(find.byType(VisualizerStage));
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.addPointer(location: center);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(center + const Offset(1, 0));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2, milliseconds: 100));
        expect(
          tester.binding.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.none,
          reason: '全屏静止后光标必须隐藏（含悬停在歌词行上）',
        );

        // 歌词自动滚动到下一行：鼠标未动，光标不得重新出现。
        service.activeLineIndex.value = 20;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          tester.binding.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.none,
          reason: '歌词滚动/换行不得让隐藏的光标重新出现',
        );

        // 鼠标自身移动才恢复光标。
        await gesture.moveTo(center + const Offset(20, 0));
        await tester.pump();
        expect(
          tester.binding.mouseTracker.debugDeviceActiveCursor(1),
          isNot(SystemMouseCursors.none),
          reason: '鼠标移动后应恢复可见光标',
        );
      },
    );

    testWidgets(
      'Shows clean unsupported notice when platform lacks media session',
      (tester) async {
        tester.view.physicalSize = const Size(900, 560);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = MediaSyncService(
          provider: MockMediaSessionProvider(),
          onlineService: _FakeOnlineLyricsService(),
          hasSystemMediaSession: false,
        );
        addTearDown(service.dispose);
        service.startAutoSync();
        addTearDown(service.stopAutoSync);

        final spectrum = ValueNotifier<List<double>>(
          List<double>.filled(32, 0.0),
        );
        final level = ValueNotifier<double>(-60.0);
        addTearDown(spectrum.dispose);
        addTearDown(level.dispose);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: withAuraExtension(ThemeData.dark(), auraDark),
            home: Scaffold(
              body: VisualizerStage(
                playing: false,
                spectrum: spectrum,
                levelL: level,
                levelR: level,
                config: const VisualizerConfig(showLyrics: true),
                onStyleChanged: (_) {},
                onToggleStageMode: () {},
                onDisplayModeChanged: (_) {},
                onToggleLyrics: () {},
                onOpenDrawer: () {},
                onOpenLocalLrc: () {},
                mediaSync: service,
                emptyText: 'No audio',
                active: false,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        expect(service.lyricsState.value, LyricsSyncState.unsupported);
        expect(
          find.text('System media session is unavailable on this platform'),
          findsWidgets,
        );
      },
    );
  });

  group('LyricsSource (R6)', () {
    test('默认来源为 auto，且 auto 的回退顺序覆盖四个后端', () {
      const cfg = VisualizerConfig();
      expect(cfg.lyricsSource, LyricsSource.auto);
      expect(LyricsSource.autoOrder, const [
        LyricsSource.lrclib,
        LyricsSource.netease,
        LyricsSource.qq,
        LyricsSource.kugou,
      ]);
    });

    test('VisualizerConfig JSON round-trip 保留歌词来源与全部参数', () {
      const original = VisualizerConfig(
        style: VisualizerStyle.fluidDynamics,
        colorTheme: VisualizerColorTheme.aurora,
        sensitivity: 1.8,
        decayRate: 0.42,
        gravity: 2.6,
        barCount: 64,
        lineWidth: 2.4,
        bloom: 0.72,
        showGrid: false,
        showPeaks: false,
        showDbScale: false,
        showLyrics: true,
        showTranslation: false,
        lyricsSource: LyricsSource.netease,
      );
      final restored = VisualizerConfig.fromJson(original.toJson());
      expect(restored.style, VisualizerStyle.fluidDynamics);
      expect(restored.colorTheme, VisualizerColorTheme.aurora);
      expect(restored.sensitivity, 1.8);
      expect(restored.decayRate, 0.42);
      expect(restored.gravity, 2.6);
      expect(restored.barCount, 64);
      expect(restored.lineWidth, 2.4);
      expect(restored.bloom, 0.72);
      expect(restored.showGrid, isFalse);
      expect(restored.showPeaks, isFalse);
      expect(restored.showDbScale, isFalse);
      expect(restored.showLyrics, isTrue);
      expect(restored.showTranslation, isFalse);
      expect(restored.lyricsSource, LyricsSource.netease);
    });

    test('切换来源会清空缓存并对当前曲目立即重试', () async {
      final provider = MockMediaSessionProvider();
      final online = _CountingOnlineLyricsService();
      final service = MediaSyncService(
        provider: provider,
        onlineService: online,
      );

      await service.updateTrack(
        const MediaTrackMetadata(
          title: 'Song',
          artist: 'Artist',
          isPlaying: true,
        ),
      );
      expect(online.calls, 1);

      service.setLyricsSource(LyricsSource.qq);
      await _until(() => online.calls == 2, '换源后应立即用新来源重试');

      service.dispose();
    });
  });

  group('VisualizerStage 滚动唤回底栏（窄屏优化）', () {
    // 2026-12-14 owner 裁定：窄屏下该页几乎没有可纵向滑动的内容，底栏
    // 自动隐退后，只有「滑歌词」或「滑可视化工具浮岛」能把它叫回来——
    // 而这两处滚动都被内层 Scrollable 消费，外层 Listener 的
    // onPointerDown 收不到，于是滚轮毫无反应。
    // 修法：NotificationListener<ScrollNotification> + onPointerSignal。

    /// 构造一个窄屏的 VisualizerStage 测试环境。
    Future<ValueNotifier<bool>> pumpStage(
      WidgetTester tester, {
      required bool active,
      ValueNotifier<List<double>>? spectrum,
      ValueNotifier<double>? level,
      MediaSyncService? service,
    }) async {
      tester.view.physicalSize = const Size(420, 720); // 窄屏
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final activeNotifier = ValueNotifier<bool>(active);
      addTearDown(activeNotifier.dispose);

      // 用 ValueListenableBuilder 驱动 active 变化：切页测试只需改
      // notifier.value，子树即以新的 active 重建（触发 didUpdateWidget），
      // 与生产里 IndexedStack 保活 + visiblePage 变化的形态一致。
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: activeNotifier,
              builder: (context, isActive, _) => VisualizerStage(
                playing: false,
                spectrum: spectrum!,
                levelL: level!,
                levelR: level,
                config: const VisualizerConfig(),
                onStyleChanged: (_) {},
                onToggleStageMode: () {},
                onDisplayModeChanged: (_) {},
                onToggleLyrics: () {},
                onOpenDrawer: () {},
                onOpenLocalLrc: () {},
                mediaSync: service,
                emptyText: 'No audio',
                active: isActive,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return activeNotifier;
    }

    /// 读取 HUD 的目标透明度（1=可见，0=隐藏）。
    double hudOpacity(WidgetTester tester) {
      final hud = find.byType(VisualizerHud);
      if (hud.evaluate().isEmpty) return -1;
      final opacity = tester.widget<AnimatedOpacity>(
        find.descendant(of: hud, matching: find.byType(AnimatedOpacity)).first,
      );
      return opacity.opacity;
    }

    testWidgets('滚轮后 HUD 重新出现', (tester) async {
      final spectrum = ValueNotifier<List<double>>(List<double>.filled(32, 0.0));
      final level = ValueNotifier<double>(-60.0);
      addTearDown(spectrum.dispose);
      addTearDown(level.dispose);
      final service = MediaSyncService(provider: MockMediaSessionProvider());
      addTearDown(service.dispose);

      await pumpStage(tester,
          active: false, spectrum: spectrum, level: level, service: service);

      // 等待自动隐藏（3s 计时器）
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(hudOpacity(tester), 0.0, reason: '空闲 4s 后底栏应已隐退');

      // 在画面中央滚动滚轮：HUD 应被唤回
      final center = tester.getCenter(find.byType(VisualizerStage));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: center);
      addTearDown(mouse.removePointer);
      await tester.pump();

      await tester.sendEventToBinding(
        PointerScrollEvent(position: center, scrollDelta: const Offset(0, -60)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(hudOpacity(tester), 1.0, reason: '滚轮唤回后底栏应可见');
    });

    testWidgets('连续高频滚轮不得让底栏闪烁', (tester) async {
      final spectrum = ValueNotifier<List<double>>(List<double>.filled(32, 0.0));
      final level = ValueNotifier<double>(-60.0);
      addTearDown(spectrum.dispose);
      addTearDown(level.dispose);
      final service = MediaSyncService(provider: MockMediaSessionProvider());
      addTearDown(service.dispose);

      await pumpStage(tester,
          active: false, spectrum: spectrum, level: level, service: service);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      final center = tester.getCenter(find.byType(VisualizerStage));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: center);
      addTearDown(mouse.removePointer);
      await tester.pump();

      // 模拟真实滚轮连发：每 16ms 一条，共 30 条（约 0.5s 的快速滚动）。
      // 预期：底栏在第一次事件后就可见，并且**全程保持可见**，
      // 不会出现「显示→隐藏→显示」的闪烁。
      var flips = 0;
      double? prev;
      for (var i = 0; i < 30; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
              position: center, scrollDelta: const Offset(0, -40)),
        );
        await tester.pump(const Duration(milliseconds: 16));
        final op = hudOpacity(tester);
        if (prev != null && op != prev) flips++;
        prev = op;
        if (i >= 1) {
          expect(op, 1.0,
              reason: '第 ${i + 1} 次滚动时底栏必须可见（不得闪烁）');
        }
      }
      // 允许 1 次翻转（0→1 的首次出现），之后必须稳定
      expect(flips, lessThanOrEqualTo(1),
          reason: '连续滚动期间透明度翻转次数应 <= 1，实际 $flips');
    });

    testWidgets('持续滚动超过 3s，底栏必须始终可见（不得滚着滚着隐退）',
        (tester) async {
      final spectrum = ValueNotifier<List<double>>(List<double>.filled(32, 0.0));
      final level = ValueNotifier<double>(-60.0);
      addTearDown(spectrum.dispose);
      addTearDown(level.dispose);
      final service = MediaSyncService(provider: MockMediaSessionProvider());
      addTearDown(service.dispose);

      await pumpStage(tester,
          active: false, spectrum: spectrum, level: level, service: service);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(hudOpacity(tester), 0.0);

      final center = tester.getCenter(find.byType(VisualizerStage));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: center);
      addTearDown(mouse.removePointer);
      await tester.pump();

      // 持续滚动 5 秒（每次 200ms 一条事件），跨越自动隐退的 3s 窗口。
      // 关键断言：只要用户还在滚，底栏就**不能**隐退。
      // 这能捕获「节流窗内不重置计时器」这类缺陷——用户明明在操作，
      // 底栏却到点消失，是比闪烁更严重的体感问题。
      for (var i = 0; i < 25; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
              position: center, scrollDelta: const Offset(0, -40)),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(hudOpacity(tester), 1.0,
            reason: '持续滚动第 ${i + 1} 次（${(i + 1) * 200}ms）时底栏必须可见');
      }
    });

    testWidgets('切页离开再回来，底栏有完整可见窗口（不闪）', (tester) async {
      final spectrum = ValueNotifier<List<double>>(List<double>.filled(32, 0.0));
      final level = ValueNotifier<double>(-60.0);
      addTearDown(spectrum.dispose);
      addTearDown(level.dispose);
      final service = MediaSyncService(provider: MockMediaSessionProvider());
      addTearDown(service.dispose);

      // 以 active=true 进入：底栏初始可见
      final notifier = await pumpStage(tester,
          active: true, spectrum: spectrum, level: level, service: service);
      expect(hudOpacity(tester), 1.0);

      // 立刻切走（模拟用户快速切页）：此时 3s 计时尚未走完
      notifier.value = false;
      await tester.pump(const Duration(milliseconds: 100));

      // 在后台停留足够久，覆盖原计时的 3s
      await tester.pump(const Duration(seconds: 5));

      // 切回：应重新获得完整的 3s 可见窗口，而不是切回瞬间就隐藏
      notifier.value = true;
      await tester.pump(const Duration(milliseconds: 100));
      expect(hudOpacity(tester), 1.0,
          reason: '切回后底栏应可见（原计时已作废）');

      // 2.5s 后仍应可见（在 3s 窗口内）
      await tester.pump(const Duration(milliseconds: 2500));
      expect(hudOpacity(tester), 1.0,
          reason: '切回后 2.5s 内底栏应仍可见');
    });
  });
}
