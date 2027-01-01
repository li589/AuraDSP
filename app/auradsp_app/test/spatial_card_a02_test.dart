// spatial_card_a02_test.dart — A-02：空间风格窄屏下拉 + 下方参数自动自定义
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: EffectsPage(model: model)),
    );

void main() {
  testWidgets('A-02：窄屏空间风格改用下拉选框', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setSpatialEnabled(true);
    model.setEffectsCategory('spatial');

    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final dropdown = find.byKey(const ValueKey('spatial.style.dropdown'));
    expect(dropdown, findsOneWidget);
    expect(find.byKey(const ValueKey('spatial.style#0')), findsNothing);
    expect(find.byType(AuraMenuDropdown<int>), findsWidgets);

    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('定位').last);
    await tester.pumpAndSettle();
    expect(model.spatialStyle, 1);
  });
}
