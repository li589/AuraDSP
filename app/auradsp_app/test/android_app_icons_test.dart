// A-05 第 9 轮：会话列表应用图标仅在获得「获取应用列表」权限时加载。
import 'dart:convert' show base64Decode;
import 'dart:typed_data';

import 'package:auradsp_app/core/android_processing_mode.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/platform/port/app_icon.dart';
import 'package:auradsp_app/platform/port/root_effect.dart';
import 'package:auradsp_app/platform/port/shizuku.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class _FakeAppIconPort implements AppIconPort {
  _FakeAppIconPort({
    this.available = false,
    this.granted = false,
  });

  bool available;
  bool granted;
  int permissionCalls = 0;
  int requestCalls = 0;
  int iconCalls = 0;
  final List<List<String>> requestedPackages = [];
  Map<String, Uint8List> iconsFor = {};

  @override
  Future<AppListPermissionState> permission() async {
    permissionCalls++;
    return AppListPermissionState(available: available, granted: granted);
  }

  @override
  Future<bool> requestPermission() async {
    requestCalls++;
    if (!available) return false;
    granted = true;
    return true;
  }

  @override
  Future<Map<String, Uint8List>> icons(List<String> packages) async {
    iconCalls++;
    requestedPackages.add(List<String>.from(packages));
    if (!granted) return const <String, Uint8List>{};
    return {
      for (final p in packages)
        if (iconsFor[p] != null) p: iconsFor[p]!,
    };
  }
}

RootSessionInfo _session(String pkg, {int sid = 71, int uid = 10401}) =>
    RootSessionInfo(
      sessionId: sid,
      uid: uid,
      packageName: pkg,
      usage: 'USAGE_MEDIA',
      captureAllowed: true,
    );

Widget _wrap(AppModel model, Widget child) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('无权限设备：不查询图标，保持空缓存', () async {
    final icon = _FakeAppIconPort(available: false, granted: false);
    final model = AppModel(testing: true, appIcon: icon);
    addTearDown(model.dispose);
    model.rootSessions = [_session('com.example.player')];

    await model.refreshAppIconPermission();
    expect(model.appListPermissionAvailable, isFalse);
    expect(model.appListPermissionGranted, isFalse);

    await model.refreshAppIconsForSessions();
    expect(icon.iconCalls, 0);
    expect(model.appIcons, isEmpty);
  });

  test('有权限未授予：显示授权态，不加载图标；授权后加载并缓存', () async {
    final icon = _FakeAppIconPort(available: true, granted: false);
    icon.iconsFor = {'com.example.player': base64Decode(_png1x1)};
    final model = AppModel(testing: true, appIcon: icon);
    addTearDown(model.dispose);
    model.rootSessions = [_session('com.example.player')];

    await model.refreshAppIconPermission();
    expect(model.appListPermissionAvailable, isTrue);
    expect(model.appListPermissionGranted, isFalse);
    await model.refreshAppIconsForSessions();
    expect(icon.iconCalls, 0);
    expect(model.appIcons, isEmpty);

    final ok = await model.requestAppListPermission();
    expect(ok, isTrue);
    expect(icon.requestCalls, 1);
    expect(model.appListPermissionGranted, isTrue);
    expect(model.appIcons['com.example.player'], isNotNull);
    expect(icon.iconCalls, 1);

    // 已缓存包不再重复请求。
    await model.refreshAppIconsForSessions();
    expect(icon.iconCalls, 1);
  });

  test('已授予权限：Root 与 Shizuku 会话合并去重后取图标', () async {
    final icon = _FakeAppIconPort(available: true, granted: true);
    icon.iconsFor = {
      'com.example.player': base64Decode(_png1x1),
      'com.example.shizuku': base64Decode(_png1x1),
    };
    final model = AppModel(testing: true, appIcon: icon);
    addTearDown(model.dispose);
    model.rootSessions = [_session('com.example.player')];
    model.shizukuSessions = const [
      ShizukuSession(
        sessionId: 80,
        uid: 10402,
        packageName: 'com.example.player',
        usage: 'USAGE_MEDIA',
        captureAllowed: true,
      ),
      ShizukuSession(
        sessionId: 81,
        uid: 10403,
        packageName: 'com.example.shizuku',
        usage: 'USAGE_MEDIA',
        captureAllowed: true,
      ),
    ];

    await model.refreshAppIconPermission();
    await model.refreshAppIconsForSessions();
    expect(icon.requestedPackages.single.toSet(),
        {'com.example.player', 'com.example.shizuku'});
    expect(model.appIcons.length, 2);
  });

  testWidgets('Root 增强列表：已授权显示图标，未授权显示授权入口且无图标',
      (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.audioMode = 'root_enhanced';
    model.config.modeCategory = 'platform';
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);
    model.rootSessions = [_session('com.example.player')];
    model.appListPermissionAvailable = true;
    model.appListPermissionGranted = false;

    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (context) => buildAndroidModeCardForTest(context, model)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('授予「获取应用列表」权限以显示应用图标'), findsOneWidget);
    expect(find.byType(Image), findsNothing);

    model.appListPermissionGranted = true;
    model.appIcons = {'com.example.player': base64Decode(_png1x1)};
    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (context) => buildAndroidModeCardForTest(context, model)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('授予「获取应用列表」权限以显示应用图标'), findsNothing);
  });
}
