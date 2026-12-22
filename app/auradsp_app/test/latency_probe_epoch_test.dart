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

  test('RV22-APP-17 future 绑本组件任务，drain 运行时不提前完成', () async {
    final m = AppModel(testing: true);
    addTearDown(() {
      latencyProbeExecutorForTesting = null;
      m.dispose();
    });
    final gates = [Completer<Map<String, int>>(), Completer<Map<String, int>>()];
    var calls = 0;
    latencyProbeExecutorForTesting = () => gates[calls++].future;

    final first = m.refreshComponentLatency('limiter');
    final second = m.refreshComponentLatency('comp');
    var secondDone = false;
    second.then((_) => secondDone = true);
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
    expect(secondDone, isFalse,
        reason: '第二组件的 future 不得在自己探针跑完前完成');

    gates[0].complete({'rc': 0, 'samples': 48});
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(calls, 2);
    expect(secondDone, isFalse);
    gates[1].complete({'rc': 0, 'samples': 48});
    await second;
    expect(secondDone, isTrue);
  });

  test('RV22-APP-17 空表/NaN/负值不覆盖引擎延迟表', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.handleMessageForTesting({
      'evt': 'latencyTable',
      'componentLatencyMs': {'comp': 2.5, 'bad': double.nan, 'neg': -1.0},
    });
    expect(m.engineComponentLatencyMs, {'comp': 2.5});
    m.handleMessageForTesting({
      'evt': 'latencyTable',
      'componentLatencyMs': <String, double>{},
    });
    expect(m.engineComponentLatencyMs, {'comp': 2.5},
        reason: '空表不得清掉既有引擎表');
  });
}
