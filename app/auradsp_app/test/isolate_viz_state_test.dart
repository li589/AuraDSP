/// isolate 可视化状态机契约测试（B1，先测后写）。
///
/// 两个纯类从 audio_isolate.dart 的原散落变量抽取：
/// - CaptureVizFreshness：Android 捕获 viz 的「有音频」判据；
/// - IdleVizGate：空闲补帧门（桌面与捕获两条泵共用口径）。
library;

import 'package:auradsp_app/engine/isolate/capture_viz_freshness.dart';
import 'package:auradsp_app/engine/isolate/idle_viz_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CaptureVizFreshness', () {
    test('冷启动尚未拉到帧：不新鲜（不得当作有音频）', () {
      final f = CaptureVizFreshness();
      expect(f.isFresh(1000), isFalse);
    });

    test('窗口内新鲜，到达窗口边界即失效', () {
      final f = CaptureVizFreshness(freshMs: 400);
      f.markOk(1000);
      expect(f.isFresh(1000), isTrue);
      expect(f.isFresh(1399), isTrue);
      expect(f.isFresh(1400), isFalse,
          reason: '2026-12-03 真机全黑根因：400ms 无真帧必须判空闲');
    });

    test('30fps 真帧持续刷新窗口（泵 20ms 一轮不得自行判旧）', () {
      final f = CaptureVizFreshness(freshMs: 400);
      for (var t = 1000; t <= 1300; t += 33) {
        f.markOk(t);
        expect(f.isFresh(t + 20), isTrue, reason: '真帧间隙必须保持新鲜');
      }
      expect(f.isFresh(1300 + 400), isFalse, reason: '断流满 400ms 后回落');
    });
  });

  group('IdleVizGate', () {
    test('空闲未满窗口不补帧', () {
      final g = IdleVizGate();
      expect(g.shouldSend(1000), isFalse);
      expect(g.shouldSend(1200), isFalse);
      expect(g.shouldSend(1399), isFalse);
    });

    test('满 400ms 只放行一次（同一空闲期不重复补帧）', () {
      final g = IdleVizGate();
      expect(g.shouldSend(1000), isFalse);
      expect(g.shouldSend(1400), isTrue);
      g.markSent();
      expect(g.shouldSend(1420), isFalse);
      expect(g.shouldSend(9000), isFalse, reason: '已补过，空闲再久也不重发');
    });

    test('shouldSend 放行但调用方因 vizSuspended 未发送：解除后可再补', () {
      final g = IdleVizGate();
      expect(g.shouldSend(1000), isFalse);
      expect(g.shouldSend(1400), isTrue);
      // 模拟 sendIdleViz 因 vizSuspended 提前返回，未 markSent：
      expect(g.shouldSend(1420), isTrue, reason: '未点 markSent 前持续放行');
      g.markSent();
      expect(g.shouldSend(1440), isFalse);
    });

    test('markActive + 真帧后：新空闲期重新计时并可再次补帧', () {
      final g = IdleVizGate();
      g.shouldSend(1000);
      expect(g.shouldSend(1400), isTrue);
      g.markSent();
      // 音频恢复的现实序列：音频已喂 + 真帧到达（两条泵路径同款）。
      g.markActive();
      g.markFrameArrived();
      expect(g.shouldSend(2000), isFalse, reason: '新空闲期从 2000 起算');
      expect(g.shouldSend(2400), isTrue);
    });

    test('markActive 单独不清补帧记忆（与旧 idleVizSent 语义一致）', () {
      final g = IdleVizGate();
      g.shouldSend(1000);
      expect(g.shouldSend(1400), isTrue);
      g.markSent();
      g.markActive();
      // 音频喂入但一颗真帧都没读到（旧实现的边界行为）：不重发补帧。
      expect(g.shouldSend(2400), isFalse);
      g.markFrameArrived();
      expect(g.shouldSend(2400), isFalse, reason: '新空闲期仍需满 400ms');
      expect(g.shouldSend(2800), isTrue, reason: '真帧复位记忆后可再补');
    });

    test('markFrameArrived 复位补帧记忆（与旧 idleVizSent=false 同义）', () {
      final g = IdleVizGate();
      g.shouldSend(1000);
      expect(g.shouldSend(1400), isTrue);
      g.markSent();
      expect(g.shouldSend(1420), isFalse);
      g.markFrameArrived();
      // 真帧到达但音频随即再断：同一空闲期起点未动，满窗口后仍应补。
      expect(g.shouldSend(1440), isTrue);
    });
  });
}
