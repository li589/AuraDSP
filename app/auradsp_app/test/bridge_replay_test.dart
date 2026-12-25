// APP1-14/130/131：桥回放 channels.count 按能力钳制、回放只计
// 真成功、viz/pcm 读数按缓冲容量钳制。
import 'dart:ffi';

import 'package:auradsp_app/engine/bridge_manager.dart';
import 'package:auradsp_app/engine/bridge_plugin_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

class _FakeBridge implements AudioBridgeCommon {
  final List<({String id, double value})> params = [];
  final List<String> strParams = [];
  final Map<String, int> paramRc = {};
  final Map<String, int> strRc = {};
  int bypassRc = 0;

  @override
  BridgePluginFfi get plugin => throw UnimplementedError();
  @override
  Map<String, dynamic>? status() => null;
  @override
  int stop() => 0;
  @override
  int setParam(String id, {required bool isFloat, required double value}) {
    params.add((id: id, value: value));
    return paramRc[id] ?? 0;
  }

  @override
  int setParamStr(String id, String text) {
    strParams.add(id);
    return strRc[id] ?? 0;
  }
  @override
  int setBypass(bool on) => bypassRc;
  @override
  Map<String, dynamic>? vizRead() => null;
  @override
  List<double>? vizChannelPeaks() => null;
  @override
  int pcmRead(Pointer<Float> out, int frames) => 0;
  @override
  int testStart(int kind,
          {Pointer<Float>? pcm, int frames = 0, int ch = 2, int rate = 0}) =>
      0;
  @override
  int testStop() => 0;
  @override
  int? getIntParam(String id) => null;
  @override
  String? getParamStr(String id) => null;
}

void main() {
  test('APP1-14 回放 channels.count 用能力钳制值而非用户原值', () {
    final mgr = BridgeManager();
    final b = _FakeBridge();
    mgr.switchTo('asio', b);
    mgr.replaySession(
      b,
      params: {
        'channels.count': (isFloat: false, value: 8),
        'bass.gain': (isFloat: true, value: 3),
      },
      paramsStr: const {},
      bypass: false,
      capabilityCh: 2,
    );
    expect(b.params.firstWhere((e) => e.id == 'channels.count').value, 2);
    expect(b.params.firstWhere((e) => e.id == 'bass.gain').value, 3);
  });

  test('APP1-131 三桥返回码成功判据各按其语义', () {
    // VB：生效路数 >0 成功，0/负失败；ASIO/VAIO：0 成功，负失败。
    expect(bridgeSetParamOk('vm', 2), isTrue);
    expect(bridgeSetParamOk('vm', 0), isFalse);
    expect(bridgeSetParamOk('vm', -1), isFalse);
    expect(bridgeSetParamOk('asio', 0), isTrue);
    expect(bridgeSetParamOk('asio', -3), isFalse);
    expect(bridgeSetParamOk('vaio', 0), isTrue);
    expect(bridgeSetParamOk('vaio', 1), isFalse);
    // 字符串：VB 路数>0；ASIO/VAIO 0 成功（VAIO 空串清除亦 0）。
    expect(bridgeSetParamStrOk('vm', 1), isTrue);
    expect(bridgeSetParamStrOk('vm', 0), isFalse);
    expect(bridgeSetParamStrOk('asio', 0), isTrue);
    expect(bridgeSetParamStrOk('asio', -4), isFalse);
    expect(bridgeSetParamStrOk('vaio', 0), isTrue);
    expect(bridgeSetParamStrOk('vaio', -2), isFalse);
  });

  test('APP1-130 读数钳到缓冲容量', () {
    expect(clampBridgeReadCount(9, 4), 4);
    expect(clampBridgeReadCount(3, 4), 3);
    expect(clampBridgeReadCount(0, 4), 0);
    expect(clampBridgeReadCount(-2, 4), 0);
    expect(clampBridgeReadCount(100, 0), 0);
  });

  test('APP1-68 setParamStr 派发点的桥回执判读与回放同源', () {
    // isolate 的 setParamStr 处理器把字符串参数同路由给当前桥，回执判读
    // 必须走 bridgeSetParamStrOk。此前写成 `brc <= 0` 记一笔：把 ASIO/VAIO
    // 的成功回执（0）也当异常打日志，读日志的人会以为每次设置都失败。
    final src = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    final start = src.indexOf("case 'setParamStr':");
    expect(start, greaterThanOrEqualTo(0), reason: '找不到 setParamStr 分支');
    final body = src.substring(start, src.indexOf("case '", start + 10));
    expect(body, contains('bridgeSetParamStrOk('));
    expect(body, isNot(contains('brc <= 0')));
  });

  test('APP1-70 桥启动回放跳过 liveprog 字符串，避免同步编译', () {
    final mgr = BridgeManager();
    final b = _FakeBridge();
    mgr.switchTo('asio', b);
    mgr.replaySession(
      b,
      params: const {},
      paramsStr: const {
        'liveprog.code': 'desc:x;',
        'liveprogmc.code': 'desc:x;',
        'eq.curve': '20:0',
      },
      bypass: false,
      skipStringIds: const {'liveprog.code', 'liveprogmc.code'},
    );
    expect(b.strParams, ['eq.curve']);
  });

  test('APP1-70 三桥启动回放跳过 liveprog 并交给编译 worker', () {
    final src = stripSourceComments(
        readRepoSource('lib/engine/audio_isolate.dart'));
    expect(
      RegExp(r'skipStringIds:\s*const\s*\{ParamId\.lpCode,\s*ParamId\.lpMcCode\}')
          .allMatches(src)
          .length,
      3,
      reason: 'VB/ASIO/VAIO 三桥启动回放都必须跳过 liveprog 字符串',
    );
    for (final marker in [
      'void startVbBridge()',
      'void startAsioBridge(',
      'void startVaioBridge(',
    ]) {
      final body = extractBodyAfter(src, marker);
      final unloadIdx = body.indexOf('unloadLocalSlotsWhileBridged()');
      final submitIdx = body.indexOf('submitLiveprogReplayToWorker()');
      expect(unloadIdx, greaterThanOrEqualTo(0), reason: '$marker 缺卸载本地槽');
      expect(submitIdx, greaterThan(unloadIdx),
          reason: '$marker 必须在桥就绪后提交 liveprog 编译');
    }
    final helper = extractBodyAfter(src, 'void submitLiveprogReplayToWorker()');
    expect(helper, contains('LiveprogCompileRequest('));
    expect(helper, contains('bridgeManager.activeId'));
    expect(helper, contains('bridgeManager.generation'));
  });
}
