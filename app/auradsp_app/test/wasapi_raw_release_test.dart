// wasapi_raw_release_test.dart — M5：worker 裸 COM 指针解析失败/迟到回执释放。
import 'dart:ffi';
import 'dart:io';

import 'package:auradsp_app/engine/audio_out/audio_in_wasapi.dart';
import 'package:auradsp_app/engine/audio_out/audio_out_wasapi.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeCom {
  _FakeCom(this.released);

  final List<int> released;
  late final Pointer<Pointer<Void>> _obj;
  late final Pointer<Pointer<Void>> _vtbl;
  late final NativeCallable<Uint32 Function(Pointer<Void>)> _cb;

  int get address => _obj.address;

  void init() {
    _obj = malloc<Pointer<Void>>();
    _vtbl = malloc<Pointer<Void>>(3);
    _cb = NativeCallable<Uint32 Function(Pointer<Void>)>.isolateLocal(
      (Pointer<Void> self) {
        released.add(self.address);
        return 0;
      },
      exceptionalReturn: 0,
    );
    _vtbl[0] = nullptr;
    _vtbl[1] = nullptr;
    _vtbl[2] = _cb.nativeFunction.cast<Void>();
    _obj.value = _vtbl.cast<Void>();
  }

  void dispose() {
    _cb.close();
    malloc.free(_obj);
    malloc.free(_vtbl);
  }
}

Map<String, dynamic> _raw({
  required int enumerator,
  required int device,
  required int client,
  required int last,
  required String lastKey,
}) =>
    {
      'enumerator': enumerator,
      'device': device,
      'client': client,
      lastKey: last,
      'bufferFrames': 480,
      'mix': {
        'formatTag': 3,
        'channels': 2,
        'sampleRate': 48000,
        'bitsPerSample': 32,
        'isFloat': true,
      },
    };

void main() {
  test('WasapiOut.fromRaw 解析失败释放已解析 COM 指针', () {
    if (!Platform.isWindows) return;
    final released = <int>[];
    final enumObj = _FakeCom(released)..init();
    try {
      expect(
        () => WasapiOut.fromRaw(_raw(
          enumerator: enumObj.address,
          device: 0,
          client: 0,
          last: 0,
          lastKey: 'renderClient',
        )),
        throwsA(isA<StateError>()),
      );
      expect(released, [enumObj.address]);
    } finally {
      enumObj.dispose();
    }
  });

  test('WasapiCapture.fromRaw 解析失败释放已解析 COM 指针', () {
    if (!Platform.isWindows) return;
    final released = <int>[];
    final enumObj = _FakeCom(released)..init();
    try {
      expect(
        () => WasapiCapture.fromRaw(_raw(
          enumerator: enumObj.address,
          device: 0,
          client: 0,
          last: 0,
          lastKey: 'captureClient',
        )),
        throwsA(isA<StateError>()),
      );
      expect(released, [enumObj.address]);
    } finally {
      enumObj.dispose();
    }
  });

  test('WasapiOut.releaseRaw 逆序释放全部裸指针', () {
    final released = <int>[];
    final objs = List.generate(4, (_) => _FakeCom(released)..init());
    try {
      WasapiOut.releaseRaw({
        'enumerator': objs[0].address,
        'device': objs[1].address,
        'client': objs[2].address,
        'renderClient': objs[3].address,
      });
      expect(released, [
        objs[3].address,
        objs[2].address,
        objs[1].address,
        objs[0].address,
      ]);
    } finally {
      for (final o in objs) {
        o.dispose();
      }
    }
  });

  test('WasapiCapture.releaseRaw 逆序释放全部裸指针', () {
    final released = <int>[];
    final objs = List.generate(4, (_) => _FakeCom(released)..init());
    try {
      WasapiCapture.releaseRaw({
        'enumerator': objs[0].address,
        'device': objs[1].address,
        'client': objs[2].address,
        'captureClient': objs[3].address,
      });
      expect(released, [
        objs[3].address,
        objs[2].address,
        objs[1].address,
        objs[0].address,
      ]);
    } finally {
      for (final o in objs) {
        o.dispose();
      }
    }
  });
}
