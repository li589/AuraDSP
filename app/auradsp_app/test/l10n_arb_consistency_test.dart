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

/// 去掉注释与字符串字面量，只留代码；字符串插值 `${...}` 里的表达式原样保留
/// （递归处理，插值里还可以再嵌字符串）。换行保留，行号不漂移。
///
/// 比「正则删注释」稳：URL 里的 `//`、相邻字符串引号的配对都不会误伤后面的代码。
String _codeOnly(String src) {
  final out = StringBuffer();
  var i = 0;
  final n = src.length;
  while (i < n) {
    final c = src[i];
    final next = i + 1 < n ? src[i + 1] : '';
    if (c == '/' && next == '/') {
      final end = src.indexOf('\n', i);
      i = end < 0 ? n : end;
    } else if (c == '/' && next == '*') {
      final end = src.indexOf('*/', i + 2);
      final stop = end < 0 ? n : end + 2;
      out.write('\n' * '\n'.allMatches(src.substring(i, stop)).length);
      i = stop;
    } else if (c == '"' || c == "'") {
      final quote = c;
      final triple = src.startsWith(quote * 3, i);
      var j = i + (triple ? 3 : 1);
      out.write(' ');
      while (j < n) {
        final d = src[j];
        if (d == '\\' && !triple) {
          j += 2;
          continue;
        }
        if (triple) {
          if (src.startsWith(quote * 3, j)) {
            j += 3;
            break;
          }
        } else if (d == quote || d == '\n') {
          j += d == quote ? 1 : 0;
          break;
        }
        if (d == r'$' && j + 1 < n && src[j + 1] == '{') {
          var depth = 1;
          var k = j + 2;
          final inner = StringBuffer();
          while (k < n && depth > 0) {
            final e = src[k];
            if (e == '{') depth++;
            if (e == '}') {
              depth--;
              if (depth == 0) break;
            }
            inner.write(e);
            k++;
          }
          out.write(' ');
          out.write(_codeOnly(inner.toString()));
          out.write(' ');
          j = k + 1;
          continue;
        }
        j++;
      }
      i = j;
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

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

  test('无未使用键：每键须在 lib 源码经 l10n 接收者被引用（RV18-APP-36）', () {
    // 死键会携带过期口径文案（如 compQuickHintMultiband 称 knee 全局，
    // 与分频现状矛盾）误导后续接线。
    //
    // 判据（2026-12-27 收紧）：此前的「任意标识符出现即算引用」过松——注释里的
    // 示例、同名的状态字段／参数 id（model.compMultiband、ParamId.lpUnload）
    // 都能让死键存活，实测 7 个零引用键就是这样漏网的。生成代码只有 getter，
    // 不存在按字符串动态查表，所以只认「经 l10n 接收者限定的成员访问」：
    //   l.key / l10n.key / t.key / widget.l.key
    //   AppLocalizations.of(context)!.key / context.l10n.key / l10nOf(ctx).key
    // 以及把链式调用拆到下一行的写法（接收者行尾 + 行首 `.key`）。
    final sources = <String>[];
    for (final e in Directory('lib').listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      if (e.path.replaceAll('\\', '/').contains('l10n/gen/')) continue;
      sources.add(e.readAsStringSync());
    }
    expect(sources.length, greaterThan(200), reason: '前提：lib 源码已扫到');
    // 去注释与字符串字面量（字面量里的键名不算引用），但保留字符串插值
    // `${...}` 里的表达式——那是代码。
    final code = [for (final s in sources) _codeOnly(s)];
    final receivers = <String>{
      'l',
      'l10n',
      't',
      'loc',
      'strings',
    };
    final recvAlt = receivers.join('|');
    final chainTail = RegExp(
        '(\\b(?:$recvAlt)\\s*[!?]?)\\s+\\n\\s*\\.\\s*(?=[A-Za-z_])', multiLine: true);
    final used = <String>{};
    final member = RegExp(
        '(?:^|[^\\w\$])(?:(?:$recvAlt)\\s*[!?]?'
        '|AppLocalizations\\.of\\([^()]*\\)\\s*[!?]?'
        '|lookupAppLocalizations\\([^()]*\\)\\s*[!?]?'
        '|[\\w.]+\\.l10n\\s*[!?]?'
        '|[\\w.]*l10nOf\\([^()]*\\)\\s*[!?]?)'
        '\\.([A-Za-z_][A-Za-z0-9_]*)',
        multiLine: true);
    final keys = _keys(arbs['zh']!).toSet();
    for (final c in code) {
      for (final m in member.allMatches(c)) {
        final k = m[1]!;
        if (keys.contains(k)) used.add(k);
      }
      // 两行链：`l\n  .key(`——把换行粘回去再扫一遍。
      final joined = c.replaceAllMapped(chainTail, (m) => '${m[1]}.');
      if (!identical(joined, c)) {
        for (final m in member.allMatches(joined)) {
          final k = m[1]!;
          if (keys.contains(k)) used.add(k);
        }
      }
    }
    final unused = keys.difference(used).toList()..sort();
    expect(unused, isEmpty,
        reason: '未使用 l10n 键 ${unused.length} 个（删键三语+gen，或接线；'
            '若经别的接收者名访问，把该名字加进本用例的 receivers）：'
            '${unused.take(12).join(', ')}');
  });
}
