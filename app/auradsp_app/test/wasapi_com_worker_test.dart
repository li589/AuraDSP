// wasapi_com_worker_test.dart — Phase 3：专用 WASAPI COM worker 生命周期测试。
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:auradsp_app/engine/isolate/wasapi_com_worker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('worker 处理未知 op、异常退出后可重启、close 后返回关闭回执', () async {
    final worker = WasapiComWorker(
      startTimeout: const Duration(seconds: 5),
      requestTimeout: const Duration(seconds: 2),
    );
    var started = 0;
    worker.onStarted = () => started++;
    try {
      final unknown = await worker.request({'op': 'unknown'});
      expect(unknown['rc'], Status.eState);
      expect(unknown['msg'], 'unknown op');
      expect(started, 1);

      worker.debugKillForTest();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final restarted = await worker.request({'op': 'unknown'});
      expect(restarted['rc'], Status.eState);
      expect(restarted['msg'], 'unknown op');
      expect(started, 2);

      final sync = await worker.request({
        'op': 'vaioSyncFormats',
        'rate': 48000,
        'channels': 2,
      });
      expect(sync['rc'], Status.ok);
      expect(sync['syncRc'], isA<int>());
    } finally {
      await worker.close();
    }
    final closed = await worker.request({'op': 'unknown'});
    expect(closed['rc'], Status.eState);
    expect(closed['msg'], 'worker closed');
  });

  test('worker 超时放弃并在下次请求重启', () async {
    final worker = WasapiComWorker(
      requestTimeout: const Duration(milliseconds: 50),
      abandonGrace: const Duration(milliseconds: 50),
    );
    var started = 0;
    worker.onStarted = () => started++;
    try {
      worker.debugDropRequestsForTest = true;
      final timedOut = await worker.request({'op': 'unknown'});
      expect(timedOut['rc'], Status.eState);
      expect(timedOut['msg'], contains('timeout'));
      expect(started, 1);

      worker.debugDropRequestsForTest = false;
      final restarted = await worker.request({'op': 'unknown'});
      expect(restarted['rc'], Status.eState);
      expect(restarted['msg'], 'unknown op');
      expect(started, 2);
    } finally {
      await worker.close();
    }
  });

  test('worker 空闲 close 不等待放弃宽限', () async {
    final worker = WasapiComWorker(
      abandonGrace: const Duration(seconds: 5),
    );
    final r = await worker.request({'op': 'unknown'});
    expect(r['msg'], 'unknown op');
    final sw = Stopwatch()..start();
    await worker.close();
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });
}
