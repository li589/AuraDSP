// APP1-85：音频 isolate 连接看门狗（10 s 超时 + 2/4/8 s 三次退避）。
import 'package:auradsp_app/core/state/engine_connect_retry.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

void main() {
  test('APP1-85 连接看门狗策略：10 s 超时 + 2/4/8 s 三次退避', () {
    expect(EngineConnectRetry.timeout, const Duration(seconds: 10));
    expect(EngineConnectRetry.retryDelays, const [
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
    ]);

    final retry = EngineConnectRetry();
    expect(retry.attempts, 0);
    expect(retry.exhausted, isFalse);
    expect(retry.nextDelay(), const Duration(seconds: 2));
    expect(retry.attempts, 1);
    expect(retry.nextDelay(), const Duration(seconds: 4));
    expect(retry.attempts, 2);
    expect(retry.nextDelay(), const Duration(seconds: 8));
    expect(retry.attempts, 3);
    expect(retry.exhausted, isTrue);
    expect(retry.nextDelay(), isNull);

    retry.reset();
    expect(retry.attempts, 0);
    expect(retry.exhausted, isFalse);
    expect(retry.nextDelay(), const Duration(seconds: 2));
  });

  test('APP1-85 spawn 失败/提前退出/超时走退避重试，ready/fatal 复位', () {
    final state = readRepoSource('lib/core/state.dart');
    final core = readRepoSource('lib/core/state/state_core.dart');
    final events = readRepoSource('lib/core/state/state_events.dart');

    expect(state, contains('final EngineConnectRetry _connectRetry = EngineConnectRetry();',),);
    expect(state, contains('Timer? _connectTimer;'));
    expect(state, contains('Timer? _connectRetryTimer;'));

    final spawn = extractBodyAfter(core, 'void _spawn()');
    expect(spawn, contains('_armConnectWatchdog(token)'));
    expect(spawn, contains('addOnExitListener'));
    expect(spawn, contains("_handleConnectFailure(token, 'spawn failed: "));

    final arm = extractBodyAfter(core, 'void _armConnectWatchdog(');
    expect(arm, contains('EngineConnectRetry.timeout'));

    final fail = extractBodyAfter(core, 'void _handleConnectFailure(');
    expect(fail, contains('_connectRetry.nextDelay()'));
    expect(fail, contains('setConn(EngineConn.fatal)'));
    expect(fail, contains('_cleanupIsolateHandles(invalidateSpawn: true)'));
    expect(fail, contains('_restartIsolate(resetConnectRetry: false)'));

    final cleanup = extractBodyAfter(core, 'void _cleanupIsolateHandles(');
    expect(cleanup, contains('_iso = null;'));
    expect(cleanup, contains('_toIso = null;'));
    expect(cleanup, contains('_fromIso = null;'));
    expect(cleanup, contains('_spawnSettled = null;'));
    expect(cleanup, contains('if (invalidateSpawn) _spawnSeq++;'));
    expect(cleanup, contains('iso.kill(priority: Isolate.immediate)'));

    final restart = extractBodyAfter(core, 'void _restartIsolate(');
    expect(restart, contains('resetConnectRetry'));
    expect(restart, contains('_resetConnectWatchdog()'));
    expect(restart, contains('_cancelConnectTimers()'));

    final exit = extractBodyAfter(core, 'void _onIsolateExit(');
    expect(exit, contains("'isolate exited before ready'"));
    expect(exit, contains("'isolate exited after ready'"));
    expect(exit, contains('_cleanupIsolateHandles()'));
    expect(exit, contains('setConn(EngineConn.connecting)'));
    expect(exit, contains('_handleConnectFailure(token'));

    final msg = extractBodyAfter(events, 'void _onMessage(');
    expect(msg, contains("raw['evt'] == '_isoExit'"));
    expect(msg, contains('_onIsolateExit('));

    final ready = events.lastIndexOf("case 'ready':");
    final fatal = events.lastIndexOf("case 'fatal':");
    expect(ready, greaterThanOrEqualTo(0));
    expect(fatal, greaterThan(ready));
    // RV27-A-05：ready 不再清零退避计数（稳定窗口内崩溃继续累积），
    // 只停计时并记 ready 时刻；fatal 仍全复位。
    expect(events.substring(ready, fatal), contains('_onConnectReady()'));
    expect(
      events.substring(ready, fatal),
      isNot(contains('_resetConnectWatchdog()')),
    );
    expect(exit, contains('noteExitAfterReady'));
    final fatalEnd = events.lastIndexOf("case 'localBackendState':");
    expect(fatalEnd, greaterThan(fatal));
    expect(
      events.substring(fatal, fatalEnd),
      contains('_resetConnectWatchdog()'),
    );

    final dispose = extractBodyAfter(state, 'void dispose()');
    expect(dispose, contains('_cancelConnectTimers()'));
  });
}
