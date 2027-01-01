// VizHub / VizWire / VizChannelView 契约测试。
//
// 这一层是四套后端（进程内泵 / ASIO / APO / VB 桥）唯一的可视化数据契约，
// 任何形状漂移都会表现为"某个后端电平不显示"。测试只钉契约，不钉引擎算法：
//   · 缺列/短列/非法值必须归一化到地板值，绝不抛、绝不越界；
//   · clear() 必须回到文档化地板值（看门狗与切换清屏共用它）；
//   · 声道标签必须按 WAVEFORMATEX 序（4ch = Quad，6/8ch 才是 C/LFE）。
import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/engine/auradsp_ffi.dart'
    show kEngineStageCount, kVizChannelMax, kVizStageTelemetry;
import 'package:auradsp_app/engine/viz/viz_hub.dart';

/// 一帧最小合法线上数据。
Map<String, dynamic> minimalWire() => <String, dynamic>{
      'spectrum': List<double>.filled(kVizBands, 0.5),
      'l': -12.0,
      'r': -18.0,
    };

void main() {
  group('VizWire', () {
    test('decodes a minimal frame with documented floors', () {
      final f = VizWire.decode(minimalWire())!;
      expect(f.levelL, -12.0);
      expect(f.levelR, -18.0);
      expect(f.spectrum.length, kVizBands);
      expect(f.channelCount, 0);
      expect(f.channelLevels.length, kVizChannelMax);
      expect(f.channelLevels.every((v) => v == kVizFloorDb), isTrue);
      expect(f.stageChLevels.length, kVizStageTelemetry * kVizChannelMax);
      expect(f.stageChLevels.every((v) => v == kVizFloorDb), isTrue);
    });

    test('rejects a frame without spectrum or L/R', () {
      expect(VizWire.decode(<String, dynamic>{'l': -10.0, 'r': -10.0}), isNull);
      expect(
        VizWire.decode(<String, dynamic>{
          'spectrum': List<double>.filled(kVizBands, 0.1),
          'l': -10.0,
        }),
        isNull,
      );
    });

    test('pads short spectrum and clamps out-of-range values', () {
      final f = VizWire.decode(<String, dynamic>{
        'spectrum': <num>[2.0, -1.0, 0.25],
        'l': -1e9,
        'r': 5.0,
      })!;
      expect(f.spectrum.length, kVizBands);
      expect(f.spectrum[0], 1.0, reason: '上溢钳到 1');
      expect(f.spectrum[1], 0.0, reason: '下溢钳到 0');
      expect(f.spectrum[2], closeTo(0.25, 1e-9));
      expect(f.spectrum[3], 0.0, reason: '缺列补 0');
      // 电平只做数值保留，不钳制（表头/看门狗需要真值判断越界）。
      expect(f.levelL, -1e9);
      expect(f.levelR, 5.0);
    });

    test('normalizes stageCh from 6 channels into the fixed 8-wide grid', () {
      final raw = List<double>.filled(kVizStageTelemetry * 6, -30.0);
      // stage 3 / ch 5 放一个可识别值。
      raw[3 * 6 + 5] = -6.0;
      final f = VizWire.decode(<String, dynamic>{
        'spectrum': List<double>.filled(kVizBands, 0.0),
        'l': -40.0,
        'r': -40.0,
        'chCount': 6,
        'chLevels': List<double>.filled(6, -20.0),
        'stageCh': raw,
      })!;
      expect(f.channelCount, 6);
      expect(f.stageChLevels[3 * kVizChannelMax + 5], -6.0);
      expect(f.stageChLevels[3 * kVizChannelMax + 6], kVizFloorDb);
      expect(f.stageChLevels[0], -30.0);
    });

    test('ignores a truncated stageCh instead of half-filling it', () {
      final f = VizWire.decode(<String, dynamic>{
        'spectrum': List<double>.filled(kVizBands, 0.0),
        'l': -40.0,
        'r': -40.0,
        'chCount': 8,
        'stageCh': List<double>.filled(10, -10.0),
      })!;
      expect(
        f.stageChLevels.every((v) => v == kVizFloorDb),
        isTrue,
        reason: '列数不足的网格整体丢弃，避免读出跨 stage 错位数据',
      );
    });
  });

  group('VizHub', () {
    test('sanitizes unfilled per-band GR slots to zero', () {
      final hub = VizHub();
      addTearDown(hub.dispose);
      final stageL = List<double>.filled(kEngineStageCount, -100.0);
      final stageR = List<double>.filled(kEngineStageCount, -100.0);
      stageL[22] = 2.0;
      stageR[30] = 1.5;
      final frame = VizWire.decode(<String, dynamic>{
        'spectrum': List<double>.filled(kVizBands, 0.2),
        'l': -9.0,
        'r': -11.0,
        'stageL': stageL,
        'stageR': stageR,
        'chCount': 2,
        'chLevels': <double>[-10.0, -11.0],
      })!;
      hub.publish(frame);
      expect(hub.grCompBands.value, [2.0, 0.0, 0.0, 0.0, 0.0, 1.5, 0.0]);
    });

    test('publishes every surface and derives GR from stageL 24..29', () {
      final hub = VizHub();
      addTearDown(hub.dispose);
      final stageL = List<double>.filled(kEngineStageCount, -100.0);
      stageL[24] = -1.5;
      stageL[25] = -2.5;
      stageL[26] = -3.5;
      stageL[27] = -4.5;
      stageL[28] = -5.5;
      stageL[29] = -6.5;
      final frame = VizWire.decode(<String, dynamic>{
        'spectrum': List<double>.filled(kVizBands, 0.4),
        'l': -9.0,
        'r': -11.0,
        'stageL': stageL,
        'stageR': stageL,
        'chCount': 4,
        'chLevels': <double>[-10.0, -11.0, -12.0, -13.0],
      })!;
      hub.publish(frame);

      expect(hub.spectrum.value.length, kVizBands);
      expect(hub.levelL.value, -9.0);
      expect(hub.levelR.value, -11.0);
      expect(hub.grLimiter.value, -1.5);
      expect(hub.grComp.value, -2.5);
      expect(hub.grGate.value, -3.5);
      expect(hub.grDyneqLow.value, -4.5);
      expect(hub.grDyneqMid.value, -5.5);
      expect(hub.grDyneqHigh.value, -6.5);
      expect(hub.channelCount.value, 4);
      expect(hub.channels.count, 4);
      expect(hub.channels.labels, <String>['FL', 'FR', 'BL', 'BR']);
      expect(hub.channels.merged, isFalse);
      expect(hub.channel(2), -12.0);
    });

    test('missing GR slots zero the meters instead of reading the floor', () {
      final hub = VizHub();
      addTearDown(hub.dispose);
      hub.publish(
        VizWire.decode(<String, dynamic>{
          'spectrum': List<double>.filled(kVizBands, 0.2),
          'l': -20.0,
          'r': -20.0,
        })!,
      );
      expect(hub.grComp.value, 0.0);
      expect(hub.grLimiter.value, 0.0);
      expect(hub.grGate.value, 0.0);
    });

    test('grCompBands 值逐项相等时不通知（APP-37，批 D17）', () {
      final hub = VizHub();
      addTearDown(hub.dispose);
      final stageL = List<double>.filled(kEngineStageCount, -100.0);
      final stageR = List<double>.filled(kEngineStageCount, -100.0);
      stageL[22] = 2.0;
      VizFrame frame() => VizWire.decode(<String, dynamic>{
            'spectrum': List<double>.filled(kVizBands, 0.2),
            'l': -9.0,
            'r': -11.0,
            'stageL': List<double>.of(stageL),
            'stageR': stageR,
            'chCount': 2,
            'chLevels': <double>[-10.0, -11.0],
          })!;
      var notifications = 0;
      hub.grCompBands.addListener(() => notifications++);

      hub.publish(frame());
      expect(hub.grCompBands.value, [2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
      expect(notifications, 1, reason: '首帧从默认值变成 2 dB，要通知一次');

      for (var i = 0; i < 20; i++) {
        hub.publish(frame());
      }
      expect(notifications, 1,
          reason: '此前每帧 new List 恒通知：未压缩时压缩表也每帧重建');

      stageL[22] = 3.0;
      hub.publish(frame());
      expect(notifications, 2, reason: '值真的变了照常通知');
      expect(hub.grCompBands.value.first, 3.0);
    });

    test('display override keeps the stream width while merging buses', () {
      final hub = VizHub();
      addTearDown(hub.dispose);
      final frame = VizWire.decode(<String, dynamic>{
        'spectrum': List<double>.filled(kVizBands, 0.0),
        'l': -30.0,
        'r': -30.0,
        'chCount': 2,
        'chLevels': <double>[-30.0, -31.0],
      })!;
      hub.publish(frame, displayChannelCount: 6, mergedChannels: true);
      expect(hub.channelCount.value, 6, reason: '显示宽按生效宽，不跟流真值');
      expect(hub.channels.labels.length, 6);
      expect(hub.channels.merged, isTrue);
      expect(hub.channels.levels[1], -31.0);
    });

    test('clear restores every documented floor value', () {
      final hub = VizHub();
      addTearDown(hub.dispose);
      hub.publish(
        VizWire.decode(<String, dynamic>{
          'spectrum': List<double>.filled(kVizBands, 0.9),
          'l': -1.0,
          'r': -1.0,
          'chCount': 8,
          'chLevels': List<double>.filled(8, -1.0),
        })!,
      );
      hub.clear();
      expect(hub.frame, isNull);
      expect(hub.channels.count, 0);
      expect(hub.levelL.value, -90.0);
      expect(hub.levelR.value, -90.0);
      expect(hub.spectrum.value.every((v) => v == 0.0), isTrue);
      expect(hub.grComp.value, 0.0);
      expect(hub.channelCount.value, 0);
      expect(
        hub.channelLevels.value.every((v) => v == kVizFloorDb),
        isTrue,
      );
      expect(
        hub.stageChLevels.value.length,
        kVizStageTelemetry * kVizChannelMax,
      );
      expect(
        hub.stageLevelsFloorOk(),
        isTrue,
        reason: 'stage 电平清屏回 -90（旧 _clearVizState 口径）',
      );
    });

    test('stageChannel and channel are bounds-safe', () {
      final hub = VizHub();
      addTearDown(hub.dispose);
      expect(hub.stageChannel(-1, 0), kVizFloorDb);
      expect(hub.stageChannel(0, 99), kVizFloorDb);
      expect(hub.channel(99), kVizFloorDb);
    });

    test('dbFromPeak matches the engine -120 floor', () {
      expect(VizHub.dbFromPeak(0.0), kVizFloorDb);
      expect(VizHub.dbFromPeak(1e-9), kVizFloorDb);
      expect(VizHub.dbFromPeak(1.0), closeTo(0.0, 1e-6));
      expect(VizHub.dbFromPeak(0.5), closeTo(-6.0206, 0.001));
    });
  });

  group('VizChannelView', () {
    test('labels follow WAVEFORMATEX order', () {
      expect(VizChannelView.labelsFor(0), isEmpty);
      expect(VizChannelView.labelsFor(2), <String>['L', 'R']);
      expect(VizChannelView.labelsFor(2, stereoAsFront: true),
          <String>['FL', 'FR']);
      expect(VizChannelView.labelsFor(4), <String>['FL', 'FR', 'BL', 'BR']);
      expect(VizChannelView.labelsFor(6),
          <String>['FL', 'FR', 'C', 'LFE', 'SL', 'SR']);
      expect(VizChannelView.labelsFor(8),
          <String>['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR']);
    });

    test('isMultichannel starts above stereo', () {
      expect(
        VizChannelView.fromFrame(null, overrideCount: 2).isMultichannel,
        isFalse,
      );
      expect(
        VizChannelView.fromFrame(null, overrideCount: 4).isMultichannel,
        isTrue,
      );
    });

    test('8ch engine levels remap to 4.0 FL/FR/BL/BR (not C/LFE)', () {
      final out = VizChannelView.remapChannelLevels(
        <double>[-1.0, -2.0, -3.0, -4.0, -5.0, -6.0, -7.0, -8.0],
        8,
        4,
      );
      expect(out.take(4).toList(), <double>[-1.0, -2.0, -7.0, -8.0]);
      expect(out.skip(4).every((v) => v == kVizFloorDb), isTrue);
    });

    test('4ch engine levels scatter into 8ch BL/BR slots', () {
      final out = VizChannelView.remapChannelLevels(
        <double>[-1.0, -2.0, -7.0, -8.0],
        4,
        8,
      );
      expect(out.take(8).toList(), <double>[
        -1.0,
        -2.0,
        kVizFloorDb,
        kVizFloorDb,
        kVizFloorDb,
        kVizFloorDb,
        -7.0,
        -8.0,
      ]);
    });

    test('6ch ↔ 4ch maps surround pair onto the other pair', () {
      final to4 = VizChannelView.remapChannelLevels(
        <double>[-1.0, -2.0, -3.0, -4.0, -5.0, -6.0],
        6,
        4,
      );
      expect(to4.take(4).toList(), <double>[-1.0, -2.0, -5.0, -6.0]);
      final to6 = VizChannelView.remapChannelLevels(
        <double>[-1.0, -2.0, -7.0, -8.0],
        4,
        6,
      );
      expect(to6.take(6).toList(), <double>[-1.0, -2.0, kVizFloorDb,
        kVizFloorDb, -7.0, -8.0]);
    });

    test('VizHub publish aligns levels and view to display width', () {
      final hub = VizHub();
      addTearDown(hub.dispose);
      final frame = VizWire.decode(<String, dynamic>{
        'spectrum': List<double>.filled(kVizBands, 0.0),
        'l': -30.0,
        'r': -30.0,
        'chCount': 8,
        'chLevels': <double>[-1.0, -2.0, -3.0, -4.0, -5.0, -6.0, -7.0, -8.0],
      })!;
      hub.publish(frame, displayChannelCount: 4);
      expect(hub.channelCount.value, 4);
      expect(hub.channels.labels, <String>['FL', 'FR', 'BL', 'BR']);
      expect(hub.channelLevels.value.take(4).toList(),
          <double>[-1.0, -2.0, -7.0, -8.0]);
      expect(hub.channels.levels.take(4).toList(),
          <double>[-1.0, -2.0, -7.0, -8.0]);
    });
  });
}

/// 测试期辅助：确认 stage 电平整体回到 -90 地板。
extension on VizHub {
  bool stageLevelsFloorOk() =>
      stageL.value.every((v) => v == -90.0) &&
      stageR.value.every((v) => v == -90.0);
}
