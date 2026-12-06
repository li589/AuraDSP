// Root 经典参数通道（v1）路由测试。
//
// 钉住三件容易回归的事：
//   1. attach 成功后 replaySessionToEngine 的全量快照必须落在 root 通道
//      （新效果实例否则永远跑引擎缺省链）；
//   2. attach 期间 setParam/setParamStr 不再进本地 isolate，编码为
//      4 字节 LE 数值 / UTF-8 字符串；
//   3. 旁路开关在 attach 期间映射为 setEnabled；detach 后恢复走 isolate。
import 'dart:typed_data';

import 'package:auradsp_app/core/android_processing_mode.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/platform/port/root_effect.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRootEffect implements RootEffectPort {
  int detachCalls = 0;
  final List<bool> enabledCalls = [];
  final List<MapEntry<String, List<int>>> paramCalls = [];

  @override
  bool get supported => true;

  @override
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0}) async =>
      const RootEffectAttachResult.ok();

  @override
  Future<void> detach() async {
    detachCalls++;
  }

  @override
  Future<bool> detachSession(int session) async => true;

  @override
  Future<List<RootSessionInfo>?> sessions() async => const [];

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

  @override
  Future<bool> startWatcher(List<int> uids) async => true;

  @override
  Future<void> updateWatcherUids(List<int> uids) async {}

  @override
  Future<void> stopWatcher() async {}

  @override
  Future<RootEnhancedStatus?> watcherStatus() async =>
      const RootEnhancedStatus(watching: true);
}

AppModel _rootModel(_FakeRootEffect root) {
  final model = AppModel(testing: true, rootEffect: root);
  model.audioMode = 'root';
  model.config.modeCategory = 'platform';
  model.androidModeProbe =
      const ModeProbeResult(rootAvailable: true, moduleInstalled: true);
  return model;
}

List<int> _floatLe(double v) {
  final bd = ByteData(4)..setFloat32(0, v, Endian.little);
  return bd.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('attach 成功后全量会话参数回放落 root 通道', () async {
    final root = _FakeRootEffect();
    final model = _rootModel(root);
    addTearDown(model.dispose);

    await model.togglePower();
    await Future<void>.delayed(Duration.zero);
    expect(model.rootEffectAttached, isTrue);
    // replay 清单 >20 条；抽查高频 id 与编码。
    expect(root.paramCalls.length, greaterThan(20));
    final ids = root.paramCalls.map((e) => e.key).toSet();
    expect(ids, contains('bass.enable'));
    expect(ids, contains('tube.enable'));
    final bassGain = root.paramCalls.firstWhere((e) => e.key == 'bass.gain');
    expect(bassGain.value, _floatLe(model.bassGain));
  });

  test('attach 期间 setParam/setParamStr 路由到 root，不进 isolate', () async {
    final root = _FakeRootEffect();
    final model = _rootModel(root);
    addTearDown(model.dispose);
    await model.togglePower();
    await Future<void>.delayed(Duration.zero);
    final replayCount = root.paramCalls.length;

    model.setInt('bass.enable', 0);
    model.setFloat('bass.gain', 3.5);
    model.setStringParam('eq.curve', '60:2;120:-1');
    await Future<void>.delayed(Duration.zero);

    final calls = root.paramCalls.sublist(replayCount);
    expect(calls.length, 3);
    expect(calls[0].key, 'bass.enable');
    expect(calls[0].value, [0, 0, 0, 0]);
    expect(calls[1].key, 'bass.gain');
    expect(calls[1].value, _floatLe(3.5));
    expect(calls[2].key, 'eq.curve');
    expect(String.fromCharCodes(calls[2].value), '60:2;120:-1');
    // testing 记录仍在路由前发生——sentParamsForTesting 只证明命令被发起，
    // 不能作为 isolate 收到的凭据；isolate 面此处未连接（null 端口丢弃）。
  });

  test('旁路开关映射 setEnabled；detach 后参数恢复走 isolate 丢弃路径', () async {
    final root = _FakeRootEffect();
    final model = _rootModel(root);
    addTearDown(model.dispose);
    await model.togglePower();
    await Future<void>.delayed(Duration.zero);
    final enabledBefore = root.enabledCalls.length;

    model.toggleBypass();
    await Future<void>.delayed(Duration.zero);
    expect(root.enabledCalls.length, enabledBefore + 1);
    expect(root.enabledCalls.last, model.bypass == false);

    final paramsBeforeDetach = root.paramCalls.length;
    await model.togglePower(); // detach
    expect(model.rootEffectAttached, isFalse);
    model.setFloat('bass.gain', 1.0);
    await Future<void>.delayed(Duration.zero);
    // detach 后不再有 root 参数调用（isolate 面此环境未连接 → 丢弃）。
    expect(root.paramCalls.length, paramsBeforeDetach);
  });
}
