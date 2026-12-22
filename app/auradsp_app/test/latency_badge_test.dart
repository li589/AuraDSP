// latency_badge_test.dart — 组件延迟徽标：刷新图标与手动点击闭环
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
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
  testWidgets('延迟徽标只显示一位小数数值（无刷新图标），点击仍触发手动探针', (tester) async {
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
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.text('1.5 ms'), findsOneWidget);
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

  testWidgets('estimated 值同样只显示数值（不出现 ≈）', (tester) async {
    await tester.pumpWidget(_wrap(
      ComponentLatencyBadge(
        latencyMs: 12.3,
        measured: false,
        estimated: true,
        enabled: true,
        showRefresh: false,
      ),
    ));
    expect(find.text('12.3 ms'), findsOneWidget);
    expect(find.textContaining('≈'), findsNothing);
  });

  test('延迟挡位配色与模式无关：同 ms 实测/估算同色', () {
    final p = auraDark;
    for (final ms in [0.0, 3.0, 10.0, 20.0, 45.0]) {
      final measured = LatencyPresenter.colorByMode(
          mode: LatencyMode.measured, ms: ms, p: p);
      final estimated = LatencyPresenter.colorByMode(
          mode: LatencyMode.estimated, ms: ms, p: p);
      expect(measured, estimated);
      expect(measured, LatencyPresenter.tierColor(ms, p));
    }
  });
}
