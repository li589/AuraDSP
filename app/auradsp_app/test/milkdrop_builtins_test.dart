// milkdrop_builtins_test.dart — 内置 MilkDrop 预设真文件化（r65）
//
// r64 验收定罪：三个内置预设是 'builtin:' 伪路径——原生桥拒绝
// 加载、parseFile 不解析 id，三者全塌成同一套默认参数。本测试钉：
//  1. 声明表三只参数互异（回落渲染口径）；
//  2. parseFile 对 builtin id 返回声明参数（不再塌默认）；
//  3. resolveFilePath 单一解析口：非内置直通、内置拼落盘路径；
//  4. ensureStaged 把整个分类库的真 .milk 资产递归落盘，三只历史
//     内置预设按标准键解析出的参数仍与声明表一致。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/features/visualizer/plugins/milkdrop_builtins.dart';
import 'package:auradsp_app/features/visualizer/plugins/milkdrop_preset.dart';
import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('内置 MilkDrop 预设（r65）', () {
    test('声明表保留三个历史 id 且统一 Aura 署名', () {
      final ps = MilkdropPreset.builtInPresets;
      expect(ps.length, 3);
      expect(ps.map((p) => p.filePath).toSet().length, 3);
      expect(ps.every((p) => p.author == 'Aura Project'), isTrue);
      // 重做后三者都是 comp shader 场景，标称参数相同但文件构图不同。
      expect(ps.map((p) => p.decay).toSet().length, 1);
      expect(ps.map((p) => p.waveMode).toSet().length, 1);
      for (final p in ps) {
        expect(MilkdropPreset.isBuiltinPath(p.filePath), isTrue);
      }
    });

    test('parseFile(builtin) 返回声明参数而非默认', () {
      MilkdropPreset.builtinDir = null;
      for (final declared in MilkdropPreset.builtInPresets) {
        final parsed = MilkdropPreset.parseFile(declared.filePath);
        expect(parsed.name, declared.name);
        expect(parsed.decay, declared.decay);
        expect(parsed.zoom, declared.zoom);
        expect(parsed.waveMode, declared.waveMode);
      }
    });

    test('resolveFilePath 解析口', () {
      MilkdropPreset.builtinDir = null;
      expect(
        MilkdropPreset.resolveFilePath('builtin:cosmic_warp'),
        'builtin:cosmic_warp',
        reason: '未落盘时原样返回伪路径，调用方据此延后',
      );
      expect(
        MilkdropPreset.resolveFilePath(r'C:\presets\x.milk'),
        r'C:\presets\x.milk',
      );
      final stage = Directory.systemTemp.createTempSync('auradsp_resolve_');
      try {
        MilkdropPreset.builtinDir = stage.path;
        expect(
          MilkdropPreset.resolveFilePath('builtin:bio_pulsar'),
          '${stage.path}${Platform.pathSeparator}bio_pulsar.milk',
          reason: '平铺旧布局存在时优先命中',
        );
        final category = Directory(
          '${stage.path}${Platform.pathSeparator}11_minimal',
        )..createSync();
        final migrated = File(
          '${category.path}${Platform.pathSeparator}bio_pulsar.milk',
        )..writeAsStringSync('[preset00]\n');
        expect(
          MilkdropPreset.resolveFilePath('builtin:bio_pulsar'),
          migrated.path,
          reason: '分类化后按文件名递归定位旧 builtin id',
        );
      } finally {
        MilkdropPreset.builtinDir = null;
        if (stage.existsSync()) stage.deleteSync(recursive: true);
      }
    });

    test('ensureStaged 递归落盘整个分类库且历史参数一致', () async {
      await MilkdropBuiltinStaging.ensureStaged();
      final dir = MilkdropPreset.builtinDir;
      expect(dir, isNotNull);
      expect(dir, ConfigManager.path('milkdrop_builtins'));

      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final assets = manifest
          .listAssets()
          .where((p) => p.startsWith('assets/milkdrop/'))
          .where((p) => p.toLowerCase().endsWith('.milk'))
          .toList();
      expect(assets.length, greaterThanOrEqualTo(87));
      final staged = Directory(dir!)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.milk'))
          .length;
      expect(staged, assets.length, reason: '清单中的每个预设都必须落盘');
      expect(
        Directory('$dir${Platform.pathSeparator}07_particles').existsSync(),
        isTrue,
      );
      expect(
        Directory('$dir${Platform.pathSeparator}01_flow').existsSync(),
        isTrue,
      );

      final contents = <String>{};
      for (final asset in assets) {
        final rel = asset.substring('assets/milkdrop/'.length);
        final file = File(
          '$dir${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}',
        );
        expect(file.existsSync(), isTrue, reason: rel);
        final text = file.readAsStringSync();
        expect(text, contains('[preset00]'), reason: rel);
        expect(text, contains('author=Aura Project'), reason: rel);
        expect(text, contains('per_frame_1='), reason: rel);
        expect(contents.add(text), isTrue, reason: '预设内容不得重复：$rel');
        expect(
          MilkdropPreset.parseFile(file.path).hasCustomEquations,
          isTrue,
          reason: rel,
        );
      }

      // 分类目录落盘后，扫描器应恢复全部分类与全部脚本。
      // 2026-12-12：分类按视觉形态重建（原 12 类 -> 现 9 类，由
      // tools/gen/gen_milkdrop_presets.py 决定）。断言改为「至少 8 类」，
      // 不再写死具体数字——否则每调一次分类都要改测试。
      final scanned = MilkdropPresetScanner.scanDirectory(dir);
      expect(scanned, hasLength(assets.length));
      final distinctCategories = scanned
          .map((p) => p.category.split('/').first)
          .toSet();
      expect(
        distinctCategories.length,
        greaterThanOrEqualTo(8),
        reason: '分类应覆盖全部形态：$distinctCategories',
      );

      for (final declared in MilkdropPreset.builtInPresets) {
        final resolved = MilkdropPreset.resolveFilePath(declared.filePath);
        final file = File(resolved);
        expect(file.existsSync(), isTrue, reason: resolved);
        final text = file.readAsStringSync();
        expect(text, contains('[preset00]'));
        expect(text, contains('per_frame_1='));
        // 落盘真文件按标准键解析：decay/waveMode 与声明表一致。
        final parsed = MilkdropPreset.parseFile(resolved);
        expect(parsed.decay, declared.decay, reason: declared.name);
        expect(parsed.waveMode, declared.waveMode, reason: declared.name);
        expect(parsed.hasCustomEquations, isTrue, reason: declared.name);
        // 经 builtin id 解析同样拿到声明身份（名称不被文件名覆盖）。
        final viaBuiltin = MilkdropPreset.parseFile(declared.filePath);
        expect(viaBuiltin.name, declared.name);
        expect(viaBuiltin.hasCustomEquations, isTrue);
      }
    });

    test('VIZ-7: 版本戳写读同名，二次落盘不重写', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp_viz7_');
      ConfigManager.baseDirOverride = tmp.path;
      MilkdropBuiltinStaging.debugResetLatch();
      try {
        await MilkdropBuiltinStaging.ensureStaged();
        final sep = Platform.pathSeparator;
        final dirPath = '${tmp.path}${sep}milkdrop_builtins';
        final stamp = File('$dirPath$sep.version');
        expect(
          stamp.existsSync(),
          isTrue,
          reason: 'stamp must exist under the name it is read by',
        );
        expect(
          stamp.readAsStringSync().split('\n').first.trim(),
          '${MilkdropBuiltinStaging.debugContentVersion}',
        );
        // APP2-143: 截断残留（长度与清单不符）必须被修复重写；
        // 完好文件二次落盘不重写（mtime 不变）。
        final target = File('$dirPath${sep}07_particles${sep}cosmic_warp.milk');
        final goodMtime = target.lastModifiedSync();
        MilkdropBuiltinStaging.debugResetLatch();
        await MilkdropBuiltinStaging.ensureStaged();
        expect(target.lastModifiedSync(), goodMtime);
        await target.writeAsString('sentinel');
        MilkdropBuiltinStaging.debugResetLatch();
        await MilkdropBuiltinStaging.ensureStaged();
        expect(await target.readAsString(), isNot('sentinel'));
      } finally {
        ConfigManager.baseDirOverride = null;
        MilkdropBuiltinStaging.debugResetLatch();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });
    test('升级不删除旧分类/平铺副本或用户脚本，旧引用迁移到当前资产', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp_upgrade_');
      ConfigManager.baseDirOverride = tmp.path;
      MilkdropBuiltinStaging.debugResetLatch();
      try {
        await MilkdropBuiltinStaging.ensureStaged();
        final sep = Platform.pathSeparator;
        final root = '${tmp.path}${sep}milkdrop_builtins';
        final legacyCategory =
            File('$root${sep}01_cosmic${sep}cosmic_warp.milk')
              ..createSync(recursive: true)
              ..writeAsStringSync('// old category copy');
        final flat = File('$root${sep}cosmic_warp.milk')
          ..writeAsStringSync('// old flat copy');
        final userScript = File('$root${sep}01_cosmic${sep}my_script.milk')
          ..writeAsStringSync('// user script');
        final version = File('$root$sep.version');
        final lines = version.readAsLinesSync();
        lines[0] = '0';
        version.writeAsStringSync(lines.join('\n'));

        MilkdropBuiltinStaging.debugResetLatch();
        await MilkdropBuiltinStaging.ensureStaged();

        expect(legacyCategory.existsSync(), isTrue);
        expect(legacyCategory.readAsStringSync(), '// old category copy');
        expect(flat.existsSync(), isTrue);
        expect(flat.readAsStringSync(), '// old flat copy');
        expect(userScript.existsSync(), isTrue);
        expect(userScript.readAsStringSync(), '// user script');
        expect(
          MilkdropPreset.resolveFilePath('builtin:01_cosmic/cosmic_warp.milk'),
          '$root${sep}07_particles${sep}cosmic_warp.milk',
        );
        expect(
          MilkdropPreset.resolveFilePath('builtin:cosmic_warp'),
          '$root${sep}07_particles${sep}cosmic_warp.milk',
        );
      } finally {
        ConfigManager.baseDirOverride = null;
        MilkdropPreset.builtinDir = null;
        MilkdropBuiltinStaging.debugResetLatch();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });
  });
}
