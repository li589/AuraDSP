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
      // 阶段判据：S1/S2/S3 期间递减（1891 → S1 后 1141 → …），S4 后 ≤160。
      // 这里用「已拆族方法齐备时才要求 ≤160，否则只要求已缩小」。
      final allSplit = [
        '_onParams', '_onViz', '_onPluginEvent', '_onBackendStatus',
        '_onIsoLifecycle', '_onTelemetry', '_onParamResult', '_onMiscEvent',
      ].every((m) => src.contains('void $m('));
      if (allSplit) {
        expect(n, lessThanOrEqualTo(160),
            reason: 'E1 终态：_onMessage 只做分发（≥ 57 个 case 需要 ~2-3 行/case）');
      } else {
        expect(n, lessThan(1891), reason: 'E1 进行中：_onMessage 应比拆分前小');
      }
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

    test('全部事件族方法存在（S4 完成条件，此前跳过）', () {
      const all = [
        '_onParams', '_onViz', '_onPluginEvent', '_onBackendStatus',
        '_onIsoLifecycle', '_onTelemetry', '_onParamResult', '_onMiscEvent',
      ];
      final missing = all.where((n) => !src.contains('void $n(')).toList();
      if (missing.isNotEmpty) {
        markTestSkipped('尚未拆完，缺：${missing.join(', ')}；S4 完成时此测试自动变绿');
        return;
      }
      for (final n in all) {
        expect(src.contains('void $n('), isTrue, reason: '缺事件族方法 $n');
      }
    });

    test('分发器仍保留 55 个 case（case 数不变）', () {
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
      // 注：全文件 case 数 57 = _onMessage 内 55 + 另一 switch 的
      // convolver / ddc 2 个。本测试只看 _onMessage 内部。
      expect(cases, 55,
          reason: 'E1 拆分：分发器的 case 数必须与原 _onMessage 相同');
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

    test('params 事件 Unknown 字段不炸（事件仍被消费）', () {
      final model = _model();
      addTearDown(model.dispose);

      final ev = _paramsEvt(bassEnable: 0, bassGain: 0.0, eqEnable: 0)
        ..['definitelyNotAField'] = 123;
      model.handleMessageForTesting(ev);

      expect(model.bassOn, isFalse);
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

    test('未知 evt 不抛（switch default 兜底）', () {
      final model = _model();
      addTearDown(model.dispose);

      model.handleMessageForTesting(<String, dynamic>{'evt': 'no-such-event'});
      // 能执行到这里即不抛
      expect(model.bassOn, isA<bool>());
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
  });
}

