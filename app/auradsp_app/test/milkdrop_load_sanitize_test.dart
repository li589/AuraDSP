// MilkDrop 加载端收口（2026-12-22）：config/session 的非法路径在加载时
// 清空并立即覆盖，不保留旧值或做隔离兼容。
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/path_memory.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/visualizer_types.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late Directory allowedDir;
  late File outside;
  late File allowed;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('auradsp_milk_load_');
    ConfigManager.baseDirOverride = temp.path;
    allowedDir = Directory('${temp.path}/presets')..createSync();
    PathMemory.setMilkdropDirs([allowedDir.path]);
    outside = File('${temp.path}/evil.milk')..writeAsStringSync('x');
    allowed = File('${allowedDir.path}/good.milk')..writeAsStringSync('x');
  });

  tearDown(() {
    ConfigManager.baseDirOverride = null;
    try {
      temp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('config.json 越根路径启动时清空并立即覆盖', () {
    ConfigManager.save(
      AppConfig(
        visualizerConfig: const VisualizerConfig()
            .copyWith(milkdropPresetPath: outside.path),
      ),
    );
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    expect(m.visualizerConfig.value.milkdropPresetPath, isNull);
    final raw = jsonDecode(
      File('${temp.path}/config.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final viz = raw['visualizer'] as Map?;
    expect(viz?['milkdropPresetPath'], isNull,
        reason: '加载端清洗后必须直接覆盖旧 config');
  });

  test('合法 builtin 与授权目录内用户路径保留', () {
    ConfigManager.save(
      AppConfig(
        visualizerConfig: const VisualizerConfig()
            .copyWith(milkdropPresetPath: allowed.path),
      ),
    );
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    expect(m.visualizerConfig.value.milkdropPresetPath, allowed.path);

    ConfigManager.save(
      AppConfig(
        visualizerConfig: const VisualizerConfig()
            .copyWith(milkdropPresetPath: 'builtin:cosmic_warp'),
      ),
    );
    final builtin = AppModel(testing: true);
    addTearDown(builtin.dispose);
    expect(builtin.visualizerConfig.value.milkdropPresetPath,
        'builtin:cosmic_warp');
  });

  test('session 越根路径恢复时清空并覆盖 config.json', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    ConfigManager.save(
      AppConfig(
        visualizerConfig: const VisualizerConfig()
            .copyWith(milkdropPresetPath: 'builtin:cosmic_warp'),
      ),
    );
    final restored = SessionMemory.restoreMemoryImage(m, {
      'version': SessionMemory.schemaVersion,
      'visualizer': {
        'style': 'projectM',
        'milkdropPresetPath': outside.path,
      },
    });
    expect(restored, isTrue);
    expect(m.visualizerConfig.value.milkdropPresetPath, isNull);
    final raw = jsonDecode(
      File('${temp.path}/config.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect((raw['visualizer'] as Map?)?['milkdropPresetPath'], isNull,
        reason: '污染会话恢复后 config 也必须落成清洗后的 null');
  });
}
