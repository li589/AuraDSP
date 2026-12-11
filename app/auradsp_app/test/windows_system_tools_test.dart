// APP3-02/03/04/05/25：提权命令构造、退出码回传、结果文件唯一性、
// 仓库兜底显式化与结果解析类型守卫的回归测试（纯函数/假文件系统）。
import 'dart:io';

import 'package:auradsp_app/platform/system/windows_system_tools.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('APP3-02 PowerShell 字面量转义', () {
    test('psQuote 双写单引号，美元/反引号在单引号内不展开', () {
      expect(WindowsSystemTools.psQuote(r"C:\it's $x `y`"),
          r"'C:\it''s $x `y`'");
    });

    test('提权脚本命令：含撇号与空格的路径被完整引用且回传退出码', () {
      final cmd = WindowsSystemTools.elevatedScriptCommand(
        r"C:\Program Files\it's\install_vaio.ps1",
        const ['-Action', 'install'],
      );
      expect(cmd, contains('-PassThru'));
      expect(cmd, contains(r'exit $p.ExitCode'));
      expect(cmd, contains('1223')); // UAC 取消与脚本失败可区分
      // argsLine 整体作为单引号字面量：内层撇号必须双写。
      expect(cmd, contains(r"it''s"));
      expect(cmd, isNot(contains(r"it's\install")));
    });

    test('提权 exe 命令：target 含引号/美元符不改变命令结构', () {
      final cmd = WindowsSystemTools.elevatedExeCommand(
        r"C:\AuraDSP\apo_config.exe",
        const ['install', r'ep"; evil; "', '--yes'],
      );
      expect(cmd, contains('-PassThru'));
      expect(cmd, contains(r'exit $p.ExitCode'));
      // Win32 引用转义了内嵌双引号，PS 单引号层无裸撇号注入面。
      expect(cmd, contains(r'\"'));
    });
  });

  group('APP3-04 结果文件唯一且不可预置', () {
    test('连续生成的结果路径互不相同且不在固定名上', () {
      final a = WindowsSystemTools.newResultFile('apo');
      final b = WindowsSystemTools.newResultFile('apo');
      expect(a.path, isNot(b.path));
      expect(a.path, isNot(contains('auradsp_apo_result.json')));
      expect(a.existsSync(), isFalse);
    });

    test('结果解析拒绝符号链接与陈旧文件，读后删除', () {
      final dir = Directory.systemTemp.createTempSync('app3_result_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final stale = File('${dir.path}/r.json')
        ..writeAsStringSync('{"ok":true}');
      final started = DateTime.now().add(const Duration(minutes: 1));
      final res = WindowsSystemTools.resultFromFileForTesting(
          0, stale, startedAt: started);
      expect(res.toolOk, isNull);
      expect(stale.existsSync(), isFalse);
    });
  });

  group('APP3-05 仓库兜底只认显式仓库根', () {
    test('无仓库标记或候选逃逸根目录时不命中', () {
      final dir = Directory.systemTemp.createTempSync('app3_repo_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/install_vaio.ps1').writeAsStringSync('x');
      // 无 AGENT.md / pubspec 标记：不算 AuraDSP 仓库。
      expect(
          WindowsSystemTools.repoFileInRoot(
              dir.path, const ['install_vaio.ps1']),
          isNull);
      File('${dir.path}/AGENT.md').writeAsStringSync('x');
      Directory('${dir.path}/app/auradsp_app').createSync(recursive: true);
      File('${dir.path}/app/auradsp_app/pubspec.yaml').writeAsStringSync('x');
      expect(
          WindowsSystemTools.repoFileInRoot(
              dir.path, const ['install_vaio.ps1']),
          '${dir.path}${Platform.pathSeparator}install_vaio.ps1');
      expect(
          WindowsSystemTools.repoFileInRoot(dir.path, const ['../outside.ps1']),
          isNull);
      expect(
          WindowsSystemTools.repoFileInRoot(dir.path, const ['/etc/passwd']),
          isNull);
    });
  });

  group('APP3-25 结果解析类型守卫', () {
    test('ok 非 bool 时不抛 TypeError，按未知裁定处理', () {
      final res = WindowsSystemTools.resultFromStdoutForTesting(
          ProcessResult(1, 0, '{"ok":"yes","error":7}', ''));
      expect(res.toolOk, isNull);
      expect(res.toolError, '7');
    });

    test('apoStatus 超时参数校验：非有限/非正回落到进程上限', () {
      expect(WindowsSystemTools.apoStatusProcessTimeout(double.nan),
          const Duration(seconds: 10));
      expect(WindowsSystemTools.apoStatusProcessTimeout(-1),
          const Duration(seconds: 10));
      expect(WindowsSystemTools.apoStatusProcessTimeout(0.4),
          const Duration(seconds: 10));
      expect(WindowsSystemTools.apoStatusProcessTimeout(30),
          const Duration(seconds: 35));
    });
  });
}
