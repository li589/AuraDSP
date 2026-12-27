import 'package:auradsp_app/features/liveprog/eel_editor_support.dart';
import 'package:auradsp_app/features/liveprog/line_number_gutter.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

final AppLocalizations _zh = lookupAppLocalizations(const Locale('zh'));

void main() {
  group('EelLinter', () {
    test('模板代码（正确）→ 0 问题', () {
      const src = '@init\ndbg = 0;\n\n@sample\nspl0 *= slider1;\n';
      expect(EelLinter.lint(_zh, src), isEmpty);
    });

    test('未闭合的 ( → 报告起始行', () {
      const src = '@init\nx = 1;\n@sample\nspl0 *= (slider1;\n';
      final issues = EelLinter.lint(_zh, src);
      expect(issues, isNotEmpty);
      final unclosed =
          issues.where((e) => e.message.contains('未闭合')).toList();
      expect(unclosed, isNotEmpty);
      expect(unclosed.first.line, 4);
    });

    test('多余的 ) → 报告所在行', () {
      const src = '@init\nx = 1;\n@sample\nspl0 = 1);\n';
      final issues = EelLinter.lint(_zh, src);
      expect(issues, isNotEmpty);
      expect(issues.any((e) => e.message.contains('多余的') && e.line == 4),
          isTrue);
    });

    test('嵌套括号跨行：闭合 → 通过', () {
      const src = '@init\nif (a > 0) {\n  b = (c + d) * 2;\n}\n@sample\nspl0 = 1;\n';
      expect(EelLinter.lint(_zh, src), isEmpty);
    });

    test('嵌套括号：} 错配 ) → 报告', () {
      const src = '@init\nif (a) {\n  b = 1)\n@sample\nspl0 = 1;\n';
      final issues = EelLinter.lint(_zh, src);
      expect(issues, isNotEmpty);
    });

    test('字符串里的括号不参与配对', () {
      const src = '@init\nx = 1;\n@sample\ntitle = "(unclosed {\n';
      // 字符串跨行 → 报"字符串未闭合"而不是括号问题
      final issues = EelLinter.lint(_zh, src);
      expect(issues, isNotEmpty);
      expect(issues.any((e) => e.message.contains('字符串')), isTrue);
    });

    test('字符串内闭合括号 → 不误报', () {
      const src = '@init\nx = 1;\n@sample\ns = "( { [";\nspl0 = 1;\n';
      expect(EelLinter.lint(_zh, src), isEmpty);
    });

    test('注释里的括号不参与配对', () {
      const src = '@init\n// ( { [ 未闭合注释\n/* ) } ] */\nx = 1;\n@sample\nspl0 = 1;\n';
      expect(EelLinter.lint(_zh, src), isEmpty);
    });

    test('块注释未闭合 → 报告', () {
      const src = '@init\nx = 1;\n/* 未闭合\n';
      final issues = EelLinter.lint(_zh, src);
      expect(issues, isNotEmpty);
      expect(issues.any((e) => e.message.contains('块注释')), isTrue);
    });
  });

  group('EelLinter 结构预检（v1.2）', () {
    test('缺 @init → blocking', () {
      const src = '@sample\nspl0 = 1;\n';
      final issues = EelLinter.lint(_zh, src);
      final hit =
          issues.where((e) => e.message.contains('@init')).toList();
      expect(hit, isNotEmpty);
      expect(hit.every((e) => e.blocking), isTrue);
    });

    test('缺 @sample → blocking', () {
      const src = '@init\nx = 1;\n';
      final issues = EelLinter.lint(_zh, src);
      expect(
          issues.any(
              (e) => e.blocking && e.message.contains('@sample')),
          isTrue);
    });

    test('空 @init → blocking 且定位到行', () {
      const src = '@init\n@sample\nspl0 = 1;\n';
      final issues = EelLinter.lint(_zh, src);
      // 2026-10-28：文案已改为「初始化段为空（@init …）」，断言改为
      // 匹配 @init 语义（保持「能定位到空 @init 段」的原始意图）。
      final hit =
          issues.where((e) => e.message.contains('@init')).toList();
      expect(hit.length, 1);
      expect(hit.first.blocking, isTrue);
      expect(hit.first.line, 1);
    });

    test('空 @sample → 仅警告（非 blocking）', () {
      const src = '@init\nx = 1;\n@sample\n';
      final issues = EelLinter.lint(_zh, src);
      final hit =
          issues.where((e) => e.message.contains('@sample')).toList();
      expect(hit, isNotEmpty);
      expect(hit.every((e) => !e.blocking), isTrue);
    });

    test('slider9..slider64 均属合法 JSFX/EEL2 滑块变量，不报越界错误', () {
      const src = '@init\nx = 1;\n@sample\nspl0 *= slider9 + slider12 + slider20 + slider64;\n';
      final issues = EelLinter.lint(_zh, src);
      expect(issues, isEmpty);
    });

    test('srate 赋值 → 只读警告；== 比较不误报', () {
      const bad = '@init\nsrate = 48000;\n@sample\nspl0 = 1;\n';
      final badIssues = EelLinter.lint(_zh, bad);
      expect(
          badIssues.any((e) => e.message.contains('srate') && e.line == 2),
          isTrue);
      const ok = '@init\nx = (srate == 48000);\n@sample\nspl0 = 1;\n';
      expect(
          EelLinter.lint(_zh, ok).where((e) => e.message.contains('srate')),
          isEmpty);
    });

    test('注释/字符串里的 @init、slider9、srate 不误报', () {
      const src = '@init\nx = 1;\n// @init slider9 srate = 1\n'
          '/* slider12 srate = 2 */\n@sample\ns = "slider9";\nspl0 = 1;\n';
      expect(EelLinter.lint(_zh, src), isEmpty);
    });
  });

  group('EelFormatter', () {
    test('缩进按花括号与软 Tab 深度（2 空格）', () {
      final out = EelFormatter.format('@init\nif (a) {\nb = 1;\n}\n');
      expect(out, '@init\nif (a) {\n  b = 1;\n}\n');
    });

    test('支持自定义制表符缩进', () {
      final out = EelFormatter.format('@init\nif (a) {\nb = 1;\n}\n', indent: '\t');
      expect(out, '@init\nif (a) {\n\tb = 1;\n}\n');
    });

    test('EEL2 函数括号块与控制块正确缩进', () {
      const src = '''@init
function calc_peak(freq, q, gain_db) instance(b0, b1, b2, a1, a2) (
w0 = 2 * PI * freq / srate;
alpha = sin(w0) / (2 * q);
this.b0 = b0;
);
@sample
spl0 *= gain_l;
spl1 *= gain_r;
''';
      final formatted = EelFormatter.format(src);
      expect(formatted, '''@init
function calc_peak(freq, q, gain_db) instance(b0, b1, b2, a1, a2) (
  w0      = 2 * PI * freq / srate;
  alpha   = sin(w0) / (2 * q);
  this.b0 = b0;
);
@sample
spl0 *= gain_l;
spl1 *= gain_r;
''');
    });

    test('复合操作符 *= += -= /= 格式化不被替换为字面量 \$1', () {
      const src = '@sample\nspl0 *= gain_l;\nspl1 *= gain_r;\nspl0 += 0.5;\n';
      final formatted = EelFormatter.format(src);
      expect(formatted.contains(r'$1'), isFalse);
      expect(formatted.contains('spl0 *= gain_l;'), isTrue);
      expect(formatted.contains('spl1 *= gain_r;'), isTrue);
      expect(formatted.contains('spl0 += 0.5;'), isTrue);
    });

    test('} else { 与 ) : ( 形态保持同级', () {
      final out = EelFormatter.format('@init\nif (a) {\nb = 1;\n} else {\nc = 2;\n}\n');
      expect(out, '@init\nif (a) {\n  b = 1;\n} else {\n  c = 2;\n}\n');
    });

    test('@section 重置深度', () {
      final out = EelFormatter.format('@init\nif (a) {\nb = 1;\n}\n@sample\nspl0 = 1;\n');
      expect(out.contains('\n@sample'), isTrue);
      // @sample 后不应有缩进残留
      final lines = out.split('\n');
      final i = lines.indexOf('@sample');
      expect(lines[i + 1], 'spl0 = 1;');
    });

    test('行尾空白与既有缩进被规范化（@init 后深度 0）', () {
      final out = EelFormatter.format('@init\n    \tspl0 = 1;   \n');
      expect(out, '@init\nspl0 = 1;\n');
    });

    test('不改变行数（可安全恢复光标 offset）', () {
      const src = '@init\nif (a) {\n  b = (1 + 2) * 3;\n}\n';
      expect(EelFormatter.format(src).split('\n').length,
          src.split('\n').length);
    });

    test('APP2-58 字符串内的 = 与 // 不被格式化改写', () {
      const src = '@init\n'
          'printf("x=1 // keep ;  spaces");\n'
          'long_name = 1;\n'
          'b = 2;\n'
          'url = "http://a/b?x=1,2"; // note = here\n'
          'c = 3;\n';
      final out = EelFormatter.format(src);
      expect(out, contains('printf("x=1 // keep ;  spaces");'));
      expect(out, contains('"http://a/b?x=1,2"'));
      expect(out, contains('// note = here'));
    });

    test('空输入不崩', () {
      expect(EelFormatter.format(''), '');
      // 空文本缺两段 → 2 条 blocking 结构问题
      final issues = EelLinter.lint(_zh, '');
      expect(issues.length, 2);
      expect(issues.every((e) => e.blocking), isTrue);
    });
  });

  group('EelSliderParser Tests', () {
    test('解析头部显式声明 slider', () {
      const src = '''
slider1:1.0<0,2,0.01>总音量 (Volume)
slider3:500<20,20000,10>截止频率 (Cutoff)
@init
x = 0;
@sample
spl0 *= slider1;
''';
      final sliders = EelSliderParser.parse(src);
      expect(sliders.containsKey(1), isTrue);
      expect(sliders[1]!.displayName, '总音量 (Volume)');
      expect(sliders[1]!.defaultVal, 1.0);
      expect(sliders[1]!.minVal, 0.0);
      expect(sliders[1]!.maxVal, 2.0);
      expect(sliders[1]!.step, 0.01);

      expect(sliders.containsKey(3), isTrue);
      expect(sliders[3]!.displayName, '截止频率 (Cutoff)');
      expect(sliders[3]!.defaultVal, 500.0);
      expect(sliders[3]!.minVal, 20.0);
      expect(sliders[3]!.maxVal, 20000.0);

      expect(sliders.containsKey(2), isFalse);
    });

    test('解析代码中隐式引用的 slider', () {
      const src = '''
@init
c = 1;
@sample
spl0 = spl0 * slider2 + slider4;
''';
      final sliders = EelSliderParser.parse(src);
      expect(sliders.containsKey(2), isTrue);
      expect(sliders.containsKey(4), isTrue);
      expect(sliders.containsKey(1), isFalse);
      expect(sliders.containsKey(3), isFalse);
    });

    test('解析带注释前缀的 slider、枚举选项与自定义变量声明', () {
      const src = '''
desc: Dynamic Bass Mangler
author: remaincalm.org
//slider1:1<0,6,1>Octaves Down
slider15:1<0,3,1{No,Murky,Confused,Unpleasant}>Attitude
dBassGain:100<0,100,1>Bass strength (%)
freqSplit1:400<1,24000,1>Split 1 (Hz)
@init
x = 0;
@sample
spl0 = spl0;
''';
      final sliders = EelSliderParser.parse(src);
      // slider1 (带 // 前缀)
      expect(sliders.containsKey(1), isTrue);
      expect(sliders[1]!.rawName, 'slider1');
      expect(sliders[1]!.displayName, 'Octaves Down');
      expect(sliders[1]!.defaultVal, 1.0);
      expect(sliders[1]!.isHostSlider, isTrue);

      // slider15 (带枚举，现作为 1..64 宿主滑块支持)
      expect(sliders.containsKey(15), isTrue);
      expect(sliders[15]!.rawName, 'slider15');
      expect(sliders[15]!.displayName, 'Attitude');
      expect(sliders[15]!.enumOptions, ['No', 'Murky', 'Confused', 'Unpleasant']);
      expect(sliders[15]!.isHostSlider, isTrue);

      // 自定义变量
      final customMetas = sliders.values.where((m) => !m.rawName.startsWith('slider')).toList();
      expect(customMetas.length, 2);
      expect(customMetas.any((m) => m.rawName == 'dBassGain' && m.defaultVal == 100.0), isTrue);
      expect(customMetas.any((m) => m.rawName == 'freqSplit1' && m.minVal == 1.0), isTrue);
    });
  });

  group('EelSyntaxTextEditingController Tests', () {
    testWidgets('错误行应用红色背景与波浪线高亮', (tester) async {
      final ctrl = EelSyntaxTextEditingController(
        text: '@init\nx = 1;\n@sample\nspl0 = 1;\n',
      );
      ctrl.errorLines = {2};

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TextField(controller: ctrl),
        ),
      ));

      expect(ctrl.errorLines.contains(2), isTrue);
      expect(ctrl.errorLines.contains(1), isFalse);
    });

    testWidgets('搜索命中应用背景高亮，当前项与非当前项可区分', (tester) async {
      final ctrl = EelSyntaxTextEditingController(
        text: '@init\nx = 1;\n@sample\n',
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TextField(controller: ctrl),
        ),
      ));
      final ctx = tester.element(find.byType(TextField));

      ctrl.setSearchHighlights(const [(0, 5), (13, 20)], 0);
      final span = ctrl.buildTextSpan(
        context: ctx,
        style: const TextStyle(color: Colors.white),
        withComposing: false,
      );

      final backgrounds = <int, Color?>{};
      var offset = 0;
      void walk(InlineSpan s) {
        if (s is! TextSpan) return;
        final text = s.text;
        if (text != null) {
          for (var i = 0; i < text.length; i++) {
            backgrounds[offset + i] = s.style?.backgroundColor;
          }
          offset += text.length;
        }
        for (final child in s.children ?? const <InlineSpan>[]) {
          walk(child);
        }
      }

      walk(span);

      // 当前命中（@init）与普通命中（@sample）都必须有背景色，且不同。
      expect(backgrounds[0], isNotNull);
      expect(backgrounds[13], isNotNull);
      expect(backgrounds[0], isNot(equals(backgrounds[13])));
      // 未命中位置保持无背景。
      expect(backgrounds[6], isNull);

      ctrl.clearSearchHighlights();
      expect(ctrl.searchMatches, isEmpty);
    });

    test('errorLines 内容不变时不重复通知', () {
      final ctrl = EelSyntaxTextEditingController(text: '@init\nx = 1;\n');
      var notifications = 0;
      ctrl.addListener(() => notifications++);

      ctrl.errorLines = {2};
      expect(notifications, 1);
      ctrl.errorLines = {2};
      expect(notifications, 1);
      ctrl.errorLines = {3};
      expect(notifications, 2);
      ctrl.dispose();
    });

    testWidgets('buildTextSpan 缓存命中并随错误行/查找命中失效', (tester) async {
      final ctrl = EelSyntaxTextEditingController(
        text: '@init\nx = 1;\n@sample\nspl0 = 1;\n',
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TextField(controller: ctrl)),
      ));
      final ctx = tester.element(find.byType(TextField));
      const style = TextStyle(color: Colors.white);

      final first = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );
      final second = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );
      expect(identical(first, second), isTrue);

      ctrl.errorLines = {2};
      final withError = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );
      expect(identical(first, withError), isFalse);

      ctrl.setSearchHighlights(const [(0, 5)], 0);
      final withSearch = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );
      expect(identical(withError, withSearch), isFalse);
      ctrl.dispose();
    });

    testWidgets('超大脚本关闭逐 token 高亮但保留错误行/查找命中', (tester) async {
      final big = '@sample\nline2\n${'spl0 = spl0 * 0.5; ' * 3000}';
      expect(big.length, greaterThan(EelSyntaxTextEditingController.maxSyntaxHighlightChars));
      final ctrl = EelSyntaxTextEditingController(text: big);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TextField(controller: ctrl)),
      ));
      final ctx = tester.element(find.byType(TextField));
      const style = TextStyle(color: Colors.white);

      final plain = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );
      expect(plain.text, big, reason: '超大脚本无错误/搜索时应退化为单个纯文本 span');

      ctrl.errorLines = {2};
      ctrl.setSearchHighlights(const [(0, 7)], 0);
      final span = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );
      expect(span.children, isNotNull);
      expect(span.children!.length, lessThan(20),
          reason: '超大脚本只按错误行/查找边界分段，不逐 token 生成数万 span');

      final backgrounds = <int, Color?>{};
      var offset = 0;
      void walk(InlineSpan s) {
        if (s is! TextSpan) return;
        final text = s.text;
        if (text != null) {
          for (var i = 0; i < text.length; i++) {
            backgrounds[offset + i] = s.style?.backgroundColor;
          }
          offset += text.length;
        }
        for (final child in s.children ?? const <InlineSpan>[]) {
          walk(child);
        }
      }
      walk(span);
      expect(backgrounds[0], isNotNull, reason: '查找命中仍需高亮');
      expect(backgrounds[8], isNotNull, reason: '错误行仍需红色背景');
      expect(backgrounds[20], isNull, reason: '普通行不应被染色');
      ctrl.dispose();
    });

    testWidgets('超长单行仍能快速算出有限行高', (tester) async {
      final metrics = EditorLineMetrics.compute(
        text: 'a' * 50000,
        style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
        strutStyle: const StrutStyle(fontSize: 12, height: 1.2),
        textWidth: 400,
        textScaler: TextScaler.noScaling,
        fallbackLineAdvance: 14.4,
      );
      expect(metrics.tops, [0.0]);
      expect(metrics.heights.single, greaterThan(0));
      expect(metrics.heights.single.isFinite, isTrue);
      expect(metrics.lineAdvance, greaterThan(0));
    });
  });
}
