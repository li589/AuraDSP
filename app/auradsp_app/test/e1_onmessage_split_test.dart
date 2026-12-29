// E1（2026-12-16 立项）`_onMessage` 拆分 —— TDD 契约测试。
//
// 两类：
//  1. **结构契约**（拆分前 RED）：`state_events.dart` 里 `_onMessage` 必须
//     是「分发器 + 按事件族拆出的私有方法」—— 这是本项的实施目标。
//  2. **行为契约**（拆分前后都 GREEN）：经 `handleMessageForTesting` 驱动
//     各事件族，断言字段结局不变（保证拆分是纯搬运、不改行为）。
//
// 结构测试读源码文本（`state_events.dart` 是 part 文件，私有成员从测试
// 不可见）；行为测试走数据面。
import 'dart:io';

import 'package:auradsp_app/core/debug/debug_trace.dart';
import 'package:auradsp_app/core/notice.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

AppModel _model() => AppModel(testing: true);

/// `_onMessage` 的 `params` case 会硬读这些字段（`as int` / `as num`）——
/// 与 `channel_count_setting_test.dart` 里同形的夹具保持一致。
Map<String, dynamic> _paramsEvt({
  int bassEnable = 0,
  num bassGain = 0.0,
  int eqEnable = 0,
}) =>
    <String, dynamic>{
      'evt': 'params',
      'bassEnable': bassEnable,
      'bassGain': bassGain,
      'reverbPreset': -1,
      'stereoMix': 0.0,
      'eqEnable': eqEnable,
      'postGain': 0.0,
      'limiterEnable': 1,
      'lpEnable': 0,
      'lpStatus': 0,
      'convEnable': 0,
      'convReady': 0,
      'convFrames': 0,
      'convChannels': 2,
      'convSrcRate': 48000,
      'convPeak': 0.0,
      'tubeEnable': 0,
      'xfeedEnable': 0,
      'stereoBandUsed': 0,
      'convMix': 1.0,
      'shelfEnable': 0,
      'shelfFreq': 100.0,
      'shelfGain': 0.0,
      'channelsCount': 2,
      'channelsCountMode': 0,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const srcPath = 'lib/core/state/state_events.dart';

  group('E1 结构契约（_onMessage 已拆分）', () {
    late String src;

    setUpAll(() {
      final f = File(srcPath);
      expect(f.existsSync(), isTrue, reason: '找不到 $srcPath');
      src = f.readAsStringSync();
    });

    /// 取 `void _onMessage(` 起、按大括号配对到方法结束的行数。
    int methodBodyLines(String name) {
      final lines = src.split('\n');
      var start = -1;
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].contains('void $name(')) {
          start = i;
          break;
        }
      }
      if (start < 0) return -1;
      var depth = 0;
      var started = false;
      for (var i = start; i < lines.length; i++) {
        for (final ch in lines[i].split('')) {
          if (ch == '{') {
            depth++;
            started = true;
          } else if (ch == '}') {
            depth--;
          }
        }
        if (started && depth == 0) return i - start + 1;
      }
      return -1;
    }

    test('_onMessage 是分发器：方法体 ≤ 160 行（拆分前 1891 行）', () {
      final n = methodBodyLines('_onMessage');
      expect(n, greaterThan(0), reason: '_onMessage 方法体未找到');
      // S4 已完成：终态判据直接生效，不再保留「进行中即可 1890 行」的
      // 逃生口（复核 2026-12-17：该兜底让拆分回退也不会变红）。
      expect(n, lessThanOrEqualTo(160),
          reason: 'E1 终态：_onMessage 只做分发（≥ 57 个 case 需要 ~2-3 行/case）');
    });

    test('按事件族拆出的私有方法存在（已拆族）', () {
      // S1: _onParams/_onViz；S2: _onPluginEvent/_onBackendStatus；
      // S3: _onIsoLifecycle/_onTelemetry。
      for (final name in [
        '_onParams', '_onViz', '_onPluginEvent', '_onBackendStatus',
        '_onIsoLifecycle', '_onTelemetry',
      ]) {
        expect(src.contains('void $name('), isTrue,
            reason: '缺事件族方法 $name（E1 拆分目标）');
      }
    });

    test('全部事件族方法存在（S4 完成条件）', () {
      const all = [
        '_onParams', '_onViz', '_onPluginEvent', '_onBackendStatus',
        '_onIsoLifecycle', '_onTelemetry', '_onParamResult', '_onMiscEvent',
      ];
      final missing = all.where((n) => !src.contains('void $n(')).toList();
      // 复核 2026-12-17：删除 markTestSkipped 逃生口——回退/改名必须判红。
      expect(missing, isEmpty, reason: '缺事件族方法：$missing');
    });

    test('分发器每个 case 都能到达目标族方法的内层 case', () {
      // 复核 2026-12-17：S2 首版把 27 个 plugin case 平铺进一个方法，只有
      // 第一个会执行；现有测试只钉「case 数 55」，钉不住分发→族的映射。
      // 这里逐条解析分发器：case 'x': _onY(raw); break; → _onY 内层 switch
      // 必须存在 case 'x':，避免再次静默路由到 default。
      final lines = src.split('\n');
      var start = -1;
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].contains('void _onMessage(')) {
          start = i;
          break;
        }
      }
      expect(start, greaterThanOrEqualTo(0));
      final routing = RegExp(r"case '([^']+)':\s*(_[A-Za-z0-9]+)\(raw\);");
      final cases = <String, String>{};
      var depth = 0;
      var started = false;
      for (var i = start; i < lines.length; i++) {
        final m = routing.firstMatch(lines[i]);
        if (m != null) cases[m.group(1)!] = m.group(2)!;
        for (final ch in lines[i].split('')) {
          if (ch == '{') {
            depth++;
            started = true;
          } else if (ch == '}') {
            depth--;
          }
        }
        if (started && depth == 0) break;
      }
      expect(cases.length, 60, reason: '分发器 case 数应为 60（RV27-A-03 新增 paramPartialFailure，2026-12-29 新增 outputInfo）');
      for (final entry in cases.entries) {
        final target = entry.value;
        final methodStart = src.indexOf('void $target(');
        expect(methodStart, greaterThanOrEqualTo(0),
            reason: '分发器指向不存在的方法 $target');
        final nextMethod = src.indexOf('void _on', methodStart + 1);
        final body = nextMethod < 0
            ? src.substring(methodStart)
            : src.substring(methodStart, nextMethod);
        if (target == '_onParams' ||
            target == '_onViz' ||
            target == '_onHrtfStatus' ||
            target == '_onLatencyTable' ||
            target == '_onWasapiPerf') {
          // 单 case 族没有内层 switch：方法存在即可（内容由 body 断言守护）。
          continue;
        }
        expect(body.contains("case '${entry.key}':"), isTrue,
            reason: '事件 ${entry.key} 分发到 $target，但该族方法内层 switch '
                '没有对应 case（会落入 default 静默丢弃）');
      }
    });

    test('分发器仍保留 60 个 case（RV27-A-03 新增 paramPartialFailure，2026-12-29 新增 outputInfo）', () {
      final lines = src.split('\n');
      // 从 _onMessage 起点到其结束行之间数 case
      var start = -1;
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].contains('void _onMessage(')) {
          start = i;
          break;
        }
      }
      expect(start, greaterThanOrEqualTo(0));
      var depth = 0;
      var started = false;
      var cases = 0;
      for (var i = start; i < lines.length; i++) {
        if (lines[i].contains(RegExp(r"^\s*case '"))) cases++;
        for (final ch in lines[i].split('')) {
          if (ch == '{') {
            depth++;
            started = true;
          } else if (ch == '}') {
            depth--;
          }
        }
        if (started && depth == 0) break;
      }
      // 注：事件族内层 switch 另有 case；本测试只看 _onMessage 分发器内部。
      expect(cases, 60,
          reason: 'E1 拆分：分发器 case 数应与当前 _onMessage 一致');
    });
  });

  group('E1 行为契约（经 handleMessageForTesting 驱动，拆分前后都应绿）', () {
    test('params 事件仍应用引擎参数回读到 AppModel 字段', () {
      final model = _model();
      addTearDown(model.dispose);

      model.handleMessageForTesting(
          _paramsEvt(bassEnable: 1, bassGain: 6.0, eqEnable: 1));

      expect(model.bassOn, isTrue);
      expect(model.bassGain, 6.0);
      expect(model.eqOn, isTrue);
    });

    /// 缺口#16（2026-12-20）：此前「未知 evt / 缺字段 / Unknown 字段」三条断言
    /// 同义反复——`bassOn` 初值即 false、`isA<bool>` 恒真，handler 把字段冲掉
    /// 也判绿。现在先经一条合法 params 事件把多个字段置成**非默认**哨兵，
    /// 再发坏事件，断言全部哨兵字段保持原值。
    AppModel sentinelModel() {
      final model = _model();
      addTearDown(model.dispose);
      // 与 path_memory_test 同口径：不继承开发机的 sysapo/root 模式
      //（rootEffectAttached 时 _onParams 直接丢弃事件，哨兵置不进去）。
      model.audioMode = 'auto';
      model.rootEffectAttached = false;
      model.handleMessageForTesting(
        _paramsEvt(bassEnable: 1, bassGain: 7.5, eqEnable: 1),
      );
      // 前提：哨兵必须真的不是默认值，否则「保持原值」又是同义反复。
      expect(model.bassOn, isTrue);
      expect(model.bassGain, 7.5);
      expect(model.eqOn, isTrue);
      return model;
    }

    Map<String, Object?> sentinels(AppModel m) => <String, Object?>{
          'bassOn': m.bassOn,
          'bassGain': m.bassGain,
          'eqOn': m.eqOn,
        };

    test('params 事件 Unknown 字段不炸（事件仍被消费）', () {
      final model = sentinelModel();

      final ev = _paramsEvt(bassEnable: 0, bassGain: 0.0, eqEnable: 0)
        ..['definitelyNotAField'] = 123;
      model.handleMessageForTesting(ev);

      // 哨兵原为 true/7.5/true：三个已知字段都按事件更新，才叫「仍被消费」。
      expect(sentinels(model), {
        'bassOn': false,
        'bassGain': 0.0,
        'eqOn': false,
      });
    });

    test('viz 事件仍落到 levelL/levelR（基本形状）', () {
      final model = _model();
      addTearDown(model.dispose);
      // 构造会读机器存量配置，expectedVizBackend 随环境不同（local/
      // sysapo/…）；按模型当前期望的 backend 发帧，避免环境耦合。
      final backend = model.expectedVizBackend;

      model.handleMessageForTesting(<String, dynamic>{
        'evt': 'viz',
        'backend': backend,
        'spectrum': List<double>.filled(32, 0.5),
        'l': -12.0,
        'r': -12.0,
      });

      expect(model.levelL.value, -12.0);
      expect(model.levelR.value, -12.0);
    });

    test('未知 evt 不抛且不改任何字段（switch default 兜底）', () {
      final model = sentinelModel();
      final before = sentinels(model);

      // 第二条带上会改动哨兵的字段：若被误当成 params 消费，断言立刻变红。
      model.handleMessageForTesting(<String, dynamic>{'evt': 'no-such-event'});
      model.handleMessageForTesting(<String, dynamic>{
        'evt': 'params-typo',
        'bassEnable': 0,
        'bassGain': 0.0,
        'eqEnable': 0,
      });
      expect(sentinels(model), before);
    });

    test('已知 evt 缺必选字段：不抛且不产生半更新（dispatch 兜底）', () {
      final model = sentinelModel();
      final before = sentinels(model);

      // 缺首个字段 bassEnable：handler 在任何赋值之前抛，由分发器兜底丢弃。
      model.handleMessageForTesting(<String, dynamic>{'evt': 'params'});
      expect(sentinels(model), before,
          reason: '首个字段 bassEnable 缺失即在赋值前抛，不得写入任何值');
    });

    test('plugin 族（_onPluginEvent）经内层 switch 到达：pluginPdcSync', () {
      final model = _model();
      addTearDown(model.dispose);
      model.pluginManager.setPdc(true);

      model.handleMessageForTesting(
          <String, dynamic>{'evt': 'pluginPdcSync', 'pdc': false});

      expect(model.pluginManager.pdcEnabled, isFalse,
          reason: 'S2：_onPluginEvent 内层 switch 必须按 evt 分发，不能串到别的 case');
    });

    test('backend 族（_onBackendStatus）经内层 switch 到达：vbstatus', () {
      final model = _model();
      addTearDown(model.dispose);

      model.handleMessageForTesting(
          <String, dynamic>{'evt': 'vbstatus', 'running': true});

      expect(model.vbActive, isTrue);
    });

    test('iso/lifecycle 族（_onIsoLifecycle）到达：playing', () {
      final model = _model();
      addTearDown(model.dispose);

      model.handleMessageForTesting(
          <String, dynamic>{'evt': 'playing', 'playing': true});

      expect(model.playing, isTrue);
    });

    test('telemetry 族（_onTelemetry）到达：enginevalues → effValuesAt', () {
      final model = _model();
      addTearDown(model.dispose);
      expect(model.effValuesAt, isNull);

      model.handleMessageForTesting(<String, dynamic>{
        'evt': 'enginevalues',
        'local': <String, num>{'post.gain': 3},
        'bridge': <String, num>{},
      });

      expect(model.effValuesAt, isNotNull);
    });

    test('wasapiPerf 事件写入 DebugTrace perf/wasapi.stats', () {
      final trace = DebugTrace.instance;
      addTearDown(trace.resetForTesting);
      trace.resetForTesting();
      trace.enabled = true;
      final model = _model();
      addTearDown(model.dispose);

      model.handleMessageForTesting(<String, dynamic>{
        'evt': 'wasapiPerf',
        'stats': <String, Object?>{'writes': 3, 'underruns': 0},
      });

      final hit = trace.lastEvents.lastWhere(
        (e) => e.cat == 'perf' && e.action == 'wasapi.stats',
      );
      expect(hit.data?['writes'], 3);
      expect(hit.data?['underruns'], 0);
    });

    test('asioPayloadTruncated 事件投递警告通知', () {
      final model = _model();
      addTearDown(model.dispose);

      model.handleMessageForTesting(<String, dynamic>{
        'evt': 'asioPayloadTruncated',
        'count': 3,
      });

      final notice = model.takeNotice();
      expect(notice, isNotNull);
      expect(notice!.level, NoticeLevel.warning);
      expect(notice.text, contains('3'));
    });
  });
}
