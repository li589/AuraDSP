// linux_output_capability_test.dart — Linux 输出声道能力口径
// （2026-12-09 7.1 走带实测修订）：只有用户显式选定的实体 sink
// 提供能力；跟随默认（默认 sink 可能就是虚拟 sink 本人）或选到
// 虚拟 sink 时不钳，避免「量自己」把输出流宽钳死。
import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/core/state.dart';

void main() {
  group('linuxOutputCapabilityCh', () {
    const virtual = 'auradsp_virtual';
    const real = 'alsa_output.pci-0000_01_00.1.pro-output-9';

    test('未选定（跟随默认）→ null 不钳', () {
      expect(
        linuxOutputCapabilityCh(
          selectedSink: '',
          virtualSinkName: virtual,
          sinkChannels: const {real: 8},
        ),
        isNull,
      );
    });

    test('选定的就是虚拟 sink → null 不钳', () {
      expect(
        linuxOutputCapabilityCh(
          selectedSink: virtual,
          virtualSinkName: virtual,
          sinkChannels: const {virtual: 8},
        ),
        isNull,
      );
    });

    test('显式选定实体 sink → 探测宽即能力', () {
      expect(
        linuxOutputCapabilityCh(
          selectedSink: real,
          virtualSinkName: virtual,
          sinkChannels: const {real: 8},
        ),
        8,
      );
      expect(
        linuxOutputCapabilityCh(
          selectedSink: real,
          virtualSinkName: virtual,
          sinkChannels: const {real: 2},
        ),
        2,
      );
    });

    test('显式选定但探测未知（缺失/0）→ null 不钳', () {
      expect(
        linuxOutputCapabilityCh(
          selectedSink: real,
          virtualSinkName: virtual,
          sinkChannels: const {},
        ),
        isNull,
      );
      expect(
        linuxOutputCapabilityCh(
          selectedSink: real,
          virtualSinkName: virtual,
          sinkChannels: const {real: 0},
        ),
        isNull,
      );
    });
  });
}
