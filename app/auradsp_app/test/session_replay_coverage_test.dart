// 会话回放完备性回归（2026-12-18 预设/记忆系统审查 P1-2）
//
// replaySessionToEngine 是手写清单。本用例锁住最容易再次漏掉的跨节参数：
// stereo.enable、channels.layout（且在 count/mode 之后）、spatial output/
// distance/late_send/hrtf/motion/speed、每效果 channels 掩码、source51 命令。
import 'dart:async';
import 'dart:isolate';

import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

class _Port {
  final ReceivePort port = ReceivePort();
  final List<Map<String, dynamic>> sent = [];
  late final StreamSubscription<dynamic> sub;

  _Port(AppModel m) {
    sub = port.listen((raw) {
      if (raw is Map) sent.add(Map<String, dynamic>.from(raw));
    });
    m.handleMessageForTesting({'evt': 'isoReady', 'port': port.sendPort});
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  Map<String, dynamic>? lastParam(String id) {
    for (final c in sent.reversed) {
      if (c['cmd'] == 'setParam' && c['id'] == id) return c;
    }
    return null;
  }

  int indexOfParam(String id) {
    for (var i = sent.length - 1; i >= 0; i--) {
      final c = sent[i];
      if (c['cmd'] == 'setParam' && c['id'] == id) return i;
    }
    return -1;
  }

  Future<void> close() async {
    await sub.cancel();
    port.close();
  }
}

void main() {
  test('回放补全 stereo/spatial/channels/layout/掩码/source51', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    final p = _Port(m);
    addTearDown(p.close);

    // 直接写模型字段（端口已接，避免走 _preReadyParamQueue 干扰顺序）。
    m.stereoOn = true;
    m.stereoMix = 0.6;
    m.channelsMode = 1;
    m.channelsCountMode = 1;
    m.channelsCount = 8;
    m.channelsLayout = 1;
    m.spatialOn = true;
    m.spatialOutput = 1;
    m.spatialDistance = 0.4;
    m.spatialLateSend = 0.3;
    m.spatialMotion = 2;
    m.spatialMotionSpeed = 90;
    m.source51Mode = 1;
    m.setInt('eq.channels', 0x03);
    m.setInt('gate.channels', 0x05);

    await m.replaySessionToEngine();
    await p.flush();

    // 立体声：enable 必须与 mix 一起下发。
    expect(p.lastParam('stereo.enable')?['value'], 1);

    // 布局恒为 0（5.1.2 已移除，2026-12-19 A5）：即便字段被直接写成 1，
    // 回放也必须下发 0——覆盖引擎侧残留的旧布局——且在 count 之后。
    expect(p.lastParam('channels.layout')?['value'], 0);
    expect(p.lastParam('channels.count')?['value'], 8);
    expect(p.indexOfParam('channels.layout'),
        greaterThan(p.indexOfParam('channels.count')));

    // spatial 新增参数。
    expect(p.lastParam('spatial.output')?['value'], 1);
    expect(p.lastParam('spatial.distance')?['value'], closeTo(0.4, 1e-9));
    expect(p.lastParam('spatial.late_send')?['value'], closeTo(0.3, 1e-9));
    expect(p.lastParam('spatial.motion')?['value'], 2);
    expect(p.lastParam('spatial.motion_speed')?['value'], closeTo(90, 1e-9));
    expect(p.lastParam('spatial.hrtf')?['value'], 0);

    // 每效果通道掩码。
    expect(p.lastParam('eq.channels')?['value'], 0x03);
    expect(p.lastParam('gate.channels')?['value'], 0x05);

    // 非 setParam 命令。
    expect(
      p.sent.where((c) => c['cmd'] == 'source51').last['value'],
      1,
    );
  });
}
