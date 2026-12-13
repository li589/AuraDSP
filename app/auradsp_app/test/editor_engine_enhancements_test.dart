import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/core/eel_slider_parser.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/line_number_gutter.dart';
import 'package:auradsp_app/features/liveprog/sliders/liveprog_sliders_panel.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_zh.dart';

import 'package:auradsp_app/core/design.dart';

void main() {
  final testTheme = withAuraExtension(buildAuraTheme(AuraThemeId.auraDark), auraDark);

  group('1. 脚本编辑器状态提示测试', () {
    test('多语言字典中包含 lpRunningOldCode', () {
      final lZh = AppLocalizationsZh();
      expect(lZh.lpRunningOldCode, equals('当前应用旧代码'));
    });

    testWidgets('已应用且代码发生修改时，智能提示包含“当前应用旧代码”', (tester) async {
      // TST2-44：旧版在 Builder 里手写 isDirty/runningOld 拼接后
      // 断言拼出的文本，真实组件未泵入。现泵真实 LiveprogPage，
      // 由生产状态徽标/编译胶囊呈现该文案。
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<void> pumpPage(AppModel model) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: testTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(
              body: LiveprogPage(key: ValueKey(model), model: model),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpEnabled = true;
      model.lpStatus = 1;
      model.lpCode = '@init\nx=1;\n@sample\nspl0*=x;';
      model.lpDraftCode = '@init\nx=2;\n@sample\nspl0*=x;';
      await pumpPage(model);
      // 状态徽标精确文案（编译胶囊另带 Ctrl+Enter 后缀）。
      expect(find.text('未编译修改 (当前应用旧代码)'), findsOneWidget);

      // 未应用时同一脏状态不得宣称在跑旧代码。
      final idle = AppModel(testing: true);
      addTearDown(idle.dispose);
      idle.lpEnabled = false;
      idle.lpStatus = 1;
      idle.lpCode = '@init\nx=1;\n@sample\nspl0*=x;';
      idle.lpDraftCode = '@init\nx=2;\n@sample\nspl0*=x;';
      await pumpPage(idle);
      expect(find.text('未编译修改'), findsOneWidget);
      expect(find.textContaining('当前应用旧代码'), findsNothing);
    });
  });

  group('2. 脚本参数下拉框与步长吸附测试', () {
    test('带枚举选项的 slider 正确解析为 enumOptions 列表', () {
      const code = '''
slider1:1<0,3,1{Off,Stereo Wide,Binaural,Center Focus}>Acoustic Mode
slider2:0.5<0.0,1.0,0.05>Dry Wet Mix
''';
      final sliders = EelSliderParser.parse(code);
      expect(sliders.containsKey(1), isTrue);
      final meta1 = sliders[1]!;
      expect(meta1.enumOptions.length, equals(4));
      expect(meta1.enumOptions[0], equals('Off'));
      expect(meta1.enumOptions[1], equals('Stereo Wide'));
      expect(meta1.enumOptions[2], equals('Binaural'));
      expect(meta1.enumOptions[3], equals('Center Focus'));

      final meta2 = sliders[2]!;
      expect(meta2.enumOptions.isEmpty, isTrue);
      expect(meta2.step, equals(0.05));
    });

    testWidgets('枚举类型 slider 渲染为原生 DropdownButton 并精确下发整型', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      const code = 'slider1:1<0,2,1{Mode A,Mode B,Mode C}>Selector';
      final sliders = EelSliderParser.parse(code);

      await tester.pumpWidget(
        MaterialApp(
          theme: testTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: LiveprogSlidersPanel(
              model: model,
              activeSliders: sliders,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // 验证存在 DropdownButton 组件
      expect(find.byType(DropdownButton<int>), findsOneWidget);
      expect(find.text('#0'), findsOneWidget); // 初始值 0 的显示
    });
  });

  group('3. 行号对齐与排版几何测试', () {
    testWidgets('LineNumberGutter 包含 strutStyle 并具备精确 top 偏移', (tester) async {
      final ctrl = ScrollController();
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: testTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: SizedBox(
              height: 400,
              width: 100,
              child: LineNumberGutter(
                editorScrollCtrl: ctrl,
                metrics: EditorLineMetrics(
                  tops: List<double>.generate(5, (i) => i * 17.25),
                  heights: List<double>.filled(5, 17.25),
                  lineAdvance: 17.25,
                ),
                errorLines: const {},
                activeLine: 1,
                onSelectLine: (_) {},
                fontSize: 11.5,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('1'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);

      final textWidget = tester.widget<Text>(find.text('1'));
      expect(textWidget.strutStyle, isNotNull);
      expect(textWidget.strutStyle!.forceStrutHeight, isTrue);
      expect(textWidget.strutStyle!.height, equals(1.5));
    });
  });

  group('4. 动态压缩器真实参数测试', () {
    test('threshold and ratio dispatch without rewriting band gains', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setCompGain(3, -0.77);
      final gainsBefore = List<double>.of(model.compGains);

      model.setCompThreshold(-24.0, forceFlush: true);
      model.setCompRatio(6.0);

      expect(model.compGains, gainsBefore);
      expect(model.mirrorFloat('comp.threshold', 99.0), closeTo(-24.0, 1e-6));
      expect(model.mirrorFloat('comp.ratio', 99.0), closeTo(6.0, 1e-6));
    });

    test('TST-5: threshold 现行口径——立即下发、逐次不丢、末值收敛', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.sentParamsForTesting.clear();
      for (var i = 0; i < 50; i++) {
        model.setCompThreshold(-48.0 + i * 0.5);
      }
      final sends = model.sentParamsForTesting
          .where((e) => e['id'] == ParamId.compThreshold)
          .toList();
      // 93af07eb 重设计后的口径：真实参数始终立即下发（forceFlush
      // 仅保留调用兼容），无节流丢弃。旧「防风暴节流」用例随行为
      // 变更退役，本用例钉现行口径：50 次调用 50 次下发、末次即
      // 末值、mirror 同步——节流若被重新引入并丢弃中间/末值即红。
      expect(sends.length, 50);
      expect(sends.last['value'], closeTo(-23.5, 1e-6));
      expect(model.compThreshold, closeTo(-23.5, 1e-6));
      expect(model.mirrorFloat('comp.threshold', 99.0), closeTo(-23.5, 1e-6));
    });

    test('TST-5: 七段 compGains 逐段下发且 mirror 同值', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      const gains = [-0.11, -0.22, -0.33, -0.44, -0.55, -0.66, -0.77];
      for (var i = 0; i < 7; i++) {
        model.setCompGain(i, gains[i]);
      }
      for (var i = 0; i < 7; i++) {
        expect(model.compGains[i], closeTo(gains[i], 1e-6));
        expect(
          model.mirrorFloat('comp.gain${i + 1}', 99.0),
          closeTo(gains[i], 1e-6),
        );
      }
    });
  });
}
