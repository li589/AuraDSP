// liveprog_compile_worker_test.dart — APP1-20 修法二 worker 集成测试。

import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:auradsp_app/engine/isolate/liveprog_compile_queue.dart';
import 'package:auradsp_app/engine/isolate/liveprog_compile_worker.dart';
import 'package:flutter_test/flutter_test.dart';

import '_engine_lib.dart';

void main() {
  final foundEnginePath = findEngineLib();

  test('worker 在独立 isolate 编译 liveprog.code 并回传状态/错误', () async {
    final enginePath = engineLibOrSkip(foundEnginePath);
    if (enginePath == null) { return; }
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
      ),);
      expect(ok['rc'], Status.ok);
      expect(ok['localStatus'], 1);
      expect(ok['tookMs'], isA<int>());

      final bad = await worker.compile(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: '@init\nthis is not eel (((\n@sample\nspl0 *= 2;\n',
      ),);
      expect(bad['rc'], isNot(Status.ok));
      expect(bad['msg'], contains('Syntax error'));

      final mc = await worker.compile(const LiveprogCompileRequest(
        id: 'liveprogmc.code',
        text: '@init\n@sample\nspl0 = spl0 * 0.5;\n',
      ),);
      expect(mc['rc'], Status.ok);
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });

  test('worker 通过真实桥 DLL 走 bridgeSetParamStr 路径', () async {
    final enginePath = engineLibOrSkip(foundEnginePath);
    if (enginePath == null) { return; }
    final vmPath = bridgeDllOrSkip(
      findBridgeDll('auravm_bridge.dll'),
      'auravm_bridge.dll',
    );
    if (vmPath == null) { return; }
    final asioPath = bridgeDllOrSkip(
      findBridgeDll('auraasio_bridge.dll'),
      'auraasio_bridge.dll',
    );
    if (asioPath == null) { return; }
    final vaioPath = bridgeDllOrSkip(
      findBridgeDll('auravaio_bridge.dll'),
      'auravaio_bridge.dll',
    );
    if (vaioPath == null) { return; }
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
      ),);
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

  test('worker close 打断启动等待并返回结构化关闭回执', () async {
    final enginePath = engineLibOrSkip(foundEnginePath);
    if (enginePath == null) { return; }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    final worker = LiveprogCompileWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
    );
    try {
      final pending = worker.compile(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: '@init\ng = 1;\n@sample\nspl0 *= 0.5;\nspl1 *= 0.5;\n',
      ),);
      final sw = Stopwatch()..start();
      await worker.close();
      final r = await pending.timeout(const Duration(seconds: 2));
      expect(r['rc'], Status.eState);
      expect(sw.elapsedMilliseconds, lessThan(2000));
    } finally {
      lib.destroy(handle);
    }
  });

  test('worker send 失败返回结构化错误并重置状态', () async {
    final enginePath = engineLibOrSkip(foundEnginePath);
    if (enginePath == null) { return; }
    final lib = AuraDspLib.load(enginePath);
    final handle = lib.create(48000.0, 480);
    final worker = LiveprogCompileWorker(
      enginePath: enginePath,
      handleAddress: handle.address,
    );
    try {
      worker.debugFailSendForTest = true;
      final failed = await worker.compile(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: '@init\ng = 1;\n@sample\nspl0 *= 0.5;\nspl1 *= 0.5;\n',
      ),);
      expect(failed['rc'], Status.eState);
      expect(failed['msg'], contains('send failed'));
      worker.debugFailSendForTest = false;
      final ok = await worker.compile(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: '@init\ng = 1;\n@sample\nspl0 *= 0.5;\nspl1 *= 0.5;\n',
      ),);
      expect(ok['rc'], Status.ok);
    } finally {
      await worker.close();
      lib.destroy(handle);
    }
  });
}
