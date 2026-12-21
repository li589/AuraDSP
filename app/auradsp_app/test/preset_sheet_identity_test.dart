/*
 * preset_sheet_identity_test.dart — 预设面板高亮按（名字+阵营）并监听 model
 *（APP2-24 残余，批 D3，2026-12-21）。
 *
 * 此前面板只按 activePresetName 高亮：存量/手工拷入用户目录的同名文件让
 * 出厂/用户两行同时高亮；面板也不监听 model，打开期间身份或脏标记变化
 * （异步恢复等）不刷新。
 *
 * 整个文件只有一个 testWidgets：rootBundle.loadString 把 Future 缓存在创建
 * 它的 zone 里，每个 testWidgets 各有一个 FakeAsync zone——pump 过 widget
 * 之后的用例再调 preloadFactoryAssets() 会 await 上一个用例 zone 里的
 * Future，永远不完成（10 分钟超时）。出厂资产只能在本文件首个用例里预载。
 */
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/preset_sheet.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('高亮按（名字+阵营）；脏标记 / 活跃身份变化即刷新', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await PresetLibrary.preloadFactoryAssets();
    final factory = PresetLibrary.listAll().first;
    expect(factory.isFactory, isTrue);
    // 存量/手工拷入的形态：用户目录里躺着一份同名文件（不经 resolveSaveName）。
    expect(
      PresetLibrary.saveUserPreset(AuraPreset(
        name: factory.name,
        createdAt: '',
        params: const {
          'bass': {'intensity': 0.5},
        },
      )),
      isTrue,
    );
    final dup = PresetLibrary.listAll()
        .firstWhere((p) => !p.isFactory && p.name == factory.name);
    addTearDown(() => PresetLibrary.deletePreset(dup));

    model
      ..activePresetName = factory.name
      ..activePresetIsFactory = true
      ..presetDirty = false;
    // 面板高度取自 MediaQuery（setSurfaceSize 不改它）：给足高度，出厂组
    // 17 项 + 用户组全部落在 ListView 可视范围内，免得懒构建找不到行。
    tester.view.physicalSize = const Size(2400, 7200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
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

    // 出厂组在前：同名两行按纵坐标区分。
    List<double> rowYs() => find
        .text(factory.name)
        .evaluate()
        .map((e) => tester.getTopLeft(find.byWidget(e.widget)).dy)
        .toList()
      ..sort();
    double iconY() =>
        tester.getTopLeft(find.byIcon(Icons.check_circle_rounded)).dy;
    Finder checkIcons() => find.byIcon(Icons.check_circle_rounded);

    expect(rowYs(), hasLength(2), reason: '前提：同名出厂/用户两行都在列表里');
    expect(checkIcons(), findsOneWidget,
        reason: '此前只按名字比较，两行同时高亮');
    expect(iconY(), moreOrLessEquals(rowYs().first, epsilon: 1),
        reason: '活跃阵营为出厂 → 高亮出厂行');

    model.activePresetIsFactory = false;
    model.notifyListeners();
    await tester.pump();
    expect(checkIcons(), findsOneWidget);
    expect(iconY(), moreOrLessEquals(rowYs().last, epsilon: 1),
        reason: '活跃阵营为用户 → 高亮用户行');

    model.activePresetIsFactory = null;
    model.notifyListeners();
    await tester.pump();
    expect(checkIcons(), findsNWidgets(2),
        reason: '阵营未知（旧会话）退回只按名字匹配，维持旧行为');

    // 监听 model：此前只有 initState 的手动 _reload()，打开期间不刷新。
    model
      ..activePresetIsFactory = true
      ..presetDirty = true;
    model.notifyListeners();
    await tester.pump();
    expect(checkIcons(), findsNothing,
        reason: '改动后自动取消选中，不必重开面板才生效');

    model.presetDirty = false;
    model.notifyListeners();
    await tester.pump();
    expect(checkIcons(), findsOneWidget,
        reason: '异步恢复等来源改写身份后，面板要自己跟上');

    model.activePresetName = null;
    model.activePresetIsFactory = null;
    model.notifyListeners();
    await tester.pump();
    expect(checkIcons(), findsNothing, reason: '活跃身份被清除（如删除预设）');

    // 与身份无关的密集通知不改变高亮，也不把监听器搞坏。
    model
      ..activePresetName = factory.name
      ..activePresetIsFactory = true;
    model.notifyListeners();
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      model.notifyListeners();
    }
    await tester.pump();
    expect(checkIcons(), findsOneWidget);
  });
}
