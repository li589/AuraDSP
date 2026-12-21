// latency_badge_test.dart — 组件延迟徽标：刷新图标与手动点击闭环
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets('延迟徽标显示刷新图标，点击触发一次手动探针', (tester) async {
    var calls = 0;
    await tester.pumpWidget(_wrap(
      ComponentLatencyBadge(
        latencyMs: 1.4792,
        measured: true,
        showRefresh: true,
        enabled: true,
        onRefresh: () => calls++,
      ),
    ));
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    await tester.tap(find.byType(ComponentLatencyBadge));
    expect(calls, 1);
  });

  testWidgets('无刷新能力时不显示刷新图标', (tester) async {
    await tester.pumpWidget(_wrap(
      ComponentLatencyBadge(
        latencyMs: 0.0,
        measured: false,
        showRefresh: false,
        enabled: true,
      ),
    ));
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
  });

  testWidgets('measured 被清掉后徽标重新自动探针（参数失效自愈）', (tester) async {
    var calls = 0;
    Widget badge({required bool measured}) => _wrap(
          ComponentLatencyBadge(
            latencyMs: measured ? 1.2 : 0.0,
            measured: measured,
            showRefresh: true,
            enabled: true,
            onRefresh: () => calls++,
          ),
        );
    await tester.pumpWidget(badge(measured: true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls, 0, reason: '已有实测时不自动重测');

    await tester.pumpWidget(badge(measured: false));
    await tester.pump(const Duration(milliseconds: 399));
    expect(calls, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, 1, reason: 'measured 被清后应重新自动探针');
  });

  testWidgets('estimated 值带近似标记', (tester) async {
    await tester.pumpWidget(_wrap(
      ComponentLatencyBadge(
        latencyMs: 12.3,
        measured: false,
        estimated: true,
        enabled: true,
        showRefresh: false,
      ),
    ));
    expect(find.textContaining('≈'), findsOneWidget);
  });
}
