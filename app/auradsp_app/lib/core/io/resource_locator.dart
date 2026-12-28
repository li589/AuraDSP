// resource_locator.dart — 安装/配置/资源目录的统一候选顺序。
//
// 方案：docs/10-架构/APP-目录重组与平台适配层方案-2026-11-01.md §5.3。
// 原 PathMemory.fallbackDir 的探测逻辑迁至此，避免各功能各自拼 exe 旁路径。
import 'dart:io';

import '../../platform/platform_profile.dart';
import '../config.dart';
import '../error_sink.dart';
import 'builtin_dirs.dart';

abstract final class ResourceLocator {
  /// `subFolder` 是否是可接受的资源子目录名：单段、非空、无首尾空白，
  /// 不含路径分隔符／盘符冒号／控制字符，也不是 `.` 或 `..`。
  ///
  /// APP1-120（2026-12-28）：此前任意字符串都会被拼进候选（`..\..`、
  /// 绝对路径都行），资源库照着候选去列目录。调用方传的都是代码常量
  /// 或内置枚举（convolver／ddc／liveprog／plugins／milkdrop），没有
  /// 需要放开的原因。
  static bool isValidSubFolder(String subFolder) {
    if (subFolder.isEmpty || subFolder.trim() != subFolder) return false;
    if (subFolder == '.' || subFolder == '..') return false;
    for (final cu in subFolder.codeUnits) {
      if (cu < 0x20 || cu == 0x2f || cu == 0x5c || cu == 0x3a) {
        return false; // 控制字符、/、\、:
      }
    }
    return true;
  }

  /// `resources/{subFolder}` 的候选目录（按优先级）：
  /// builtin_dirs.json 登记的安装内置目录（资源计划 P2，有登记时
  /// 居首——它与下一项 exe 旁 resources 通常同址，登记优先让未
  /// 来登记指向别处时口径仍以打包期为准）→ exe 旁 resources →
  /// exe 旁 assets → 配置中心 resources → 配置中心子目录
  /// → 数据中心 resources → 数据中心子目录 → 工程 assets → 仓库 assets
  /// （末两项是 CWD 相对候选，仅开发期追加，见下）。
  /// 数据中心两项是 S5b XDG 拆分的补项：Linux 用户投放的 IR/DDC 资源
  /// 按规范应落在 $XDG_DATA_HOME，排在配置中心之后不改变既有优先级。
  ///
  /// [subFolder] 不合法时返回空表（失败关闭）：调用方拿不到候选就当
  /// 资源不存在，不会把 `../` 拼出来的目录交给资源库去列。
  ///
  /// [includeDevCandidates] 留空时取平台开关；仅供测试注入两种取值。
  static List<String> candidateDirs(
    String subFolder, {
    bool? includeDevCandidates,
  }) {
    if (!isValidSubFolder(subFolder)) return const [];
    final sep = Platform.pathSeparator;
    final devCandidates =
        includeDevCandidates ?? PlatformProfile.devCandidatesEnabled;
    final exeDir = PlatformProfile.executableDir;
    final builtinOverride = PlatformProfile.builtinResourcesDirOverride;
    final resources = ['resources', subFolder].join(sep);
    final assets = ['assets', subFolder].join(sep);
    final registered = BuiltinDirs.load()[subFolder];
    return [
      ?registered,
      if (builtinOverride != null && builtinOverride.isNotEmpty) ...[
        '$builtinOverride$sep$subFolder',
        '$builtinOverride$sep$resources',
      ],
      if (exeDir.isNotEmpty) ...[
        '$exeDir$sep$resources',
        '$exeDir$sep$assets',
      ],
      ConfigManager.path(resources),
      ConfigManager.path(subFolder),
      ConfigManager.dataPath(resources),
      ConfigManager.dataPath(subFolder),
      // 工程 assets 与仓库 assets 是 CWD 相对候选（flutter run 时 CWD 即
      // app/auradsp_app）：仅开发候选开启时追加（APP1-120，口径同库候选
      // APP3-01）。正式包的 CWD 由快捷方式／启动器任意指定，伪造的
      // assets/ 不能引导初始资源目录；包内资源走上面 exe 旁的两项。
      if (!PlatformProfile.isMobile && devCandidates) ...[
        assets,
        ['..', '..', 'assets', subFolder].join(sep),
      ],
    ];
  }

  /// 所有真实存在的目录（按候选顺序，不做路径键去重）。
  static List<String> existingDirectories(Iterable<String> candidates) {
    final out = <String>[];
    for (final p in candidates) {
      try {
        final d = Directory(p);
        if (d.existsSync()) out.add(d.path);
      } catch (e, st) {
        swallow(e, st);
      }
    }
    return out;
  }

  /// 第一个真实存在的目录；都不存在返回 null。
  static String? firstExistingDirectory(Iterable<String> candidates) {
    final dirs = existingDirectories(candidates);
    return dirs.isEmpty ? null : dirs.first;
  }
}
