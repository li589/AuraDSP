import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show AssetManifest, rootBundle;

import '../../../core/config.dart';
import '../../../core/error_sink.dart';
import 'milkdrop_preset.dart';

/// 内置 MilkDrop 预设的资产落盘（r65；分类库扩展）。
///
/// 整个 assets/milkdrop/ 分类树随包发布，但原生 projectM 桥只能
/// 加载真实文件路径——'builtin:' 伪路径恒被拒（r64 验收定罪）。
/// 启动时按 AssetManifest 把全部脚本释放到用户数据目录
/// milkdrop_builtins/（保留分类子目录），并把根目录回填
/// [MilkdropPreset.builtinDir]。内容版本戳 bump 时整表重写；
/// 单文件缺失时单独补齐，不再只处理三只历史预设。
abstract final class MilkdropBuiltinStaging {
  /// 内容版本戳。**改动 assets/milkdrop/ 下任何 .milk 都必须 bump**，
  /// 否则 `_stage()` 判定「戳一致 → 全部跳过」，用户数据目录里上次
  /// 落盘的旧副本永远不会被重写。
  ///
  /// 2026-12-14：v5 —— 修掉三处导致全部预设黑屏的着色器缺陷
  /// （comp 域引用 texsize、局部变量撞保留宏 ang、基础色直接乘 q11）。
  /// 这三处在 v4 落盘的副本里全都存在，而业主实测「黑屏依旧」正是
  /// 因为戳没变、旧副本没被覆盖。**这是本轮真实根因，不是探针误差。**
  ///
  /// 历史：v4 = 87 个预设按构图重做 + 统一署名；v3 = 落盘扩展为递归
  /// 分类树（bump 后清理旧平铺副本）。
  static const int _contentVersion = 498060;

  /// 当前资产内容版本戳（仅供测试核对，避免再次写死漂移）。
  @visibleForTesting
  static int get debugContentVersion => _contentVersion;

  /// Flutter 资产清单中的内置脚本前缀。
  static const String _assetPrefix = 'assets/milkdrop/';
  static bool _done = false;
  static Future<void>? _inFlightFuture;

  /// 最近一次从 AssetManifest 读到的当前内置资产相对路径（`/` 分隔）。
  /// 扫描器用它过滤旧安装目录里残留的已下架脚本；null = 尚未成功读取。
  static List<String>? _stagedAssetRelPaths;
  static List<String>? get stagedAssetRelPaths => _stagedAssetRelPaths;

  /// 测试缝（VIZ-7）：静态闩锁使同一进程内无法重演「冷启动落盘」，
  /// 用例以临时数据目录 + 清闩模拟全新启动。
  @visibleForTesting
  static void debugResetLatch() {
    _done = false;
    _inFlightFuture = null;
  }

  /// APP2-143: 并发调用共享同一 Future，不提前返回。
  static Future<void> ensureStaged() {
    if (_done) return Future.value();
    return _inFlightFuture ??= _stage().whenComplete(() {
      _inFlightFuture = null;
    });
  }

  static Future<void> _stage() async {
    try {
      final dirPath = ConfigManager.path('milkdrop_builtins');
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final assets = manifest
          .listAssets()
          .where(
            (path) =>
                path.startsWith(_assetPrefix) &&
                (path.toLowerCase().endsWith('.milk') ||
                    path.toLowerCase().endsWith('.milkdrop')),
          )
          .toList(growable: false);
      if (assets.isEmpty) {
        throw StateError('MilkDrop asset manifest contains no presets');
      }
      final relPaths = assets
          .map((path) => path.substring(_assetPrefix.length))
          .toList(growable: false);
      _stagedAssetRelPaths = relPaths;
      MilkdropPreset.setBuiltinAssetAllowlist(relPaths.toSet());
      final prepared = await Isolate.run(() {
        final dir = Directory(dirPath);
        dir.createSync(recursive: true);
        final sep = Platform.pathSeparator;
        final stampFile = File('${dir.path}$sep.version');
        var stamp = '';
        final recorded = <String, int>{};
        if (stampFile.existsSync()) {
          final lines = stampFile.readAsStringSync().split('\n');
          stamp = lines.first.trim();
          for (final line in lines.skip(1)) {
            final i = line.lastIndexOf(':');
            if (i > 0) {
              final len = int.tryParse(line.substring(i + 1).trim());
              if (len != null) recorded[line.substring(0, i)] = len;
            }
          }
        }
        final stale = stamp != '$_contentVersion';
        final missing = <String>[];
        final lengths = <String, int>{};
        for (final asset in assets) {
          final rel = asset.substring(_assetPrefix.length);
          final out = File('$dirPath$sep${rel.replaceAll('/', sep)}');
          // APP2-143: 长度与清单不符（截断残留）视为缺失重写。
          if (!stale &&
              out.existsSync() &&
              (recorded[rel] == null ||
                  out.lengthSync() == recorded[rel])) {
            lengths[rel] = out.lengthSync();
            continue;
          }
          missing.add(rel);
        }
        return (stale: stale, missing: missing, lengths: lengths);
      });
      final sep = Platform.pathSeparator;
      final lengths = Map<String, int>.of(prepared.lengths);
      for (final rel in prepared.missing) {
        final asset = '$_assetPrefix$rel';
        final data = await rootBundle.load(asset);
        final bytes =
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        final out = File('$dirPath$sep${rel.replaceAll('/', sep)}');
        await out.parent.create(recursive: true);
        // APP2-143: 临时文件 + rename 原子落盘。
        final tmpFile = File('${out.path}.tmp');
        await tmpFile.writeAsBytes(bytes, flush: true);
        try {
          await tmpFile.rename(out.path);
        } on FileSystemException {
          // Windows rename 不覆盖已存在目标。
          if (await out.exists()) await out.delete();
          await tmpFile.rename(out.path);
        }
        lengths[rel] = bytes.length;
      }
      // 不按文件名清理任何旧分类/平铺副本：这些目录也可能包含用户手工
      // 放入的脚本，而当前没有覆盖整个旧树的可信清单。旧引用由
      // MilkdropPreset.resolveFilePath 迁移到唯一当前资产；旧文件保留。
      // VIZ-7：戳文件名必须与读侧一致（.version）。首行版本，其后
      // rel:length 清单供截断检测（APP2-143）。
      final stampLines = <String>[
        '$_contentVersion',
        for (final e in lengths.entries) '${e.key}:${e.value}',
      ];
      await File('$dirPath$sep.version')
          .writeAsString(stampLines.join('\n'));
      // builtinDir 在文件全部落盘后才回填：此前先回填，首帧可能
      // 拿到尚不存在的路径去 select（靠控制器冷却重试自愈）。
      MilkdropPreset.builtinDir = dirPath;
      _done = true;
    } catch (e, st) {
      // 落盘失败不阻断可视化：内置预设回落声明参数的 Dart 渲染。
      // 审查 F4：_done 只在成功后置位——失败不闩锁，后续调用
      // （如下次进入可视化页）会重试落盘；_inFlight 防并发重入。
      swallow(e, st);
    }
  }
}
