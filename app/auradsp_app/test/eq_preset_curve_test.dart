// C4：预设的 EQ 曲线必须按**频率**跨采样率/跨段数迁移。
//
// 缺陷背景：snapshot 写出 'frequencies'，apply 却只按 bandsCount 重建网格
// 再按下标灌 gains。预设保存于 48k/31 段，载回到 24k/15 段时，
// 第 i 个增益会贴到完全不同的频点上 —— 曲线形状被彻底打乱。
//
// TST2-43：旧版在测试内复刻最近邻重映射（remap 副本），生产退回
// 按下标灌增益也全绿。现全部穿透生产入口：AppModel.applyEqCurve
// 与 PresetLibrary.snapshot/apply，断言落到 model.eqGains 的实值。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

/// 与真实用户目录隔离的 AppModel（构造会读写配置与会话）。
void _withIsolatedModel(void Function(AppModel m) body) {
  final dir = Directory.systemTemp.createTempSync('auradsp_eq_preset_test');
  ConfigManager.baseDirOverride = dir.path;
  final m = AppModel(testing: true);
  try {
    body(m);
  } finally {
    m.dispose();
    ConfigManager.baseDirOverride = null;
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

void main() {
  test('网格一致时 applyEqCurve 逐点还原（无损）且钳到 ±18', () {
    _withIsolatedModel((m) {
      final grid = eqGridFor(15, 48000);
      expect(m.eqFrequencies, grid, reason: '前提：默认 15 段/48k 网格');
      final gains = List<double>.generate(grid.length, (i) => (i - 7) * 1.5);
      m.applyEqCurve(grid, gains);
      for (var i = 0; i < grid.length; i++) {
        expect(m.eqGains[i], closeTo(gains[i], 1e-9),
            reason: '第 $i 点在网格一致时必须原样保留');
      }
      // 越界增益经生产钳位，不得原样落进 eqGains。
      m.applyEqCurve(grid, List<double>.filled(grid.length, 99.0));
      expect(m.eqGains.every((g) => g == 18.0), isTrue);
    });
  });

  test('从 31 段/48k 载到 15 段/48k，增益按频率对齐而非按下标', () {
    _withIsolatedModel((m) {
      final srcF = eqGridFor(31, 48000);
      final srcG = List<double>.generate(srcF.length, (i) => i * 0.5 - 7.0);
      final dstF = eqGridFor(15, 48000);
      expect(m.eqFrequencies, dstF);

      // 前提（oracle 依据）：15 段网格是 31 段网格的真子集，
      // 每点期望值 = 源曲线在同一频率上的增益（精确查表，
      // 不是复刻生产的最近邻算法）。
      for (final f in dstF) {
        expect(srcF.contains(f), isTrue,
            reason: '$f Hz 应同时存在于 31 段与 15 段网格');
      }

      m.applyEqCurve(srcF, srcG);
      for (var i = 0; i < dstF.length; i++) {
        expect(m.eqGains[i], closeTo(srcG[srcF.indexOf(dstF[i])], 1e-9),
            reason: '${dstF[i]} Hz 应取源曲线同频增益；'
                '按下标灌入会取到 ${srcG[i]}');
      }
      // 判别力自检：首点按下标与按频率的期望确实不同。
      expect(srcG[0], isNot(closeTo(m.eqGains[0], 1e-9)));
    });
  });

  test('预设 snapshot/apply 跨采样率（48k/31 段 → 24k）：只裁高频段', () {
    _withIsolatedModel((m) {
      m.setEqBandsCount(31);
      final srcF = eqGridFor(31, 48000);
      expect(m.eqFrequencies, srcF);
      final srcG = List<double>.generate(srcF.length, (i) => i * 0.5 - 7.0);
      m.applyEqGains(srcG);
      final snap = PresetLibrary.snapshot(m, name: '__eq_cross_rate__');
      final eq = snap.params['eq'] as Map;
      expect(eq['frequencies'], srcF, reason: 'snapshot 必须写出频点表');
      expect(eq['gains'], srcG);

      // 设备换到 24k 且当前 15 段，再载入该预设：apply 先按
      // eqBandsCount 在 24k 下重建网格（裁掉 Nyquist 以上频带），
      // 再经 postApply 的 applyEqCurve 按频率落增益。
      m.config.sampleRate = 24000;
      m.setEqBandsCount(15);
      PresetLibrary.apply(m, snap);

      final dstF = eqGridFor(31, 24000);
      expect(dstF.length, lessThan(srcF.length));
      expect(m.eqFrequencies, dstF, reason: '网格按 24k 裁剪');
      expect(m.eqGains.length, dstF.length);
      for (var i = 0; i < dstF.length; i++) {
        expect(m.eqGains[i], closeTo(srcG[i], 1e-9),
            reason: '第 $i 点（${dstF[i]} Hz）增益不得因采样率变化移位');
      }
    });
  });

  test('极窄网格（16kHz 采样率）applyEqCurve 也不得错位', () {
    _withIsolatedModel((m) {
      m.config.sampleRate = 16000;
      m.setEqBandsCount(31);
      final dstF = eqGridFor(31, 16000);
      expect(m.eqFrequencies, dstF);
      expect(dstF, isNotEmpty);

      final srcF = eqGridFor(31, 48000);
      final srcG = List<double>.generate(srcF.length, (i) => (i % 5) * 2.0 - 4.0);
      m.applyEqCurve(srcF, srcG);
      for (var i = 0; i < dstF.length; i++) {
        expect(m.eqGains[i], closeTo(srcG[i], 1e-9),
            reason: '第 $i 点（${dstF[i]} Hz）只裁尾部、不得移位');
      }
    });
  });

  test('预设频率与目标网格无交集时取最近频点而非崩溃/NaN', () {
    _withIsolatedModel((m) {
      // 当前网格最高 16k，源频点全在其上方：最近者恒为 18k 的 +6。
      m.applyEqCurve(const <double>[18000, 19000], const <double>[6, 3]);
      expect(m.eqGains.length, m.eqFrequencies.length);
      expect(m.eqGains.every((g) => g == 6.0), isTrue,
          reason: '无交集时应取最接近者，不应产生 NaN 或越界值');
    });
  });

  test('等比网格的频率严格升序（重映射的前提）', () {
    for (final sr in <int>[48000, 44100, 32000, 24000, 16000]) {
      for (final n in <int>[7, 10, 15, 31]) {
        final g = eqGridFor(n, sr);
        for (var i = 1; i < g.length; i++) {
          expect(g[i], greaterThan(g[i - 1]),
              reason: '$n 段 @ ${sr}Hz 第 $i 点未升序');
        }
      }
    }
  });
}
