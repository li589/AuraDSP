import 'dart:io';

import 'package:auradsp_app/core/milkdrop_path_policy.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;
  late Directory allowedRoot;
  late File allowedFile;
  late File outsideFile;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('auradsp_milk_policy_');
    allowedRoot = Directory('${temp.path}/allowed')..createSync();
    allowedFile = File('${allowedRoot.path}/good.milk')
      ..writeAsStringSync('per_frame_1=1;');
    outsideFile = File('${temp.path}/outside.milk')
      ..writeAsStringSync('per_frame_1=1;');
  });

  tearDown(() {
    try {
      temp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('只接受授权目录/单文件里的普通 MilkDrop 文件', () {
    expect(
      MilkdropPathPolicy.isTrusted(
        allowedFile.path,
        allowedFiles: const [],
        allowedDirs: [allowedRoot.path],
      ),
      isTrue,
    );
    expect(
      MilkdropPathPolicy.isTrusted(
        allowedFile.path,
        allowedFiles: [allowedFile.path],
        allowedDirs: const [],
      ),
      isTrue,
    );
    expect(
      MilkdropPathPolicy.isTrusted(
        outsideFile.path,
        allowedFiles: [allowedFile.path],
        allowedDirs: [allowedRoot.path],
      ),
      isFalse,
      reason: '根外绝对路径不得由预设注入',
    );
  });

  test('错误扩展名/目录/空文件/越界 builtin 均拒绝', () {
    final txt = File('${allowedRoot.path}/bad.txt')..writeAsStringSync('x');
    final empty = File('${allowedRoot.path}/empty.milk')..writeAsStringSync('');
    expect(
      MilkdropPathPolicy.isTrusted(
        txt.path,
        allowedFiles: const [],
        allowedDirs: [allowedRoot.path],
      ),
      isFalse,
    );
    expect(
      MilkdropPathPolicy.isTrusted(
        empty.path,
        allowedFiles: const [],
        allowedDirs: [allowedRoot.path],
      ),
      isFalse,
    );
    expect(
      MilkdropPathPolicy.isTrusted(
        allowedRoot.path,
        allowedFiles: const [],
        allowedDirs: [allowedRoot.path],
      ),
      isFalse,
    );
    expect(
      MilkdropPathPolicy.isTrusted(
        'builtin:../outside',
        allowedFiles: const [],
        allowedDirs: const [],
      ),
      isFalse,
    );
    expect(
      MilkdropPathPolicy.isTrusted(
        'builtin:cosmic_warp',
        allowedFiles: const [],
        allowedDirs: const [],
      ),
      isTrue,
    );
    // RV22-APP-12：与 escapesBuiltinRoot 同口径的死路径形态全拒。
    for (final dead in [
      'builtin:/abs/x.milk',
      'builtin:./x.milk',
      'builtin:a/./x.milk',
      'builtin:a//x.milk',
      'builtin:a/',
    ]) {
      expect(
        MilkdropPathPolicy.isTrusted(
          dead,
          allowedFiles: const [],
          allowedDirs: const [],
        ),
        isFalse,
        reason: '$dead 下游判越根，策略侧必须先拒',
      );
    }
    expect(
      MilkdropPathPolicy.isTrusted(
        'builtin:01_cosmic/cosmic_warp.milk',
        allowedFiles: const [],
        allowedDirs: const [],
      ),
      isTrue,
    );
  });

  test('参数/预设写入路径经 applyVisualizerEdit 时被策略拦截', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.applyVisualizerEdit(
      m.visualizerConfig.value.copyWith(milkdropPresetPath: outsideFile.path),
    );
    expect(m.visualizerConfig.value.milkdropPresetPath, isNull,
        reason: '未授权路径不得进入原生可视化配置');
    m.applyVisualizerEdit(
      m.visualizerConfig.value.copyWith(milkdropPresetPath: 'builtin:cosmic_warp'),
    );
    expect(m.visualizerConfig.value.milkdropPresetPath, 'builtin:cosmic_warp');
    // RV22-APP-12：被拒要 postNotice，用户不能无感知。
    expect(m.hasPendingNotice, isTrue);
  });

  test('RV22-APP-12 setVisualizerStyleOverride 同过策略', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    // 前一用例的 builtin 路径经配置落盘会被新模型读回，先清基线。
    m.setVisualizerStyleOverride(
      m.visualizerConfig.value.copyWith(clearMilkdropPresetPath: true),
    );
    expect(m.visualizerConfig.value.milkdropPresetPath, isNull);
    m.setVisualizerStyleOverride(
      m.visualizerConfig.value.copyWith(milkdropPresetPath: outsideFile.path),
    );
    expect(m.visualizerConfig.value.milkdropPresetPath, isNull,
        reason: 'override 入口不得绕过 isTrusted 直写');
    expect(m.hasPendingNotice, isTrue);
    m.setVisualizerStyleOverride(
      m.visualizerConfig.value.copyWith(milkdropPresetPath: 'builtin:cosmic_warp'),
    );
    expect(m.visualizerConfig.value.milkdropPresetPath, 'builtin:cosmic_warp');
  });
}
