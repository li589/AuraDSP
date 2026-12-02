import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _in = '{0.0.1.00000000}.{aaaaaaa1-0000-0000-0000-000000000001}';
const _out = '{0.0.0.00000000}.{bbbbbbb2-0000-0000-0000-000000000002}';

Widget _app(AppModel m) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: m.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SettingsPage(model: m)),
    );

AppModel _base() {
  final m = AppModel(testing: true);
  m.audioMode = 'vaio';
  m.config.audioMode = 'vaio';
  m.config.modeCategory = 'pipeline';
  m.config.pipelineInput = 'wasapi';
  m.config.pipelineOutput = 'wasapi';
  return m;
}

void _dump(String tag, AppModel m) {
  print('DUMP[$tag] eff=${m.autoEffectiveChannelCount} mode=${m.channelsCountMode}');
  for (final w in find.byType(Text).evaluate()) {
    final t = w.widget as Text;
    final s = t.data ?? '';
    if (s.contains('拓扑')) print('DUMP[$tag] TEXT: $s');
  }
}

void main() {
  testWidgets('case A: no devices at all', (tester) async {
    final m = _base();
    addTearDown(m.dispose);
    await tester.pumpWidget(_app(m));
    await tester.pump(const Duration(milliseconds: 200));
    _dump('A', m);
  });

  testWidgets('case B: devices listed, none selected', (tester) async {
    final m = _base();
    addTearDown(m.dispose);
    m.wasapiDevices = const [
      AudioDeviceItem(id: _in, name: 'In', isRender: false, ch: 8),
      AudioDeviceItem(id: _out, name: 'Out', isRender: true, ch: 6),
    ];
    await tester.pumpWidget(_app(m));
    await tester.pump(const Duration(milliseconds: 200));
    _dump('B', m);
  });

  testWidgets('case C: both selected', (tester) async {
    final m = _base();
    addTearDown(m.dispose);
    m.config.pipelineInputDevice = _in;
    m.config.pipelineOutputDevice = _out;
    m.wasapiDevices = const [
      AudioDeviceItem(id: _in, name: 'In', isRender: false, ch: 8),
      AudioDeviceItem(id: _out, name: 'Out', isRender: true, ch: 6),
    ];
    await tester.pumpWidget(_app(m));
    await tester.pump(const Duration(milliseconds: 200));
    _dump('C', m);
  });
}
