// PathMemory 统一路径记忆 JSON —— 分槽读写 / 失效目录 / 无变化不写盘
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/path_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PathMemory 分槽路径记忆', () {
    setUp(() {
      PathMemory.resetForTest();
      // flutter test 沙箱：baseDir 已指向临时目录，无需额外注入
    });

    test('recordPick 记录文件所在目录，dirFor 原样读回', () {
      final tmp = Directory.systemTemp.createTempSync('pm_');
      try {
        final f = File('${tmp.path}/a.wav');
        f.writeAsStringSync('x');
        expect(PathMemory.recordPick(PathMemory.slotTestAudio, f.path), isTrue);
        expect(PathMemory.dirFor(PathMemory.slotTestAudio), tmp.path);
        // 跨实例（重新加载内存态）仍读回——真落盘
        PathMemory.resetForTest();
        expect(PathMemory.dirFor(PathMemory.slotTestAudio), tmp.path);
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    test('TST-4: milkdropDirs 写回后跨重载读回相等', () {
      expect(PathMemory.setMilkdropDirs(['/a', '/b']), isTrue);
      expect(PathMemory.milkdropDirs(), ['/a', '/b']);
      PathMemory.resetForTest();
      expect(PathMemory.milkdropDirs(), ['/a', '/b']);
    });

    test('TST-4: milkdropDirs 槽位 JSON 损坏时返回空表（DIS-1 路径）', () {
      PathMemory.setDir(PathMemory.slotMilkdropDirs, '{broken json');
      expect(PathMemory.milkdropDirs(), isEmpty);
      // 非数组 JSON 同样回落空表，不抛
      PathMemory.setDir(PathMemory.slotMilkdropDirs, '{"a":1}');
      expect(PathMemory.milkdropDirs(), isEmpty);
    });

    test('无记忆 slot 返回 null；已消失的目录视为无记忆', () {
      expect(PathMemory.dirFor(PathMemory.slotConvolverIr), isNull);
      expect(PathMemory.dirFor('__gone__'), isNull);
      // 写入一个不存在的目录后读回应为 null（盘符卸载场景）
      PathMemory.setDir(PathMemory.slotDdcVdc, r'Z:\__nope__\__nope__');
      expect(PathMemory.dirFor(PathMemory.slotDdcVdc), isNull);
    });

    test('同一 slot 重复 setDir 同值不重复写盘（无变化短路）', () {
      final tmp = Directory.systemTemp.createTempSync('pm2_');
      try {
        final file = File(ConfigManager.path(PathMemory.filePathsJson));
        expect(PathMemory.setDir(PathMemory.slotArbmag, tmp.path), isTrue);
        // L-16（2026-12-20）：不再用 lastModifiedSync() 判「是否写盘」——那依赖
        // 文件系统时间戳粒度（同一 tick 内两次写会假绿/假红）。改看盘上内容：
        // 首写后钉住内容并删掉文件；同值调用若真的写盘，文件会被重建。
        final first = jsonDecode(file.readAsStringSync()) as Map;
        expect((first['dirs'] as Map)[PathMemory.slotArbmag], tmp.path);
        file.deleteSync();
        // 同值再写：直接返回 true 但不碰盘
        expect(PathMemory.setDir(PathMemory.slotArbmag, tmp.path), isTrue);
        expect(file.existsSync(), isFalse,
            reason: '同值调用不得重建已删除的配置文件（无变化短路失效）');
        // 换值才写：文件回来，且内容是新值
        final tmp2 = Directory.systemTemp.createTempSync('pm3_');
        expect(PathMemory.setDir(PathMemory.slotArbmag, tmp2.path), isTrue);
        expect(file.existsSync(), isTrue);
        final second = jsonDecode(file.readAsStringSync()) as Map;
        expect((second['dirs'] as Map)[PathMemory.slotArbmag], tmp2.path);
        tmp2.deleteSync(recursive: true);
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    test('整档坏 JSON 时隔离为 .corrupt-* 并按空记忆启动', () {
      final sandbox = Directory.systemTemp.createTempSync('pm_corrupt_');
      final rebuilt = Directory.systemTemp.createTempSync('pm_corrupt_ok_');
      ConfigManager.baseDirOverride = sandbox.path;
      try {
        PathMemory.resetForTest();
        final path = ConfigManager.path(PathMemory.filePathsJson);
        const corrupted = '{"version": 1, "dirs": {';
        File(path).writeAsStringSync(corrupted);

        expect(PathMemory.dirFor(PathMemory.slotConvolverIr), isNull);
        // 坏档改名留证，原路径清空，可供下次正常重建
        expect(File(path).existsSync(), isFalse);
        final quarantined = sandbox
            .listSync()
            .whereType<File>()
            .where(
              (f) => f.path.contains(
                '${PathMemory.filePathsJson}.corrupt-',
              ),
            )
            .toList();
        expect(quarantined, hasLength(1));
        expect(quarantined.single.readAsStringSync(), corrupted);

        expect(
          PathMemory.setDir(PathMemory.slotDdcVdc, rebuilt.path),
          isTrue,
        );
        expect(PathMemory.rawDirFor(PathMemory.slotDdcVdc), rebuilt.path);
      } finally {
        ConfigManager.baseDirOverride = null;
        PathMemory.resetForTest();
        rebuilt.deleteSync(recursive: true);
        sandbox.deleteSync(recursive: true);
      }
    });

    test('首运行 file_paths.json 缺失时不产生隔离文件', () {
      final sandbox = Directory.systemTemp.createTempSync('pm_missing_');
      ConfigManager.baseDirOverride = sandbox.path;
      try {
        PathMemory.resetForTest();
        expect(PathMemory.dirFor(PathMemory.slotConvolverIr), isNull);
        expect(sandbox.listSync(), isEmpty);
      } finally {
        ConfigManager.baseDirOverride = null;
        PathMemory.resetForTest();
        sandbox.deleteSync(recursive: true);
      }
    });

    test('写盘失败回滚内存旧值并返回 false', () {
      final sandbox = Directory.systemTemp.createTempSync('pm_write_fail_');
      final previousDir = Directory.systemTemp.createTempSync('pm_prev_');
      final nextDir = Directory.systemTemp.createTempSync('pm_next_');
      ConfigManager.baseDirOverride = sandbox.path;
      try {
        PathMemory.resetForTest();
        expect(
          PathMemory.setDir(PathMemory.slotArbmag, previousDir.path),
          isTrue,
        );

        // 用空目录占住 file_paths.json：临时文件可写，但 rename 覆盖目录必失败
        //（POSIX EISDIR / Windows 目标为目录）。这样不依赖只读目录权限。
        final target = File(ConfigManager.path(PathMemory.filePathsJson));
        expect(target.existsSync(), isTrue);
        target.deleteSync();
        Directory(target.path).createSync();

        expect(
          PathMemory.setDir(PathMemory.slotArbmag, nextDir.path),
          isFalse,
        );
        // 内存回滚到上一份已落盘的值，不保留「内存已改、盘上未落」的假成功
        expect(
          PathMemory.rawDirFor(PathMemory.slotArbmag),
          previousDir.path,
        );
        // 同一槽同值再次调用仍会尝试落盘（不能因残留内存值短路成 true）
        expect(
          PathMemory.setDir(PathMemory.slotArbmag, nextDir.path),
          isFalse,
        );
        expect(
          PathMemory.rawDirFor(PathMemory.slotArbmag),
          previousDir.path,
        );

        // 占位目录移除后，写入恢复成功
        Directory(target.path).deleteSync();
        expect(
          PathMemory.setDir(PathMemory.slotArbmag, nextDir.path),
          isTrue,
        );
        expect(PathMemory.rawDirFor(PathMemory.slotArbmag), nextDir.path);
      } finally {
        ConfigManager.baseDirOverride = null;
        PathMemory.resetForTest();
        previousDir.deleteSync(recursive: true);
        nextDir.deleteSync(recursive: true);
        sandbox.deleteSync(recursive: true);
      }
    });

    test('各 slot 相互隔离（convolver 记录不影响 testAudio）', () {
      final a = Directory.systemTemp.createTempSync('pa_');
      final b = Directory.systemTemp.createTempSync('pb_');
      try {
        PathMemory.setDir(PathMemory.slotConvolverIr, a.path);
        PathMemory.setDir(PathMemory.slotTestAudio, b.path);
        expect(PathMemory.dirFor(PathMemory.slotConvolverIr), a.path);
        expect(PathMemory.dirFor(PathMemory.slotTestAudio), b.path);
      } finally {
        a.deleteSync(recursive: true);
        b.deleteSync(recursive: true);
      }
    });

    test('fallbackDir 在无记忆时可定位到已存在的资源目录', () {
      // 在沙箱内构造一个模拟 resources/convolver
      final sandbox = Directory(ConfigManager.baseDir);
      final simRes = Directory('${sandbox.path}/resources/convolver');
      simRes.createSync(recursive: true);

      expect(PathMemory.fallbackDir(PathMemory.slotConvolverIr), isNotNull);
      expect(PathMemory.fallbackDir(PathMemory.slotConvolverIr), contains('convolver'));
    });
  });

  group('资源库加载成功后才更新 PathMemory', () {
    late AppModel model;
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('pm_resource_load_');
      ConfigManager.baseDirOverride = '${tmp.path}/config';
      PathMemory.resetForTest();
      model = AppModel(testing: true);
      // ConfigManager.load 的全局配置路径不受 baseDirOverride 影响；
      // 这组用例验证本地/桥 paramResult + ready 链路，不能继承开发机的
      // sysapo/root 模式（那两条路径刻意不登记文件记忆）。
      model.audioMode = 'auto';
      model.rootEffectAttached = false;
    });

    tearDown(() {
      model.dispose();
      ConfigManager.baseDirOverride = null;
      PathMemory.resetForTest();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    File makeFile(String name) {
      final f = File('${tmp.path}/$name')..writeAsBytesSync([1, 2, 3]);
      return f;
    }

    test('卷积成功回执记录文件目录，失败回执不记录', () {
      final good = makeFile('good.irs');
      final bad = makeFile('bad.irs');

      model.loadConvolverIr(bad.path, rememberOnSuccess: true);
      model.handleMessageForTesting({
        'evt': 'paramResult',
        'id': ParamId.convIrPath,
        'rc': -1,
      });
      model.confirmResourcePathReady(ParamId.convIrPath, true);
      expect(PathMemory.rawDirFor(PathMemory.slotConvolverIr), isNull);

      model.loadConvolverIr(good.path, rememberOnSuccess: true);
      model.handleMessageForTesting({
        'evt': 'paramResult',
        'id': ParamId.convIrPath,
        'rc': 0,
      });
      // 仅接收成功/本地调用成功还不够，必须等 ready 确认。
      expect(PathMemory.rawDirFor(PathMemory.slotConvolverIr), isNull);
      model.confirmResourcePathReady(ParamId.convIrPath, true);
      expect(PathMemory.rawDirFor(PathMemory.slotConvolverIr), tmp.path);
      PathMemory.resetForTest();
      expect(PathMemory.rawDirFor(PathMemory.slotConvolverIr), tmp.path);
      expect(PathMemory.dirFor(PathMemory.slotConvolverIr), tmp.path);
    });

    test('DDC 成功回执记录；普通恢复加载不记录', () {
      final selected = makeFile('selected.vdc');
      final restored = makeFile('restored.vdc');

      // 未显式要求记忆（会话恢复/重新启用）不写旧槽。
      model.loadVdc(restored.path);
      model.handleMessageForTesting({
        'evt': 'paramResult',
        'id': ParamId.ddcLoad,
        'rc': 0,
      });
      model.confirmResourcePathReady(ParamId.ddcLoad, true);
      expect(PathMemory.rawDirFor(PathMemory.slotDdcVdc), isNull);

      model.loadVdc(selected.path, rememberOnSuccess: true);
      model.handleMessageForTesting({
        'evt': 'paramResult',
        'id': ParamId.ddcLoad,
        'rc': 0,
      });
      model.confirmResourcePathReady(ParamId.ddcLoad, true);
      expect(PathMemory.rawDirFor(PathMemory.slotDdcVdc), tmp.path);
      PathMemory.resetForTest();
      expect(PathMemory.rawDirFor(PathMemory.slotDdcVdc), tmp.path);
      expect(PathMemory.dirFor(PathMemory.slotDdcVdc), tmp.path);
    });

    test('未连接 isolate 时后一条普通加载合并掉待确认选择，不写记忆', () {
      final selected = makeFile('selected2.vdc');
      final restored = makeFile('restored2.vdc');
      model.loadVdc(selected.path, rememberOnSuccess: true);
      model.loadVdc(restored.path);
      for (var i = 0; i < 2; i++) {
        model.handleMessageForTesting({
          'evt': 'paramResult',
          'id': ParamId.ddcLoad,
          'rc': 0,
        });
      }
      expect(PathMemory.rawDirFor(PathMemory.slotDdcVdc), isNull);
    });
  });
}
