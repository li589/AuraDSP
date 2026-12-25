// linux_probe_worker_test.dart — Phase 2a：Linux 周期状态探针离线程。
import 'package:auradsp_app/engine/isolate/linux_probe_worker.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

void main() {
  test('LinuxProbeWorker debugProbe 返回快照，close 后拒绝新请求', () async {
    final worker = LinuxProbeWorker();
    worker.debugProbe = () async => {
      'ok': true,
      'snapshot': {
        'sinks': ['auradsp_virtual', 'alsa_output.x'],
        'sources': ['auradsp_virtual.monitor'],
        'defaultSink': 'alsa_output.x',
        'defaultSinkChannels': 8,
        'sinkChannels': {'alsa_output.x': 8},
        'sinkDescriptions': {'alsa_output.x': 'Speakers'},
        'driverLoaded': true,
      },
    };
    final r = await worker.probe();
    expect(r['ok'], isTrue);
    final snap = r['snapshot'] as Map;
    expect(snap['defaultSinkChannels'], 8);
    expect(snap['driverLoaded'], isTrue);
    await worker.close();
    final closed = await worker.probe();
    expect(closed['ok'], isFalse);
    expect(closed['error'], 'worker closed');
  });

  test('LinuxProbeWorker 真实 worker 启动/探测/关闭不崩溃', () async {
    final worker = LinuxProbeWorker(
      startTimeout: const Duration(seconds: 5),
      probeTimeout: const Duration(seconds: 10),
    );
    try {
      final r = await worker.probe();
      expect(r['ok'], isA<bool>());
      if (r['ok'] != true) {
        expect(r['error'], isA<String>());
      }
    } finally {
      await worker.close();
    }
    final closed = await worker.probe();
    expect(closed['ok'], isFalse);
    expect(closed['error'], 'worker closed');
  });

  test('linuxstatus 命令走异步探针，reportStatus 同步版本保留', () {
    final isolate = readRepoSource('lib/engine/audio_isolate.dart');
    final statusStart = isolate.indexOf("case 'linuxstatus':");
    expect(statusStart, greaterThanOrEqualTo(0));
    final statusEnd = isolate.indexOf("case 'linuxmode':", statusStart);
    final statusSeg = statusEnd > statusStart
        ? isolate.substring(statusStart, statusEnd)
        : isolate.substring(statusStart, statusStart + 200);
    expect(statusSeg, contains('linuxModes.reportStatusAsync()'));
    expect(statusSeg, isNot(contains('linuxModes.reportStatus()')));

    final linux = readRepoSource('lib/engine/audio_isolate_linux.dart');
    final asyncBody =
        extractBodyAfter(linux, 'Future<void> reportStatusAsync()');
    expect(asyncBody, contains('LinuxProbeWorker'));
    expect(asyncBody, contains('worker.probe()'));
    expect(asyncBody, contains('_statusEvent(snapshot:'));
    expect(asyncBody, contains('_statusEvent(useCache: true)'));
    expect(linux, contains('void reportStatus()'));
    final captureLost =
        extractBodyAfter(linux, 'void _sendCaptureLost()');
    expect(captureLost, isNot(contains('probeAll')));
    expect(captureLost, isNot(contains('asoundLoopbackLoaded')));
  });
}
