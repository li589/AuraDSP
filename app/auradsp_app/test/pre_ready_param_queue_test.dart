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

  Future<void> flush() => Future<void>.delayed(Duration.zero);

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
    await sink.flush();

    final sentIds = sink.sent
        .where((e) => e['cmd'] == 'setParam')
        .map((e) => e['id'] as String)
        .toSet();
    expect(
      sentIds,
      containsAll(<String>[
        'channels.count',
        'channels.upmix_fill',
        'channels.countMode',
      ]),
      reason:
          'autoRestoreSession=false 时 ready 不重放会话，'
          '这三项必须由启动前队列补发',
    );
    expect(m.debugPreReadyParamCount, 0);

    await sink.close();
  });

  test('开启会话恢复时，channels 三项仍只走会话重放、不由队列重复发送', () {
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
    for (final id in const [
      'channels.count',
      'channels.upmix_fill',
      'channels.countMode',
    ]) {
      expect(m.isReplayedOnReady(id, autoRestoreSession: false), isFalse);
    }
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
    await sink.flush();

    // 补发必须真的出现在端口上，否则"暂存"只是换个地方丢。
    final ids = sink.sent
        .where((e) => e['cmd'] == 'setParam')
        .map((e) => e['id'])
        .toSet();
    expect(ids.contains('bass.gain'), isTrue, reason: 'bass.gain 必须就绪后补发');
    expect(ids.contains('bass.enable'), isTrue);
    expect(ids.contains('ddc.enable'), isTrue);
    // 补发后队列清空，避免下次 isoReady 重复发。
    expect(m.debugPreReadyParamCount, 0);

    await sink.close();
  });
}
