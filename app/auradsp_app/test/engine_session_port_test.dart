/// 引擎会话端口契约（B3，先测后写）。
///
/// 语义：一次「处理会话」的生命周期——start 让引擎开始被驱动
/// （Rootless = 捕获泵在跑；Root = 效果已 attach），stop 结束会话。
/// 参数面不在本端口（各模式沿用各自既有通道），避免第二套参数真相源。
library;

import 'dart:async';

import 'package:auradsp_app/platform/port/engine_session.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSession implements EngineSessionPort {
  _FakeSession({this.startError});

  @override
  bool get supported => true;
  final String? startError;
  bool _active = false;
  String? _error;
  int startCalls = 0;
  int stopCalls = 0;
  final _controller = StreamController<EngineSessionStatus>.broadcast();

  @override
  bool get active => _active;

  @override
  Future<EngineSessionStartResult> start() async {
    startCalls++;
    if (startError != null) {
      return EngineSessionStartResult(false, startError);
    }
    _active = true;
    _error = null;
    _controller.add(EngineSessionStatus(true, null));
    return const EngineSessionStartResult.ok();
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _active = false;
    _controller.add(const EngineSessionStatus(false, null));
  }

  @override
  Future<EngineSessionStatus> status() async =>
      EngineSessionStatus(_active, _error);

  @override
  Stream<EngineSessionStatus> get changes => _controller.stream;

  Future<void> dispose() => _controller.close();
}

void main() {
  test('NullEngineSession：不支持且不谎报会话', () async {
    const s = NullEngineSession();
    expect(s.supported, isFalse);
    expect(s.active, isFalse);
    final r = await s.start();
    expect(r.started, isFalse);
    expect(r.error, 'unsupported');
    await s.stop(); // 不抛
    final st = await s.status();
    expect(st.active, isFalse);
    expect(st.error, isNull);
    expect(await s.changes.isEmpty, isTrue);
  });

  test('start 成功 → active 并广播；stop → 回落', () async {
    final s = _FakeSession();
    addTearDown(s.dispose);
    final events = <EngineSessionStatus>[];
    s.changes.listen(events.add);

    final r = await s.start();
    await Future<void>.delayed(Duration.zero);
    expect(r.started, isTrue);
    expect(s.active, isTrue);
    expect(events.length, 1);
    expect(events.single.active, isTrue);

    await s.stop();
    await Future<void>.delayed(Duration.zero);
    expect(s.active, isFalse);
    expect(events.length, 2);
    expect(events.last.active, isFalse);
  });

  test('start 失败：active 保持 false，错误码原样带回', () async {
    final s = _FakeSession(startError: 'denied');
    addTearDown(s.dispose);
    final r = await s.start();
    expect(r.started, isFalse);
    expect(r.error, 'denied');
    expect(s.active, isFalse);
  });
}
