// wasapi_write_mapping_test.dart — 本地 WASAPI 写出的声道布局映射。
//
// 2026-12-02 真机定罪：4.0（Quad）下主页电平正常，但实际输出
// BL/BR 被送到设备 C/LFE 位置（离散/矩阵同症）。引擎声道序单
// 一真相（engine/chain/channel_map.h）：4ch = FL FR BL BR，后
// 置对在 8 宽流位于第 7/8 声道、6 宽流位于第 5/6 声道；桥 /
// APO / ASIO 全部走 chmap_scatter_discrete，唯本地 WASAPI 写
// 出 _writeToDevice 是顺序截断/补零、从未统一。本测试钉
// _writeToDevice 用的逆映射（设备声道 → 引擎槽，-1 = 静音）。
import 'package:auradsp_app/engine/audio_out/audio_out_wasapi.dart';
import 'package:auradsp_app/engine/channel_mask.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('wasapiInverseChannelMap', () {
    test('engine 4 (quad) into 8ch device scatters rear pair to 6/7', () {
      expect(wasapiInverseChannelMap(4, 8),
          equals(<int>[0, 1, -1, -1, -1, -1, 2, 3]));
    });

    test('engine 4 (quad) into 6ch device scatters rear pair to 4/5', () {
      expect(wasapiInverseChannelMap(4, 6),
          equals(<int>[0, 1, -1, -1, 2, 3]));
    });

    test('engine 4 into 4ch device is identity', () {
      expect(wasapiInverseChannelMap(4, 4), equals(<int>[0, 1, 2, 3]));
    });

    test('engine 6/8 into wider or equal device is identity prefix', () {
      expect(wasapiInverseChannelMap(6, 8),
          equals(<int>[0, 1, 2, 3, 4, 5, -1, -1]));
      expect(wasapiInverseChannelMap(8, 8),
          equals(<int>[0, 1, 2, 3, 4, 5, 6, 7]));
      expect(wasapiInverseChannelMap(2, 8),
          equals(<int>[0, 1, -1, -1, -1, -1, -1, -1]));
    });

    test('engine wider than device falls back to truncation', () {
      expect(wasapiInverseChannelMap(8, 4), equals(<int>[0, 1, 2, 3]));
      expect(wasapiInverseChannelMap(4, 2), equals(<int>[0, 1]));
    });
  });

  group('wasapiOutputChannelMap（按设备 dwChannelMask 输出）', () {
    test('8ch 7.1 Surround (0x63F) 输出恒等（项目序 FL FR C LFE SL SR BL BR）', () {
      expect(
        wasapiOutputChannelMap(8, 8, 0x63F),
        equals(<int>[0, 1, 2, 3, 4, 5, 6, 7]),
      );
    });

    test('8ch 7.1 Wide (0xFF) 把 SL/SR 放到 FLC/FRC 槽', () {
      expect(
        wasapiOutputChannelMap(8, 8, 0xFF),
        equals(<int>[0, 1, 2, 3, 6, 7, 4, 5]),
      );
    });

    test('6ch 5.1 back (0x3F) 与 side (0x60F) 同宽直写', () {
      expect(
        wasapiOutputChannelMap(6, 6, 0x3F),
        equals(<int>[0, 1, 2, 3, 4, 5]),
      );
      expect(
        wasapiOutputChannelMap(6, 6, 0x60F),
        equals(<int>[0, 1, 2, 3, 4, 5]),
      );
    });

    test('4ch Quad 到 8ch 7.1 Surround 落 BL/BR 槽（6/7）', () {
      expect(
        wasapiOutputChannelMap(4, 8, 0x63F),
        equals(<int>[0, 1, -1, -1, -1, -1, 2, 3]),
      );
    });

    test('6ch 到 8ch 7.1 Surround 的 SL/SR 落侧环绕槽（4/5）', () {
      expect(
        wasapiOutputChannelMap(6, 8, 0x63F),
        equals(<int>[0, 1, 2, 3, 4, 5, -1, -1]),
      );
    });

    test('非法掩码回落规范序映射', () {
      expect(
        wasapiOutputChannelMap(4, 8, 0),
        equals(<int>[0, 1, -1, -1, -1, -1, 2, 3]),
      );
    });
  });
}
