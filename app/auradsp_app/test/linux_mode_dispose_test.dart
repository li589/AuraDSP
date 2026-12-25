// linux_mode_dispose_test.dart — LinuxModeController.dispose 与在途模式操作串行化。
import 'dart:async';

import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:auradsp_app/engine/audio_out/pulse_context.dart';
import 'package:auradsp_app/engine/isolate/linux_probe_worker.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeProbeWorker extends LinuxProbeWorker {
  final Completer<void> ensureStarted = Completer<void>();
  final Completer<Map<String, dynamic>> ensureResult = Completer();
  bool closed = false;

  @override
  Future<Map<String, dynamic>> ensureVirtualSink(int channels) {
    if (!ensureStarted.isCompleted) ensureStarted.complete();
    return ensureResult.future;
  }

  @override
  Future<Map<String, dynamic>> unloadVirtualSink() async =>
      {'ok': true, 'channels': 0};

  @override
  Future<Map<String, dynamic>> defaultSinkName() async =>
      {'ok': true, 'name': 'alsa_output.x'};

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _FakePulseService extends PulseContextService {
  int unloadCalls = 0;

  @override
  void unloadVirtualSink() {
    unloadCalls++;
  }
}

void main() {
  test('dispose 等待在途 ensureVirtualSink 后关闭 worker 并卸载 sink', () async {
    final worker = _FakeProbeWorker();
    final service = _FakePulseService();
    final controller = LinuxModeController(
      getSource: () => null,
      setSource: (_) {},
      send: (_) {},
      deviceRate: () => 48000,
      engineChannels: () => 2,
      probeWorkerFactory: () => worker,
      service: service,
    );

    final apply = controller.applyModeAsync('virtual');
    await worker.ensureStarted.future;

    var disposed = false;
    final dispose = controller.dispose();
    unawaited(dispose.then((_) => disposed = true));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(disposed, isFalse);
    expect(worker.closed, isFalse);
    expect(service.unloadCalls, 0);

    worker.ensureResult.complete({'ok': true, 'ensured': true, 'channels': 2});
    await apply;
    await dispose;
    expect(worker.closed, isTrue);
    expect(service.unloadCalls, 1);

    final again = controller.dispose();
    expect(identical(again, dispose), isTrue);
    await again;
    expect(service.unloadCalls, 1);
  });
}
