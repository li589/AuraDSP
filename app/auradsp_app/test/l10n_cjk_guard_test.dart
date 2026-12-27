/*
 * l10n_cjk_guard_test.dart — 硬编码中文棘轮（P2-2，2026-10-23）
 *
 * 语义：基线（test/l10n_cjk_baseline.txt）**只允许变小**。
 *   - 新增硬编码中文 → 本测试红（请改用 l10nOf(context) / arb 词条）；
 *   - 还清债务 → 跑 `python tools/gen/l10n_cjk_scan.py --baseline` 降低基线并随提交更新。
 *
 * 扫描规则必须与 tools/gen/l10n_cjk_scan.py 完全一致：
 *   1. 去掉块注释；2. 跳过 // 开头的整行；3. 统计字符串字面量内含 CJK 的次数。
 */
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _block = RegExp(r'/\*[\s\S]*?\*/', multiLine: true);
final _cjk = RegExp(
    r"'[^'\n]*[\u4e00-\u9fff][^'\n]*'|"
    r'"[^"\n]*[\u4e00-\u9fff][^"\n]*"');

int _count(String text) {
  final stripped = text.replaceAll(_block, '');
  var n = 0;
  var prevIgnore = false;
  for (final line in stripped.split('\n')) {
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('//')) {
      // 注释行不计数；带 l10n-ignore 的注释豁免**下一行**（语言自称 / 匹配关键词）
      prevIgnore = line.contains('l10n-ignore');
      continue;
    }
    if (prevIgnore || line.contains('l10n-ignore')) {
      prevIgnore = false;
      continue;
    }
    n += _cjk.allMatches(line).length;
    prevIgnore = false;
  }
  return n;
}

Map<String, int> _baseline() {
  final f = File('test/l10n_cjk_baseline.txt');
  // 基线文件缺失不是「债务清零」：债务清零时文件仍在、只是无条目。
  // 缺失/畸形一律响亮失败，否则棘轮会在无基线下按 0 误判或被
  // 静默跳过的行放行（TST2-23）。
  if (!f.existsSync()) {
    throw StateError('基线文件 test/l10n_cjk_baseline.txt 缺失');
  }
  final out = <String, int>{};
  for (final line in f.readAsLinesSync()) {
    final s = line.trim();
    if (s.isEmpty || s.startsWith('#')) continue;
    final i = s.lastIndexOf(' ');
    final n = i > 0 ? int.tryParse(s.substring(i + 1)) : null;
    if (i <= 0 || n == null || n < 0) {
      throw StateError('基线行畸形（应为「<路径> <非负整数>」）: $line');
    }
    final path = s.substring(0, i);
    if (out.containsKey(path)) {
      throw StateError('基线条目重复: $path');
    }
    out[path] = n;
  }
  return out;
}

void main() {
  test('lib/features + lib/ui + lib/core + lib/main.dart 硬编码中文不超过基线（棘轮只降不升）', () {
    final base = _baseline();
    // 基线无条目 = 债务已清零，属合法状态（仍继续扫描，防新增）。
    final offenders = <String>[];
    final stale = <String>[];
    void checkFile(File e, String rel) {
      final n = _count(e.readAsStringSync());
      final allow = base[rel] ?? 0;
      if (n > allow) {
        offenders.add('$rel: $n > 基线 $allow');
      } else if (n < allow) {
        stale.add('$rel: $n < 基线 $allow');
      }
    }

    for (final d in const ['lib/features', 'lib/ui', 'lib/core']) {
      final dir = Directory(d);
      if (!dir.existsSync()) continue;
      for (final e in dir.listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        checkFile(e, e.path.replaceAll('\\', '/'));
      }
    }
    for (final f in const ['lib/main.dart']) {
      final file = File(f);
      if (!file.existsSync()) continue;
      checkFile(file, f.replaceAll('\\', '/'));
    }
    // 基线里有、磁盘上已不存在的条目同样过期。
    for (final k in base.keys) {
      if (!File(k).existsSync()) stale.add('$k: 文件已不存在');
    }
    expect(offenders, isEmpty,
        reason: '新增硬编码中文须改 l10n：\n  ${offenders.join('\n  ')}');
    // 棘轮只降不升必须强制执行：实际低于基线说明债务已还清，
    // 不下调基线则历史余量会被后续新增硬编码吃掉（TST2-23）。
    expect(stale, isEmpty,
        reason: '基线已过期，跑 python tools/gen/l10n_cjk_scan.py --baseline '
            '下调并随提交更新：\n  ${stale.join('\n  ')}');
  });
}
