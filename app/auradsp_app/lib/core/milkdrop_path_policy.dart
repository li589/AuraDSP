// MilkDrop 预设路径来源策略（2026-12-21 APP 中优先级）。
//
// 用户预设里的 visualizer.milkdropPresetPath 是普通字符串，曾经原样进入
// 原生 projectM。策略：允许可移植 builtin 引用，或位于用户已选文件/目录
//（PathMemory）内的普通 .milk/.milkdrop 文件；拒绝任意绝对路径、目录、
// 链接、越根路径和超大文件。
import 'dart:io';

import '../platform/platform_profile.dart';
import 'io/resource_gate.dart';

abstract final class MilkdropPathPolicy {
  static const int maxPresetBytes = ResourceGate.maxTextBytes;

  static bool isTrusted(
    String path, {
    required Iterable<String> allowedFiles,
    required Iterable<String> allowedDirs,
  }) {
    if (path.isEmpty) return false;
    if (path.startsWith('builtin:')) {
      final tail = path.substring('builtin:'.length);
      if (tail.isEmpty || tail.contains('\\')) return false;
      if (!RegExp(r'^[A-Za-z0-9_./-]+$').hasMatch(tail)) return false;
      // RV22-APP-12：与下游 escapesBuiltinRoot 同口径——绝对（/x）、
      // ./x、a//b、a/./b 等段形态下游判越根永不加载，策略侧先拒，
      // 不让死路径进持久化。盘符形态已被正则的冒号排除。
      for (final part in tail.split('/')) {
        if (part.isEmpty || part == '.' || part == '..') return false;
      }
      return true;
    }
    try {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type != FileSystemEntityType.file) return false;
      final lower = path.toLowerCase();
      if (!lower.endsWith('.milk') && !lower.endsWith('.milkdrop')) {
        return false;
      }
      final file = File(path);
      final size = file.statSync().size;
      if (size <= 0 || size > maxPresetBytes) return false;
      final real = file.resolveSymbolicLinksSync();
      for (final allowed in allowedFiles) {
        if (allowed.isEmpty) continue;
        try {
          final a = File(allowed);
          if (a.existsSync() &&
              PlatformProfile.pathKey(a.resolveSymbolicLinksSync()) ==
                  PlatformProfile.pathKey(real)) {
            return true;
          }
        } catch (e) {
          // swallow: 候选文件不存在/断链/无权限，跳过该授权项
        }
      }
      for (final dir in allowedDirs) {
        if (dir.isEmpty) continue;
        try {
          final root = Directory(dir);
          if (!root.existsSync()) continue;
          if (_isInside(
            root.resolveSymbolicLinksSync(),
            real,
          )) {
            return true;
          }
        } catch (e) {
          // swallow: 候选目录不可解析或不存在，跳过该授权目录
        }
      }
      return false;
    } catch (e) {
      // swallow: 路径 stat/解析失败时按不可信拒绝，返回 false
      return false;
    }
  }

  static bool _isInside(String root, String target) {
    String norm(String p) {
      var s = p.replaceAll('\\', '/');
      if (!s.endsWith('/')) s = '$s/';
      return PlatformProfile.pathKey(s);
    }

    return norm(target).startsWith(norm(root));
  }
}
