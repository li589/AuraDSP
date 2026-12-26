// linux_probe_worker_test.dart — Phase 2a：Linux 周期状态探针离线程。
import 'dart:isolate';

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

  test('LinuxProbeWorker 模式管理 op 经 debugRequest 可注入', () async {
    final worker = LinuxProbeWorker();
    final seen = <String>[];
    worker.debugRequest = (payload) async {
      seen.add(payload['op'] as String);
      switch (payload['op']) {
        case 'ensureVirtualSink':
          return {
            'ok': true,
            'ensured': true,
            'channels': payload['channels']
          };
        case 'unloadVirtualSink':
          return {'ok': true, 'channels': 0};
        case 'defaultSinkName':
          return {'ok': true, 'name': 'alsa_output.x'};
        case 'findLoopbackSource':
          return {'ok': true, 'source': 'auradsp_virtual.monitor'};
        case 'asoundLoopbackLoaded':
          return {'ok': true, 'loaded': true};
        default:
          return {'ok': false, 'error': 'unknown'};
      }
    };
    final ensured = await worker.ensureVirtualSink(8);
    expect(ensured['ensured'], isTrue);
    expect(ensured['channels'], 8);
    expect((await worker.unloadVirtualSink())['channels'], 0);
    expect((await worker.defaultSinkName())['name'], 'alsa_output.x');
    expect((await worker.findLoopbackSource())['source'],
        'auradsp_virtual.monitor',);
    expect((await worker.asoundLoopbackLoaded())['loaded'], isTrue);
    expect(seen, [
      'ensureVirtualSink',
      'unloadVirtualSink',
      'defaultSinkName',
      'findLoopbackSource',
      'asoundLoopbackLoaded',
    ]);
    await worker.close();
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
        extractBodyAfter(linux, 'Future<void> reportStatusAsync()',);
    expect(asyncBody, contains('_probeSnapshot()'));
    expect(asyncBody, contains('_statusEvent('));
    expect(asyncBody, contains('_serializeMode('));
    final probeBody = extractBodyAfter(linux, 'Future<Map<String, dynamic>?> _probeSnapshot()',);
    expect(probeBody, contains('LinuxProbeWorker'));
    expect(probeBody, contains('worker.probe()'));
    expect(linux, contains('void reportStatus()'));
    final captureLost =
        extractBodyAfter(linux, 'void _sendCaptureLost()');
    expect(captureLost, isNot(contains('probeAll')));
    expect(captureLost, isNot(contains('asoundLoopbackLoaded')));
  });

  test('Phase 2b linuxmode/宽度重建走异步 worker，采集流仍在音频 isolate', () {
    final isolate = readRepoSource('lib/engine/audio_isolate.dart');
    final modeStart = isolate.indexOf("case 'linuxmode':");
    expect(modeStart, greaterThanOrEqualTo(0));
    final modeEnd = isolate.indexOf("case 'linuxstatus':", modeStart);
    final modeSeg = isolate.substring(modeStart, modeEnd);
    expect(modeSeg, contains('linuxModes.applyModeAsync('));
    expect(modeSeg, contains('lib?.streamBoundary?.call(handle)'));

    final linux = readRepoSource('lib/engine/audio_isolate_linux.dart');
    final applyAsync =
        extractBodyAfter(linux, 'Future<void> applyModeAsync(String mode)',);
    expect(applyAsync, contains('_applyModeInnerAsync'));
    expect(applyAsync, contains('_serializeMode('));
    final innerAsync =
        extractBodyAfter(linux, 'Future<void> _applyModeInnerAsync(String mode)',);
    expect(innerAsync, contains('worker.ensureVirtualSink('));
    expect(innerAsync, contains('worker.unloadVirtualSink()'));
    expect(innerAsync, contains('worker.defaultSinkName()'));
    expect(innerAsync, contains('worker.findLoopbackSource()'));
    expect(innerAsync, contains('worker.asoundLoopbackLoaded()'));
    expect(innerAsync, contains('_attachCapture('));
    expect(innerAsync, contains('_sendStatusWithProbe('));
    expect(innerAsync, isNot(contains('_service.probeAll')));
    expect(innerAsync, isNot(contains('_service.ensureVirtualSink')));

    final onChanged =
        extractBodyAfter(linux, 'void onEngineChannelsChanged()');
    expect(onChanged, contains('_rebuildVirtualAsync()'));
    expect(onChanged, isNot(contains('_applyModeInner(')));
    final rebuild =
        extractBodyAfter(linux, 'Future<void> _rebuildVirtualAsync()',);
    expect(rebuild, contains('_applyModeInnerAsync('));
    expect(rebuild, contains('_serializeMode('));
  });

  test('LinuxProbeWorker 启动失败返回结构化错误', () async {
    final worker = LinuxProbeWorker();
    worker.debugStart = (_) async => throw StateError('spawn failed');
    final r = await worker.probe();
    expect(r['ok'], isFalse);
    expect(r['error'], contains('start failed'));
    expect(r['error'], contains('spawn failed'));
    await worker.close();
  });

  test('LinuxProbeWorker 超时放弃 worker 并在下次请求重启', () async {
    final worker = LinuxProbeWorker(
      probeTimeout: const Duration(milliseconds: 50),
    );
    final workerPort = ReceivePort();
    SendPort? replyPort;
    var starts = 0;
    worker.debugStart = (reply) async {
      starts++;
      replyPort = reply;
      return workerPort.sendPort;
    };
    worker.debugDropRequestsForTest = true;
    final timedOut = await worker.probe();
    expect(timedOut['ok'], isFalse);
    expect(timedOut['error'], 'probe timeout');
    expect(starts, 1);

    worker.debugDropRequestsForTest = false;
    workerPort.listen((raw) {
      if (raw is! Map) return;
      final m = Map<String, dynamic>.from(raw);
      final reqId = m['reqId'];
      if (reqId is! int) return;
      replyPort?.send({'reqId': reqId, 'ok': true, 'snapshot': {}});
    });
    final restarted = await worker.probe();
    expect(restarted['ok'], isTrue);
    expect(starts, 2);
    await worker.close();
    workerPort.close();
  });

  test('RV27-A-08 ensure 超时放弃后安排状态对账重发期望状态', () async {
    final worker = LinuxProbeWorker(
      probeTimeout: const Duration(milliseconds: 50),
      reconcileDelay: const Duration(milliseconds: 30),
    );
    final workerPort = ReceivePort();
    SendPort? replyPort;
    var starts = 0;
    final seenOps = <String>[];
    worker.debugStart = (reply) async {
      starts++;
      replyPort = reply;
      return workerPort.sendPort;
};
    worker.debugDropRequestsForTest = true;
    final timedOut = await worker.ensureVirtualSink(8);
    expect(timedOut['ok'], isFalse);
    expect(timedOut['error'], 'probe timeout');
    expect(starts, 1);

    // 对账轮：新 worker 收到 ensureVirtualSink(8) 并成功回执。
    worker.debugDropRequestsForTest = false;
    workerPort.listen((raw) {
      if (raw is! Map) return;
      final m = Map<String, dynamic>.from(raw);
      seenOps.add('${m['op']}:${m['channels']}');
      final reqId = m['reqId'];
      if (reqId is! int) return;
      replyPort?.send({
        'reqId': reqId,
        'ok': true,
        'ensured': true,
        'channels': m['channels'],
      });
    });
    // 等对账至少跑一轮（有界轮数内自动收口）。
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(
      seenOps,
      contains('ensureVirtualSink:8'),
      reason: '超时后必须以新 worker 重发期望状态对账',
    );
    expect(starts, greaterThanOrEqualTo(2));
    await worker.close();
    workerPort.close();
  });
}
