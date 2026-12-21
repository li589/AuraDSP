// 5.1.2 天空声道移除后的状态收口回归（2026-12-19，批 A5）。
//
// d0d8dae2 移除了 5.1.2 布局，但状态层还留着 `channelsLayout == 1` 的耦合
// 分支与 `clamp(0, 1)` 的摄入口径——旧会话、旧引擎回报或任何入口的写入
// 仍可能把 UI 拉回已下线的布局。收口后 `channels.layout` 恒为 0。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

/// 引擎 params 事件的最小完整载荷（_onParams 逐字段硬读，缺字段整条丢弃）。
Map<String, dynamic> _paramsEvt({
  required int channelsLayout,
  required int channelsCount,
}) =>
    {
      'evt': 'params',
      'bassEnable': 0,
      'bassGain': 0.0,
      'reverbPreset': -1,
      'stereoMix': 0.0,
      'eqEnable': 0,
      'postGain': 0.0,
      'limiterEnable': 1,
      'lpEnable': 0,
      'lpStatus': 0,
      'convEnable': 0,
      'convReady': 0,
      'convFrames': 0,
      'convChannels': 2,
      'convSrcRate': 48000,
      'convPeak': 0.0,
      'tubeEnable': 0,
      'xfeedEnable': 0,
      'stereoBandUsed': 0,
      'convMix': 1.0,
      'shelfEnable': 0,
      'shelfFreq': 100.0,
      'shelfGain': 0.0,
      'channelsCount': channelsCount,
      'channelsCountMode': 1,
      'channelsLayout': channelsLayout,
    };

void main() {
  Directory? tempDir;
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('layout_retired_');
    ConfigManager.baseDirOverride = tempDir!.path;
  });

  tearDown(() {
    ConfigManager.baseDirOverride = null;
    try {
      tempDir?.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('任何入口写入 channels.layout 都归一到 0', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.setInt(ParamId.channelsLayout, 1);
    expect(m.channelsLayout, 0);

    m.setChannelsLayout(1);
    expect(m.channelsLayout, 0);
  });

  test('旧会话里的 layout=1 恢复后回退 7.1，其余字段照常恢复', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    final ok = SessionMemory.restoreMemoryImage(m, {
      'version': SessionMemory.schemaVersion,
      'channelsLayout': 1,
      'channelsCount': 8,
      'channelsCountMode': 1,
    });
    expect(ok, isTrue);
    expect(m.channelsCount, 8, reason: '前提：同一快照的其它字段被采纳');
    expect(m.channelsCountMode, 1);
    expect(m.channelsLayout, 0, reason: '5.1.2 已移除，旧会话的 1 不得复活');
  });

  test('旧引擎回报的 layout=1 不把 UI 拉回 5.1.2', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.handleMessageForTesting(
      _paramsEvt(channelsLayout: 1, channelsCount: 8),
    );
    expect(m.channelsCount, 8, reason: '前提：事件被采纳（未因缺字段丢弃）');
    expect(m.channelsLayout, 0);
  });

  test('切换声道档位不再有 5.1.2 耦合副作用', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.setManualChannelsCount(8);
    expect(m.channelsCount, 8);
    expect(m.channelsLayout, 0);

    m.setChannelsCountMode(0);
    expect(m.channelsCountMode, 0);
    expect(m.channelsLayout, 0);
  });

  test('兜底：字段被直接写成非 0 后，写 channels.mode 会把它压回 0', () {
    // 摄入口（会话恢复 / 引擎回报 / setInt）都已归一，正常到不了这里；
    // 这条守卫防的是绕过摄入口的直接写（旧实现的 5.1.2 耦合分支原址）。
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.channelsLayout = 1;
    m.setInt('channels.mode', 1);

    expect(m.channelsLayout, 0);
  });
}
