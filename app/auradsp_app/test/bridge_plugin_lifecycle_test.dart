// 12-25 复审 H1/M1：桥插件 worker 生命周期与忙态收口源码契约。
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

void main() {
  test('桥插件 worker 在途任务纳入 HandleLifetime，shutdown 先 drain 再停桥/关 worker', () {
    final iso = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    final op = extractBodyAfter(iso, 'Future<void> runBridgePluginOp(');
    expect(op, contains('handleLifetime.closing'));
    expect(op, contains('handleLifetime.track(() => future)'));
    expect(op, contains('tracked.timeout(timeout)'));
    expect(op, contains('onLateError?.call(e)'));

    final shutdown = iso.substring(
      iso.indexOf('var drained = false;'),
      iso.indexOf('unawaited(pump());'),
    );
    final drainAt = shutdown.indexOf('waitDrained(');
    final stopAt = shutdown.indexOf('b.stop();');
    final closeAt = shutdown.indexOf('bridgePluginWorker?.close()');
    expect(drainAt, greaterThan(0));
    expect(stopAt, greaterThan(drainAt),
        reason: '停桥必须在在途桥插件任务排空之后');
    expect(closeAt, greaterThan(drainAt),
        reason: '关闭桥插件 worker 必须在 waitDrained 之后');
    expect(shutdown, contains('if (drained && handle != null)'));
    expect(shutdown, contains('leaking bridge sessions and engine handle'));
  });

  test('桥 stop/start 清理插件控制面忙态与 needs-restart，迟到错误清理 busy', () {
    final iso = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    expect(iso, contains('void clearBridgePluginControlState(String bridgeId)'));
    expect(
      RegExp(r"clearBridgePluginControlState\('(vm|asio|vaio)'\);")
          .allMatches(iso)
          .length,
      6,
      reason: '三桥 stop/start 各清理一次',
    );
    for (final fn in const [
      'Future<void> handleBridgePluginLoad(',
      'Future<void> handleBridgePluginUnload(',
      'Future<void> handleBridgePluginReplaySlot(',
    ]) {
      final body = extractBodyAfter(iso, fn);
      expect(body, contains('onLateError:'), reason: '$fn 缺迟到错误清理');
    }
  });
}
