// bridge_plugin_worker_test.dart — APP1-70 桥插件控制面 worker 集成/生命周期测试。
import 'dart:io';

import 'package:auradsp_app/engine/isolate/bridge_plugin_worker.dart';
import 'package:flutter_test/flutter_test.dart';

String? _findBridgeDll(String name) {
  final candidates = <String>[
    '../../core/desktop/windows-drivers/out/Release/$name',
    '../../test/binaries/windows/$name',
    '../../dist/AuraDSP-Windows-x64/$name',
    'build/windows/x64/runner/Release/$name',
  ];
  for (final c in candidates) {
    final f = File(c);
    if (f.existsSync()) return f.absolute.path;
  }
  return null;
}

void main() {
  final vaioPath = _findBridgeDll('auravaio_bridge.dll');

  test('worker 通过真实 VAIO 桥 DLL 执行插件控制面请求', () async {
    if (vaioPath == null) {
      markTestSkipped('bridge dll not built');
      return;
    }
    final worker = BridgePluginWorker(
      bridgePaths: {'vaio': vaioPath},
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final load = await worker.load(
        bridgeId: 'vaio',
        slot: 0,
        path: r'C:\nonexistent\plugin.dll',
        id: 'test',
      );
      expect(load['rc'], 0);
      expect(load['status'], '');

      final unload = await worker.unload(bridgeId: 'vaio', slot: 0);
      expect(unload['rc'], 0);
      expect(unload['status'], '');

      final bypass = await worker.setBypass(
        bridgeId: 'vaio',
        slot: 0,
        bypass: true,
      );
      expect(bypass['rc'], 0);

      final status = await worker.getStatus(bridgeId: 'vaio', slot: 0);
      expect(status['rc'], 1);
      expect(status['status'], '');
      expect(status['stage'], 3);
      expect(status['bypass'], isFalse);
      expect(status['channels'], 0xFF);
      expect(status['editorOpen'], isFalse);

      final show = await worker.showEditor(
        bridgeId: 'vaio',
        slot: 0,
        title: 'test',
      );
      expect(show['rc'], 0);
      final close = await worker.closeEditor(bridgeId: 'vaio', slot: 0);
      expect(close['rc'], 0);

      final stage = await worker.setInsertStage(
        bridgeId: 'vaio',
        slot: 0,
        stage: 2,
      );
      expect(stage['rc'], 0);
      final channels = await worker.setChannels(
        bridgeId: 'vaio',
        slot: 0,
        mask: 0x03,
      );
      expect(channels['rc'], 0);

      final saved = await worker.savePreset(
        bridgeId: 'vaio',
        slot: 0,
        path: r'C:\nonexistent\preset.bin',
      );
      expect(saved['rc'], 0);
      final loaded = await worker.loadPreset(
        bridgeId: 'vaio',
        slot: 0,
        path: r'C:\nonexistent\preset.bin',
      );
      expect(loaded['rc'], 0);
      expect(loaded['status'], '');

      final replay = await worker.replaySlot(
        bridgeId: 'vaio',
        slot: 0,
        path: r'C:\nonexistent\plugin.dll',
        id: 'test',
        channels: 0x03,
        stage: 2,
        bypass: true,
      );
      expect(replay['rc'], 0);
      expect(replay['settersOk'], isFalse);
      expect(replay['status'], '');
    } finally {
      await worker.close();
    }
  });

  test('worker 串行处理并发请求并按发送顺序回执', () async {
    if (vaioPath == null) {
      markTestSkipped('bridge dll not built');
      return;
    }
    final worker = BridgePluginWorker(
      bridgePaths: {'vaio': vaioPath},
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final order = <int>[];
      final futures = <Future<void>>[];
      for (var i = 0; i < 5; i++) {
        futures.add(
          worker
              .getStatus(bridgeId: 'vaio', slot: i)
              .then((_) => order.add(i)),
        );
      }
      await Future.wait(futures);
      expect(order, [0, 1, 2, 3, 4]);
    } finally {
      await worker.close();
    }
  });

  test('worker 退出后在途请求失败，下次请求可重启', () async {
    if (vaioPath == null) {
      markTestSkipped('bridge dll not built');
      return;
    }
    final worker = BridgePluginWorker(
      bridgePaths: {'vaio': vaioPath},
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final first = await worker.getStatus(bridgeId: 'vaio', slot: 0);
      expect(first['rc'], 1);

      final pending = worker.getStatus(bridgeId: 'vaio', slot: 1);
      worker.debugKillForTest();
      await expectLater(pending, throwsA(isA<Object>()));
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final restarted = await worker.getStatus(bridgeId: 'vaio', slot: 2);
      expect(restarted['rc'], 1);
    } finally {
      await worker.close();
    }
  });

  test('worker 未知桥/关闭后请求返回结构化错误', () async {
    if (vaioPath == null) {
      markTestSkipped('bridge dll not built');
      return;
    }
    final worker = BridgePluginWorker(
      bridgePaths: {'vaio': vaioPath},
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final unknown = await worker.request({
        'op': 'getStatus',
        'bridgeId': 'nope',
        'slot': 0,
      });
      expect(unknown['rc'], 0);
      expect(unknown['error'], contains('unknown bridge'));
    } finally {
      await worker.close();
    }
    final closed = await worker.getStatus(bridgeId: 'vaio', slot: 0);
    expect(closed['rc'], 0);
    expect(closed['error'], 'worker closed');
  });
}
