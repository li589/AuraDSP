// APP1-67/75 源码契约。
//
// 集成订正（2026-12-12）：APP1-75 旧断言钉精确文本
// 'dispose();\n      rethrow;'，产品代码在 dispose 行尾加了
// 注释即误报；产品实现本身正确（init catch → dispose →
// rethrow，dispose 按 _comHeld 记账逆序 Release）。改按定义
// 提取函数体断言顺序不变量，读取走 readRepoSource 剥注释。
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

String read(String p) => readRepoSource(p);

void main() {
  test('APP1-67 超时兜底 unload 离线程，不堵音频 isolate', () {
    final src = read('lib/engine/audio_slots.dart');
    final seg = extractBodyAfter(src,
        'void _forceUnloadStuckSlot(AuraDspLib lib, Pointer<Void> handle, int slot)');
    expect(seg, contains('Isolate.run'));
    expect(seg, contains('pluginSlotUnloadWrap'));
  });

  test('APP1-75 WASAPI COM Release + init 失败清理', () {
    for (final f in [
      'lib/engine/audio_out/audio_out_wasapi.dart',
      'lib/engine/audio_out/audio_in_wasapi.dart',
    ]) {
      final src = read(f);
      // dispose：按已取得接口记账逐个 Release（幂等，重复
      // 调用无操作），不是空壳。
      final dispose = extractBodyAfter(src, 'void dispose()');
      expect(dispose, contains('_comHeld.remove'), reason: f);
      expect(dispose, contains('_comRelease('), reason: f);
      // init 失败：先 dispose 释放已取得接口，再 rethrow
      // 上抛（顺序反了会泄漏 COM 接口或吞掉失败）。
      final init = extractBodyAfter(src, 'void init(');
      final catchIdx = init.indexOf('catch');
      final disposeIdx = init.indexOf('dispose();');
      final rethrowIdx = init.indexOf('rethrow;');
      expect(catchIdx, greaterThanOrEqualTo(0), reason: f);
      expect(disposeIdx, greaterThan(catchIdx), reason: f);
      expect(rethrowIdx, greaterThan(disposeIdx), reason: f);
    }
  });
}
