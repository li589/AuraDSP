/*
 * preset_files_test.dart — 预设文件层行为（2026-10-28）
 *
 * 覆盖三处此前只会静默出错的地方：
 *   1. `_safeFileName` 归一化碰撞：`My Song` 与 `My_Song` 曾落到同一个文件；
 *   2. `importFromFile` 无版本闸门 / 同名静默覆盖；
 *   3. `deletePreset` 依赖「名字 → 归一化文件名」的直接推导（换成哈希名即失效）。
 *
 * 测试进程内 ConfigManager.baseDir 自动指向临时目录（见 config.dart），
 * 不会触碰真实 %APPDATA%。
 */
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/presets.dart';
import 'package:flutter_test/flutter_test.dart';

AuraPreset _p(String name, {double gate = 0.2}) => AuraPreset(
      name: name,
      createdAt: DateTime.now().toIso8601String(),
      params: {
        'gate': {'threshold': gate},
      },
    );

List<AuraPreset> _userPresets() =>
    PresetLibrary.listAll().where((e) => !e.isFactory).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await PresetLibrary.preloadFactoryAssets();
    // 清空用户预设目录，保证每个用例从零开始（同一进程共享 baseDir）。
    final dir = Directory(PresetLibrary.userDir);
    if (dir.existsSync()) {
      for (final f in dir.listSync().whereType<File>()) {
        // 隔离件（.corrupt-*）也必须清掉：否则前序用例的坏档会污染
        // 「恰好一份隔离件」这类计数断言。
        if (f.path.toLowerCase().endsWith('.json') ||
            f.path.contains('.corrupt-')) {
          f.deleteSync();
        }
      }
    }
  });

  group('文件名归一化碰撞', () {
    test('My Song 与 My_Song 共存，各自独立落盘', () {
      final a = _p('My Song', gate: 0.11);
      final b = _p('My_Song', gate: 0.22);
      expect(PresetLibrary.saveUserPreset(a), isTrue);
      expect(PresetLibrary.saveUserPreset(b), isTrue);

      final names = _userPresets().map((e) => e.name).toList()..sort();
      expect(names, ['My Song', 'My_Song'],
          reason: '归一化后同名（my_song）必须靠内容对账/哈希后缀区分');

      final files = Directory(PresetLibrary.userDir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.json'))
          .toList();
      expect(files.length, 2, reason: '两个预设不得写进同一个文件');

      // 各自内容未被对方覆盖
      final gateOf = {
        for (final p in _userPresets())
          p.name: (p.params['gate'] as Map)['threshold'],
      };
      expect(gateOf['My Song'], closeTo(0.11, 1e-9));
      expect(gateOf['My_Song'], closeTo(0.22, 1e-9));
    });

    test('同名保存覆盖原文件，不产生第二份', () {
      expect(PresetLibrary.saveUserPreset(_p('Same Name', gate: 0.3)), isTrue);
      expect(PresetLibrary.saveUserPreset(_p('Same Name', gate: 0.9)), isTrue);

      final mine = _userPresets();
      expect(mine.length, 1, reason: '同名保存是覆盖语义，不是新增');
      expect((mine.first.params['gate'] as Map)['threshold'],
          closeTo(0.9, 1e-9));
    });

    test('deletePreset 按名称对账定位文件（含哈希后缀形态）', () {
      expect(PresetLibrary.saveUserPreset(_p('Take Me')), isTrue);
      expect(PresetLibrary.saveUserPreset(_p('Take_Me')), isTrue);
      expect(_userPresets().length, 2);

      final target =
          _userPresets().firstWhere((e) => e.name == 'Take_Me');
      expect(PresetLibrary.deletePreset(target), isTrue,
          reason: '文件名可能是 take_me_<hash>.json，删除不能靠猜');

      final left = _userPresets();
      expect(left.length, 1);
      expect(left.first.name, 'Take Me', reason: '不得误删同归一化名的另一个预设');

      // 重复删除应返回 false（文件已不存在）
      expect(PresetLibrary.deletePreset(target), isFalse);
    });
  });

  group('导入闸门', () {
    // 每份导入文件放进临时目录下新建的专属子目录，唯一性由操作系统保证。
    // 原先拿微秒时间戳拼文件名：CI 虚拟机上时钟刻度粗，连续两次 writeTemp
    // 可能拿到同一微秒，后写的把先写的覆盖掉——J6b 在 2026-12-12 与
    // 2026-12-13 两次出现「4.5 应被拒」却导入成功（拿到的其实是 4.0 那份
    // 的内容）；本机刻度细，从不复现。把文件名换成一个常量即可稳定复现。
    final tempDirs = <Directory>[];
    String writeTemp(Map<String, dynamic> json) {
      final dir = Directory.systemTemp.createTempSync('aura_import_');
      tempDirs.add(dir);
      final f = File('${dir.path}${Platform.pathSeparator}preset.json');
      f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(json));
      return f.path;
    }

    tearDown(() {
      for (final d in tempDirs) {
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
      tempDirs.clear();
    });

    test('版本高于当前 schema 的文件被拒绝（不当成空预设导入）', () {
      final path = writeTemp({
        'schemaVersion': PresetLibrary.schemaVersionCurrent + 1,
        'name': 'From The Future',
        'parameters': {
          'gate': {'threshold': 0.4},
        },
      });
      expect(PresetLibrary.importFromFile(path), isNull);
      expect(_userPresets().any((e) => e.name == 'From The Future'), isFalse,
          reason: '读不懂的节不能静默落成空预设');
      File(path).deleteSync();

      // 当前版本可正常导入
      final ok = writeTemp({
        'schemaVersion': PresetLibrary.schemaVersionCurrent,
        'name': 'From Today',
        'parameters': {
          'gate': {'threshold': 0.4},
        },
      });
      final imported = PresetLibrary.importFromFile(ok);
      expect(imported, isNotNull);
      expect(imported!.name, 'From Today');
      File(ok).deleteSync();
    });

    test('schema 3 is parseable but rejected by the public import gate', () {
      final path = writeTemp({
        'schemaVersion': 3,
        'name': 'From Schema Three',
        'parameters': {
          'gate': {'threshold': 0.4},
        },
      });
      addTearDown(() {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      });

      final parsed = AuraPreset.fromJson(
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>,
      );
      expect(
        parsed.schemaVersion,
        3,
        reason: 'fromJson remains a permissive data parser for gate tests',
      );
      expect(PresetLibrary.importFromFile(path), isNull);
      expect(_userPresets().any((e) => e.name == 'From Schema Three'), isFalse);
    });

    test('fractional schema 4.5 is rejected while integral 4.0 imports', () {
      final fractional = writeTemp({
        'schemaVersion': 4.5,
        'name': 'Fractional Schema',
        'parameters': {
          'gate': {'threshold': 0.4},
        },
      });
      final integral = writeTemp({
        'schemaVersion': 4.0,
        'name': 'Integral Schema Control',
        'parameters': {
          'gate': {'threshold': 0.6},
        },
      });
      addTearDown(() {
        for (final path in [fractional, integral]) {
          final f = File(path);
          if (f.existsSync()) f.deleteSync();
        }
      });

      expect(PresetLibrary.importFromFile(fractional), isNull);
      expect(
        _userPresets().any((e) => e.name == 'Fractional Schema'),
        isFalse,
      );

      final imported = PresetLibrary.importFromFile(integral);
      expect(imported, isNotNull);
      expect(imported!.schemaVersion, 4);
      expect(imported.name, 'Integral Schema Control');
      expect((imported.params['gate'] as Map)['threshold'], 0.6);
    });

    test('同名导入改名而非覆盖', () {
      expect(PresetLibrary.saveUserPreset(_p('Dup', gate: 0.1)), isTrue);
      final path = writeTemp({
        'schemaVersion': PresetLibrary.schemaVersionCurrent,
        'name': 'Dup',
        'parameters': {
          'gate': {'threshold': 0.8},
        },
      });
      final imported = PresetLibrary.importFromFile(path);
      expect(imported, isNotNull);
      expect(imported!.name, 'Dup (2)');
      File(path).deleteSync();

      final all = _userPresets();
      expect(all.map((e) => e.name).toSet(), {'Dup', 'Dup (2)'});
      final original = all.firstWhere((e) => e.name == 'Dup');
      expect((original.params['gate'] as Map)['threshold'],
          closeTo(0.1, 1e-9), reason: '用户原有的 Dup 不得被导入件覆盖');
    });
  });

  group('listAll schema gate', () {
    test('every scan excludes non-v4 user, root, and factory presets', () {
      PresetLibrary.ensureInitialized();
      final probes = <String, String>{
        '${PresetLibrary.userDir}${Platform.pathSeparator}legacy_user.json':
            'Legacy User',
        '${PresetLibrary.baseDir}${Platform.pathSeparator}legacy_root.json':
            'Legacy Root',
        '${PresetLibrary.factoryDir}${Platform.pathSeparator}legacy_factory.json':
            'Legacy Factory',
      };
      final written = <File>[];
      for (final entry in probes.entries) {
        final f = File(entry.key)
          ..writeAsStringSync(
            jsonEncode({
              'schemaVersion': 3,
              'name': entry.value,
              'parameters': {
                'gate': {'threshold': 0.4},
              },
            }),
          );
        written.add(f);
      }
      final future =
          File(
            '${PresetLibrary.userDir}${Platform.pathSeparator}future_user.json',
          )..writeAsStringSync(
            jsonEncode({
              'schemaVersion': 5,
              'name': 'Future User',
              'parameters': {
                'gate': {'threshold': 0.4},
              },
            }),
          );
      written.add(future);
      addTearDown(() {
        for (final f in written) {
          if (f.existsSync()) f.deleteSync();
        }
      });

      final names = PresetLibrary.listAll().map((e) => e.name).toSet();
      expect(names.intersection(probes.values.toSet()), isEmpty);
      expect(names.contains('Future User'), isFalse);
      // 未来版本不得被删除：原文件改名隔离，内容可恢复。
      expect(future.existsSync(), isFalse);
      final quarantined = Directory(PresetLibrary.userDir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('.corrupt-'))
          .toList();
      expect(quarantined, hasLength(1));
      expect(quarantined.single.readAsStringSync(), contains('Future User'));
    });

    test('every scan excludes schema 4.5 and admits a schema 4 control', () {
      PresetLibrary.ensureInitialized();
      final probes = <String, String>{
        '${PresetLibrary.userDir}${Platform.pathSeparator}fractional_user.json':
            'Fractional User',
        '${PresetLibrary.baseDir}${Platform.pathSeparator}fractional_root.json':
            'Fractional Root',
        '${PresetLibrary.factoryDir}${Platform.pathSeparator}fractional_factory.json':
            'Fractional Factory',
      };
      final written = <File>[];
      for (final entry in probes.entries) {
        final f = File(entry.key)
          ..writeAsStringSync(
            jsonEncode({
              'schemaVersion': 4.5,
              'name': entry.value,
              'isFactory': entry.key.startsWith(PresetLibrary.factoryDir),
              'parameters': {
                'gate': {'threshold': 0.4},
              },
            }),
          );
        written.add(f);
      }
      final control = File(
        '${PresetLibrary.userDir}${Platform.pathSeparator}schema_four_control.json',
      )..writeAsStringSync(
          jsonEncode({
            'schemaVersion': 4,
            'name': 'Schema Four Control',
            'parameters': {
              'gate': {'threshold': 0.6},
            },
          }),
        );
      written.add(control);
      addTearDown(() {
        for (final f in written) {
          if (f.existsSync()) f.deleteSync();
        }
      });

      final names = PresetLibrary.listAll().map((e) => e.name).toSet();
      expect(names.intersection(probes.values.toSet()), isEmpty);
      expect(names.contains('Schema Four Control'), isTrue);
    });

    test('isFactory 身份按目录强制：内容标志不再决定分组/可删性', () {
      final sep = Platform.pathSeparator;
      final userFile = File(
          '${PresetLibrary.userDir}${sep}role_user.json')
        ..writeAsStringSync(jsonEncode({
          'schemaVersion': 4,
          'isFactory': true,
          'name': 'Role User',
          'parameters': {
            'gate': {'threshold': 0.2},
          },
        }));
      final factoryFile = File(
          '${PresetLibrary.factoryDir}${sep}role_factory.json')
        ..writeAsStringSync(jsonEncode({
          'schemaVersion': 4,
          'isFactory': false,
          'name': 'Role Factory',
          'parameters': {
            'gate': {'threshold': 0.2},
          },
        }));
      addTearDown(() {
        for (final f in [userFile, factoryFile]) {
          if (f.existsSync()) f.deleteSync();
        }
      });

      final presets = PresetLibrary.listAll();
      final user = presets.singleWhere((p) => p.name == 'Role User');
      final factory =
          presets.singleWhere((p) => p.name == 'Role Factory');
      expect(user.isFactory, isFalse,
          reason: '用户目录内的 isFactory:true 不得冒充出厂项');
      expect(factory.isFactory, isTrue,
          reason: 'factory 目录内的内容标志不得影响身份');
      expect(PresetLibrary.deletePreset(user), isTrue);
      expect(PresetLibrary.deletePreset(factory), isFalse);
    });
  });

  group('损坏预设隔离（2026-11-08 审计·预设低4）', () {
    test('坏 JSON 用户预设被改名隔离、不入列表、内容留证', () {
      final dir = Directory(PresetLibrary.userDir);
      final bad = File('${dir.path}${Platform.pathSeparator}broken.json');
      bad.writeAsStringSync('{not json!!');
      final good = _p('GoodOne');
      expect(PresetLibrary.saveUserPreset(good), isTrue);

      final names = _userPresets().map((e) => e.name).toList();
      expect(names, ['GoodOne'], reason: '坏预设不得入列表、好预设不受影响');
      expect(bad.existsSync(), isFalse,
          reason: '坏文件应已被改名隔离，不再留在 .json 名下重复扫');
      final quarantined = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('.corrupt-'))
          .toList();
      expect(quarantined.length, 1, reason: '隔离件应恰一份');
      expect(quarantined.single.readAsStringSync(), '{not json!!',
          reason: '隔离是改名留证，不是删除');
      quarantined.single.deleteSync();
    });
  });

  group('预设身份扫描只认预设形态（APP-25，批 D9，2026-12-21）', () {
    // 根目录混住配置/会话/路径记忆等 JSON。此前 _userPresetFiles 只按顶层
    // name 对账：同名的非预设 JSON 会被 delete 删掉、被 save 覆盖。
    // 用例自建的根目录文件在 tearDown 清理（用户目录由外层 setUp 清理）。
    late List<File> rootFiles;

    setUp(() {
      rootFiles = [];
    });

    tearDown(() {
      for (final f in rootFiles) {
        try {
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
    });

    File rootFile(String fileName, String content) {
      final f = File('${PresetLibrary.baseDir}${Platform.pathSeparator}$fileName');
      f.writeAsStringSync(content);
      rootFiles.add(f);
      return f;
    }

    test('delete 不删同名非预设 JSON（根目录与用户目录都只认预设形态）', () {
      expect(PresetLibrary.saveUserPreset(_p('D9 Same Name', gate: 0.3)), isTrue);
      final rootImposter = rootFile('D9_root_notes.json',
          '{"name": "D9 Same Name", "items": [1, 2, 3]}');
      final userImposter =
          File('${PresetLibrary.userDir}${Platform.pathSeparator}D9_user_notes.json')
            ..writeAsStringSync('{"name": "D9 Same Name", "owner": "other tool"}');

      // 断言前不走 listAll：用户目录里的非预设 JSON 会被它按坏预设隔离改名，
      // 这里要验证的是 delete 自己的识别口径。
      expect(PresetLibrary.deletePreset(_p('D9 Same Name')), isTrue,
          reason: '真预设必须照常删除');
      expect(rootImposter.readAsStringSync(), '{"name": "D9 Same Name", "items": [1, 2, 3]}',
          reason: '同名非预设 JSON 不得被当成预设删除');
      expect(userImposter.readAsStringSync(),
          '{"name": "D9 Same Name", "owner": "other tool"}');
      final remaining = Directory(PresetLibrary.userDir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.json'))
          .map((f) => f.path.split(Platform.pathSeparator).last)
          .toList()
        ..sort();
      expect(remaining, ['D9_user_notes.json'], reason: '真预设文件已删，只剩非预设文件');
    });

    test('save 不覆盖同名非预设 JSON，新预设另落用户目录', () {
      final imposter = rootFile('D9_save_target.json',
          '{"name": "D9 Save Target", "settings": {"a": 1}}');

      expect(PresetLibrary.saveUserPreset(_p('D9 Save Target')), isTrue);
      expect(imposter.readAsStringSync(), '{"name": "D9 Save Target", "settings": {"a": 1}}',
          reason: '此前 _findUserPresetFile 命中根目录同名文件并原地覆盖');
      final saved = Directory(PresetLibrary.userDir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.json'))
          .single;
      expect(jsonDecode(saved.readAsStringSync())['name'], 'D9 Save Target');
    });

    test('空 parameters 的同名文件不算预设', () {
      final emptyParams =
          rootFile('D9_empty.json', '{"name": "D9 Empty", "parameters": {}}');

      expect(PresetLibrary.deletePreset(_p('D9 Empty')), isFalse);
      expect(emptyParams.existsSync(), isTrue);
    });

    test('旧写法 params 键的预设仍被识别（根目录历史形态）', () {
      final legacy = rootFile('D9_legacy.json',
          '{"schemaVersion": 4, "name": "D9 Legacy", "params": {"gate": {"threshold": 0.4}}}');

      expect(PresetLibrary.deletePreset(_p('D9 Legacy')), isTrue,
          reason: '形态判定与 fromJson 同口径：parameters / params 都算');
      expect(legacy.existsSync(), isFalse);
    });
  });
}
