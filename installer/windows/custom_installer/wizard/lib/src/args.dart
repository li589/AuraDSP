/// 命令行参数（引导壳透传 + 追加，设计 §2/§3）。
///
/// 纯逻辑、无平台依赖，可单测。
library;

import 'package:path/path.dart' as p;

import 'engine/win32.dart';

enum SetupMode { install, uninstall }

class SetupArgs {
  const SetupArgs({
    required this.mode,
    this.setupExe,
    this.payloadOff,
    this.payloadLen,
    this.payloadSha256,
    this.sessionDir,
    this.protectedSession,
    this.silent = false,
    this.elevated = false,
    this.resumeOptions,
    this.autoStart = false,
    this.autoUninstall = false,
    this.keepData,
    this.uninstallDir,
  });

  final SetupMode mode;

  /// Setup 单体 exe 自身路径（卸载模式下即安装目录内的 uninstall.exe）。
  final String? setupExe;

  /// ZIP-P 在 setupExe 内的偏移/长度（引导壳实测尾块后追加）。
  final int? payloadOff;
  final int? payloadLen;

  /// 提权前计算并跨 UAC 固定的原 ZIP-P SHA256（64 位十六进制）。
  final String? payloadSha256;

  /// 引导壳的临时会话目录（向导退出时自清理）。
  final String? sessionDir;

  /// 提权引导壳新建的管理员-only session；普通安装为 null。
  final String? protectedSession;

  /// /silent 或 --silent：无交互直跑（QuietUninstallString 用）。
  final bool silent;

  /// 经提权协议重启（信息性；真实提权态以令牌检查为准）。
  final bool elevated;

  /// 提权重启时携带的选项状态文件（读后即删）。
  final String? resumeOptions;

  /// 提权重启后自动开始安装（无需用户再点一次「开始安装」）。
  final bool autoStart;

  /// 提权重启后自动开始卸载（从「设置 → 应用 → 卸载」触发）。
  final bool autoUninstall;

  /// 提权重启时继承的「保留用户数据」选择；null = 使用 UI 默认值。
  final bool? keepData;

  /// INS-45：提权 resume 时引导壳本地构造的原 uninstall.exe
  /// 目录（清单被拷入受保护 session，setupExe 指向 session 内
  /// setup-image.exe，清单 installDir 须与此目录核对而非 session）。
  /// 提权通道 allowlist 不转发调用方同名参数，此值只来自引导壳。
  final String? uninstallDir;

  bool get hasPayload =>
      setupExe != null && payloadOff != null && payloadLen != null;

  /// 静默口径（INS-51）：仅显式 /silent、--silent、/S 按退出码契约
  /// 无交互结束；--auto-start / --auto-uninstall 是提权续跑标志，
  /// 交互提权后仍须显示完成页与错误页。
  bool get silentLike => silent;

  /// 提权向导不得继承交互用户可写的 session 或状态文件路径。路径相等
  /// 只是第一关；根与 session 还必须在最终句柄上具有精确的 SYSTEM/
  /// Administrators owner/DACL、无 reparse，并与声明路径一致。
  void validateProtectedSession({
    ProtectedDirectoryInspector inspector = inspectProtectedDirectory,
    bool Function()? tokenElevatedChecker,
  }) {
    // INS-60：真实提权态以令牌为准，不认 --elevated 标志——用户右键
    // 以管理员运行提取出的向导、或第三方以管理员启动并传任意
    // --setup-exe/摘要时，标志缺失也必须走受保护 session 校验，
    // 否则载荷摘要与 wizard_manifest 仅自洽、不证明来源。
    final tokenElevated = tokenElevatedChecker?.call() ?? isElevated();
    if (!elevated && !tokenElevated) return;
    final protectedDir = protectedSession;
    if (protectedDir == null ||
        protectedDir.isEmpty ||
        !p.isAbsolute(protectedDir)) {
      throw StateError('missing protected session');
    }
    final current = sessionDir;
    if (current == null ||
        !p.isAbsolute(current) ||
        !p.equals(p.normalize(current), p.normalize(protectedDir))) {
      throw StateError('elevated wizard session is not protected');
    }
    // INS-60：提权时 setupExe 必须位于受保护 session 内（bootstrapper
    // 正常传 session\\setup-image.exe）；session 外的 setupExe 即使
    // 摘要自洽也不得作为提权载荷/卸载器来源。
    final setup = setupExe;
    if (setup == null ||
        !p.isAbsolute(setup) ||
        !p.isWithin(p.normalize(protectedDir), p.normalize(setup))) {
      throw StateError('setup exe is outside the protected session');
    }
    final resume = resumeOptions;
    if (resume != null &&
        !p.isWithin(p.normalize(protectedDir), p.normalize(resume))) {
      throw StateError('resume options are outside the protected session');
    }
    final root = p.dirname(protectedDir);
    final rootAttributes = inspector(root);
    final sessionAttributes = inspector(protectedDir);
    if (!hasProtectedDirectorySecurity(rootAttributes) ||
        !hasProtectedDirectorySecurity(sessionAttributes)) {
      throw StateError('protected session security descriptor is untrusted');
    }
    final normalizedRoot = p.normalize(root);
    final normalizedSession = p.normalize(protectedDir);
    if (!p.equals(p.normalize(rootAttributes.finalPath), normalizedRoot) ||
        !p.equals(
          p.normalize(sessionAttributes.finalPath),
          normalizedSession,
        ) ||
        !p.equals(
          p.dirname(sessionAttributes.finalPath),
          rootAttributes.finalPath,
        )) {
      throw StateError('protected session final path does not match');
    }
  }

  static SetupArgs parse(List<String> argv) {
    var mode = SetupMode.install;
    String? setupExe;
    int? off;
    int? len;
    String? payloadSha256;
    String? session;
    String? protectedSession;
    String? resume;
    var silent = false;
    var elevated = false;
    var autoStart = false;
    var autoUninstall = false;
    bool? keepData;
    String? uninstallDir;

    // RV22-INS-01/04: 值不得是开关（--* 或 /silent、/S）；无值时调用方
    // 不得 i++ 跳过下一个 token，否则悬空值选项会吞掉 --mode/--silent。
    String? valueAfter(int i) {
      if (i + 1 >= argv.length) return null;
      final v = argv[i + 1];
      if (v.startsWith('--') || v == '/silent' || v == '/S') return null;
      return v;
    }

    for (var i = 0; i < argv.length; i++) {
      final a = argv[i];
      switch (a) {
        case '--mode':
          // L-15（2026-12-20）：--mode 的值是下一个不以 -- 开头的 token；没有值
          // 时不得把下一个 token 当值吞掉——旧写法无条件 i++，`--mode
          // --uninstall` 连 --uninstall 一起被跳过，向导判成安装而引导壳
          // （按精确 token 判）判成卸载。
          final value = valueAfter(i);
          if (value != null) {
            i++;
            if (value == 'uninstall') mode = SetupMode.uninstall;
          }
        case '--uninstall':
          mode = SetupMode.uninstall;
        case '--setup-exe':
          if (valueAfter(i) != null) {
            setupExe = valueAfter(i);
            i++;
          }
        case '--payload-off':
          if (valueAfter(i) != null) {
            off = int.tryParse(valueAfter(i) ?? '');
            i++;
          }
        case '--payload-len':
          if (valueAfter(i) != null) {
            len = int.tryParse(valueAfter(i) ?? '');
            i++;
          }
        case '--payload-sha256':
          if (valueAfter(i) != null) {
            payloadSha256 = valueAfter(i);
            i++;
          }
        case '--session-dir':
          if (valueAfter(i) != null) {
            session = valueAfter(i);
            i++;
          }
        case '--protected-session':
          if (valueAfter(i) != null) {
            protectedSession = valueAfter(i);
            i++;
          }
        case '--resume-options':
          if (valueAfter(i) != null) {
            resume = valueAfter(i);
            i++;
          }
        case '--silent':
        case '/silent':
        case '/S':
          silent = true;
        case '--elevated':
          elevated = true;
        case '--auto-start':
          autoStart = true;
        case '--auto-uninstall':
          autoUninstall = true;
          mode = SetupMode.uninstall;
        case '--keep-data':
          keepData = true;
        case '--no-keep-data':
          keepData = false;
        case '--uninstall-dir':
          if (valueAfter(i) != null) {
            uninstallDir = valueAfter(i);
            i++;
          }
      }
    }
    return SetupArgs(
      mode: mode,
      setupExe: setupExe,
      payloadOff: off,
      payloadLen: len,
      payloadSha256: payloadSha256,
      sessionDir: session,
      protectedSession: protectedSession,
      silent: silent,
      elevated: elevated,
      resumeOptions: resume,
      autoStart: autoStart,
      autoUninstall: autoUninstall,
      keepData: keepData,
      uninstallDir: uninstallDir,
    );
  }
}
