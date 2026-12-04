import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

import '../../../core/config.dart';
import '../../../core/error_sink.dart';
import 'milkdrop_preset.dart';

/// 内置 MilkDrop 预设的资产落盘（r65）。
///
/// 三只内置预设随包以真 .milk 资产发布（assets/milkdrop/），但
/// 原生 projectM 桥只能加载真实文件路径——'builtin:' 伪路径恒
/// 被拒（r64 验收定罪）。启动时把资产释放到用户数据目录
/// milkdrop_builtins/ 并把目录回填 [MilkdropPreset.builtinDir]，
/// 此后所有文件用途统一经 MilkdropPreset.resolveFilePath 解析。
/// 内容版本戳 bump 时整表重写；单文件缺失时单独补齐。
abstract final class MilkdropBuiltinStaging {
  /// 2026-12-04：v2 —— Neon Vortex 方程改为平滑旋臂（旧版 5*ang
  /// 逐像素扭转让原生 projectM 呈现链条状碎曲线）。版本戳 bump
  /// 后旧落盘文件会在下次启动整表重写。
  static const int _contentVersion = 2;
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
        for (final preset in MilkdropPreset.builtInPresets) {
          final id = preset.filePath.substring('builtin:'.length);
          final out = File('${dir.path}$sep$id.milk');
          if (!stale && out.existsSync()) continue;
          missing.add(id);
        }
        return (stale: stale, missing: missing);
      });
      final sep = Platform.pathSeparator;
      for (final id in prepared.missing) {
        final data = await rootBundle.load('assets/milkdrop/$id.milk');
        final out = File('$dirPath$sep$id.milk');
        await out.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      if (prepared.stale) {
        // VIZ-7（2026-11-30 增量审查）：戳文件名必须与读侧一致
        // （.version）。此前写 'version' 读 '.version'，戳恒读
        // 不到 ⇒ 每次冷启动都判 stale、三只 .milk 全量重写，
        // 内容版本 bump 机制同时被「恒重写」掩盖失效。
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
