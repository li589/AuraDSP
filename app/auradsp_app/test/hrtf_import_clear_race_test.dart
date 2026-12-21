// HRTF 导入/清除竞态回归（2026-12-21 APP 高危）。
//
// 导入在 await 解析期间被用户清除时，旧续体不得重新建立 pending、
// 上传或写回 hrtf_profile.bin；清除后的下一次 hrtfStatus 也不得把
// 旧目录重新提交成已生效 profile。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/hrtf_profile.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

HrtfProfile _profile(String name) => HrtfProfile(
      name: name,
      sampleRate: 48000,
      taps: 8,
      dirs: Float32List(2),
      left: Float32List(8),
      right: Float32List(8),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('导入解析期间清除：续体不得复活 profile 或写回文件', () async {
    final m = AppModel(testing: true);
    addTearDown(() {
      // 恢复生产 loader，避免污染后续测试。
      hrtfDirectoryLoaderForTesting = HrtfProfile.loadDirectory;
      m.dispose();
    });
    final completer = Completer<HrtfProfile>();
    hrtfDirectoryLoaderForTesting = (_) => completer.future;
    m.hrtfCount = 7;
    m.hrtfName = 'Old';
    m.hrtfPath = 'old-dir';

    final importFuture = m.importHrtfDirectory('new-dir');
    await Future<void>.delayed(Duration.zero);
    m.clearHrtfProfile();
    expect(m.hrtfCount, 0);
    expect(m.hrtfPath, isNull);

    completer.complete(_profile('New'));
    await importFuture;

    // 旧续体若仍在上传/提交，成功回执会把 new-dir 写回字段和磁盘。
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'count': 2});
    expect(m.hrtfPath, isNull,
        reason: '清除后旧导入不得重新成为当前 profile');
    final file = File('${ConfigManager.baseDir}/hrtf_profile.bin');
    expect(file.existsSync(), isFalse,
        reason: '清除后旧导入不得重新写回 hrtf_profile.bin');
    expect(m.hrtfBusy, isFalse);
    if (file.existsSync()) file.deleteSync();
  });
}
