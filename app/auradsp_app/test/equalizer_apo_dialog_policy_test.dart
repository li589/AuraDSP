// EqualizerAPO 导入界面新行为测试（APO-IMP-1 S4/S5，2026-12-21）。
//
// 覆盖：不受支持指令的三策略选择、输出目标徽标、行内着色、数值超限弹提示、
// 多声道脚本返回与能力门控、以及页面按结果切换多声道编辑目标。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/notice.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/equalizer_apo_dialog.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child, {Locale locale = const Locale('zh')}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: locale,
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

const _mcApo = '''
Channel: C
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
''';

const _withDevice = '''
Filter 1: ON PK Fc 1000 Hz Gain -3 dB Q 1.41
Device: Speakers
Filter 2: ON PK Fc 2000 Hz Gain -2 dB Q 1.41
''';

/// 打开对话框并返回其状态。
Future<void> _openDialog(
  WidgetTester tester, {
  String text = '',
  void Function(String message, NoticeLevel level)? onNotice,
  bool allowMultichannel = true,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _wrap(
      EqualizerApoDialog(
        initialText: text,
        onNotice: onNotice,
        allowMultichannel: allowMultichannel,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('不受支持指令 → 显示策略卡（三选一）', (tester) async {
    await _openDialog(tester, text: _withDevice);
    expect(find.text('发现不受支持的指令'), findsOneWidget);
    expect(find.text('丢弃之后内容'), findsOneWidget);
    expect(find.text('丢弃作用域内容'), findsOneWidget);
    expect(find.text('无视限定词，继续导入'), findsOneWidget);
    expect(find.textContaining('将跳过第'), findsOneWidget,
        reason: '应显示实际受影响的行区间');
  });

  testWidgets('策略切换改变导入结果（默认丢弃之后内容 → 无视限定词继续导入）', (tester) async {
    await _openDialog(tester, text: _withDevice);
    final preview = find.byType(SelectableText).first;
    final before = tester.widget<SelectableText>(preview).data!;
    expect(before.contains('2000'), isFalse,
        reason: '默认丢弃之后内容：第 3 行的滤波器不导入');

    await tester.ensureVisible(find.text('无视限定词，继续导入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('无视限定词，继续导入'));
    await tester.pumpAndSettle();
    final after = tester.widget<SelectableText>(preview).data!;
    expect(after.contains('2000'), isTrue,
        reason: '无视限定词后：第 3 行的滤波器应被导入');
  });

  testWidgets('多声道配置 → 目标徽标显示多声道脚本', (tester) async {
    await _openDialog(tester, text: _mcApo);
    expect(find.text('多声道脚本（liveprog.mc）'), findsOneWidget);
    expect(find.text('检测到多声道配置，将生成多声道脚本（liveprog.mc）'),
        findsOneWidget);
  });

  testWidgets('多声道配置且当前模式不支持 → 禁用应用并说明', (tester) async {
    await _openDialog(tester, text: _mcApo, allowMultichannel: false);
    expect(find.text('当前模式不支持多声道脚本，无法导入该配置'), findsOneWidget);
    final apply = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, '填入编辑器'),
    );
    expect(apply.onPressed, isNull, reason: '多声道不可用时不得允许导入');
  });

  testWidgets('数值超限 → 行内着色 + 弹提示', (tester) async {
    final notices = <String>[];
    await _openDialog(
      tester,
      text: 'Filter 1: ON PK Fc 0 Hz Gain 3 dB Q 1.41\n',
      onNotice: (m, level) => notices.add(m),
    );
    expect(notices, isNotEmpty, reason: '超限拒收必须弹提示');
    expect(notices.first, contains('拒收'));

    final field = find.byType(TextField).first;
    final ctrl = tester.widget<TextField>(field).controller!;
    expect(ctrl, isA<ApoInputEditingController>());
    expect((ctrl as ApoInputEditingController).errorLines, contains(1),
        reason: '超限行必须行内着色');
  });

  testWidgets('返回结果带多声道标记', (tester) async {
    ApoDialogResult? result;
    await tester.pumpWidget(
      _wrap(
        Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () async {
              result = await EqualizerApoDialog.show(ctx, initialText: _mcApo);
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('填入编辑器'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.multichannel, isTrue);
    expect(result!.code, contains('Target: multichannel'));
  });

  testWidgets('页面接线：导入多声道 APO → 编辑器切到多声道目标', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    // Windows 默认模式是 sysapo（modeCaps.mcScript=false → 多声道脚本不入参数块），
    // 须切到 vbcallback 才有 MC 能力位。
    model.setAudioMode('vbcallback');
    await tester.pumpWidget(
      _wrap(LiveprogPage(model: model), locale: const Locale('en')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import APO Preset...'));
    await tester.pumpAndSettle();

    // 输入框必须限定在对话框内——页面编辑器也是 TextField，取 first 会写错地方。
    final field = find.descendant(
      of: find.byType(EqualizerApoDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, _mcApo);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load into Editor'));
    await tester.pumpAndSettle();

    expect(find.byType(EqualizerApoDialog), findsNothing);
    expect(find.textContaining('Target: multichannel'), findsWidgets,
        reason: '多声道脚本应写入编辑器');
  });
}
