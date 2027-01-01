// Root 经典模式（B5c）电源语义与端口契约测试。
//
// 只测 Dart 侧；AudioEffect attach 的真实验证在 ACE6T 真机。
// 钉住四件容易回归的事：
//   1. 前置不满足（root/模块缺失）不许白调 attach；
//   2. attach 成功 → powerOn 亮、旁路放开；关闭 → detach + 旁路收回；
//   3. attach 失败按短码提示，不留"开关亮着却没处理"的假象；
//   4. 模式切走 Root → 自动释放效果（不留系统级处理悬挂）。
import 'dart:async';
import 'dart:typed_data';

import 'package:auradsp_app/core/android_processing_mode.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/viz/viz_hub.dart';
import 'package:auradsp_app/platform/port/root_effect.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRootEffect implements RootEffectPort {
  _FakeRootEffect({this.result = const RootEffectAttachResult.ok()});

  RootEffectAttachResult result;
  int attachCalls = 0;
  int detachCalls = 0;
  int lastSession = -1;
  final List<int> attachSessions = [];
  final List<int> detachedSessions = [];
  List<RootSessionInfo>? sessionList = const [];
  final List<bool> enabledCalls = [];
  final List<MapEntry<String, List<int>>> paramCalls = [];

  @override
  bool get supported => true;

  @override
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0}) async {
    attachCalls++;
    lastSession = session;
    attachSessions.add(session);
    return result;
  }

  @override
  Future<void> detach() async {
    detachCalls++;
  }

  @override
  Future<bool> detachSession(int session) async {
    detachedSessions.add(session);
    return true;
  }

  @override
  Future<List<RootSessionInfo>?> sessions() async => sessionList;

  @override
  Future<bool> setEnabled(bool enabled) async {
    enabledCalls.add(enabled);
    return true;
  }

  @override
  Future<bool> setParam(String id, List<int> value) async {
    paramCalls.add(MapEntry(id, value));
    return true;
  }

  @override
  Future<Uint8List?> getParam(String id, int capacity) async => null;

  @override
  Future<RootEffectStatus> status() async => RootEffectStatus.idle;

  bool watcherStartOk = true;
  bool watcherStarted = false;
  List<int> watcherUids = const [];
  int stopWatcherCalls = 0;
  int updateUidsCalls = 0;
  RootEnhancedStatus? enhancedStatus;

  @override
  Future<bool> startWatcher(List<int> uids) async {
    watcherStarted = watcherStartOk;
    if (watcherStartOk) watcherUids = List.of(uids);
    return watcherStartOk;
  }

  @override
  Future<void> updateWatcherUids(List<int> uids) async {
    updateUidsCalls++;
    watcherUids = List.of(uids);
  }

  @override
  Future<void> stopWatcher() async {
    stopWatcherCalls++;
    watcherStarted = false;
  }

  @override
  Future<RootEnhancedStatus?> watcherStatus() async => enhancedStatus;
}

class _DeferredWatcherRootEffect extends _FakeRootEffect {
  final List<Completer<RootEnhancedStatus?>> pending = [];

  @override
  Future<RootEnhancedStatus?> watcherStatus() {
    final c = Completer<RootEnhancedStatus?>();
    pending.add(c);
    return c.future;
  }
}

AppModel _model(_FakeRootEffect root) {
  final model = AppModel(testing: true, rootEffect: root);
  // 直接置字段绕过平台归一（host 是 windows，Android id 会被折回）。
  model.audioMode = 'root';
  model.config.modeCategory = 'platform';
  return model;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('前置就绪 → attach(session 0)，powerOn 亮；再点 → detach 恢复', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);

    await model.togglePower();
    expect(root.attachCalls, 1);
    expect(root.lastSession, 0);
    expect(model.rootEffectAttached, isTrue);
    expect(model.powerOn, isTrue);

    await model.togglePower();
    expect(root.detachCalls, 1);
    expect(model.rootEffectAttached, isFalse);
    expect(model.powerOn, isFalse);
  });

  test('root 缺失 → 不调 attach，如实提示', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.androidModeProbe = const ModeProbeResult(); // 全不可用

    await model.togglePower();
    expect(root.attachCalls, 0);
    expect(model.rootEffectAttached, isFalse);
    expect(model.powerOn, isFalse);
    expect(model.takeNotice(), isNotNull);
  });

  test('模块缺失 → 不调 attach', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.androidModeProbe =
        const ModeProbeResult(rootAvailable: true, moduleInstalled: false);

    await model.togglePower();
    expect(root.attachCalls, 0);
    expect(model.rootEffectAttached, isFalse);
  });

  test('attach 失败 → 保持旁路并提示', () async {
    final root =
        _FakeRootEffect(result: const RootEffectAttachResult(false, 'create_failed'));
    final model = _model(root);
    addTearDown(model.dispose);
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);

    await model.togglePower();
    expect(root.attachCalls, 1);
    expect(model.rootEffectAttached, isFalse);
    expect(model.powerOn, isFalse);
    expect(model.takeNotice(), isNotNull);
  });

  test('增强模式无活跃会话 → 待命（不 attach session 0），电源亮', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.audioMode = 'root_enhanced';
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);

    await model.togglePower();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(root.watcherStarted, isTrue);
    expect(root.attachSessions, isEmpty);
    expect(model.rootEffectAttached, isTrue);
    expect(model.powerOn, isTrue);

    await model.togglePower();
    expect(root.stopWatcherCalls, greaterThanOrEqualTo(1));
    expect(root.detachCalls, 1);
    expect(model.rootEffectAttached, isFalse);
  });

  test('增强模式：守望名单 + 状态刷新（已接入计数来自原生缓存）', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.audioMode = 'root_enhanced';
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);
    model.config.androidCaptureUids = [401];
    root.enhancedStatus = const RootEnhancedStatus(
      watching: true,
      attached: [71],
      sessions: [
        RootSessionInfo(
            sessionId: 71,
            uid: 401,
            packageName: 'app.a',
            usage: 'MEDIA',
            captureAllowed: true),
      ],
    );

    await model.togglePower();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(root.watcherUids, [401]);
    expect(model.rootEnhancedSessionCount, 1);
    expect(model.rootSessions, hasLength(1));
    expect(model.powerOn, isTrue);

    // 名单变更即时推送守望（无需等下一轮）
    model.toggleProcessingUid(402);
    expect(root.updateUidsCalls, 1);
    expect(root.watcherUids, [401, 402]);

    await model.togglePower();
    expect(root.stopWatcherCalls, greaterThanOrEqualTo(1));
    expect(root.detachCalls, 1);
  });

  test('刷新 Root 增强会话表：成功更新列表，失败保留旧列表', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    root.sessionList = const [
      RootSessionInfo(
        sessionId: 88,
        uid: 10401,
        packageName: 'com.example.player',
        usage: 'MEDIA',
        captureAllowed: true,
      ),
    ];
    await model.refreshRootSessions();
    expect(model.rootSessions, hasLength(1));
    expect(model.rootSessions.single.packageName, 'com.example.player');

    root.sessionList = null;
    await model.refreshRootSessions();
    expect(model.rootSessions, hasLength(1),
        reason: '原生查询失败不得把现有会话表清空');
  });

  test('增强模式 watcher 刷新在飞时不并发启动下一轮', () async {
    final root = _DeferredWatcherRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.audioMode = 'root_enhanced';
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);

    await model.togglePower();
    await Future<void>.delayed(Duration.zero);
    expect(root.pending.length, 1);

    await model.debugRootEnhancedUiTick();
    expect(root.pending.length, 1,
        reason: '上一轮未返回时定时/手动 tick 不得并发 watcherStatus');

    root.pending[0].complete(const RootEnhancedStatus(
      watching: true,
      attached: [71],
      sessions: [],
    ));
    await Future<void>.delayed(Duration.zero);
    expect(model.rootEnhancedSessionCount, 1);
    expect(model.powerOn, isTrue);
  });

  test('增强模式守望启动失败（模块缺失）→ 不亮电源、如实提示', () async {
    final root = _FakeRootEffect()..watcherStartOk = false;
    final model = _model(root);
    addTearDown(model.dispose);
    model.audioMode = 'root_enhanced';
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);

    await model.togglePower();
    expect(model.rootEffectAttached, isFalse);
    expect(model.powerOn, isFalse);
    expect(model.takeNotice(), isNotNull);
  });

  test('模式切走 Root → 自动 detach', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);
    await model.togglePower();
    expect(model.rootEffectAttached, isTrue);

    model.setAudioMode('rootless');
    // unawaited 的静默释放：等一轮微任务
    await Future<void>.delayed(Duration.zero);
    expect(root.detachCalls, 1);
    expect(model.rootEffectAttached, isFalse);
  });

  test('第 9 轮：Root 经典 → 增强切模式自动释放旧效果并回旁路/关电源', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);
    await model.togglePower();
    expect(model.rootEffectAttached, isTrue);
    expect(model.powerOn, isTrue);
    expect(model.bypass, isFalse);

    model.setAudioMode('root_enhanced');
    await Future<void>.delayed(Duration.zero);
    expect(root.detachCalls, 1);
    expect(root.stopWatcherCalls, greaterThanOrEqualTo(1));
    expect(model.rootEffectAttached, isFalse);
    expect(model.bypass, isTrue);
    expect(model.powerOn, isFalse);
  });

  test('第 9 轮：Root 增强 → 经典切模式停守望/释放，电源灭', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.audioMode = 'root_enhanced';
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);
    await model.togglePower();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(model.rootEffectAttached, isTrue);
    final beforeStop = root.stopWatcherCalls;

    model.setAudioMode('root');
    await Future<void>.delayed(Duration.zero);
    expect(root.detachCalls, 1);
    expect(root.stopWatcherCalls, greaterThan(beforeStop));
    expect(model.rootEffectAttached, isFalse);
    expect(model.bypass, isTrue);
    expect(model.powerOn, isFalse);
  });

  test('Root viz 反向帧：按引擎 ABI 布局解码电平/频谱/GR/声道', () {
    final b = ByteData(1600);
    b.setUint64(0, 42, Endian.little);
    b.setFloat64(8, 1234.5, Endian.little);
    for (var i = 0; i < 32; i++) {
      b.setFloat32(16 + i * 4, i / 32.0, Endian.little); // spectrum
      b.setFloat32(144 + i * 4, i / 64.0, Endian.little); // eqIn
      b.setFloat32(280 + i * 4, -90.0, Endian.little); // stageL
      b.setFloat32(408 + i * 4, -91.0, Endian.little); // stageR
    }
    b.setFloat32(272, -12.5, Endian.little); // level L
    b.setFloat32(276, -13.5, Endian.little); // level R
    b.setFloat32(280 + 25 * 4, 3.5, Endian.little); // comp GR 槽
    b.setUint32(536, 2, Endian.little); // channelCount
    b.setFloat32(540, -1.0, Endian.little);
    b.setFloat32(544, -2.0, Endian.little);
    b.setFloat32(572, -5.0, Endian.little); // stage0 ch0
    b.setFloat32(572 + (20 * 8 + 1) * 4, -6.0, Endian.little); // stage20 ch1

    final wire = VizWire.rootFrameToWire(b.buffer.asUint8List());
    expect(wire, isNotNull);
    expect(wire!['l'], closeTo(-12.5, 1e-6));
    expect(wire['r'], closeTo(-13.5, 1e-6));
    expect((wire['spectrum'] as List).length, 32);
    expect((wire['spectrum'] as List)[8], closeTo(0.25, 1e-6));
    expect((wire['stageL'] as List)[25], closeTo(3.5, 1e-6));
    expect(wire['inputInL'], closeTo(-90.0, 1e-6)); // stageL[12]
    expect(wire['chCount'], 2);
    expect((wire['chLevels'] as List).length, 2);
    expect((wire['stageCh'] as List).length, 22 * 2);
    expect((wire['stageCh'] as List)[20 * 2 + 1], closeTo(-6.0, 1e-6)); // stage20 ch1
    expect(wire['seq'], 42);
    expect(wire['ts'], closeTo(1234.5, 1e-6));
  });

  test('Root viz 短帧 → 拒绝（不污染显示面）', () {
    expect(VizWire.rootFrameToWire(Uint8List(512)), isNull);
  });

  test('异步 attach 期间切走模式：过期回调不得恢复挂载态且补调 detach', () async {
    final gate = Completer<void>();
    final slowRoot = _DelayedAttachRootEffect(gate.future);
    final model = AppModel(
      testing: true,
      rootEffect: slowRoot,
    )..audioMode = AndroidProcessingMode.rootClassic.id;
    addTearDown(model.dispose);
    model.androidModeProbe =
        const ModeProbeResult(rootAvailable: true, moduleInstalled: true);

    final toggling = model.togglePower();
    await Future<void>.delayed(Duration.zero);
    // attach 还在等待时用户切走模式
    model.setAudioMode('rootless');
    gate.complete();
    await toggling;
    await Future<void>.delayed(Duration.zero);

    expect(model.rootEffectAttached, isFalse);
    expect(slowRoot.detachCalls, greaterThanOrEqualTo(1));
  });

  test('切出再切回并重新 attach：过期 detach 不得误关新会话', () async {
    final detachGate = Completer<void>();
    final slowDetachRoot = _DelayedDetachRootEffect(detachGate.future);
    final model = _model(slowDetachRoot);
    addTearDown(model.dispose);
    model.androidModeProbe =
        const ModeProbeResult(rootAvailable: true, moduleInstalled: true);

    await model.togglePower();
    expect(model.rootEffectAttached, isTrue);

    // 切走发起异步 detach，随即切回 Root 并再次 attach
    model.setAudioMode('rootless');
    model.audioMode = AndroidProcessingMode.rootClassic.id;
    await model.togglePower();
    expect(model.rootEffectAttached, isTrue);

    // 较早的 detach 此时才完成，不得把新会话置成未挂载
    detachGate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(model.rootEffectAttached, isTrue);
  });

  test('AppModel.dispose() 自动 detach 仍在运行的 Root 效果', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    model.androidModeProbe =
        const ModeProbeResult(rootAvailable: true, moduleInstalled: true);
    await model.togglePower();
    expect(model.rootEffectAttached, isTrue);

    model.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(root.detachCalls, 1);
  });
}

class _DelayedAttachRootEffect extends _FakeRootEffect {
  _DelayedAttachRootEffect(this.delay);
  final Future<void> delay;

  @override
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0}) async {
    attachCalls++;
    await delay;
    return result;
  }
}

class _DelayedDetachRootEffect extends _FakeRootEffect {
  _DelayedDetachRootEffect(this.delay);
  final Future<void> delay;

  @override
  Future<void> detach() async {
    detachCalls++;
    await delay;
  }
}
