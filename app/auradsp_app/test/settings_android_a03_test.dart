// A-03：Android Shizuku 模式页刷新/授权按钮与长会话列表滚动。
import 'package:auradsp_app/core/android_processing_mode.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/platform/port/shizuku.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeShizuku implements ShizukuPort {
  ShizukuProbe? probeResult = const ShizukuProbe(
    installed: true,
    running: true,
    granted: false,
    rootAvailable: false,
    moduleInstalled: false,
  );
  List<ShizukuSession> sessionList = const [];
  int probeCalls = 0;
  int sessionCalls = 0;

  @override
  Future<ShizukuProbe?> probe() async {
    probeCalls++;
    return probeResult;
  }

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<bool> grantSelf() async => false;

  @override
  Future<bool> openShizuku() async => false;

  @override
  Future<List<ShizukuSession>> sessions() async {
    sessionCalls++;
    return sessionList;
  }
}

Widget _wrap(AppModel model, Widget child) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('A-03 未授权态刷新按钮：同时重探 Shizuku 并拉会话', (tester) async {
    final port = _FakeShizuku();
    final model = AppModel(testing: true, shizuku: port);
    addTearDown(model.dispose);
    model.audioMode = 'rootless_shizuku';
    model.androidModeProbe = const ModeProbeResult(
      shizukuInstalled: true,
      shizukuRunning: true,
      shizukuGranted: false,
    );
    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (ctx) => buildAndroidModeCardForTest(ctx, model)),
      ),
    );
    await tester.pumpAndSettle();
    final probesBefore = port.probeCalls;
    port.probeResult = const ShizukuProbe(
      installed: true,
      running: true,
      granted: true,
      rootAvailable: false,
      moduleInstalled: false,
    );
    port.sessionList = const [
      ShizukuSession(
        sessionId: 7,
        uid: 10123,
        packageName: 'com.netease.cloudmusic',
        usage: 'media',
        captureAllowed: true,
      ),
    ];
    final l = lookupAppLocalizations(const Locale('zh'));
    expect(find.text(l.androidShizukuNotGranted), findsOneWidget);
    expect(find.text(l.androidShizukuRequest), findsOneWidget);
    expect(find.text(l.androidShizukuRefresh), findsOneWidget);

    await tester.tap(find.text(l.androidShizukuRefresh));
    await tester.pumpAndSettle();

    expect(port.probeCalls, greaterThan(probesBefore));
    expect(model.androidModeProbe.shizukuGranted, isTrue);
    expect(port.sessionCalls, greaterThan(0));
    expect(model.shizukuSessions, hasLength(1));
    expect(find.text(l.androidShizukuReady), findsOneWidget);
    expect(find.text(l.androidSessionsTitle), findsOneWidget);
  });

  testWidgets('A-03 就绪态会话列表限高 280 并可独立滚动', (tester) async {
    final port = _FakeShizuku()
      ..probeResult = const ShizukuProbe(
        installed: true,
        running: true,
        granted: true,
        rootAvailable: false,
        moduleInstalled: false,
      );
    final model = AppModel(testing: true, shizuku: port);
    addTearDown(model.dispose);
    model.audioMode = 'rootless_shizuku';
    model.androidModeProbe = const ModeProbeResult(
      shizukuInstalled: true,
      shizukuRunning: true,
      shizukuGranted: true,
    );
    model.shizukuSessions = [
      for (var i = 0; i < 24; i++)
        ShizukuSession(
          sessionId: 10 + i,
          uid: 10000 + i,
          packageName: 'com.example.player$i',
          usage: 'media',
          captureAllowed: true,
        ),
    ];

    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (ctx) => buildAndroidModeCardForTest(ctx, model)),
      ),
    );
    await tester.pumpAndSettle();

    final listFinder = find.byKey(const ValueKey('shizuku-session-list'));
    expect(listFinder, findsOneWidget);
    final box = tester.renderObject<RenderBox>(listFinder);
    expect(box.size.height, lessThanOrEqualTo(280.5));
    expect(box.size.height, greaterThan(100));
    final scrollable = find.descendant(
      of: listFinder,
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsOneWidget);
    final pos = tester.state<ScrollableState>(scrollable).position;
    expect(pos.maxScrollExtent, greaterThan(0));
    await tester.drag(listFinder, const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(pos.pixels, greaterThan(0));
  });
}
