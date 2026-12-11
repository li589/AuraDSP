/*
 * liveprog_library.dart — Liveprog 脚本库（本地文件系统与外部文件夹聚合）
 */
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../core/config.dart';
import '../../core/error_sink.dart';
import '../../core/io/document_store.dart';
import '../../core/io/resource_gate.dart';
import '../../platform/platform_profile.dart';

/// 脚本库条目
class LiveprogItem {
  final String name;
  final String path;
  final bool isExternal;
  final String folderName;

  const LiveprogItem({
    required this.name,
    required this.path,
    this.isExternal = false,
    this.folderName = '',
  });
}

abstract final class LiveprogLibrary {
  static String? _dir;

  /// 脚本入口 FileGate L1（v3 §3.5）：单文件 ≤1MB，超限/坏文件隔离计数，
  /// 不中断整批加载。
  static const maxScriptBytes = 1024 * 1024;

  /// 最近一次 listAll 跳过的文件数（超限或不可读），供页面提示。
  static int lastSkipped = 0;

  /// 门检：null = 放行，否则为原因码（'tooLarge' / 'unreadable'）。
  /// 读取策略统一走 ResourceGate（大小上限 + UTF-8 严格解码）。
  static String? gateCheck(File f) {
    final read = ResourceGate.readText(f.path, maxBytes: maxScriptBytes);
    switch (read.issue) {
      case ResourceIssue.ok:
        return null;
      case ResourceIssue.tooLarge:
        return 'tooLarge';
      default:
        return 'unreadable';
    }
  }

  /// 统一走 ConfigManager.dataDir（S5b 起用户数据根）
  static String get dir => _dir ??= ConfigManager.dataPath('liveprog');

  /// 聚合本地库与用户自定义外部目录
  static List<LiveprogItem> listAll(List<String> customDirs) {
    final items = <LiveprogItem>[];
    lastSkipped = 0;

    void collect(Directory d, {required bool external, required String folder}) {
      for (final f in d.listSync(followLinks: false).whereType<File>()) {
        final p = f.path.toLowerCase();
        if (!(p.endsWith('.eel') || p.endsWith('.txt'))) continue;
        // 坏文件隔离——跳过并计数，不中断整批。
        if (gateCheck(f) != null) {
          lastSkipped++;
          continue;
        }
        items.add(LiveprogItem(
          name: f.uri.pathSegments.last,
          path: f.path,
          isExternal: external,
          folderName: folder,
        ));
      }
    }

    // 1. 本地默认目录
    try {
      final d = Directory(dir);
      if (d.existsSync()) collect(d, external: false, folder: 'Local');
    } catch (e, st) {
      swallow(e, st);
    }

    // 2. 外部预设目录
    for (final cDir in customDirs) {
      try {
        final d = Directory(cDir);
        if (!d.existsSync()) continue;
        final segments = d.uri.pathSegments.where((s) => s.isNotEmpty);
        final folderName = segments.isNotEmpty ? segments.last : cDir;
        for (final f in d.listSync(recursive: true, followLinks: false).whereType<File>()) {
          final p = f.path.toLowerCase();
          if (!(p.endsWith('.eel') || p.endsWith('.txt'))) continue;
          if (gateCheck(f) != null) {
            lastSkipped++;
            continue;
          }
          items.add(LiveprogItem(
            name: f.uri.pathSegments.last,
            path: f.path,
            isExternal: true,
            folderName: folderName,
          ));
        }
      } catch (e, st) {
        swallow(e, st);
      }
    }

    items.sort((a, b) => a.name.compareTo(b.name));
    return items;
  }

  /// 异步读取指定目录中的脚本条目（支持坏文件隔离 FileGate L1）
  static Future<List<LiveprogItem>> listDirAsync(
    String dirPath, {
    required bool isExternal,
    required String folderName,
  }) async {
    // APP2-63: 真隔离执行，逐文件门检整读不占 UI isolate。
    final (items, skipped) = await Isolate.run(() {
      final items = <LiveprogItem>[];
      var skipped = 0;
      try {
        final d = Directory(dirPath);
        if (!d.existsSync()) return (items, skipped);

        final files = isExternal
            ? d.listSync(recursive: true, followLinks: false).whereType<File>()
            : d.listSync(followLinks: false).whereType<File>();

        for (final f in files) {
          final p = f.path.toLowerCase();
          if (!(p.endsWith('.eel') || p.endsWith('.txt'))) continue;
          if (gateCheck(f) != null) {
            skipped++;
            continue;
          }
          items.add(LiveprogItem(
            name: f.uri.pathSegments.last,
            path: f.path,
            isExternal: isExternal,
            folderName: folderName,
          ));
        }
        items.sort((a, b) =>
            a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      } catch (e, st) {
        swallow(e, st);
      }
      return (items, skipped);
    });
    lastSkipped = skipped;
    return items;
  }

  static Future<String?> loadFromPath(String filePath) async {
    final read = ResourceGate.readText(filePath, maxBytes: maxScriptBytes);
    return read.ok ? read.text : null;
  }

  /// APP2-64/66: 脚本名归一化；非法返回 null。
  /// 无扩展名补 .eel（rename 另补旧扩展名），大写扩展名不双拼，
  /// Windows 保留名与尾随点拒绝。
  static String? normalizeScriptName(String raw,
      {String defaultExt = '.eel'}) {
    final name = raw.trim();
    if (name.isEmpty ||
        name.contains(RegExp(r'[\\/:*?"<>|]')) ||
        name.contains('..') ||
        name.endsWith('.')) {
      return null;
    }
    final stem = name.split('.').first.toUpperCase();
    const reserved = {
      'CON', 'PRN', 'AUX', 'NUL',
      'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
      'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
    };
    if (reserved.contains(stem)) return null;
    final lower = name.toLowerCase();
    if (lower.endsWith('.eel') || lower.endsWith('.txt')) return name;
    return '$name$defaultExt';
  }

  static String _resolved(String path) {
    try {
      return File(path).resolveSymbolicLinksSync();
    } catch (e) {
      // swallow: 路径不存在/链接断裂是预期输入，逐级回落到绝对路径
      try {
        final f = File(path).absolute;
        return '${f.parent.resolveSymbolicLinksSync()}'
            '${Platform.pathSeparator}${f.uri.pathSegments.last}';
      } catch (e2) {
        // swallow: 父目录亦不可解析时以绝对路径兜底，不中断扫描
        return File(path).absolute.path;
      }
    }
  }

  /// 路径收敛：只允许操作本地库或已登记外部目录之下的文件。
  /// APP2-57: 先解析符号链接，链接指向库外即拒绝。
  static bool _isUnderLibrary(String filePath, List<String> customDirs) {
    final abs = PlatformProfile.pathKey(_resolved(filePath));
    final roots = <String>[dir, ...customDirs];
    for (final r in roots) {
      final root = PlatformProfile.pathKey(_resolved(r));
      if (abs == root) continue;
      if (abs.startsWith(root + Platform.pathSeparator)) return true;
    }
    return false;
  }

  /// 删除库内脚本
  static bool deletePath(String filePath, List<String> customDirs) {
    try {
      if (!_isUnderLibrary(filePath, customDirs)) return false;
      return DocumentStore.delete(filePath);
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 重命名库内脚本
  static bool renamePath(
      String oldPath, String newName, List<String> customDirs) {
    try {
      if (!_isUnderLibrary(oldPath, customDirs)) return false;
      final old = File(oldPath);
      if (!old.existsSync() || gateCheck(old) != null) return false;
      final oldLower = oldPath.toLowerCase();
      final ext = oldLower.endsWith('.txt') ? '.txt' : '.eel';
      final normalized = normalizeScriptName(newName, defaultExt: ext);
      if (normalized == null) return false;
      final read = ResourceGate.readText(oldPath, maxBytes: maxScriptBytes);
      if (!read.ok) return false;
      final sep = Platform.pathSeparator;
      final parent = old.parent.path;
      final target = '$parent$sep$normalized';
      if (target == oldPath || ResourceGate.fileExists(target)) return false;
      if (!DocumentStore.writeText(target, read.text!)) return false;
      if (!DocumentStore.delete(oldPath)) {
        // APP2-64: 删旧失败回滚新文件，不报假成功。
        DocumentStore.delete(target);
        return false;
      }
      return true;
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  static bool save(String name, String text, [String? targetDir]) {
    try {
      final normalized = normalizeScriptName(name);
      if (normalized == null) return false;
      if (utf8.encode(text).length > maxScriptBytes) return false;
      // APP2-66: 指定目录不存在即失败，不静默改存本地库。
      if (targetDir != null && !Directory(targetDir).existsSync()) {
        return false;
      }
      final outDir = targetDir ?? dir;
      return DocumentStore.writeText(
          '$outDir${Platform.pathSeparator}$normalized', text);
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 新建模板：@init 段必须含至少一条语句（vendor 解析器约束）
  static const template = '''/* AuraDSP Liveprog — EEL2 实时脚本
 * 寄存器：spl0/spl1 = 左右样本（读写）, srate = 采样率
 * slider1..8 = 页面滑块（实时生效）
 * 支持头部定义参数：slider1:1.0<0,2,0.01>总音量增益
 */
slider1:1.0<0,2,0.01>总音量增益

@init
dbg = 0;

@sample
spl0 *= slider1;
spl1 *= slider1;
''';
}
