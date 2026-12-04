// 级联菜单的行为契约：目录展开、脚本选中、内置不可删。
//
// 这里只测"用户看到并点到的东西"，不测配色与像素。
import 'package:flutter/material.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/features/visualizer/plugins/milkdrop_library.dart';
import 'package:auradsp_app/features/visualizer/views/milkdrop_cascade_menu.dart';

MilkdropFolder folder({
  required String path,
  required String label,
  bool builtin = true,
  List<MilkdropFolder> folders = const [],
  List<MilkdropEntry> presets = const [],
}) {
  return MilkdropFolder(
    path: path,
    label: label,
    builtin: builtin,
    folders: folders,
    presets: presets,
  );
}

MilkdropEntry entry(String rel) => MilkdropEntry(
      path: '/root/$rel',
      relPath: rel,
      displayName: MilkdropLibrary.displayName(rel),
    );

void main() {
  testWidgets('submenu expands beside the folder and picks a preset',
      (tester) async {
    final roots = [
      folder(
        path: '/builtin',
        label: '内置',
        presets: [entry('alpha.milk')],
        folders: [
          folder(path: '/builtin/Ambient', label: 'Ambient', presets: [
            entry('Ambient/beta.milk'),
          ]),
        ],
      ),
      folder(path: '/user', label: '我的', builtin: false),
    ];
    MilkdropEntry? picked;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: MilkdropCascadeMenu(
            roots: roots,
            onPick: (e) => picked = e,
            onRemoveRoot: (_) {},
          ),
        ),
      ),
    );

    // 默认选中第一个根，根内预设直接可见。
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsNothing);

    // 点二级目录，右侧展开它的脚本。
    await tester.tap(find.text('Ambient'));
    await tester.pumpAndSettle();
    expect(find.text('beta'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('milkdrop-pick-Ambient/beta.milk')));
    await tester.pumpAndSettle();
    expect(picked?.relPath, 'Ambient/beta.milk');
  });

  testWidgets('VIZ-2: depth-2 folders expand and their presets are pickable',
      (tester) async {
    final roots = [
      folder(
        path: '/root',
        label: '根',
        folders: [
          folder(path: '/root/A', label: 'A', folders: [
            folder(path: '/root/A/B', label: 'B', presets: [
              entry('A/B/x.milk'),
            ]),
          ]),
        ],
      ),
    ];
    MilkdropEntry? picked;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: MilkdropCascadeMenu(
            roots: roots,
            onPick: (e) => picked = e,
          ),
        ),
      ),
    );

    // 点 A：下一列应出现文件夹 B（旧实现只渲染 A 的直属预设，
    // A 无直属预设时只显示「空」，B 与 x 在 UI 上不存在）。
    await tester.tap(find.text('A'));
    await tester.pumpAndSettle();
    expect(find.text('B'), findsOneWidget);

    // 点 B：再展开一列，x 可见可点。
    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();
    expect(find.text('x'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('milkdrop-pick-A/B/x.milk')));
    await tester.pumpAndSettle();
    expect(picked?.relPath, 'A/B/x.milk');
  });

  testWidgets('builtin roots have no remove button, user roots do',
      (tester) async {
    final removed = <String>[];
    final roots = [
      folder(path: '/builtin', label: '内置'),
      folder(path: '/user', label: '我的', builtin: false),
    ];

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: MilkdropCascadeMenu(
            roots: roots,
            onPick: (_) {},
            onRemoveRoot: (f) => removed.add(f.path),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('milkdrop-remove-/builtin')), findsNothing);
    final removeUser = find.byKey(const ValueKey('milkdrop-remove-/user'));
    expect(removeUser, findsOneWidget);

    await tester.tap(removeUser);
    await tester.pumpAndSettle();
    expect(removed, ['/user']);
  });
}
