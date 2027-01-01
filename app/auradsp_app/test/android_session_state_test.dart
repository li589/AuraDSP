// P3（2026-12-06）：HAL `session.state` 遥测接入 —— 载荷解析 / 轮询语义 /
// 「真实值优先、常量兜底」/ 状态→文案映射。
//
// 钉住四件容易回归的事：
//   1. 40 字节定长小端载荷逐字段解析正确（含 uint64 代际号的跨词对齐，
//      以及 offset 20 的填充不得泄漏进代际号）；
//   2. 长度不足 / null 一律回 null，调用方「保持旧值」**不清零**——一次
//      坏帧不等于会话没了；
//   3. session* 只读字段只在 Root 两模式下可当真实值（Rootless / 桌面 /
//      系统全局一律 null）；
//   4. engineRate / displayChannelCount / effectiveChannelCount 的
//      「会话真实值优先、常量兜底」。
import 'dart:typed_data';

import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_en.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_ja.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_zh.dart';
import 'package:auradsp_app/platform/port/root_effect.dart';
import 'package:flutter_test/flutter_test.dart';

/// 按 HAL 契约（`hal/include/registrar/Engine.h:52-83`）构造 40 字节载荷。
///
/// offset 20 的 4 字节填充刻意写成哨兵值 0x5A5A5A5A：解析若错位到填充
/// 或把两个 int32 手工拼成 uint64，这里就会现形。
Uint8List sessionStateBytes({
  int state = AndroidSessionState.stateProcessing,
  int reason = AndroidSessionState.reasonNone,
  int rate = 48000,
  int channels = 2,
  int mode = 0,
  int genLow = 0,
  int genHigh = 0,
  int clampedParamCount = 0,
  int replayFailed = 0,
}) {
  final d = ByteData(AndroidSessionState.wireBytes);
  d.setInt32(0, state, Endian.little);
  d.setInt32(4, reason, Endian.little);
  d.setInt32(8, rate, Endian.little);
  d.setInt32(12, channels, Endian.little);
  d.setInt32(16, mode, Endian.little);
  d.setInt32(20, 0x5A5A5A5A, Endian.little); // 对齐填充
  d.setUint32(24, genLow, Endian.little);
  d.setUint32(28, genHigh, Endian.little);
  d.setInt32(32, clampedParamCount, Endian.little);
  d.setInt32(36, replayFailed, Endian.little);
  return d.buffer.asUint8List();
}

/// 记录请求并按需返回载荷的 Root 端口（只有 getParam 有行为）。
class _FakeRootEffect implements RootEffectPort {
  Uint8List? nextBytes;
  final List<MapEntry<String, int>> getCalls = [];

  @override
  bool get supported => true;

  @override
  Future<RootEffectAttachResult> attach(
          {int session = 0, int priority = 0}) async =>
      const RootEffectAttachResult.ok();

  @override
  Future<bool> detachSession(int session) async => true;

  @override
  Future<bool> startWatcher(List<int> uids) async => true;

  @override
  Future<void> updateWatcherUids(List<int> uids) async {}

  @override
  Future<void> stopWatcher() async {}

  @override
  Future<RootEnhancedStatus?> watcherStatus() async =>
      const RootEnhancedStatus(watching: true);

  @override
  Future<void> detach() async {}

  @override
  Future<bool> setEnabled(bool enabled) async => true;

  @override
  Future<bool> setParam(String id, List<int> value) async => true;

  @override
  Future<Uint8List?> getParam(String id, int capacity) async {
    getCalls.add(MapEntry(id, capacity));
    return nextBytes;
  }

  @override
  Future<List<RootSessionInfo>?> sessions() async => const [];

  @override
  Future<RootEffectStatus> status() async => RootEffectStatus.idle;
}

AppModel _rootModel(_FakeRootEffect root) {
  final model = AppModel(testing: true, rootEffect: root);
  // 直接置字段绕过平台归一（host 是 windows，Android id 会被折回）。
  // 同步把范式钉到 platform：Windows 默认管线范式下 displayChannelCount
  // 会走管线自动档（与 effectiveChannelCount 脱钩），与 Android 语义不符。
  model.audioMode = 'root';
  model.config.audioMode = 'root';
  model.config.modeCategory = AudioModes.categoryPlatform;
  model.rootEffectAttached = true;
  return model;
}

/// 把 viz 预期来源钉到 'local'——HAL 反向上行帧（`_pollRootViz` 注入）
/// 恒标 backend=local，来源治理按 expectedVizBackend 过滤；不钉的话
/// 构造会读机器存量配置，帧随环境被丢弃（与 viz_watchdog_test 同口径）。
AppModel _vizRootModel(_FakeRootEffect root) {
  final model = _rootModel(root);
  model.setPipelineInput(AudioModes.inputWasapi);
  model.setPipelineOutput(AudioModes.outputWasapi);
  return model;
}

/// HAL viz 帧形状（与 `_pollRootViz` 注入的 wire 一致：evt/backend +
/// l/r/spectrum）。generation 由 handleMessageForTesting 补当前代际。
Map<String, dynamic> _halVizFrame({required double level, double spec = 0.5}) =>
    {
      'evt': 'viz',
      'backend': 'local',
      'spectrum': List<double>.filled(32, spec),
      'l': level,
      'r': level,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('载荷解析（40 字节定长小端）', () {
    test('逐字段：状态/原因/速率/宽度/模式/代际号/钳制/回放失败', () {
      final s = AndroidSessionState.parse(sessionStateBytes(
        state: AndroidSessionState.stateDegraded,
        reason: AndroidSessionState.reasonUnsupportedWidth,
        rate: 44100,
        channels: 6,
        mode: 1,
        genLow: 0x00000007,
        genHigh: 0,
        clampedParamCount: 0,
        replayFailed: 3,
      ));
      expect(s, isNotNull);
      expect(s!.state, AndroidSessionState.stateDegraded);
      expect(s.reason, AndroidSessionState.reasonUnsupportedWidth);
      expect(s.rate, 44100);
      expect(s.channels, 6);
      expect(s.mode, 1);
      expect(s.pinnedGeneration, 7);
      expect(s.clampedParamCount, 0);
      expect(s.replayFailed, 3);
      // 语义派生
      expect(s.isDegraded, isTrue);
      expect(s.isBypassed, isTrue);
      expect(s.isProcessing, isFalse);
      expect(s.displayChannels, 6);
    });

    test('AND-17：degraded(replay_failed) 仍在处理，不算旁通', () {
      final s = AndroidSessionState.parse(sessionStateBytes(
        state: AndroidSessionState.stateDegraded,
        reason: AndroidSessionState.reasonReplayFailed,
        rate: 96000,
        channels: 2,
        replayFailed: 3,
      ));
      expect(s, isNotNull);
      expect(s!.isDegraded, isTrue);
      expect(s.isReplayDegraded, isTrue);
      expect(s.isBypassed, isFalse);
      expect(s.isProcessing, isFalse);
      expect(s.replayFailed, 3);
    });

    test('代际号按 uint64 整体读：低位超过 2^31 不得错位', () {
      // 低位 0xDEADBEEF（>2^31）+ 高位 2：正确值 = 2*2^32 + 0xDEADBEEF。
      // 若实现改成「读两个 int32 再拼」，低位会被当负数，值必然不符。
      const low = 0xDEADBEEF;
      const high = 2;
      final s = AndroidSessionState.parse(
          sessionStateBytes(genLow: low, genHigh: high));
      expect(s, isNotNull);
      expect(s!.pinnedGeneration, high * 0x100000000 + low);
    });

    test('offset 20 的填充不参与任何字段', () {
      // 两个载荷只有填充字节不同：解析结果必须完全相同。
      final a = AndroidSessionState.parse(sessionStateBytes(genLow: 9));
      final bBytes = sessionStateBytes(genLow: 9);
      ByteData.sublistView(bBytes).setInt32(20, 0x11111111, Endian.little);
      final b = AndroidSessionState.parse(bBytes);
      expect(a!.pinnedGeneration, b!.pinnedGeneration);
      expect(a.state, b.state);
      expect(a.rate, b.rate);
      expect(a.channels, b.channels);
      expect(a.replayFailed, b.replayFailed);
    });

    test('字节序锁定小端：手写字节字面量', () {
      // state=3, reason=2, rate=96000(0x00017700), channels=8
      final bytes = Uint8List.fromList([
        3, 0, 0, 0, // state = rebuilding
        2, 0, 0, 0, // reason = rate_out_of_range
        0x00, 0x77, 0x01, 0x00, // rate = 96000 (LE)
        8, 0, 0, 0, // channels = 8
        1, 0, 0, 0, // mode = 离散
        0xEE, 0xEE, 0xEE, 0xEE, // 填充
        5, 0, 0, 0, // gen 低 32 = 5
        0, 0, 0, 0, // gen 高 32 = 0
        0, 0, 0, 0, // clampedParamCount
        1, 0, 0, 0, // replayFailed = 1
      ]);
      expect(bytes.length, AndroidSessionState.wireBytes);
      final s = AndroidSessionState.parse(bytes);
      expect(s!.state, AndroidSessionState.stateRebuilding);
      expect(s.isRebuilding, isTrue);
      expect(s.reason, AndroidSessionState.reasonRateOutOfRange);
      expect(s.rate, 96000);
      expect(s.channels, 8);
      expect(s.mode, 1);
      expect(s.pinnedGeneration, 5);
      expect(s.replayFailed, 1);
    });

    test('长度不足 / 空 / null → null（调用方保持旧值）', () {
      expect(AndroidSessionState.parse(null), isNull);
      expect(AndroidSessionState.parse(Uint8List(0)), isNull);
      expect(
          AndroidSessionState.parse(Uint8List(AndroidSessionState.wireBytes - 1)),
          isNull);
      // 36 字节：只差最后 4 字节也必须拒收，不能「读得到就先用」。
      expect(AndroidSessionState.parse(Uint8List(36)), isNull);
    });

    test('声道宽度归桶与显示口径同源（2/4/6/8）', () {
      expect(AndroidSessionState.normChannels(1), 2);
      expect(AndroidSessionState.normChannels(2), 2);
      expect(AndroidSessionState.normChannels(3), 2);
      expect(AndroidSessionState.normChannels(4), 4);
      expect(AndroidSessionState.normChannels(5), 4);
      expect(AndroidSessionState.normChannels(6), 6);
      expect(AndroidSessionState.normChannels(7), 6);
      expect(AndroidSessionState.normChannels(8), 8);
      expect(AndroidSessionState.normChannels(12), 8);
    });
  });

  group('轮询（生产读取路径）', () {
    test('成功帧写入 session* 字段；请求名与容量符合 HAL 契约', () async {
      final root = _FakeRootEffect();
      final model = _rootModel(root);
      addTearDown(model.dispose);

      root.nextBytes = sessionStateBytes(
        state: AndroidSessionState.stateProcessing,
        rate: 96000,
        channels: 6,
        mode: 1,
        genHigh: 1,
        genLow: 3,
      );
      await model.pollRootSessionStateForTesting();

      expect(model.sessionState, AndroidSessionState.stateProcessing);
      expect(model.sessionReason, AndroidSessionState.reasonNone);
      expect(model.sessionRate, 96000);
      expect(model.sessionChannels, 6);
      expect(model.sessionMode, 1);
      expect(model.sessionReplayFailed, 0);
      expect(root.getCalls.last.key, 'session.state');
      expect(root.getCalls.last.value, AndroidSessionState.wireBytes);
    });

    test('短帧 / 通道无响应 → 保持上一次值，不清零', () async {
      final root = _FakeRootEffect();
      final model = _rootModel(root);
      addTearDown(model.dispose);

      root.nextBytes = sessionStateBytes(
        state: AndroidSessionState.stateRebuilding,
        rate: 96000,
        channels: 8,
        replayFailed: 2,
      );
      await model.pollRootSessionStateForTesting();
      expect(model.sessionRate, 96000);
      expect(model.sessionChannels, 8);

      // 短帧（长度 12）：解析拒绝 → 旧值原样保留。
      root.nextBytes = Uint8List(12);
      await model.pollRootSessionStateForTesting();
      expect(model.sessionState, AndroidSessionState.stateRebuilding);
      expect(model.sessionRate, 96000);
      expect(model.sessionChannels, 8);
      expect(model.sessionReplayFailed, 2);

      // 通道故障（null）：同样保持。
      root.nextBytes = null;
      await model.pollRootSessionStateForTesting();
      expect(model.sessionRate, 96000);
      expect(model.sessionChannels, 8);
    });

    test('未 attach 时不读（不产生跨进程调用）', () async {
      final root = _FakeRootEffect();
      final model = _rootModel(root);
      addTearDown(model.dispose);
      model.rootEffectAttached = false;
      root.nextBytes = sessionStateBytes(rate: 96000);

      await model.pollRootSessionStateForTesting();
      expect(root.getCalls, isEmpty);
      expect(model.sessionRate, isNull);
    });

    test('detach（清理）后 session* 回到 null，不残留上一次 attach 的值', () async {
      final root = _FakeRootEffect();
      final model = _rootModel(root);
      addTearDown(model.dispose);
      root.nextBytes = sessionStateBytes(rate: 96000, channels: 6);
      await model.pollRootSessionStateForTesting();
      expect(model.sessionRate, 96000);

      model.applyRootSessionStateForTesting(null);
      expect(model.sessionState, isNull);
      expect(model.sessionRate, isNull);
      expect(model.sessionChannels, isNull);
      expect(model.sessionReplayFailed, isNull);
    });
  });

  group('真实值优先、常量兜底', () {
    test('engineRate / displayChannelCount / effectiveChannelCount 用会话值', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.audioMode = 'root';
      model.config.audioMode = 'root';
      model.config.modeCategory = AudioModes.categoryPlatform;
      // 兜底值先取（无遥测时的现状口径，跨平台都一样）。
      final fallbackRate = model.engineRate;
      final fallbackCh = model.displayChannelCount;

      model.applyRootSessionStateForTesting(
          AndroidSessionState.parse(sessionStateBytes(rate: 96000, channels: 6)));
      expect(model.engineRate, 96000, reason: '会话真值优先于 48k/配置值');
      expect(model.displayChannelCount, 6);
      expect(model.effectiveChannelCount, 6);

      // 回到无遥测：一切回到原兜底口径（非 Android 平台因此零变化）。
      model.applyRootSessionStateForTesting(null);
      expect(model.engineRate, fallbackRate);
      expect(model.displayChannelCount, fallbackCh);
      expect(model.effectiveChannelCount, fallbackCh);
    });

    test('手动声道档不得压过会话真值（请求值 ≠ 事实）', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.audioMode = 'root';
      model.setChannelsCountMode(1);
      model.setChannelsCount(8);
      expect(model.displayChannelCount, 8);

      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(rate: 48000, channels: 2)));
      expect(model.displayChannelCount, 2, reason: '系统只给 2 声道时必须如实显示 2');
      expect(model.effectiveChannelCount, 2);
    });

    test('会话未上报 rate/channels（0）→ 视为未知，走兜底', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.audioMode = 'root';
      final fallbackRate = model.engineRate;
      final fallbackCh = model.displayChannelCount;

      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(rate: 0, channels: 0, state: 1, reason: 0)));
      expect(model.sessionRate, isNull);
      expect(model.sessionChannels, isNull);
      expect(model.engineRate, fallbackRate);
      expect(model.displayChannelCount, fallbackCh);
      // 状态仍然可用：rate 未知不影响「已旁通」的交代。
      expect(model.sessionState, AndroidSessionState.statePassThrough);
    });

    test('非 Root 模式不采用会话值（Rootless 行为零变化）', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.audioMode = 'rootless';
      final fallbackRate = model.engineRate;
      final fallbackCh = model.displayChannelCount;

      model.applyRootSessionStateForTesting(
          AndroidSessionState.parse(sessionStateBytes(rate: 96000, channels: 6)));
      expect(model.sessionState, isNull);
      expect(model.sessionRate, isNull);
      expect(model.sessionChannels, isNull);
      expect(model.engineRate, fallbackRate);
      expect(model.displayChannelCount, fallbackCh);
    });
  });

  group('状态 → 文案映射', () {
    final zh = AppLocalizationsZh();
    final en = AppLocalizationsEn();
    final ja = AppLocalizationsJa();

    test('processing → 沿用原句（不谎报状态）', () {
      final text = sessionRatePinnedText(zh,
          state: AndroidSessionState.stateProcessing,
          reason: AndroidSessionState.reasonNone,
          rate: 48000);
      expect(text, contains('系统会话在用'));
      expect(text, contains('48000 Hz'));
      expect(text, contains('暂时改不了'));
      expect(text.contains('已旁通'), isFalse);
      expect(text.contains('重建'), isFalse);
    });

    test('rebuilding → 交代按新率重建 + 目标速率', () {
      for (final l in <AppLocalizations>[zh, en, ja]) {
        final text = sessionRatePinnedText(l,
            state: AndroidSessionState.stateRebuilding,
            reason: AndroidSessionState.reasonNone,
            rate: 96000);
        expect(text, contains('96000 Hz'));
        expect(text.contains('已旁通') || text.contains('Bypassed') ||
            text.contains('バイパス'), isFalse);
      }
      expect(
          sessionRatePinnedText(zh,
              state: AndroidSessionState.stateRebuilding,
              reason: AndroidSessionState.reasonNone,
              rate: 96000),
          contains('重建'));
    });

    test('pass_through / degraded → 旁通 + 四种主要原因', () {
      const cases = <int, String>{
        AndroidSessionState.reasonUnsupportedWidth: '这个输出格式还不支持',
        AndroidSessionState.reasonRateOutOfRange: '采样率超出范围',
        AndroidSessionState.reasonEngineReject: '引擎还没准备好',
        AndroidSessionState.reasonGeometryMismatch: '声道数不能直接改（要重建会话）',
      };
      for (final state in [
        AndroidSessionState.statePassThrough,
        AndroidSessionState.stateDegraded,
      ]) {
        for (final e in cases.entries) {
          final text = sessionRatePinnedText(zh,
              state: state, reason: e.key, rate: 44100);
          expect(text, contains('已旁通'), reason: 'state=$state reason=${e.key}');
          expect(text, contains(e.value), reason: 'reason=${e.key}');
          expect(text, contains('44100 Hz'));
        }
        // 原因缺失（none）：不编造成因，如实说未上报。
        expect(
            sessionRatePinnedText(zh,
                state: state, reason: AndroidSessionState.reasonNone, rate: 44100),
            contains('没说明原因'));
        expect(
            sessionRatePinnedText(zh, state: state, reason: null, rate: 44100),
            contains('没说明原因'));
      }
    });

    test('AND-17：degraded(replay_failed) 文案不说已旁通，声道原因行不出现', () {
      final text = sessionRatePinnedText(zh,
          state: AndroidSessionState.stateDegraded,
          reason: AndroidSessionState.reasonReplayFailed,
          rate: 96000);
      expect(text, contains('96000 Hz'));
      expect(text, contains('部分参数未恢复'));
      expect(text.contains('已旁通'), isFalse);
      expect(sessionReasonText(zh, AndroidSessionState.reasonReplayFailed),
          '部分参数未恢复');
      expect(
          sessionChannelReasonText(zh,
              state: AndroidSessionState.stateDegraded,
              reason: AndroidSessionState.reasonReplayFailed),
          isNull);
      for (final l in <AppLocalizations>[zh, en, ja]) {
        expect(
            sessionRatePinnedText(l,
                state: AndroidSessionState.stateDegraded,
                reason: AndroidSessionState.reasonReplayFailed,
                rate: 96000),
            contains('96000 Hz'));
      }
    });

    test('未知状态 → 兜底原句（宁可不说话，也不编状态）', () {
      expect(
          sessionRatePinnedText(zh, state: null, reason: null, rate: 48000),
          contains('系统会话在用'));
      expect(sessionRatePinnedText(zh, state: 9, reason: 9, rate: 48000),
          contains('系统会话在用'));
    });

    test('声道原因行只在旁通/降级时出现', () {
      for (final state in [
        AndroidSessionState.statePassThrough,
        AndroidSessionState.stateDegraded,
      ]) {
        expect(
            sessionChannelReasonText(zh,
                state: state,
                reason: AndroidSessionState.reasonGeometryMismatch),
            contains('声道数没生效'));
        expect(
            sessionChannelReasonText(zh,
                state: state,
                reason: AndroidSessionState.reasonGeometryMismatch),
            contains('声道数不能直接改（要重建会话）'));
      }
      for (final state in [
        AndroidSessionState.stateProcessing,
        AndroidSessionState.stateRebuilding,
        null,
        9,
      ]) {
        expect(sessionChannelReasonText(zh, state: state, reason: 1), isNull);
      }
    });

    test('三语同步：同一 reason 三语各不相同且英/日无中文', () {
      final zhText = sessionReasonText(zh, 1);
      final enText = sessionReasonText(en, 1);
      final jaText = sessionReasonText(ja, 1);
      expect({zhText, enText, jaText}.length, 3);
      final cjk = RegExp(r'[\u4e00-\u9fff]');
      expect(cjk.hasMatch(enText), isFalse, reason: '英文文案不得混中文');
      expect(sessionReasonText(en, null), isNotEmpty);
      expect(sessionReasonText(ja, null), isNotEmpty);
    });

    test('回放失败提示带条数', () {
      expect(zh.sessionReplayFailedHint(3), contains('3 项参数未回放成功'));
      expect(en.sessionReplayFailedHint(3), contains('3'));
      expect(ja.sessionReplayFailedHint(3), contains('3'));
    });
  });

  group('会话/电源边沿清屏（P3 收尾）', () {
    // 断言口径：debugVizClearCount 数「清了几次」，levelL 看「是否真落地」。
    // 只看电平地板不够——清完再来一帧也会把电平涂回去，分不清「没清」
    // 与「清后被新帧覆盖」。
    const floor = -90.0;

    test('processing → pass_through 边沿清一次；同态持续不再清', () {
      final root = _FakeRootEffect();
      final model = _vizRootModel(root);
      addTearDown(model.dispose);
      expect(model.expectedVizBackend, 'local',
          reason: '前置：HAL viz.frame 的 backend 为 local，否则帧会被来源治理丢弃');
      // 夹具自身会经链路对账清一次屏（applyPipelineChain → 切换清屏），
      // 与本轮要断言的东西无关：以它为基线只数「遥测边沿」的增量。
      final base = model.debugVizClearCount;

      // 首帧（无基线）不清屏。
      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(state: AndroidSessionState.stateProcessing)));
      expect(model.debugVizClearCount, base, reason: '首帧无基线，建立基线不清屏');

      model.handleMessageForTesting(_halVizFrame(level: -10));
      expect(model.levelL.value, -10);

      // 处理态持续：不清（否则频谱每 480ms 被擦掉一次，永远长不起来）。
      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(state: AndroidSessionState.stateProcessing)));
      expect(model.debugVizClearCount, base);
      expect(model.levelL.value, -10);

      // 进入旁通的那一刻：清一次，电平回地板。
      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(
        state: AndroidSessionState.statePassThrough,
        reason: AndroidSessionState.reasonUnsupportedWidth,
      )));
      expect(model.debugVizClearCount, base + 1, reason: '处理态→旁通只有这一次清屏');
      expect(model.levelL.value, floor);

      // 新帧把显示面重新点亮后，再次上报同一旁通态：不得重复清屏。
      model.handleMessageForTesting(_halVizFrame(level: -12));
      expect(model.levelL.value, -12);
      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(
        state: AndroidSessionState.statePassThrough,
        reason: AndroidSessionState.reasonUnsupportedWidth,
      )));
      expect(model.debugVizClearCount, base + 1, reason: '同态持续不得重复清屏');
      expect(model.levelL.value, -12);
    });

    test('degraded / rebuilding 也是非处理态：进入边沿清一次', () {
      final root = _FakeRootEffect();
      final model = _vizRootModel(root);
      addTearDown(model.dispose);
      final base = model.debugVizClearCount;

      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(state: AndroidSessionState.stateProcessing)));
      model.handleMessageForTesting(_halVizFrame(level: -9));

      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(state: AndroidSessionState.stateDegraded)));
      expect(model.debugVizClearCount, base + 1);
      expect(model.levelL.value, floor);

      // 降级 → 重建（同族非处理态切换）：不是新的断流点，不重复清。
      model.handleMessageForTesting(_halVizFrame(level: -9));
      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(state: AndroidSessionState.stateRebuilding)));
      expect(model.debugVizClearCount, base + 1);
      expect(model.levelL.value, -9);
    });

    test('换率 / 换宽边沿清屏；同率同宽不重复清', () {
      final root = _FakeRootEffect();
      final model = _vizRootModel(root);
      addTearDown(model.dispose);
      final base = model.debugVizClearCount;

      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(rate: 48000, channels: 2)));
      expect(model.debugVizClearCount, base);

      model.handleMessageForTesting(_halVizFrame(level: -10));
      // 换率边沿：旧帧的谱线/计时口径都不再成立。
      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(rate: 96000, channels: 2)));
      expect(model.debugVizClearCount, base + 1, reason: '48k→96k 是换率边沿');
      expect(model.levelL.value, floor);

      // 同率同宽再报：不清。
      model.handleMessageForTesting(_halVizFrame(level: -10));
      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(rate: 96000, channels: 2)));
      expect(model.debugVizClearCount, base + 1);
      expect(model.levelL.value, -10);

      // 换宽边沿：立体声→5.1，显示布局必须归零重排。
      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(rate: 96000, channels: 6)));
      expect(model.debugVizClearCount, base + 2, reason: '2ch→6ch 是换宽边沿');
      expect(model.levelL.value, floor);
    });

    test('静默释放（detach）后显示面回地板，且一条 detach 链只清一次', () async {
      final root = _FakeRootEffect();
      final model = _vizRootModel(root);
      addTearDown(model.dispose);

      model.applyRootSessionStateForTesting(AndroidSessionState.parse(
          sessionStateBytes(rate: 96000, channels: 6)));
      model.handleMessageForTesting(_halVizFrame(level: -8));
      expect(model.levelL.value, -8);
      final before = model.debugVizClearCount;

      await model.detachRootEffectQuietForTesting();

      expect(model.debugVizClearCount, before + 1,
          reason: 'detach 链只清一次（停守望与作废遥测不得各清一遍）');
      expect(model.levelL.value, floor, reason: '关电源后不得留着旧帧电平');
      expect(model.rootEffectAttached, isFalse);
      expect(model.sessionRate, isNull, reason: 'detach 作废会话遥测');
      expect(model.sessionState, isNull);
    });
  });
}
