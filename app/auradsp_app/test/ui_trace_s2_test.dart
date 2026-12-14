/*
 * ui_trace_s2_test.dart — UI 录制 S2 的可断言事实（2026-12-13）
 *
 * S2 的完成定义（docs/20-执行/UI交互录制与坐标化UI测试体系-设计-2026-12-07.md
 * §9.2）：插件页与特效页所有可点击控件都有 controlHit + ValueKey。真机
 * 「点遍全页」的覆盖率录制须业主来做；这里锁的是不依赖真机的那一半：
 *
 *   1. 基础控件约定（debug_trace.dart 的 baseControlTraceId）：带
 *      ValueKey<String> 才自报，id 即 key，录制矩形等于 find.byKey 定位到
 *      的矩形（§6.4）；没 key 的不出 control.hit（只退化为 ui.tap）。
 *   2. 不重复上报：一次点击恰好一条 control.hit。参数控件（ParamSwitch /
 *      ParamChoiceChips 等）的 key 直接挂在基础控件上、由控件自己登记与
 *      自报（2026-12-13 合并为单通道；更细的契约见
 *      ui_trace_single_channel_test.dart）。重复会让采集器把一次点击合成
 *      repeat: 2，回放时开关被点两下。
 *   3. 录制 id 在同一屏内唯一：生成器对每步断言 find.byKey(...).findsOneWidget，
 *      重名即必红。宽屏与窄屏各查一遍（两套布局的控件不同）。
 *
 * 断言读的是 DebugTrace 的内存事件（lastEvents），不依赖落盘定时器。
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
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:auradsp_app/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '_ui_probe.dart';

/// 控件内部的局部 key：只在同一个父节点下要求唯一，不是录制 id。
///
/// `busy` / `label` 是 AuraChip 里 AnimatedSwitcher 的两个子项——屏上有几枚
/// chip 就重复几次，属于 Flutter 允许且预期的用法。
const _localKeys = {'busy', 'label'};

/// 在台的 `ValueKey<String>` 里重复的 id，按字典序列出。
List<String> _duplicateStringKeys(WidgetTester tester) {
  final seen = <String>{};
  final dup = <String>{};
  for (final w in tester.allWidgets) {
    final key = w.key;
    if (key is! ValueKey<String> || _localKeys.contains(key.value)) continue;
    if (!seen.add(key.value)) dup.add(key.value);
  }
  return dup.toList()..sort();
}

/// 最近一次事件的序号；之后发生的事件用 [_hitsAfter] 取。
int _lastSeq() {
  final events = DebugTrace.instance.lastEvents;
  return events.isEmpty ? 0 : events.last.seq;
}

/// [seq] 之后的 control.hit 事件。
List<DebugEvent> _hitsAfter(int seq) => DebugTrace.instance.lastEvents
    .where((e) => e.action == 'control.hit' && e.seq > seq)
    .toList();

Map<String, Object?> _data(DebugEvent e) => e.data ?? const {};

/// 录制矩形（逻辑像素）。录制端保留 1 位小数，比较要带容差。
Rect _recordedRect(DebugEvent e) {
  final rect = (_data(e)['geo'] as Map)['rect'] as Map;
  return Rect.fromLTWH(
    (rect['x'] as num).toDouble(),
    (rect['y'] as num).toDouble(),
    (rect['w'] as num).toDouble(),
    (rect['h'] as num).toDouble(),
  );
}

/// 录制矩形必须与 find.byKey 定位到的控件矩形一致（§6.4）。
void _expectRecordedRect(DebugEvent e, Rect actual, {String? reason}) {
  final r = _recordedRect(e);
  expect(r.left, closeTo(actual.left, 0.06), reason: '${reason ?? ''} 左边');
  expect(r.top, closeTo(actual.top, 0.06), reason: '${reason ?? ''} 上边');
  expect(r.width, closeTo(actual.width, 0.06), reason: '${reason ?? ''} 宽');
  expect(r.height, closeTo(actual.height, 0.06), reason: '${reason ?? ''} 高');
}

/// 把（可能在滚动区外的）控件滚进视口，返回它此时的矩形。
Future<Rect> _scrollIntoView(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  return tester.getRect(finder);
}

Widget _host(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  theme: withAuraExtension(ThemeData.dark(), auraDark),
  home: Scaffold(body: Center(child: child)),
);

void _viewport(WidgetTester tester, Size logical) {
  tester.view.physicalSize = logical;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('auradsp_trace_s2');
    // 只开文件与内存态，不装周期定时器（fake_async 下 pending timer 判失败）。
    DebugTrace.instance.openForTesting('${tmp.path}/trace.jsonl');
  });

  tearDown(() {
    DebugTrace.instance.resetForTesting();
    tmp.deleteSync(recursive: true);
  });

  group('基础控件：带 ValueKey<String> 才自报，id 即 key', () {
    testWidgets('AuraSwitch：一条命中，矩形与 find.byKey 一致', (tester) async {
      _viewport(tester, const Size(400, 300));
      const key = ValueKey<String>('unit.switch');
      var changed = 0;
      await tester.pumpWidget(
        _host(
          AuraSwitch(
            key: key,
            traceSection: 'unit',
            value: false,
            onChanged: (_) => changed++,
          ),
        ),
      );

      // 构建期登记：覆盖率分母要含没被点到的控件。
      final registered = DebugTrace.instance.lastEvents
          .where((e) => e.action == 'control.register')
          .map((e) => e.data?['id'])
          .toList();
      expect(registered, contains('unit.switch'));

      await tester.tap(find.byKey(key));
      await tester.pump();

      final hits = _hitsAfter(0);
      expect(hits, hasLength(1), reason: '一次点击恰好一条 control.hit');
      expect(_data(hits.single)['id'], 'unit.switch');
      expect(_data(hits.single)['widget'], 'auraSwitch');
      expect(_data(hits.single)['section'], 'unit');
      expect(_data(hits.single)['value'], true, reason: '报的是点击后的新状态');
      _expectRecordedRect(
        hits.single,
        tester.getRect(find.byKey(key)),
        reason: '录制矩形必须等于 find.byKey 定位到的矩形（§6.4）',
      );
      expect(changed, 1);
    });

    testWidgets('AuraSwitch：没 key 就不上报，业务回调照常', (tester) async {
      _viewport(tester, const Size(400, 300));
      var changed = 0;
      await tester.pumpWidget(
        _host(AuraSwitch(value: false, onChanged: (_) => changed++)),
      );

      await tester.tap(find.byType(AuraSwitch));
      await tester.pump();

      expect(_hitsAfter(0), isEmpty, reason: '没 key 的实例由调用方决定是否上报');
      expect(changed, 1);
    });

    testWidgets('AuraChip：一条命中并带 label', (tester) async {
      _viewport(tester, const Size(400, 300));
      const key = ValueKey<String>('unit.chip');
      await tester.pumpWidget(
        _host(AuraChip('Chip', key: key, traceSection: 'unit', onTap: () {})),
      );

      await tester.tap(find.byKey(key));
      await tester.pump();

      final hits = _hitsAfter(0);
      expect(hits, hasLength(1));
      expect(_data(hits.single)['id'], 'unit.chip');
      expect(_data(hits.single)['widget'], 'chip');
      expect(_data(hits.single)['label'], 'Chip');
      expect(_data(hits.single), isNot(contains('value')));
      _expectRecordedRect(hits.single, tester.getRect(find.byKey(key)));
    });

    testWidgets('AuraSegmented：每个分段一枚 id，矩形是该分段而不是整条', (tester) async {
      _viewport(tester, const Size(400, 300));
      const key = ValueKey<String>('unit.seg');
      int? picked;
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 300,
            child: AuraSegmented<int>(
              key: key,
              traceSection: 'unit',
              segments: const [
                AuraSegment(0, 'A'),
                AuraSegment(1, 'B'),
                AuraSegment(2, 'C'),
              ],
              selected: 0,
              onChanged: (v) => picked = v,
            ),
          ),
        ),
      );

      final second = find.byKey(const ValueKey<String>('unit.seg#1'));
      expect(second, findsOneWidget);
      // 分段矩形落在整条控件内部，宽度是内缩后（两侧各 3）的三分之一。
      final whole = tester.getRect(find.byKey(key));
      final seg = tester.getRect(second);
      // 宽度约为三分之一即可（控件有内缩，不卡精确值）。
      expect(seg.width, closeTo(whole.width / 3, whole.width / 12));
      expect(whole.contains(seg.topLeft), isTrue);
      expect(whole.contains(seg.bottomRight), isTrue);

      final seq = _lastSeq();
      await tester.tap(second);
      await tester.pump();

      final hits = _hitsAfter(seq);
      expect(hits, hasLength(1));
      expect(_data(hits.single)['id'], 'unit.seg#1');
      expect(_data(hits.single)['widget'], 'segment');
      expect(_data(hits.single)['label'], 'B');
      expect(_data(hits.single)['value'], 1);
      _expectRecordedRect(hits.single, seg);
      expect(picked, 1);
    });

    testWidgets('AuraChoiceChip：一条命中（选项类）', (tester) async {
      _viewport(tester, const Size(400, 300));
      const key = ValueKey<String>('unit.choice#1');
      await tester.pumpWidget(
        _host(
          AuraChoiceChip(
            key: key,
            traceSection: 'unit',
            label: 'Opt',
            selected: false,
            onTap: () {},
          ),
        ),
      );

      await tester.tap(find.byKey(key));
      await tester.pump();

      final hits = _hitsAfter(0);
      expect(hits, hasLength(1));
      expect(_data(hits.single)['id'], 'unit.choice#1');
      expect(_data(hits.single)['widget'], 'choice');
      _expectRecordedRect(hits.single, tester.getRect(find.byKey(key)));
    });

    testWidgets('AuraDropdown：选中一项后上报下拉本体与所选值', (tester) async {
      _viewport(tester, const Size(400, 300));
      const key = ValueKey<String>('unit.dropdown');
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 200,
            child: AuraDropdown<String>(
              key: key,
              traceSection: 'unit',
              value: 'A',
              items: const [
                DropdownMenuItem(value: 'A', child: Text('Option A')),
                DropdownMenuItem(value: 'B', child: Text('Option B')),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      );

      final body = tester.getRect(find.byKey(key));
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Option B').last);
      await tester.pumpAndSettle();

      final hits = _hitsAfter(0);
      expect(hits, hasLength(1));
      expect(_data(hits.single)['id'], 'unit.dropdown');
      expect(_data(hits.single)['widget'], 'dropdown');
      expect(_data(hits.single)['value'], 'B');
      _expectRecordedRect(
        hits.single,
        body,
        reason: '录的是收起的下拉本体（点它才弹菜单），不是菜单项',
      );
    });

    testWidgets('AuraTracedAction：key 由包装挂，点击上报自身矩形', (tester) async {
      _viewport(tester, const Size(400, 300));
      var fired = 0;
      await tester.pumpWidget(
        _host(
          AuraTracedAction(
            id: 'unit.action',
            section: 'unit',
            label: 'Do it',
            value: 'x',
            builder: (_, report) => FilledButton(
              onPressed: () {
                report();
                fired++;
              },
              child: const Text('Go'),
            ),
          ),
        ),
      );

      final finder = find.byKey(const ValueKey<String>('unit.action'));
      expect(finder, findsOneWidget);
      final rect = tester.getRect(finder);

      await tester.tap(finder);
      await tester.pump();

      final hits = _hitsAfter(0);
      expect(hits, hasLength(1));
      expect(_data(hits.single)['id'], 'unit.action');
      expect(_data(hits.single)['widget'], 'button');
      expect(_data(hits.single)['section'], 'unit');
      expect(_data(hits.single)['label'], 'Do it');
      expect(_data(hits.single)['value'], 'x');
      _expectRecordedRect(hits.single, rect);
      expect(fired, 1);
    });
  });

  group('特效页', () {
    // 五个分类 × 宽/窄两种布局。两套布局的控件不同（窄屏多出下拉），逐个查。
    const categories = ['front', 'core', 'stereo_only', 'spatial', 'late'];
    const layouts = <String, Size>{'宽屏': Size(1280, 860), '窄屏': Size(390, 844)};

    for (final layout in layouts.entries) {
      for (final cat in categories) {
        testWidgets('${layout.key} / $cat：录制 id 不重名', (tester) async {
          final model = await pumpAuraApp(
            tester,
            size: layout.value,
            page: AuraTestPage.effects,
            effectsCategory: cat,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(model.effectsCategory, cat);

          final dup = _duplicateStringKeys(tester);
          expect(
            dup,
            isEmpty,
            reason: '$cat 下这些 ValueKey 重名，find.byKey 无法唯一定位',
          );
        });
      }
    }

    testWidgets('手写控件带稳定 id：混响预设 chip 一次点击一条命中', (tester) async {
      final model = await pumpAuraApp(
        tester,
        size: const Size(1280, 860),
        page: AuraTestPage.effects,
        effectsCategory: 'spatial',
      );
      // 混响默认关：关着的卡片是折叠的，内容收起，点不到。
      model.setSpatialReverbEnabled(true);
      await tester.pumpAndSettle();

      final chip = find.byKey(const ValueKey<String>('reverb.preset#2'));
      expect(chip, findsOneWidget, reason: '预设 chip 须带 <引擎 id>#<序号> 的 key');
      final rect = await _scrollIntoView(tester, chip);

      final seq = _lastSeq();
      await tester.tap(chip);
      await tester.pump();

      final hits = _hitsAfter(seq);
      expect(hits, hasLength(1));
      expect(_data(hits.single)['id'], 'reverb.preset#2');
      expect(_data(hits.single)['widget'], 'chip');
      expect(_data(hits.single)['section'], 'reverb');
      _expectRecordedRect(hits.single, rect);
    });

    testWidgets('手写滑块：id 是 param.<引擎 id>，section 是卡片分节名', (tester) async {
      final model = await pumpAuraApp(
        tester,
        size: const Size(1280, 860),
        page: AuraTestPage.effects,
        effectsCategory: 'spatial',
      );
      model.setSpatialReverbEnabled(true);
      await tester.pumpAndSettle();

      // 干湿比滑块在混响卡主体（不在折叠的高级面板里）。
      final slider = find.byKey(const ValueKey<String>('param.reverb.wet'));
      expect(slider, findsOneWidget, reason: '手写滑块须带 param.<引擎 id> 的 key');
      final rect = await _scrollIntoView(tester, slider);

      // 点滑块最右端：值拉满，必然触发 onChanged。
      final seq = _lastSeq();
      await tester.tapAt(Offset(rect.right - 6, rect.center.dy));
      await tester.pump();

      final hits = _hitsAfter(seq)
          .where((e) => _data(e)['id'] == 'param.reverb.wet');
      expect(hits, isNotEmpty, reason: '拖动手写滑块须上报 control.hit');
      expect(_data(hits.first)['widget'], 'slider');
      expect(
        _data(hits.first)['section'],
        'reverb',
        reason: 'section 须是卡片分节名，生成器才能加载对的分类',
      );
      _expectRecordedRect(hits.first, rect);
    });

    testWidgets('参数控件走基础控件统一机制：一次点击恰好一条 control.hit', (tester) async {
      // ParamSwitch / ParamChoiceChips 的 key 直接挂在 AuraSwitch /
      // AuraChoiceChip 上，由控件自己登记、自报（2026-12-13 合并为单通道，
      // 此前是调用方自报 + key 挂外层包装）。若有人在外面再包一层上报，
      // 这里立刻变红。
      _viewport(tester, const Size(600, 400));
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(
        _host(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ParamSwitch(param: ParamRegistry.gateEnable, model: model),
              ParamChoiceChips(
                param: ParamRegistry.bassMode,
                model: model,
                enabled: true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final switchFinder = find.byKey(
        ValueKey<String>('param.${ParamRegistry.gateEnable.id}'),
      );
      expect(switchFinder, findsOneWidget);
      final beforeSwitch = _lastSeq();
      await tester.tap(switchFinder);
      await tester.pump();
      final switchHits = _hitsAfter(beforeSwitch);
      expect(switchHits, hasLength(1), reason: '参数开关一次点击恰好一条 control.hit');
      expect(_data(switchHits.single)['id'], 'param.gate.enable');
      expect(_data(switchHits.single)['widget'], 'auraSwitch');
      expect(_data(switchHits.single)['param'], 'gate.enable');

      final chipFinder = find.byKey(
        ValueKey<String>('${ParamRegistry.bassMode.id}#1'),
      );
      expect(chipFinder, findsOneWidget);
      final beforeChoice = _lastSeq();
      await tester.tap(chipFinder);
      await tester.pump();
      final choiceHits = _hitsAfter(beforeChoice);
      expect(choiceHits, hasLength(1), reason: '参数选项 chip 一次点击恰好一条');
      expect(_data(choiceHits.single)['id'], 'bass.mode#1');
      expect(_data(choiceHits.single)['widget'], 'choice');
      expect(_data(choiceHits.single)['param'], 'bass.mode');
    });
  });

  group('插件页', () {
    AppModel seededModel() {
      final tempDir = Directory.systemTemp.createTempSync('auradsp_s2_plug');
      ConfigManager.baseDirOverride = tempDir.path;
      addTearDown(() => ConfigManager.baseDirOverride = null);
      final model = AppModel(testing: true);
      model.pluginManager.onPluginScanned(
        1,
        jsonEncode([
          // 包裹一：两个子项，路径 A。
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
            'id': 'a-2',
            'name': 'A Two',
            'bundleName': 'Pack A',
            'vendor': 'BundleCo',
            'version': '1.0',
            'format': 'CLAP',
            'path': '/plugins/PackA.clap',
          },
          // 包裹二：同厂商、另一个路径。旧实现的包裹头是 const 同名 key，
          // 页面上有两个包裹就会重名。
          {
            'id': 'b-1',
            'name': 'B One',
            'bundleName': 'Pack B',
            'vendor': 'BundleCo',
            'version': '1.0',
            'format': 'CLAP',
            'path': '/plugins/PackB.clap',
          },
          {
            'id': 'b-2',
            'name': 'B Two',
            'bundleName': 'Pack B',
            'vendor': 'BundleCo',
            'version': '1.0',
            'format': 'CLAP',
            'path': '/plugins/PackB.clap',
          },
          // 两个快扫条目：id 为空，旧实现会撞成 plug.item.。
          {
            'id': '',
            'name': 'Quick One',
            'vendor': 'Loose',
            'version': '1.0',
            'format': 'CLAP',
            'path': '/plugins/Quick1.clap',
            'fromQuickScan': true,
          },
          {
            'id': '',
            'name': 'Quick Two',
            'vendor': 'Loose',
            'version': '1.0',
            'format': 'CLAP',
            'path': '/plugins/Quick2.clap',
            'fromQuickScan': true,
          },
        ]),
      );
      return model;
    }

    for (final layout in const <String, Size>{
      '宽屏': Size(1280, 900),
      '窄屏': Size(390, 844),
    }.entries) {
      testWidgets('${layout.key}：录制 id 不重名（两个包裹 + 两个无 id 条目）', (tester) async {
        final model = seededModel();
        await pumpAuraApp(
          tester,
          size: layout.value,
          page: AuraTestPage.plugins,
          model: model,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final dup = _duplicateStringKeys(tester);
        expect(dup, isEmpty, reason: '插件页这些 ValueKey 重名：$dup');

        // 包裹头逐个可定位（带路径后缀），不再共用一个 const key。
        expect(
          find.byKey(
            const ValueKey<String>('plug.bundle.header#/plugins/PackA.clap'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey<String>('plug.bundle.header#/plugins/PackB.clap'),
          ),
          findsOneWidget,
        );
        // 包内子项按插件 id。
        expect(
          find.byKey(const ValueKey<String>('plug.item.a-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('plug.item.b-2')),
          findsOneWidget,
        );
        // 无 id 的快扫条目退回路径作标识。
        expect(
          find.byKey(const ValueKey<String>('plug.item./plugins/Quick1.clap')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('plug.item./plugins/Quick2.clap')),
          findsOneWidget,
        );
      });
    }

    testWidgets('筛选药丸 / 厂商头 / 包裹头：一次点击一条命中，矩形一致', (tester) async {
      final model = seededModel();
      await pumpAuraApp(
        tester,
        size: const Size(1280, 900),
        page: AuraTestPage.plugins,
        model: model,
      );
      await tester.pumpAndSettle();

      Future<void> tapAndCheck(String id, String widget) async {
        final finder = find.byKey(ValueKey<String>(id));
        expect(finder, findsOneWidget, reason: '找不到 $id');
        final rect = await _scrollIntoView(tester, finder);
        final seq = _lastSeq();
        await tester.tap(finder);
        await tester.pumpAndSettle();
        final fresh = _hitsAfter(seq);
        expect(fresh, hasLength(1), reason: '$id 一次点击恰好一条 control.hit');
        expect(_data(fresh.single)['id'], id);
        expect(_data(fresh.single)['widget'], widget);
        expect(
          _data(fresh.single)['section'],
          'plugins',
          reason: 'section 须是 plugins，生成器才切到插件页',
        );
        _expectRecordedRect(fresh.single, rect, reason: '$id 的录制矩形');
      }

      await tapAndCheck('plug.filter.vst3', 'pill');
      await tapAndCheck('plug.filter.all', 'pill');
      await tapAndCheck('plug.vendor.BundleCo', 'vendorHeader');
      await tapAndCheck('plug.vendor.BundleCo', 'vendorHeader');
      await tapAndCheck(
        'plug.bundle.header#/plugins/PackA.clap',
        'bundleHeader',
      );
    });

    testWidgets('插槽 tab 仍只上报一次（回归）', (tester) async {
      final model = seededModel();
      await pumpAuraApp(
        tester,
        size: const Size(1280, 900),
        page: AuraTestPage.plugins,
        model: model,
      );
      await tester.pumpAndSettle();

      final tab = find.byKey(const ValueKey<String>('plug.slot.2'));
      final seq = _lastSeq();
      await tester.tap(tab);
      await tester.pumpAndSettle();
      final fresh = _hitsAfter(seq);
      expect(fresh, hasLength(1));
      expect(_data(fresh.single)['id'], 'plug.slot.2');
    });
  });
}
