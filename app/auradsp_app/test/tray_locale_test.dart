// APP3-08：托盘语言切换必须刷新 Linux 菜单，init 前的 locale
// 不得被去重吞掉（init 完成时重放）。
import 'dart:io';

import 'package:auradsp_app/platform/tray/tray_service.dart';
import 'package:flutter_test/flutter_test.dart';


String _readSource(String rel) {
  for (final base in const ['', 'app/auradsp_app/', '../']) {
    final f = File('$base$rel');
    if (f.existsSync()) return f.readAsStringSync();
  }
  throw StateError('找不到 $rel');
}

void main() {
  group('TrayLocaleGate', () {
    test('init 前 applyLocale 记为待重放，不算已应用', () {
      final gate = TrayLocaleGate();
      expect(gate.decide('zh', menuReady: false), TrayLocaleAction.defer);
      // 同语言在 init 后仍须真正应用（旧实现被去重吞掉）。
      expect(gate.decide('zh', menuReady: true), TrayLocaleAction.apply);
      gate.markApplied('zh');
      expect(gate.decide('zh', menuReady: true), TrayLocaleAction.ignore);
      expect(gate.decide('en', menuReady: true), TrayLocaleAction.apply);
    });

    test('dispose 后同语言可重新应用', () {
      final gate = TrayLocaleGate()..markApplied('zh');
      gate.reset();
      expect(gate.decide('zh', menuReady: true), TrayLocaleAction.apply);
    });
  });

  test('applyLocale 写 label 后刷新菜单，init 重放待应用 locale', () {
    final src =
        _readSource('lib/platform/tray/tray_service.dart');
    final apply = src.substring(src.indexOf('void applyLocale'));
    expect(apply, contains('_refreshTrayMenu()'));
    expect(src, contains('_pendingLocale'));
    // 铁律不回退：自启勾选写入后仍重设上下文菜单。
    expect(src, contains('autostartItem.state'));
    expect('refreshTrayMenu'.allMatches(src).length, greaterThanOrEqualTo(3));
  });
}
