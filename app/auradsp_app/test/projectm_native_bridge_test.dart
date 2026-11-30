// projectm_native_bridge_test.dart — VIZ-10：原生桥迟到完成裁决
//
// 请求 A 被 B 取代后，A 的轮询若以成功收尾，不得把 _preset 写回
// A（控制器一侧已按代际不认迟到结果，桥自身此前不认——dispatcher
// 会在 B 落地前按 A 构造 painter，delegate key 多翻一次）。
// 经 debugInstallFakeLoadFfi 脚本化 FFI 演练该时序。
import 'dart:convert';
import 'dart:ffi';

import 'package:auradsp_app/features/visualizer/plugins/milkdrop_preset.dart';
import 'package:auradsp_app/features/visualizer/plugins/projectm_bridge_contract.dart';
import 'package:auradsp_app/features/visualizer/plugins/projectm_native_bridge.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';

void _writePath(Pointer<Utf8> buf, String path) {
  final bytes = utf8.encode(path);
  final raw = buf.cast<Uint8>();
  for (var i = 0; i < bytes.length; i++) {
    raw[i] = bytes[i];
  }
  raw[bytes.length] = 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('VIZ-10: superseded request late success must not rewrite _preset',
      () async {
    final bridge = ProjectMNativeBridge();
    var nextId = 0;
    var bSettled = false;
    final paths = <int, String>{};
    final reads = <int, int>{};

    int fakeRequest(Pointer<Void> h, Pointer<Utf8> p) {
      final id = ++nextId;
      paths[id] = p.toDartString();
      return id;
    }

    int fakeRead(Pointer<Void> h, int id, Pointer<Utf8> buf, int size) {
      final n = reads[id] = (reads[id] ?? 0) + 1;
      if (id == 1) {
        if (n == 1) return 1; // A 先 pending 一轮，给 B 抢先发出
        _writePath(buf, paths[id]!);
        return 0; // A 迟到成功
      }
      return bSettled ? -3 : 1; // B 先 pending，收尾时置失败
    }

    bridge.debugInstallFakeLoadFfi(
      requestLoad: fakeRequest,
      readLoad: fakeRead,
    );

    const a = MilkdropPreset(name: 'A', filePath: '/presets/a.milk');
    const b = MilkdropPreset(name: 'B', filePath: '/presets/b.milk');

    // 不 await 直接连发：A 同步段发出并 pending，B 随即取代。
    final fa = bridge.requestPresetLoad(a, generation: 1);
    final fb = bridge.requestPresetLoad(b, generation: 2);

    final selA = await fa;
    expect(selA.status, PresetSelectionStatus.ready);
    expect(
      bridge.currentPreset?.filePath,
      isNot(a.filePath),
      reason: 'A 已被 B 取代，其迟到成功不得回写 currentPreset',
    );

    bSettled = true;
    final selB = await fb;
    expect(selB.status, PresetSelectionStatus.failed);
  });
}
