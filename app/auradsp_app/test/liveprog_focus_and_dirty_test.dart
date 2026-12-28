/*
 * liveprog_focus_and_dirty_test.dart — E4 (M-24) / E5 (M-25)，2026-12-21。
 *
 * M-24：全屏编辑器打开后须获得初始焦点；行号跳转 _gotoLine 按当前槽选
 * FocusNode，不再把焦点抢回身后的内嵌编辑器。
 * M-25：库对话框「保存当前」成功后 dirty 归零——紧接着选别的脚本不再
 * 弹放弃确认。
 */
import 'dart:io';

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/library/liveprog_library_dialog.dart';
import 'package:auradsp_app/features/liveprog/line_number_gutter.dart';
import 'package:auradsp_app/features/liveprog/segmented_editor.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('全屏编辑器打开即获焦；行号跳转不抢回内嵌编辑器 (M-24)', (tester) async {
    // 紧凑宽度：工具栏的展开按钮走 _showCompactFullscreenEditor（全屏对话框）。
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
    await tester.pumpAndSettle();

    final inlineField = find.byType(SegmentedCodeEditor).first;
    await tester.enterText(inlineField, 'a=1;\nb=2;\nc=3;\nd=4;\n');
    await tester.pumpAndSettle();
    final inlineNode = tester
        .widget<EditableText>(
            find.descendant(of: inlineField, matching: find.byType(EditableText)))
        .focusNode;

    await tester.tap(find.byTooltip('Fullscreen editor'));
    await tester.pumpAndSettle();

    final dialog = find.byType(Dialog);
    expect(dialog, findsOneWidget);
    final fullscreenField =
        find.descendant(of: dialog, matching: find.byType(SegmentedCodeEditor));
    expect(fullscreenField, findsOneWidget);
    final fullscreenNode = tester
        .widget<EditableText>(find.descendant(
            of: fullscreenField, matching: find.byType(EditableText)))
        .focusNode;
    expect(fullscreenNode.hasFocus, isTrue,
        reason: '全屏编辑器打开后必须取得初始焦点');

    // 点全屏对话框里的行号 3 → _gotoLine(3)。
    final gutter =
        find.descendant(of: dialog, matching: find.byType(LineNumberGutter));
    expect(gutter, findsOneWidget);
    await tester.tap(find.descendant(of: gutter, matching: find.text('3')));
    await tester.pumpAndSettle();

    expect(fullscreenNode.hasFocus, isTrue,
        reason: '行号跳转后焦点必须留在全屏编辑器');
    expect(inlineNode.hasFocus, isFalse,
        reason: '不得把焦点抢回身后的内嵌编辑器');
  });

  testWidgets('库对话框保存当前后 dirty 归零：紧接选其它脚本不弹放弃确认 (M-25)',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final l = lookupAppLocalizations(const Locale('en'));

    // 目标脚本落进沙箱 Local 库。
    final libDir = Directory(LiveprogLibrary.dir)..createSync(recursive: true);
    final targetFile = File('${libDir.path}${Platform.pathSeparator}zz_other_target.eel');
    targetFile.writeAsStringSync('spl0 = 0.25;\n');
    addTearDown(() {
      for (final f in libDir.listSync().whereType<File>()) {
        final n = f.path.split(Platform.pathSeparator).last;
        if (n.startsWith('zz_other_target') || n.startsWith('saved_cur')) {
          try {
            f.deleteSync();
          } catch (_) {}
        }
      }
    });

    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    var savedCb = 0;
    String? selectedName;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => LiveprogLibraryDialog.show(
                ctx,
                model: model,
                currentCode: 'spl0 = 0.75;\n',
                isCodeDirty: true,
                onSelectScript: (text, name) => selectedName = name,
                onSavedCurrent: () => savedCb++,
              ),
              child: const Text('open-lib'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open-lib'));
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pumpAndSettle();
    expect(find.byType(LiveprogLibraryDialog), findsOneWidget);

    // 输入保存名并点「保存当前」（库对话框里有两个输入框：搜索框 + 保存名）。
    final saveField = find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.hintText == l.libShellSaveNameHint);
    expect(saveField, findsOneWidget);
    await tester.enterText(saveField, 'saved_cur');
    await tester.pump();
    await tester.tap(find.text(l.lpLibSaveCurrent));
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(savedCb, 1, reason: '前提：保存当前成功并回调页面更新基线');
    expect(find.byType(LiveprogLibraryDialog), findsOneWidget,
        reason: '保存当前不关闭库对话框');

    // 紧接着选另一个脚本：不得再弹放弃确认。
    await tester.tap(find.text('zz_other_target.eel'));
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(find.text(l.lpConfirmDiscardTitle), findsNothing,
        reason: '刚保存过当前脚本，不再算未保存改动');
    expect(selectedName, 'zz_other_target.eel',
        reason: '脚本被选中，对话框正常关闭');
    expect(find.byType(LiveprogLibraryDialog), findsNothing);
  });
}
