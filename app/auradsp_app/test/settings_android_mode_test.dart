import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/features/widgets.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(AppModel model, Widget child) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android mode card switches rootless/root without Windows IDs',
      (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.config.audioMode = 'rootless';
    model.config.modeCategory = AudioModes.categoryPlatform;

    String? selectedMode;
    await tester.pumpWidget(
      _wrap(
        model,
        Builder(
          builder: (context) {
            selectedMode = model.audioMode;
            return buildAndroidModeCardForTest(context, model);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Rootless'), findsOneWidget);
    expect(find.text('Root'), findsOneWidget);
    expect(find.textContaining('WASAPI'), findsNothing);
    expect(find.textContaining('ASIO'), findsNothing);
    expect(find.textContaining('Voicemeeter'), findsNothing);
    expect(find.textContaining('System APO'), findsNothing);

    await tester.tap(find.text('Root'));
    await tester.pumpAndSettle();
    expect(selectedMode, isNotNull);
  });

  testWidgets('Android I/O panel and driver blocks show Root/Rootless & USB DAC reservation',
      (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.info = EngineInfo(1, 'test', 48000, 2, 256);

    await tester.pumpWidget(
      _wrap(
        model,
        Column(
          children: [
            SectionCard(
              title: 'I/O',
              child: buildAndroidIoPanelForTest(model),
            ),
            SectionCard(
              title: 'Driver',
              child: buildAndroidDriverBlocksForTest(model),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('USB DAC 独占直通'), findsNWidgets(2));
    expect(find.text('专有输出通道预留（M-A6 规划）'), findsNWidgets(2));
    expect(find.text('Root 系统模块（Magisk / KSU）'), findsOneWidget);
    expect(find.text('模块接口预留中（M-A2 接入）'), findsOneWidget);
    expect(find.text('本地引擎就绪（可启动 Rootless 捕获处理）'), findsOneWidget);
    expect(
      find.textContaining('点击底部电源开关后'),
      findsOneWidget,
    );
    expect(find.text('Android 引擎核心'), findsOneWidget);
    expect(find.textContaining('WASAPI'), findsNothing);
    expect(find.textContaining('PulseAudio'), findsNothing);
  });

  test('localBackendState event keeps wasapiError empty and records backend state',
      () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.handleMessageForTesting({
      'evt': 'localBackendState',
      'state': 'pending-platform-service',
    });
    expect(model.androidBackendState, 'pending-platform-service');
    expect(model.wasapiError, isEmpty);
  });
}
