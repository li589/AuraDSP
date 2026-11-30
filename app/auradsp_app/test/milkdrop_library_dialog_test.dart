// milkdrop_library_dialog_test.dart — TST-4 补测
//
// MilkdropLibraryDialog 此前零测试。钉两条用户可见契约：
//  1. 用户添加的根带删除按钮，内置根不带（删除口只对用户根开放）；
//  2. 点删除按钮后该根消失且 onUserDirsChanged 收到新列表。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/features/visualizer/plugins/milkdrop_library.dart';
import 'package:auradsp_app/features/visualizer/views/milkdrop_library_dialog.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';

void main() {
  testWidgets('TST-4: 用户根带删除按钮、内置根不带，删除回调新列表',
      (tester) async {
    List<String>? changed;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: MilkdropLibraryDialog(
            builtinDir: '/builtin',
            initialUserDirs: const ['/user1'],
            onPick: (_) {},
            onUserDirsChanged: (dirs) => changed = dirs,
            // 空目录的根会被 Roots.build 跳过（菜单不挂空项），
            // 每个根给一只脚本让根成立。
            lister: (dir) => const [
              MilkdropDirItem(name: 'x.milk', isDirectory: false),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey('milkdrop-remove-/user1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('milkdrop-remove-/builtin')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('milkdrop-remove-/user1')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('milkdrop-remove-/user1')),
      findsNothing,
    );
    expect(changed, isEmpty);
  });
}
