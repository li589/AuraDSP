// PathMemory 统一路径记忆 JSON —— 分槽读写 / 失效目录 / 无变化不写盘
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
        final mtime1 = file.lastModifiedSync();
        // 同值再写：直接返回 true 但不碰盘
        expect(PathMemory.setDir(PathMemory.slotArbmag, tmp.path), isTrue);
        expect(file.lastModifiedSync(), mtime1);
        // 换值才写
        final tmp2 = Directory.systemTemp.createTempSync('pm3_');
        expect(PathMemory.setDir(PathMemory.slotArbmag, tmp2.path), isTrue);
        expect(file.lastModifiedSync(), isNot(mtime1));
        tmp2.deleteSync(recursive: true);
      } finally {
        tmp.deleteSync(recursive: true);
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
