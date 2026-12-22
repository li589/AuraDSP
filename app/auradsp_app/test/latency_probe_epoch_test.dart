// 延迟探针代际回归（2026-12-22 APP 中优先级）：
// 探针在飞期间 limiter.lookahead 改变，旧结果不得写回 measured，队列应重测。
import 'dart:async';

import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('探针在飞时参数变化：丢弃旧结果并按新设置重测', () async {
    final m = AppModel(testing: true);
    addTearDown(() {
      latencyProbeExecutorForTesting = null;
      m.dispose();
    });
    final first = Completer<Map<String, int>>();
    final second = Completer<Map<String, int>>();
    var calls = 0;
    latencyProbeExecutorForTesting = () {
      calls++;
      return calls == 1 ? first.future : second.future;
    };

    final refresh = m.refreshComponentLatency('limiter');
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);

    m.setInt('limiter.lookahead', 1);
    first.complete({'rc': 0, 'samples': 72});
    await Future<void>.delayed(Duration.zero);

    expect(calls, 2, reason: '陈旧结果丢弃后应排队重测');
    expect(m.componentLatency('limiter').measured, isFalse,
        reason: '旧设置测得的 72 samples 不得写回');

    second.complete({'rc': 0, 'samples': 48});
    await refresh;
    expect(m.componentLatency('limiter').measured, isTrue);
    expect(m.componentLatency('limiter').ms, closeTo(1.0, 0.001));
  });
}
