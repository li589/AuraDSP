// liveprog_compile_worker_test.dart — APP1-20 修法二 worker 集成测试。
import 'dart:io';

import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:auradsp_app/engine/isolate/liveprog_compile_queue.dart';
import 'package:auradsp_app/engine/isolate/liveprog_compile_worker.dart';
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

  test('worker 在独立 isolate 编译 liveprog.code 并回传状态/错误', () async {
    if (enginePath == null) {
      markTestSkipped('engine dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = LiveprogCompileWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
    );
    try {
      final ok = await worker.compile(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: '@init\ng = 1;\n@sample\nspl0 *= 0.5;\nspl1 *= 0.5;\n',
      ));
      expect(ok['rc'], Status.ok);
      expect(ok['localStatus'], 1);
      expect(ok['tookMs'], isA<int>());

      final bad = await worker.compile(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: '@init\nthis is not eel (((\n@sample\nspl0 *= 2;\n',
      ));
      expect(bad['rc'], isNot(Status.ok));
      expect(bad['msg'], contains('Syntax error'));

      final mc = await worker.compile(const LiveprogCompileRequest(
        id: 'liveprogmc.code',
        text: '@init\n@sample\nspl0 = spl0 * 0.5;\n',
      ));
      expect(mc['rc'], Status.ok);
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 通过真实桥 DLL 走 bridgeSetParamStr 路径', () async {
    final vmPath = _findBridgeDll('auravm_bridge.dll');
    final asioPath = _findBridgeDll('auraasio_bridge.dll');
    final vaioPath = _findBridgeDll('auravaio_bridge.dll');
    if (enginePath == null ||
        vmPath == null ||
        asioPath == null ||
        vaioPath == null) {
      markTestSkipped('engine or bridge dll not built');
      return;
    }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    expect(handle.address, isNot(0));
    final worker = LiveprogCompileWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
      bridgePaths: {'vm': vmPath, 'asio': asioPath, 'vaio': vaioPath},
    );
    try {
      final vaio = await worker.compile(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: '@init\ng = 1;\n@sample\nspl0 *= 0.5;\nspl1 *= 0.5;\n',
        bridgeId: 'vaio',
      ));
      expect(vaio['rc'], Status.ok);
      expect(vaio['brc'], 0);
      expect(vaio['bridgeError'], isNull);

      final vm = await worker.bridgeSetParamStr(
        bridgeId: 'vm',
        id: 'liveprog.code',
        text: '@init\n@sample\nspl0 *= 0.5;\n',
      );
      expect(vm['brc'], -1);
      expect(vm['bridgeError'], isNull);

      final asio = await worker.bridgeSetParamStr(
        bridgeId: 'asio',
        id: 'liveprog.code',
        text: '@init\n@sample\nspl0 *= 0.5;\n',
      );
      expect(asio['brc'], -1);
      expect(asio['bridgeError'], isNull);
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });
}
