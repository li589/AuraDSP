// param_readback_comp_test.dart — 多段压限回读契约（审查 2026-12-18 M-5）。
//
// 背景：audio_isolate 每次 params 回读都会带上 compMultiband 与 7 段 × 7 参数，
// 但 _onParams 此前一个都不消费；引擎拒绝/钳位后的真值永远停在模型乐观值。
// 这里直接走生产分发（handleMessageForTesting → _onMessage → _onParams）。
import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/core/state.dart';

// _onParams 开头有一批无条件强转字段（缺字段会抛异常并被分发层吞掉，
// 表现为“什么都没采纳”）。沿用 app1_ddc_plugin_restore_test 的基线载荷，
// 只在此基础上叠加本用例要验证的多段压缩键。
Map<String, dynamic> _baseline() => <String, dynamic>{
      'evt': 'params',
      'bassEnable': 1,
      'bassGain': 6.0,
      'reverbPreset': 0,
      'stereoMix': 0.5,
      'eqEnable': 1,
      'postGain': -2.0,
      'limiterEnable': 1,
      'channelsMode': 0,
      'lpEnable': 0,
      'lpStatus': 0,
      'convEnable': 0,
      'convReady': 0,
      'convFrames': 0,
      'convChannels': 0,
      'convSrcRate': 0,
      'convPeak': 0.0,
      'tubeEnable': 1,
      'xfeedEnable': 1,
      'stereoBandUsed': 1,
      'convMix': 1.0,
      'ddcEnable': 0,
      'ddcReady': 0,
      'shelfEnable': 1,
      'shelfFreq': 120.0,
      'shelfGain': 3.0,
      'bassmonoEnable': 1,
      'bassmonoFreq': 150.0,
      'haasEnable': 1,
      'haasDelay': 15.0,
      'haasMix': 0.8,
      'haasSide': 1,
      'inputGain': 2.5,
      'inputBalanceL': 0.9,
      'inputBalanceR': 0.85,
      'tubeGain': 8.0,
      'stereoEnable': 1,
      'stereoBands': <double>[0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8],
      'fvRoomSize': 1.2,
      'fvWidth': 1.0,
      'eqBandsCount': 10,
      'eqFilter': 1,
      'eqInterp': 1,
      'eqQ': 3.2,
      'bassMode': 0,
      'bassIntensity': 0.75,
      'lpParams': <double>[0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8],
      'chainOrder': 'tube,comp,bass,eq,reverb,post',
    };

void main() {
  test('多段压限 9 键回读：采纳 + 按 setter 同区间 clamp', () {
    final m = AppModel(testing: true);
    m.handleMessageForTesting(<String, dynamic>{
      ..._baseline(),
      'compMultiband': 1,
      'compBandThresholds': <double>[-30, 3, -18, -18, -18, -18, -99],
      'compBandRatios': <double>[8, 0, 4, 4, 4, 4, 40],
      'compBandKnees': <double>[6, -2, 0, 0, 0, 0, 99],
      'compBandAttacks': <double>[0.05, 0.0001, 0.14, 0.14, 0.14, 0.14, 0.9],
      'compBandReleases': <double>[0.2, 0.001, 0.14, 0.14, 0.14, 0.14, 0.9],
      'compBandEnables': <bool>[true, false, true, true, true, true, true],
      'compBandSolos': <bool>[false, true, false, false, false, false, false],
      'compBandMutes': <bool>[false, false, true, false, false, false, false],
    });

    expect(m.compMultiband, isTrue);

    expect(m.compBandThresholds[0], -30.0);
    expect(m.compBandThresholds[1], 0.0); // +3 → clamp 0
    expect(m.compBandThresholds[6], -48.0); // -99 → clamp -48

    expect(m.compBandRatios[0], 8.0);
    expect(m.compBandRatios[1], 1.0); // 0 → clamp 1
    expect(m.compBandRatios[6], 20.0); // 40 → clamp 20

    expect(m.compBandKnees[0], 6.0);
    expect(m.compBandKnees[1], 0.0); // -2 → clamp 0
    expect(m.compBandKnees[6], 18.0); // 99 → clamp 18

    expect(m.compBandAttacks[0], 0.05);
    expect(m.compBandAttacks[1], 0.001);
    expect(m.compBandAttacks[6], 0.5);

    expect(m.compBandReleases[0], 0.2);
    expect(m.compBandReleases[1], 0.02);
    expect(m.compBandReleases[6], 0.5);

    expect(m.compBandEnables[0], isTrue);
    expect(m.compBandEnables[1], isFalse);
    expect(m.compBandSolos[1], isTrue);
    expect(m.compBandMutes[2], isTrue);
  });

  test('bool 组也接受 0/1 数值回读', () {
    final m = AppModel(testing: true);
    m.handleMessageForTesting(<String, dynamic>{
      ..._baseline(),
      'compMultiband': 0,
      'compBandEnables': <int>[0, 1, 1, 0, 1, 1, 1],
      'compBandSolos': <int>[0, 0, 0, 0, 0, 0, 1],
      'compBandMutes': <int>[1, 0, 0, 0, 0, 0, 0],
    });

    expect(m.compMultiband, isFalse);
    expect(m.compBandEnables[0], isFalse);
    expect(m.compBandEnables[1], isTrue);
    expect(m.compBandEnables[3], isFalse);
    expect(m.compBandSolos[6], isTrue);
    expect(m.compBandMutes[0], isTrue);
  });

  test('回读缺该组键时不改动现有字段', () {
    final m = AppModel(testing: true);
    m.handleMessageForTesting(_baseline());

    expect(m.compMultiband, isFalse);
    expect(m.compBandThresholds[0], -18.0);
    expect(m.compBandRatios[0], 4.0);
    expect(m.compBandKnees[0], 0.0);
    expect(m.compBandAttacks[0], 0.14);
    expect(m.compBandReleases[0], 0.14);
    expect(m.compBandEnables[0], isTrue);
    expect(m.compBandSolos[0], isFalse);
    expect(m.compBandMutes[0], isFalse);
  });
}
