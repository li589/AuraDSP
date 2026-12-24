/*
 * preset_apply_rollback_test.dart — 预设 apply 的节级失败回滚（APP-26，批 D10，
 * 2026-12-21）。
 *
 * SES-1 让值类型错误的节「整节跳过」，但校验只覆盖 spec。节级钩子
 * （postApply）自己解析的列表/自定义键抛出时，常规参数已生效、
 * customApplyOnly 节可能已写了一半——记为跳过，实际却是混合态。
 *
 * 每个用例都从模型当前快照造预设，只把目标节改坏：其余节等于现状，
 * 应用后目标节必须与坏节应用前的镜像逐字节一致。
 */
import 'dart:convert';

import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppModel m;

  setUp(() {
    m = AppModel(testing: true);
  });

  tearDown(() => m.dispose());

  String sectionJson(String section) =>
      jsonEncode(PresetLibrary.snapshot(m, name: '__t__').params[section]);

  /// 基于当前状态造一份「只有 [section] 不同」的预设。
  AuraPreset presetWith(
      String section, void Function(Map<String, dynamic> sec) corrupt) {
    final params = PresetLibrary.snapshot(m, name: 'broken').params;
    final sec = Map<String, dynamic>.from(params[section] as Map<String, dynamic>);
    corrupt(sec);
    params[section] = sec;
    return AuraPreset(name: 'broken', createdAt: '', params: params);
  }

  group('钩子解析失败 → 整节回到应用前', () {
    test('EQ：gains 含字符串 → 段数/滤波器/Q/增益/旁路全部复原', () {
      final before = sectionJson('eq');
      final beforeBands = m.eqBandsCount;
      final beforeFilter = m.eqFilter;
      final beforeBypass = m.eqBypass;
      final beforeQ = m.eqQ;
      final beforeGains = List<double>.of(m.eqGains);
      final preset = presetWith('eq', (eq) {
        eq.remove('qs'); // 只留标量 q → 钩子先走 fillEqQ 再解析 gains
        eq['q'] = beforeQ == 2.5 ? 3.5 : 2.5;
        eq['bandsCount'] = beforeBands == 31 ? 15 : 31;
        eq['filter'] = beforeFilter == 2 ? 0 : 2;
        eq['bypass'] = !beforeBypass; // 总开关：钩子失败后本不该生效
        eq['gains'] = [6.0, 6.0, 6.0, 6.0, 6.0, 'oops'];
      });

      final skipped = PresetLibrary.apply(m, preset);

      expect(skipped, greaterThanOrEqualTo(1));
      expect(sectionJson('eq'), before, reason: '目标节必须与坏节应用前逐字节一致');
      expect(m.eqBandsCount, beforeBands);
      expect(m.eqFilter, beforeFilter);
      expect(m.eqBypass, beforeBypass);
      expect(m.eqQ, beforeQ, reason: '标量 Q 被坏预设的 fillEqQ 改过，回滚要一并复原');
      expect(m.eqGains, beforeGains);
      expect(m.presetPartiallyApplied, isTrue);
      expect(m.presetDirty, isTrue, reason: '部分应用不得伪装成完整干净态');
    });

    test('stereo（customApplyOnly）：on 已写入后 bands 抛出 → 全部复原', () {
      final before = sectionJson('stereo');
      final preset = presetWith('stereo', (st) {
        st['on'] = !m.stereoOn;
        st['mix'] = m.stereoMix == 0.9 ? 0.1 : 0.9;
        st['bands'] = [0.9, 0.9, 'oops', 0.1, 0.1];
      });

      expect(PresetLibrary.apply(m, preset), greaterThanOrEqualTo(1));

      expect(sectionJson('stereo'), before,
          reason: '此前 on 已翻转、开关与 mix 留在坏预设的值上');
    });

    test('liveprog（customApplyOnly）：params 已写入后 enabled 抛出 → lpParams 复原', () {
      // 注意必须让钩子真的写到一半：params 列表自身含坏元素会在 .toList()
      // 处整体抛出、什么都没写，那种形态去掉回滚也绿，钉不住修复。
      final before = List<double>.of(m.lpParams);
      final preset = presetWith('liveprog', (lp) {
        lp['params'] = [0.11, 0.22, ...before.skip(2)];
        lp['enabled'] = 1; // 手改预设常见写法：钩子按 bool 强转失败
      });

      expect(PresetLibrary.apply(m, preset), greaterThanOrEqualTo(1));

      expect(m.lpParams, before, reason: '钩子已写入 lpParams 后才在 enabled 处抛出');
    });
  });

  group('校验拦截的节不需要回滚', () {
    test('spec 值类型错误：写模型前就被拦下，目标节不变', () {
      final before = sectionJson('eq');
      final preset = presetWith('eq', (eq) {
        eq['bandsCount'] = 'many';
        eq['gains'] = [1.0, 2.0, 'oops'];
      });

      expect(PresetLibrary.apply(m, preset), greaterThanOrEqualTo(1));

      expect(sectionJson('eq'), before);
    });
  });

  group('RV22-APP-09 钩子元素预校验 / chainOrder / routing 镜像', () {
    test('钩子列表元素坏值在写模型前拦截（零通知、整节不变）', () {
      final before = sectionJson('eq');
      final sec = Map<String, dynamic>.from(
        PresetLibrary.snapshot(m, name: 'x').params['eq']
            as Map<String, dynamic>,
      );
      sec['bandsCount'] = m.eqBandsCount == 31 ? 15 : 31;
      sec['gains'] = [6.0, 6.0, 'oops'];
      var notifications = 0;
      void listener() => notifications++;
      m.addListener(listener);
      addTearDown(() => m.removeListener(listener));

      final skipped = PresetLibrary.apply(
        m,
        AuraPreset(name: 'bad-hook', createdAt: '', params: {'eq': sec}),
        fullRewrite: false,
      );

      expect(skipped, greaterThanOrEqualTo(1));
      expect(sectionJson('eq'), before);
      expect(notifications, 0,
          reason: '预校验应在任何 spec 写入前拦截，而不是写后靠回滚');
    });

    test('stereo bands / post channelTrims 坏元素同样预校验拦截', () {
      final stereoBefore = sectionJson('stereo');
      final postBefore = sectionJson('post');
      final params = PresetLibrary.snapshot(m, name: 'x').params;
      final stereo = Map<String, dynamic>.from(
        params['stereo'] as Map<String, dynamic>,
      );
      stereo['on'] = !m.stereoOn;
      stereo['bands'] = [0.9, 'oops'];
      final post = Map<String, dynamic>.from(
        params['post'] as Map<String, dynamic>,
      );
      post['channelTrims'] = [1.0, 'oops'];

      final skipped = PresetLibrary.apply(
        m,
        AuraPreset(
          name: 'bad-hooks',
          createdAt: '',
          params: {'stereo': stereo, 'post': post},
        ),
        fullRewrite: false,
      );

      expect(skipped, greaterThanOrEqualTo(2));
      expect(sectionJson('stereo'), stereoBefore);
      expect(sectionJson('post'), postBefore);
    });

    test('chainOrder 类型坏值计入 skipped 且不改现有顺序', () {
      final beforeOrder = m.graphOrder;
      final params = PresetLibrary.snapshot(m, name: 'x').params;
      params['chainOrder'] = 123;

      final skipped = PresetLibrary.apply(
        m,
        AuraPreset(name: 'bad-chain', createdAt: '', params: params),
      );

      expect(skipped, greaterThanOrEqualTo(1),
          reason: 'chainOrder 失败不得静默当作完整应用');
      expect(m.graphOrder, beforeOrder);
      expect(m.presetPartiallyApplied, isTrue);
      expect(m.presetDirty, isTrue);
    });

    test('routing 节带 customSnapshot 镜像钩子消费的全部键', () {
      final section = ParamRegistry.bySection['routing']!;
      expect(section.customSnapshot, isNotNull,
          reason: 'routing 回滚镜像必须含钩子写入的键');
      m.setPipelineInputEnabled(false);
      m.setMonitorMirroring(false);
      m.setAsioBufSize(512);
      final mirror = <String, dynamic>{};
      section.customSnapshot!(m, mirror);
      expect(mirror['pipelineInputEnabled'], isFalse);
      expect(mirror['monitorMirroring'], isFalse);
      expect(mirror['asioBufSize'], 512);
      expect(mirror.containsKey('pipelineInputDevice'), isTrue);
      expect(mirror.containsKey('pipelineOutputDevice'), isTrue);
      expect(mirror.containsKey('vaioOutputEndpoint'), isTrue);
      expect(mirror.containsKey('apoTargetEndpoint'), isTrue);
      expect(mirror.containsKey('asioDriver'), isTrue);
      expect(mirror.containsKey('asioOutPair'), isTrue);
      expect(mirror.containsKey('pipelineOutputEnabled'), isTrue);
    });
  });
}
