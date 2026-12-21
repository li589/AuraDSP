// comp_transfer_curve_test.dart — 压缩器传输曲线（M-20 / APP2-53，2026-12-20）。
//
// 两件事：
//  1. mix 必须在线性幅度域混合（与引擎 dynamic.c processfftCompdB 同式）。此前
//     在 dB 域线性混合，并行压缩叠深压时偏差可达数 dB，而曲线是用户唯一的
//     可视化反馈。此前这条增益律只有画笔私有方法，没有任何测试。
//  2. 曲线 / 填充 / 小球必须裁剪在绘图区内：y 标度是 −48..0 dBFS，makeup 较大
//     时输出超出 0 dBFS，此前会画出绘图区上沿。
import 'dart:math' as math;

import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/effects/compressor_ui_contract.dart';
import 'package:auradsp_app/features/effects_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double _f(double x, {double mix = 1, double makeup = 0, double t = -18, double ratio = 4, double knee = 0, double w = -1}) =>
    compTransferDb(x, threshold: t, ratio: ratio, knee: knee, bandWeight: w, mix: mix, makeup: makeup);

/// 记录全部调用的画布：`Canvas` 的方法都返回 void，noSuchMethod 足以充当替身。
class _SpyCanvas implements Canvas {
  final calls = <Invocation>[];
  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation);
    return null;
  }
}

Widget _compApp(AppModel model) {
  model.setCompEnabled(true);
  model.setEffectsCategory('core');
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: withAuraExtension(ThemeData.dark(), auraDark),
    home: Scaffold(body: EffectsPage(model: model)),
  );
}

CustomPainter _curvePainter(WidgetTester tester) {
  for (final e in find.byType(CustomPaint).evaluate()) {
    final p = (e.widget as CustomPaint).painter;
    if (p != null && p.runtimeType.toString() == '_CompressorPainter') return p;
  }
  fail('compressor scope painter not found');
}

/// 用替身画布跑一遍 paint，返回 (调用序列, 绘图区矩形)。
(List<Invocation>, Rect) _paint(WidgetTester tester) {
  final spy = _SpyCanvas();
  _curvePainter(tester).paint(spy, const Size(400, 130));
  final i = spy.calls.indexWhere((c) => c.memberName == #clipRect);
  expect(i, greaterThan(0), reason: '传输曲线必须裁剪在绘图区内（clipRect）');
  return (spy.calls, spy.calls[i].positionalArguments[0] as Rect);
}

void main() {
  group('传输曲线增益律（compTransferDb）', () {
    test('mix = 1：只有 wet 路径——过阈值后 x + 超出量 × (1 − 1/ratio) × 权重', () {
      expect(_f(0), closeTo(-13.5, 1e-9), reason: 'T=−18、ratio 4：超出 18 dB 衰减 13.5 dB');
      expect(_f(-6), closeTo(-15, 1e-9), reason: '超出 12 dB 衰减 9 dB');
      expect(_f(-30), closeTo(-30, 1e-9), reason: '低于阈值 1:1');
      expect(_f(-18), closeTo(-18, 1e-9), reason: '阈值处连续');
    });

    test('mix = 0：恒为 1:1（引擎的显式分支）', () {
      for (final x in [-48.0, -18.0, -6.0, 0.0]) {
        expect(_f(x, mix: 0), closeTo(x, 1e-12));
      }
    });

    test('0 < mix < 1：线性幅度域混合，与引擎的增益式逐点相等', () {
      // x = 0、y = −13.5：0.5·1 + 0.5·10^(−13.5/20) → −4.36 dB。
      // 旧实现按 dB 域混合会得到 (0 + −13.5)/2 = −6.75 dB。
      final v = _f(0, mix: 0.5);
      expect(v, closeTo(-4.356, 0.005));
      expect((v + 6.75).abs(), greaterThan(1.5), reason: '不得退回 dB 域混合');
      for (final x in [-48.0, -30.0, -18.0, -9.0, 0.0]) {
        for (final mix in [0.1, 0.5, 0.9]) {
          final gainDb = compCompressedDb(x, threshold: -18, ratio: 4, knee: 0, bandWeight: -1) - x;
          final engine = x + 20 * math.log((1 - mix) + mix * math.pow(10.0, gainDb / 20.0)) / math.ln10;
          expect(_f(x, mix: mix), closeTo(engine, 1e-9), reason: 'x=$x mix=$mix');
        }
      }
    });

    test('软膝：T ± knee/2 处取值连续；膝区外与硬膝一致；膝区内介于两者之间', () {
      for (final edge in [-21.0, -15.0]) {
        final lo = _f(edge - 1e-7, knee: 6);
        final hi = _f(edge + 1e-7, knee: 6);
        expect((lo - hi).abs(), lessThan(1e-5), reason: '边界 $edge 处不得跳变');
      }
      for (final x in [-48.0, -24.0, -12.0, 0.0]) {
        expect(_f(x, knee: 6), closeTo(_f(x, knee: 0), 1e-9), reason: 'x=$x 膝区外');
      }
      // 膝区内的性质：衰减量（x − 输出）非负且随输入单调不减；阈值处恰为
      // (knee/8)·k（引擎二次式在 t = knee/2 的取值）。软膝在 T 以下就已开始
      // 衰减、在 T 以上衰减得比硬膝少——所以不能拿「介于 1:1 与硬膝之间」当判据。
      var prevGr = 0.0;
      for (var x = -21.0; x <= -12.0 + 1e-9; x += 0.5) {
        final gr = x - _f(x, knee: 6);
        expect(gr, greaterThanOrEqualTo(-1e-12), reason: 'x=$x 压缩方向不得变成增益');
        expect(gr, greaterThanOrEqualTo(prevGr - 1e-12), reason: 'x=$x 衰减量单调不减');
        prevGr = gr;
      }
      expect(-18 - _f(-18, knee: 6), closeTo(6.0 / 8.0 * 0.75, 1e-12), reason: '阈值处 = (knee/8)·k');
    });

    test('权重 0 或 ratio = 1：1:1；正权重朝扩展方向', () {
      for (final x in [-18.0, 0.0]) {
        expect(_f(x, w: 0), closeTo(x, 1e-12));
        expect(_f(x, ratio: 1), closeTo(x, 1e-12));
      }
      expect(_f(0, w: 1), closeTo(13.5, 1e-9), reason: 'T=−18、ratio 4、权重 +1：+13.5 dB');
    });

    test('makeup 在混合之后按 dB 相加', () {
      for (final mix in [0.0, 0.5, 1.0]) {
        expect(_f(-6, mix: mix, makeup: 6), closeTo(_f(-6, mix: mix) + 6, 1e-9));
      }
    });
  });

  testWidgets('曲线 / 填充 / 小球裁剪在绘图区内；makeup 大时输出超出 y 标度也不出界', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    // makeup 取上限 +6 dB，阈值抬到 −6 dBFS：0 dBFS 输入处衰减 4.5 dB，
    // 加 makeup 后输出 +1.5 dB——超出绘图区上沿（0 dBFS）。
    model
      ..setCompThreshold(-6.0)
      ..setCompRatio(4.0)
      ..setCompOutputGain(6.0);
    await tester.pumpWidget(_compApp(model));
    await tester.pump();

    // 前提：这条曲线确实超出了 y 标度（否则 clip 无从体现）。
    final p = _curvePainter(tester) as dynamic;
    final outAtZero = compTransferDb(
      0,
      threshold: p.threshold as double,
      ratio: p.ratio as double,
      knee: p.knee as double,
      bandWeight: p.bandWeight as double,
      mix: p.mix as double,
      makeup: p.makeup as double,
    );
    expect(outAtZero, greaterThan(0.0), reason: '前提：0 dBFS 输入的曲线输出超出 y 标度');

    // 热输入让小球出现
    model.vizHub.levelL.value = -1.0;
    model.vizHub.levelR.value = -1.0;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    final (calls, clipRect) = _paint(tester);
    final names = [for (final c in calls) c.memberName];
    final clipAt = names.indexOf(#clipRect);
    final restoreAt = names.indexOf(#restore);

    expect(names[clipAt - 1], #save, reason: 'clip 必须与 save 成对，否则裁剪会泄漏到右侧 GR 表');
    expect(restoreAt, greaterThan(clipAt));
    // 绘图区：x ∈ [leftPad, leftPad + pw]，y ∈ [topPad, topPad + ph]。
    // pw = (400 − meterWidth 36 − 10) − leftPad 26 − rightPad 4 = 324；ph = 130 − 8 − 18 = 104。
    expect(clipRect, const Rect.fromLTWH(26, 8, 324, 104));

    // 填充与曲线都在裁剪之内
    final paths = [for (var i = 0; i < calls.length; i++) if (names[i] == #drawPath) i];
    expect(paths.length, 2, reason: '填充 + 曲线');
    for (final i in paths) {
      expect(i > clipAt && i < restoreAt, isTrue, reason: 'drawPath 必须在 clip 内');
    }
    // 小球（光晕 / 主体 / 高光 = 3 个圆）也在裁剪之内
    final circles = [for (var i = 0; i < calls.length; i++) if (names[i] == #drawCircle) i];
    expect(circles.length, 3, reason: '前提：热输入下小球已出现');
    for (final i in circles) {
      expect(i > clipAt && i < restoreAt, isTrue, reason: '小球必须画在 clip 内');
    }
    // 裁剪之外还有后续绘制（分隔线与 GR 表不被裁剪影响）
    expect(names.sublist(restoreAt + 1), contains(#drawRRect), reason: 'GR 表在 clip 之后绘制');

    // 前提成立：这条曲线确实超出了 y 标度（否则 clip 无从体现）。
    // 曲线是第二条 drawPath；其终点（0 dBFS 输入处）位于绘图区上沿之上。
    final curve = calls[paths[1]].positionalArguments[0] as Path;
    final metric = curve.computeMetrics().first;
    final end = metric.getTangentForOffset(metric.length)!.position;
    expect(end.dy, lessThan(clipRect.top), reason: 'makeup +6 时曲线终点应在绘图区上沿之上');
  });

  testWidgets('默认状态（输出不超界）同样带 clip，画笔行为不变', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(_compApp(model));
    await tester.pump();
    final (calls, _) = _paint(tester);
    final names = [for (final c in calls) c.memberName];
    expect(names.where((n) => n == #clipRect).length, 1);
    expect(names.where((n) => n == #save).length, names.where((n) => n == #restore).length,
        reason: 'save/restore 必须成对');
    // 默认 mix = 1、无 makeup：1:1 段的输出等于输入
    expect(_f(-30), closeTo(-30, 1e-9));
  });
}
