// settings_input_format_test.dart — WASAPI 输入设备格式行。
//
// 2026-12-02 user 要求：WASAPI 作输入时，输入设备下方与输出
// 同格式显示一行「采样率 xxx Hz / x ch」（设备在系统中的实际
// 格式，来自设备扫描的默认格式），让用户知道系统给这个设备
// 的实际设置。此前只有输出侧有这一行，输入侧没有。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SettingsPage(model: model)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('wasapi input shows selected device rate/ch like output',
      (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.audioMode = 'vaio'; // 管线合成模式 id（链由 in/out 决定）
    model.config.audioMode = 'vaio';
    model.config.modeCategory = 'pipeline';
    model.config.pipelineInput = 'wasapi';
    model.config.pipelineOutput = 'wasapi';
    model.wasapiDevices = const [
      AudioDeviceItem(
        id: '{0.0.1.00000000}.{in000001-0000-0000-0000-000000000001}',
        name: 'Voicemeeter Out B3 (VB-Audio Voicemeeter VAIO)',
        isRender: false,
        rate: 48000,
        ch: 8,
      ),
    ];
    model.config.pipelineInputDevice =
        '{0.0.1.00000000}.{in000001-0000-0000-0000-000000000001}';
    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();
    expect(find.text('采样率'), findsWidgets);
    expect(find.text('48000 Hz / 8 ch'), findsWidgets);
  });
}
