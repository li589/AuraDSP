// asio_string_slots_test.dart — ENG-14（2026-12-24）/ RV27-B-05（2026-12-27）：
// 虚拟 ASIO 参数块 v4 字符串槽的 Dart 侧契约与打包行为。
//
// 背景：v2 载荷是 "id=value;..." 分隔格式，承载不了脚本代码/曲线/文件
// 路径等任意文本，导致 eq.curve / arbmag.string / liveprog.code /
// liveprogmc.code / convolver.ir.path / ddc.load 在虚拟 ASIO 下恒跑
// 默认。v3 在块尾加 6 个定长字符串槽（AsioDriverShared.h 单一真相）；
// v4 把槽扩到引擎上限（arbmag/liveprog/liveprogmc 各 256KiB，其余 4KiB）
// 并把参数块扩到 1MiB；v5（W-08）把 liveprog/liveprogmc 槽扩到 1MiB、
// 参数块扩到 4MiB。本文件钉住 Dart 侧槽清单/容量/偏移与 UTF-8 边界截断。
import 'dart:convert';

import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('v5 字符串槽清单与共享块契约一致', () {
    expect(asioStrSlotIds, [
      'eq.curve',
      ParamId.arbmagString,
      ParamId.lpCode,
      ParamId.lpMcCode,
      ParamId.convIrPath,
      ParamId.ddcLoad,
    ]);
    expect(asioStrSlotCaps, [4096, 262144, 1048576, 1048576, 4096, 4096]);
    expect(asioStrSlotOffsets,
        [8192, 12288, 274432, 1323008, 2371584, 2375680]);
    expect(asioParamsStringsOffset, 8192);
    expect(asioParamsPayloadCap, 8127);
    // 载荷区 64..8191（cap 8127 + NUL），字符串槽从 8192 起。
    expect(64 + asioParamsPayloadCap + 1, asioParamsStringsOffset);
  });

  test('槽容量/偏移单调且不越出 4 MiB 参数块', () {
    expect(asioStrSlotCaps.length, asioStrSlotOffsets.length);
    for (var i = 0; i < asioStrSlotCaps.length; i++) {
      expect(asioStrSlotCaps[i], greaterThanOrEqualTo(2));
      expect(asioStrSlotOffsets[i], greaterThanOrEqualTo(8192));
      if (i + 1 < asioStrSlotOffsets.length) {
        expect(asioStrSlotOffsets[i] + asioStrSlotCaps[i],
            lessThanOrEqualTo(asioStrSlotOffsets[i + 1]));
      }
    }
    final last = asioStrSlotOffsets.length - 1;
    expect(asioStrSlotOffsets[last] + asioStrSlotCaps[last],
        lessThanOrEqualTo(4194304));
  });

  test('packAsioStringSlot：ASCII 原样 + NUL，length 不含 NUL', () {
    final packed = packAsioStringSlot('graph.order=eq,bass', 64);
    expect(packed.length, 19);
    expect(packed.bytes.length, 20);
    expect(packed.bytes.last, 0);
    expect(utf8.decode(packed.bytes.sublist(0, packed.length)),
        'graph.order=eq,bass');
  });

  test('packAsioStringSlot：空串产出单 NUL（卸载/清空语义）', () {
    final packed = packAsioStringSlot('', 4096);
    expect(packed.length, 0);
    expect(packed.bytes, [0]);
  });

  test('packAsioStringSlot：超 cap-1 在 UTF-8 字符边界截断', () {
    // 'a' + '中'（3 字节）= 4 字节；cap=3 时最多 2 字节，必须回退到 'a'。
    final packed = packAsioStringSlot('a中', 3);
    expect(packed.length, 1);
    expect(packed.bytes, [0x61, 0]);
    expect(utf8.decode(packed.bytes.sublist(0, packed.length)), 'a');
  });

  test('packAsioStringSlot：恰好 cap-1 字节不截断', () {
    final text = 'x' * 4095;
    final packed = packAsioStringSlot(text, 4096);
    expect(packed.length, 4095);
    expect(packed.bytes.length, 4096);
    expect(packed.bytes.last, 0);
  });

  test('packAsioStringSlot：1MiB 槽恰好 cap-1 字节不截断', () {
    final text = 'x' * 1048575;
    final packed = packAsioStringSlot(text, 1048576);
    expect(packed.length, 1048575);
    expect(packed.bytes.length, 1048576);
    expect(packed.bytes.last, 0);
  });

  test('packAsioStringSlot：超长文本截断后仍以 NUL 结尾且可解码', () {
    final text = '中' * 2000; // 6000 字节，超过 4096 槽
    final packed = packAsioStringSlot(text, 4096);
    expect(packed.length, lessThanOrEqualTo(4095));
    expect(packed.length % 3, 0);
    expect(packed.bytes.length, packed.length + 1);
    expect(packed.bytes.last, 0);
    final decoded = utf8.decode(packed.bytes.sublist(0, packed.length));
    expect(decoded.length, packed.length ~/ 3);
  });

  test('字符串槽不混入数值载荷（graph.order/comp.bandpack 仍在载荷）', () {
    final payload = serializeAsioParamPayload(
      {'post.gain': (isFloat: true, value: 0.0)},
      {
        'graph.order': 'eq,bass,output',
        'liveprog.code': 'desc:x=1;',
        'eq.curve': 'eqm:1:0;100:0;1000:6',
      },
    );
    expect(payload, contains('graph.order=eq,bass,output'));
    expect(payload, isNot(contains('liveprog.code')));
    expect(payload, isNot(contains('eq.curve')));
    expect(payload, contains('post.gain=0.0'));
  });
}
