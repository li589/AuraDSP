// APP1-01/02：引擎句柄生命周期门——扫描单飞、槽代际作废、
// 关闭后在途任务排空才允许 destroy。
import 'dart:async';

import 'package:auradsp_app/engine/isolate/handle_lifetime.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('扫描单飞：第二轮被拒，释放后可再扫', () {
    final g = HandleLifetime();
    expect(g.tryAcquireScan(), isTrue);
    expect(g.tryAcquireScan(), isFalse);
    g.releaseScan();
    expect(g.tryAcquireScan(), isTrue);
  });

  test('槽代际：unload/新 load 作废旧代际，关闭作废全部', () {
    final g = HandleLifetime();
    final gen = g.beginSlotLoad(0);
    expect(g.slotCurrent(0, gen), isTrue);
    g.invalidateSlot(0); // unload 到达
    expect(g.slotCurrent(0, gen), isFalse);
    final gen2 = g.beginSlotLoad(0);
    expect(g.slotCurrent(0, gen2), isTrue);
    expect(g.slotCurrent(0, gen), isFalse);
    g.beginClosing();
    expect(g.slotCurrent(0, gen2), isFalse);
    expect(g.tryAcquireScan(), isFalse);
  });

  test('waitDrained 等在途任务完成；超时返回 false（调用方漏句柄不 UAF）',
      () async {
    final g = HandleLifetime();
    final gate = Completer<void>();
    final tracked = g.track(() => gate.future);
    expect(await g.waitDrained(const Duration(milliseconds: 20)), isFalse);
    gate.complete();
    await tracked;
    expect(await g.waitDrained(const Duration(milliseconds: 20)), isTrue);
  });

  test('track 异常也释放计数', () async {
    final g = HandleLifetime();
    await expectLater(
        g.track<void>(() async => throw StateError('x')), throwsStateError);
    expect(g.inFlight, 0);
    expect(await g.waitDrained(Duration.zero), isTrue);
  });
}
