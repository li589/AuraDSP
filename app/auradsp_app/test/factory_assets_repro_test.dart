// T-01：出厂预设生成器 dry-run 门禁。
//
// 把生成器跑到临时目录，再与仓库内 assets/presets 逐字节比对。这样 CI
// 不修改工作区也能发现「生成逻辑/默认值/格式变了但资产未重生成」。
//
// APP-35（2026-12-20）：此前生成器会读回已提交的出厂预设 JSON（自引用），
// 六份「既有」预设的非 comp 参数与元数据拿资产当输入——本比对对它们恒真，
// 资产被改坏也会被原样再生。现在生成器只读源码声明；下面第一条断言钉住
// 这一点（源码里不得再出现对产物目录的读取）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'zz_gen_factory_presets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('生成器不读自己的产物（源码里没有对产物目录的 File 读取）', () {
    final src = File('test/zz_gen_factory_presets.dart').readAsStringSync();
    expect(
      RegExp(r"File\(\s*'assets/").allMatches(src),
      isEmpty,
      reason: '生成器又去打开已提交的产物了：生成必须只依赖源码声明',
    );
    expect(src, isNot(contains('_readExisting')),
        reason: '「读回既有产物」的辅助函数不得回归');
  });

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
