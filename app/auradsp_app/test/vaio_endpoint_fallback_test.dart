// WIN-41（2026-12-28）：VAIO 输出端点回落状态与底部提示。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/notice.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/notice_host.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

Map<String, dynamic> _vaioStatus({
  bool fallback = true,
  String requested = 'Speakers X',
  String actual = 'Speakers Y',
  String reason = 'requested-endpoint-not-found',
}) =>
    {
      'evt': 'vaiostatus',
      'running': true,
      'fallback': fallback,
      'requestedEndpoint': requested,
      'outputEndpoint': actual,
      'fallbackReason': reason,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('vaiostatus 解析回落字段并按请求/实际/原因去重通知', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.handleMessageForTesting(_vaioStatus());
    expect(m.vaioEndpointFallback, isTrue);
    expect(m.vaioRequestedEndpoint, 'Speakers X');
    expect(m.vaioFallbackReason, 'requested-endpoint-not-found');
    expect(m.hasPendingNotice, isTrue);
    final n = m.takeNotice();
    expect(n?.level, NoticeLevel.warning);
    expect(n?.text, contains('Speakers X'));
    expect(n?.text, contains('Speakers Y'));

    // 同一回落状态重复轮询：不重复弹。
    m.handleMessageForTesting(_vaioStatus());
    expect(m.hasPendingNotice, isFalse);

    // 实际落点变化：视为新的回落，再提示一次。
    m.handleMessageForTesting(_vaioStatus(actual: 'Speakers Z'));
    expect(m.hasPendingNotice, isTrue);
    expect(m.takeNotice()?.text, contains('Speakers Z'));

    // 回落消失后清锚；下次再回落可重新提示。
    m.handleMessageForTesting(_vaioStatus(fallback: false));
    expect(m.vaioEndpointFallback, isFalse);
    expect(m.hasPendingNotice, isFalse);
    m.handleMessageForTesting(_vaioStatus());
    expect(m.hasPendingNotice, isTrue);
  });

  test('非回落状态不提示', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.handleMessageForTesting(_vaioStatus(fallback: false));
    expect(m.vaioEndpointFallback, isFalse);
    expect(m.hasPendingNotice, isFalse);
  });

  testWidgets('回落时底部 NoticeHost 弹出提示', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_wrap(NoticeHost(model: model)));

    model.handleMessageForTesting(_vaioStatus());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('Speakers X'), findsOneWidget);
    expect(find.textContaining('Speakers Y'), findsOneWidget);
  });
}
