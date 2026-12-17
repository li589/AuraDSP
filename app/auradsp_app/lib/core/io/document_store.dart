// document_store.dart — JSON 文档的统一下载/落盘入口。
//
// 方案：docs/10-架构/APP-目录重组与平台适配层方案-2026-11-01.md §5.2。
// 读：经 ResourceGate（大小/编码/JSON 校验）；写：自动建父目录 + 2 空格缩进，
// 失败只返回 false，绝不抛异常（调用方多在 UI/持久化路径上）。
import 'dart:convert';
import 'dart:io';

import '../error_sink.dart';
import 'resource_gate.dart';

abstract final class DocumentStore {
  static JsonRead readJson(String path, {int maxBytes = ResourceGate.maxJsonBytes}) {
    return ResourceGate.readJson(path, maxBytes: maxBytes);
  }

  /// 读取 JSON 数组（如插件编辑器崩溃日志）。缺失/坏格式返回 null。
  static List<dynamic>? readJsonList(
    String path, {
    int maxBytes = ResourceGate.maxJsonBytes,
  }) {
    final read = ResourceGate.readText(path, maxBytes: maxBytes);
    if (!read.ok) return null;
    try {
      final decoded = jsonDecode(read.text!);
      return decoded is List ? decoded : null;
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }

  static bool writeJson(String path, Object? value) {
    try {
      return writeText(
        path,
        const JsonEncoder.withIndent('  ').convert(value),
      );
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  static bool writeText(String path, String text) {
    // APP-01（全项目审查 S7）：原子写——先写同目录临时文件并 flush，
    // 再 rename 覆盖目标。直写目标时崩溃/断电会留下截断文件，而读侧
    // 只能整档判废；rename 在同一文件系统内是原子替换，读者永远只
    // 看到旧版或新版全文。失败时清理临时文件并返回 false（不抛）。
    // 临时名必须唯一：固定 `$path.tmp` 在多实例/并发写同一目标时会互相
    // 截断或把别人的半成品 rename 成目标。PT-01（预设与记忆系统审查
    // P2-10）改为同目录 `${name}.tmp-${pid}-${微秒戳}-${序号}`。
    final tmp = File(_tempPath(path));
    try {
      final parent = tmp.parent;
      if (!parent.existsSync()) parent.createSync(recursive: true);
      tmp.writeAsStringSync(text, flush: true);
      tmp.renameSync(path);
      return true;
    } catch (e, st) {
      swallow(e, st);
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (e2, st2) {
        swallow(e2, st2);
      }
      return false;
    }
  }

  /// 进程内临时名序号：同一进程（含多 isolate）连续写同一路径时靠它区分。
  static int _tmpSequence = 0;

  /// 目标同目录下的唯一临时文件路径。
  ///
  /// 目录取自目标路径本身（保留调用方传入的分隔符风格）；文件名追加
  /// pid（跨进程）、微秒戳（跨时间）与进程内序号（同一时刻连续调用）。
  static String _tempPath(String path) {
    final slash = path.lastIndexOf('/');
    final backslash = path.lastIndexOf('\\');
    final cut = slash > backslash ? slash : backslash;
    final name = cut >= 0 ? path.substring(cut + 1) : path;
    final dir = cut >= 0 ? path.substring(0, cut) : '.';
    final seq = ++_tmpSequence;
    return '$dir${Platform.pathSeparator}$name'
        '.tmp-$pid-${DateTime.now().microsecondsSinceEpoch}-$seq';
  }

  /// 列出目录下的 JSON 文件（目录不存在/不可读返回空表）。
  static List<File> listJsonFiles(String dir, {bool recursive = false}) {
    try {
      final d = Directory(dir);
      if (!d.existsSync()) return const [];
      return d
          .listSync(recursive: recursive)
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.json'))
          .toList();
    } catch (e, st) {
      swallow(e, st);
      return const [];
    }
  }

  static bool delete(String path) {
    try {
      final f = File(path);
      if (!f.existsSync()) return true;
      f.deleteSync();
      return true;
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }
}
