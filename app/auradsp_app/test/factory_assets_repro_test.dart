// T-01：出厂预设生成器 dry-run 门禁。
//
// 把生成器跑到临时目录，再与仓库内 assets/presets 逐字节比对。这样 CI
// 不修改工作区也能发现「生成逻辑/默认值/格式变了但资产未重生成」。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'zz_gen_factory_presets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('生成器输出与已提交出厂资产逐字节一致', () {
    final temp = Directory.systemTemp.createTempSync('auradsp_gen_repro_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });

    generateFactoryPresets(temp.path);

    final committed = Directory('assets/presets');
    final files = <File>[
      File('${committed.path}/defaults.json'),
      ...Directory('${committed.path}/factory')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.json')),
    ];
    expect(files, isNotEmpty);
    for (final source in files) {
      final rel = source.path
          .substring(committed.path.length)
          .replaceAll(RegExp(r'^[\\/]'), '');
      final generated = File('${temp.path}/$rel');
      expect(
        generated.existsSync(),
        isTrue,
        reason: '生成器未产出 $rel（资产清单与生成器不一致）',
      );
      expect(
        generated.readAsStringSync(),
        source.readAsStringSync(),
        reason:
            '$rel 与生成器输出不一致；请重跑 zz_gen_factory_presets'
            ' 并提交生成物',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
