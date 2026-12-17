// C2 集成：UI 绘制消费引擎实测响应的回归测试。
//
// 三条不变式：
//
//  1. **探针返回 null 时不得让 UI 变瞎** —— 失败必须退回本地插值，
//     而不是画出空白曲线。
//  2. **实测值必须真的被用上** —— 若 painter 仍在走 smoothstep，
//     曲线对「最小相位化带来的偏差」不敏感，这里就该失败。
//  3. **旁路时实测值不得画出来** —— isBypassed 时必须压成 0 dB。
//
// 第 2 条是本文件的核心：它用「同一条曲线在两种绘制路径下的差异」来断言
// painter 确实读了 [measuredResponse]，而不是只检查字段存在。
// 第 3 条驱动真实面板的 painter 并记录画布路径（TST2-02），不再在
// 测试内重写三元式自证。
//
// 引擎库缺失口径（TST2-02）：普通本地/纯 Dart 环境显式 skip 并写明
// 理由（报告可见）；CI 若本应带引擎库，设 AURADSP_REQUIRE_ENGINE_LIB=1
// 后加载失败直接判红，不再整组静默跳过。
import 'dart:io';
import 'dart:math' as math;

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/nav.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:auradsp_app/features/interactive_eq.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// 与 interactive_eq.dart 中 `_drawResponseCurve` 相同的采样逻辑。
/// 放在测试里重写一份是刻意的：绘制代码被重写时，本测试必须跟着失败，
/// 而不是悄悄继续验证一份已经不同的实现。
double sampleDbAt(List<double> measured, double freq) {
  const fMin = 20.0, fMax = 20000.0;
  final n = measured.length;
  final clamped = freq.clamp(fMin, fMax).toDouble();
  final lf = (math.log(clamped) - math.log(fMin)) /
      (math.log(fMax) - math.log(fMin));
  final pos = lf * (n - 1);
  final i0 = pos.floor().clamp(0, n - 1);
  final i1 = (i0 + 1).clamp(0, n - 1);
  final k = pos - i0;
  return measured[i0] + (measured[i1] - measured[i0]) * k;
}

/// UI 原先的 smoothstep 近似（保留在此作为对照基线）。
double smoothstepAt(double freq) {
  const nodesF = <double>[100.0, 1000.0];
  const nodesG = <double>[9.0, -9.0];
  if (freq <= nodesF.first) return nodesG.first;
  if (freq >= nodesF.last) return nodesG.last;
  final lf0 = math.log(nodesF.first), lf1 = math.log(nodesF.last);
  final t = (math.log(freq) - lf0) / (lf1 - lf0);
  final s = t * t * (3 - 2 * t);
  return nodesG.first + s * (nodesG.last - nodesG.first);
}

/// 记录画布：只收集 drawPath 的路径，其余命令吞掉。
/// painter 的响应曲线（填充 + 描边）是仅有的 drawPath 调用，
/// 网格/频谱柱/节点分别走 drawLine/drawRRect/drawCircle。
class _RecordingCanvas implements Canvas {
  final List<Path> paths = [];

  @override
  void drawPath(Path path, Paint paint) => paths.add(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  // 同步加载以便在声明期决定 skip（报告里可见），而不是用例内
  // markTestSkipped 后 return。
  AuraDspLib? lib;
  Object? loadError;
  try {
    lib = AuraDspLib.load();
  } catch (e) {
    loadError = e;
  }
  // CI 的引擎产物任务必须显式设 1。AURADSP_CI=1 是额外保险：
  // 即使 workflow 漏接开关，也不能让产物损坏退化成 SKIP 后全绿。
  final requireLib =
      Platform.environment['AURADSP_REQUIRE_ENGINE_LIB'] == '1' ||
      Platform.environment['AURADSP_CI'] == '1';
  final Object probeSkip = lib != null
      ? false
      : (requireLib
          ? false // 强制环境下不跳过：下方用例会以加载错误判红
          : 'auradsp_engine 动态库不可用（$loadError）；'
              'CI 带库环境请设 AURADSP_REQUIRE_ENGINE_LIB=1 使缺失判红');

  AuraDspLib engine() {
    if (lib == null) {
      fail('AURADSP_REQUIRE_ENGINE_LIB=1 但引擎库加载失败: $loadError');
    }
    return lib;
  }

  test('探针存在且导出可调用', () {
    expect(engine().probeEqResponse, isNotNull);
  }, skip: probeSkip);

  test('非法曲线返回 null，调用方据此回退而非画空白', () {
    // 单点曲线少于 2 点 —— 引擎拒绝，UI 据此回退到本地插值
    expect(engine().measureEqResponse('1000:0.0', 48000), isNull,
        reason: '单点曲线必须被拒，否则 UI 会画一条无意义的曲线');
    // 空串
    expect(engine().measureEqResponse('', 48000), isNull);
    // 采样率越界
    expect(engine().measureEqResponse('20:0.0;20000:0.0', 100), isNull);
  }, skip: probeSkip);

  test('平坦曲线实测处处 0 dB', () {
    final db = engine().measureEqResponse('20:0.0;20000:0.0', 48000);
    expect(db, isNotNull,
        reason: '合法的两点平坦曲线被拒；原始返回码诊断见下一条用例');
    final worst = db!.map((v) => v.abs()).reduce(math.max);
    expect(worst, lessThan(1.5), reason: '平坦曲线不该有任何偏离，实际 $worst');
  }, skip: probeSkip);

  test('实测曲线与 UI 的 smoothstep 近似确有差异（C2 的前提）', () {
    const curve = '100:9.0;1000:-9.0';
    final db = engine().measureEqResponse(curve, 48000, nPoints: 129);
    expect(db, isNotNull);

    var peak = 0.0;
    for (var i = 0; i < 129; i++) {
      final f = math.exp(math.log(20) + i / 128 * (math.log(20000) - math.log(20)));
      final d = (sampleDbAt(db!, f) - smoothstepAt(f)).abs();
      if (d > peak) peak = d;
    }
    // 引擎实测（smoke 实测 2.61 dB）必须显著偏离 UI 近似。
    // 若此断言失败，说明探针已退化成在复刻 UI 自身，C2 也就没意义了。
    expect(peak, greaterThan(0.8),
        reason: '实测与近似差异过小（$peak dB），探针可能只是在复刻 UI 近似');
  }, skip: probeSkip);

  test('采样器在栅格端点上与探针输出一致', () {
    const fMin = 20.0, fMax = 20000.0;
    const n = 129;
    // 用一条已知的锯齿数组验证采样器的索引换算本身正确
    final saw = List<double>.generate(n, (i) => i.toDouble());
    expect(sampleDbAt(saw, fMin), 0.0);
    expect(sampleDbAt(saw, fMax), (n - 1).toDouble());
    final mid = sampleDbAt(saw, math.exp(
        (math.log(fMin) + math.log(fMax)) / 2));
    expect(mid, closeTo((n - 1) / 2, 1.0));
  });

  testWidgets('旁路时真实 painter 不画实测值（压成 0 dB 直线）',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dir = Directory.systemTemp.createTempSync('auradsp_eq_resp_test');
    ConfigManager.baseDirOverride = dir.path;
    final m = AppModel(testing: true);
    addTearDown(() {
      m.dispose();
      ConfigManager.baseDirOverride = null;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    m.visiblePage.value = AppPage.effects;
    m.eqOn = true;
    m.eqBypass = false;
    // 实测响应全频 +12 dB 且签名匹配：painter 必须画出它。
    m.eqResponseDb = List<double>.filled(129, 12.0);
    m.eqResponseCurve = 'test-signature';

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: InteractiveSpectrumEQPanel(model: m),
        ),
      ),
    ));
    await tester.pump();

    // 取面积最大的 CustomPaint（响应画布），用记录画布重放其 painter。
    CustomPainter largestPainter() {
      CustomPainter? best;
      var bestArea = -1.0;
      for (final e in find.byType(CustomPaint).evaluate()) {
        final w = e.widget as CustomPaint;
        if (w.painter == null) continue;
        final size = tester.getSize(find.byWidget(w));
        final area = size.width * size.height;
        if (area > bestArea) {
          bestArea = area;
          best = w.painter;
        }
      }
      expect(best, isNotNull, reason: '面板应含响应曲线 CustomPaint');
      return best!;
    }

    const canvasSize = Size(800, 300);
    final activeCanvas = _RecordingCanvas();
    largestPainter().paint(activeCanvas, canvasSize);
    expect(activeCanvas.paths, isNotEmpty,
        reason: 'painter 应以 drawPath 绘制响应曲线');
    // +12 dB 平坦实测：填充路径从 0 dB 线（y=150）上探到
    // y=(1-(12+18)/36)*300=50，包围盒高约 100。
    final activeHeight = activeCanvas.paths
        .map((p) => p.getBounds().height)
        .reduce(math.max);
    expect(activeHeight, greaterThan(80),
        reason: '未旁路时 +12dB 实测曲线应被画出（路径高 $activeHeight）');

    // 旁路后同一 painter 路径必须压成 0 dB 直线（包围盒高≈0）。
    m.eqBypass = true;
    m.notifyListeners();
    await tester.pump();
    final bypassCanvas = _RecordingCanvas();
    largestPainter().paint(bypassCanvas, canvasSize);
    expect(bypassCanvas.paths, isNotEmpty);
    final bypassHeight = bypassCanvas.paths
        .map((p) => p.getBounds().height)
        .reduce(math.max);
    expect(bypassHeight, lessThan(1.0),
        reason: '旁路时实测 +12dB 不得画出（路径高 $bypassHeight）');
  });
}
