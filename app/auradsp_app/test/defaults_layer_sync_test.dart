// T-09：默认层第二分发面（安装目录 defaults/presets）同步。
//
// 关键回归是 P2-8：资产缓存未预载时，ensureInitialized 曾直接 return，
// 导致默认层预设永远不落盘。本用例用测试 seam 跳过硬编码资产读取，只
// 保留默认层分发路径，断言内容写入与工厂目录对账删除。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/defaults/defaults_layer.dart';
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('资产缓存为空时仍同步默认层，并清理未登记的工厂旧档', () {
    final root = Directory.systemTemp.createTempSync('auradsp_defaults_');
    final data = Directory('${root.path}/data')..createSync(recursive: true);
    final install = Directory('${root.path}/install')
      ..createSync(recursive: true);
    final defaultsPresets = Directory('${install.path}/defaults/presets')
      ..createSync(recursive: true);
    final factory = Directory('${data.path}/presets/factory')
      ..createSync(recursive: true);

    final prevBase = ConfigManager.baseDir;
    final prevData = ConfigManager.dataDir;
    try {
      ConfigManager.baseDirOverride = data.path;
      ConfigManager.dataDirOverride = data.path;
      PlatformProfile.configureStorageDirs(builtinResourcesDir: install.path);
      DefaultsLayer.resetForTesting();

      const defaultJson =
          '{"schemaVersion":4,"name":"Defaults Legacy",'
          '"parameters":{"gate":{"threshold":0.2}}}';
      File('${defaultsPresets.path}/legacy.json')
          .writeAsStringSync(defaultJson);
      // 工厂目录里不属于资产/默认层的旧档：present=true 时应删除。
      File('${factory.path}/old.json').writeAsStringSync(
        '{"schemaVersion":4,"name":"Old","parameters":{"gate":{"threshold":0.1}}}',
      );

      PresetLibrary.ensureInitialized(loadBundledAssets: false);

      final written = File('${factory.path}/legacy.json');
      expect(written.existsSync(), isTrue, reason: '资产缓存为空时默认层仍必须落盘（P2-8）');
      expect(written.readAsStringSync(), defaultJson);
      expect(
        File('${factory.path}/old.json').existsSync(),
        isFalse,
        reason: '默认层 present 时未登记工厂档应被对账删除',
      );
    } finally {
      ConfigManager.baseDirOverride = prevBase;
      ConfigManager.dataDirOverride = prevData;
      PlatformProfile.configureStorageDirs();
      DefaultsLayer.resetForTesting();
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
