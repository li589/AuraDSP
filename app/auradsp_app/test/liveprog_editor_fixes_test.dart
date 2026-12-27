/*
 * liveprog_editor_fixes_test.dart — 针对用户反馈的五大编辑器问题的针对性回归测试
 *
 * 1. sample 段复合操作符不损坏为字面量 $1
 * 2. APO 转换脚本不产生 srate 只读变量赋值
 * 3. 函数内部及大括号/括号块的层级缩进（2 空格软 Tab）
 * 4. 错误行行内红色背景/波浪线与行号栏红色标识联动
 */

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/liveprog/equalizer_apo_parser.dart';
import 'package:auradsp_app/core/liveprog/rbj_biquad_generator.dart';
import 'package:auradsp_app/features/liveprog/eel_editor_support.dart';
import 'package:auradsp_app/features/liveprog/find_replace_bar.dart';
import 'package:auradsp_app/features/liveprog/line_number_gutter.dart';
import 'package:auradsp_app/features/liveprog/sliders/liveprog_sliders_panel.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/features/shell.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';

import 'dart:ui';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final AppLocalizations _zh = lookupAppLocalizations(const Locale('zh'));

Widget _wrap(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: Scaffold(body: child),
);

void main() {
  group('Liveprog Editor Bugfix Regressions', () {
    test('1. EelFormatter 不再将复合赋值（*=, +=, == 等）损坏为字面量 \$1', () {
      const src = '''@sample
spl0 *= gain_l;
spl1 *= gain_r;
x == 48000;
''';
      final formatted = EelFormatter.format(src);
      expect(formatted.contains(r'$1'), isFalse, reason: '不得包含字面量 \$1');
      expect(formatted.contains('spl0 *= gain_l;'), isTrue);
      expect(formatted.contains('spl1 *= gain_r;'), isTrue);
      expect(formatted.contains('x == 48000;'), isTrue);
    });

    test('2. RbjBiquadGenerator 不再生成 srate 只读赋值，Linter 零警告', () {
      final config = EqualizerApoParser.parse('''
Preamp: -4.5 dB
Filter 1: ON PK Fc 32 Hz Gain 3 dB Q 1.41
Filter 2: ON PK Fc 64 Hz Gain 2 dB Q 1.41
Filter 3: ON PK Fc 1000 Hz Gain -2.5 dB Q 2.0
''');
      final code = RbjBiquadGenerator.generate(config: config);

      expect(code.contains('srate ='), isFalse, reason: '不得给系统只读变量 srate 赋值');
      expect(code.contains('spl0 *= gain_l;'), isTrue);
      expect(code.contains('spl1 *= gain_r;'), isTrue);

      // 通过 EelFormatter 格式化后，代码仍然合法
      final formatted = EelFormatter.format(code);
      expect(formatted.contains(r'$1'), isFalse);

      // Linter 检查应为 0 错误
      final issues = EelLinter.lint(_zh, formatted);
      expect(issues.where((i) => i.message.contains('srate')), isEmpty);
      expect(issues.where((i) => i.blocking), isEmpty);
    });

    test('3. 函数内部及控制块自动 2 空格软 Tab 缩进，不再全部顶格', () {
      const unformatted = '''@init
function calc_peak(freq, q, gain_db) instance(b0, b1, b2, a1, a2) (
w0 = 2 * PI * freq / srate;
alpha = sin(w0) / (2 * q);
this.b0 = b0;
);
@sample
spl0 *= gain_l;
''';
      final formatted = EelFormatter.format(unformatted);
      final lines = formatted.split('\n');

      final fnIdx = lines.indexWhere((l) => l.startsWith('function'));
      expect(fnIdx >= 0, isTrue);
      // 函数第一行语句应缩进 2 空格
      expect(lines[fnIdx + 1].startsWith('  '), isTrue);
      // 闭合 ); 恢复顶格
      final closeIdx = lines.indexWhere((l) => l.startsWith(');'));
      expect(closeIdx > fnIdx, isTrue);
      expect(lines[closeIdx], ');');
    });

    testWidgets('4. 错误行行号栏醒目标红与行内飘红联动', (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);

      var selected = 0;
      await tester.pumpWidget(
        _wrap(
          LineNumberGutter(
            editorScrollCtrl: scroll,
            geometry: EditorLineMetrics(
              tops: List<double>.generate(5, (i) => i * 20.0),
              heights: List<double>.filled(5, 20.0),
              lineAdvance: 20.0,
            ),
            errorLines: const {3},
            activeLine: 2,
            onSelectLine: (ln) => selected = ln,
          ),
        ),
      );

      // 验证第 3 行包含错误图标与红色
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
      expect(find.text('3'), findsOneWidget);

      // 点击第 3 行行号触发跳转
      await tester.tap(find.text('3'));
      await tester.pump();
      expect(selected, 3);
    });

    test('5. 多滑块脚本（如 Hadamard，包含 slider9, 12, 14, 20）Linter 零报错且高亮识别', () {
      const hadamardScript = '''
desc: Hadamard variable delay array

//tags: surround reverb delay

slider1:0.2<0.01,1>Base Delay (s)
slider4:2<0,5>Fb 1
slider5:2<0,5>Fb 2
slider8:30<0,60>VLFO cycle A
slider9:20<0,60>B
slider12:10<1,20>Factor between arrays
slider14:0.01<0,0.5>Modulation depth
slider20:0<-24,24>Gain (dB)
// ____________________________________
@init
slider1=0.20;
slider4=2.00;
slider5=2.00;
slider8=30.00;
slider9=20.00;
slider12=10.00;
slider14=0.01;
slider20=0.00;
// _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _
function HAD()(
  HAD_NORM = 0.5; // 1/sqrt2 * 1/sqrt2
  HAD_LM = 65536;   HAD_LM1 = HAD_LM - 1;
);
// _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _
function HAD_init()(
// delay line tables
  this.d0 = ad; ad+=HAD_LM;  
  this.d1 = ad; ad+=HAD_LM;  
  this.d2 = ad; ad+=HAD_LM;  
  this.d3 = ad; ad+=HAD_LM;
);
// hadamard4 mix x0..3 -> y0.3
function HAD_mix() instance(x0 x1 x2 x3 y0 y1 y2 y3) local(x01 x23)
(
  x01 = x0 + x1;   x23 = x2 + x3;      y0 = x01 + x23;  y2 = x01 - x23;
  x01 = x0 - x1;   x23 = x2 - x3;      y1 = x01 + x23;  y3 = x01 - x23;   
);
// _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _
function HAD_setDelays(ld0 ld1 ld2 ld3)(
  this.ld0 = ld0;  this.ld1 = ld1;  this.ld2 = ld2;  this.ld3 = ld3;
);
// _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _
function HAD_setFBs(fb0 fb1 fb2 fb3)(
  this.fb0 = (1 - fb0) * HAD_NORM; 
  this.fb1 = (1 - fb1) * HAD_NORM; 
  this.fb2 = (1 - fb2) * HAD_NORM; 
  this.fb3 = (1 - fb3) * HAD_NORM;
  this.gi0 = fb0 * HAD_NORM;
  this.gi1 = fb1 * HAD_NORM;
  this.gi2 = fb2 * HAD_NORM;
  this.gi3 = fb3 * HAD_NORM;
);
// x>=0 !!
function HAD_interp(x t l)
local(ix0 ix1 a)(
  ix0 = floor(x);
  a = x - ix0;
  ix0 = ix0 % l;
  ix1 = (ix0 + 1) % l;
  t[ix0] + a * (t[ix1] - t[ix0]);
);
function HAD_aProc(in0 in1 in2 in3)
instance( d0  d1  d2  d3
         ld0 ld1 ld2 ld3
         ldf0 ldf1 ldf2 ldf3
         fb0 fb1 fb2 fb3 
         gi0 gi1 gi2 gi3
          x0  x1  x2  x3 
          y0  y1  y2  y3 c)
local(cp)
(
ldf0 += 0.0001 * (ld0 - ldf0);
ldf1 += 0.0001 * (ld1 - ldf1);
ldf2 += 0.0001 * (ld2 - ldf2);
ldf3 += 0.0001 * (ld3 - ldf3);
// Input and feedback
d0[c] = fb0 * y0 + in0 * gi0;
d1[c] = fb1 * y1 + in1 * gi1;
d2[c] = fb2 * y2 + in2 * gi2;
d3[c] = fb3 * y3 + in3 * gi3;
// delay lines output to matrix inputs
cp = c + HAD_LM;
x0 = HAD_interp(cp - ldf0, d0, HAD_LM);
x1 = HAD_interp(cp - ldf1, d1, HAD_LM);
x2 = HAD_interp(cp - ldf2, d2, HAD_LM);
x3 = HAD_interp(cp - ldf3, d3, HAD_LM);
// matrix mix
this.HAD_mix();
c = (c + 1) & HAD_LM1;
);
HAD();
h1.HAD_init();
h2.HAD_init();
function VLFO_proc()
instance(p dp s c)(
  p += dp;
  p > \$pi ? p -= 2 * \$pi;
  s = sin(p);
  c = cos(p);
);
gain = 2 ^ (slider20 / 6);
sl4 = 1 / (1 + slider4);
sl5 = 1 / (1 + slider5);
_sl12 = 1 / slider12;
sl0 = srate * slider1;
//"chorus"
vlfo1.dp = 1.13 * (slider12 / slider8) * 2*\$pi / srate;
vlfo2.dp = 0.90 * (slider12 / slider9) * 2*\$pi / srate;
//"reverb"
vlfo3.dp = (1 / slider8) * 2*\$pi / srate;
vlfo4.dp = (1 / slider9) * 2*\$pi / srate;
// First array, chorus style
h1.HAD_setFBs(sl4, sl4, 1.17 * sl4, 1.27 * sl4);
// Second array, reverb style
h2.HAD_setFBs(sl5, sl5, 1.27 * sl5, 1.30 * sl5);
d1_0 = 0.3 * sl0 * _sl12;
d1_1 = 0.4 * sl0 * _sl12;
d1_2 = 1.5 * sl0 * _sl12;
d1_3 = 2.0 * sl0 * _sl12;
d2_0 = 1.13 * sl0;
d2_1 = 0.83 * sl0;
d2_2 = 1.32 * sl0;
d2_3 = 0.57 * sl0;
@sample
// chorus unit
// inputs and feedback from the reverb array
h1.HAD_aProc( spl0,  spl1, 0.49 * h2.y2, 0.49 * h2.y3);
// reverb unit
h2.HAD_aProc(h1.y0, h1.y1, h1.y2, h1.y3);
// VLFOs
vlfo1.VLFO_proc();
vlfo2.VLFO_proc();
vlfo3.VLFO_proc();
vlfo4.VLFO_proc();
// Delay modulation of the chorus delays
h1.HAD_setDelays(
  d1_0 * (1 + slider14 * vlfo1.s), 
  d1_1 * (1 + slider14 * vlfo2.s), 
  d1_2 * (1 + slider14 * vlfo1.c), 
  d1_3 * (1 + slider14 * vlfo2.c));
// Delay modulation of the reverb delays
h2.HAD_setDelays(
  d2_0 * (1 + slider14 * vlfo3.s), 
  d2_1 * (1 + slider14 * vlfo4.c), 
  d2_2 * (1 + slider14 * vlfo3.s), 
  d2_3 * (1 + slider14 * vlfo4.c));
// _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _
spl0 = gain * (h2.y0 + h1.y0 + h1.x0);
spl1 = gain * (h2.y1 - h1.y1 + h1.x1);
''';
      // 1. Linter 应当完全通过（零报错）
      final issues = EelLinter.lint(_zh, hadamardScript);
      expect(issues, isEmpty, reason: 'Hadamard 脚本合法，Linter 不得产生任何假警报');

      // 2. 自适应解析器成功提取所有 8 个滑块
      final sliders = EelSliderParser.parse(hadamardScript);
      expect(sliders.containsKey(1), isTrue);
      expect(sliders.containsKey(4), isTrue);
      expect(sliders.containsKey(5), isTrue);
      expect(sliders.containsKey(8), isTrue);
      expect(sliders.containsKey(9), isTrue);
      expect(sliders.containsKey(12), isTrue);
      expect(sliders.containsKey(14), isTrue);
      expect(sliders.containsKey(20), isTrue);

      // 3. 宿主滑块全面支持 1..64
      expect(sliders[1]!.isHostSlider, isTrue);
      expect(sliders[8]!.isHostSlider, isTrue);
      expect(sliders[9]!.isHostSlider, isTrue);
      expect(sliders[20]!.isHostSlider, isTrue);
    });

    testWidgets('6. 非 APO 模式下多声道目标立即可用（不残留 APO 禁用态）', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.audioMode = 'sysapo';
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();
      expect(find.text(_zh.lpMcApoUnsupported), findsOneWidget);

      // 页面在 IndexedStack 中保活，模式在外部切离 APO 后必须即时刷新。
      model.audioMode = 'vaio';
      model.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text(_zh.lpMcApoUnsupported), findsNothing);

      await tester.tap(find.byKey(const ValueKey('liveprog.target.mc')));
      await tester.pumpAndSettle();
      expect(find.text(_zh.lpMcHint), findsOneWidget);
      expect(find.text(_zh.lpMcApoUnsupported), findsNothing);
    });

    testWidgets('7. LiveprogPage 初始化与重开恢复正在编辑的代码而非默认模板', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      const customEditingCode = '''@init
my_test_var = 42;

@sample
spl0 = spl0 * 0.5;
spl1 = spl1 * 0.5;
''';
      // 模拟上次关闭软件前正在编辑的草稿
      model.lpDraftCode = customEditingCode;

      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      // 验证编辑器展现的是草稿内容，而不是 LiveprogLibrary.template
      expect(find.textContaining('my_test_var = 42;'), findsOneWidget);
      expect(find.textContaining('Gain (dB)'), findsNothing);

      // 验证在界面编辑修改时，实时同步更新 model.lpDraftCode
      final textField = find.byType(TextField);
      expect(textField, findsOneWidget);
      await tester.enterText(textField, '''@init
draft_v2 = 99;

@sample
spl0 = 0;
''');
      await tester.pump();
      expect(model.lpDraftCode, contains('draft_v2 = 99;'));
    });

    testWidgets('7. LiveprogSlidersPanel 为所有 slider 渲染滑动条且取消无意义按钮', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      final activeSliders = <int, EelSliderMeta>{
        1: const EelSliderMeta(
          index: 1,
          rawName: 'slider1',
          displayName: 'Base Delay (s)',
          defaultVal: 0.2,
          minVal: 0.01,
          maxVal: 1.0,
          isHostSlider: true,
        ),
        9: const EelSliderMeta(
          index: 9,
          rawName: 'slider9',
          displayName: 'VLFO Cycle B',
          defaultVal: 20.0,
          minVal: 0.0,
          maxVal: 60.0,
          isHostSlider: true,
        ),
        20: const EelSliderMeta(
          index: 20,
          rawName: 'slider20',
          displayName: 'Gain (dB)',
          defaultVal: 0.0,
          minVal: -24.0,
          maxVal: 24.0,
          isHostSlider: true,
        ),
      };

      await tester.pumpWidget(
        _wrap(LiveprogSlidersPanel(model: model, activeSliders: activeSliders)),
      );
      await tester.pumpAndSettle();

      // 1. 验证 slider1, slider9, slider20 全部渲染了带名称的真实滑动条
      expect(find.text('Base Delay (s)'), findsOneWidget);
      expect(find.text('slider1'), findsOneWidget);
      expect(find.text('VLFO Cycle B'), findsOneWidget);
      expect(find.text('slider9'), findsOneWidget);
      expect(find.text('Gain (dB)'), findsOneWidget);
      expect(find.text('slider20'), findsOneWidget);

      // 全部为真实 Slider，共 3 个 Slider
      expect(find.byType(Slider), findsNWidgets(3));

      // 2. 验证“自适应”、“全部8槽”等按钮已彻底移除
      expect(find.textContaining('全部 8 槽'), findsNothing);
      expect(find.textContaining('All 8 slots'), findsNothing);
      expect(find.textContaining('展开全部 8 槽滑块'), findsNothing);
      expect(find.textContaining('Expand all 8 sliders'), findsNothing);

      // 3. 验证无滑块时的清爽空状态提示
      await tester.pumpWidget(
        _wrap(LiveprogSlidersPanel(model: model, activeSliders: const {})),
      );
      await tester.pumpAndSettle();

      expect(find.text(_zh.lpNoScriptSliders), findsOneWidget);
      expect(find.textContaining('展开全部 8 槽滑块'), findsNothing);
    });

    testWidgets('8. 行号栏采用单一直驱虚拟化视口，零额外滑动条，点击精准跳转', (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);

      int selectedLine = 0;
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            height: 400,
            child: LineNumberGutter(
              editorScrollCtrl: scroll,
              geometry: EditorLineMetrics(
                tops: List<double>.generate(100, (i) => i * 19.0),
                heights: List<double>.filled(100, 19.0),
                lineAdvance: 19.0,
              ),
              errorLines: const {3, 10},
              activeLine: 5,
              onSelectLine: (ln) => selectedLine = ln,
              fontSize: 11.5,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 验证行号栏没有生成任何 Scrollbar 或 ListView
      expect(find.byType(Scrollbar), findsNothing);
      expect(find.byType(ListView), findsNothing);
      expect(
        find.descendant(
          of: find.byType(LineNumberGutter),
          matching: find.byType(Scrollable),
        ),
        findsNothing,
      );

      // 点击第 1 行文字
      await tester.tap(find.text('1'));
      await tester.pumpAndSettle();
      expect(selectedLine, 1);

      // 点击第 4 行文字
      await tester.tap(find.text('4'));
      await tester.pumpAndSettle();
      expect(selectedLine, 4);
    });

    testWidgets('窄屏全屏编辑器关闭后不留下滚动控制器异常', (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pump();

      await tester.tap(find.byIcon(Icons.fullscreen_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(TextField), findsNWidgets(2));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('9. 编辑器 Ctrl+滚轮缩放与左上角单符号一键复原按钮联动', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      // 初始默认状态下，单符号复原按钮不出现
      expect(find.byIcon(Icons.restart_alt_rounded), findsNothing);

      // 找到编辑器区域
      final editorFinder = find.byType(TextField);
      expect(editorFinder, findsOneWidget);

      // 模拟按住 Ctrl 键并向上滚轮（放大）
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      final center = tester.getCenter(editorFinder);
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(center));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, -100)));
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      // 此时字号变大，左上角浮现单符号复原按钮
      expect(find.byIcon(Icons.restart_alt_rounded), findsOneWidget);

      // 点击复原按钮
      await tester.tap(find.byIcon(Icons.restart_alt_rounded));
      await tester.pumpAndSettle();

      // 复原后按钮自动消失
      expect(find.byIcon(Icons.restart_alt_rounded), findsNothing);
    });

    testWidgets('10. 验证滚动过程中行号与代码行 Y 坐标绝对一致无漂移且行号栏无滑动条', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpDraftCode = List.generate(100, (i) => 'val$i = $i;').join('\n');

      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      // 验证行号栏中绝对没有第二个 Scrollable/Scrollbar
      expect(
        find.descendant(
          of: find.byType(LineNumberGutter),
          matching: find.byType(Scrollable),
        ),
        findsNothing,
      );

      final editableFinder = find.byType(EditableText);
      final editableState = tester.state<EditableTextState>(editableFinder);
      final scroll = editableState.widget.scrollController!;

      // TST2-44：读 gutter 真实几何（旧版只断言算术恒等式）。
      Finder lineNum(String n) => find.descendant(
            of: find.byType(LineNumberGutter),
            matching: find.text(n),
          );
      double relTop(String n) =>
          tester.getTopLeft(lineNum(n)).dy -
          tester.getTopLeft(find.byType(LineNumberGutter)).dy;

      expect(lineNum('12'), findsOneWidget);
      final before = relTop('12');

      // 模拟向下滚动 200px
      scroll.jumpTo(200.0);
      await tester.pump();

      expect(lineNum('12'), findsOneWidget);
      expect(lineNum('13'), findsOneWidget);
      final after = relTop('12');
      // 行号随编辑器滚动 1:1 平移，无累积漂移。
      expect(after - before, closeTo(-200.0, 0.5),
          reason: '滚动 200px 后第 12 行行号必须恰好上移 200px');
      // 绝对位置：contentPadding(AuraSpace.md) + 11 个行高 - 滚动量；
      // 行高由相邻行号间距实测，不假设字号/行高常量。
      final lineAdvance = relTop('13') - after;
      expect(lineAdvance, greaterThan(0));
      expect(
        after,
        closeTo(AuraSpace.md + 11 * lineAdvance - 200.0, 1.0),
        reason: '第 12 行行号 Y 必须与代码行同坐标系',
      );
    });

    testWidgets('11. 行号 strut 与编辑器字号严格同步，A+ 缩放后行号与代码行仍对齐', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpDraftCode = List.generate(40, (i) => 'line$i = $i;').join('\n');

      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      final gutter = find.byType(LineNumberGutter);
      Text gutterNum(String n) => tester.widget<Text>(
        find.descendant(of: gutter, matching: find.text(n)),
      );
      double gutterStep() =>
          tester
              .getTopLeft(find.descendant(of: gutter, matching: find.text('2')))
              .dy -
          tester
              .getTopLeft(find.descendant(of: gutter, matching: find.text('1')))
              .dy;
      EditableText editor() =>
          tester.widget<EditableText>(find.byType(EditableText).first);

      // 初始：行号保留小字号，但 strut 复用编辑器 codeStyle 字号与 height 1.5
      expect(gutterNum('1').style!.fontSize, closeTo(11.5, 0.01));
      expect(gutterNum('1').strutStyle!.fontSize, closeTo(12.5, 0.01));
      expect(gutterNum('1').strutStyle!.height, 1.5);
      expect(gutterNum('1').strutStyle!.forceStrutHeight, isTrue);
      expect(
        gutterNum('1').strutStyle!.fontSize,
        closeTo(editor().style.fontSize!, 0.01),
      );
      expect(gutterStep(), closeTo(12.5 * 1.5, 0.5));

      // 点击 A+：行号 strut 必须随代码字号同步到 13.0，行步进与代码行高一致
      await tester.tap(find.byIcon(Icons.text_increase_rounded));
      await tester.pumpAndSettle();

      expect(editor().style.fontSize, closeTo(13.0, 0.01));
      expect(gutterNum('1').style!.fontSize, closeTo(12.0, 0.01));
      expect(gutterNum('1').strutStyle!.fontSize, closeTo(13.0, 0.01));
      expect(gutterNum('1').strutStyle!.height, 1.5);
      expect(gutterStep(), closeTo(13.0 * 1.5, 0.5));
    });

    testWidgets('12. 查找栏输入/下一个/上一个都将编辑区视口滚动到当前匹配', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpDraftCode = List.generate(140, (i) {
        if (i == 0 || i == 70 || i == 139) return 'hit = $i;';
        return 'val$i = $i;';
      }).join('\n');

      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      await tester.tap(find.text(_zh.lpMenuEdit));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_zh.lpEditFindReplace));
      await tester.pumpAndSettle();
      expect(find.byType(FindReplaceBar), findsOneWidget);

      final editorField = find.byWidgetPredicate(
        (w) => w is TextField && w.expands == true && w.maxLines == null,
      );
      final editorState = tester.state<EditableTextState>(
        find.descendant(of: editorField, matching: find.byType(EditableText)),
      );
      final scroll = editorState.widget.scrollController!;

      final findInput = find
          .descendant(
            of: find.byType(FindReplaceBar),
            matching: find.byType(TextField),
          )
          .first;
      await tester.enterText(findInput, 'hit');
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(0, 0.5));

      final down = find.descendant(
        of: find.byType(FindReplaceBar),
        matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
      );
      final up = find.descendant(
        of: find.byType(FindReplaceBar),
        matching: find.byIcon(Icons.keyboard_arrow_up_rounded),
      );

      // 下一个：第 71 行离顶很远，视口必须真正滚动
      await tester.tap(down);
      await tester.pumpAndSettle();
      final offsetAtMiddle = scroll.offset;
      expect(offsetAtMiddle, greaterThan(100));

      // 下一个：第 140 行继续向下（可能贴底但不得回退到顶部）
      await tester.tap(down);
      await tester.pumpAndSettle();
      final offsetAtEnd = scroll.offset;
      expect(offsetAtEnd, greaterThanOrEqualTo(offsetAtMiddle - 0.5));

      // 上一个：回到第 71 行，视口必须回到中间位置
      await tester.tap(up);
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(offsetAtMiddle, 1.5));
    });

    testWidgets('13. 展开全屏编辑器底栏实时更新 [行, 列]/字符，并同组提供 A-/A+/复位', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpDraftCode = '@init\nspl0 = 0;\n';

      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.fullscreen_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final dialog = find.byType(Dialog);
      expect(dialog, findsOneWidget);
      final fullscreenField = find.descendant(
        of: dialog,
        matching: find.byType(TextField),
      );
      expect(fullscreenField, findsOneWidget);

      expect(
        find.descendant(
          of: dialog,
          matching: find.byIcon(Icons.text_decrease_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.byIcon(Icons.text_increase_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.byKey(const ValueKey('liveprog.fontReset')),
        ),
        findsNothing,
      );

      // 输入两行文本：选区落在第 2 行第 3 列，底栏必须跟随 controller 实时更新
      await tester.enterText(fullscreenField, 'ab\ncd');
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: dialog, matching: find.text(_zh.libLnCol(2, 3))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text(_zh.lpChars(5))),
        findsOneWidget,
      );

      // 全屏内 A+ 后同组出现复位按钮，点击复位后消失
      await tester.tap(
        find.descendant(
          of: dialog,
          matching: find.byIcon(Icons.text_increase_rounded),
        ),
      );
      await tester.pumpAndSettle();
      final resetBtn = find.descendant(
        of: dialog,
        matching: find.byKey(const ValueKey('liveprog.fontReset')),
      );
      expect(resetBtn, findsOneWidget);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      expect(resetBtn, findsNothing);
    });

    testWidgets('14. 桌面平台（visualDensity=compact）行号与代码行首行严格对齐', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpDraftCode = 'line1 = 1;\nline2 = 2;\nline3 = 3;';
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      final gutter = find.byType(LineNumberGutter);
      final editableState = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      final renderEditable = editableState.renderEditable;
      final line2Offset = model.lpDraftCode!.indexOf('line2');
      final caretRect = renderEditable.getLocalRectForCaret(
        TextPosition(offset: line2Offset),
      );
      final codeTop = renderEditable
          .localToGlobal(caretRect.topLeft)
          .dy;
      final gutterTop = tester
          .getTopLeft(
            find.descendant(of: gutter, matching: find.text('2')),
          )
          .dy;
      expect(
        gutterTop,
        closeTo(codeTop, 1.0),
        reason: '桌面 compact 密度下行号 2 必须与代码第 2 行同顶',
      );
    });

    testWidgets('15. 编辑器滚动条位于右侧独立槽位，不覆盖代码视口', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpDraftCode = List.generate(80, (i) => 'val$i = $i;').join('\n');
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      final field = find.byWidgetPredicate(
        (w) => w is TextField && w.expands == true && w.maxLines == null,
      );
      final editableState = tester.state<EditableTextState>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      final scrollbar = find.byWidgetPredicate(
        (w) =>
            w is Scrollbar &&
            w.controller == editableState.widget.scrollController,
      );
      expect(scrollbar, findsOneWidget);
      expect(
        find.descendant(of: field, matching: find.byType(Scrollbar)),
        findsNothing,
        reason: 'TextField 视口内不得再叠加默认滚动条',
      );
      final fieldRect = tester.getRect(field);
      final barRect = tester.getRect(scrollbar);
      expect(
        barRect.right - fieldRect.right,
        greaterThanOrEqualTo(12.0 - 0.5),
        reason: '代码区右侧必须留出滚动条独立槽位',
      );
    });

    testWidgets('16. 编译失败胶囊右侧原文右对齐，底部指标左对齐、状态右对齐', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpDraftCode = '@init\nx = 1;\n@sample\nspl0 = x;';
      model.lpStatus = -1;
      model.lpError = 'liveprog worker timeout after 10000ms (op=compile)';
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      final errText = find.textContaining('liveprog worker timeout');
      expect(errText, findsOneWidget);
      final capsule = find
          .ancestor(of: errText, matching: find.byType(Container))
          .first;
      expect(
        tester.getRect(errText).right,
        closeTo(tester.getRect(capsule).right - 10.0, 1.0),
        reason: '顶部编译失败胶囊的英文原文必须贴右对齐',
      );

      final statusText = find.text(_zh.lpStatusError);
      final lnCol = find.text(_zh.libLnCol(1, 1));
      final chars = find.text(_zh.lpChars(model.lpDraftCode!.length));
      expect(statusText, findsOneWidget);
      expect(lnCol, findsOneWidget);
      expect(chars, findsOneWidget);
      final metricsWrap = find
          .ancestor(of: lnCol, matching: find.byType(Wrap))
          .first;
      expect(
        tester.widget<Wrap>(metricsWrap).alignment,
        WrapAlignment.start,
        reason: '坐标/字数/字号按钮必须左对齐',
      );
      final statusBar = find.byKey(const ValueKey('liveprog-status-bar'));
      final statusBadge = find.byKey(const ValueKey('liveprog-status-badge'));
      expect(statusBar, findsOneWidget);
      expect(statusBadge, findsOneWidget);
      final statusRect = tester.getRect(statusText);
      final lnRect = tester.getRect(lnCol);
      expect(
        (statusRect.center.dy - lnRect.center.dy).abs(),
        lessThan(4.0),
        reason: '编译状态与坐标/字数/字号按钮应同行显示',
      );
      expect(
        tester.getRect(statusBadge).right,
        closeTo(tester.getRect(statusBar).right, 1.0),
        reason: '状态胶囊必须贴右缘',
      );
      expect(
        lnRect.left,
        closeTo(tester.getRect(metricsWrap).left, 1.0),
        reason: '坐标指标必须贴左缘',
      );
      final plusButton = find
          .ancestor(
            of: find.byIcon(Icons.text_increase_rounded),
            matching: find.byType(IconButton),
          )
          .first;
      expect(
        tester.getRect(plusButton).right,
        lessThanOrEqualTo(tester.getRect(statusBadge).left),
        reason: '字号按钮属于左侧指标组，不得越过右侧状态',
      );
    });

    testWidgets('17. 窄屏底部状态行不溢出且指标左对齐、状态右对齐', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.lpDraftCode = '@init\nx = 1;\n@sample\nspl0 = x;';
      model.lpStatus = -1;
      model.lpError = 'compile failed';
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final statusText = find.text(_zh.lpStatusError);
      expect(statusText, findsOneWidget);
      final lnCol = find.text(_zh.libLnCol(1, 1));
      final metricsWrap = find
          .ancestor(of: lnCol, matching: find.byType(Wrap))
          .first;
      expect(tester.widget<Wrap>(metricsWrap).alignment, WrapAlignment.start);
      final statusBar = find.byKey(const ValueKey('liveprog-status-bar'));
      final statusBadge = find.byKey(const ValueKey('liveprog-status-badge'));
      expect(
        tester.getRect(statusBadge).right,
        closeTo(tester.getRect(statusBar).right, 1.0),
      );
      expect(
        tester.getRect(lnCol).left,
        closeTo(tester.getRect(metricsWrap).left, 1.0),
      );
    });

    testWidgets('18. 超大脚本切页不重建脚本页（TickerMode 切换仅探针重建）', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      final code =
          '@sample\n${'spl0 = spl0 * 0.5 + sin(2*PI*440*t) * 0.1; ' * 1000}';
      model.lpDraftCode = code;
      model.lpStatus = -1;
      model.lpError = 'compile failed';

      var builds = 0;
      final prev = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is LiveprogPage) builds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prev);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: AppShell(model: model),
        ),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('shell.railNav.liveprog')),
      );
      await tester.pump();
      expect(find.byType(LiveprogPage), findsOneWidget);
      expect(builds, 1, reason: '首次进入脚本页只构建一次');

      for (var i = 0; i < 3; i++) {
        await tester.tap(
          find.byKey(const ValueKey<String>('shell.railNav.effects')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey<String>('shell.railNav.liveprog')),
        );
        await tester.pump();
      }
      expect(
        builds,
        1,
        reason: '超大脚本切页不得重建整页（TickerMode 变化只应重建零尺寸探针）',
      );
      expect(model.lpDraftCode, code);
    });

    testWidgets('19. 超大脚本首次进入脚本页不再逐 token 高亮（首帧预算）', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      final code =
          '@sample\n${'spl0 = spl0 * 0.5 + sin(2*PI*440*t) * 0.1; ' * 2500}';
      expect(code.length, greaterThan(32 * 1024));
      model.lpDraftCode = code;
      model.lpStatus = -1;
      model.lpError = 'compile failed';

      final sw = Stopwatch()..start();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: AppShell(model: model),
        ),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('shell.railNav.liveprog')),
      );
      await tester.pump();
      sw.stop();
      expect(find.byType(LiveprogPage), findsOneWidget);
      expect(
        sw.elapsedMilliseconds,
        lessThan(5000),
        reason: '超大脚本首次进入应走轻量高亮路径（旧逐 token 实现约 11s）',
      );
    });
  });
}
