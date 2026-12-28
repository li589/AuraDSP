/*
 * plugins_bundle_ui_test.dart — 包裹容器的可断言事实（2026-12-07）
 *
 * 业主两轮反馈的验收点：
 *   1. 其它平台的插件必须显示「<平台> 平台不兼容」，不能写成 32 位；
 *   2. 一包多插件必须像一个容器，且包裹头与子项的名称列严格对齐。
 *
 * 像素级美观无法自动断言，但「对齐」可以：包裹头名称与子项名称的左边缘
 * 必须落在同一个 x。这条断言能挡住任何让两者错位的改动（旧实现差了 4px）。
 */
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/plugins_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: Scaffold(body: PluginsPage(model: model)),
);

/// 与当前宿主不同的平台标识（不假设测试机是 Windows）。
String _foreignTag() {
  final host = PlatformProfile.os == 'android' ? 'linux' : PlatformProfile.os;
  return host == 'windows' ? 'linux' : 'windows';
}

String _foreignLabel() {
  switch (_foreignTag()) {
    case 'windows':
      return 'Windows';
    case 'linux':
      return 'Linux';
    case 'macos':
      return 'macOS';
    default:
      return 'Unknown';
  }
}

/// 页面上全部包裹头。
///
/// key 形如 `plug.bundle.header#<包路径>`，逐包裹唯一（2026-12-13 起；
/// 此前是 const 同名 key，页面上有两个包裹就重名），所以按前缀找。
final _bundleHeaders = find.byWidgetPredicate(
  (w) =>
      w.key is ValueKey<String> &&
      (w.key as ValueKey<String>).value.startsWith('plug.bundle.header#'),
);

void main() {
  testWidgets('外来平台显示平台角标，而不是 32 位角标', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('auradsp_platform_ui');
    ConfigManager.baseDirOverride = tempDir.path;
    addTearDown(() => ConfigManager.baseDirOverride = null);

    final model = AppModel(testing: true);
    model.pluginManager.onPluginScanned(
      1,
      jsonEncode([
        {
          'id': 'foreign-1',
          'name': 'Foreign CLAP',
          'vendor': 'Elsewhere',
          'version': '1.0',
          'format': 'CLAP',
          'path': '/plugins/foreign.clap',
          'isCompatible': false,
          // 位数本身没错：引擎对跨平台条目不置 false。
          'is64Bit': true,
          'binaryPlatform': _foreignTag(),
          'errorMessage': '${_foreignLabel()} 平台二进制，当前宿主无法加载',
        },
      ]),
    );

    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final l = AppLocalizations.of(tester.element(find.byType(PluginsPage)))!;
    expect(
      find.text(l.plugPlatformIncompatibleBadge(_foreignLabel())),
      findsOneWidget,
    );
    // 关键回归：外来平台不得再出现 32 位角标文案。
    expect(find.text(l.plugIncompatibleBadge), findsNothing);
  });

  testWidgets('ARM64 插件在非 ARM64 宿主上显示架构角标（PLG-57）', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('auradsp_arch_ui');
    ConfigManager.baseDirOverride = tempDir.path;
    addTearDown(() => ConfigManager.baseDirOverride = null);

    final host = PlatformProfile.os == 'android' ? 'linux' : PlatformProfile.os;
    final model = AppModel(testing: true);
    model.pluginManager.onPluginScanned(
      1,
      jsonEncode([
        {
          'id': 'arm64-1',
          'name': 'ARM64 CLAP',
          'vendor': 'Native',
          'version': '1.0',
          'format': 'CLAP',
          'path': '/plugins/arm64.clap',
          'isCompatible': false,
          'is64Bit': true,
          'binaryPlatform': host,
          'binaryArch': 'arm64',
          'errorMessage': 'ARM64 插件需要 ARM64 宿主：当前系统无法运行 ARM64 宿主',
        },
      ]),
    );

    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final l = AppLocalizations.of(tester.element(find.byType(PluginsPage)))!;
    expect(find.text(l.plugArchIncompatibleBadge('ARM64')), findsOneWidget);
    expect(find.text(l.plugIncompatibleBadge), findsNothing);
    expect(find.text(l.plugUnreadableBadge), findsNothing);
  });

  testWidgets('快扫文件级条目不标「包」：扫描期不该给数量结论', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('auradsp_pack_ui');
    ConfigManager.baseDirOverride = tempDir.path;
    addTearDown(() => ConfigManager.baseDirOverride = null);

    final model = AppModel(testing: true);
    model.pluginManager.onPluginScanned(
      1,
      jsonEncode([
        {
          'id': '',
          'name': 'lsp-plugins-clap-win',
          'bundleName': 'lsp-plugins-clap-win',
          'vendor': 'assets',
          'version': '1.0',
          'format': 'CLAP',
          'path': r'D:\plugins\lsp-plugins-clap-win.clap',
          'is64Bit': true,
          'fromQuickScan': true,
        },
      ]),
    );

    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final l = AppLocalizations.of(tester.element(find.byType(PluginsPage)))!;
    // 名称按文件对待。
    expect(find.text('lsp-plugins-clap-win'), findsOneWidget);
    // 2026-12-07 业主反馈：VST2 深扫同样只做文件头快扫，于是「快扫 + 无 id」
    // 对所有 VST2 都成立，角标泛滥。扫描期本就不该断言包内有几个插件，
    // 该角标已整体移除（文案键也一并删除）。
    //
    // 不用 find.text('包')：测试固定英文 locale，该断言既不能覆盖本地化
    // 角标回潮，也不能证明包裹容器不存在。直接钉包裹头的稳定 key。
    expect(_bundleHeaders, findsNothing);
    // 尚未展开：不应出现包裹头（"N plugins"）。
    expect(find.text(l.plugBundleContains(2)), findsNothing);
  });

  test('快扫空 id 与槽内真实 id 的挂载匹配保持通配，且不混同包其他条目', () {
    const path = r'D:\plugins\bundle.clap';
    PluginMetadata meta(String id) => PluginMetadata.fromJson({
      'id': id,
      'name': id.isEmpty ? 'Quick Scan Entry' : id,
      'vendor': 'Vendor',
      'version': '1.0',
      'format': 'CLAP',
      'path': path,
      'is64Bit': true,
    });

    final quick = meta('');
    final loadedA = meta('plugin-a');
    final loadedB = meta('plugin-b');

    expect(sameMountedPlugin(quick, loadedA), isTrue);
    expect(sameMountedPlugin(loadedA, quick), isTrue);
    expect(sameMountedPlugin(loadedA, loadedA), isTrue);
    expect(
      sameMountedPlugin(loadedA, loadedB),
      isFalse,
      reason: '同包不同 id 不能因 path 相同而互相判为已挂载',
    );
    expect(
      sameMountedPlugin(quick, null),
      isFalse,
      reason: '空 id 通配不能把空槽也说成已挂载',
    );
  });

  testWidgets('一包多插件：单一容器、头行无挂载按钮、名称列对齐', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('auradsp_bundle_ui');
    ConfigManager.baseDirOverride = tempDir.path;
    addTearDown(() => ConfigManager.baseDirOverride = null);

    final model = AppModel(testing: true);
    model.pluginManager.onPluginScanned(
      2,
      jsonEncode([
        {
          'id': 'bundle-a',
          'name': 'Sub A',
          'bundleName': 'Bundle Pack',
          'vendor': 'BundleCo',
          'version': '1.0',
          'format': 'CLAP',
          'path': '/plugins/Bundle.clap',
        },
        {
          'id': 'bundle-b',
          'name': 'Sub B',
          'bundleName': 'Bundle Pack',
          'vendor': 'BundleCo',
          'version': '1.0',
          'format': 'CLAP',
          'path': '/plugins/Bundle.clap',
        },
      ]),
    );

    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();
    final renderError = tester.takeException();
    if (renderError != null) {
      // 渲染失败时先把真实异常打出来，否则只能看到 "Multiple exceptions"。
      // ignore: avoid_print
      print('RENDER EXCEPTION: $renderError');
    }
    expect(renderError, isNull);

    final l = AppLocalizations.of(tester.element(find.byType(PluginsPage)))!;

    // 一个包裹头 + 两个子项，且头行写明条数。
    expect(find.text('Bundle Pack'), findsOneWidget);
    expect(find.text(l.plugBundleContains(2)), findsOneWidget);
    expect(find.text('Sub A'), findsOneWidget);
    expect(find.text('Sub B'), findsOneWidget);

    // 录制 id 即 key（UI 录制 S2）：包裹头带包路径后缀，子项按插件 id，
    // 都能被 find.byKey 唯一定位。
    expect(_bundleHeaders, findsOneWidget);
    expect(
      find.byKey(
        const ValueKey<String>('plug.bundle.header#/plugins/Bundle.clap'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('plug.item.bundle-a')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('plug.item.bundle-b')),
      findsOneWidget,
    );

    // 头行没有挂载按钮：挂载动作只出现在子项上（包裹内用紧凑图标按钮，
    // 语义由 tooltip 承载）。整页该 tooltip 的数量应等于子项数量。
    expect(find.byTooltip(l.plugLoadToSlot(1)), findsNWidgets(2));

    // 对齐：包裹头名称与子项名称左边缘同一个 x。
    final headerX = tester.getTopLeft(find.text('Bundle Pack')).dx;
    final firstItemX = tester.getTopLeft(find.text('Sub A')).dx;
    final secondItemX = tester.getTopLeft(find.text('Sub B')).dx;
    expect(headerX, moreOrLessEquals(firstItemX, epsilon: 0.5));
    expect(firstItemX, moreOrLessEquals(secondItemX, epsilon: 0.5));
  });
}
