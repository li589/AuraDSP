// A-06：EQ 目标曲线的采样率语义。
//
// 缺陷背景：同一预设在不同设备采样率下频响漂移。引擎 DSP 在非常见
// 采样率下经 ASRC 折叠到 44.1k/48k 工作域，但目标曲线曾按设备率
// （96k/192k）生成，RBJ 钟形的 f/fs 归一化让带宽随设备率变化，
// V-Shape 20k 一度差 9 dB、Pop 10k 差 9.5 dB。
//
// 本文件锁定两条不变式：
//   1. 设备率 → 工作率的映射与 jdspController.c 的 JamesDSPInit 一致。
//   2. 同一组中心/增益/Q 在任何设备率下经 AppModel 下发的 eq.curve
//      必须完全相同（共享 48k 参考率），否则预设会随设备率变声。
//
// TST2-43：旧版在测试内复刻 _pushEqCurve 的频率轴（eqAxisFor 副本）
// 再调 eqTargetGains 自证；生产改回按设备率生成曲线也全绿。现经
// AppModel 真实下发路径捕获曲线串比对（见 _captureCurve）。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart' show AuraDspLib;
import 'package:flutter_test/flutter_test.dart';

/// 在 [deviceRate] 下经生产下发路径生成 eq.curve 并捕获其内容。
///
/// sentStrParamsForTesting 只记 id+长度，曲线内容的可观测面是
/// currentEqCurveSignature（待下发的 pending 曲线）。eq.curve 有
/// 50ms 节流：先推一条 pop 曲线占住节流窗口，紧接着（同一同步块）
/// 推目标增益，目标曲线必然留在 pending 里可读；随后轮询下发记录
/// 确认它真的被尾部补发（长度与捕获串一致），超时判红。
Future<String> _captureCurve(int deviceRate, List<double> gains) async {
  final dir = Directory.systemTemp.createTempSync('auradsp_eq_rate_test');
  ConfigManager.baseDirOverride = dir.path;
  final m = AppModel(testing: true);
  try {
    m.config.sampleRate = deviceRate;
    expect(m.engineRate, deviceRate, reason: '前提：引擎率跟随配置值');
    m.applyEqPreset('pop');
    m.sentStrParamsForTesting.clear();
    m.applyEqGains(gains);
    final curve = m.currentEqCurveSignature;
    expect(curve, isNotNull,
        reason: '节流窗口内目标曲线应留在 pending 可观测');
    // 条件轮询尾部补发（50ms 节流），带超时判红，不固定 sleep。
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (true) {
      final sent = m.sentStrParamsForTesting
          .where((e) => e['id'] == 'eq.curve')
          .toList();
      if (sent.isNotEmpty) {
        expect(sent.last['len'], curve!.length,
            reason: '实际下发的 eq.curve 长度必须与捕获曲线一致');
        return curve;
      }
      if (DateTime.now().isAfter(deadline)) {
        fail('eq.curve 在 3s 内未下发（deviceRate=$deviceRate）');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  } finally {
    m.dispose();
    ConfigManager.baseDirOverride = null;
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

void main() {
  test('设备率 → 引擎工作率映射与 JamesDSPInit 一致', () {
    const expected = <int, int>{
      0: 48000,
      22050: 44100,
      32000: 48000,
      44100: 44100,
      48000: 48000,
      88200: 44100,
      96000: 48000,
      176400: 44100,
      192000: 48000,
    };
    expected.forEach((device, work) {
      expect(
        eqWorkingRateFor(device),
        work,
        reason: '${device}Hz 设备的 DSP 工作率应为 ${work}Hz',
      );
    });
  });

  test('同一组 EQ 增益在 44.1/48/96/192k 下下发的 eq.curve 逐字一致',
      () async {
    // V-Shape 的 15 段增益；16 kHz +7 dB 是原先漂移最大的频带。
    const gains = <double>[
      1.4, 0.9, -0.1, -1.2, -2.5, -2.6, -1.0, 0.1, 0.2, //
      0.4, 1.1, 2.0, 2.8, 3.8, 7.0,
    ];

    final reference = await _captureCurve(48000, gains);
    // 曲线形状自检：eqm 前缀 + 20Hz 起点 + 15 段 + 20kHz 终点。
    final parts = reference.split(';');
    expect(parts.first, startsWith('eqm:'));
    expect(parts.length, 1 + 17, reason: '前缀 + 17 个频点');
    expect(parts[1], startsWith('20.0:'));
    expect(parts.last, startsWith('20000.0:'));

    for (final rate in <int>[44100, 96000, 192000]) {
      final curve = await _captureCurve(rate, gains);
      expect(
        curve,
        reference,
        reason: '${rate}Hz 下发的目标曲线必须与 48k 逐字一致；'
            '按设备率生成会在高频裙边漂移（A-06）',
      );
    }
  });

  test('16 kHz 频带在 20 kHz 的目标增益固定按 48k 参考率', () {
    // 16k +7 dB / Q=1.414 的裙边在 20k：48k 参考率约 +1.109 dB，
    // 若误按 44.1k 工作率计算会掉到 +0.456 dB（差 0.65 dB），
    // 这正是共享参考率要消除的跨率漂移。
    final g = eqTargetGains(
      targetFreqs: const <double>[20000.0],
      centers: const <double>[16000.0],
      peakGains: const <double>[7.0],
      qs: const <double>[1.414],
      sampleRate: eqTargetReferenceRate,
    );
    expect(g.single, closeTo(1.109, 0.02));
    expect(eqTargetReferenceRate, 48000);
  });

  test('响应探针上限：高采样率均为 20 kHz，低采样率受 Nyquist 约束', () {
    // 直接钉生产 responseFMax 的返回值（旧版在测试内做 math.min
    // 组合复刻 _scheduleEqResponse 的合成式，TST2-43）。
    // 缺口登记：_scheduleEqResponse 里 min(工作率上限, 设备率上限)
    // 的合成无测试接缝（探针需原生库），该组合本身未受测；
    // 此处钉住其两个输入的精确值，合成式退化为单边时靠代码审查。
    for (final rate in <int>[44100, 48000, 96000, 192000]) {
      expect(
        AuraDspLib.responseFMax(sampleRate: eqWorkingRateFor(rate)),
        closeTo(20000.0, 1e-9),
        reason: '${rate}Hz 工作域的响应探针应覆盖到 20k',
      );
      expect(
        AuraDspLib.responseFMax(sampleRate: rate),
        closeTo(20000.0, 1e-9),
        reason: '${rate}Hz 设备侧上限同为 20k',
      );
    }
    // 32k 设备：工作域 48k 上限 20k，但设备 Nyquist 只到 16k，
    // 设备侧上限必须精确收窄到 16000*0.999。
    expect(
      AuraDspLib.responseFMax(sampleRate: eqWorkingRateFor(32000)),
      closeTo(20000.0, 1e-9),
    );
    expect(
      AuraDspLib.responseFMax(sampleRate: 32000),
      closeTo(15984.0, 1e-9),
    );
  });
}
