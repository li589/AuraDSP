// rv18_low_app_c_test.dart — RV18-APP-23/24/28/31 回归（2026-12-22）。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/selection/resource_library.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/core/ui_helpers.dart';
import 'package:auradsp_app/features/liveprog/equalizer_apo_dialog.dart';
import 'package:auradsp_app/features/visualizer/plugins/milkdrop_preset.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RV18-APP-23 关闭 autoRestore 后会话不被写回', () {
    late Directory dir;
    late String prevBase;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('auradsp_rv18_23_');
      prevBase = ConfigManager.baseDir;
      ConfigManager.baseDirOverride = dir.path;
    });

    tearDown(() {
      ConfigManager.baseDirOverride = prevBase;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('saveSessionNow 门控：关时不落盘，开时补存', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.config.autoRestoreSession = false;
      expect(m.saveSessionNow(), isFalse);
      expect(
        File(SessionMemory.sessionPath).existsSync(),
        isFalse,
        reason: '关闭自动恢复后 autosave/dispose 入口不得重建会话文件',
      );
      m.config.autoRestoreSession = true;
      expect(m.saveSessionNow(), isTrue);
      expect(File(SessionMemory.sessionPath).existsSync(), isTrue);
    });
  });

  group('RV18-APP-24 资源目录 canonical 去重', () {
    test('符号链接别名与 a/../a 与原目录同键，scan 不重复条目', () {
      final tmp = Directory.systemTemp.createTempSync('auradsp_rv18_24_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final sep = Platform.pathSeparator;
      final real = Directory('${tmp.path}${sep}real')..createSync();
      File('${real.path}${sep}a.vdc').writeAsStringSync('x');
      final alias = Link('${tmp.path}${sep}alias')..createSync(real.path);
      final dotdot = [tmp.path, 'real', '..', 'real'].join(sep);

      expect(
        ResourceLibrary.dirKey(alias.path),
        ResourceLibrary.dirKey(real.path),
      );
      expect(ResourceLibrary.dirKey(dotdot), ResourceLibrary.dirKey(real.path));
      expect(ResourceLibrary.isSameDir(alias.path, real.path), isTrue);

      final spec = ResourceLibrarySpec(
        kind: 'rv18test',
        extensions: const ['.vdc'],
        builtinDir: real.path,
        fallbackDirs: [alias.path, dotdot],
      );
      expect(ResourceLibrary.readonlyDirs(spec), [
        real.path,
      ], reason: '同一物理目录只登记一次只读');
      final entries = ResourceLibrary.scan(spec);
      expect(entries, hasLength(1), reason: '同址多写法不得重复条目');
      expect(entries.single.isBuiltin, isTrue);
    });
  });

  group('RV18-APP-28 MilkDrop 分类引用不被同名内置劫持', () {
    test('任意分类 cosmic_warp 直达不存在即失效；裸 id 仍迁移', () {
      final root = Directory.systemTemp.createTempSync('auradsp_rv18_28_');
      addTearDown(() {
        MilkdropPreset.builtinDir = null;
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final sep = Platform.pathSeparator;
      final cat = Directory('${root.path}${sep}07_particles')..createSync();
      final builtin = File('${cat.path}${sep}cosmic_warp.milk')
        ..writeAsStringSync('[preset00]\n');
      MilkdropPreset.builtinDir = root.path;

      final hijacked = MilkdropPreset.resolveFilePath(
        'builtin:usercat/cosmic_warp.milk',
      );
      expect(hijacked, isNot(builtin.path), reason: '带分类引用不得按 stem 兜底到同名内置');
      expect(hijacked, '${root.path}${sep}usercat${sep}cosmic_warp.milk');

      expect(
        MilkdropPreset.resolveFilePath('builtin:cosmic_warp'),
        builtin.path,
        reason: '裸 id 历史迁移保持',
      );
      expect(
        MilkdropPreset.resolveFilePath('builtin:07_particles/cosmic_warp.milk'),
        builtin.path,
        reason: '当前分类直达保持',
      );
    });
  });

  testWidgets('RV18-APP-31 APO 开关触屏 44dp 时图标垂直居中', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      AuraInputScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          theme: withAuraExtension(ThemeData.dark(), auraDark),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey<String>('open.apo'),
                  onPressed: () => EqualizerApoDialog.show(ctx),
                  child: const Text('apo'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // 触屏指针点开对话框：输入模式切 touch，开关盒撑到 44dp。
    final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
    await gesture.down(
      tester.getCenter(find.byKey(const ValueKey<String>('open.apo'))),
    );
    await gesture.up();
    await tester.pumpAndSettle();

    final label = find.text('声道互换');
    expect(label, findsOneWidget);
    final inkWell = find.ancestor(of: label, matching: find.byType(InkWell));
    final box = tester.getRect(inkWell.first);
    expect(box.height, greaterThanOrEqualTo(44), reason: '触屏命中盒应撑到 44dp');
    final labelCenter = tester.getCenter(label);
    expect(
      (labelCenter.dy - box.center.dy).abs(),
      lessThan(2),
      reason: '撑高后子行应垂直居中而非贴顶',
    );
  });
}
