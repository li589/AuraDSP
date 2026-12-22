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

  test('生成器不读自己的产物（RV22-APP-49：扫描口径防绕过）', () {
    final src = File('test/zz_gen_factory_presets.dart').readAsStringSync();
    // 旧口径只禁 File('assets/（单引号字面量）：双引号、Directory、
    // 路径拼接/变量都能绕过。下面三道一起钉：
    // 1) File/Directory 构造的字面量参数不得含 assets（单/双引号、raw 串）；
    expect(
      RegExp(r'''(?:File|Directory)\(\s*r?['"][^'"]*assets''')
          .allMatches(src),
      isEmpty,
      reason: '生成器又去打开已提交的产物了：生成必须只依赖源码声明',
    );
    expect(src, isNot(contains('_readExisting')),
        reason: '「读回既有产物」的辅助函数不得回归');
    // 2) 非注释行里的 'assets/presets' 字面量只许出现一次：main 的
    //    写入目标 generateFactoryPresets('assets/presets')。拼接读产物
    //    （如 'assets/' + 'presets/...'）会先撞第 1/3 道。
    final codeLines = src
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');
    expect(
      RegExp(r'''['"]assets/presets['"]''').allMatches(codeLines).length,
      1,
      reason: 'assets/presets 字面量只许是 main 的写入目标',
    );
    expect(codeLines, contains("generateFactoryPresets('assets/presets')"));
    // 3) 读 API 全表点名：readAs*/openRead 只许 _writeIfChanged 里那一处
    //    「内容相同不重写」的比对读；listSync 只许列输出目录。
    final reads = RegExp(r'readAs(?:String|Bytes|Lines)Sync|openRead')
        .allMatches(codeLines)
        .length;
    expect(reads, 1, reason: '生成器新增了读文件路径，须先证明读的不是产物');
    final writeIfChanged = codeLines.substring(
      codeLines.indexOf('void _writeIfChanged'),
      codeLines.indexOf('void generateFactoryPresets'),
    );
    expect(writeIfChanged, contains('file.readAsStringSync() == content'),
        reason: '唯一读 API 必须留在 _writeIfChanged 的比对读里');
    expect(RegExp(r'\.listSync\(\)').allMatches(codeLines).length, 1);
    expect(codeLines, contains("Directory('\$outDir/factory')"),
        reason: 'listSync 只许列输出目录，不得列产物目录');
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
