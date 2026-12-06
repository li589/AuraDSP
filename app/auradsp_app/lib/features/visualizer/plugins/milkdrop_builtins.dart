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
  /// 2026-12-17：v4 —— 87 个预设按 28 种构图全部重做，统一署名
  /// Aura Project；旧落盘内容必须整表重写。v3 曾把落盘扩展为递归
  /// 分类树，版本戳 bump 后旧平铺副本仍会清理，避免菜单重复。
  static const int _contentVersion = 4;

  /// Flutter 资产清单中的内置脚本前缀。
  static const String _assetPrefix = 'assets/milkdrop/';
  static bool _done = false;
  static bool _inFlight = false;

  /// 测试缝（VIZ-7）：静态闩锁使同一进程内无法重演「冷启动落盘」，
  /// 用例以临时数据目录 + 清闩模拟全新启动。
  @visibleForTesting
  static void debugResetLatch() {
    _done = false;
    _inFlight = false;
  }

  static Future<void> ensureStaged() async {
    if (_done || _inFlight) return;
    _inFlight = true;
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
      final prepared = await Isolate.run(() {
        final dir = Directory(dirPath);
        dir.createSync(recursive: true);
        final sep = Platform.pathSeparator;
        final stampFile = File('${dir.path}$sep.version');
        var stamp = '';
        if (stampFile.existsSync()) {
          stamp = stampFile.readAsStringSync().trim();
        }
        final stale = stamp != '$_contentVersion';
        final missing = <String>[];
        for (final asset in assets) {
          final rel = asset.substring(_assetPrefix.length);
          final out = File('$dirPath$sep${rel.replaceAll('/', sep)}');
          if (!stale && out.existsSync()) continue;
          missing.add(rel);
        }
        return (stale: stale, missing: missing);
      });
      final sep = Platform.pathSeparator;
      for (final rel in prepared.missing) {
        final asset = '$_assetPrefix$rel';
        final data = await rootBundle.load(asset);
        final out = File('$dirPath$sep${rel.replaceAll('/', sep)}');
        await out.parent.create(recursive: true);
        await out.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      if (prepared.stale) {
        // 只清理 v2 及更早版本留下的三只平铺副本；分类树和目录中的
        // 其它文件（包括可能由用户放入的脚本）一律不碰。
        await Isolate.run(() {
          final sep = Platform.pathSeparator;
          for (final id in const ['cosmic_warp', 'bio_pulsar', 'neon_vortex']) {
            final legacy = File('$dirPath$sep$id.milk');
            if (legacy.existsSync()) legacy.deleteSync();
          }
        });
        // VIZ-7：戳文件名必须与读侧一致（.version），否则每次冷启动
        // 都判 stale、整个内置库被无意义重写。
        await File('$dirPath$sep.version').writeAsString('$_contentVersion');
      }
      // builtinDir 在文件全部落盘后才回填：此前先回填，首帧可能
      // 拿到尚不存在的路径去 select（靠控制器冷却重试自愈）。
      MilkdropPreset.builtinDir = dirPath;
      _done = true;
    } catch (e, st) {
      // 落盘失败不阻断可视化：内置预设回落声明参数的 Dart 渲染。
      // 审查 F4：_done 只在成功后置位——失败不闩锁，后续调用
      // （如下次进入可视化页）会重试落盘；_inFlight 防并发重入。
      swallow(e, st);
    } finally {
      _inFlight = false;
    }
  }
}
