/*
 * mc_channel_levels_test.dart — ADR-003 Phase B 多声道电平 ABI/镜像契约
 *
 * 锁死内容（设计文档 docs/20-执行/多声道电平PhaseB设计-2026-10-24.md）：
 *  1. VizFrame Struct 尺寸 == 1600（C 侧 auradsp_viz_frame 同值，
 *     engine/auradsp_engine.h typedef 断言双保险）——定长读的 Struct
 *     尺寸漂移 = 全字段错位，必须零容忍。
 *  2. stageChLevelsAt 真实方法语义（S1 教训：期望值必须穿透生产方法，
 *     不能测试内复算公式自证）：stage-major [stage*8+ch]；GR 槽（24..29）
 *     与预留槽按 emit_viz 规则恒 -120；越界 -120。
 *  3. stageChLevelsTelemetry 真实方法：长度 == 22×chCount、stage-major
 *     裁剪映射正确。
 *  4. AuraDspLib.kExpectedAbi == 2（与 engine_internal.h AURADSP_ABI 对应）。
 */

import 'dart:ffi' as ffi;

import 'package:ffi/ffi.dart' show malloc;
import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:auradsp_app/engine/viz/viz_hub.dart' show VizWire, kVizFloorDb;

void main() {
  group('VizFrame ABI v2 多声道电平镜像', () {
    test('sizeof(VizFrame) == 1600（C 侧 auradsp_viz_frame 双保险）', () {
      expect(ffi.sizeOf<VizFrame>(), 1600);
    });

    test('kVizChannelMax == 8（AURADSP_CH_MAX）', () {
      expect(kVizChannelMax, 8);
      expect(kVizStageTelemetry, 22);
    });

    test('kExpectedAbi == 2（引擎 AURADSP_ABI 同步门禁）', () {
      expect(AuraDspLib.kExpectedAbi, 2);
    });

    test('stageChLevelsAt 真实方法：有效列取值 / GR 预留越界恒 -120', () {
      final p = malloc<VizFrame>();
      try {
        final f = p.ref;
        // 全表清零后只在已知位置放哨兵值
        for (var i = 0; i < 32 * 8; i++) {
          f.stageChLevels[i] = 0.0;
        }
        f.stageChLevels[13 * 8 + 3] = -42.5; // 自研段（gate 输出）ch3
        f.stageChLevels[5 * 8 + 1] = -7.25; // vendor 段 ch1（L/R 列）

        // 自研段：有效列真实取值（stage-major 索引穿透）
        expect(f.stageChLevelsAt(13, 3), -42.5);
        // vendor 段 [0]/[1] 也按真实表取（emit_viz 写入后同源）
        expect(f.stageChLevelsAt(5, 1), -7.25);
        // GR 槽（24..29）：任何声道恒 -120（单值语义，即使表里写了别的值）
        f.stageChLevels[24 * 8 + 0] = 99.0;
        expect(f.stageChLevelsAt(24, 0), -120.0);
        expect(f.stageChLevelsAt(25, 5), -120.0);
        expect(f.stageChLevelsAt(29, 7), -120.0);
        // deesser（21，v9 起纳入遥测）：真实取值
        f.stageChLevels[21 * 8 + 2] = -33.0;
        expect(f.stageChLevelsAt(21, 2), -33.0);
        // 22..23 超出遥测窗口（kVizStageTelemetry=22）恒 -120；30..31 亦 -120
        expect(f.stageChLevelsAt(22, 0), -120.0);
        expect(f.stageChLevelsAt(23, 1), -120.0);
        expect(f.stageChLevelsAt(31, 7), -120.0);
        // 越界：-120（诚实降级）
        expect(f.stageChLevelsAt(-1, 0), -120.0);
        expect(f.stageChLevelsAt(32, 0), -120.0);
        expect(f.stageChLevelsAt(0, -1), -120.0);
        expect(f.stageChLevelsAt(0, 8), -120.0);
      } finally {
        malloc.free(p);
      }
    });

    test('stageChLevelsTelemetry 真实方法：长度 22×chCount + stage-major 裁剪', () {
      final p = malloc<VizFrame>();
      try {
        final f = p.ref;
        for (var i = 0; i < 32 * 8; i++) {
          f.stageChLevels[i] = i.toDouble();
        }
        // MC 7.1：chCount=8 → 长度 22×8，全量 stage-major 透传
        f.channelCount = 8;
        var tele = f.stageChLevelsTelemetry();
        expect(tele.length, 22 * 8);
        expect(tele[13 * 8 + 3], (13 * 8 + 3).toDouble());
        // stereo：chCount=2 → 长度 22×2，只保留每行前两列
        f.channelCount = 2;
        tele = f.stageChLevelsTelemetry();
        expect(tele.length, 22 * 2);
        expect(tele[5 * 2 + 0], (5 * 8 + 0).toDouble());
        expect(tele[5 * 2 + 1], (5 * 8 + 1).toDouble());
        // 无帧：chCount=0 → 空表
        f.channelCount = 0;
        expect(f.stageChLevelsTelemetry().length, 0);
        // 越界 clamp：chCount=99 → 8
        f.channelCount = 99;
        expect(f.stageChLevelsTelemetry().length, 22 * 8);
      } finally {
        malloc.free(p);
      }
    });

    test('channelLevelsToList 真实方法：按 channelCount 裁剪', () {
      final p = malloc<VizFrame>();
      try {
        final f = p.ref;
        for (var i = 0; i < 8; i++) {
          f.channelLevels[i] = -6.0 * (i + 1);
        }
        f.channelCount = 6;
        final l = f.channelLevelsToList();
        expect(l.length, 6);
        expect(l[0], -6.0);
        expect(l[5], -36.0);
        f.channelCount = 0;
        expect(f.channelLevelsToList(), isEmpty);
      } finally {
        malloc.free(p);
      }
    });
  });

  group('per-channel 遥测消息规范（VizWire.decode 生产展开）', () {
    // TST2-44：旧版在测试内展开网格再断言等于自身。现穿透生产
    // 解码器 VizWire.decode：线上 stage-major 22×chCount 规范成
    // 定长 22×8，缺列地板值。
    test('chCount=8：22×8 全量 stage-major 透传', () {
      const n = 8;
      final sc = List<double>.generate(22 * n, (i) => -i.toDouble());
      final frame = VizWire.decode(<String, dynamic>{
        'spectrum': List<double>.filled(32, 0.0),
        'l': -6.0,
        'r': -7.0,
        'chCount': n,
        'stageCh': sc,
      })!;
      expect(frame.channelCount, n);
      expect(frame.stageChLevels.length, 22 * 8);
      for (var stage = 0; stage < 22; stage++) {
        for (var c = 0; c < 8; c++) {
          expect(frame.stageChLevels[stage * 8 + c], sc[stage * n + c],
              reason: 'stage $stage ch $c');
        }
      }
    });

    test('chCount=2：只填前两列，其余地板值；短列整块地板值', () {
      final sc = List<double>.generate(22 * 2, (i) => -i.toDouble());
      final frame = VizWire.decode(<String, dynamic>{
        'spectrum': List<double>.filled(32, 0.0),
        'l': -6.0,
        'r': -7.0,
        'chCount': 2,
        'stageCh': sc,
      })!;
      for (var stage = 0; stage < 22; stage++) {
        expect(frame.stageChLevels[stage * 8], sc[stage * 2]);
        expect(frame.stageChLevels[stage * 8 + 1], sc[stage * 2 + 1]);
        for (var c = 2; c < 8; c++) {
          expect(frame.stageChLevels[stage * 8 + c], kVizFloorDb,
              reason: 'stage $stage 未用声道 $c 必须地板值');
        }
      }
      // 线上列短于 21×chCount：整块地板值，不得半填错位。
      final short = VizWire.decode(<String, dynamic>{
        'spectrum': List<double>.filled(32, 0.0),
        'l': -6.0,
        'r': -7.0,
        'chCount': 8,
        'stageCh': <double>[-1.0, -2.0],
      })!;
      expect(
        short.stageChLevels.every((v) => v == kVizFloorDb),
        isTrue,
      );
    });
  });
}
