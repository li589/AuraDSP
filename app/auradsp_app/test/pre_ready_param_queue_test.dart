/*
 * pre_ready_param_queue_test.dart — 启动期参数不再静默丢失（2026-12-07）
 *
 * 背景：3208 条真实录制显示，启动后 223ms 内 UI 把手写清单里 179 个参数
 * 全发了出去，此时音频 isolate 尚未连接，全部落进 send.dropped。等 isolate
 * 就绪后自动回放时，replaySessionToEngine 只覆盖它自己那份清单，
 * bass.enable / convolver.enable / ddc.enable 等 23 个参数从头到尾没有
 * 任何 ack——用户重启前调过的设置就这样消失。
 *
 * 本用例锁三件事：
 *   1. 未就绪时参数被暂存（不是丢弃）；
 *   2. 同 id 多次改动只保留最终值；
 *   3. 就绪后补发**真的到达端口**（暂存而不发只是换个地方丢）。
 */
import 'dart:async';
import 'dart:isolate';

import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假音频 isolate：只收端口消息，不启动引擎。
class _IsoSink {
  final ReceivePort _port = ReceivePort();
  final List<Map<String, dynamic>> sent = [];
  late final StreamSubscription<dynamic> _sub;

  _IsoSink(AppModel model) {
    _sub = _port.listen((raw) {
      if (raw is Map) sent.add(Map<String, dynamic>.from(raw));
    });
    model.handleMessageForTesting({'evt': 'isoReady', 'port': _port.sendPort});
  }

  /// 等到 [cond] 成立（轮询 + 超时判红）。ReceivePort 消息送达
  /// 没有单次 Duration.zero 的同步保证，固定等一拍既脆又可能在
  /// 消息未到时误判（TST2-22）。
  Future<void> waitFor(bool Function() cond, String what) async {
    final sw = Stopwatch()..start();
    while (!cond()) {
      if (sw.elapsed > const Duration(seconds: 5)) {
        throw StateError('等待超时: $what（已收到 ${sent.length} 条）');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  List<Map<String, dynamic>> paramsFor(String id) =>
      sent.where((e) => e['cmd'] == 'setParam' && e['id'] == id).toList();

  Future<void> close() async {
    await _sub.cancel();
    _port.close();
  }
}

void main() {
  test('未就绪时参数进暂存队列，不丢', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    // 未注入 isolate 端口 → send 全部走 _toIso == null 分支。
    m.setFloat('bass.gain', 6.5);
    m.setInt('bass.enable', 1);
    m.setInt('convolver.enable', 0);

    expect(
      m.debugPreReadyParamCount,
      greaterThan(0),
      reason: '就绪前的参数必须被暂存，丢弃会导致重启后设置消失',
    );
  });

  test('同 id 多次改动只保留最终值', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.setFloat('bass.gain', 1.0);
    m.setFloat('bass.gain', 3.0);
    m.setFloat('bass.gain', 5.0);

    // 队列按 id 去重：3 次改动占 1 个槽位，值是最后一次的。
    expect(m.debugPreReadyParamCount, 1, reason: '同参数连续改动应只占一个槽位');
  });

  test('非参数类命令不进暂存队列', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    // bypass 由就绪流程自己重放，重复发可能与建桥时序冲突。
    m.send({'cmd': 'bypass', 'value': false});

    expect(m.debugPreReadyParamCount, 0, reason: 'bypass 不该进参数队列');
  });

  test('关闭会话恢复时，channels 三项不能因“就绪会重放”而被跳过', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.config.autoRestoreSession = false;

    m.setInt('channels.count', 6);
    m.setInt('channels.upmix_fill', 1);
    m.setInt('channels.countMode', 1);
    expect(m.debugPreReadyParamCount, 3);

    final sink = _IsoSink(m);
    await sink.waitFor(
        () =>
            sink.paramsFor('channels.count').isNotEmpty &&
            sink.paramsFor('channels.upmix_fill').isNotEmpty &&
            sink.paramsFor('channels.countMode').isNotEmpty,
        'channels 三项补发');
    // 值与次数都要对：只查 id 集合时补发错值/重复补发不可见。
    expect(sink.paramsFor('channels.count').map((e) => e['value']), [6]);
    expect(sink.paramsFor('channels.upmix_fill').map((e) => e['value']), [1]);
    expect(sink.paramsFor('channels.countMode').map((e) => e['value']), [1]);
    expect(m.debugPreReadyParamCount, 0);

    await sink.close();
  });

  test('开启会话恢复时，channels 几何项仍只走会话重放、不由队列重复发送', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    expect(
      m.isReplayedOnReady('channels.count', autoRestoreSession: true),
      isTrue,
    );
    expect(
      m.isReplayedOnReady('channels.upmix_fill', autoRestoreSession: true),
      isTrue,
    );
    expect(
      m.isReplayedOnReady('channels.countMode', autoRestoreSession: true),
      isTrue,
    );
    expect(
      m.isReplayedOnReady('channels.layout', autoRestoreSession: true),
      isTrue,
    );
    for (final id in const [
      'channels.count',
      'channels.upmix_fill',
      'channels.countMode',
      'channels.layout',
    ]) {
      expect(m.isReplayedOnReady(id, autoRestoreSession: false), isFalse);
    }
  });

  test('同 id 多次改动就绪后只补发最终值一次', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.setFloat('bass.gain', 1.0);
    m.setFloat('bass.gain', 3.0);
    m.setFloat('bass.gain', 5.0);
    expect(m.debugPreReadyParamCount, 1);

    final sink = _IsoSink(m);
    await sink.waitFor(
        () => sink.paramsFor('bass.gain').isNotEmpty, 'bass.gain 补发');
    expect(sink.paramsFor('bass.gain').map((e) => e['value']), [5.0],
        reason: '去重后只能补发最终值，旧值不得出现在端口上');
    expect(m.debugPreReadyParamCount, 0);
    await sink.close();
  });

  test('isoReady 后暂存的参数真的被补发到端口', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    // 就绪前改三个参数（模拟录制里那 179 个被丢的处境）。
    m.setFloat('bass.gain', 6.5);
    m.setInt('bass.enable', 1);
    m.setInt('ddc.enable', 0);
    expect(m.debugPreReadyParamCount, 3);

    final sink = _IsoSink(m);
    await sink.waitFor(
        () =>
            sink.paramsFor('bass.gain').isNotEmpty &&
            sink.paramsFor('bass.enable').isNotEmpty &&
            sink.paramsFor('ddc.enable').isNotEmpty,
        '暂存参数补发');
    // 补发必须真的出现在端口上且值/次数正确，否则"暂存"只是
    // 换个地方丢，或补发的是旧值/重复值（TST2-22）。
    expect(sink.paramsFor('bass.gain').map((e) => e['value']), [6.5],
        reason: 'bass.gain 必须就绪后按最终值恰补发一次');
    expect(sink.paramsFor('bass.enable').map((e) => e['value']), [1]);
    expect(sink.paramsFor('ddc.enable').map((e) => e['value']), [0]);
    // 补发后队列清空，避免下次 isoReady 重复发。
    expect(m.debugPreReadyParamCount, 0);

    await sink.close();
  });
}
