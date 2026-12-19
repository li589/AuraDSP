/*
 * liveprog_components_test.dart — Liveprog IDE 核心交互组件与弹窗 UI 测试
 */

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/code_outline_panel.dart';
import 'package:auradsp_app/features/liveprog/console/liveprog_console_panel.dart';
import 'package:auradsp_app/features/liveprog/eel_editor_support.dart';
import 'package:auradsp_app/features/liveprog/eel_manual_panel.dart';
import 'package:auradsp_app/features/liveprog/equalizer_apo_dialog.dart';
import 'package:auradsp_app/features/liveprog/find_replace_bar.dart';
import 'package:auradsp_app/features/liveprog/new_script_wizard_dialog.dart';
import 'package:auradsp_app/features/liveprog/sliders/liveprog_sliders_panel.dart';
import 'package:auradsp_app/features/liveprog/toolbar/liveprog_ide_toolbar.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: locale,
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: Scaffold(body: child),
);

/// 点击一个禁用态控件并证明点击真的落在其矩形内（TST2-47）。
///
/// 旧写法带 warnIfMissed:false 点击后断言回调未触发：
/// 按钮移位/被遮挡/finder 失效时点击为空操作也通过。这里先
/// ensureVisible、断言命中点在控件矩形内、断言祖先 IgnorePointer
/// 确实在拦截（生产禁用机制），再 tapAt 中心点。
Future<void> _tapDisabled(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  final rect = tester.getRect(finder);
  expect(rect.contains(rect.center), isTrue);
  final ignorePointers = tester
      .widgetList<IgnorePointer>(
        find.ancestor(of: finder, matching: find.byType(IgnorePointer)),
      )
      .toList();
  expect(
    ignorePointers.any((w) => w.ignoring),
    isTrue,
    reason: '禁用态必须由 IgnorePointer(ignoring: true) 拦截，'
        '否则点击未触发可能只是没点中',
  );
  await tester.tapAt(rect.center);
  await tester.pumpAndSettle();
}

void main() {
  group('Liveprog IDE Components UI Tests', () {
    testWidgets('FindReplaceBar 查找、导航与单处/全部替换功能验证', (tester) async {
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ctrl = TextEditingController(
        text: 'gain = 1.0; spl0 *= gain; spl1 *= gain;',
      );
      var modifiedCount = 0;

      await tester.pumpWidget(
        _wrap(
          FindReplaceBar(
            codeController: ctrl,
            onTextModified: () => modifiedCount++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // hint 与 UI 标签同口径（非 mono）且与左侧搜索图标垂直居中；输入文本保持 mono
      final findFieldWidget = tester.widget<TextField>(
        find.byType(TextField).first,
      );
      expect(findFieldWidget.style!.fontFamily, 'AuraMono');
      expect(findFieldWidget.decoration!.hintStyle!.fontFamily, isNot('AuraMono'));
      final searchIcon = find.byIcon(Icons.search_rounded);
      expect(searchIcon, findsOneWidget);
      expect(
        (tester.getCenter(searchIcon).dy -
                tester.getCenter(find.byType(TextField).first).dy)
            .abs(),
        lessThan(1.5),
        reason: '搜索图标与查找输入框必须垂直居中',
      );

      // 输入查找关键字 'gain'
      final findInput = find.byType(TextField).first;
      await tester.enterText(findInput, 'gain');
      await tester.pumpAndSettle();

      // 验证匹配数量 (3 of 3)
      expect(find.text('1 of 3'), findsOneWidget);

      // 查找下一个与上一个
      final nextBtn = find.byIcon(Icons.keyboard_arrow_down_rounded);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();
      expect(find.text('2 of 3'), findsOneWidget);

      final prevBtn = find.byIcon(Icons.keyboard_arrow_up_rounded);
      await tester.tap(prevBtn);
      await tester.pumpAndSettle();
      expect(find.text('1 of 3'), findsOneWidget);

      // 替换第一处为 'volume'
      final replaceInput = find.byType(TextField).at(1);
      await tester.enterText(replaceInput, 'volume');
      await tester.pumpAndSettle();

      final replaceBtn = find.widgetWithText(TextButton, 'Replace');
      await tester.tap(replaceBtn);
      await tester.pumpAndSettle();

      expect(ctrl.text, startsWith('volume = 1.0;'));
      expect(modifiedCount, 1);
      expect(find.text('1 of 2'), findsOneWidget);

      // 全部替换剩余的 'gain' 为 'volume'
      final replaceAllBtn = find.widgetWithText(TextButton, 'Replace All');
      await tester.tap(replaceAllBtn);
      await tester.pumpAndSettle();

      expect(ctrl.text, 'volume = 1.0; spl0 *= volume; spl1 *= volume;');
      expect(modifiedCount, 2);
    });

    testWidgets('窄屏查找条：1/N 计数、命中高亮回写且不溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ctrl = EelSyntaxTextEditingController(text: 'gain gain');
      await tester.pumpWidget(
        _wrap(FindReplaceBar(codeController: ctrl)),
      );
      await tester.pumpAndSettle();

      // 区分大小写按钮在窄屏 iconBtn 的方形约束内仍须单行水平显示
      expect(find.text('Aa'), findsOneWidget);
      expect(
        tester.getSize(find.text('Aa')).height,
        lessThan(20),
        reason: 'Aa 不得被窄约束挤成 A/a 两行',
      );

      await tester.enterText(find.byType(TextField).first, 'gain');
      await tester.pumpAndSettle();

      expect(find.text('1/2'), findsOneWidget);
      expect(ctrl.searchMatches.length, 2);
      expect(ctrl.activeSearchMatch, 0);

      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await tester.pumpAndSettle();
      expect(find.text('2/2'), findsOneWidget);
      expect(ctrl.activeSearchMatch, 1);

      expect(tester.takeException(), isNull);
    });

    test('CodeOutlinePanel 符号提取与行号解析', () {
      const code = '''slider1:1.0<0,2,0.01>Master Volume
slider2:1000<20,20000,10>Cutoff Hz

@init
function process_gain(x) instance(gain) (
  x * gain;
);
gain = slider1;

@sample
spl0 = process_gain(spl0);
spl1 = process_gain(spl1);
''';

      final outline = CodeOutlinePanel.extractOutline(code);
      expect(outline.length, 5);

      expect(outline[0].kind, OutlineKind.slider);
      expect(outline[0].label, 'slider1');
      expect(outline[0].line, 1);

      expect(outline[1].kind, OutlineKind.slider);
      expect(outline[1].label, 'slider2');
      expect(outline[1].line, 2);

      expect(outline[2].kind, OutlineKind.section);
      expect(outline[2].label, '@init');
      expect(outline[2].line, 4);

      expect(outline[3].kind, OutlineKind.function);
      expect(outline[3].label, 'process_gain');
      expect(outline[3].line, 5);

      expect(outline[4].kind, OutlineKind.section);
      expect(outline[4].label, '@sample');
      expect(outline[4].line, 10);
    });

    testWidgets('CodeOutlinePanel 列表项渲染与点击交互', (tester) async {
      tester.view.physicalSize = const Size(300, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var jumpedLine = 0;
      const code = '''@init
srate = 48000;
@sample
spl0 = spl0;
''';

      await tester.pumpWidget(
        _wrap(
          CodeOutlinePanel(
            code: code,
            activeLine: 3,
            onSelectLine: (ln) => jumpedLine = ln,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('@init'), findsOneWidget);
      expect(find.text('@sample'), findsOneWidget);

      await tester.tap(find.text('@init'));
      await tester.pumpAndSettle();
      expect(jumpedLine, 1);
    });

    testWidgets('控制台在 360px 下头部收缩且不产生横向溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(
        _wrap(
          LiveprogConsolePanel(
            model: model,
            isCompiling: false,
            activeSliders: const {},
            issues: const [],
            onGotoLine: (_) {},
            onClose: () {},
          ),
          locale: const Locale('zh'),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(LiveprogConsolePanel)).width, 360);
      final metrics = find.textContaining('Hz · ');
      expect(metrics, findsOneWidget);
      expect(find.textContaining('VM:'), findsNothing);
      expect(tester.widget<Text>(metrics).textAlign, TextAlign.right);
    });

    testWidgets('EqualizerApoDialog 在 360px 下上下堆叠输入与预览', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrap(const EqualizerApoDialog(), locale: const Locale('zh')),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final input = tester.getRect(find.byType(TextField).first);
      final preview = tester.getRect(find.byType(SelectableText).first);
      expect(input.width, greaterThan(250));
      expect(input.top, lessThan(preview.top));
    });

    testWidgets('EqualizerApoDialog 预设解析与即时双栏预览', (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrap(const EqualizerApoDialog()));
      await tester.pumpAndSettle();

      // 验证标题与默认滤波器数量
      expect(find.text('Import EqualizerAPO Preset (.txt)'), findsOneWidget);
      expect(find.text('Detected 4 filters'), findsOneWidget);
      expect(find.text('Preamp: -4.5 dB'), findsOneWidget);

      // 验证声道互换与极性反转开关存在
      expect(find.text('Swap Channels'), findsOneWidget);
      expect(find.text('Invert Polarity'), findsOneWidget);
      // 导入按钮位于对话框底部左侧（与右下取消/填入分离）
      expect(find.text('Import APO File'), findsOneWidget);

      // 勾选极性反转（TST2-47：不用 warnIfMissed 掩盖落空，
      // 先 ensureVisible 再真实点击，并断言预览真的多了反相代码）
      expect(find.textContaining('spl0 = -spl0;'), findsNothing);
      await tester.ensureVisible(find.text('Invert Polarity'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invert Polarity'));
      await tester.pumpAndSettle();

      // 预览区域渲染了 EEL2 脚本且含极性反转段
      expect(find.textContaining('process_biquad'), findsWidgets);
      expect(find.textContaining('spl0 = -spl0;'), findsWidgets);
      expect(find.textContaining('spl1 = -spl1;'), findsWidgets);

      // 验证仅 Preamp 时生成极简代码且显示纯前级增益模式
      final editorField = find.byType(TextField).first;
      await tester.enterText(editorField, 'Preamp: -6.0 dB\n');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.text('Detected 0 filters'), findsOneWidget);
      expect(find.text('Preamp Only Mode (No Filters)'), findsOneWidget);
      expect(find.textContaining('process_biquad'), findsNothing);
      expect(find.textContaining('spl0 *= gain_l;'), findsWidgets);

      // 验证格式错误时显示左下角语法报错
      await tester.enterText(editorField, 'Filter 1: ON INVALID_PARAM\n');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.textContaining('Syntax issue on line 1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });

    testWidgets('EqualizerApoDialog 摘要开关同排且导入按钮贴左下', (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrap(const EqualizerApoDialog(), locale: const Locale('zh')),
      );
      await tester.pumpAndSettle();

      final filtersRect = tester.getRect(find.text('检测到 4 个滤波器'));
      final preampRect = tester.getRect(find.text('前级增益: -4.5 dB'));
      final swapRect = tester.getRect(find.text('声道互换'));
      final invertRect = tester.getRect(find.text('极性反转'));
      expect(swapRect.center.dy, closeTo(filtersRect.center.dy, 2));
      expect(preampRect.center.dy, closeTo(filtersRect.center.dy, 2));
      expect(invertRect.center.dy, closeTo(filtersRect.center.dy, 2));

      final dialog = tester.getRect(find.byType(AlertDialog));
      final importBtn = tester.getRect(
        find.widgetWithText(OutlinedButton, '导入APO文件'),
      );
      expect(importBtn.left, lessThan(dialog.center.dx - 80));
      expect(importBtn.bottom, greaterThan(dialog.center.dy));
      expect(
        tester.getRect(find.text('取消')).right,
        greaterThan(dialog.center.dx),
      );
    });

    testWidgets('EelManualPanel 80+ 函数浏览、搜索过滤与展开卡片', (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? insertedSnippet;
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 900,
            height: 700,
            child: EelManualPanel(
              onInsertSnippet: (snippet) => insertedSnippet = snippet,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 检查手册总数
      expect(find.textContaining(' / '), findsWidgets);

      // 搜索 'FIRProcess'
      final searchInput = find.byType(TextField);
      await tester.enterText(searchInput, 'FIRProcess');
      await tester.pumpAndSettle();

      expect(find.text('FIRInit / FIRProcess'), findsOneWidget);

      // 点击展开卡片
      await tester.tap(find.text('FIRInit / FIRProcess'));
      await tester.pumpAndSettle();

      // 检查参数与代码插入按钮
      expect(find.text('Parameters'), findsOneWidget);
      expect(find.text('Insert into Editor'), findsOneWidget);

      await tester.tap(find.text('Insert into Editor'));
      await tester.pumpAndSettle();

      expect(insertedSnippet, isNotNull);
      expect(insertedSnippet, contains('FIRProcess'));
    });

    testWidgets('NewScriptWizardDialog 模板选择与预览切换', (tester) async {
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrap(const NewScriptWizardDialog()));
      await tester.pumpAndSettle();

      expect(find.text('Script Templates'), findsOneWidget);
      expect(find.text('Basic Passthrough & Gain Trim'), findsWidgets);
      expect(find.text('Mid/Side Stereo Widener'), findsWidgets);

      // 切换到立体声模板
      await tester.tap(find.text('Mid/Side Stereo Widener').first);
      await tester.pumpAndSettle();

      // 预览包含 M/S 编码代码
      expect(
        find.textContaining('mid = (spl0 + spl1) * INV_SQRT2'),
        findsOneWidget,
      );
    });

    testWidgets('LiveprogIdeToolbar 7大按钮渲染与编译互锁验证', (tester) async {
      tester.view.physicalSize = const Size(1200, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var toggleApplyCalled = false;
      var compileCalled = false;
      LiveprogFileAction? fileAction;
      LiveprogEditAction? editAction;

      // 1. 测试 isCodeDirty 为 true 时，应用按钮置灰禁用
      await tester.pumpWidget(
        _wrap(
          LiveprogIdeToolbar(
            isApplied: false,
            isCompiling: false,
            isCodeDirty: true,
            isConsoleOpen: false,
            isOutlineOpen: false,
            isFindReplaceOpen: false,
            isEditorExpanded: false,
            onToggleApply: () => toggleApplyCalled = true,
            onCompile: () => compileCalled = true,
            onFileAction: (act) => fileAction = act,
            onOpenLibrary: () {},
            onEditAction: (act) => editAction = act,
            onOpenManual: () {},
            onToggleConsole: () {},
            onToggleEditorExpand: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Apply'), findsOneWidget);
      expect(find.text('Compile'), findsOneWidget);
      expect(find.text('File'), findsOneWidget);
      expect(find.text('Script Library'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Manual'), findsOneWidget);
      expect(find.text('Console'), findsOneWidget);

      // 点击处于禁用态的应用按钮，不应触发回调
      await _tapDisabled(tester, find.text('Apply'));
      expect(toggleApplyCalled, isFalse);

      // 点击编译按钮，应触发回调
      await tester.tap(find.text('Compile'));
      await tester.pumpAndSettle();
      expect(compileCalled, isTrue);

      // 2. 测试 isApplied 为 true 时：允许点击 unapply，但禁止点击编译
      var compileCalledWhenApplied = false;
      await tester.pumpWidget(
        _wrap(
          LiveprogIdeToolbar(
            isApplied: true,
            isCompiling: false,
            isCodeDirty: false,
            hasCompiledSuccessfully: true,
            isConsoleOpen: false,
            isOutlineOpen: false,
            isFindReplaceOpen: false,
            isEditorExpanded: false,
            onToggleApply: () => toggleApplyCalled = true,
            onCompile: () => compileCalledWhenApplied = true,
            onFileAction: (act) => fileAction = act,
            onOpenLibrary: () {},
            onEditAction: (act) => editAction = act,
            onOpenManual: () {},
            onToggleConsole: () {},
            onToggleEditorExpand: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Applied'), findsOneWidget);
      // 点击已应用，应成功触发 unapply 回调
      await tester.tap(find.text('Applied'));
      await tester.pumpAndSettle();
      expect(toggleApplyCalled, isTrue);

      // 应用状态下点击编译按钮，不应触发编译回调
      await _tapDisabled(tester, find.text('Compile'));
      expect(compileCalledWhenApplied, isFalse);

      // 3. 测试文件下拉菜单
      await tester.tap(find.text('File'));
      await tester.pumpAndSettle();

      expect(find.text('New Blank Script'), findsOneWidget);
      expect(find.text('New from Template...'), findsOneWidget);
      expect(find.text('Import APO Preset...'), findsOneWidget);
      expect(find.text('Import EEL Script...'), findsOneWidget);
      expect(find.text('Save As...'), findsOneWidget);

      await tester.tap(find.text('New Blank Script'));
      await tester.pumpAndSettle();
      expect(fileAction, equals(LiveprogFileAction.newBlank));

      // 4. 测试编辑下拉菜单
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      expect(find.text('Find & Replace'), findsOneWidget);
      expect(find.text('Code Outline'), findsOneWidget);
      expect(find.text('Format Code'), findsOneWidget);
      expect(find.text('Scroll to Top'), findsOneWidget);

      await tester.tap(find.text('Scroll to Top'));
      await tester.pumpAndSettle();
      expect(editAction, equals(LiveprogEditAction.scrollToTop));
    });

    testWidgets('LiveprogSlidersPanel 三类切换（脚本参数/输入通道/输出通道）与变量展示验证', (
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
          displayName: 'Octaves Down',
          defaultVal: 1.0,
          minVal: 0.0,
          maxVal: 6.0,
          step: 1.0,
          isHostSlider: true,
        ),
        101: const EelSliderMeta(
          index: 101,
          rawName: 'dBassGain',
          displayName: 'Bass strength (%)',
          defaultVal: 100.0,
          minVal: 0.0,
          maxVal: 100.0,
          step: 1.0,
          isHostSlider: false,
        ),
      };

      await tester.pumpWidget(
        _wrap(LiveprogSlidersPanel(model: model, activeSliders: activeSliders)),
      );
      await tester.pumpAndSettle();

      // 1. 验证 Tab 0: 脚本参数
      expect(find.text('Script Sliders'), findsOneWidget);
      expect(find.text('Input Channels (8)'), findsOneWidget);
      expect(find.text('Output Channels (8)'), findsOneWidget);

      expect(find.text('Octaves Down'), findsOneWidget);
      expect(find.text('slider1'), findsOneWidget);
      expect(find.text('Bass strength (%)'), findsOneWidget);
      expect(find.text('dBassGain'), findsOneWidget);
      expect(find.byType(Slider), findsAtLeastNWidgets(2));

      // 2. 切换到 Tab 1: 输入通道 (8)
      await tester.tap(find.text('Input Channels (8)'));
      await tester.pumpAndSettle();

      expect(find.text('Master Input Gain'), findsOneWidget);
      expect(find.text('FL'), findsOneWidget);
      expect(find.text('FR'), findsOneWidget);
      expect(find.text('C'), findsOneWidget);
      expect(find.text('LFE'), findsOneWidget);
      expect(find.text('SL'), findsOneWidget);
      expect(find.text('SR'), findsOneWidget);
      expect(find.text('BL'), findsOneWidget);
      expect(find.text('BR'), findsOneWidget);

      // 3. 切换到 Tab 2: 输出通道 (8)
      await tester.tap(find.text('Output Channels (8)'));
      await tester.pumpAndSettle();

      expect(find.text('Master Output Gain'), findsOneWidget);
      expect(find.text('FL'), findsOneWidget);
      expect(find.text('FR'), findsOneWidget);
      expect(find.text('C'), findsOneWidget);
      expect(find.text('LFE'), findsOneWidget);
      expect(find.text('SL'), findsOneWidget);
      expect(find.text('SR'), findsOneWidget);
      expect(find.text('BL'), findsOneWidget);
      expect(find.text('BR'), findsOneWidget);

      // 4. 收起面板与展开面板
      final collapseBtn = find.byTooltip('Collapse Panel');
      expect(collapseBtn, findsOneWidget);
      await tester.tap(collapseBtn);
      await tester.pumpAndSettle();

      expect(find.text('Master Output Gain'), findsNothing);

      final expandBtn = find.byTooltip('Expand Panel');
      expect(expandBtn, findsOneWidget);
      await tester.tap(expandBtn);
      await tester.pumpAndSettle();

      expect(find.text('Master Output Gain'), findsOneWidget);
    });
  });
}
