// APP1-05/08/10 回归：params 回读采纳 ddcReady、会话恢复走
// pluginPathExists（VST3 目录 bundle）、挂载成功先解析 status
// 再恢复 A/B（身份必须是新插件）。
import 'dart:io';

import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _params({int ddcReady = 0, int ddcEnable = 0}) => {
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
      'ddcEnable': ddcEnable,
      'ddcReady': ddcReady,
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

  test('APP1-05 params 回读采纳 ddcReady 并自动重开 DDC', () {
    final m = AppModel(testing: true);
    m.ddcOn = true;
    m.ddcReady = false;
    m.sentParamsForTesting.clear();
    m.handleMessageForTesting(_params(ddcReady: 1, ddcEnable: 0));
    expect(m.ddcReady, isTrue);
    final hits = m.sentParamsForTesting
        .where((e) => e['id'] == 'ddc.enable' && e['value'] == 1)
        .toList();
    expect(hits, isNotEmpty,
        reason: '资源就绪且开关为开时必须自动下发 ddc.enable=1');
    // 回读未就绪也要采纳（不残留旧 true）。
    m.handleMessageForTesting(_params(ddcReady: 0, ddcEnable: 0));
    expect(m.ddcReady, isFalse);
  });

  test('APP1-08 pluginPathExists 认目录型 bundle，会话恢复走它', () {
    final dir = Directory.systemTemp.createTempSync('auradsp_vst3_');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(pluginPathExists(dir.path), isTrue);
    expect(pluginPathExists('${dir.path}/nope.vst3'), isFalse);
    final src = File('lib/core/state/state_session.dart').readAsStringSync();
    expect(src.contains('File(item.path).existsSync()'), isFalse);
    expect(src.contains('File(savedPluginPath!).existsSync()'), isFalse);
    expect('pluginPathExists('.allMatches(src).length, greaterThanOrEqualTo(2));
  });

  test('APP1-10 挂载成功先解析 status 再恢复 A/B', () {
    final src =
        File('lib/core/plugins/plugin_manager_events.dart').readAsStringSync();
    final start = src.indexOf('void onPluginSlotLoaded(');
    final end = src.indexOf('void onPluginSlotUnloaded(');
    final body = src.substring(start, end);
    final parseAt = body.indexOf('_parseStatusJsonForSlot(slot, rawStatus)');
    final restoreAt = body.indexOf('_restoreAbAfterLoad(slot)');
    expect(parseAt, greaterThanOrEqualTo(0));
    expect(restoreAt, greaterThan(parseAt),
        reason: 'A/B 恢复读 getSlotPlugin 身份，必须在 status 落槽之后');
  });

  test('回读 rid 不匹配不消费租约，匹配才采用参数', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.bassOn = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    m.debugSetReadbackLease(pending: true, requestedAt: now, requestId: 5);

    m.handleMessageForTesting({..._params(), 'rid': 4});
    expect(m.bassOn, isFalse, reason: '旧请求 rid=4 的回包不得消费当前租约');
    expect(m.componentLatency('comp'), isNotNull);

    m.handleMessageForTesting({..._params(), 'rid': 5});
    expect(m.bassOn, isTrue, reason: '当前 rid=5 的回包才采用');
  });

  test('设备刷新在飞时后到调用共享同一 future', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    final first = m.refreshAudioDevices();
    final second = m.refreshAudioDevices();
    expect(identical(first, second), isTrue,
        reason: '在飞合并必须返回同一 future，等待者不能拿到已完成旧值');
    await first;
  });
}
