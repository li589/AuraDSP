// Root 经典模式（B5c）电源语义与端口契约测试。
//
// 只测 Dart 侧；AudioEffect attach 的真实验证在 ACE6T 真机。
// 钉住四件容易回归的事：
//   1. 前置不满足（root/模块缺失）不许白调 attach；
//   2. attach 成功 → powerOn 亮、旁路放开；关闭 → detach + 旁路收回；
//   3. attach 失败按短码提示，不留"开关亮着却没处理"的假象；
//   4. 模式切走 Root → 自动释放效果（不留系统级处理悬挂）。
import 'package:auradsp_app/core/android_processing_mode.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/platform/port/root_effect.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRootEffect implements RootEffectPort {
  _FakeRootEffect({this.result = const RootEffectAttachResult.ok()});

  RootEffectAttachResult result;
  int attachCalls = 0;
  int detachCalls = 0;
  int lastSession = -1;
  final List<bool> enabledCalls = [];
  final List<MapEntry<String, List<int>>> paramCalls = [];

  @override
  bool get supported => true;

  @override
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0}) async {
    attachCalls++;
    lastSession = session;
    return result;
  }

  @override
  Future<void> detach() async {
    detachCalls++;
  }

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
  Future<RootEffectStatus> status() async => RootEffectStatus.idle;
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

  test('增强模式未开放 → 不调 attach', () async {
    final root = _FakeRootEffect();
    final model = _model(root);
    addTearDown(model.dispose);
    model.audioMode = 'root_enhanced';
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);

    await model.togglePower();
    expect(root.attachCalls, 0);
    expect(model.rootEffectAttached, isFalse);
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
}
