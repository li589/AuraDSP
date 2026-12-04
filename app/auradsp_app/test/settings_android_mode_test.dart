import 'package:auradsp_app/core/android_processing_mode.dart';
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

  testWidgets('Android mode card: 一级 Rootless/Root + 二级 2 列磁贴',
      (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    // 直接置字段绕过平台归一（host 是 windows，Android id 会被折回）。
    model.audioMode = 'rootless';
    model.config.modeCategory = AudioModes.categoryPlatform;
    // Root 前置就绪：磁贴应可选。
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);

    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (context) => buildAndroidModeCardForTest(context, model)),
      ),
    );
    await tester.pumpAndSettle();

    // 一级选项卡
    expect(find.text('Rootless'), findsOneWidget);
    expect(find.text('Root'), findsOneWidget);
    // 二级：Rootless 分组两个磁贴
    expect(find.text('普通独占'), findsOneWidget);
    expect(find.text('Shizuku'), findsOneWidget);
    // 不出现 Windows 专有 ID
    expect(find.textContaining('WASAPI'), findsNothing);
    expect(find.textContaining('ASIO'), findsNothing);
    expect(find.textContaining('Voicemeeter'), findsNothing);
    expect(find.textContaining('System APO'), findsNothing);

    // 切到 Root 分组 → 经典/增强磁贴
    await tester.tap(find.text('Root'));
    await tester.pumpAndSettle();
    expect(find.text('经典'), findsOneWidget);
    expect(find.text('增强'), findsOneWidget);
    expect(find.textContaining('全系统接管'), findsOneWidget);

    // 前置就绪时点经典磁贴 → setAudioMode 被调用（host 归一后落到平台默认，
    // 断言模式字段确实发生变化即可）。
    await tester.tap(find.text('经典'));
    await tester.pumpAndSettle();
    expect(model.audioMode, isNot('rootless'));
  });

  testWidgets('Root 分组前置缺失时显示不可用原因', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.audioMode = 'root';
    // 默认探测全不可用
    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (context) => buildAndroidModeCardForTest(context, model)),
      ),
    );
    await tester.pumpAndSettle();
    // 初始分组跟随当前模式 = Root
    expect(find.text('经典'), findsOneWidget);
    expect(find.textContaining('未检测到 Root 授权或系统模块'), findsOneWidget);
  });

  testWidgets('Android I/O panel and driver blocks show Root/Rootless & USB DAC reservation',
      (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.info = EngineInfo(1, 'test', 48000, 2, 256);
    model.androidModeProbe = const ModeProbeResult(moduleInstalled: true);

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
    expect(find.text('已安装并注册（/vendor/lib64/soundfx）'), findsOneWidget);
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
