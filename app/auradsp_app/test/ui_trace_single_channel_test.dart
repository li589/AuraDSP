/*
 * ui_trace_single_channel_test.dart — ui 控件事件的「单通道」契约（2026-12-13）
 *
 * owner 裁定：ui 事件只留一套、不要冗余。ui 测试在 debug 模式下启动，走的
 * 就是 DebugTrace 这一条通道。本文件锁三件事：
 *
 *   1. 一次交互恰好一条 ui 控件事件，且是 control.hit——旧通道 uiControl
 *      已删；已接 key 的控件不再另发 ui.tap（没接 key 的才退化为 tap）。
 *   2. 登记 id ≡ 命中 id，且在**构建期**登记：覆盖率 = 命中 ∩ 登记 / 登记
 *      两边同口径才可算；只在命中时才登记的话，覆盖率对这类控件恒为 100%，
 *      等于没测。裸引擎参数 id（`reverb.wet` 这种）不再进登记集合。
 *   3. 参数绑定控件的 control.hit 带引擎参数 id（`param` 字段），非参数控件
 *      不带：UI→DSP 链路核对（summarize_trace.py）靠它，不再依赖旧通道。
 *
 * 断言读的是 DebugTrace 的内存事件（lastEvents / controls / hitCount），
 * 不依赖落盘定时器。
 */
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/debug/debug_trace.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:auradsp_app/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '_ui_probe.dart';

Map<String, Object?> _data(DebugEvent e) => e.data ?? const {};

int _lastSeq() {
  final events = DebugTrace.instance.lastEvents;
  return events.isEmpty ? 0 : events.last.seq;
}

/// [seq] 之后的 ui **交互**事件：不含根级 pointer 兜底，也不含构建期的
/// control.register（点击后新出现的控件会登记，不是这次点击的控件事件）。
List<DebugEvent> _interactionEventsAfter(int seq) =>
    DebugTrace.instance.lastEvents
        .where(
          (e) =>
              e.cat == 'ui' &&
              e.action != 'pointer' &&
              e.action != 'control.register' &&
              e.seq > seq,
        )
        .toList();

/// 录制矩形（逻辑像素）；录制端保留 1 位小数，比较要带容差。
Rect _recordedRect(DebugEvent e) {
  final rect = (_data(e)['geo'] as Map)['rect'] as Map;
  return Rect.fromLTWH(
    (rect['x'] as num).toDouble(),
    (rect['y'] as num).toDouble(),
    (rect['w'] as num).toDouble(),
    (rect['h'] as num).toDouble(),
  );
}

/// 操作一下 [finder]，断言单通道契约成立：
/// 命中 id 在操作前已登记；这次交互只出 control.hit（点击恰好一条；拖动
/// [drag] 是连续控件，会有多条，但不得夹杂别的 ui 控件事件）；
/// `param` 字段按控件类型出现或不出现；需要时录制矩形等于带 key 的矩形。
///
/// 只数**交互**事件：pointer 是根级指针兜底，control.register 是构建期
/// 登记点击后新出现的控件（切换模式会让卡片重建出一批控件），都不是
/// 这次点击的控件事件；采集器同样只把 control.hit 当步骤。
///
/// 滑块要用 [drag]：Material Slider 只在值变化时才回调 onChanged，点在
/// 滑块正中（值不变）不会有任何事件。
///
/// 返回这次交互的那条 `control.hit`，调用方要核对 `value` 等字段时用。
Future<DebugEvent> _tapExpectSingleHit(
  WidgetTester tester,
  Finder finder, {
  required String id,
  Object? param,
  bool expectParamAbsent = false,
  bool expectRect = false,
  Offset? drag,
}) async {
  expect(
    DebugTrace.instance.controls,
    contains(id),
    reason: '$id 必须在构建期登记，否则没点到时进不了覆盖率的分母',
  );
  expect(finder, findsOneWidget, reason: '$id 的 key 在台上必须唯一');
  final rect = tester.getRect(finder);
  final hitBefore = DebugTrace.instance.hitCount;
  final seq = _lastSeq();
  if (drag != null) {
    await tester.drag(finder, drag);
  } else {
    await tester.tap(finder);
  }
  await tester.pump();
  final ui = _interactionEventsAfter(seq);
  expect(ui, isNotEmpty, reason: '$id：这次交互必须产生 control.hit');
  expect(
    ui.every((e) => e.action == 'control.hit'),
    isTrue,
    reason: '$id：一次交互只能出 control.hit，实际 ${ui.map((e) => e.action).toList()}',
  );
  if (drag == null) {
    expect(ui, hasLength(1), reason: '$id：一次点击恰好一条 ui 控件事件（实际 ${ui.length} 条）');
  }
  final hit = ui.first;
  expect(_data(hit)['id'], id, reason: '命中 id 必须与登记 id 逐字相同');
  expect(
    DebugTrace.instance.hitCount,
    hitBefore + 1,
    reason: '$id 命中后分子加一（同一控件多次命中只算一个）',
  );
  if (expectParamAbsent) {
    expect(_data(hit), isNot(contains('param')), reason: '$id 不是参数绑定控件');
  }
  if (param != null) {
    expect(_data(hit)['param'], param, reason: '$id 须带引擎参数 id');
  }
  if (expectRect) {
    final r = _recordedRect(hit);
    expect(r.left, closeTo(rect.left, 0.06), reason: '$id 录制矩形左边');
    expect(r.top, closeTo(rect.top, 0.06), reason: '$id 录制矩形上边');
    expect(r.width, closeTo(rect.width, 0.06), reason: '$id 录制矩形宽');
    expect(r.height, closeTo(rect.height, 0.06), reason: '$id 录制矩形高');
  }
  return hit;
}

Widget _host(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('auradsp_trace_sc');
    // 只开文件与内存态，不装周期定时器（fake_async 下 pending timer 判失败）。
    DebugTrace.instance.openForTesting('${tmp.path}/trace.jsonl');
  });

  tearDown(() {
    DebugTrace.instance.resetForTesting();
    tmp.deleteSync(recursive: true);
  });

  group('单通道契约', () {
    testWidgets('隔离控件：构建期登记、一条 control.hit、param 字段按需出现', (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.setParam(ParamRegistry.tubeEnable, true);

      final gate = ParamRegistry.gateEnable;
      final bass = ParamRegistry.bassMode;
      final autoGain = ParamRegistry.compAutoGain;
      final tube = ParamRegistry.tubeGain;
      final gateId = 'param.${gate.id}';
      final autoGainId = 'param.${autoGain.id}';
      final tubeId = 'param.${tube.id}';

      await tester.pumpWidget(
        _host(
          SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AuraChip(
                  'Chip',
                  key: const ValueKey<String>('unit.chip'),
                  traceSection: 'unit',
                  onTap: () {},
                ),
                AuraChoiceChip(
                  key: const ValueKey<String>('unit.choice#1'),
                  traceSection: 'unit',
                  label: 'Opt',
                  selected: false,
                  onTap: () {},
                ),
                SizedBox(
                  width: 300,
                  child: AuraSegmented<int>(
                    key: const ValueKey<String>('unit.seg'),
                    traceSection: 'unit',
                    segments: const [AuraSegment(0, 'A'), AuraSegment(1, 'B')],
                    selected: 0,
                    onChanged: (_) {},
                  ),
                ),
                AuraTracedAction(
                  id: 'unit.action',
                  section: 'unit',
                  label: 'Do it',
                  builder: (_, report) =>
                      FilledButton(onPressed: report, child: const Text('Go')),
                ),
                ParamSwitch(param: gate, model: model),
                ParamChoiceChips(param: bass, model: model, enabled: true),
                ParamAutoGainRow(
                  param: autoGain,
                  model: model,
                  label: 'AG',
                  tooltip: 'AG',
                  enabled: true,
                ),
                SizedBox(
                  width: 400,
                  child: ParamSlider(param: tube, model: model),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 构建期登记：没点到的也在分母里；登记的是录制 id，不是裸引擎参数 id。
      final controls = DebugTrace.instance.controls;
      expect(
        controls,
        containsAll([
          'unit.chip',
          'unit.choice#1',
          'unit.seg#0',
          'unit.seg#1',
          'unit.action',
          gateId,
          '${bass.id}#0',
          '${bass.id}#1',
          autoGainId,
          tubeId,
        ]),
      );
      for (final bare in [gate.id, bass.id, autoGain.id, tube.id]) {
        expect(
          controls,
          isNot(contains(bare)),
          reason:
              '裸引擎参数 id $bare 不该进登记集合：它永远等不到命中，'
              '会让特效页点遍也到不了 90%',
        );
      }
      expect(DebugTrace.instance.hitCount, 0, reason: '还没点过任何控件');

      // 非参数控件：不带 param。
      const chip = ValueKey<String>('unit.chip');
      await _tapExpectSingleHit(
        tester,
        find.byKey(chip),
        id: 'unit.chip',
        expectParamAbsent: true,
        expectRect: true,
      );
      await _tapExpectSingleHit(
        tester,
        find.byKey(const ValueKey<String>('unit.choice#1')),
        id: 'unit.choice#1',
        expectParamAbsent: true,
      );
      await _tapExpectSingleHit(
        tester,
        find.byKey(const ValueKey<String>('unit.seg#1')),
        id: 'unit.seg#1',
        expectParamAbsent: true,
      );
      await _tapExpectSingleHit(
        tester,
        find.byKey(const ValueKey<String>('unit.action')),
        id: 'unit.action',
        expectParamAbsent: true,
      );
      // 参数绑定控件：带引擎参数 id，链路核对按它与 engine.ack 对账。
      await _tapExpectSingleHit(
        tester,
        find.byKey(ValueKey<String>(gateId)),
        id: gateId,
        param: gate.id,
      );
      await _tapExpectSingleHit(
        tester,
        find.byKey(ValueKey<String>('${bass.id}#1')),
        id: '${bass.id}#1',
        param: bass.id,
      );
      await _tapExpectSingleHit(
        tester,
        find.byKey(ValueKey<String>(autoGainId)),
        id: autoGainId,
        param: autoGain.id,
      );
      await _tapExpectSingleHit(
        tester,
        find.byKey(ValueKey<String>(tubeId)),
        id: tubeId,
        param: tube.id,
        drag: const Offset(60, 0),
      );
      expect(DebugTrace.instance.hitCount, 8);
      expect(
        DebugTrace.instance.controls,
        containsAll([
          'unit.chip',
          'unit.choice#1',
          'unit.seg#0',
          'unit.seg#1',
          'unit.action',
          gateId,
          '${bass.id}#0',
          '${bass.id}#1',
          autoGainId,
          tubeId,
        ]),
        reason: '点击不会往登记集合里塞新 id（旧 uiControl 会）',
      );
    });

    testWidgets('特效页·压缩器多段总开关：两段各一枚 id，命中带 comp.mb_enable', (tester) async {
      // L-38 残余（2026-12-28）：这个开关是 Material SegmentedButton，不在
      // 自报的基础控件之列，此前 comp 的 22 个参数只有它不进单通道对账。
      final model = AppModel(testing: true);
      model.setCompEnabled(true);
      await pumpAuraApp(
        tester,
        size: const Size(1280, 2400),
        page: AuraTestPage.effects,
        model: model,
        effectsCategory: 'core',
        // 多段总开关在 Android 上整体禁用（PlatformProfile.uiIsAndroid）；
        // flutter_test 的默认平台正是 Android，回放生成器也按录制 OS 覆写。
        targetPlatform: TargetPlatform.windows,
      );
      await tester.pumpAndSettle();

      final mb = ParamRegistry.compMbEnable;
      // 没点到也在分母里；序号口径同 AuraSegmented（#0 经典 / #1 分频）。
      expect(
        DebugTrace.instance.controls,
        containsAll(['compModeSelector#0', 'compModeSelector#1']),
      );
      final crossover = find.byKey(const ValueKey<String>('compModeSelector#1'));
      final hitOn = await _tapExpectSingleHit(
        tester,
        crossover,
        id: 'compModeSelector#1',
        param: mb.id,
        expectRect: true,
      );
      expect(model.compMultiband, isTrue, reason: '点了分频段须真的切到多段');
      expect(
        _data(hitOn)['value'],
        isTrue,
        reason: 'value 是操作后的值：回放按它断言模型（expectParamValue）',
      );
      // 录到的矩形是这一段的，不是整条控件：整条的中心落在两段交界，
      // 回放时分不出点了哪一段。
      final whole = tester.getRect(
        find.byKey(const ValueKey<String>('compModeSelector')),
      );
      final recordedOn = _recordedRect(hitOn);
      expect(
        recordedOn.width,
        lessThan(whole.width * 0.75),
        reason: '录制矩形宽 ${recordedOn.width} 接近整条 ${whole.width}',
      );
      expect(
        recordedOn.center.dx,
        greaterThan(whole.center.dx),
        reason: '#1 是右半段（分频）',
      );

      // 切回经典：另一段是另一枚 id，各自一条，值随之翻转。
      final hitOff = await _tapExpectSingleHit(
        tester,
        find.byKey(const ValueKey<String>('compModeSelector#0')),
        id: 'compModeSelector#0',
        param: mb.id,
        expectRect: true,
      );
      expect(model.compMultiband, isFalse);
      expect(_data(hitOff)['value'], isFalse);

      // 已选中的那一段再点：没有回调（空选不允许），不得冒出任何 ui 控件
      // 事件——模型值没变，对账里不该出现一条「命中」。
      final seq = _lastSeq();
      await tester.tap(find.byKey(const ValueKey<String>('compModeSelector#0')));
      await tester.pump();
      final stray = _interactionEventsAfter(seq);
      expect(stray, isEmpty,
          reason: '点已选中的分段不应产生 ui 控件事件，'
              '实际 ${stray.map((e) => e.action).toList()}');
      expect(model.compMultiband, isFalse);
    });

    testWidgets('外壳（窄屏）：电源键与底部导航项', (tester) async {
      final model = await pumpAuraApp(
        tester,
        size: const Size(360, 800),
        page: AuraTestPage.effects,
      );

      final power = find.byKey(const ValueKey<String>('shell.bottomPower'));
      await _tapExpectSingleHit(
        tester,
        power,
        id: 'shell.bottomPower',
        expectParamAbsent: true,
        expectRect: true,
      );
      final bypass = model.bypass;
      expect(bypass, isTrue, reason: '电源键点击后须真的切了旁路');

      final nav = find.byKey(const ValueKey<String>('shell.nav.effects'));
      await _tapExpectSingleHit(
        tester,
        nav,
        id: 'shell.nav.effects',
        expectParamAbsent: true,
        expectRect: true,
      );
    });

    testWidgets('外壳（桌面）：导轨折叠键、导轨导航项与顶栏入口', (tester) async {
      await pumpAuraApp(
        tester,
        size: const Size(1400, 900),
        page: AuraTestPage.effects,
      );

      // pumpAuraApp 切到目标页本身就是点导航（shell.railNav.effects 已命中），
      // 所以这里点另一页的导航项。顶栏的设置入口放最后：它会弹覆盖层。
      final toggle = find.byKey(const ValueKey<String>('shell.railToggle'));
      await _tapExpectSingleHit(
        tester,
        toggle,
        id: 'shell.railToggle',
        expectParamAbsent: true,
        expectRect: true,
      );
      final nav = find.byKey(const ValueKey<String>('shell.railNav.chain'));
      await _tapExpectSingleHit(
        tester,
        nav,
        id: 'shell.railNav.chain',
        expectParamAbsent: true,
        expectRect: true,
      );
      final top = find.byKey(
        const ValueKey<String>('shell.topAction.settings'),
      );
      await _tapExpectSingleHit(
        tester,
        top,
        id: 'shell.topAction.settings',
        expectParamAbsent: true,
        expectRect: true,
      );
    });

    testWidgets('插件页：自报控件都在构建期登记，点击只出一条 control.hit', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('auradsp_sc_plug');
      ConfigManager.baseDirOverride = tempDir.path;
      addTearDown(() => ConfigManager.baseDirOverride = null);
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final model = AppModel(testing: true);
      model.pluginManager.onPluginScanned(
        1,
        jsonEncode([
          {
            'id': 'a-1',
            'name': 'A One',
            'bundleName': 'Pack A',
            'vendor': 'BundleCo',
            'version': '1.0',
            'format': 'CLAP',
            'path': '/plugins/PackA.clap',
          },
          {
            // 同一包裹两个子项才会渲染包裹头（单子项包裹直接平铺）。
            'id': 'a-2',
            'name': 'A Two',
            'bundleName': 'Pack A',
            'vendor': 'BundleCo',
            'version': '1.0',
            'format': 'CLAP',
            'path': '/plugins/PackA.clap',
          },
        ]),
      );
      await pumpAuraApp(
        tester,
        size: const Size(1280, 900),
        page: AuraTestPage.plugins,
        model: model,
      );
      await tester.pumpAndSettle();

      // 这些都是「自己上报」的控件（不走基础控件的统一登记），
      // 各自在 build 里登记；列表条目的载入按钮没点过也在分母里。
      expect(
        DebugTrace.instance.controls,
        containsAll([
          'plug.filter.all',
          'plug.filter.vst3',
          'plug.vendor.BundleCo',
          'plug.bundle.header#/plugins/PackA.clap',
          'plug.item.a-1',
          'plug.slot.1',
          'plug.slot.2',
        ]),
      );
      await _tapExpectSingleHit(
        tester,
        find.byKey(const ValueKey<String>('plug.vendor.BundleCo')),
        id: 'plug.vendor.BundleCo',
        expectParamAbsent: true,
        expectRect: true,
      );
      // VST3 筛选放最后：点了之后列表里只剩 VST3，上面的 CLAP 条目与厂商组都没了。
      await _tapExpectSingleHit(
        tester,
        find.byKey(const ValueKey<String>('plug.filter.vst3')),
        id: 'plug.filter.vst3',
        expectParamAbsent: true,
        expectRect: true,
      );
      await _tapExpectSingleHit(
        tester,
        find.byKey(const ValueKey<String>('plug.slot.2')),
        id: 'plug.slot.2',
        expectParamAbsent: true,
        expectRect: true,
      );
    });
  });
}
