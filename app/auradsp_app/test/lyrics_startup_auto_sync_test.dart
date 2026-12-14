// lyrics_startup_auto_sync_test.dart — 歌词监听「启动即开启」行为门。
//
// 口径（docs/10-架构/可视化系统重构与projectM接入设计方案-2026-11-22.md
// §7.1）：应用启动后媒体会话监听常驻后台（Windows SMTC / Linux MPRIS），
// 不等用户打开可视化页。实装在 AppShell 的 initState/dispose（shell.dart），
// 此前零自动化覆盖：该分支被 !isTesting 短路，现有 shell 测试全部走
// 测试模式。
//
// 手法：AppModel 内部一律直读私有字段 _testing，只有 AppShell 经
// isTesting **getter** 判断环境。测试模型以 testing: true 构造（不出
// 定时器、不起 isolate、不落盘），仅把 getter 覆盖成 false——骗过的只有
// shell 的桌面启动/卸载分支。媒体会话提供者与单例均可注入，全程不触
// 真实桌面（不起 SMTC / D-Bus 子进程）。
import 'dart:async';
import 'dart:io' show Platform;

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/media_track.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/visualizer_types.dart';
import 'package:auradsp_app/features/shell.dart';
import 'package:auradsp_app/features/visualizer/lyrics/services/media_sync_service.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/platform/port/media_session.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: AppShell(model: model),
);

final class _CountingProvider implements MediaSessionProvider {
  final StreamController<MediaTrackMetadata> _tracks =
      StreamController<MediaTrackMetadata>.broadcast();
  int starts = 0;
  int stops = 0;
  int disposes = 0;

  @override
  Stream<MediaTrackMetadata> get trackStream => _tracks.stream;

  @override
  void start() => starts++;

  @override
  void stop() => stops++;

  @override
  void dispose() {
    disposes++;
    _tracks.close();
  }
}

final class _RecordingSync extends MediaSyncService {
  _RecordingSync({required super.provider}) : super(hasSystemMediaSession: false);

  final List<LyricsSource> sources = <LyricsSource>[];
  int autoSyncStarts = 0;
  bool disposed = false;

  @override
  void setLyricsSource(LyricsSource source) {
    sources.add(source);
    super.setLyricsSource(source);
  }

  @override
  void startAutoSync() {
    autoSyncStarts++;
    super.startAutoSync();
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

/// AppModel 内部仍按测试模式运行；只有 AppShell 经 [isTesting] 看到的是
/// 「非测试环境」。
final class _DesktopLikeModel extends AppModel {
  _DesktopLikeModel() : super(testing: true);

  @override
  bool get isTesting => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // shell 的启动条件写死为 windows || linux；宿主不是桌面时正向用例无从
  // 触发（PlatformProfile.os 不可注入），如实 skip。
  final bool isDesktopHost = Platform.isWindows || Platform.isLinux;
  Future<(_CountingProvider, _RecordingSync)> pumpShell(
    WidgetTester tester,
    AppModel model,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(model.dispose);

    final provider = _CountingProvider();
    final sync = _RecordingSync(provider: provider);
    MediaSyncService.instance = sync;
    // shell 只在桌面分支卸载时释放单例；其余用例在此兜底，不留悬挂流。
    addTearDown(() {
      if (!sync.disposed) sync.dispose();
    });

    await tester.pumpWidget(_app(model));
    await tester.pump();
    return (provider, sync);
  }

  testWidgets(
    '桌面宿主：AppShell 启动即开启歌词监听并带上当前歌词来源；卸载即释放',
    (tester) async {
      const source = LyricsSource.lrclib;
      final model = _DesktopLikeModel()
        ..visualizerConfig.value = const VisualizerConfig(
          lyricsSource: source,
        );
      final (provider, sync) = await pumpShell(tester, model);

      expect(
        provider.starts,
        1,
        reason: '启动即开启：不等用户打开可视化页（§7.1）',
      );
      expect(sync.autoSyncStarts, 1, reason: '恰好启动一次');
      expect(
        sync.sources,
        const <LyricsSource>[source],
        reason: '启动时把配置里的歌词来源带给服务',
      );
      expect(provider.stops, 0, reason: '挂载期间监听常驻');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(provider.stops, 1, reason: '卸载即停止监听');
      expect(provider.disposes, 1, reason: '卸载即释放提供者');
    },
    // skip 只收 bool：非桌面宿主上这条正向用例的桌面分支不可达。
    skip: !isDesktopHost,
  );

  testWidgets('测试环境：AppShell 不开歌词监听', (tester) async {
    final model = AppModel(testing: true);
    final (provider, sync) = await pumpShell(tester, model);

    expect(provider.starts, 0, reason: 'isTesting 为真时启动分支必须短路');
    expect(sync.autoSyncStarts, 0);
    expect(sync.sources, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(provider.disposes, 0, reason: '未由 shell 启动，shell 也不代为释放');
  });
}
