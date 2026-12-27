// desktop_golden_baseline_test.dart — 桌面像素基线（窄屏立项 P4-b）
//
// 立项文档（docs/10-架构/窄屏适配研究与立项-2026-11-20.md）§6 的验收项：
// 「桌面回归：≥900 的六页与对话框截图与改前基线一致」。P4 当时只做了结构
// 回归（narrow_pages_test 的 1200×900 六页巡回），像素基线因「本机无截图
// 基线工程」一直欠着。本文件把工程建起来：黄金图比对，不走桌面自动化。
//
// 确定性怎么保证（黄金图只在可复现时才有意义）：
//   - 字体：App 自带的三套字体（AuraDisplay / AuraDisplayCJK / AuraMono）
//     与 Material 图标显式加载——测试环境默认只装 Ahem 方块字，且绝不
//     依赖系统字体，换机、换系统可比。界面语言固定英文；脚本页默认脚本
//     的中文注释会入镜（CJK 回落靠系统字体，测试环境没有，显示为方块），
//     方块宽度仍随字数变。
//   - 时间：测试时钟是假的，pump 固定时长，动画帧是时间的确定函数；
//     禁用 pumpAndSettle。
//   - 尺寸：1200×900（与结构回归同尺寸，稳稳落在 desktop 档 ≥900）。
//
// 它是什么、不是什么：这是**回归基线**——钉住桌面宽度下的布局、间距、
// 配色、对齐与断点行为，任何一处走样都会判红。它**不是实机像素照**：测试
// 环境没有平台字体，正文在这里用 App 自带的显示字体代替（仅测试内），
// 换行位置与真机不完全一致；原生着色器驱动的可视化内容也不在镜内。
// 要「与真机逐像素一致」的截图，仍须在实机上截（见 docs 下窄屏立项 §9.3）。
//
// 覆盖范围（本期）：主页 / 效果 / 脚本 / 插件 / 处理链五页。**不含**可视化
// 页——它是原生着色器驱动的持续动画，测试环境里没有 GPU 纹理，帧既不
// 真实也不确定；对话框尚未纳入（下一步）。这两点如实登记，不充数。
//
// 基线文件不在时整组显式 skip 并打印生成办法——不让门禁在基线缺位的
// 机器上假红，也不让「没有基线」这件事悄无声息。windows/linux 两已
// 维护平台的目录完整性由文末对应性用例钉死（整组缺失也判红，
// RV27-D-04）；0 张只许尚无基线维护的 macos/other。
//
// 在哪台机器上算数：基线按平台分目录维护（windows/linux），以对应平台 +
// Flutter 3.50.3 为准（A5 升级后；2026-12-17 按 8987dd44 之后的 UI 改动
// 重新再生过一次；2026-12-25 A4/M-13 按 F-12 改名再生 effects.png）。
// 2026-12-25 CI 实测：Windows runner 与开发机基线 6/6 PASS；Linux runner
// 五页均有 0.8%–2.2% 像素差异（字体光栅化/文本布局），故 owner 裁定 A
// 实测后改为按平台维护基线（B）。CI 的 J6/J6b 均设 AURA_GOLDEN_ENFORCE=1
// 强制比对；未设该变量的 CI 仍跳过。
//
// 镜内已知的方块字（都不影响判红——方块宽度仍随字数变，文字改动照样
// 判红）：链页频响图的坐标刻度与电平条 L/R 标签、脚本页工具栏按钮标签
// （不继承主题正文字体族，原因未逐个核实）；脚本页默认脚本的中文注释
// （CJK 回落靠系统字体，测试环境没有）。2026-12-26 已修 `labelOf` 缺
// 字体族导致的下拉框系统默认字体问题，下拉项不再落为 Ahem 方块。
import 'dart:io';

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/plugins/plugin_scan_dirs.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/shell.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

const Size _size = Size(1200, 900);

/// 按平台分目录维护基线：不同平台的字体光栅化/文本布局存在像素差异
/// （2026-12-25 CI 实测：Windows runner 与开发机基线一致，Linux runner
/// 五页均有 0.8%–2.2% 差异）。目录名取 `Platform.operatingSystem`。
String _goldenPlatformDir() {
  if (Platform.isWindows) return 'windows';
  if (Platform.isLinux) return 'linux';
  if (Platform.isMacOS) return 'macos';
  return 'other';
}

/// matchesGoldenFile 的路径相对**测试文件所在目录**（test/）。
final String _goldenDir = 'goldens/desktop_1200x900/${_goldenPlatformDir()}';

/// 同一目录的包内相对路径（做存在性检查用；此前漏了 test/ 前缀，导致
/// 基线明明在却判「缺 5/5 张」）。
final String _fsDir = 'test/$_goldenDir';

/// 入镜的五页（可视化页排除，见文件头）。
const List<AppPage> _pages = [
  AppPage.home,
  AppPage.effects,
  AppPage.liveprog,
  AppPage.plugins,
  AppPage.chain,
];

String _goldenPath(AppPage page) => '$_goldenDir/${page.name}.png';
String _goldenAbs(AppPage page) => packageRoot().path +
    Platform.pathSeparator +
    (_goldenPath(page).replaceFirst('$_goldenDir/', '$_fsDir/')
        .replaceAll('/', Platform.pathSeparator));

final String _howTo =
    '生成基线：cd app/auradsp_app && flutter test --update-goldens '
    'test/desktop_golden_baseline_test.dart，逐张目检 '
    '$_fsDir/*.png 后再提交 PNG（须在目标平台生成）。';

/// App 自带字体 + Material 图标（测试环境默认都不加载）。
Future<void> _loadFonts() async {
  const bundled = <String, String>{
    'AuraDisplay': 'assets/fonts/BricolageGrotesque.ttf',
    'AuraDisplayCJK': 'assets/fonts/SmileySans-Oblique.ttf',
    'AuraMono': 'assets/fonts/IBMPlexMono-Regular.ttf',
  };
  for (final e in bundled.entries) {
    final loader = FontLoader(e.key)..addFont(rootBundle.load(e.value));
    await loader.load();
  }
  // Material 图标字体不在 App 资产里，从本机 Flutter SDK 缓存取：测试进程
  // 是 <SDK>/bin/cache/artifacts/engine/<arch>/flutter_tester(.exe)。
  var dir = File(Platform.resolvedExecutable).parent;
  File? icons;
  for (var i = 0; i < 6 && dir.path != dir.parent.path; i++) {
    final candidate = File(
        '${dir.path}${Platform.pathSeparator}bin${Platform.pathSeparator}cache'
        '${Platform.pathSeparator}artifacts${Platform.pathSeparator}'
        'material_fonts${Platform.pathSeparator}MaterialIcons-Regular.otf');
    if (candidate.existsSync()) {
      icons = candidate;
      break;
    }
    dir = dir.parent;
  }
  final iconFile = icons;
  if (iconFile == null) {
    // 取不到不致命：图标渲染成方块，基线自洽，只是目检时不好看。
    stderr.writeln('[desktop-golden] 未找到 MaterialIcons 字体，图标将显示为方块');
    return;
  }
  final bytes = await iconFile.readAsBytes();
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.view(bytes.buffer)));
  await loader.load();
}

Future<AppModel> _pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = _size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final model = AppModel(testing: true);
  // 每个用例一个模型，用完释放：累计定时器会拖垮测试 isolate。
  addTearDown(model.dispose);
  // 插件页的扫描目录行显示真实路径：随机临时目录 + 本机可执行文件目录，
  // 既不确定又带本机信息。入镜前把显示用的条目改写成固定假路径（只动
  // config 里的字符串；管理器已同步的扫描集不受影响，目录本来也是空的）。
  final realDirs = model.config.pluginScanDirs;
  const fakePaths = [
    r'C:\Program Files\AuraDSP\resources\plugins',
    r'C:\ProgramData\AuraDSP\plugins',
  ];
  model.config.pluginScanDirs = [
    for (var i = 0; i < realDirs.length; i++)
      PluginScanDirEntry(
        path: fakePaths[i % fakePaths.length],
        enabled: realDirs[i].enabled,
        builtin: realDirs[i].builtin,
      ),
  ];
  // 测试环境没有平台字体：正文默认字体族会落到 Ahem 方块字。显式把
  // 主题正文字体族指到 App 自带的显示字体——仅测试内，产线不受影响；
  // 代价是换行位置与真机不完全一致（见文件头「回归基线，非实机像素照」）。
  final base = withAuraExtension(ThemeData.dark(), auraDark);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: base.copyWith(
          textTheme: base.textTheme.apply(fontFamily: 'AuraDisplay')),
      home: AppShell(model: model),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return model;
}

/// 收尾：切回效果页（与 narrow_pages_test 同款收尾，直接卸树慢且偶发挂起）。
Future<void> _park(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('shell.railNav.effects')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  // 基线缺位时整组 skip（skip 须在声明期给定，故在 main 里先行探测）。
  // 再生模式（flutter test --update-goldens）由 flutter_test 的
  // autoUpdateGoldenFiles 标出，此时不跳过——否则永远生成不出第一张。
  final updateMode = autoUpdateGoldenFiles;
  // CI 默认不比对（缘由见文件头「在哪台机器上算数」）。GitHub Actions 恒置
  // CI=true；本地门禁不置。显式强制比对可覆盖。
  final enforce = Platform.environment['AURA_GOLDEN_ENFORCE'] == '1';
  final onCi = Platform.environment['CI'] == 'true' && !enforce;
  final missing = [
    for (final p in _pages)
      if (!File(_goldenAbs(p)).existsSync()) p,
  ];
  final skipReason = updateMode
      ? null
      : onCi
          ? 'CI 默认不比对桌面像素基线（基线按平台维护；'
              '试强制比对请设 AURA_GOLDEN_ENFORCE=1）'
          : (missing.isEmpty || enforce)
              ? null
              : '桌面像素基线缺 ${missing.length}/${_pages.length} 张'
                  '（${missing.map((p) => p.name).join(', ')}）。$_howTo';

  group('桌面像素基线 1200x900（P4-b）', () {
    setUpAll(_loadFonts);

    for (final page in _pages) {
      testWidgets('1200x900 ${page.name} 页与基线一致', (tester) async {
        // 基线缺位：带原因跳过并直接返回（testWidgets 的 skip 只收 bool，
        // 自定义原因须经 markTestSkipped 在用例体内给出；它不会中断用例体）。
        if (skipReason != null) {
          markTestSkipped(skipReason);
          return;
        }
        final model = await _pumpApp(tester);
        // 宽屏左栏逐页切入；时序固定：pump 两次固定时长，不用 pumpAndSettle。
        await tester
            .tap(find.byKey(ValueKey<String>('shell.railNav.${page.name}')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));

        expect(model.visiblePage.value, page);
        expect(tester.takeException(), isNull,
            reason: '1200x900 下 ${page.name} 页出现布局异常');

        await expectLater(
          find.byType(AppShell),
          matchesGoldenFile(_goldenPath(page)),
        );
        await _park(tester);
      });
    }
  });

  test('基线文件与入镜页一一对应（不多不少）', () {
    // 有人加了页却忘了生成/删基线时，这条先红，免得 skip 长期挂着的
    // 那组被当成「已覆盖」。
    // 平台维度收紧（RV27-D-04）：windows/linux 是已维护基线的平台，
    // 目录必须恰好 _pages.length 张——整组缺失（0 张）也判红，不再
    // anyOf(0, len) 放行，否则「删基线 + 删 enforce」组合能无声停摆。
    // 0 张只许 macos/other（尚无基线维护，明示），且一旦有基线就
    // 必须齐全、不许只有一部分。
    const maintained = ['windows', 'linux'];
    const unmaintained = ['macos', 'other'];
    for (final platform in [...maintained, ...unmaintained]) {
      final fsDir = 'test/goldens/desktop_1200x900/$platform';
      final dir = Directory(packageRoot().path +
          Platform.pathSeparator +
          fsDir.replaceAll('/', Platform.pathSeparator));
      final present = <String>{
        for (final p in _pages)
          if (File('${dir.path}${Platform.pathSeparator}${p.name}.png')
              .existsSync())
            p.name,
      };
      if (maintained.contains(platform)) {
        expect(present.length, _pages.length,
            reason: '$platform 基线须恰好 ${_pages.length} 张'
                '（现有 $present）：$_howTo');
      } else {
        expect(present.length, anyOf(0, _pages.length),
            reason: '$platform 尚无基线维护，0 张可接受；'
                '已有基线则须齐全（现有 $present）：$_howTo');
      }
      expect(dir.existsSync() ? dir.listSync().length : 0, present.length,
          reason: '$fsDir 下有不在入镜清单里的文件');
    }
  });
}
