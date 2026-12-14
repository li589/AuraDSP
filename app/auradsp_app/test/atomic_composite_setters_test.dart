// atomic_composite_setters_test.dart — APP2-90（审查登记 2026-12-12）：
// 单个开关顺序调用两个状态 setter，中间态被真实应用两次。
//
// 两处同型：
//   - ASIO 范式总闸：依次 setPipelineInputEnabled / setPipelineOutputEnabled，
//     每个 setter 各自 applyPipelineChain + 落盘 + 通知——开闸时先以
//     「输入开 / 输出关」把链拆建一次，再以全开组合重建一次；
//   - 声道卡：setChannelsCountMode(1) 先按存量旧手动值重派工作宽，
//     随后 setChannelsCount(v) 再派新值，中间宽度被真实下发。
//
// 修法是状态层提供原子组合 setter，UI 单次调用。本文件锁三件事：
//   1) 组合 setter 只应用一次（通知 1 次、链路对账 1 次）；
//   2) 监听方永远看不到半态、引擎永远收不到中间宽度；
//   3) UI 真的走组合路径（widget 级点击，不靠源码字样）。
import 'dart:io';

import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(AppModel model) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SettingsPage(model: model)),
    );

/// 管线范式 · VAIO 双线。capture/vaio 链在自动档期间由统一生效值驱动过
/// channels.count——这正是「切回手动时按存量旧值重派」的触发条件
/// （state_core.dart setChannelsCountMode 的 pipelineEff）。
AppModel _pipelineVaioModel() {
  final m = AppModel(testing: true);
  m.audioMode = 'vaio';
  m.config.audioMode = 'vaio';
  m.config.modeCategory = AudioModes.categoryPipeline;
  m.config.pipelineInput = 'vaio';
  m.config.pipelineOutput = 'vaio';
  return m;
}

/// 已下发给引擎的 channels.count 序列。
List<Object?> _countDispatches(AppModel m, [int from = 0]) => m.sentParamsForTesting
    .skip(from)
    .where((x) => x['id'] == 'channels.count')
    .map((x) => x['value'])
    .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Directory? tempDir;
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('app2_90_atomic_');
    ConfigManager.baseDirOverride = tempDir!.path;
  });

  tearDown(() {
    ConfigManager.baseDirOverride = null;
    try {
      tempDir?.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('APP2-90 组合 setter 只应用一次', () {
    test('ASIO 总闸：开/关各一次通知、一次链路对账，无半态', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.config.pipelineInputEnabled = false;
      model.config.pipelineOutputEnabled = false;

      final seen = <String>[];
      var notifies = 0;
      model.addListener(() {
        ++notifies;
        seen.add('${model.pipelineInputEnabled}/'
            '${model.pipelineOutputEnabled}');
      });

      final clear0 = model.debugVizClearCount;
      model.setAsioChainEnabled(true);
      expect(notifies, 1, reason: '一次开关只允许一次通知');
      expect(model.debugVizClearCount - clear0, 1,
          reason: 'applyPipelineChain 只允许跑一次');
      expect(seen, ['true/true'], reason: '监听方不得看到半态');
      expect(model.config.pipelineInputEnabled, isTrue);
      expect(model.config.pipelineOutputEnabled, isTrue);

      final clear1 = model.debugVizClearCount;
      model.setAsioChainEnabled(false);
      expect(notifies, 2);
      expect(model.debugVizClearCount - clear1, 1);
      expect(seen.last, 'false/false');
      expect(model.config.pipelineInputEnabled, isFalse);
      expect(model.config.pipelineOutputEnabled, isFalse);
    });

    test('手动声道：档位 + 数值一次落地，不派发存量旧宽度', () {
      final model = _pipelineVaioModel();
      addTearDown(model.dispose);
      // 存量手动值是出厂 2.0；用户直接点 7.1。
      expect(model.channelsCount, 2);
      expect(model.channelsCountMode, 0);

      model.setManualChannelsCount(8);

      expect(_countDispatches(model), [8],
          reason: '引擎只应收到最终宽度，不得先收到存量的 2');
      expect(model.sentParamsForTesting
          .where((x) => x['id'] == 'channels.countMode')
          .map((x) => x['value']), [1]);
      expect(model.channelsCountMode, 1);
      expect(model.channelsCount, 8);
      expect(model.config.channelsCountMode, 1);
      expect(model.config.channelsCount, 8);
    });

    test('手动声道：自动档派发过统一生效值后切手动，同样不重派旧手动值', () {
      final model = _pipelineVaioModel();
      addTearDown(model.dispose);
      // 能力是设备事实，两平台来源不同：Windows 的 vaio 链在端点未选/
      // 未扫到时回落 8；Linux 只有用户显式选定的实体 sink 提供能力，
      // 跟随默认（出厂值）恒 null（_capabilityChForMode →
      // linuxOutputCapabilityCh）。不补这一步，Linux 上自动档不派发
      // 统一生效值，下面的前置断言就是空集（J6 2026-12-13 三次重试
      // 必现）。Windows 不读这两个输入，写了不改变其口径。
      model.config.linuxOutputSink = 'app2_90_physical_sink';
      model.linuxSinkChannels = const {'app2_90_physical_sink': 8};
      // linuxOutputCapabilityCh 是与平台无关的纯函数，在 Windows 上同样
      // 能算出 Linux 分支的结果：算不出 8，说明这组输入在 J6 上仍是
      // null，本机就该先红，不必等 CI。
      expect(
        linuxOutputCapabilityCh(
          selectedSink: model.config.linuxOutputSink,
          virtualSinkName: model.linuxVirtualSinkName,
          sinkChannels: model.linuxSinkChannels,
        ),
        8,
        reason: 'Linux 分支的输出能力必须由这组输入确定地给出',
      );
      // 第二条触发路径：自动档期间 _sendChCap 真的下发过统一生效值
      // （_autoEffChSent != 0）。setChannelsCountMode(0) 的 else 分支会发
      // chcap，足以把这条路径走到。
      model.setChannelsCountMode(0);
      final eff = model.autoEffectiveChannelCount;
      expect(eff, isNotNull, reason: '前置条件：本平台必须确知自动档统一生效值');
      final autoEff = _countDispatches(model);
      expect(autoEff, isNotEmpty, reason: '前置条件：自动档统一生效值必须真的派发过');
      expect(autoEff.last, eff,
          reason: '最后一次 channels.count 派发必须是统一生效值本人');
      // 目标值避开生效值：setInt 同值短路，撞上就不产生可数的派发。
      final target = eff == 6 ? 8 : 6;
      final from = model.sentParamsForTesting.length;

      model.setManualChannelsCount(target);

      expect(_countDispatches(model, from), [target],
          reason: '切回手动时不得先按存量手动值 2 重派一次');
      expect(model.channelsCount, target);
      expect(model.channelsCountMode, 1);
    });

    test('手动声道：非法档位是空操作', () {
      final model = _pipelineVaioModel();
      addTearDown(model.dispose);
      final sentBefore = model.sentParamsForTesting.length;

      model.setManualChannelsCount(5);

      expect(model.channelsCountMode, 0);
      expect(model.channelsCount, 2);
      expect(model.sentParamsForTesting.length, sentBefore);
    });
  });

  group('APP2-90 UI 走组合路径', () {
    testWidgets('声道卡点 7.1：引擎只收到 8，不先收到存量 2', (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final model = _pipelineVaioModel();
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      final sentBefore = model.sentParamsForTesting.length;

      final seg71 = find.descendant(
        of: find.byType(AuraSegmented<int>),
        matching: find.text('7.1'),
      );
      await tester.ensureVisible(seg71);
      await tester.tap(seg71);
      await tester.pumpAndSettle();

      expect(_countDispatches(model, sentBefore), [8],
          reason: '中间宽度被真实下发 = APP2-90 复发');
      expect(model.channelsCountMode, 1);
      expect(model.channelsCount, 8);
    });

    testWidgets('ASIO 总闸一次点击：一次通知，监听方看不到「输入开/输出关」',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(_app(model));
      await tester.pumpAndSettle();
      model.setAudioMode('asio');
      // 起点：两枚都关，总闸显示为关。
      model.config.pipelineInputEnabled = false;
      model.config.pipelineOutputEnabled = false;
      await tester.pumpAndSettle();

      final seen = <String>[];
      var notifies = 0;
      model.addListener(() {
        ++notifies;
        seen.add('${model.pipelineInputEnabled}/'
            '${model.pipelineOutputEnabled}');
      });

      // 总闸的录制 id（S2 约定 `<分节>.<名字>`）。页面上「ASIO 模式」文字
      // 有两处（范式选择器 + 面板标题），按文字找开关不稳。
      final master = find.byKey(const ValueKey('settings.asioChain'));
      expect(master, findsOneWidget);
      await tester.ensureVisible(master);
      await tester.tap(master);
      await tester.pumpAndSettle();

      expect(notifies, 1,
          reason: '两次通知 = 中间组合被真实拆建一次链（可闻断续、双倍落盘）');
      expect(seen, ['true/true']);
      expect(model.config.pipelineInputEnabled, isTrue);
      expect(model.config.pipelineOutputEnabled, isTrue);
    });
  }, skip: !PlatformProfile.isWindows ? 'Windows 桌面面板' : null);
}
