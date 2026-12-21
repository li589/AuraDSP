// dyneq_curve_test.dart — DynEQ 频响曲线（APP2-53，批 D2，2026-12-20）。
//
// 卡片曲线此前是与引擎无关的近似式：shelf 不含 Q，threshold 完全不参与——调
// lowQ/highQ/threshold 时图上一动不动（所见非所调）。纯函数按引擎
// dsp/dsp_dyneq.cpp 的 RBJ 系数算幅频，这里钉住它的解析性质；再用真卡片钉住
// 「Q/threshold 确实进了画笔，且变化会触发重绘」。
import 'dart:math' as math;

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/dyneq_curve.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const double _fs = 48000.0;

DyneqBand _band(
  DyneqBandKind kind, {
  bool on = true,
  required double freq,
  double q = 0.707,
  double gain = 0.0,
  double range = 6.0,
  double threshold = -30.0,
}) =>
    DyneqBand(
      kind: kind,
      on: on,
      freq: freq,
      q: q,
      gain: gain,
      range: range,
      threshold: threshold,
    );

double _maxOf(double Function(double) f, double lo, double hi) {
  var m = -double.infinity;
  for (var i = 0; i <= 2000; i++) {
    final v = f(lo * math.pow(hi / lo, i / 2000));
    if (v > m) m = v;
  }
  return m;
}

CustomPainter _curvePainter(WidgetTester tester) {
  for (final e in find.byType(CustomPaint).evaluate()) {
    final p = (e.widget as CustomPaint).painter;
    if (p != null && p.runtimeType.toString() == '_DynamicEqPainter') return p;
  }
  fail('DynEQ 曲线画笔未找到');
}

Widget _app(AppModel model) {
  model
    ..setDyneqEnabled(true)
    ..setEffectsCategory('core');
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: withAuraExtension(ThemeData.dark(), auraDark),
    home: Scaffold(body: EffectsPage(model: model)),
  );
}

void main() {
  group('静态响应 = 引擎的 RBJ 幅频', () {
    test('low shelf：远低于中心频 → 静态增益；远高于 → 0 dB', () {
      final b = _band(DyneqBandKind.lowShelf, freq: 120, gain: 12);
      expect(dyneqBandStaticDb(b, 10, _fs), closeTo(12, 0.06));
      expect(dyneqBandStaticDb(b, 8000, _fs), closeTo(0, 0.05));
    });

    test('high shelf 对称：低频 0 dB，高频 → 静态增益（负增益同样成立）', () {
      final b = _band(DyneqBandKind.highShelf, freq: 4000, gain: -6);
      expect(dyneqBandStaticDb(b, 20, _fs), closeTo(0, 0.01));
      expect(dyneqBandStaticDb(b, 18000, _fs), closeTo(-6, 0.05));
    });

    test('RBJ shelf 的中心频处恒为半增益（与 S 无关）', () {
      for (final kind in [DyneqBandKind.lowShelf, DyneqBandKind.highShelf]) {
        for (final s in [0.5, 0.707, 2.0]) {
          final f0 = kind == DyneqBandKind.lowShelf ? 200.0 : 2000.0;
          expect(dyneqBandStaticDb(_band(kind, freq: f0, q: s, gain: 12), f0, _fs),
              closeTo(6, 1e-6), reason: '$kind S=$s');
        }
      }
    });

    test('shelf Q（斜率 S）改变过渡带形状；S=2 有过冲、S=0.5 没有', () {
      for (final kind in [DyneqBandKind.lowShelf, DyneqBandKind.highShelf]) {
        final f0 = kind == DyneqBandKind.lowShelf ? 200.0 : 2000.0;
        final steep = _band(kind, freq: f0, q: 0.5, gain: 12);
        final gentle = _band(kind, freq: f0, q: 2.0, gain: 12);
        for (final f in [f0 / 2, f0 * 2]) {
          expect(
              (dyneqBandStaticDb(steep, f, _fs) - dyneqBandStaticDb(gentle, f, _fs))
                  .abs(),
              greaterThan(1.0),
              reason: '$kind @${f}Hz：两种 S 必须画出不同的曲线');
        }
        final lo = kind == DyneqBandKind.lowShelf ? 20.0 : f0;
        final hi = kind == DyneqBandKind.lowShelf ? f0 : 20000.0;
        expect(_maxOf((f) => dyneqBandStaticDb(steep, f, _fs), lo, hi),
            lessThan(12.0), reason: '$kind S=0.5 通带不过冲');
        expect(_maxOf((f) => dyneqBandStaticDb(gentle, f, _fs), lo, hi),
            greaterThan(13.0), reason: '$kind S=2 通带有过冲');
      }
    });

    test('bell：中心频处恰为增益；Q 越大越窄', () {
      final q1 = _band(DyneqBandKind.bell, freq: 1000, q: 1, gain: 9);
      final q4 = _band(DyneqBandKind.bell, freq: 1000, q: 4, gain: 9);
      expect(dyneqBandStaticDb(q1, 1000, _fs), closeTo(9, 1e-6));
      expect(dyneqBandStaticDb(q4, 1000, _fs), closeTo(9, 1e-6));
      expect(dyneqBandStaticDb(q1, 2000, _fs), closeTo(2.86, 0.02));
      expect(dyneqBandStaticDb(q4, 2000, _fs), closeTo(0.28, 0.02));
    });

    test('关闭的段恒为 0 dB（静态与动态）', () {
      final b = _band(DyneqBandKind.bell, on: false, freq: 1000, q: 1, gain: 9);
      expect(dyneqBandStaticDb(b, 1000, _fs), 0.0);
      expect(dyneqBandDynamicDb(b, 1000, _fs), 0.0);
    });
  });

  group('动态曲线随 threshold 变化', () {
    test('满刻度交叉淡化权重 = 1 − 10^(thr/20)，钳到 [0,1]', () {
      expect(dyneqEngagementOver(0.0), 0.0);
      expect(dyneqEngagementOver(-6.0206), closeTo(0.5, 1e-3));
      expect(dyneqEngagementOver(-30.0), closeTo(0.96838, 1e-4));
      expect(dyneqEngagementOver(-60.0), closeTo(0.999, 1e-3));
      expect(dyneqEngagementOver(5.0), 0.0, reason: '正值按 0 dB 钳位');
      expect(dyneqEngagementOver(-1000.0), closeTo(0.999, 1e-3), reason: '按 −60 dB 钳位');
    });

    test('阈值 −60 dB：动态曲线 ≈ 衰减路径 H(g − range)', () {
      final b = _band(DyneqBandKind.bell, freq: 1000, q: 1, gain: 0, threshold: -60);
      expect(dyneqBandDynamicDb(b, 1000, _fs), closeTo(-6, 0.02));
    });

    test('阈值越接近 0 dBFS，动态曲线离静态曲线越近；0 dB 时两者重合', () {
      final depths = <double>[];
      for (final thr in [-60.0, -30.0, -12.04, -6.0206, 0.0]) {
        final b = _band(DyneqBandKind.bell, freq: 1000, q: 1, threshold: thr);
        depths.add(dyneqBandDynamicDb(b, 1000, _fs));
      }
      expect(depths[1], closeTo(-5.731, 0.01));
      expect(depths[2], closeTo(-4.070, 0.01));
      expect(depths[3], closeTo(-2.492, 0.01));
      expect(depths[4], 0.0, reason: 'thr = 0 dBFS 时 over = 0，动态路径永不触发');
      for (var i = 1; i < depths.length; i++) {
        expect(depths[i], greaterThan(depths[i - 1]), reason: '阈值升高 → 动态深度变浅');
      }
    });

    test('大 range 的动态曲线不被 -12 dB 截断（与引擎 g - range 一致，Codex 评审 P2）', () {
      // 引擎：g=0、range=24 → 动态路径系数按 -24 dB 算；threshold=-60 → over=0.999。
      final b = _band(DyneqBandKind.bell,
          freq: 1000, q: 1, gain: 0, range: 24, threshold: -60);
      final dyn = dyneqBandDynamicDb(b, 1000, _fs);
      expect(dyn, lessThan(-20.0),
          reason: '旧实现钳到 -12 dB 会画出 -12（比引擎实际衰减浅一倍）');
      // 线性幅度交叉：1 + 0.999 * (10^(-24/20) - 1) → 约 -23.87 dB
      expect(dyn, closeTo(-23.87, 0.05));
      // 同样输入下静态路径仍是 gain（0 dB）。
      expect(dyneqBandStaticDb(b, 1000, _fs), closeTo(0, 1e-6));
    });

    test('静态路径的 gain 仍按引擎参数域钳到 [-12, 12]', () {
      final b = _band(DyneqBandKind.bell, freq: 1000, q: 1, gain: -24);
      expect(dyneqBandStaticDb(b, 1000, _fs), closeTo(-12, 1e-3));
    });

    test('range = 0 时动态曲线与静态曲线重合，与阈值无关', () {
      for (final thr in [-60.0, -6.0, 0.0]) {
        final b = _band(DyneqBandKind.lowShelf,
            freq: 200, q: 0.707, gain: 9, range: 0, threshold: thr);
        for (final f in [20.0, 200.0, 2000.0]) {
          expect(dyneqBandDynamicDb(b, f, _fs), closeTo(dyneqBandStaticDb(b, f, _fs), 1e-9));
        }
      }
    });

    test('极端参数下全程有限（无 NaN/Inf）', () {
      for (final (kind, f0) in [
        (DyneqBandKind.lowShelf, 500.0),
        (DyneqBandKind.bell, 8000.0),
        (DyneqBandKind.highShelf, 20000.0),
      ]) {
        for (final q in [0.3, 0.5, 10.0, 2.0]) {
          for (final g in [-12.0, 12.0]) {
            for (final rate in [44100.0, 48000.0, 96000.0, 192000.0]) {
              final b = _band(kind, freq: f0, q: q, gain: g, range: 24, threshold: -60);
              for (var i = 0; i <= 200; i++) {
                final f = 20.0 * math.pow(1000.0, i / 200);
                expect(dyneqBandStaticDb(b, f, rate).isFinite, isTrue);
                expect(dyneqBandDynamicDb(b, f, rate).isFinite, isTrue);
              }
            }
          }
        }
      }
    });
  });

  testWidgets('卡片把 shelf Q / threshold / 采样率接进画笔，变化即触发重绘', (tester) async {
    tester.view.physicalSize = const Size(1280, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model
      ..setDyneqLowQ(1.4)
      ..setDyneqLowThreshold(-11)
      ..setDyneqMidThreshold(-22)
      ..setDyneqHighQ(0.6)
      ..setDyneqHighThreshold(-33);
    await tester.pumpWidget(_app(model));
    await tester.pumpAndSettle();

    final p0 = _curvePainter(tester) as dynamic;
    expect(p0.lowQ, 1.4, reason: 'lowQ 必须进画笔');
    expect(p0.lowThreshold, -11);
    expect(p0.midThreshold, -22);
    expect(p0.highQ, 0.6);
    expect(p0.highThreshold, -33);
    expect(p0.sampleRate, model.engineRate);

    // 同状态重建：不重绘
    await tester.pumpWidget(_app(model));
    final p1 = _curvePainter(tester);
    expect(p1.shouldRepaint(p0 as CustomPainter), isFalse);

    // 逐个改动：每个都必须触发重绘（漏一个 = 那个滑块拖动时曲线不动）
    final cases = <(String, void Function())>[
      ('lowQ', () => model.setDyneqLowQ(0.8)),
      ('lowThreshold', () => model.setDyneqLowThreshold(-9)),
      ('midThreshold', () => model.setDyneqMidThreshold(-20)),
      ('highQ', () => model.setDyneqHighQ(0.9)),
      ('highThreshold', () => model.setDyneqHighThreshold(-31)),
    ];
    for (final (name, mutate) in cases) {
      final before = _curvePainter(tester);
      mutate();
      await tester.pump();
      await tester.pump();
      final after = _curvePainter(tester);
      expect(after.shouldRepaint(before), isTrue, reason: '改 $name 必须触发重绘');
      expect(after.runtimeType.toString(), '_DynamicEqPainter');
    }
  });
}
