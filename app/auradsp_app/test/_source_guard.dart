// _source_guard.dart — 源码不变式测试的共享读取/解析工具（TST2-16）。
//
// 源码字符串断言的两条假绿通道在此统一堵住：
//   1. 注释里的字样满足断言 —— 读取 .dart/.h/.cpp/.frag 时先剥注释
//      （字符串字面量内的 // 与 /* 不误伤，剥离保持长度与换行不变，
//      下标/窗口语义不受影响）；
//   2. 多基准试读读到错误副本 —— 路径一律锚定包根（向上找
//      name: auradsp_app 的 pubspec.yaml），找不到即抛，不再依次
//      试 ''/'../'/'../../' 碰运气。
// 括号配对同样字符串/注释感知：字符串内的 { } ( ) 不参与配对，
// 函数体提取不再被字符串花括号截断或越界吞掉后续方法。
import 'dart:io';

Directory? _packageRootCache;

/// 包根目录：从 cwd 向上找 pubspec.yaml 且 name 为 auradsp_app 者。
/// flutter test / runner 的 cwd 恒在包根或其子目录；找不到说明
/// 运行方式不对，响亮失败而不是读错副本。
Directory packageRoot() {
  final cached = _packageRootCache;
  if (cached != null) return cached;
  var dir = Directory.current.absolute;
  while (true) {
    final pubspec = File('${dir.path}/pubspec.yaml');
    if (pubspec.existsSync() &&
        RegExp(r'^name:\s*auradsp_app\s*$', multiLine: true)
            .hasMatch(pubspec.readAsStringSync())) {
      return _packageRootCache = dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
          '找不到 auradsp_app 包根（cwd=${Directory.current.path}）');
    }
    dir = parent;
  }
}

Directory? _repoRootCache;

/// 仓库根目录：包根上两级（app/auradsp_app → 仓库根），以
/// engine/engine_param_table.h 为标记验真；仓库布局变化时
/// 响亮失败，而不是锚到错误目录读错副本。
Directory repoRoot() {
  final cached = _repoRootCache;
  if (cached != null) return cached;
  final root = packageRoot().parent.parent;
  if (!File('${root.path}/engine/engine_param_table.h').existsSync()) {
    throw StateError(
        '仓库根标记缺失（${root.path}/engine/engine_param_table.h）');
  }
  return _repoRootCache = root;
}

/// 按仓库相对路径读源码并剥注释。
///
/// 接受四种既有写法并归一锚定：
///   - 'lib/...' / 'shaders/...' / 'pubspec.yaml' 等包内路径
///     （锚定包根）；
///   - 'app/auradsp_app/lib/...' 仓库相对路径（归一到包根）；
///   - 'engine/...' 仓库根下引擎源码（锚定仓库根）；
///   - 'test/...' 仓库根 smoke/data（锚定仓库根；包内 test/
///     是测试自身，没有经此读取包内测试文件的需求——旧版把
///     'test/data/reverb_presets.json' 锚到包根恒找不到）。
/// .arb/.yaml/.json 等非 C 风格注释文件原样返回（剥注释会毁内容）。
String readRepoSource(String relPath) {
  final root = packageRoot().path;
  final String path;
  if (relPath.startsWith('app/auradsp_app/')) {
    path = '$root/${relPath.substring('app/auradsp_app/'.length)}';
  } else if (relPath.startsWith('engine/') || relPath.startsWith('test/')) {
    path = '${repoRoot().path}/$relPath';
  } else {
    path = '$root/$relPath';
  }
  final f = File(path);
  if (!f.existsSync()) {
    throw StateError('找不到 $relPath（锚定路径 $path）');
  }
  final text = f.readAsStringSync();
  final lower = relPath.toLowerCase();
  if (lower.endsWith('.dart') ||
      lower.endsWith('.h') ||
      lower.endsWith('.cpp') ||
      lower.endsWith('.c') ||
      lower.endsWith('.hpp') ||
      lower.endsWith('.frag')) {
    return stripSourceComments(text);
  }
  return text;
}

/// 跳过 i 处的字符串字面量，返回其后第一个下标。
/// i 须指向引号，或 raw 字符串的 r 前缀。处理三引号与转义；
/// 插值 ${...} 整体视为字符串内容（其中的花括号不参与外部配对，
/// 这正是配对正确性所需；插值内的字符串字面量仍保留在原文中）。
int skipStringLiteral(String src, int i) {
  var j = i;
  var raw = false;
  if (src[j] == 'r' &&
      j + 1 < src.length &&
      (src[j + 1] == "'" || src[j + 1] == '"')) {
    raw = true;
    j++;
  }
  final quote = src[j];
  if (src.startsWith(quote * 3, j)) {
    final end = src.indexOf(quote * 3, j + 3);
    return end < 0 ? src.length : end + 3;
  }
  j++;
  while (j < src.length) {
    final c = src[j];
    if (!raw && c == r'\') {
      j += 2;
      continue;
    }
    if (!raw && c == r'$' && j + 1 < src.length && src[j + 1] == '{') {
      // 插值 ${...} 内可嵌字符串/花括号，整体跳过。
      var depth = 1;
      j += 2;
      while (j < src.length && depth > 0) {
        if (_isStringStart(src, j)) {
          j = skipStringLiteral(src, j);
          continue;
        }
        if (src[j] == '{') depth++;
        if (src[j] == '}') depth--;
        j++;
      }
      continue;
    }
    if (c == quote) return j + 1;
    if (c == '\n') return j; // 未闭合字符串：停在行尾，不吞后续代码
    j++;
  }
  return src.length;
}

bool _isStringStart(String src, int i) {
  final c = src[i];
  if (c == "'" || c == '"') return true;
  return c == 'r' &&
      i + 1 < src.length &&
      (src[i + 1] == "'" || src[i + 1] == '"') &&
      (i == 0 || !RegExp(r'[\w$]').hasMatch(src[i - 1]));
}

/// 剥掉 // 与 /* */ 注释（Dart 块注释可嵌套），字符串内容原样保留。
/// 注释字符替换为空格、换行保留：输出与输入等长，下标一一对应。
String stripSourceComments(String src) {
  final out = StringBuffer();
  var i = 0;
  while (i < src.length) {
    if (_isStringStart(src, i)) {
      final end = skipStringLiteral(src, i);
      out.write(src.substring(i, end));
      i = end;
      continue;
    }
    if (src.startsWith('//', i)) {
      var j = i;
      while (j < src.length && src[j] != '\n') {
        j++;
      }
      out.write(' ' * (j - i));
      i = j;
      continue;
    }
    if (src.startsWith('/*', i)) {
      var depth = 1;
      var j = i + 2;
      while (j < src.length && depth > 0) {
        if (src.startsWith('/*', j)) {
          depth++;
          j += 2;
        } else if (src.startsWith('*/', j)) {
          depth--;
          j += 2;
        } else {
          j++;
        }
      }
      // 未闭合块注释吞到文件尾（与编译器口径一致：其后皆注释）。
      for (var k = i; k < j; k++) {
        out.write(src[k] == '\n' ? '\n' : ' ');
      }
      i = j;
      continue;
    }
    out.write(src[i]);
    i++;
  }
  return out.toString();
}

/// 定界符配对：openIdx 处须为 [open]，返回内容区间 (start, end)。
/// 字符串与注释内的定界符不计数；未配对时 end 为文件尾。
(int, int) matchDelimiter(String src, int openIdx, String open, String close) {
  var depth = 0;
  var i = openIdx;
  while (i < src.length) {
    if (_isStringStart(src, i)) {
      i = skipStringLiteral(src, i);
      continue;
    }
    if (src.startsWith('//', i)) {
      final nl = src.indexOf('\n', i);
      i = nl < 0 ? src.length : nl;
      continue;
    }
    if (src.startsWith('/*', i)) {
      final end = src.indexOf('*/', i + 2);
      i = end < 0 ? src.length : end + 2;
      continue;
    }
    final c = src[i];
    if (c == open) {
      depth++;
    } else if (c == close) {
      depth--;
      if (depth == 0) return (openIdx + 1, i);
    }
    i++;
  }
  return (openIdx + 1, src.length);
}

/// 提取 marker 所指函数/类体（不含外层花括号）。
/// 扫描时跳过参数表：命名参数的 {…} 不是函数体。marker 本身可
/// 含未闭合的 '('（如 'void foo({'），深度以 marker 内计数初始化。
/// marker 找不到或其后无函数体时抛 StateError（不回退窗口）。
String extractBodyAfter(String src, String marker) {
  final at = src.indexOf(marker);
  if (at < 0) {
    throw StateError('找不到标记 $marker');
  }
  var parenDepth = 0;
  for (var i = 0; i < marker.length; i++) {
    if (marker[i] == '(') parenDepth++;
    if (marker[i] == ')') parenDepth--;
  }
  var i = at + marker.length;
  while (i < src.length) {
    if (_isStringStart(src, i)) {
      i = skipStringLiteral(src, i);
      continue;
    }
    final c = src[i];
    if (c == '(') {
      parenDepth++;
    } else if (c == ')') {
      parenDepth--;
    } else if (c == '{' && parenDepth <= 0) {
      final (s, e) = matchDelimiter(src, i, '{', '}');
      return src.substring(s, e);
    } else if (c == ';' && parenDepth <= 0) {
      break; // 抽象声明/字段：没有函数体
    }
    i++;
  }
  throw StateError('标记 $marker 之后没有函数体');
}
