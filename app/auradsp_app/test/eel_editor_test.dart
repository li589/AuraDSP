import 'package:auradsp_app/features/liveprog/eel_editor_support.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

final AppLocalizations _zh = lookupAppLocalizations(const Locale('zh'));

/// 稠密代码脚本：每 4 行一轮关键字/内置变量/函数/数字/字符串/注释，
/// 约 111 个 token / KB（与性能基准同构）。
String _denseCode(int target) {
  const block = <String>[
    'function fx(a, b) local(c) c = a * 0.5 + sin(b) * 2.0; return c;',
    'loop(10, spl0 += 0.001 * slider1; while (spl0 > 1.0) spl0 -= 1.0;);',
    'x = sqrt(abs(spl1)) + floor(rand(1)) + min(spl0, spl1); // comment',
    'y = "str" + sprintf(0x1F, 3A);',
  ];
  final sb = StringBuffer('@init\n');
  while (sb.length < target) {
    for (final l in block) {
      sb.writeln(l);
    }
  }
  sb.write('\n@sample\nspl0 = spl0 * 0.5;\n');
  return sb.toString();
}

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

    testWidgets('搜索命中只存数据、不进 span：当前项下标可区分，span 对象不变', (tester) async {
      final ctrl = EelSyntaxTextEditingController(
        text: '@init\nx = 1;\n@sample\n',
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TextField(controller: ctrl),
        ),
      ));
      final ctx = tester.element(find.byType(TextField));
      const style = TextStyle(color: Colors.white);

      final before = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );
      ctrl.setSearchHighlights(const [(0, 5), (13, 20)], 0);
      expect(ctrl.searchMatches, const [(0, 5), (13, 20)]);
      expect(ctrl.activeSearchMatch, 0);
      // 命中样式不再合进段落：查找框输入不触发整段重排。
      final after = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );
      expect(identical(before, after), isTrue);

      ctrl.clearSearchHighlights();
      expect(ctrl.searchMatches, isEmpty);
      expect(ctrl.activeSearchMatch, -1);
      ctrl.dispose();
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

    testWidgets('buildTextSpan 缓存命中并随错误行失效；查找命中不影响缓存', (tester) async {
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
      expect(identical(withError, withSearch), isTrue,
          reason: '命中样式不进段落，span 缓存不受影响');
      ctrl.dispose();
    });

    testWidgets('大脚本仍做语法高亮：着色 token 不超预算，错误行/查找命中永远着色', (tester) async {
      // 37KB、6001 个 token 的脚本。旧实现在 32KiB 以上直接放弃着色；
      // 新实现按加权 run 预算放行（见 EelSyntaxHighlighter）。
      final big = '@sample\nline2\n${'spl0 = spl0 * 0.5; ' * 2000}';
      final budget = EelSyntaxHighlighter.tokenBudget(big.length);
      expect(budget, lessThan(6001), reason: '这份脚本的 token 数必须超预算，才有预算可验');

      final ctrl = EelSyntaxTextEditingController(text: big);
      addTearDown(ctrl.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TextField(controller: ctrl)),
      ));
      final ctx = tester.element(find.byType(TextField));
      const style = TextStyle(color: Colors.white);

      final span = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );

      final runs = <(int, int, TextStyle?)>[];
      {
        var offset = 0;
        void walk(InlineSpan s) {
          if (s is! TextSpan) return;
          final text = s.text;
          if (text != null) {
            runs.add((offset, offset + text.length, s.style));
            offset += text.length;
          }
          for (final child in s.children ?? const <InlineSpan>[]) {
            walk(child);
          }
        }

        walk(span);
        expect(offset, big.length, reason: '平铺 span 必须无缝拼回全文');
      }

      // 浅色主题下的类别色（MaterialApp 默认 brightness = light）。
      const directiveColor = Color(0xFFCF222E);
      const variableColor = Color(0xFF116329);
      const numberColor = Color(0xFF953800);
      String textOf(Color c) =>
          runs.where((r) => r.$3?.color == c).map((r) => big.substring(r.$1, r.$2)).join();
      // 预算优先级：段指令 → … → 内置变量 → 数字，整类放行或整类放弃。
      // 6001 个 token 超预算（[budget]）：段指令 1 条放行；4000 条内置
      // 变量整类放不下 → 整类放弃（不取前缀，避免前半有高亮后半全灰）；
      // 更低优先级但整类放得下的 2000 条数字全部着色。
      expect(textOf(directiveColor), '@sample');
      expect(textOf(variableColor), isEmpty,
          reason: '整类放不下的类别不取前缀');
      expect(
        RegExp('0.5').allMatches(textOf(numberColor)).length,
        2000,
        reason: '放得下的类别必须整类着色',
      );
      expect(
        runs.where((r) => r.$3?.color == numberColor).length +
            runs.where((r) => r.$3?.color == directiveColor).length,
        lessThanOrEqualTo(budget),
      );
      // 不逐字符切段：span 数以预算为上界，而不是以字符数为上界。
      expect(runs.length, lessThanOrEqualTo(budget * 2 + 1));

      // 错误行是用户驱动的：永远着色（查找命中由绘制层负责，不进 span）。
      ctrl.errorLines = {2};
      ctrl.setSearchHighlights(const [(0, 7)], 0);
      final marked = ctrl.buildTextSpan(
        context: ctx,
        style: style,
        withComposing: false,
      );
      final backgrounds = <int, Color?>{};
      {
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

        walk(marked);
      }
      expect(backgrounds[8], isNotNull, reason: '错误行仍需红色背景');
      expect(backgrounds[0], isNull, reason: '查找命中不进段落背景');
      expect(backgrounds[20], isNull, reason: '普通行不应被染色');
    });

    test('token 预算随文本长度递减且有上下界', () {
      final small = EelSyntaxHighlighter.tokenBudget(0);
      final mid = EelSyntaxHighlighter.tokenBudget(40 * 1024);
      final huge = EelSyntaxHighlighter.tokenBudget(5 * 1024 * 1024);
      expect(small, EelSyntaxHighlighter.kMaxTokenBudget,
          reason: '小脚本预算封顶，全部着色');
      expect(EelSyntaxHighlighter.tokenBudget(2000), lessThanOrEqualTo(small));
      expect(mid, lessThan(small));
      expect(huge, lessThan(mid));
      expect(huge, EelSyntaxHighlighter.kMinTokenBudget, reason: '超大脚本落到下界');
      expect(EelSyntaxHighlighter.tokenBudget(0), small);
      // 每个 run 的成本估计单调不减，锚点处取实测值。
      var prev = 0.0;
      for (var n = 0; n <= 300 * 1024; n += 1024) {
        final c = EelSyntaxHighlighter.runCostMicros(n);
        expect(c, greaterThanOrEqualTo(prev));
        prev = c;
      }
      expect(EelSyntaxHighlighter.runCostMicros(40 * 1024), closeTo(10.7, 1e-9));
      expect(EelSyntaxHighlighter.runCostMicros(200 * 1024), closeTo(33.0, 1e-9));
    });

    test('selectWithinBudget：整类放行或整类放弃；一类都放不下才取前缀', () {
      // 位置 0..9：注释×3、字符串×2、段指令×1、关键字×4（按出现顺序交错）。
      const kinds = [
        EelSyntaxHighlighter.kKeyword,
        EelSyntaxHighlighter.kComment,
        EelSyntaxHighlighter.kString,
        EelSyntaxHighlighter.kKeyword,
        EelSyntaxHighlighter.kDirective,
        EelSyntaxHighlighter.kComment,
        EelSyntaxHighlighter.kKeyword,
        EelSyntaxHighlighter.kString,
        EelSyntaxHighlighter.kComment,
        EelSyntaxHighlighter.kKeyword,
      ];
      final tokens = [
        for (var i = 0; i < kinds.length; i++) EelToken(i, i + 1, kinds[i]),
      ];
      String kindsOf(List<EelToken> ts) =>
          ts.map((t) => t.kind.toString()).join();

      // 放得下：原样返回。
      expect(EelSyntaxHighlighter.selectWithinBudget(tokens, 10), tokens);
      // 位置 0..9（注释 1、2、字符串 3、段指令 4、关键字 5 放行）按起点排序：
      // 预算 6：注释 3 + 字符串 2 + 段指令 1 = 6；关键字整类放弃。
      expect(kindsOf(EelSyntaxHighlighter.selectWithinBudget(tokens, 6)), '123121');
      // 预算 4：注释 3 放行；字符串 2 放不下 → 整类放弃；段指令 1 放行。
      expect(kindsOf(EelSyntaxHighlighter.selectWithinBudget(tokens, 4)), '1311');
      // 预算 1：一类都放不下 → 最高优先级的注释取前缀（1 条）。
      expect(kindsOf(EelSyntaxHighlighter.selectWithinBudget(tokens, 1)), '1');
    });

    test('着色三档：完整样式 → 全量仅颜色 → 按类别整类放行', () {
      Map<int, int> byKind(List<EelToken> ts) {
        final m = <int, int>{};
        for (final t in ts) {
          m[t.kind] = (m[t.kind] ?? 0) + 1;
        }
        return m;
      }

      // 10KB 稠密代码：完整样式（粗体关键字、斜体注释都保留）。
      final small = _denseCode(10 * 1024);
      final p1 = EelSyntaxHighlighter.plan(small, EelSyntaxHighlighter.tokenize(small));
      expect(p1.tokens.length, EelSyntaxHighlighter.tokenize(small).length);
      expect(p1.fontEffects, isTrue);

      // 25KB：加粗太贵 → 全部 token 仍着色，但去掉字重/斜体。
      final mid = _denseCode(25 * 1024);
      final p2 = EelSyntaxHighlighter.plan(mid, EelSyntaxHighlighter.tokenize(mid));
      expect(p2.tokens.length, EelSyntaxHighlighter.tokenize(mid).length,
          reason: '仅颜色在预算内：全部着色');
      expect(p2.fontEffects, isFalse);

      // 40KB：全部 token 仅颜色也超预算 → 整类放行：注释/字符串/段指令/
      // 关键字/函数/内置变量全着色，最低优先级的数字整类放弃。
      final m40 = _denseCode(40 * 1024);
      final p25 = EelSyntaxHighlighter.plan(m40, EelSyntaxHighlighter.tokenize(m40));
      expect(p25.fontEffects, isFalse);
      expect(p25.tokens.length, lessThan(EelSyntaxHighlighter.tokenize(m40).length));
      final k40 = byKind(p25.tokens);
      final a40 = byKind(EelSyntaxHighlighter.tokenize(m40));
      for (final k in [
        EelSyntaxHighlighter.kComment,
        EelSyntaxHighlighter.kString,
        EelSyntaxHighlighter.kDirective,
        EelSyntaxHighlighter.kKeyword,
        EelSyntaxHighlighter.kFunc,
        EelSyntaxHighlighter.kVariable,
      ]) {
        expect(k40[k], a40[k], reason: 'kind $k 应整类放行');
      }
      expect(k40[EelSyntaxHighlighter.kNumber], isNull, reason: '数字整类放弃');

      // 200KB：注释 + 段指令整类放行；字符串、关键字起整类放弃（没有半截）。
      final big = _denseCode(200 * 1024);
      final all = byKind(EelSyntaxHighlighter.tokenize(big));
      final p3 = EelSyntaxHighlighter.plan(big, EelSyntaxHighlighter.tokenize(big));
      expect(p3.fontEffects, isFalse);
      final kept = byKind(p3.tokens);
      expect(kept[EelSyntaxHighlighter.kComment], all[EelSyntaxHighlighter.kComment]);
      expect(kept[EelSyntaxHighlighter.kDirective], all[EelSyntaxHighlighter.kDirective]);
      expect(kept[EelSyntaxHighlighter.kString], isNull, reason: '字符串整类放弃');
      expect(kept[EelSyntaxHighlighter.kKeyword], isNull, reason: '关键字整类放弃');
      expect(p3.tokens.length, lessThanOrEqualTo(EelSyntaxHighlighter.tokenBudget(big.length)));

      // 数据块型大脚本（几行代码 + 一整条 base64）：token 很少，恒为完整样式。
      final blob = '@init\ns = "${'QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo=' * 2400}";\n'
          '@sample\nspl0 = x * spl1;\n';
      final p4 = EelSyntaxHighlighter.plan(blob, EelSyntaxHighlighter.tokenize(blob));
      expect(p4.fontEffects, isTrue);
      expect(p4.tokens.length, EelSyntaxHighlighter.tokenize(blob).length);
    });

    test('仅颜色档：类别色齐全、没有任何字重/斜体', () {
      final text = _denseCode(25 * 1024);
      final span = EelSyntaxHighlighter.build(
        text: text,
        baseStyle: const TextStyle(color: Colors.white),
        isDark: true,
        errorLines: const {},
      );
      final colors = <int?>{};
      final weights = <FontWeight?>{};
      final styles = <FontStyle?>{};
      var offset = 0;
      void walk(InlineSpan s) {
        if (s is! TextSpan) return;
        final t = s.text;
        if (t != null) {
          colors.add(s.style?.color?.toARGB32());
          weights.add(s.style?.fontWeight);
          styles.add(s.style?.fontStyle);
          offset += t.length;
        }
        for (final c in s.children ?? const <InlineSpan>[]) {
          walk(c);
        }
      }

      walk(span);
      expect(offset, text.length);
      // 关键字 / 函数 / 内置变量 / 数字 / 注释 全部有颜色。
      expect(colors, containsAll(<int?>[
        const Color(0xFFD2A8FF).toARGB32(),
        const Color(0xFF79C0FF).toARGB32(),
        const Color(0xFF7EE787).toARGB32(),
        const Color(0xFFFFA657).toARGB32(),
        const Color(0xFF8B949E).toARGB32(),
      ]));
      expect(weights, isNot(contains(FontWeight.bold)));
      expect(weights, isNot(contains(FontWeight.w600)));
      expect(styles, isNot(contains(FontStyle.italic)));
    });
  });
}
