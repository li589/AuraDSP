/*
 * l10n_arb_consistency_test.dart — arb 三语键集/占位符一致性（UX-X-04）
 *
 * ja 曾缺 visualizerPresetLoadFailed 一键，gen 回退中文。键集与
 * 占位符三语必须全等，防再漂移。
 */
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _arb(String lang) =>
    jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync())
        as Map<String, dynamic>;

Set<String> _keys(Map<String, dynamic> arb) =>
    arb.keys.where((k) => !k.startsWith('@')).toSet();

Set<String> _placeholders(String value) =>
    RegExp(r'\{(\w+)\}').allMatches(value).map((m) => m.group(1)!).toSet();

void main() {
  test('arb 三语键集全等', () {
    final zh = _keys(_arb('zh'));
    expect(_keys(_arb('en')), zh, reason: 'en 与 zh 键集不一致');
    expect(_keys(_arb('ja')), zh, reason: 'ja 与 zh 键集不一致');
  });

  test('arb 占位符三语一致且无空值', () {
    final arbs = {for (final l in ['zh', 'en', 'ja']) l: _arb(l)};
    for (final key in _keys(arbs['zh']!)) {
      final zhPh = _placeholders(arbs['zh']![key] as String);
      for (final lang in ['en', 'ja']) {
        final v = arbs[lang]![key] as String;
        expect(v.trim(), isNotEmpty, reason: '$lang.$key 为空');
        expect(_placeholders(v), zhPh, reason: '$lang.$key 占位符不一致');
      }
    }
  });
}
