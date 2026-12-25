// Phase 3：剩余同步路径收口源码契约（replaySession / ASIO+VAIO detect /
// VAIO 500ms 格式同步离线程；WASAPI COM 创建独立 worker）。
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

void main() {
  test('Phase 3 源码契约：回放/detect/VAIO 格式同步走控制面 worker', () {
    final manager = stripSourceComments(
        readRepoSource('lib/engine/bridge_manager.dart'));
    expect(manager, contains('void replayBridgeSession('));
    expect(manager, contains('bridgeId: _activeId ?? \'\''));

    final worker = stripSourceComments(
        readRepoSource('lib/engine/isolate/audio_control_worker.dart'));
    for (final op in const [
      "op == 'replaySession'",
      "op == 'asioDetect'",
      "op == 'vaioDetect'",
    ]) {
      expect(worker, contains(op), reason: '控制 worker 缺 $op');
    }
    expect(worker, contains('replayBridgeSession('));
    expect(worker, isNot(contains('AuraVaioBridge.syncFormatsDirect(')),
        reason: 'VAIO 格式同步属 COM 操作，应走专用 COM worker');

    final comWorker = stripSourceComments(
        readRepoSource('lib/engine/isolate/wasapi_com_worker.dart'));
    expect(comWorker, contains("op == 'vaioSyncFormats'"));
    expect(comWorker, contains('AuraVaioBridge.syncFormatsDirect('));

    final iso = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    expect(
      RegExp(r'await replayBridgeSessionOffThread\(').allMatches(iso).length,
      3,
      reason: 'VB/ASIO/VAIO 三桥启动回放都必须走 worker',
    );
    expect(iso, contains("'op': 'replaySession'"));
    expect(iso, contains("'op': 'asioDetect'"));
    expect(iso, contains("'op': 'vaioDetect'"));
    expect(iso, contains("'op': 'vaioSyncFormats'"));
    expect(iso, contains('wasapiComRequest({'));
    expect(iso, contains('Future<void> detectAsioDrivers() async'));
    expect(iso, contains('Future<void> detectVaio() async'));
    expect(iso, contains('await detectAsioDrivers();'));
    expect(iso, contains('await detectVaio();'));
    expect(iso, contains('vaioSyncInFlight'));
    expect(iso, contains('resetVaioSync();'));
    expect(iso, isNot(contains('AuraVaioBridge.syncFormatsDirect(')),
        reason: 'syncFormatsDirect 不得留在音频 isolate 同步执行');
    expect(iso, contains('dbgLog(\'vaiodetect: detect begin\', sync: true)'));
    expect(iso, contains('dbgLog(\'asiodetect: detect begin\', sync: true)'));
  });
}
