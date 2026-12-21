// hrtf_error_l10n_contract_test.dart — HRIR 异常 code ↔ l10n 契约（M-17）
//
// 背景：hrtf_profile 抛结构化 `code`，state_effects 的 _hrtfProfileErrorText
// 负责映射为 l10n 文案。两侧任一侧新增/删除 code 而未同步，UI 就会退回
// 异常原文（可能是中文）或显示空文案。本契约只钉“映射完备”，不钉文案数量。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  test('HRIR 异常 code 与 _hrtfProfileErrorText 双向一致', () {
    final hrtf = _read('lib/core/hrtf_profile.dart');
    final state = _read('lib/core/state/state_effects.dart');
    final codes = RegExp(r"code:\s*'([^']+)'")
        .allMatches(hrtf)
        .map((m) => m.group(1)!)
        .toSet();
    final start = state.indexOf('String _hrtfProfileErrorText');
    final end = state.indexOf('Future<void> importHrtfDirectory', start);
    expect(start, greaterThanOrEqualTo(0),
        reason: 'state_effects 缺少 _hrtfProfileErrorText');
    expect(end, greaterThan(start), reason: '映射函数边界定位失败');
    final block = state.substring(start, end);
    final cases = RegExp(r"case\s+'([^']+)'")
        .allMatches(block)
        .map((m) => m.group(1)!)
        .toSet();
    expect(codes, isNotEmpty, reason: 'hrtf_profile 未发现任何 code');
    expect(cases.toList()..sort(), codes.toList()..sort(),
        reason: 'code 与 l10n 映射 case 必须双向相等');
  });

  test('state_effects 的 hrtfErr* 词条在 en/zh/ja 均存在', () {
    final state = _read('lib/core/state/state_effects.dart');
    final refs = RegExp(r'l\.(hrtfErr[A-Za-z0-9_]+)')
        .allMatches(state)
        .map((m) => m.group(1)!)
        .toSet();
    expect(refs, isNotEmpty, reason: '未发现 hrtfErr* 引用');
    for (final lang in ['en', 'zh', 'ja']) {
      final arb = _read('lib/l10n/app_$lang.arb');
      for (final key in refs) {
        expect(arb.contains('"$key"'), isTrue,
            reason: '$lang arb 缺少 $key');
      }
    }
  });
}
