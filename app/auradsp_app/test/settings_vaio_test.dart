// settings_vaio_test.dart — 设置页 AuraVAIO 面板 widget 回归
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SettingsPage(model: model)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('settings_vaio', () {
    // 诚实口径（2026-12-02 真机定罪）：VAIO 驱动未装时 I/O 面板
    // 输入「通道状态」曾无条件显「就绪」（只看 vaioActive 二态、
    // 不查检测结果），与驱动卡「未安装」同屏矛盾。状态必须与
    // vaioDetectInfo 三态对齐：未检测/未安装/加载失败/就绪。
    testWidgets('vaio input channel status follows driver detect, not a canned ready',
        (tester) async {
      Future<void> pumpWithDetect(Map<String, dynamic> det) async {
        final model = AppModel(testing: true);
        addTearDown(model.dispose);
        model.setAudioMode('vaio');
        model.setPipelineInput('vaio');
        model.vaioDetectInfo = det;
        await tester.pumpWidget(_app(model));
        await tester.pumpAndSettle();
        expect(find.text('通道状态'), findsWidgets);
      }

      // 未装驱动：必须显「未安装」，不得显「就绪」。
      await pumpWithDetect(<String, dynamic>{'found': false});
      expect(find.text('未安装'), findsWidgets);
      expect(find.text('就绪'), findsNothing);

      // 加载失败：必须显「加载失败」。
      await pumpWithDetect(
          <String, dynamic>{'found': true, 'loadState': 'failed'});
      expect(find.text('加载失败'), findsWidgets);
      expect(find.text('就绪'), findsNothing);

      // 已装未跑：才显「就绪」。
      await pumpWithDetect(<String, dynamic>{'found': true});
      expect(find.text('就绪'), findsWidgets);
    });

    testWidgets('non-vaio mode does not render the VAIO panel', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      // 2026-12-29：Windows 默认模式改为管线 vaio（进程内 WASAPI），
      // 本用例须显式切到非 vaio 模式，不依赖平台默认。
      model.setAudioMode('vbcallback');
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      expect(find.text('物理输出'), findsNothing);
    });

    testWidgets('vaio mode renders physical output dropdown and refresh',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      model.setAudioMode('vaio');
      // 2026-11-09 起 pipelineOutputForMode 明确不改写用户输出选择：
      // 切到 vaio 模式仍保留当前管线输出，需显式选 VAIO 才渲染物理
      // 输出子面板（旧断言假设模式会自动改写，已过时）。
      model.setPipelineOutput('vaio');
      await tester.pumpAndSettle();
      // 2×2 口径（r65 S4）：输出轴 = VAIO 时该下拉是监听镜像
      // 目标，标签改「监听镜像设备」（此前为「物理输出」）。
      expect(find.text('监听镜像设备'), findsOneWidget);
      expect(find.text('自动选择（非AuraVAIO）'), findsOneWidget);
    });

    // ASIO-2 补全（2026-11-14）：监听镜像开关接真值可切换，
    // 「尚未实现」整行与常显提示框均已删除（说明收进问号气泡）。
    testWidgets('monitor mirroring switch is live; stale hints gone',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      model.setAudioMode('vaio');
      model.setPipelineOutput('vaio');
      await tester.pumpAndSettle();
      expect(find.text('本地监听'), findsOneWidget);
      expect(find.textContaining('尚未实现'), findsNothing);
      // 虚拟端点说明只在 InfoBadge 气泡里，不再常显为正文。
      expect(find.textContaining('是虚拟输出'), findsNothing);
      final mirrorRow = find.ancestor(
        of: find.text('本地监听'),
        matching: find.byWidgetPredicate(
            (w) => w is Row && w.children.any((c) => c is AuraSwitch)),
      );
      expect(mirrorRow, findsOneWidget);
      final mirrorSwitch =
          find.descendant(of: mirrorRow, matching: find.byType(AuraSwitch));
      expect(mirrorSwitch, findsOneWidget);
      // 本地监听默认开（2026-11-23 B 案）：开关初始为开，点按后关。
      expect(tester.widget<AuraSwitch>(mirrorSwitch).value, isTrue);
      expect(tester.widget<AuraSwitch>(mirrorSwitch).onChanged, isNotNull);
      await tester.ensureVisible(mirrorSwitch);
      await tester.tap(mirrorSwitch);
      await tester.pumpAndSettle();
      expect(model.config.monitorMirroring, isFalse);
      expect(tester.widget<AuraSwitch>(mirrorSwitch).value, isFalse);
    });

    testWidgets('vaio output selection persists', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      model.setAudioMode('vaio');
      await tester.pumpAndSettle();
      model.setVaioOutputEndpoint('Realtek High Definition Audio');
      await tester.pumpAndSettle();
      expect(model.config.vaioOutputEndpoint, 'Realtek High Definition Audio');
    });

    // 第二十一轮：断路器跳过态必须在设备页 VAIO 块有常驻横幅
    // 与一键「仍然启动」；跳过态在进入 VAIO 之后置位（手动进入
    // 本身会清除它，故以字段直注复现 ready 跳过的会话内状态）。
    testWidgets('guard tripped in vaio mode shows banner; start-anyway clears',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      model.setAudioMode('vaio');
      model.setPipelineInput('vaio');
      // 2026-12-02 口径：断路器只对已装驱动的机器生效（未装时
      // 桥从未真正跑过，布防/横幅都无意义）——横幅用例须先置
      // 驱动已检测到。
      model.vaioDetectInfo = <String, dynamic>{'found': true};
      model.vaioBootGuardTripped = true;
      model.notifyListeners();
      await tester.pumpAndSettle();
      expect(model.vaioGuardBlocksCurrentMode, isTrue);
      // 点 chip 本体（内层 Text 的中心点落在壳层 Stack 的命中
      // 链外，首跑实证 tap 落空）：先滚入视口再点。
      final chip = find.byWidgetPredicate(
          (w) => w is AuraChip && w.label == '仍然启动');
      expect(chip, findsOneWidget);
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(model.vaioBootGuardTripped, isFalse);
      expect(find.text('仍然启动'), findsNothing);
    });

    // 2026-12-02 user 口径：驱动未装时断路器不生效——跳过态
    // 还在也不得挡链、不得出横幅（未装驱动时桥从未真正运行，
    // 没有崩溃循环可防；旧行为在没装驱动的机器上凭空弹
    // 「上次会话异常结束」横幅，真机实报）。
    testWidgets('guard tripped but driver not installed shows no banner',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      model.setAudioMode('vaio');
      model.setPipelineInput('vaio');
      model.vaioDetectInfo = <String, dynamic>{'found': false};
      model.vaioBootGuardTripped = true;
      model.notifyListeners();
      await tester.pumpAndSettle();
      expect(model.vaioGuardBlocksCurrentMode, isFalse);
      expect(find.text('仍然启动'), findsNothing);
    });

    testWidgets('reboot pending shows restart status and disables driver actions',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      model.setAudioMode('vaio');
      model.setPipelineInput('vaio');
      model.vaioDetectInfo = <String, dynamic>{'found': false};
      model.vaioRebootPending = true;
      model.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('需要重启'), findsWidgets);
      final install = find.byWidgetPredicate(
          (w) => w is AuraChip && w.label == 'UAC提权安装驱动');
      expect(install, findsOneWidget);
      expect(tester.widget<AuraChip>(install).onTap, isNull);

      model.vaioDetectInfo = <String, dynamic>{'found': true};
      model.notifyListeners();
      await tester.pumpAndSettle();
      final uninstall = find.byWidgetPredicate(
          (w) => w is AuraChip && w.label == '卸载驱动');
      expect(uninstall, findsOneWidget);
      expect(tester.widget<AuraChip>(uninstall).onTap, isNull);
    });

    // 无关模式（附加范式 sysapo：pipelineChain 为 null、audioMode
    // 非 vaio）下跳过态不挡任何链路，横幅不得出现。注意管线范式
    // 内 wasapi 输出也合成 vaio 模式（composeMode 口径），不算
    // 「无关模式」——首跑以此误设前提失败后按此口径修正。
    testWidgets('guard tripped without vaio chain shows no banner',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      model.setAudioMode('sysapo');
      model.vaioBootGuardTripped = true;
      model.notifyListeners();
      await tester.pumpAndSettle();
      expect(model.vaioGuardBlocksCurrentMode, isFalse);
      expect(find.text('仍然启动'), findsNothing);
    });
  }, skip: !PlatformProfile.isWindows ? 'VAIO settings panel is Windows only' : null);
}
