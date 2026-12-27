// resource_library_dialog_test.dart — VDC/卷积资源库对话框目录单选与
// 大列表虚拟化回归（2026-12-27 用户反馈：无法切换文件夹；文件多时拖动
// 纵向滚动条明显卡顿）。
import 'dart:io';

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/selection/resource_library.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/aura_dialog.dart';
import 'package:auradsp_app/ui/resource_library_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('aura_res_lib_');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  ResourceLibrarySpec specFor(Directory builtin, Directory fallback) =>
      ResourceLibrarySpec(
        kind: 'ddc_dialog_test_${DateTime.now().microsecondsSinceEpoch}',
        extensions: const ['.vdc'],
        builtinDir: builtin.path,
        fallbackDirs: [fallback.path],
        displayName: 'VDC',
      );

  test('scan onlyDir 只返回选中目录的条目', () {
    final a = Directory('${tmp.path}/a')..createSync();
    final b = Directory('${tmp.path}/b')..createSync();
    File('${a.path}/alpha.vdc').writeAsBytesSync([1]);
    File('${b.path}/beta.vdc').writeAsBytesSync([1]);
    final spec = specFor(a, b);

    final onlyA = ResourceLibrary.scan(spec, onlyDir: a.path);
    expect(onlyA.map((e) => e.name), ['alpha']);
    expect(onlyA.single.isBuiltin, isTrue);

    final onlyB = ResourceLibrary.scan(
      spec,
      onlyDir: b.path + Platform.pathSeparator,
    );
    expect(onlyB.map((e) => e.name), ['beta']);
    expect(onlyB.single.isFallback, isTrue);

    expect(
      ResourceLibrary.scan(spec, onlyDir: '${tmp.path}/missing'),
      isEmpty,
    );
  });

  testWidgets('目录前有单选圆点可切换，大量条目只构建可见行', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final a = Directory('${tmp.path}/a')..createSync();
    final b = Directory('${tmp.path}/b')..createSync();
    File('${a.path}/alpha.vdc').writeAsBytesSync([1]);
    File('${b.path}/beta.vdc').writeAsBytesSync([1]);
    for (var i = 0; i < 400; i++) {
      File('${a.path}/file_${i.toString().padLeft(4, '0')}.vdc')
          .writeAsBytesSync([1]);
    }
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    final spec = specFor(a, b);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        theme: withAuraExtension(ThemeData.dark(), auraDark),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showResourceLibraryDialog(
                  context: context,
                  model: model,
                  spec: spec,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 两个目录都有单选圆点，默认选中第一个（系统初始）。
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsNothing);

    // 虚拟化：400 个条目不会一次性全部构建。
    expect(find.text('file_0399'), findsNothing);
    expect(find.byType(InkWell).evaluate().length, lessThan(100));

    await tester.scrollUntilVisible(
      find.text('file_0399'),
      600,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('file_0399'), findsOneWidget);

    // 点第二个目录：只列该目录条目，单选圆点跟随切换。
    await tester.tap(find.text(b.path));
    await tester.pumpAndSettle();
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('alpha'), findsNothing);
    expect(find.text('file_0399'), findsNothing);
    final dirBRow = find
        .ancestor(of: find.text(b.path), matching: find.byType(InkWell))
        .first;
    expect(
      find.descendant(
        of: dirBRow,
        matching: find.byIcon(Icons.radio_button_checked),
      ),
      findsOneWidget,
    );

    // 2026-12-27 用户反馈：底部“关闭”固定右对齐，其余按钮左对齐。
    final contentRect = tester.getRect(find.byType(AuraDialogConstraints));
    final closeRect = tester.getRect(find.widgetWithText(FilledButton, '关闭'));
    final importButtons = find.byType(OutlinedButton);
    expect(importButtons, findsNWidgets(2));
    final firstImportRect = tester.getRect(importButtons.first);
    final lastImportRect = tester.getRect(importButtons.last);
    expect(closeRect.right, closeTo(contentRect.right, 1.5));
    expect(firstImportRect.left, closeTo(contentRect.left, 1.5));
    expect(closeRect.left, greaterThan(lastImportRect.right));
  });
}
