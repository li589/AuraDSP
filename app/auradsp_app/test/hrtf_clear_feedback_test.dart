// HRIR profile 清除的失败反馈回归（2026-12-19，批 A6；APP-37「删文件失败给提示」）。
//
// clearHrtfProfile 删除 hrtf_profile.bin 的异常此前被 `catch (_) {}` 吞掉：
// 文件删不掉时界面照常显示「已清除」，但启动恢复逻辑会把残留文件读回来——
// 清除在重启后静默复活。同一段裸 catch 也是 Dart 静默异常门禁（D4-b R1/R3）
// 在 HEAD 上的唯一违规。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Directory? tempDir;
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('hrtf_clear_');
    ConfigManager.baseDirOverride = tempDir!.path;
  });

  tearDown(() {
    ConfigManager.baseDirOverride = null;
    try {
      tempDir?.deleteSync(recursive: true);
    } catch (_) {}
  });

  File profileFile() => File('${tempDir!.path}/hrtf_profile.bin');

  test('删除成功：文件消失、状态清空、无错误', () {
    profileFile().writeAsBytesSync([1, 2, 3]);
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.clearHrtfProfile();

    expect(profileFile().existsSync(), isFalse);
    expect(m.hrtfPath, isNull);
    expect(m.hrtfName, '');
    expect(m.hrtfCount, 0);
    expect(m.hrtfTaps, 0);
    expect(m.hrtfError, isNull);
  });

  test('删除失败：状态仍清空，但错误可见', () {
    // 跨平台无法稳定制造「文件存在但删不掉」，经测试缝模拟失败。
    final original = deleteHrtfProfileFile;
    deleteHrtfProfileFile = (path) => throw FileSystemException('denied', path);
    addTearDown(() => deleteHrtfProfileFile = original);
    profileFile().writeAsBytesSync([1, 2, 3]);
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.clearHrtfProfile();

    expect(m.hrtfPath, isNull, reason: '内存态与引擎侧照常清除');
    expect(m.hrtfName, '');
    expect(m.hrtfError, isNotNull, reason: '删文件失败不得静默');
    expect(m.hrtfError, contains('删除失败'));
    expect(profileFile().existsSync(), isTrue, reason: '前提：文件确实没被删');
  });

  test('文件本就不存在：无错误', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);

    m.clearHrtfProfile();

    expect(m.hrtfError, isNull);
  });

  test('resetConfig：清 HRIR 运行时但保留文件（APP-37，批 D17）', () {
    profileFile().writeAsBytesSync([1, 2, 3]);
    var deleteCalls = 0;
    final original = deleteHrtfProfileFile;
    deleteHrtfProfileFile = (path) {
      deleteCalls++;
      original(path);
    };
    addTearDown(() => deleteHrtfProfileFile = original);
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.hrtfPath = 'hrir/dir/left.wav';
    m.hrtfName = 'My HRIR';
    m.hrtfCount = 4;
    m.hrtfTaps = 64;

    m.resetConfig();

    expect(m.hrtfPath, isNull,
        reason: '此前 resetConfig 漏清 HRIR：复位后界面仍显示旧 profile');
    expect(m.hrtfName, '');
    expect(m.hrtfCount, 0);
    expect(m.hrtfTaps, 0);
    expect(m.hrtfError, isNull);
    expect(deleteCalls, 0, reason: '复位只清运行时，外部资源文件本身不删除');
    expect(profileFile().existsSync(), isTrue);
  });
}
