// T-06：预设面板的空名保存门禁（UX-SHELL-11）。
//
// 只覆盖可在 widget 层稳定断言的部分：空名保存按钮必须置灰，输入后
// 启用；同名/删除确认等模态流程仍由既有 Dart 逻辑与手工 UI 验证覆盖。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/preset_sheet.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('PresetSheet 空名禁用保存，输入后启用', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: withAuraExtension(
          buildAuraTheme(model.themeId),
          model.themeId.palette,
        ),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: PresetSheet(model: model)),
      ),
    );
    await tester.pumpAndSettle();

    final saveIcon = find.byIcon(Icons.save_alt_rounded);
    expect(saveIcon, findsOneWidget);
    final saveButton = find.ancestor(
      of: saveIcon,
      matching: find.byType(FilledButton),
    );
    expect(saveButton, findsOneWidget);
    expect(
      tester.widget<FilledButton>(saveButton).onPressed,
      isNull,
      reason: '空名时保存必须置灰，不能静默无反应',
    );

    await tester.enterText(find.byType(TextField), 'My Preset');
    await tester.pump();
    expect(
      tester.widget<FilledButton>(saveButton).onPressed,
      isNotNull,
      reason: '输入名称后保存按钮应启用',
    );
  });
}
