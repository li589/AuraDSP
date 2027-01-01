// mobile_narrow_a08_test.dart — A-08 手机窄屏布局回归（2026-12-30）
//
// 真机反馈：可视化浮岛（HUD）尺寸偏大、默认位置偏高；手机窄屏控件
// 纵向尺寸过大。本文件锁住：
// - 窄屏触屏最小命中区 44→36（显式 48 孤立图标保持）；
// - 窄屏 Material 紧凑主题（compact + shrinkWrap + 收紧按钮内边距）；
// - 360dp HUD 单行紧凑、控件 32dp、贴底间距收小。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/ui_helpers.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_themes.dart';
import 'package:auradsp_app/features/visualizer/models/visualizer_types.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_hud.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_hud_buttons.dart';
import 'package:auradsp_app/features/visualizer/controllers/peak_physics_engine.dart';
import 'package:auradsp_app/features/visualizer/controllers/waveform_synthesizer.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_db_scale.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_drawer.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_drawer_widgets.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_viewport.dart';
import 'package:auradsp_app/features/visualizer/views/visualizer_stage.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:auradsp_app/ui/widgets.dart' show FreqAxis;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void _setNarrowViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

ThemeData _compactTheme() => withAuraCompactDensity(
  withAuraExtension(ThemeData.dark(), auraDark),
);

void main() {
  testWidgets('A-08：窄屏触屏行内控件命中区收紧到 36，孤立图标仍 48', (
    tester,
  ) async {
    _setNarrowViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: _compactTheme(),
        home: AuraInputScope(
          child: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AuraChip('旁路', selected: true, onTap: () {}),
                  AuraSegmented<int>(
                    segments: const [AuraSegment(0, 'A'), AuraSegment(1, 'B')],
                    selected: 0,
                    onChanged: (_) {},
                  ),
                  AuraSwitch(value: true, onChanged: (_) {}),
                  AuraDropdown<int>(
                    value: 0,
                    items: const [
                      DropdownMenuItem(value: 0, child: Text('0')),
                      DropdownMenuItem(value: 1, child: Text('1')),
                    ],
                    onChanged: (_) {},
                  ),
                  AuraMenuDropdown<int>(
                    value: 0,
                    items: const [
                      AuraMenuOption(0, '0'),
                      AuraMenuOption(1, '1'),
                    ],
                    onChanged: (_) {},
                  ),
                  const InfoBadge(message: '提示'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      tester.getSize(find.byType(AuraChip)).height,
      closeTo(AuraTouchTargets.narrowMin, 0.01),
      reason: '窄屏 chip 命中高应从 44 收紧到 36',
    );
    expect(
      tester.getSize(find.byType(AuraDropdown<int>)).height,
      closeTo(AuraTouchTargets.narrowMin, 0.01),
    );
    expect(
      tester.getSize(find.byType(AuraMenuDropdown<int>)).height,
      closeTo(32, 0.01),
      reason: 'A-02：窄屏下拉（EQ 模式/预设、任意响应预设）压到 32',
    );
    expect(tester.getSize(find.byType(AuraSegmented<int>)).height, 38);
    expect(tester.getSize(find.byType(AuraSwitch)).height, 40);
    final badge = tester.getSize(find.byType(InfoBadge));
    expect(badge.width, closeTo(AuraTouchTargets.iconButton, 0.01));
    expect(badge.height, closeTo(AuraTouchTargets.iconButton, 0.01));
  });

  testWidgets('A-08：窄屏 Material 紧凑主题降低按钮纵向高度', (tester) async {
    _setNarrowViewport(tester);
    final normal = withAuraExtension(buildAuraTheme(AuraThemeId.auraDark), auraDark);
    final compact = withAuraCompactDensity(normal);
    expect(compact.visualDensity, VisualDensity.compact);
    expect(compact.materialTapTargetSize, MaterialTapTargetSize.shrinkWrap);
    expect(
      compact.filledButtonTheme.style!.padding!.resolve({})!.vertical,
      lessThan(normal.filledButtonTheme.style!.padding!.resolve({})!.vertical),
    );

    Future<Map<String, double>> heightsFor(ThemeData theme) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton(onPressed: () {}, child: const Text('OK')),
                  OutlinedButton(onPressed: () {}, child: const Text('Out')),
                  TextButton(onPressed: () {}, child: const Text('Txt')),
                  IconButton(onPressed: () {}, icon: const Icon(Icons.close)),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return {
        'filled': tester.getSize(find.byType(FilledButton)).height,
        'outlined': tester.getSize(find.byType(OutlinedButton)).height,
        'text': tester.getSize(find.byType(TextButton)).height,
        'icon': tester.getSize(find.byType(IconButton)).height,
      };
    }

    final baseH = await heightsFor(normal);
    final compactH = await heightsFor(compact);
    for (final key in baseH.keys) {
      expect(
        compactH[key]!,
        lessThan(baseH[key]!),
        reason: '窄屏紧凑主题 $key 控件应比标准主题矮',
      );
    }
  });

  testWidgets('A-08：360dp HUD 单行紧凑，控件 32dp', (tester) async {
    _setNarrowViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: _compactTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: VisualizerHud(
              config: const VisualizerConfig(style: VisualizerStyle.bars),
              displayMode: VisualizerDisplayMode.restore,
              visible: true,
              onStyleChanged: (_) {},
              onDisplayModeChanged: (_) {},
              onToggleLyrics: () {},
              onOpenDrawer: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final hudSize = tester.getSize(find.byType(VisualizerHud));
    expect(hudSize.height, lessThan(60), reason: '窄屏 HUD 应压成单行紧凑浮岛');
    expect(tester.takeException(), isNull, reason: '360dp 不得溢出');

    final step = tester.getSize(find.byType(VisualizerStepButton).first);
    expect(step.height, closeTo(32, 0.01));
    expect(step.width, lessThan(step.height), reason: '步进按钮保持纵向长条');
    final action = tester.getSize(find.byType(VisualizerActionButton).first);
    expect(action.height, closeTo(32, 0.01));
    expect(action.width, closeTo(32, 0.01));
    final dropdown = tester.getSize(find.byType(VisualizerStyleDropdownButton));
    expect(dropdown.height, closeTo(32, 0.01));
    final wrap = tester.getSize(find.byType(Wrap));
    expect(wrap.height, lessThan(40), reason: '窄屏 HUD 应单行不折行');
  });

  testWidgets('A-08：窄屏舞台 HUD 贴底间距收小（还原 8 / 放大 10）', (tester) async {
    _setNarrowViewport(tester);
    final spectrum = ValueNotifier<List<double>>(
      List<double>.filled(64, 0.0),
    );
    final levelL = ValueNotifier<double>(-90.0);
    final levelR = ValueNotifier<double>(-90.0);
    addTearDown(spectrum.dispose);
    addTearDown(levelL.dispose);
    addTearDown(levelR.dispose);

    Widget stage(VisualizerDisplayMode mode) => MaterialApp(
      locale: const Locale('en'),
      theme: _compactTheme(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: VisualizerStage(
          playing: false,
          spectrum: spectrum,
          levelL: levelL,
          levelR: levelR,
          config: const VisualizerConfig(),
          displayMode: mode,
          onStyleChanged: (_) {},
          onToggleStageMode: () {},
          onDisplayModeChanged: (_) {},
          onToggleLyrics: () {},
          onOpenDrawer: () {},
          emptyText: 'empty',
          active: true,
        ),
      ),
    );

    await tester.pumpWidget(stage(VisualizerDisplayMode.restore));
    await tester.pumpAndSettle();
    var stageRect = tester.getRect(find.byType(VisualizerStage));
    var hudRect = tester.getRect(find.byType(VisualizerHud));
    // 还原档舞台有 1px 外框：内容区 8 + 边框 1 = 9。
    expect(stageRect.bottom - hudRect.bottom, closeTo(9, 0.6));

    await tester.pumpWidget(stage(VisualizerDisplayMode.stage));
    await tester.pumpAndSettle();
    stageRect = tester.getRect(find.byType(VisualizerStage));
    hudRect = tester.getRect(find.byType(VisualizerHud));
    expect(stageRect.bottom - hudRect.bottom, closeTo(10, 0.6));
  });

  testWidgets('A-02：脚本编辑器目标切换胶囊在窄屏压到 32', (tester) async {
    _setNarrowViewport(tester);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        theme: _compactTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: LiveprogPage(model: model)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    for (final id in ['liveprog.target.dsp', 'liveprog.target.mc']) {
      final size = tester.getSize(find.byKey(ValueKey(id)));
      expect(size.height, closeTo(32, 0.01), reason: '$id 高度应压到 32');
    }
  });


  testWidgets('A-08：360dp 浮岛菜单 Native/MilkDrop 切换条继续压到 32', (
    tester,
  ) async {
    _setNarrowViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: _compactTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: VisualizerHud(
              config: const VisualizerConfig(style: VisualizerStyle.bars),
              displayMode: VisualizerDisplayMode.restore,
              visible: true,
              onStyleChanged: (_) {},
              onDisplayModeChanged: (_) {},
              onToggleLyrics: () {},
              onOpenDrawer: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(VisualizerStyleDropdownButton));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final tabs = find.byType(CategoryTabButton);
    expect(tabs, findsNWidgets(2));
    for (final i in [0, 1]) {
      final size = tester.getSize(tabs.at(i));
      expect(size.height, closeTo(32, 0.6),
          reason: '窄屏 Native/MilkDrop 切换按钮高度应压到 32');
    }
  });

  testWidgets('A-08：360dp 高级可视化抽屉窄屏按钮/选项/开关纵向收紧', (
    tester,
  ) async {
    _setNarrowViewport(tester);
    tester.view.physicalSize = const Size(360, 1800);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: _compactTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: VisualizerConfigDrawer(
              config: const VisualizerConfig(),
              onConfigChanged: (_) {},
              onClose: () {},
              onResetToDefaults: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final scopeSeg = tester.getSize(find.byType(SegmentedButton<bool>));
    expect(scopeSeg.height, lessThanOrEqualTo(34),
        reason: '设置范围分段按钮窄屏应收紧');
    final chip = tester.getSize(find.byType(ChoiceChip).first);
    expect(chip.height, lessThanOrEqualTo(34),
        reason: '主题选项 chip 窄屏应收紧');
    final toggle = tester.getSize(find.byType(VisualizerDrawerToggleRow).first);
    expect(toggle.height, lessThanOrEqualTo(38),
        reason: '开关行窄屏应收紧');
    final footer = tester.getSize(find.byType(OutlinedButton));
    expect(footer.height, lessThanOrEqualTo(34),
        reason: '底部复位按钮窄屏应收紧');
  });

  testWidgets('A-08：360dp 原生频谱右侧纵轴刻度收紧边距', (tester) async {
    _setNarrowViewport(tester);
    final time = ValueNotifier<double>(0.0);
    final spectrum = ValueNotifier<List<double>>(
      List<double>.filled(64, 0.2),
    );
    final levelL = ValueNotifier<double>(-12.0);
    final levelR = ValueNotifier<double>(-12.0);
    addTearDown(time.dispose);
    addTearDown(spectrum.dispose);
    addTearDown(levelL.dispose);
    addTearDown(levelR.dispose);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: _compactTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 300,
            child: VisualizerCanvasViewport(
              time: time,
              spectrum: spectrum,
              levelL: levelL,
              levelR: levelR,
              config: const VisualizerConfig(
                style: VisualizerStyle.bars,
                showGrid: true,
                showDbScale: true,
              ),
              palette: VisualizerPalette.resolve(
                VisualizerColorTheme.neonCyber,
                auraDark,
              ),
              peakEngine: PeakPhysicsEngine(),
              waveformSynth: WaveformSynthesizer(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    final scale = tester.getRect(find.byType(VisualizerDbScale));
    expect(scale.width, closeTo(22, 0.1));
    expect(scale.right, lessThanOrEqualTo(360 - 8 + 0.5),
        reason: '右侧刻度列不应吃掉桌面级 24 外边距');
    final axis = tester.getRect(find.byType(FreqAxis));
    expect(scale.left - axis.right, lessThanOrEqualTo(4.5),
        reason: '频谱与刻度列间距窄屏收紧到 4');
    expect(axis.width, greaterThanOrEqualTo(314 - 0.5),
        reason: '窄屏频谱应获得更多横向空间');
  });

}
