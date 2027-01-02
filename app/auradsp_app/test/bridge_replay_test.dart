// APP1-14/130/131：桥回放 channels.count 按能力钳制、回放只计
// 真成功、viz/pcm 读数按缓冲容量钳制。
import 'dart:ffi';
import 'dart:typed_data';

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
  int hrtfLoad(Float32List dirs, Float32List left, Float32List right,
          int count, int taps, int rate) =>
      0;
  @override
  int hrtfClear() => 0;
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
    final body = extractBodyAfter(src, 'Future<void> handleSetParamStr(');
    expect(body, contains('resolveBridgeStringResult('));
    expect(body, isNot(contains('brc <= 0')));
    final mgr = stripSourceComments(
        readRepoSource('lib/engine/bridge_manager.dart'));
    expect(mgr, contains('bridgeSetParamStrOk(bridgeId, bridgeRc)'));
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
      'Future<void> startVbBridge({',
      'Future<void> startAsioBridge(',
      'Future<void> startVaioBridge(',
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

  test('M8 桥模式独立应用：本地失败但桥成功仍算已应用', () {
    final localFailBridgeOk = resolveBridgeStringResult(
      localRc: -1,
      bridgeId: 'vaio',
      bridgeRc: 0,
      bridgeError: null,
    );
    expect(localFailBridgeOk.ok, isTrue);
    expect(localFailBridgeOk.bridgeApplied, isTrue);

    final vmOk = resolveBridgeStringResult(
      localRc: -1,
      bridgeId: 'vm',
      bridgeRc: 2,
      bridgeError: null,
    );
    expect(vmOk.ok, isTrue);
    expect(vmOk.bridgeApplied, isTrue);

    final vmZero = resolveBridgeStringResult(
      localRc: -1,
      bridgeId: 'vm',
      bridgeRc: 0,
      bridgeError: null,
    );
    expect(vmZero.ok, isFalse);
    expect(vmZero.bridgeApplied, isFalse);

    final localOkBridgeFail = resolveBridgeStringResult(
      localRc: 0,
      bridgeId: 'asio',
      bridgeRc: -1,
      bridgeError: null,
    );
    expect(localOkBridgeFail.ok, isTrue);
    expect(localOkBridgeFail.bridgeApplied, isFalse);

    final noBridge = resolveBridgeStringResult(
      localRc: 0,
      bridgeId: null,
      bridgeRc: null,
      bridgeError: null,
    );
    expect(noBridge.ok, isTrue);
    expect(noBridge.bridgeApplied, isFalse);

    final bridgeError = resolveBridgeStringResult(
      localRc: -1,
      bridgeId: 'vaio',
      bridgeRc: null,
      bridgeError: 'boom',
    );
    expect(bridgeError.ok, isFalse);
    expect(bridgeError.bridgeApplied, isFalse);
  });

  test('M8 字符串参数回执显式携带本地/桥结果并按有效结果更新镜像', () {
    final iso = stripSourceComments(
      readRepoSource('lib/engine/audio_isolate.dart'),
    );
    final setStr = extractBodyAfter(iso, 'Future<void> handleSetParamStr(');
    expect(setStr, contains('resolveBridgeStringResult('));
    expect(setStr, contains("'localRc': localRc"));
    expect(setStr, contains("'bridgeApplied': bridgeApplied"));
    expect(setStr, contains('effectiveOk ? Status.ok : localRc'));
    expect(setStr, contains('if (effectiveOk)'));
    expect(setStr, contains('paramStrMirror[id] = text;'));

    final lp = extractBodyAfter(iso, 'void handleLiveprogCompileResult(');
    expect(lp, contains('resolveBridgeStringResult('));
    expect(lp, contains("'localRc': localRc"));
    expect(lp, contains("'bridgeApplied': bridgeApplied"));
    expect(lp, contains('effectiveOk ? Status.ok : localRc'));
    expect(lp, contains('if (effectiveOk)'));
    expect(lp, contains('bridgeApplied &&'));

    final worker = stripSourceComments(
      readRepoSource('lib/engine/isolate/liveprog_compile_worker.dart'),
    );
    expect(worker, contains('bridgeSetParamStrOk(bridgeId, brc)'));
    expect(worker, contains("bridgeStatus = bridge.getIntParam('liveprog.status')"));

    final control = stripSourceComments(
      readRepoSource('lib/engine/isolate/audio_control_worker.dart'),
    );
    expect(control, contains('final bridgeApplied = bridgeId != null &&'));
    expect(control, contains('(rc == Status.ok || bridgeApplied)'));
  });
}
