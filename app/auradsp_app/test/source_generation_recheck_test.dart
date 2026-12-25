// H2（2026-12-25 复审）：source 命令 await 窗口代际复验源码契约。
import 'package:auradsp_app/engine/isolate/bridge_file_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

void main() {
  test('source 命令捕获 reqId，并在每个 await 后复验', () {
    final iso = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    final seg = iso.substring(
        iso.indexOf("case 'source':"), iso.indexOf("case 'sourceparam':"));

    expect(RegExp(r'final reqId = sourceRequestId;').allMatches(seg).length, 1,
        reason: 'source 入口只捕获一次请求代际，后续不得重新读取全局值');

    final firstYield = seg.indexOf('await yieldCaptureToLocalSource(');
    final sourceNull = seg.indexOf('source = null;');
    expect(firstYield, greaterThan(0));
    expect(sourceNull, greaterThan(firstYield));
    expect(
      seg.substring(firstYield, sourceNull),
      contains('if (reqId != sourceRequestId) return;'),
      reason: '本地接管 await 后必须先复验，旧源不得清空/覆盖新源',
    );

    final localDecode = seg.lastIndexOf('await decodePlaybackSourceOffThread(');
    expect(localDecode, greaterThan(0));
    expect(
      seg.substring(localDecode, seg.indexOf('source = FileSource(')),
      contains('if (reqId != sourceRequestId) return;'),
      reason: '本地文件解码 await 后必须复验',
    );

    final restart = seg.indexOf('await runModeOp(');
    expect(restart, greaterThan(0));
    final afterRestart = seg.substring(
        restart, seg.indexOf('final n = data.length ~/ ch;'));
    expect(afterRestart, contains('if (reqId != sourceRequestId) break;'),
        reason: 'ASIO 热切 await 后必须复验请求代际');
    expect(afterRestart, contains('bridgeManager.active != srcBridge'),
        reason: 'ASIO 热切 await 后必须复验桥仍是原实例');

    expect(seg, isNot(contains('reportSourceStartFailure(sourceRequestId')),
        reason: '失败回执必须使用捕获 reqId');
    expect(seg, isNot(contains('requestId: sourceRequestId')),
        reason: '桥启动失败回执必须使用捕获 reqId');
    expect(seg, isNot(contains("'sourceReqId': sourceRequestId")),
        reason: 'playing 回执必须使用捕获 reqId');
    expect(seg, contains("'sourceReqId': reqId"));
    expect(seg, contains('pendingTransport.begin(reqId)'));
    expect(seg, contains('pendingTransport.take(reqId)'));
  });

  test('PendingSourceTransport 旧请求 clear 不得清掉新请求意图', () {
    final p = PendingSourceTransport();
    p.begin(1);
    p.recordPause(true);
    p.begin(2);
    p.clear(1);
    expect(p.isPending, isTrue);
    p.recordSeek(0.25);
    final intent = p.take(2);
    expect(intent, isNotNull);
    expect(intent!.paused, isNull);
    expect(intent.seekRatio, 0.25);
  });
}
