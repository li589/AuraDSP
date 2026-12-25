// audio_control_worker_test.dart — S3-A1 控制面 worker 集成/生命周期测试。
import 'dart:io';
import 'dart:typed_data';

import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:auradsp_app/engine/isolate/audio_control_worker.dart';
import 'package:flutter_test/flutter_test.dart';

String? _findEngineDll() {
  final candidates = <String>[
    r'core/desktop/windows/out/Release/auradsp_engine.dll',
    r'..\..\core\desktop\windows\out\Release\auradsp_engine.dll',
    r'..\core\desktop\windows\out\Release\auradsp_engine.dll',
  ];
  for (final c in candidates) {
    final f = File(c);
    if (f.existsSync()) return f.absolute.path;
  }
  return null;
}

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
  final enginePath = _findEngineDll();

  test('worker 在独立 isolate 执行 setParam/setParamStr/latencyRefresh', () async {
    if (enginePath == null) {
      markTestSkipped('engine dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = AudioControlWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final first = await worker.setParam(
        id: 'gate.maxIrSeconds',
        isFloat: true,
        value: 2.0,
      );
      expect(first['rc'], Status.ok);
      expect(first['tookMs'], isA<int>());
      expect(first['stateChanged'], isTrue);
      expect(first['state'], isA<int>());
      expect(first['latencyMs'], isA<num>());
      expect(first['componentLatencyMs'], isA<Map>());

      final second = await worker.setParam(
        id: 'gate.maxIrSeconds',
        isFloat: true,
        value: 2.0,
      );
      expect(second['rc'], Status.ok);
      expect(second['stateChanged'], isFalse);

      final count = await worker.setParam(
        id: 'channels.count',
        isFloat: false,
        value: 2.0,
      );
      expect(count['rc'], Status.ok);
      expect(AuraDspLib.getInt(lib, handle, 'channels.count'), 2);

      final str = await worker.setParamStr(
        id: 'liveprog.code',
        text: '@init\ng = 1;\n@sample\nspl0 *= 0.5;\nspl1 *= 0.5;\n',
      );
      expect(str['rc'], Status.ok);
      expect(str['tookMs'], isA<int>());
      expect(str['brc'], isNull);
      expect(AuraDspLib.getInt(lib, handle, 'liveprog.status'), 1);

      final lat = await worker.latencyRefresh();
      expect(lat['rc'], Status.ok);
      expect(lat['componentLatencyMs'], isA<Map>());

      final gp = await worker.request({'op': 'getParams', 'rid': 42});
      expect(gp['rc'], Status.ok);
      final params = gp['params'] as Map;
      expect(params['evt'], 'params');
      expect(params['rid'], 42);
      expect(params['channelsCount'], isA<int>());
      expect(params['lpCode'], isA<String>());

      final bypass = await worker.setBypass(on: true);
      expect(bypass['rc'], Status.ok);
      expect(bypass['brc'], isNull);

      final dirs = Float32List.fromList([0.0, 0.0]);
      final left = Float32List.fromList(List<double>.filled(8, 0.0));
      final right = Float32List.fromList(List<double>.filled(8, 0.0));
      final hrtf = await worker.request({
        'op': 'hrtfUpload',
        'dirs': dirs,
        'left': left,
        'right': right,
        'count': 1,
        'taps': 8,
        'rate': 48000,
      });
      expect(hrtf['rc'], Status.ok);
      expect(hrtf['error'], '');
      final hrtfBad = await worker.request({
        'op': 'hrtfUpload',
        'dirs': dirs,
        'left': left,
        'right': right,
        'count': 2,
        'taps': 8,
        'rate': 48000,
      });
      expect(hrtfBad['error'], 'hrtf_shape');
      final hrtfClear = await worker.request({'op': 'hrtfClear'});
      expect(hrtfClear['rc'], Status.ok);
      expect(hrtfClear['error'], '');

      final boundary = await worker.request({'op': 'streamBoundary'});
      expect(boundary['rc'], Status.ok);

      final ev = await worker.request({'op': 'enginevalues', 'rate': 48000});
      expect(ev['rc'], Status.ok);
      final values = ev['values'] as Map;
      expect(values['evt'], 'enginevalues');
      final local = values['local'] as Map;
      expect(local['rate'], 48000);
      expect(local['mode'], isA<int>());
      expect(local['fill'], isA<int>());
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 执行镜像同步/APO/ASIO 控制与编辑器名单 op', () async {
    if (enginePath == null) {
      markTestSkipped('engine dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = AudioControlWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final sync = await worker.request({
        'op': 'syncMirrors',
        'params': {
          'channels.count': {'isFloat': false, 'value': 2.0},
          'comp.enable': {'isFloat': false, 'value': 1.0},
        },
        'strs': {'eq.curve': '0,0;1,1'},
        'bypass': false,
        'asioMuted': false,
        'apoEndpointId': '',
        'apoPluginActive': false,
        'apoTelemetryOn': false,
        'asioControlActive': false,
        'plugins': [
          {
            'loaded': false,
            'path': '',
            'id': '',
            'bypass': false,
            'stage': 3,
            'channels': 255,
          },
        ],
      });
      expect(sync['rc'], Status.ok);

      final onStr = await worker.request({
        'op': 'onParamStr',
        'id': 'eq.curve',
        'text': '0,0;1,1',
      });
      expect(onStr['rc'], Status.ok);
      final onNum = await worker.request({
        'op': 'apoOnNumeric',
        'id': 'channels.count',
        'value': 2.0,
      });
      expect(onNum['rc'], Status.ok);

      final pub = await worker.request({
        'op': 'apoPublishSlotState',
        'slot': 0,
        'bytes': Uint8List.fromList([1, 2, 3]),
        'auto': false,
      });
      expect(pub['rc'], Status.ok);
      expect(pub['ok'], isFalse);

      final setBase = await worker.request({
        'op': 'apoSetBaseline',
        'slot': 0,
        'bytes': Uint8List.fromList([4, 5, 6]),
      });
      expect(setBase['rc'], Status.ok);
      expect(setBase['ok'], isTrue);
      final getBase = await worker.request({
        'op': 'apoGetBaseline',
        'slot': 0,
      });
      expect(getBase['rc'], Status.ok);
      expect(getBase['bytes'], [4, 5, 6]);

      final pdc = await worker.request({'op': 'pluginGetPdc'});
      expect(pdc['rc'], Status.ok);
      expect(pdc['pdc'], isA<bool>());
      final slotStatus = await worker.request({
        'op': 'pluginSlotGetStatus',
        'slot': 0,
      });
      expect(slotStatus['rc'], Status.ok);
      expect(slotStatus['bypass'], isA<bool>());
      expect(slotStatus['channels'], isA<int>());

      final reload = await worker.request({'op': 'apoPluginReload', 'slot': 0});
      expect(reload['rc'], Status.ok);
      final syncPlugins = await worker.request({
        'op': 'syncApoPlugins',
        'plugins': const [],
      });
      expect(syncPlugins['rc'], Status.ok);

      final asioOff = await worker.request({'op': 'asioControl', 'on': false});
      expect(asioOff['rc'], Status.ok);
      final asioDeact = await worker.request({'op': 'asioDeactivate'});
      expect(asioDeact['rc'], Status.ok);
      final asioFlush = await worker.request({'op': 'asioFlushAll'});
      expect(asioFlush['rc'], Status.ok);
      final asioBump = await worker.request({'op': 'asioBumpEndpointSeq'});
      expect(asioBump['rc'], Status.ok);
      final asioReq = await worker.request({
        'op': 'asioSetRequestSeq',
        'requestSeq': 7,
      });
      expect(asioReq['rc'], Status.ok);
      final asioCh = await worker.request({
        'op': 'asioSetEffectiveChannels',
        'channels': 2,
      });
      expect(asioCh['rc'], Status.ok);
      final asioNote = await worker.request({'op': 'asioNoteChanged'});
      expect(asioNote['rc'], Status.ok);

      final q = await worker.request({
        'op': 'setEditorQuarantineList',
        'patterns': 'foo,bar',
      });
      expect(q['rc'], Status.ok);
      final iso = await worker.request({
        'op': 'setEditorIsolationList',
        'patterns': 'baz',
      });
      expect(iso['rc'], Status.ok);
      final unload = await worker.request({'op': 'unloadLocalSlots'});
      expect(unload['rc'], Status.ok);

      final transitEmpty = await worker.request({
        'op': 'apoPreparePluginTransit',
        'path': '',
      });
      expect(transitEmpty['rc'], Status.ok);
      expect(transitEmpty['path'], '');
      final transitBad = await worker.request({
        'op': 'apoPreparePluginTransit',
        'path': r'C:\nonexistent\plugin.vst3',
      });
      expect(transitBad['rc'], Status.ok);
      expect(transitBad['path'], isNull);
      expect(transitBad['errorMessage'], isA<String>());
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 通过真实桥 DLL 走 setParam/setParamStr/setBypass', () async {
    final vaioPath = _findBridgeDll('auravaio_bridge.dll');
    if (enginePath == null || vaioPath == null) {
      markTestSkipped('engine or bridge dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = AudioControlWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      bridgePaths: {'vaio': vaioPath},
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final p = await worker.setParam(
        id: 'comp.enable',
        isFloat: false,
        value: 1.0,
        bridgeId: 'vaio',
      );
      expect(p['rc'], Status.ok);
      expect(p['brc'], 0);
      expect(p['bridgeError'], isNull);

      final s = await worker.setParamStr(
        id: 'liveprog.code',
        text: '@init\n@sample\nspl0 *= 0.5;\n',
        bridgeId: 'vaio',
      );
      expect(s['rc'], Status.ok);
      expect(s['brc'], 0);
      expect(s['bridgeError'], isNull);

      final direct = await worker.bridgeSetParam(
        bridgeId: 'vaio',
        id: 'comp.enable',
        isFloat: false,
        value: 1.0,
      );
      expect(direct['brc'], 0);
      expect(direct['bridgeError'], isNull);

      final directStr = await worker.bridgeSetParamStr(
        bridgeId: 'vaio',
        id: 'liveprog.code',
        text: '@init\n@sample\nspl0 *= 0.5;\n',
      );
      expect(directStr['brc'], 0);
      expect(directStr['bridgeError'], isNull);

      final bypass = await worker.setBypass(on: true, bridgeId: 'vaio');
      expect(bypass['rc'], Status.ok);
      expect(bypass['brc'], 0);
      expect(bypass['bridgeError'], isNull);
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 执行 replaySession/asioDetect/vaioDetect', () async {
    final vaioPath = _findBridgeDll('auravaio_bridge.dll');
    final asioPath = _findBridgeDll('auraio_bridge.dll') ??
        _findBridgeDll('auraasio_bridge.dll');
    if (enginePath == null || vaioPath == null || asioPath == null) {
      markTestSkipped('engine or bridge dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = AudioControlWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      bridgePaths: {'vaio': vaioPath, 'asio': asioPath},
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final replay = await worker.request({
        'op': 'replaySession',
        'bridgeId': 'vaio',
        'params': {
          'comp.enable': {'isFloat': false, 'value': 1.0},
        },
        'strs': const <String, String>{},
        'bypass': false,
        'capabilityCh': 8,
        'skipStringIds': const <String>[],
      });
      expect(replay['rc'], Status.ok);

      final asioDetect = await worker.request({'op': 'asioDetect'});
      expect(asioDetect['rc'], Status.ok);
      expect(asioDetect['drivers'], anyOf(isNull, isA<List>()));

      final vaioDetect = await worker.request({'op': 'vaioDetect'});
      expect(vaioDetect['rc'], Status.ok);
      expect(vaioDetect['info'], anyOf(isNull, isA<Map>()));
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 通过真实 VM 桥 DLL 执行掩码控制', () async {
    final vmPath = _findBridgeDll('auravm_bridge.dll');
    if (enginePath == null || vmPath == null) {
      markTestSkipped('engine or vm bridge dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = AudioControlWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      bridgePaths: {'vm': vmPath},
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final mask = await worker.request({'op': 'vmSetBusMask', 'mask': 0x03});
      expect(mask['rc'], Status.ok);
      expect(mask['brc'], isA<int>());
      final group = await worker.request({
        'op': 'vmPluginGroupEnable',
        'mask': 0x03,
      });
      expect(group['rc'], Status.ok);
      expect(group['brc'], isA<int>());
      final protect = await worker.request({
        'op': 'vmPluginAutoProtect',
        'on': true,
      });
      expect(protect['rc'], Status.ok);
      expect(protect['brc'], isA<int>());
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 串行处理并发请求并按发送顺序回执', () async {
    if (enginePath == null) {
      markTestSkipped('engine dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = AudioControlWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final order = <int>[];
      final futures = <Future<void>>[];
      for (var i = 0; i < 5; i++) {
        futures.add(
          worker
              .setParam(
                id: 'gate.maxIrSeconds',
                isFloat: true,
                value: 1.0 + i,
              )
              .then((_) => order.add(i)),
        );
      }
      await Future.wait(futures);
      expect(order, [0, 1, 2, 3, 4]);

      final unknown = await worker.request({'op': 'unknown'});
      expect(unknown['rc'], Status.eState);
      expect(unknown['msg'], 'unknown op');
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 退出后在途请求失败，下次请求可重启', () async {
    if (enginePath == null) {
      markTestSkipped('engine dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = AudioControlWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      startTimeout: const Duration(seconds: 5),
    );
    try {
      final first = await worker.setParam(
        id: 'gate.maxIrSeconds',
        isFloat: true,
        value: 2.0,
      );
      expect(first['rc'], Status.ok);

      final pending = worker.setParamStr(
        id: 'liveprog.code',
        text: '@init\ng = 1;\n@sample\nspl0 *= 0.5;\nspl1 *= 0.5;\n',
      );
      worker.debugKillForTest();
      await expectLater(pending, throwsA(isA<Object>()));
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final restarted = await worker.setParam(
        id: 'gate.maxIrSeconds',
        isFloat: true,
        value: 3.0,
      );
      expect(restarted['rc'], Status.ok);
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 在 setParam 后发送 pumpState 事件', () async {
    if (enginePath == null) {
      markTestSkipped('engine dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = AudioControlWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      startTimeout: const Duration(seconds: 5),
    );
    final events = <Map<String, dynamic>>[];
    worker.onEvent = events.add;
    try {
      final r = await worker.setParam(
        id: 'channels.mode',
        isFloat: false,
        value: 0.0,
      );
      expect(r['rc'], Status.ok);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final pump = events.where((e) => e['evt'] == 'pumpState').toList();
      expect(pump, isNotEmpty);
      final params = pump.last['params'] as Map;
      expect(params['channels.mode'], isA<Map>());
      expect(pump.last['bypass'], isA<bool>());
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 就绪回调在首次启动与重启后触发', () async {
    if (enginePath == null) {
      markTestSkipped('engine dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = AudioControlWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      startTimeout: const Duration(seconds: 5),
    );
    var started = 0;
    worker.onStarted = () => started++;
    try {
      final first = await worker.setParam(
        id: 'gate.maxIrSeconds',
        isFloat: true,
        value: 2.0,
      );
      expect(first['rc'], Status.ok);
      expect(started, 1);

      worker.debugKillForTest();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final restarted = await worker.setParam(
        id: 'gate.maxIrSeconds',
        isFloat: true,
        value: 3.0,
      );
      expect(restarted['rc'], Status.ok);
      expect(started, 2);
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 启动失败返回错误，close 后请求返回关闭回执', () async {
    final worker = AudioControlWorker(
      enginePath: r'Z:\nonexistent\auradsp_engine.dll',
      handleAddress: 0,
      startTimeout: const Duration(seconds: 2),
    );
    await expectLater(
      worker.setParam(id: 'gate.maxIrSeconds', isFloat: true, value: 2.0),
      throwsA(isA<Object>()),
    );
    await worker.close();
    final closed = await worker.setParam(
      id: 'gate.maxIrSeconds',
      isFloat: true,
      value: 2.0,
    );
    expect(closed['rc'], Status.eState);
    expect(closed['msg'], 'worker closed');
  });
}
