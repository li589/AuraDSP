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
}
