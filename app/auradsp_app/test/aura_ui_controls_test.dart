// aura_ui_controls_test.dart — 统一滑块刻度与菜单式下拉基类回归。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:auradsp_app/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child) => MaterialApp(
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  group('auraTickPositions', () {
    test('连续无粒度滑块不显示刻度', () {
      expect(auraTickPositions(min: 0, max: 1), isEmpty);
      expect(auraTickPositions(min: -15, max: 15), isEmpty);
    });

    test('divisions 生成等距刻度并包含两端', () {
      expect(
        auraTickPositions(min: 0, max: 1, divisions: 4),
        [0.0, 0.25, 0.5, 0.75, 1.0],
      );
    });

    test('step 生成等距刻度并包含两端', () {
      expect(
        auraTickPositions(min: 0, max: 2, step: 0.5),
        [0.0, 0.25, 0.5, 0.75, 1.0],
      );
    });

    test('对数滑块按真实值换算到对数位置', () {
      final ticks = auraTickPositions(
        min: 20,
        max: 2000,
        step: 20,
        logScale: true,
      );
      expect(ticks.first, 0.0);
      expect(ticks.last, 1.0);
      expect(ticks, contains(closeTo(0.5, 1e-9)));
      for (var i = 1; i < ticks.length; i++) {
        expect(ticks[i], greaterThan(ticks[i - 1]));
      }
    });

    test('刻度过密时抽稀且保留右端点', () {
      final ticks = auraTickPositions(min: 0, max: 1, divisions: 1001);
      expect(ticks.length, lessThanOrEqualTo(202));
      expect(ticks.first, 0.0);
      expect(ticks.last, 1.0);
    });

    test('非法范围返回空列表', () {
      expect(auraTickPositions(min: 1, max: 1, divisions: 4), isEmpty);
      expect(auraTickPositions(min: 2, max: 1, step: 0.1), isEmpty);
    });
  });

  group('滑块滚轮与刻度', () {
    testWidgets('悬停滑块滚轮只改数值，不滚动页面；滑块外仍滚页面', (tester) async {
      final pageCtrl = ScrollController();
      addTearDown(pageCtrl.dispose);
      var value = 0.5;
      await tester.pumpWidget(
        MaterialApp(
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: Scaffold(
            body: SingleChildScrollView(
              controller: pageCtrl,
              child: Column(
                children: [
                  const SizedBox(height: 120),
                  ValueSlider(
                    label: 'Test',
                    value: value,
                    defaultValue: 0.5,
                    min: 0,
                    max: 1,
                    step: 0.01,
                    unit: '',
                    onChanged: (v) => value = v,
                  ),
                  const SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final center = tester.getCenter(find.byType(Slider));
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pumpAndSettle();
      expect(value, lessThan(0.5), reason: '滚轮应修改滑块数值');
      expect(pageCtrl.offset, 0, reason: '悬停滑块时滚轮不得同时滚动页面');

      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: const Offset(20, 540),
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pumpAndSettle();
      expect(pageCtrl.offset, greaterThan(0), reason: '滑块外滚轮仍应滚动页面');
    });

    testWidgets('空间效果等带 step 的滑块显示对比色刻度', (tester) async {
      await tester.pumpWidget(
        _host(
          ValueSlider(
            label: 'Room',
            value: 0.5,
            defaultValue: 0.5,
            min: 0,
            max: 1,
            step: 0.01,
            unit: '%',
            onChanged: (_) {},
          ),
        ),
      );
      final sliderTheme = tester.widget<SliderTheme>(
        find.byType(SliderTheme).last,
      );
      expect(sliderTheme.data.activeTickMarkColor, isNotNull);
      expect(sliderTheme.data.inactiveTickMarkColor, isNotNull);
      final shape = sliderTheme.data.trackShape;
      expect(shape, isA<AuraTickSliderTrackShape>());
      expect(
        (shape as AuraTickSliderTrackShape).tickPositions.length,
        greaterThan(1),
      );
      expect(
        auraTickPositions(
          min: ParamRegistry.spatialRoom.min,
          max: ParamRegistry.spatialRoom.max,
          step: ParamRegistry.spatialRoom.step,
        ).length,
        greaterThan(1),
        reason: '空间效果参数有 step，必须能生成刻度',
      );
    });
  });

  group('AuraMenuDropdown', () {
    testWidgets('显示当前项，选择后回调新值', (tester) async {
      String? changed;
      await tester.pumpWidget(_host(AuraMenuDropdown<String>(
        value: 'a',
        items: const [
          AuraMenuOption('a', 'Alpha'),
          AuraMenuOption('b', 'Beta'),
        ],
        onChanged: (v) => changed = v,
      )));
      expect(find.text('Alpha'), findsOneWidget);

      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      expect(find.text('Beta'), findsOneWidget);

      await tester.tap(find.text('Beta'));
      await tester.pumpAndSettle();
      expect(changed, 'b');
    });

    testWidgets('无回调时禁用且不弹出菜单', (tester) async {
      await tester.pumpWidget(_host(const AuraMenuDropdown<String>(
        value: 'a',
        items: [
          AuraMenuOption('a', 'Alpha'),
          AuraMenuOption('b', 'Beta'),
        ],
        onChanged: null,
      )));
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      expect(find.text('Beta'), findsNothing);
    });

    testWidgets('当前值不在列表时显示 hint', (tester) async {
      await tester.pumpWidget(_host(AuraMenuDropdown<String>(
        value: 'missing',
        hint: 'Custom',
        items: const [AuraMenuOption('a', 'Alpha')],
        onChanged: (_) {},
      )));
      expect(find.text('Custom'), findsOneWidget);
    });
  });
}
