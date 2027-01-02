// A-07（AND-17）真机测试辅助：调试卡生成含无效参数的预设。
//
// 预设携带非法 arbmag 曲线（含 nan token）：加载时 App 会把 arbmag.string
// 原样下发给引擎/HAL，HAL 以 E_PARAM 拒绝并单独记账；随后 RESET/换率重放
// 会把它计入 replayFailed，发布 degraded(replay_failed)。这里锁定生成器
// 结构、应用时确实下发非法字符串，以及调试卡按钮落盘与反馈。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('A-07 生成器：预设带非法 arbmag 曲线且保留当前模型快照', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.setCompEnabled(true);

    final preset = m.buildInvalidParamTestPreset();
    expect(preset.schemaVersion, PresetLibrary.schemaVersionCurrent);
    expect(preset.name, PresetLibrary.invalidParamTestPresetName);
    expect(preset.isFactory, isFalse);
    final arbmag = preset.params['arbmag'] as Map<String, dynamic>;
    expect(arbmag['string'], PresetLibrary.invalidParamTestCurve);
    expect(PresetLibrary.invalidParamTestCurve, contains('nan'));
    final comp = preset.params['comp'] as Map<String, dynamic>;
    expect(comp['enable'], isTrue);
  });

  test('A-07 应用预设：非法 arbmag.string 原样下发到参数通道', () {
    final source = AppModel(testing: true);
    addTearDown(source.dispose);
    final preset = source.buildInvalidParamTestPreset();

    final target = AppModel(testing: true);
    addTearDown(target.dispose);
    target.sentStrParamsForTesting.clear();
    final skipped = target.loadPreset(preset);
    expect(skipped, 0);
    expect(target.arbmagString, PresetLibrary.invalidParamTestCurve);
    expect(
      target.sentStrParamsForTesting.where((p) => p['id'] == 'arbmag.string'),
      isNotEmpty,
      reason: '应用预设必须把非法 arbmag 曲线送到引擎/HAL（才能触发拒绝记账）',
    );
    expect(
      target.sentStrParamsForTesting.lastWhere(
        (p) => p['id'] == 'arbmag.string',
      )['len'],
      PresetLibrary.invalidParamTestCurve.length,
    );
  });

  testWidgets('A-07 调试卡：按钮生成用户预设并显示反馈', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    // 清掉同名旧预设，保证反馈对应本次生成。
    for (final p in PresetLibrary.listAll()) {
      if (p.name == PresetLibrary.invalidParamTestPresetName) {
        PresetLibrary.deletePreset(p);
      }
    }
    await tester.binding.setSurfaceSize(const Size(800, 1600));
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
        home: Scaffold(
          body: Builder(
            builder: (context) => ListView(
              children: buildTestTab(context, model),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final btn = find.byKey(const ValueKey('testDebugA07Generate'));
    await tester.scrollUntilVisible(btn, 300);
    await tester.tap(btn);
    await tester.pumpAndSettle();

    final l = lookupAppLocalizations(const Locale('zh'));
    expect(find.text(l.testDebugA07Generated), findsOneWidget);
    final saved = PresetLibrary.listAll().where(
      (p) => !p.isFactory && p.name == PresetLibrary.invalidParamTestPresetName,
    );
    expect(saved, isNotEmpty);
    expect((saved.first.params['arbmag'] as Map)['string'],
        PresetLibrary.invalidParamTestCurve);
    PresetLibrary.deletePreset(saved.first);
  });
}
