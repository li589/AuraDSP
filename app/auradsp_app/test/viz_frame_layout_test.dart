// VizFrame 的 Dart 布局必须与 engine/auradsp_engine.h 的
// auradsp_viz_frame 逐位一致（ABI v2，1600B）。偏移漂移时
// pumpCaptureViz 会读到错位的电平/频谱，表现为「电平有值、频谱与
// 逐声道表全空」这类隐性故障。
//
// TST2-55：只断言总大小拦不住字段重排/等宽互换（总长不变）。
// 本文件逐字段写哨兵值，再按 C 头的字节偏移（小端）读回比对；
// 偏移表与 engine/auradsp_engine.h 及 viz_hub 的 rootFrame 偏移
// （_rfSpectrum=16、_rfEqIn=144、_rfLevelL=272、_rfStageL=280、
// _rfChannelCount=536、_rfChannelLevels=540、_rfStageCh=572）同源。
import 'dart:ffi';
import 'dart:typed_data';

import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:ffi/ffi.dart' show calloc;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('VizFrame size matches C ABI v2', () {
    expect(sizeOf<VizFrame>(), 1600);
  });

  test('VizFrame 逐字段偏移与 C auradsp_viz_frame 一致（哨兵字节比对）', () {
    final p = calloc<VizFrame>();
    try {
      final f = p.ref;
      // 每字段取互异哨兵：等宽字段互换（spectrum↔eqInSpectrum、
      // stageLevelsL↔R、levelL↔R）也会在偏移读回时露馅。
      f.seq = 0x0102030405060708;
      f.timestampMs = 1234567.5;
      for (var i = 0; i < 32; i++) {
        f.spectrum[i] = 100.0 + i;
        f.eqInSpectrum[i] = 200.0 + i;
        f.stageLevelsL[i] = -10.0 - i;
        f.stageLevelsR[i] = -50.0 - i;
      }
      f.levelLDbfs = -3.25;
      f.levelRDbfs = -6.5;
      f.channelCount = 6;
      for (var i = 0; i < 8; i++) {
        f.channelLevels[i] = -20.0 - i;
      }
      for (var i = 0; i < 32 * 8; i++) {
        f.stageChLevels[i] = -100.0 - i;
      }

      final bytes = p.cast<Uint8>().asTypedList(sizeOf<VizFrame>());
      final bd = ByteData.sublistView(bytes);
      double f32(int off) => bd.getFloat32(off, Endian.little);

      // C 偏移：seq@0(u64) timestamp_ms@8(f64) spectrum@16(32×f32)
      // eq_in_spectrum@144 level_l@272 level_r@276
      // stage_levels_l@280 stage_levels_r@408 channel_count@536(u32)
      // channel_levels@540(8×f32) stage_ch_levels@572(32×8×f32)
      expect(bd.getUint64(0, Endian.little), 0x0102030405060708,
          reason: 'seq 必须在偏移 0');
      expect(bd.getFloat64(8, Endian.little), 1234567.5,
          reason: 'timestamp_ms 必须在偏移 8');
      for (var i = 0; i < 32; i++) {
        expect(f32(16 + i * 4), 100.0 + i, reason: 'spectrum[$i] 偏移');
        expect(f32(144 + i * 4), 200.0 + i,
            reason: 'eq_in_spectrum[$i] 偏移');
        expect(f32(280 + i * 4), -10.0 - i,
            reason: 'stage_levels_l[$i] 偏移');
        expect(f32(408 + i * 4), -50.0 - i,
            reason: 'stage_levels_r[$i] 偏移');
      }
      expect(f32(272), -3.25, reason: 'level_l_dbfs 必须在偏移 272');
      expect(f32(276), -6.5, reason: 'level_r_dbfs 必须在偏移 276');
      expect(bd.getUint32(536, Endian.little), 6,
          reason: 'channel_count 必须在偏移 536');
      for (var i = 0; i < 8; i++) {
        expect(f32(540 + i * 4), -20.0 - i,
            reason: 'channel_levels[$i] 偏移');
      }
      // stage_ch_levels 首/中/末：stage-major [stage*8+ch]。
      expect(f32(572), -100.0, reason: 'stage_ch_levels[0][0] 偏移 572');
      expect(f32(572 + (13 * 8 + 3) * 4), -100.0 - (13 * 8 + 3),
          reason: 'stage_ch_levels[13][3] 偏移');
      expect(f32(572 + (31 * 8 + 7) * 4), -100.0 - (31 * 8 + 7),
          reason: 'stage_ch_levels[31][7] 偏移（帧尾 1596 前）');
    } finally {
      calloc.free(p);
    }
  });
}
