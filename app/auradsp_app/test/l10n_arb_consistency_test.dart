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
    // ICU 参数：`{name}`，以及带类型的 `{count, plural, ...}` / `{n, number, ...}` /
    // `{gender, select, ...}`——此前只认第一种，plural/select 的计数参数不参与比对。
    RegExp(r'\{\s*(\w+)\s*(?:,|\})').allMatches(value).map((m) => m[1]!).toSet();

// ---- L-10（新鲜度部分，2026-12-20）：生成物必须跟着 arb 走 ----
//
// 此前一致性测试只读 arb：改了 arb 忘了 `flutter gen-l10n` 时，成员集漂移要等
// 编译才报，文案漂移则完全不发声。下面从 `lib/l10n/gen/*` 反读三层：成员集、
// 方法形参、简单文案的字面量（无占位符/引号/$/反斜杠/换行的消息，约占九成）。
// 带 ICU 参数的消息由 tools/gates/l10n_freshness.py 在隔离工程里重生后逐字节比对。

/// 基类成员：`String get x;` / `String x(String a, int b);`
final _abstractMember =
    RegExp(r'^\s*String (?:get )?(\w+)(?:\(([^)]*)\))?;', multiLine: true);

/// 子类覆写：`String get x => ...` / `String x(String a) { ... }`
final _overrideMember =
    RegExp(r'^\s*String (?:get )?(\w+)(?:\(([^)]*)\))?\s*(?:=>|\{)', multiLine: true);

/// 名称 → 形参名列表（无参消息为空列表）。
Map<String, List<String>> _members(String path, RegExp pattern) => {
      for (final m in pattern.allMatches(File(path).readAsStringSync()))
        m[1]!: [
          for (final p in (m[2] ?? '').split(','))
            if (p.trim().isNotEmpty) p.trim().split(RegExp(r'\s+')).last
        ]
    };

Set<String> _expectedParams(Map<String, dynamic> arb, String key) {
  final meta = arb['@$key'];
  final placeholders =
      meta is Map<String, dynamic> ? meta['placeholders'] : null;
  if (placeholders is Map<String, dynamic> && placeholders.isNotEmpty) {
    return placeholders.keys.toSet();
  }
  return _placeholders(arb[key] as String);
}

/// 能与生成文件逐字比对的「简单文案」：生成器对这些值只做一种转义（`"` →
/// `\"`）。含占位符/引号/$/反斜杠/换行的消息走 ICU 插值或多种转义，不在此比对。
final _simpleLiteral = RegExp(r"^[^'\$\\\{\}\r\n]+$");

void main() {
  final arbs = {
    for (final l in ['zh', 'en', 'ja']) l: _arb(l),
  };
  final genBase = 'lib/l10n/gen/app_localizations.dart';
  String genPath(String lang) => 'lib/l10n/gen/app_localizations_$lang.dart';
  test('arb 三语键集全等', () {
    final zh = _keys(_arb('zh'));
    expect(_keys(_arb('en')), zh, reason: 'en 与 zh 键集不一致');
    expect(_keys(_arb('ja')), zh, reason: 'ja 与 zh 键集不一致');
  });

  test('arb 占位符三语一致且无空值', () {
    for (final key in _keys(arbs['zh']!)) {
      final zhPh = _placeholders(arbs['zh']![key] as String);
      for (final lang in ['en', 'ja']) {
        final v = arbs[lang]![key] as String;
        expect(v.trim(), isNotEmpty, reason: '$lang.$key 为空');
        expect(_placeholders(v), zhPh, reason: '$lang.$key 占位符不一致');
      }
    }
  });

  test('RV22-APP-50：@meta.placeholders 与值内占位符一致（三语）', () {
    // 旧口径 _expectedParams 优先取 @meta、从不核对 @meta 与值本身：
    // 模板 @meta 写错时 gen 形参跟着错、测试仍绿。
    for (final lang in ['zh', 'en', 'ja']) {
      final arb = arbs[lang]!;
      for (final key in _keys(arb)) {
        final meta = arb['@$key'];
        final placeholders =
            meta is Map<String, dynamic> ? meta['placeholders'] : null;
        if (placeholders is! Map<String, dynamic>) continue;
        expect(placeholders.keys.toSet(), _placeholders(arb[key] as String),
            reason: '$lang.@$key.placeholders 与值内占位符不一致');
      }
    }
  });

  test('gen 基类成员集 == 模板 arb（zh）非 @ 键集', () {
    final members = _members(genBase, _abstractMember).keys.toSet();
    final zh = _keys(arbs['zh']!);
    expect(members, zh,
        reason: 'lib/l10n/gen 与 arb 不同步：改了 arb 要重跑 flutter gen-l10n');
  });

  test('gen 各语言子类的覆写集 == 该语言 arb 键集', () {
    for (final lang in ['zh', 'en', 'ja']) {
      final overrides = _members(genPath(lang), _overrideMember).keys.toSet();
      expect(overrides, _keys(arbs[lang]!),
          reason: '$lang 子类与 app_$lang.arb 不同步');
    }
  });

  test('gen 方法形参 == arb 占位符（按 @key.placeholders，缺元数据时按 ICU 参数）', () {
    final members = _members(genBase, _abstractMember);
    final zh = arbs['zh']!;
    var methods = 0;
    for (final entry in members.entries) {
      final expected = _expectedParams(zh, entry.key);
      expect(entry.value.toSet(), expected,
          reason: '${entry.key} 的形参与 arb 占位符不一致');
      if (expected.isNotEmpty) methods++;
    }
    expect(methods, greaterThan(100), reason: '前提：带占位符的消息占比正常');
  });

  test('gen 简单文案的字面量与 arb 逐字一致（三语）', () {
    // 一次扫描取出 `String get x => '...';` 的键 → 字面量表，再逐键比对
    //（逐键对整份生成文件跑正则要 5 秒以上）。
    final getterLiteral = RegExp(
        r"^\s*String get (\w+) =>\s*'((?:[^'\\]|\\.)*)';[ \t]*$",
        multiLine: true);
    for (final lang in ['zh', 'en', 'ja']) {
      final literals = {
        for (final m
            in getterLiteral.allMatches(File(genPath(lang)).readAsStringSync()))
          m[1]!: m[2]!
      };
      final arb = arbs[lang]!;
      final missing = <String>[];
      var checked = 0;
      for (final key in _keys(arb)) {
        final value = arb[key] as String;
        if (!_simpleLiteral.hasMatch(value)) continue;
        checked++;
        // 生成器对简单文案只转义 `"`；长文案会换行后再写字面量。
        if (literals[key] != value.replaceAll('"', r'\"')) missing.add(key);
      }
      expect(checked, greaterThan(1000), reason: '$lang 简单文案数量异常');
      expect(missing, isEmpty,
          reason: '$lang 的 ${missing.length} 条文案与 arb 不一致（改了 arb 忘了重生？）：'
              '${missing.take(8).join(', ')}');
    }
  });

  test('无未使用键：每键须在 lib/test 源码被引用（RV18-APP-36）', () {
    // 死键会携带过期口径文案（如 compQuickHintMultiband 称 knee 全局，
    // 与分频现状矛盾）误导后续接线。词集扫描：lib（除 gen）+ test
    // 全部标识符；字符串字面量里的键名同样计引用（动态查表不误杀）。
    final tokens = <String>{};
    final ident = RegExp(r'[A-Za-z_][A-Za-z0-9_]*');
    for (final root in ['lib', 'test']) {
      for (final e in Directory(root).listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        if (e.path.replaceAll('\\', '/').contains('l10n/gen/')) continue;
        tokens.addAll(
            ident.allMatches(e.readAsStringSync()).map((m) => m[0]!));
      }
    }
    final unused = _keys(arbs['zh']!).difference(tokens).toList()..sort();
    expect(unused, isEmpty,
        reason: '未使用 l10n 键 ${unused.length} 个（删键三语+gen，或接线）：'
            '${unused.take(12).join(', ')}');
  });
}
