// windows_system_tools.dart — Windows 系统工具端口实现（driver / APO / 端点）。
//
// 方案：docs/10-架构/APP-目录重组与平台适配层方案-2026-11-01.md §4。
// APP3-02/03/04/05/25（2026-12-12 审查修复）：
//   · 提权命令全部经集中转义构造（PowerShell 单引号字面量 +
//     Win32 参数引用），路径/目标含撇号、空格、$、反引号不再
//     破坏或注入命令；mode/fill 类枚举值白名单校验；
//   · 提权子进程以 -PassThru 捕获并 `exit $p.ExitCode` 回传
//     真实退出码（VAIO 2–8 分类与重启语义恢复）；UAC 取消由
//     catch 统一回 1223（ERROR_CANCELLED），与脚本失败可区分；
//   · APO/ASIO 结果文件每次随机唯一名，拒绝链接与陈旧文件，
//     读后删除——固定名预置/并发串话/陈旧假成功面关闭；
//   · findRepoFile 不再从 CWD 祖先隐式搜索：只认显式环境变量
//     AURADSP_REPO_ROOT 指向且带仓库标记的根目录；
//   · 工具进程超时真杀子进程；powershell/icacls 用 System32
//     绝对路径；结果 JSON 字段类型守卫。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/error_sink.dart';
import '../platform_profile.dart';
import '../port/windows_system.dart';

final class WindowsSystemTools implements WindowsSystemPort {
  const WindowsSystemTools();

  @override
  bool get available => PlatformProfile.os == 'windows';

  // ---- 命令构造（APP3-02/03，纯函数可单测）----

  /// PowerShell 单引号字面量：内层单引号双写，其余字符
  /// （$、反引号、双引号）在单引号内不展开、不转义。
  @visibleForTesting
  static String psQuote(String value) => "'${value.replaceAll("'", "''")}'";

  /// Win32 命令行参数引用（CommandLineToArgvW 口径）：整体双
  /// 引号包裹，内嵌双引号反斜杠转义，引号前的反斜杠串双写。
  static String _win32Quoted(String value) {
    final buf = StringBuffer('"');
    var backslashes = 0;
    for (final unit in value.codeUnits) {
      if (unit == 0x5C) {
        backslashes++;
        continue;
      }
      if (unit == 0x22) {
        buf.write(r'\' * (backslashes * 2 + 1));
        buf.write('"');
      } else {
        buf.write(r'\' * backslashes);
        buf.writeCharCode(unit);
      }
      backslashes = 0;
    }
    buf.write(r'\' * (backslashes * 2));
    buf.write('"');
    return buf.toString();
  }

  /// 参数 token：`-Flag` 形态的开关原样（白名单形态校验），
  /// 其余值一律 Win32 引用后作为单个参数到达子进程。
  static String _argToken(String arg) =>
      RegExp(r'^-[A-Za-z][A-Za-z0-9-]*$').hasMatch(arg)
          ? arg
          : _win32Quoted(arg);

  /// 提权运行 PowerShell 脚本的宿主命令。
  ///
  /// ArgumentList 必须给单个预拼接字符串（2026-11-12 定罪：
  /// 数组形态下 Start-Process 拼接不保内嵌引号，含空格路径的
  /// -File 参数被子 powershell 拆断）。单字符串内部每个值经
  /// Win32 引用，整串再经 psQuote 作为字面量传入，撇号路径
  /// 不再破坏外层命令（APP3-02）。
  @visibleForTesting
  static String elevatedScriptCommand(
    String scriptPath,
    List<String> arguments,
  ) {
    final argsLine = [
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      _win32Quoted(scriptPath),
      for (final a in arguments) _argToken(a),
    ].join(' ');
    return 'try { \$p = Start-Process -FilePath ${_psExeLiteral()} '
        '-Verb RunAs -Wait -PassThru -ArgumentList ${psQuote(argsLine)}; '
        'exit \$p.ExitCode } catch { exit 1223 }';
  }

  /// 提权运行 exe 的宿主命令：ArgumentList 数组形态（目标 exe
  /// 走 CommandLineToArgvW 解析），每元素 psQuote 字面量，
  /// 值元素先 Win32 引用保空格/引号完整。
  @visibleForTesting
  static String elevatedExeCommand(String exePath, List<String> arguments) {
    final list = [for (final a in arguments) psQuote(_argToken(a))].join(', ');
    return 'try { \$p = Start-Process -FilePath ${psQuote(exePath)} '
        '-Verb RunAs -Wait -PassThru -ArgumentList $list; '
        'exit \$p.ExitCode } catch { exit 1223 }';
  }

  static String _psExeLiteral() => psQuote(_powershellExe);

  /// System32 下的 powershell.exe 绝对路径（APP3-25：裸名依赖
  /// 搜索路径，CWD 种植 powershell.exe 即可劫持提权宿主）。
  /// SystemRoot 缺失/异常时回落裸名（仅非 Windows 测试环境）。
  static String get _powershellExe {
    final root = Platform.environment['SystemRoot'] ??
        Platform.environment['windir'];
    if (root != null && root.isNotEmpty) {
      return '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    }
    return 'powershell';
  }

  static String get _icaclsExe {
    final root = Platform.environment['SystemRoot'] ??
        Platform.environment['windir'];
    if (root != null && root.isNotEmpty) {
      return '$root\\System32\\icacls.exe';
    }
    return 'icacls';
  }

  /// mode/fill 枚举白名单（端口契约：'0' | '1' | 'keep' | 'clear'）。
  static bool _validPropsValue(String v) =>
      v == '0' || v == '1' || v == 'keep' || v == 'clear';

  // ---- 文件定位 ----

  @override
  String? findRepoFile(List<String> relativeCandidates) {
    if (!available) return null;
    // APP3-05：不再从 CWD 祖先隐式搜索（安装件缺失时可执行
    // 外来同相对路径文件，提权路径后果更重）。开发期兜底改
    // 显式环境变量指向仓库根，并校验仓库标记。
    final root = Platform.environment['AURADSP_REPO_ROOT'];
    if (root == null || root.trim().isEmpty) return null;
    return repoFileInRoot(root.trim(), relativeCandidates);
  }

  /// 在显式仓库根内查找候选（纯函数，可单测）：根必须带
  /// AuraDSP 仓库标记（AGENT.md + app pubspec），候选不得为
  /// 绝对路径或以 `..` 逃逸根目录。
  @visibleForTesting
  static String? repoFileInRoot(String root, List<String> candidates) {
    try {
      final sep = Platform.pathSeparator;
      if (!File('$root${sep}AGENT.md').existsSync()) return null;
      if (!File('$root${sep}app${sep}auradsp_app${sep}pubspec.yaml')
          .existsSync()) {
        return null;
      }
      for (final rel in candidates) {
        final norm = rel.replaceAll('\\', '/');
        if (norm.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(norm)) {
          continue;
        }
        final parts = norm.split('/');
        if (parts.contains('..')) continue;
        final f = File('$root$sep${parts.join(sep)}');
        if (f.existsSync()) return f.path;
      }
    } catch (e, st) {
      swallow(e, st);
    }
    return null;
  }

  @override
  String? findInstalledFile(List<String> relativeCandidates) {
    if (!available) return null;
    try {
      final dir = File(Platform.resolvedExecutable).parent;
      for (final rel in relativeCandidates) {
        final f = File('${dir.path}/$rel');
        if (f.existsSync()) return f.path;
      }
    } catch (e, st) {
      swallow(e, st);
    }
    return null;
  }

  // ---- 工具进程（超时真杀，APP3-25）----

  /// 运行工具并在超时后真杀子进程（Future.timeout 只弃 Future，
  /// 挂死工具会残留占设备/文件）。超时抛 [TimeoutException]，
  /// 与旧口径一致，调用方置错误提示。
  Future<ProcessResult> _runTool(
    String exePath,
    List<String> args, {
    required Duration timeout,
  }) async {
    final proc = await Process.start(exePath, args);
    final out = StringBuffer();
    final err = StringBuffer();
    final outDone = proc.stdout
        .transform(utf8.decoder)
        .listen(out.write, onError: (Object e, StackTrace st) => swallow(e, st))
        .asFuture<void>()
        .catchError((Object _) {});
    final errDone = proc.stderr
        .transform(utf8.decoder)
        .listen(err.write, onError: (Object e, StackTrace st) => swallow(e, st))
        .asFuture<void>()
        .catchError((Object _) {});
    try {
      final code = await proc.exitCode.timeout(timeout);
      await Future.wait([outDone, errDone])
          .timeout(const Duration(seconds: 2), onTimeout: () => []);
      return ProcessResult(proc.pid, code, out.toString(), err.toString());
    } on TimeoutException {
      proc.kill(ProcessSignal.sigkill);
      rethrow;
    }
  }

  @override
  Future<ProcessResult> inspectAudioDevices(String exePath) {
    // 端点枚举是快工具；10 秒超时真杀，异常上抛由调用方置错。
    return _runTool(exePath, const [], timeout: const Duration(seconds: 10));
  }

  /// apoStatus 进程级超时（纯函数）：工具内 --timeout 之外再留
  /// 5 秒余量，下限 10 秒；非有限/非正参数回落下限。
  @visibleForTesting
  static Duration apoStatusProcessTimeout(double timeout) {
    if (!timeout.isFinite || timeout <= 0) {
      return const Duration(seconds: 10);
    }
    final secs = timeout + 5;
    return Duration(seconds: secs < 10 ? 10 : secs.ceil());
  }

  @override
  Future<ProcessResult> apoStatus(String exePath, double timeout) {
    // stdoutEncoding 必须显式 utf8（资源计划 Stage 0 / §8.3 定罪）：
    // apo_config 输出 UTF-8 JSON，Dart 默认 systemEncoding（中文
    // Windows = GBK）解码会把设备名解成乱码。_runTool 恒 utf8。
    final toolTimeout = (timeout.isFinite && timeout > 0) ? timeout : 0.4;
    return _runTool(
      exePath,
      ['status', '--timeout', toolTimeout.toString(), '--json'],
      timeout: apoStatusProcessTimeout(timeout),
    );
  }

  // ---- 驱动脚本 ----

  @override
  Future<ProcessResult> vaioDriver(
    String scriptPath, {
    required bool install,
    required bool elevated,
    bool bundled = false,
  }) {
    // 随包 install_vaio.ps1 没有 -Config 参数（传了会参数绑定
    // 失败）；-RemoveTestCert 两脚本都接受，卸载尾巴一致。
    final scriptArgs = <String>[
      '-Action',
      install ? 'install' : 'uninstall',
      if (install && !bundled) ...['-Config', 'Release'],
      if (!install) '-RemoveTestCert',
    ];
    if (elevated) {
      // APP3-03：退出码经 -PassThru 回传，2–8 分类恢复。
      return Process.run(
          _powershellExe, ['-Command', elevatedScriptCommand(scriptPath, scriptArgs)]);
    }
    return Process.run(_powershellExe, [
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      scriptPath,
      ...scriptArgs,
    ]);
  }

  @override
  Future<ApoRunResult> asioDriverScript(
    String scriptPath, {
    required bool register,
    required bool elevated,
    bool bundled = false,
  }) async {
    if (bundled) {
      // 随包 register_asio.ps1（pack.py 生成）：无参 = 注册，
      // -Unregister 开关 = 反注册；-ResultFile 回传成败 JSON
      // （提权进程输出跨不过 UAC 边界）。
      final resultFile = newResultFile('asio');
      final startedAt = DateTime.now();
      final scriptArgs = <String>[
        if (!register) '-Unregister',
        '-ResultFile',
        resultFile.path,
      ];
      if (elevated) {
        final res = await Process.run(_powershellExe,
            ['-Command', elevatedScriptCommand(scriptPath, scriptArgs)]);
        return resultFromFileForTesting(res.exitCode, resultFile,
            startedAt: startedAt);
      }
      final res = await Process.run(_powershellExe, [
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptPath,
        ...scriptArgs,
      ]);
      final fromFile = resultFromFileForTesting(res.exitCode, resultFile,
          startedAt: startedAt);
      return fromFile.toolOk != null
          ? fromFile
          : ApoRunResult(exitCode: res.exitCode);
    }
    final scriptArgs = <String>['-Action', register ? 'register' : 'unregister'];
    if (elevated) {
      final res = await Process.run(_powershellExe,
          ['-Command', elevatedScriptCommand(scriptPath, scriptArgs)]);
      return ApoRunResult(exitCode: res.exitCode);
    }
    final res = await Process.run(_powershellExe, [
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      scriptPath,
      ...scriptArgs,
    ]);
    return ApoRunResult(exitCode: res.exitCode);
  }

  // ---- APO 工具 ----

  Future<ApoRunResult> _apoElevated(
    String exePath,
    List<String> args,
  ) async {
    final resultFile = newResultFile('apo');
    final startedAt = DateTime.now();
    final res = await Process.run(_powershellExe, [
      '-Command',
      elevatedExeCommand(exePath, [...args, '--result-file', resultFile.path]),
    ]);
    return resultFromFileForTesting(res.exitCode, resultFile,
        startedAt: startedAt);
  }

  @override
  Future<ApoRunResult> apoInstall(
    String exePath, {
    required String target,
    required bool composite,
    required bool elevated,
    String propsMode = '',
    String propsFill = '',
  }) async {
    final withProps = propsMode.isNotEmpty;
    if (withProps &&
        (!_validPropsValue(propsMode) || !_validPropsValue(propsFill))) {
      return const ApoRunResult(
          exitCode: 2, toolOk: false, toolError: 'invalid_props_value');
    }
    final args = <String>[
      'install',
      target,
      '--yes',
      '--force',
      if (composite) '--composite',
      if (withProps) ...['--props', propsMode, propsFill],
    ];
    if (elevated) return _apoElevated(exePath, args);
    final res = await Process.run(exePath, [...args, '--json'],
        stdoutEncoding: utf8);
    return resultFromStdoutForTesting(res);
  }

  @override
  Future<ApoRunResult> apoUninstall(
    String exePath, {
    required String target,
    required bool elevated,
  }) async {
    final args = <String>[
      'uninstall',
      if (target.isNotEmpty) target,
      '--yes',
    ];
    if (elevated) return _apoElevated(exePath, args);
    final res = await Process.run(exePath, [...args, '--json'],
        stdoutEncoding: utf8);
    return resultFromStdoutForTesting(res);
  }

  @override
  Future<ApoRunResult> apoEndpointProps(
    String exePath, {
    required String target,
    String mode = 'keep',
    String fill = 'keep',
    bool clear = false,
    required bool elevated,
  }) async {
    if (!clear && (!_validPropsValue(mode) || !_validPropsValue(fill))) {
      return const ApoRunResult(
          exitCode: 2, toolOk: false, toolError: 'invalid_props_value');
    }
    final args = <String>[
      clear ? 'endpoint-props-clear' : 'endpoint-props',
      target,
      if (!clear) mode,
      if (!clear) fill,
    ];
    if (elevated) return _apoElevated(exePath, args);
    final res = await Process.run(exePath, [...args, '--json'],
        stdoutEncoding: utf8);
    return resultFromStdoutForTesting(res);
  }

  @override
  bool grantDirReadToLocalService(String dirPath) {
    if (!available) return false;
    try {
      // APP3-25：只对已存在的绝对目录授权，icacls 用绝对路径。
      if (!dirPath.startsWith(RegExp(r'^[A-Za-z]:[\\/]')) &&
          !dirPath.startsWith(r'\\')) {
        return false;
      }
      if (!Directory(dirPath).existsSync()) return false;
      // *S-1-5-19 = LocalService；(OI)(CI) 对象/容器继承，(R) 读。
      final res = Process.runSync(
          _icaclsExe, [dirPath, '/grant', r'*S-1-5-19:(OI)(CI)R'],
          runInShell: false);
      return res.exitCode == 0;
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  // ---- 结果通道（APP3-04：随机唯一名 + 新鲜度 + 读后删除）----

  static final Random _rng = Random.secure();

  /// 每次操作生成不可预测的结果文件路径（不预创建：工具以
  /// create/truncate 写入；预置同名文件概率可忽略，且读取侧
  /// 还要过链接/新鲜度校验）。
  @visibleForTesting
  static File newResultFile(String kind) {
    final nonce = List.generate(
        16, (_) => _rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return File(
        '${Directory.systemTemp.path}\\auradsp_${kind}_result_${pid}_$nonce.json');
  }

  @visibleForTesting
  static ApoRunResult resultFromFileForTesting(
    int exitCode,
    File resultFile, {
    required DateTime startedAt,
  }) {
    try {
      // 拒绝符号链接/reparse point：预置链接指向别处伪造结果。
      final type =
          FileSystemEntity.typeSync(resultFile.path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        final stat = resultFile.statSync();
        // 新鲜度：文件必须在本轮启动后写入（2 秒时钟容差）。
        final fresh =
            !stat.modified.isBefore(startedAt.subtract(const Duration(seconds: 2)));
        if (fresh) {
          final parsed = _parseApoJson(resultFile.readAsStringSync());
          if (parsed != null) return _resultFromParsed(exitCode, parsed);
        }
      }
    } catch (e, st) {
      swallow(e, st);
    } finally {
      _deleteQuietly(resultFile);
    }
    return ApoRunResult(exitCode: exitCode);
  }

  @visibleForTesting
  static ApoRunResult resultFromStdoutForTesting(ProcessResult res) {
    final parsed = _parseApoJson(res.stdout.toString());
    if (parsed == null) return ApoRunResult(exitCode: res.exitCode);
    return _resultFromParsed(res.exitCode, parsed);
  }

  static ApoRunResult _resultFromParsed(
      int exitCode, Map<String, dynamic> parsed) {
    // APP3-25：ok 非 bool（协议漂移）按未知裁定，不强转抛错。
    final ok = parsed['ok'];
    return ApoRunResult(
      exitCode: exitCode,
      toolOk: ok is bool ? ok : null,
      toolError: parsed['error']?.toString(),
      toolMessage: parsed['message']?.toString(),
    );
  }

  static void _deleteQuietly(File f) {
    try {
      if (FileSystemEntity.typeSync(f.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        f.deleteSync();
      }
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// 从工具输出中取最后一行 JSON 对象（结果 JSON 恒为单行）。
  static Map<String, dynamic>? _parseApoJson(String text) {
    // UTF-8 BOM 必须先剥（第六轮项 2 实证）：随包 ps1 以 PS 5.1
    // `Set-Content -Encoding UTF8` 写结果文件必带 BOM，Dart 的
    // trim 不去 U+FEFF，首行 '{' 过滤恒落空 ⇒ 脚本真实成败与
    // 原因被吞、UI 只剩 UAC 兜底文案。
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    final lines = text
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().startsWith('{'))
        .toList();
    if (lines.isEmpty) return null;
    try {
      final decoded = jsonDecode(lines.last);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }
}
