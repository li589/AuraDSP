// builtin_dirs.dart — 安装内置目录登记（资源计划 P2 / Part B1）。
//
// 打包期由 pack 定版在 <exeDir>/resources/builtin_dirs.json 登记
// 安装目录下四类资源位置（installer pack.py finalize 生成，Linux
// 经 merge_resources.py 同源）；App 启动读取，把「安装内置」目录
// 交给各消费方（插件扫描目录、脚本库、资源定位器）。
//
// 容错口径：文件缺失、损坏、版本不认 → 空登记，全部消费方回退
// 既有探测/播种口径，绝不因登记文件问题影响启动。进程内缓存
// 一份（登记在运行期不变）。

import 'dart:io';

import '../../platform/platform_profile.dart';
import '../error_sink.dart';
import 'resource_gate.dart';

class BuiltinDirs {
  BuiltinDirs._(this.byKind);

  /// kind（convolver/ddc/liveprog/plugins）→ 绝对路径。
  final Map<String, String> byKind;

  static const kinds = ['convolver', 'ddc', 'liveprog', 'plugins', 'milkdrop'];

  String? operator [](String kind) => byKind[kind];

  static BuiltinDirs? _cache;

  static BuiltinDirs load() => _cache ??= _load();

  static void resetCacheForTesting() => _cache = null;

  static BuiltinDirs _load() {
    try {
      final sep = Platform.pathSeparator;
      final resOverride = PlatformProfile.builtinResourcesDirOverride;
      final exeDir = PlatformProfile.executableDir;
      final roots = <String>[
        if (resOverride != null && resOverride.isNotEmpty) resOverride,
        if (exeDir.isNotEmpty) '$exeDir${sep}resources',
      ];
      for (final resRoot in roots) {
        final f = File('$resRoot${sep}builtin_dirs.json');
        if (!f.existsSync()) continue;
        // APP1-111（2026-12-28）：经 ResourceGate 读——带大小上限，坏文件
        // 按读不动处理（continue → 空登记），不再是无限额的 readAsStringSync。
        final read = ResourceGate.readJson(f.path);
        if (!read.ok) continue;
        final decoded = read.data!;
        if (decoded['version'] != 1) continue;
        final out = <String, String>{};
        final dirs = decoded['dirs'];
        final baseRoot = Directory(resRoot).parent.path;
        if (dirs is List) {
          for (final d in dirs) {
            if (d is Map) {
              final kind = d['kind'];
              final rel = d['rel'];
              if (kind is String && rel is String && kinds.contains(kind)) {
                out[kind] = '$baseRoot$sep${rel.replaceAll('/', sep)}';
              }
            }
          }
        }
        return BuiltinDirs._(out);
      }
      return BuiltinDirs._(const {});
    } catch (e, st) {
      swallow(e, st);
      return BuiltinDirs._(const {});
    }
  }
}
