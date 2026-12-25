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

  test('Phase 3 复核：source 接管经 runModeOp，Linux 模式队列残余收口', () {
    final iso = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    final yieldBody = extractBodyAfter(
        iso, 'Future<void> yieldCaptureToLocalSource(');
    expect(yieldBody, contains('runModeOp('));
    expect(yieldBody, contains('windowsCapture.detach(restoreSaved: false)'));
    expect(yieldBody, contains('linuxModes.userSourceStarted()'));
    expect(
      RegExp(r'await yieldCaptureToLocalSource\(').allMatches(iso).length,
      2,
      reason: 'source 接管入口与文件解码提交前各让位一次',
    );
    final sourceSeg = iso.substring(
        iso.indexOf("case 'source':"), iso.indexOf("case 'sourceparam':"));
    expect(sourceSeg, contains('await yieldCaptureToLocalSource('));
    final fileAt = sourceSeg.indexOf('source = FileSource(');
    expect(fileAt, greaterThan(0));
    expect(
      sourceSeg.lastIndexOf('await yieldCaptureToLocalSource('),
      lessThan(fileAt),
      reason: '文件解码后提交新源前须再次让位，清理解码期间挂上的采集链',
    );
    expect(sourceSeg, contains('if (reqId != sourceRequestId) return;'));

    final linux = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate_linux.dart'));
    final started = extractBodyAfter(linux, 'Future<void> userSourceStarted()');
    expect(started, contains('_serializeMode('));
    expect(started, contains('_sendStatusWithProbe('));
    final stopped = extractBodyAfter(linux, 'void userSourceStopped()');
    expect(stopped, contains('_serializeMode('));
    expect(stopped, contains('_applyModeInnerAsync('));
    expect(
      RegExp(r'await worker\.unloadVirtualSink\(\);\s*if \(_disposed\) return;')
          .allMatches(linux)
          .length,
      2,
      reason: 'driver/!ensured 两处 unload await 后须检查 _disposed',
    );
    expect(
      RegExp(
              r'\}\s*catch \(e, st\) \{\s*swallow\(e, st\);\s*\}\s*if \(_disposed\) return;')
          .hasMatch(linux),
      isTrue,
      reason: 'catch 分支 unload await 后也须检查 _disposed',
    );
  });
}
