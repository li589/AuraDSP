/*
 * _ui_probe_self_test.dart — 生成式 UI 测试链路的自证（2026-12-07）
 *
 * 这条用例的意义：证明「录制 → 采集器 → 生成器 → 可跑的测试」不是纸面
 * 流程。它同时锁住三件事：
 *   1. expectRelRect 的比例换算正确（录制值 → 回放断言）；
 *   2. tapControl 的锚点语义正确（点控件内相对位置，而非中心）；
 *   3. 容差口径可检出真实偏移（负向验证：挪 20px 必须失败）。
 *
 * 为什么文件名以 _ 开头：它是辅助库的测试，不是场景测试；`flutter test`
 * 会跑它，但生成器不会把它的产物混进场景目录。
 */
import 'dart:math' as math;

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/chain_page.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/features/plugins_page.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '_ui_probe.dart';

/// 被测探针控件：固定位置、可点击、可记录点击点。
class _Probe extends StatefulWidget {
  const _Probe({required this.onTapAt});
  final void Function(Offset local) onTapAt;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  Offset? lastTap;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: GestureDetector(
            key: const ValueKey('probe.box'),
            onTapUp: (d) {
              setState(() => lastTap = d.localPosition);
              widget.onTapAt(d.localPosition);
            },
            child: Container(width: 200, height: 40, color: Colors.blueGrey),
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('expectRelRect 用比例换算断言位置', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 860);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));

    // 手工摆一个 200×40 的方块在 (100, 60)，换算成比例：
    final box = find.byKey(const ValueKey('probe.box'));
    // 本用例只验证 expectRelRect 的算术：直接用真实矩形反推比例，必须通过。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 100,
                top: 60,
                child: SizedBox(
                  key: const ValueKey('probe.box'),
                  width: 200,
                  height: 40,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(box, findsOneWidget);

    // 比例：x=100/1280≈0.0781, y=60/860≈0.0698, w=200/1280≈0.15625
    expectRelRect(
      tester,
      box,
      const Rect.fromLTWH(100 / 1280, 60 / 860, 200 / 1280, 40 / 860),
      tolerance: 0.001,
    );
  });

  testWidgets('expectRelRect 宽度不符时给出「布局状态改变」提示', (tester) async {
    // 2026-12-16：控件几何随前序步骤改变状态时（如导航轨折叠
    // 184px -> 48px），中心点断言会报「横向偏移超限」误导。
    // 传入录制时的绝对宽度后，应报明确的「控件宽度与录制不符」。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 860);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 100,
                top: 60,
                child: SizedBox(
                  key: const ValueKey('probe.box'),
                  width: 48,
                  height: 40,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final box = find.byKey(const ValueKey('probe.box'));
    // 录制的相对矩形是宽度 184px 的展开态；实测宽度 48px。
    expect(
      () => expectRelRect(
        tester,
        box,
        const Rect.fromLTWH(100 / 1280, 60 / 860, 184 / 1280, 40 / 860),
        tolerance: 0.02,
        expectedWidthPx: 184.0,
      ),
      throwsA(isA<TestFailure>().having(
        (e) => e.message,
        'message',
        contains('控件宽度与录制不符'),
      )),
    );
  });

  testWidgets('expectRelRect 能检出 20px 偏移（负向验证）', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 860);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final box = find.byKey(const ValueKey('probe.box'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 100,
                top: 60,
                child: SizedBox(
                  key: const ValueKey('probe.box'),
                  width: 200,
                  height: 40,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    // 期望值故意右移 20px：严格容差下必须断言失败。
    // 这正是「布局被改动时测试会红」的保证。
    expect(
      () => expectRelRect(
        tester,
        box,
        const Rect.fromLTWH(120 / 1280, 60 / 860, 200 / 1280, 40 / 860),
        tolerance: 2.0,
        toleranceKind: 'px',
      ),
      throwsA(isA<TestFailure>()),
      reason: '偏离 20px 必须被检出，否则测试形同虚设',
    );
  });

  testWidgets('tapControl 按锚点点控件内相对位置', (tester) async {
    Offset? tapped;
    await tester.pumpWidget(_Probe(onTapAt: (p) => tapped = p));

    // 容器 200×40，锚点 (0.25, 0.5) → 本地坐标 (50, 20)。
    await tapControl(
      tester,
      find.byKey(const ValueKey('probe.box')),
      anchor: const Offset(0.25, 0.5),
    );

    expect(tapped, isNotNull);
    expect(
      tapped!.dx,
      closeTo(50, 1.0),
      reason: '锚点 x=0.25 应命中 200px 宽控件的 50px 处',
    );
    expect(tapped!.dy, closeTo(20, 1.0));
  });

  testWidgets('tapControl 无锚点时点中心', (tester) async {
    Offset? tapped;
    await tester.pumpWidget(_Probe(onTapAt: (p) => tapped = p));

    await tapControl(tester, find.byKey(const ValueKey('probe.box')));

    expect(tapped!.dx, closeTo(100, 1.0));
    expect(tapped!.dy, closeTo(20, 1.0));
  });

  testWidgets('完整外壳可依次导航 liveprog/chain/plugins 并打开设置', (tester) async {
    final model = await pumpAuraApp(
      tester,
      size: const Size(1280, 860),
      page: AuraTestPage.liveprog,
    );
    expect(model.visiblePage.value, AppPage.liveprog);
    expect(find.byType(LiveprogPage), findsOneWidget);

    await ensureAuraTestPage(tester, model, page: AuraTestPage.chain);
    expect(model.visiblePage.value, AppPage.chain);
    expect(find.byType(ChainPage), findsOneWidget);

    await ensureAuraTestPage(tester, model, page: AuraTestPage.plugins);
    expect(model.visiblePage.value, AppPage.plugins);
    expect(find.byType(PluginsPage), findsOneWidget);

    await ensureAuraTestPage(tester, model, page: AuraTestPage.settings);
    expect(find.byType(SettingsPage), findsOneWidget);

    // 设置是对话框；返回普通步骤时必须先关闭它，且复用同一个 model。
    await ensureAuraTestPage(tester, model, page: AuraTestPage.effects);
    expect(find.byType(SettingsPage), findsNothing);
    expect(model.visiblePage.value, AppPage.effects);
    expect(identical(model.visiblePage.value, AppPage.effects), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏 plugins 走顶栏兜底，liveprog/chain 走底栏', (tester) async {
    final model = await pumpAuraApp(
      tester,
      size: const Size(390, 844),
      page: AuraTestPage.plugins,
    );
    expect(model.visiblePage.value, AppPage.plugins);
    expect(find.byType(PluginsPage), findsOneWidget);

    await ensureAuraTestPage(tester, model, page: AuraTestPage.liveprog);
    expect(model.visiblePage.value, AppPage.liveprog);
    await ensureAuraTestPage(tester, model, page: AuraTestPage.chain);
    expect(model.visiblePage.value, AppPage.chain);
    expect(tester.takeException(), isNull);
  });

  test('expectParamValue 数值容差与布尔等值', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    setParamValue(model, 'gate.threshold', -30.5);
    expectParamValue(model, 'gate.threshold', -30.5);
    expect(
      () => expectParamValue(model, 'gate.threshold', -30.0),
      throwsA(isA<TestFailure>()),
    );
    setParamValue(model, 'gate.enable', true);
    expectParamValue(model, 'gate.enable', true);
    expect(
      () => expectParamValue(model, 'gate.enable', false),
      throwsA(isA<TestFailure>()),
    );
  });

  test('ValueSlider.fractionForValue 线性与对数映射', () {
    ValueSlider make({
      required double min,
      required double max,
      required String unit,
    }) => ValueSlider(
      label: 'x',
      value: min,
      defaultValue: min,
      min: min,
      max: max,
      unit: unit,
      onChanged: (_) {},
    );
    final linear = make(min: -60, max: 0, unit: 'dB');
    expect(linear.isLogScale, isFalse);
    expect(linear.fractionForValue(-60), closeTo(0, 1e-9));
    expect(linear.fractionForValue(-30), closeTo(0.5, 1e-9));
    expect(linear.fractionForValue(0), closeTo(1, 1e-9));
    final log = make(min: 40, max: 400, unit: 'Hz');
    expect(log.isLogScale, isTrue);
    expect(log.fractionForValue(40), closeTo(0, 1e-9));
    expect(log.fractionForValue(400), closeTo(1, 1e-9));
    expect(
      log.fractionForValue(160),
      closeTo(math.log(160 / 40) / math.log(400 / 40), 1e-9),
    );
  });

  testWidgets('dragControl 按 valueTo 精确拖到 Slider 轨道位置', (tester) async {
    var value = 10.0;
    await tester.pumpWidget(
      MaterialApp(
        theme: withAuraExtension(
          buildAuraTheme(AuraThemeId.auraDark),
          auraDark,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 60,
              child: StatefulBuilder(
                builder: (context, setState) => Slider(
                  key: const ValueKey('probe.slider'),
                  value: value,
                  min: 0,
                  max: 100,
                  divisions: 100,
                  onChanged: (v) => setState(() => value = v),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await dragControl(
      tester,
      find.byKey(const ValueKey('probe.slider')),
      valueFrom: 10,
      valueTo: 70,
    );
    expect(value, closeTo(70, 1e-6));
  });

  testWidgets('dragControl 对 ValueSlider 对数刻度按值映射', (tester) async {
    var value = 40.0;
    await tester.pumpWidget(
      MaterialApp(
        theme: withAuraExtension(
          buildAuraTheme(AuraThemeId.auraDark),
          auraDark,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 500,
              height: 80,
              child: StatefulBuilder(
                builder: (context, setState) => ValueSlider(
                  label: 'freq',
                  controlId: 'param.probe.freq',
                  value: value,
                  defaultValue: 40,
                  min: 40,
                  max: 400,
                  step: 1,
                  unit: 'Hz',
                  onChanged: (v) => setState(() => value = v),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await dragControl(
      tester,
      find.byKey(const ValueKey('param.probe.freq')),
      valueFrom: 40,
      valueTo: 160,
    );
    expect(value, closeTo(160, 1e-6));
  });
}
