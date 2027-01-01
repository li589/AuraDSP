// RV22-APP-19..24/25..32 回归：Preamp 合法域、Fc/Q 下限、EEL freq 钳制、
// 解析前闸门与 issue 聚合、0 滤波器+不支持指令禁用 Apply、矮高/窄屏无溢出。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/liveprog/equalizer_apo_parser.dart';
import 'package:auradsp_app/core/liveprog/rbj_biquad_generator.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/equalizer_apo_dialog.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

String _gen(String text) =>
    RbjBiquadGenerator.generate(config: EqualizerApoParser.parse(text));

Future<void> _openDialog(
  WidgetTester tester,
  String text, {
  Size size = const Size(1200, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey<String>('open.apo'),
              onPressed: () => EqualizerApoDialog.show(ctx, initialText: text),
              child: const Text('apo'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey<String>('open.apo')));
  await tester.pumpAndSettle();
}

ElevatedButton _apply(WidgetTester tester) => tester.widget<ElevatedButton>(
      find.ancestor(
        of: find.text('填入编辑器'),
        matching: find.byType(ElevatedButton),
      ),
    );

void main() {
  group('RV22-APP-19 Preamp 合法域', () {
    test('单行超界拒收并记 outOfRange，不进累加', () {
      final c = EqualizerApoParser.parse('Preamp: 400 dB\nPreamp: -3 dB\n');
      expect(c.globalPreamp, -3);
      expect(c.issues.single.kind, ApoIssueKind.outOfRange);
      expect(c.issues.single.line, 1);
    });

    test('累加超界拒收该行，保留此前累加', () {
      final c = EqualizerApoParser.parse(
        'Preamp: 30 dB\nPreamp: 30 dB\nPreamp: -70 dB\n',
      );
      expect(c.globalPreamp, 30);
      expect(c.issues, hasLength(2));
      expect(
        c.issues.every((i) => i.kind == ApoIssueKind.outOfRange),
        isTrue,
      );
    });

    test('声道 Preamp 累加超界整行拒收（原子）', () {
      final c = EqualizerApoParser.parse(
        'Channel: L R\nPreamp: 30 dB\nChannel: L\nPreamp: 30 dB\n',
      );
      expect(c.channelPreamp[ApoChannel.left], 30);
      expect(c.channelPreamp[ApoChannel.right], 30);
      expect(c.issues.single.kind, ApoIssueKind.outOfRange);
    });

    test('400 位数字（Infinity）拒收并记 issue，不静默归零', () {
      final c = EqualizerApoParser.parse('Preamp: ${'9' * 400} dB\n');
      expect(c.globalPreamp, 0);
      expect(c.issues.single.kind, ApoIssueKind.outOfRange);
    });

    test('生成器对直接构造的大值前级钳制，绝不出指数记法', () {
      final code = RbjBiquadGenerator.generate(
        config: const ApoConfiguration(globalPreamp: 1e21),
      );
      expect(code, isNot(contains('e+21')));
      expect(code, contains('g_preamp_db = 40.0;'));
      final neg = RbjBiquadGenerator.generate(
        config: const ApoConfiguration(globalPreamp: -1e21),
      );
      expect(neg, contains('g_preamp_db = -60.0;'));
    });
  });

  group('RV22-APP-20/21 Fc/Q 下限与 EEL 钳制', () {
    test('极小 Fc / Q 拒收 outOfRange', () {
      final q = EqualizerApoParser.parse(
        'Filter 1: ON PK Fc 1000 Hz Gain 3 dB Q 0.0000000000001\n',
      );
      expect(q.filters, isEmpty);
      expect(q.issues.single.kind, ApoIssueKind.outOfRange);

      final fc = EqualizerApoParser.parse(
        'Filter 1: ON LP Fc 0.0000000000001 Hz Q 0.707\n',
      );
      expect(fc.filters, isEmpty);
      expect(fc.issues.single.kind, ApoIssueKind.outOfRange);
    });

    test('下限边界值（Fc=1、Q=0.01）照常导入且不格式化为 0', () {
      final code = _gen('Filter 1: ON PK Fc 1 Hz Gain 3 dB Q 0.01\n');
      expect(code, contains('calc_peak(1.0, 0.01, 3.0)'));
    });

    test('每个 calc_* 入口钳 freq 到 srate*0.49、q 到下限', () {
      final code = _gen(
        'Filter 1: ON LP Fc 96000 Hz Q 0.707\n'
        'Filter 2: ON PK Fc 30000 Hz Gain 3 dB Q 1.41\n',
      );
      final clamps = 'freq = min(max(freq, 1), srate * 0.49);'
          .allMatches(code)
          .length;
      expect(clamps, 7, reason: '7 个 calc_* 全部钳制');
      expect('q = max(q, 0.01);'.allMatches(code).length, 7);
    });

    test('直接构造的极小 Fc/Q 滤波器被生成器丢弃', () {
      final code = RbjBiquadGenerator.generate(
        config: const ApoConfiguration(
          filters: [
            ApoFilter(
              index: 1,
              enabled: true,
              type: ApoFilterType.peaking,
              freq: 1000,
              gainDb: 3,
              q: 1e-13,
              allChannels: true,
              channels: {},
              rawText: '',
            ),
          ],
        ),
      );
      expect(code, isNot(contains('calc_peak(1000.0, 0.0')));
      expect(code, contains('Skipped Invalid Filters: 1'));
    });
  });

  group('RV22-APP-22 解析前闸门与 issue 聚合', () {
    test('超长文本解析前闸住：不解析、单条汇总 issue、标记 inputTooLarge', () {
      final big = 'Filter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n' * 40000;
      final c = EqualizerApoParser.parse(big);
      expect(c.inputTooLarge, isTrue);
      expect(c.filters, isEmpty);
      expect(c.issues, hasLength(1));
      expect(EqualizerApoParser.scanDirectives(big), isEmpty);
    });

    test('行数超限同样闸住（短行洪水）', () {
      final c = EqualizerApoParser.parse('# x\n' * 20000);
      expect(c.inputTooLarge, isTrue);
      expect(c.issues, hasLength(1));
    });

    test('不支持声道段内逐行 skipped 聚合为一条带计数', () {
      final lines = [
        'Channel: RC',
        for (var i = 1; i <= 500; i++)
          'Filter $i: ON PK Fc 1000 Hz Gain 1 dB Q 1.41',
      ];
      final c = EqualizerApoParser.parse(lines.join('\n'));
      final skipped =
          c.issues.where((i) => i.kind == ApoIssueKind.skippedByPolicy);
      expect(skipped, hasLength(1));
      expect(skipped.single.count, 500);
      expect(skipped.single.line, 2);
      expect(skipped.single.lastLine, 501);
    });

    testWidgets('对话框超大输入：显示输入过大、禁用 Apply', (tester) async {
      await _openDialog(tester, '# x\n' * 20000);
      expect(find.textContaining('输入过大'), findsOneWidget);
      expect(_apply(tester).onPressed, isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('RV22-APP-23 0 滤波器 + 不支持指令禁用 Apply', () {
    testWidgets('GraphicEQ 单行：禁用 Apply 并明示未导入滤波器', (tester) async {
      await _openDialog(tester, 'GraphicEQ: 20 0; 1000 6; 20000 0\n');
      expect(_apply(tester).onPressed, isNull);
      expect(find.textContaining('未导入任何滤波器'), findsOneWidget);
    });

    testWidgets('纯前级（无不支持指令）仍可 Apply', (tester) async {
      await _openDialog(tester, 'Preamp: -3 dB\n');
      expect(_apply(tester).onPressed, isNotNull);
    });

    testWidgets('有有效滤波器 + 不支持指令仍可 Apply（部分导入）', (tester) async {
      await _openDialog(
        tester,
        'GraphicEQ: 20 0; 1000 6\n'
        'Filter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1.41\n',
      );
      expect(_apply(tester).onPressed, isNotNull);
    });
  });

  group('RV22-APP-24 矮高/窄屏无溢出', () {
    const withPolicy = 'Device: Speakers\n'
        'Filter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1.41\n'
        'Filter 2: ON PK Fc 2000 Hz Gain 1 dB Q 1.41\n';

    testWidgets('360×640 带策略卡无 overflow、Apply 可达', (tester) async {
      await _openDialog(tester, withPolicy, size: const Size(360, 640));
      expect(tester.takeException(), isNull);
      expect(find.text('填入编辑器'), findsOneWidget);
      final rect = tester.getRect(find.text('填入编辑器'));
      expect(rect.bottom, lessThanOrEqualTo(640));
      expect(rect.right, lessThanOrEqualTo(360));
    });

    testWidgets('640×360 带策略卡无 overflow、Apply 可达', (tester) async {
      await _openDialog(tester, withPolicy, size: const Size(640, 360));
      expect(tester.takeException(), isNull);
      expect(find.text('填入编辑器'), findsOneWidget);
      final rect = tester.getRect(find.text('填入编辑器'));
      expect(rect.bottom, lessThanOrEqualTo(360));
      expect(rect.right, lessThanOrEqualTo(640));
    });
  });

  group('RV22-APP-26/27/28 解析口径', () {
    test('all+显式声道混写整段跳过，纯 all channels 为空集', () {
      final mixed = EqualizerApoParser.parse(
          'Channel: all L\nFilter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n');
      expect(mixed.filters, isEmpty);
      expect(mixed.issues.first.kind, ApoIssueKind.unsupportedChannel);
      final pure = EqualizerApoParser.parse(
          'Channel: all\nFilter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n');
      expect(pure.filters.single.allChannels, isTrue);
      expect(pure.filters.single.channels, isEmpty);
    });

    test('Filter 单位按键校验', () {
      for (final bad in [
        'Filter 1: ON PK Fc 1000 dB Gain 3 dB Q 1.41',
        'Filter 1: ON PK Fc 1000 Hz Gain 3 Hz Q 1.41',
        'Filter 1: ON PK Fc 1000 Hz Gain 3 dB Q 1.41 dB',
      ]) {
        final c = EqualizerApoParser.parse('$bad\n');
        expect(c.filters, isEmpty, reason: bad);
        expect(c.issues.single.kind, ApoIssueKind.malformedSyntax);
      }
      final ok = EqualizerApoParser.parse(
          'Filter 1: ON PK Fc 1 kHz Gain 3 dB Q 1.41\n');
      expect(ok.filters.single.freq, 1000);
    });

    test('Channel/Filter/Preamp 行尾注释可导入，GraphicEQ 分号不误剥', () {
      final c = EqualizerApoParser.parse(
          'Channel: L # left\n'
          'Preamp: -3 dB ; trim\n'
          'Filter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1.41 # peak\n');
      expect(c.filters.single.channels, {ApoChannel.left});
      expect(c.channelPreamp[ApoChannel.left], -3);
      final g = EqualizerApoParser.parse('GraphicEQ: 20 0; 1000 6\n');
      expect(g.issues.single.kind, ApoIssueKind.unsupportedDirective);
    });
  });

  group('RV22-APP-31 droppedRanges/scanDirectives 对账', () {
    test('dropScope Include/Copy 本行计入 droppedRanges', () {
      final c = EqualizerApoParser.parse(
        'Include: x.txt\nFilter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n',
        directivePolicy: ApoDirectivePolicy.dropScope,
      );
      expect(c.filters, hasLength(1));
      expect(c.droppedRanges.single.toString(), '1');
    });

    test('不支持声道段计入 droppedRanges', () {
      final c = EqualizerApoParser.parse(
          'Channel: RC\nFilter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n'
          'Channel: L\nFilter 2: ON PK Fc 2000 Hz Gain 1 dB Q 1\n');
      expect(c.filters, hasLength(1));
      expect(c.droppedRanges.single.toString(), '1-2');
    });

    test('scanDirectives 按策略不多报已丢弃区间内指令', () {
      const text = 'Device: A\nInclude: x.txt\nDevice: B\nCopy: R=L\n';
      expect(
        EqualizerApoParser.scanDirectives(text,
                policy: ApoDirectivePolicy.dropAfter)
            .map((h) => h.line),
        [1],
      );
      expect(
        EqualizerApoParser.scanDirectives(text,
                policy: ApoDirectivePolicy.dropScope)
            .map((h) => h.line),
        [1, 3],
      );
      expect(EqualizerApoParser.scanDirectives(text), hasLength(4),
          reason: '无策略参数保持全列兼容口径');
    });
  });

  group('RV22-APP-32 生成器空声道与门控状态', () {
    ApoFilter emptyCh() => const ApoFilter(
          index: 1,
          enabled: true,
          type: ApoFilterType.peaking,
          freq: 1000,
          gainDb: 3,
          q: 1.41,
          allChannels: false,
          channels: {},
          rawText: '',
        );

    test('立体声：空声道集合计入 skipped', () {
      final code = RbjBiquadGenerator.generate(
          config: ApoConfiguration(filters: [emptyCh()]));
      expect(code, contains('Skipped Invalid Filters: 1'));
      expect(code, contains('Total Active Filters: 0'));
    });

    test('多声道：空声道集合不计 Total，num_ch 变化清历史', () {
      final mc = EqualizerApoParser.parse(
          'Channel: C\nFilter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n');
      final code = RbjBiquadGenerator.generate(
          config: ApoConfiguration(filters: [...mc.filters, emptyCh()]));
      expect(code, contains('Total Active Filters: 1'));
      expect(code, contains('Skipped Invalid Filters: 1'));
      expect(code, contains('(num_ch != prev_num_ch)'));
      expect(code, contains('.x1 = 0'));
    });
  });

  group('RV22-APP-30 对话框语义与清屏确认', () {
    testWidgets('策略单选有 selected 语义；清屏先确认、取消保留输入',
        (tester) async {
      await _openDialog(
        tester,
        'Device: Speakers\nFilter 1: ON PK Fc 1000 Hz Gain 1 dB Q 1\n',
      );
      final semantics = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(RegExp('丢弃之后内容')),
        findsWidgets,
      );
      final node = tester.getSemantics(
        find.bySemanticsLabel(RegExp('丢弃之后内容')).first,
      );
      expect(node.flagsCollection.isSelected.toBoolOrNull(), isTrue,
          reason: '默认 dropAfter 必须有 selected 语义');
      semantics.dispose();

      await tester.tap(find.byIcon(Icons.cleaning_services_rounded));
      await tester.pumpAndSettle();
      expect(find.text('清空输入？'), findsOneWidget,
          reason: '用户内容清屏必须先确认');
      await tester.tap(find.text('取消').last); // 确认框的取消（底层对话框也有一个）
      await tester.pumpAndSettle();
      expect(find.textContaining('Device: Speakers'), findsWidgets,
          reason: '取消后输入保留');
    });
  });
}
