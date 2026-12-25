// 12-25 复审 M2/M3/M9 回归：控制镜像钳制、HRTF 失败回执、回读 rid 守卫。
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

Map<String, dynamic> _params({int bassEnable = 0}) => {
      'evt': 'params',
      'bassEnable': bassEnable,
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
      'stereoBands': [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8],
      'fvRoomSize': 1.2,
      'fvWidth': 1.0,
      'eqBandsCount': 10,
      'eqFilter': 1,
      'eqInterp': 1,
      'eqQ': 3.2,
      'bassMode': 0,
      'bassIntensity': 0.75,
      'lpParams': [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8],
      'chainOrder': 'tube,comp,bass,eq,reverb,post',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('M2 syncControlMirrors 发送能力钳制后的 channels.count', () {
    final iso = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    final body = extractBodyAfter(iso, 'void syncControlMirrors()');
    expect(body, contains('clampChannelsToCapability(userChCount, capabilityCh)'));
    expect(body, contains('e.key == ParamId.channelsCount'));
    expect(body, contains('effectiveCh.toDouble()'));
  });

  test('M3 HRTF upload/clear 控制 worker 失败必须回错误', () {
    final iso = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    final upload = extractBodyAfter(iso, 'Future<void> handleHrtfUpload(');
    final clear = extractBodyAfter(iso, 'Future<void> handleHrtfClear(');
    expect(upload, contains('if (rc != Status.ok)'));
    expect(upload, contains("'hrtf_upload_failed'"));
    expect(clear, contains('if (rc != Status.ok)'));
    expect(clear, contains("'hrtf_clear_failed'"));
  });

  test('M9 旧 rid 失败回执不得清掉当前回读租约', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.bassOn = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    m.debugSetReadbackLease(pending: true, requestedAt: now, requestId: 5);

    m.handleMessageForTesting({'evt': 'params', 'rid': 4, 'failed': true});
    m.handleMessageForTesting({..._params(bassEnable: 1), 'rid': 4});
    expect(m.bassOn, isFalse,
        reason: '旧 rid=4 的失败回执不得清租约，随后旧成功回包仍须被丢弃');

    m.handleMessageForTesting({..._params(bassEnable: 1), 'rid': 5});
    expect(m.bassOn, isTrue, reason: '当前 rid=5 的回包才采用');
  });
}
