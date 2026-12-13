// APP3-26：路径选择框原生选择器返回时操作已 dispose 的
// controller、空 allowedExtensions 崩溃、重复点击并发选择器。
import 'dart:async';

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/ports/null_ports.dart';
import 'package:auradsp_app/core/selection/resource_picker.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/platform/adapters.dart';
import 'package:auradsp_app/platform/port/file_dialog.dart';
import 'package:auradsp_app/ui/path_picker_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDialog implements FileDialogPort {
  final Completer<String?> gate = Completer<String?>();
  int openCalls = 0;

  @override
  Future<String?> openFile({
    String? title,
    List<String> extensions = const [],
    String? initialDirectory,
  }) {
    openCalls++;
    return gate.future;
  }

  @override
  Future<String?> selectDirectory({
    String? title,
    String? initialDirectory,
    String? confirmLabel,
  }) {
    openCalls++;
    return gate.future;
  }
}

Widget _host({List<String>? extensions}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: ElevatedButton(
            onPressed: () => AuraPathPickerDialog.show(
              ctx,
              title: '选择文件',
              allowedExtensions: extensions,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );

void main() {
  late _FakeDialog fake;

  setUp(() {
    fake = _FakeDialog();
    PlatformAdapters.overrideForTest(PlatformAdapters(
      shell: const NullShellOpen(),
      registry: const NullRegistry(),
      autoStart: const NullAutoStart(),
      pluginDirs: const NullPluginDirs(),
      pluginHost: const NullPluginHost(),
      mediaSession: const NullMediaSession(),
      windowsSystem: const NullWindowsSystem(),
      window: NullWindowPort(),
      picker: ResourcePicker(dialog: fake),
    ));
  });
  tearDown(() => PlatformAdapters.overrideForTest(null));

  testWidgets('空 allowedExtensions 不崩溃', (tester) async {
    await tester.pumpWidget(_host(extensions: const []));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(AuraPathPickerDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('选择器在飞时关框，返回后不操作已 dispose 的 controller',
      (tester) async {
    await tester.pumpWidget(_host());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浏览'));
    await tester.pump();
    expect(fake.openCalls, 1);
    // 重复点击不并发打开第二个选择器。
    await tester.tap(find.text('浏览'));
    await tester.pump();
    expect(fake.openCalls, 1);
    // 关框后选择器才返回。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    fake.gate.complete('/tmp/picked.wav');
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
