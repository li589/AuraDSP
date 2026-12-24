// input_card_system_fx_test.dart — 输入卡 F-07 / F-17 回归（2026-12-24）
// F-07：system_fx 模式只映射总输入增益，逐声道平衡整组置灰并给出原因；
//       非 system_fx 模式保持可用、无提示。
// F-17：输入卡声道口径统一为 effectiveChannelCount（与 bass_shaping 同源），
//       配置 7.1 而当前流宽仍 2ch 时也显示 8 条平衡条。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/widgets.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: EffectsPage(model: model)),
    );

Future<void> _pumpPage(WidgetTester tester, AppModel model) async {
  tester.view.physicalSize = const Size(1280, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(model));
  await tester.pumpAndSettle();
}

Future<void> _openInputAdvanced(WidgetTester tester) async {
  final toggle = find.byKey(const ValueKey('input.advanced'));
  expect(toggle, findsOneWidget);
  await tester.ensureVisible(toggle);
  await tester.tap(toggle);
  await tester.pumpAndSettle();
}

Finder _inputCard() => find.ancestor(
      of: find.text('Input Stage'),
      matching: find.byType(SectionCard),
    );

List<Slider> _balanceSliders(WidgetTester tester) => tester
    .widgetList<Slider>(
      find.descendant(of: _inputCard(), matching: find.byType(Slider)),
    )
    .toList();

void main() {
  testWidgets('F-07 system_fx 下输入平衡条整组禁用并给出提示', (tester) async {
    final m = AppModel(testing: true);
    m.audioMode = 'system_fx';
    await _pumpPage(tester, m);
    await _openInputAdvanced(tester);

    expect(
      find.byKey(const ValueKey('inputSystemFxBalanceHint')),
      findsOneWidget,
    );
    final sliders = _balanceSliders(tester);
    expect(sliders.length, 2);
    expect(sliders.every((s) => s.onChanged == null), isTrue,
        reason: 'system_fx 下平衡条必须全部禁用');
    m.dispose();
  });

  testWidgets('F-07 非 system_fx 下输入平衡条可用且无提示', (tester) async {
    final m = AppModel(testing: true);
    m.audioMode = 'vaio';
    await _pumpPage(tester, m);
    await _openInputAdvanced(tester);

    expect(
      find.byKey(const ValueKey('inputSystemFxBalanceHint')),
      findsNothing,
    );
    final sliders = _balanceSliders(tester);
    expect(sliders.length, 2);
    expect(sliders.every((s) => s.onChanged != null), isTrue,
        reason: '非 system_fx 下平衡条必须可用');
    m.dispose();
  });

  testWidgets('F-17 配置 7.1 而流宽 2ch 时输入卡仍显示 8 条平衡条', (tester) async {
    final m = AppModel(testing: true);
    m.setChannelsCountMode(1);
    m.setChannelsCount(8);
    // 模拟当前流宽仍为 2ch（vizChannelCount 是旧口径的显示来源）。
    m.vizChannelCount.value = 2;
    expect(m.effectiveChannelCount, 8);
    expect(m.vizChannelCount.value, 2);
    await _pumpPage(tester, m);
    await _openInputAdvanced(tester);

    expect(_balanceSliders(tester).length, 8);
    expect(find.textContaining('8 Channels'), findsOneWidget);
    m.dispose();
  });
}
