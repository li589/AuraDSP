// review_12_27_a_fixes_test.dart — RV27 A 区审查修复回归。
// A-01 控制/EEL worker 请求超时放弃与重启、
// A-04 回读 rid 守卫（无 rid 回包不得消费租约）、
// A-05 看门狗 ready 后崩溃退避（稳定窗口内不清零计数）。
import 'dart:isolate';

import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/state/engine_connect_retry.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:auradsp_app/engine/bridge_manager.dart';
import 'package:auradsp_app/engine/isolate/audio_control_ops.dart';
import 'package:auradsp_app/engine/isolate/audio_control_worker.dart';
import 'package:auradsp_app/engine/isolate/liveprog_compile_queue.dart';
import 'package:auradsp_app/engine/isolate/liveprog_compile_worker.dart';
import 'package:flutter_test/flutter_test.dart';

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

  test('RV27-A-03 字符串结果分侧：单侧失败不被合并布尔掩盖', () {
    final localOkBridgeFail = resolveBridgeStringResult(
      localRc: Status.ok,
      bridgeId: 'vaio',
      bridgeRc: -1,
      bridgeError: null,
    );
    expect(localOkBridgeFail.ok, isTrue, reason: 'M8 任一侧成功即已应用');
    expect(localOkBridgeFail.localOk, isTrue);
    expect(localOkBridgeFail.bridgeFailed, isTrue, reason: '桥侧失败必须分侧暴露');

    final localFailBridgeOk = resolveBridgeStringResult(
      localRc: -1,
      bridgeId: 'vaio',
      bridgeRc: 0,
      bridgeError: null,
    );
    expect(localFailBridgeOk.ok, isTrue);
    expect(localFailBridgeOk.localOk, isFalse, reason: '本地失败必须分侧暴露（退桥重放依据）');
    expect(localFailBridgeOk.bridgeFailed, isFalse);

    final vmNoClient = resolveBridgeStringResult(
      localRc: Status.ok,
      bridgeId: 'vm',
      bridgeRc: 0,
      bridgeError: null,
    );
    expect(vmNoClient.bridgeFailed, isFalse,
        reason: 'VB rc=0 是无客户端待机常态，不算桥失败不提示');

    final noBridge = resolveBridgeStringResult(
      localRc: Status.ok,
      bridgeId: null,
      bridgeRc: null,
      bridgeError: null,
    );
    expect(noBridge.bridgeFailed, isFalse, reason: '未请求桥不算桥失败');
  });

  test('RV27-A-03 状态层对单侧失败分侧提示', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.handleMessageForTesting({
      'evt': 'paramResult',
      'id': 'liveprog.code',
      'value': 'len=10',
      'rc': 0,
      'msg': null,
      'localOk': true,
      'bridgeFailed': true,
      'tookMs': 1,
    });
    expect(m.hasPendingNotice, isTrue, reason: '桥侧失败必须提示');
    final bridgeNotice = m.takeNotice();
    expect(bridgeNotice!.text, contains('liveprog.code'));

    m.handleMessageForTesting({
      'evt': 'paramResult',
      'id': 'arbmag.string',
      'value': 'len=5',
      'rc': 0,
      'msg': null,
      'localOk': false,
      'bridgeFailed': false,
      'tookMs': 1,
    });
    expect(m.hasPendingNotice, isTrue, reason: '本地侧失败必须提示');
    expect(m.takeNotice()!.text, contains('arbmag.string'));

    // 两侧都成功：不提示。
    m.handleMessageForTesting({
      'evt': 'paramResult',
      'id': 'eq.curve',
      'value': 'len=5',
      'rc': 0,
      'msg': null,
      'localOk': true,
      'bridgeFailed': false,
      'tookMs': 1,
    });
    expect(m.hasPendingNotice, isFalse);

    // 桥补发最终失败事件：提示（同因抑制与 paramResult 共用键，
    // 此处换 id 避开窗口）。
    m.handleMessageForTesting({
      'evt': 'paramPartialFailure',
      'id': 'conv.irPath',
      'side': 'bridge',
    });
    expect(m.hasPendingNotice, isTrue);
    expect(m.takeNotice()!.text, contains('conv.irPath'));
  });

  test('RV27-A-09 编辑器自动应用在途标记超时自愈重发', () async {
    final sent = <Map<String, dynamic>>[];
    final pm = PluginManager(commandSender: sent.add);
    addTearDown(pm.dispose);
    pm.editorAutoApplyInFlightTimeoutMs = 100;
    pm.setApoShadow(true);
    pm.onPluginSlotEditorResult(0, 'show', true);
    pm.setEditorAutoApply(true, slot: 0);
    sent.clear();

    int harvests() => sent.where((c) => c['cmd'] == 'apoHarvestState').length;
    // 首轮下发后回执永不回（模拟丢失）：超时前不重复下发，
    // 超时后必须自愈重发，不得永久停发。
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(harvests(), 1);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(harvests(), greaterThanOrEqualTo(2), reason: '在途超时后自动应用必须恢复下发');
  });

  test('RV27-A-04 无 rid 回包不得消费回读租约或放行过期快照', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.bassOn = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    m.debugSetReadbackLease(pending: true, requestedAt: now, requestId: 5);

    // 无 rid 的失败回执：不得清租约。
    m.handleMessageForTesting({'evt': 'params', 'failed': true});
    // 无 rid 的成功回包（仓内多处 getParams 不带 rid）：pending 期间
    // 必须忽略，不得消费租约、不得采纳快照。
    m.handleMessageForTesting(_params(bassEnable: 1));
    expect(m.bassOn, isFalse, reason: '无 rid 回包在租约 pending 期间必须被忽略');

    // 真正的 rid 回包仍可消费租约并采纳。
    m.handleMessageForTesting({..._params(bassEnable: 1), 'rid': 5});
    expect(m.bassOn, isTrue, reason: '当前 rid=5 的回包才采用');
  });

  test('RV27-A-06 syncMirrors 旧快照不得回滚在途 setParam 新值', () {
    // worker 已应用 seq=5 的 setParam（新值 9），音频侧快照拍于
    // ack 之前（baseSeq=4，旧值 1）：合并后必须保留新值。
    final paramMirror = <String, ({bool isFloat, double value})>{
      'comp.enable': (isFloat: false, value: 9.0),
      'only.in.worker': (isFloat: true, value: 3.0),
    };
    final paramSeq = <String, int>{'comp.enable': 5, 'only.in.worker': 5};
    final strMirror = <String, String>{'liveprog.code': 'new'};
    final strSeq = <String, int>{'liveprog.code': 5};
    applyMirrorSync(
      paramMirror: paramMirror,
      paramSeq: paramSeq,
      strMirror: strMirror,
      strSeq: strSeq,
      params: {
        'comp.enable': {'isFloat': false, 'value': 1.0},
        'eq.enable': {'isFloat': false, 'value': 1.0},
      },
      strs: {'liveprog.code': 'old', 'arbmag.string': 'x'},
      baseSeq: 4,
    );
    expect(paramMirror['comp.enable']!.value, 9.0, reason: '在途新值不得被旧快照回滚');
    expect(
      paramMirror['only.in.worker']!.value,
      3.0,
      reason: '快照缺失键保留（合并而非整表替换）',
    );
    expect(paramMirror['eq.enable']!.value, 1.0, reason: '未被在途改写的键正常应用');
    expect(strMirror['liveprog.code'], 'new');
    expect(strMirror['arbmag.string'], 'x');

    // 快照 baseSeq 追平后（ack 已回、镜像已更新）正常应用新快照。
    applyMirrorSync(
      paramMirror: paramMirror,
      paramSeq: paramSeq,
      strMirror: strMirror,
      strSeq: strSeq,
      params: {
        'comp.enable': {'isFloat': false, 'value': 2.0},
      },
      strs: const <String, String>{},
      baseSeq: 6,
    );
    expect(paramMirror['comp.enable']!.value, 2.0);
    expect(paramSeq['comp.enable'], 6);
  });

  test('RV27-A-05 ready 后稳定窗口内崩溃不清零退避计数', () {
    final retry = EngineConnectRetry();
    final t0 = DateTime(2026, 12, 27, 2);

    // 首轮：ready 后 1 s 崩溃 → 计数 1（2 s 退避）。
    retry.noteReady(t0);
    retry.noteExitAfterReady(t0.add(const Duration(seconds: 1)));
    expect(retry.nextDelay(), const Duration(seconds: 2));

    // 第二轮同样 ready 后很快崩溃 → 计数继续累积，不被 ready 清零。
    retry.noteReady(t0.add(const Duration(seconds: 3)));
    retry.noteExitAfterReady(t0.add(const Duration(seconds: 4)));
    expect(retry.nextDelay(), const Duration(seconds: 4));

    retry.noteReady(t0.add(const Duration(seconds: 8)));
    retry.noteExitAfterReady(t0.add(const Duration(seconds: 9)));
    expect(retry.nextDelay(), const Duration(seconds: 8));

    // 第四轮 ready 后再崩 → 退避耗尽，进 fatal，不再无限重启。
    retry.noteReady(t0.add(const Duration(seconds: 17)));
    retry.noteExitAfterReady(t0.add(const Duration(seconds: 18)));
    expect(retry.exhausted, isTrue);
    expect(retry.nextDelay(), isNull);
  });

  test('RV27-A-01 控制 worker 请求超时放弃并在下次请求重启', () async {
    final worker = AudioControlWorker(
      enginePath: '',
      handleAddress: 0,
      requestTimeout: const Duration(milliseconds: 50),
    );
    final workerPort = ReceivePort();
    SendPort? replyPort;
    var starts = 0;
    worker.debugStart = (reply) async {
      starts++;
      replyPort = reply;
      return workerPort.sendPort;
    };
    worker.debugDropRequestsForTest = true;
    final timedOut = await worker.setParam(
      id: 'gate.maxIrSeconds',
      isFloat: true,
      value: 2.0,
    );
    expect(timedOut['rc'], Status.eState);
    expect(timedOut['msg'], contains('timeout'));
    expect(starts, 1);

    worker.debugDropRequestsForTest = false;
    workerPort.listen((raw) {
      if (raw is! Map) return;
      final m = Map<String, dynamic>.from(raw);
      final reqId = m['reqId'];
      if (reqId is! int) return;
      replyPort?.send({'reqId': reqId, 'rc': Status.ok, 'tookMs': 0});
    });
    final restarted = await worker.setParam(
      id: 'gate.maxIrSeconds',
      isFloat: true,
      value: 3.0,
    );
    expect(restarted['rc'], Status.ok);
    expect(starts, 2, reason: '超时放弃后下一次请求必须重启 worker');
    await worker.close();
    workerPort.close();
  });

  test('RV27-A-01 EEL 编译 worker 请求超时放弃并在下次请求重启', () async {
    final worker = LiveprogCompileWorker(
      enginePath: '',
      handleAddress: 0,
      requestTimeout: const Duration(milliseconds: 50),
    );
    final workerPort = ReceivePort();
    SendPort? replyPort;
    var starts = 0;
    worker.debugStart = (reply) async {
      starts++;
      replyPort = reply;
      return workerPort.sendPort;
    };
    worker.debugDropRequestsForTest = true;
    final timedOut = await worker.compile(
      const LiveprogCompileRequest(id: 'liveprog.code', text: '@init\n'),
    );
    expect(timedOut['rc'], Status.eState);
    expect(timedOut['msg'], contains('timeout'));
    expect(starts, 1);

    worker.debugDropRequestsForTest = false;
    workerPort.listen((raw) {
      if (raw is! Map) return;
      final m = Map<String, dynamic>.from(raw);
      final reqId = m['reqId'];
      if (reqId is! int) return;
      replyPort?.send({'reqId': reqId, 'rc': Status.ok, 'tookMs': 0});
    });
    final restarted = await worker.compile(
      const LiveprogCompileRequest(id: 'liveprog.code', text: '@init\n'),
    );
    expect(restarted['rc'], Status.ok);
    expect(starts, 2, reason: '超时放弃后下一次请求必须重启 worker');
    await worker.close();
    workerPort.close();
  });

  test('RV27-A-05 稳定运行满窗口后崩溃重新计数', () {
    final retry = EngineConnectRetry();
    final t0 = DateTime(2026, 12, 27, 2);
    // 先消耗一次退避（ready 前失败）。
    expect(retry.nextDelay(), const Duration(seconds: 2));
    retry.noteReady(t0);
    retry.noteExitAfterReady(
      t0.add(EngineConnectRetry.stableWindow + const Duration(seconds: 1)),
    );
    expect(retry.attempts, 0, reason: '稳定满窗口后崩溃是新故障链，计数清零');
    expect(retry.nextDelay(), const Duration(seconds: 2));
  });
}
