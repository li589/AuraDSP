import 'dart:convert';

/// 安装选项（Options 页产出；可序列化以支持提权重启动协议）。
class InstallOptions {
  InstallOptions({
    required this.installDir,
    this.allUsers = false,
    this.asio = true,
    this.vaio = true,
    this.ddcPresets = true,
    this.desktopShortcut = true,
    this.startMenuShortcut = true,
    this.autostart = false,
    this.closeRunningApps = false,
  });

  String installDir;
  bool allUsers;
  bool asio;
  bool vaio;
  bool ddcPresets;
  bool desktopShortcut;
  bool startMenuShortcut;
  bool autostart;
  bool closeRunningApps;

  /// 覆盖升级时沿用旧安装的目录与组件选择（快捷方式等新选项保持不变）。
  void applyFrom(InstallManifest m) {
    installDir = m.installDir;
    allUsers = m.allUsers;
    asio = m.components.contains('asio');
    vaio = m.components.contains('vaio');
    ddcPresets = m.components.contains('ddc');
  }

  /// resume 状态的模式版本（INS-6）：写入方与读回方必须同版，
  /// 旧版/无版状态一律拒绝——该文件跨 UAC 边界且位于用户可写
  /// 目录，字段缺失时绝不允许猜默认值。
  static const int resumeSchemaVersion = 1;

  Map<String, dynamic> toJson() => {
        'version': resumeSchemaVersion,
        'installDir': installDir,
        'allUsers': allUsers,
        'asio': asio,
        'vaio': vaio,
        'ddcPresets': ddcPresets,
        'desktopShortcut': desktopShortcut,
        'startMenuShortcut': startMenuShortcut,
        'autostart': autostart,
        'closeRunningApps': closeRunningApps,
      };

  factory InstallOptions.fromJson(Map<String, dynamic> j) {
    // INS-6（2026-11-30 增量审查）：此前缺字段默认 asio/vaio=true，
    // 一份被截断/伪造的 resume 状态能静默 opt-in 驱动级组件。
    // 合法状态由本类 toJson 产出、字段恒全；缺版本或缺组件字段
    // 一律抛 FormatException，由恢复路径 fail-closed 报错中止。
    if (j['version'] != resumeSchemaVersion) {
      throw FormatException(
          'resume 状态版本不受支持：${j['version']}（期望 $resumeSchemaVersion）');
    }
    bool requiredBool(String key) {
      final v = j[key];
      if (v is! bool) {
        throw FormatException('resume 状态缺组件字段或类型不对：$key');
      }
      return v;
    }

    return InstallOptions(
      installDir: j['installDir'] as String,
      allUsers: j['allUsers'] as bool? ?? false,
      asio: requiredBool('asio'),
      vaio: requiredBool('vaio'),
      ddcPresets: requiredBool('ddcPresets'),
      desktopShortcut: j['desktopShortcut'] as bool? ?? false,
      startMenuShortcut: j['startMenuShortcut'] as bool? ?? false,
      autostart: j['autostart'] as bool? ?? false,
      closeRunningApps: j['closeRunningApps'] as bool? ?? false,
    );
  }
}

class ManifestFile {
  const ManifestFile({
    required this.path,
    required this.size,
    required this.sha256,
  });
  final String path; // 相对安装目录，正斜杠
  final int size;
  final String sha256;

  Map<String, dynamic> toJson() => {
        'path': path,
        'size': size,
        'sha256': sha256,
      };
  factory ManifestFile.fromJson(Map<String, dynamic> j) => ManifestFile(
        path: j['path'] as String,
        size: j['size'] as int,
        sha256: j['sha256'] as String,
      );
}

/// install_manifest.json（UninstallerEmitter 写、卸载流读）。
class InstallManifest {
  InstallManifest({
    required this.version,
    required this.fullVersion,
    required this.installDir,
    required this.allUsers,
    required this.components,
    required this.files,
    required this.shortcuts,
    required this.installedAtIso,
    this.previousFullVersion,
    this.updateMode = 'fresh',
  });

  final String version;
  final String fullVersion;
  final String installDir;
  final bool allUsers;
  final List<String> components; // app / asio / vaio / ddc
  final List<ManifestFile> files;
  final List<String> shortcuts; // .lnk 绝对路径
  final String installedAtIso;

  /// 升级前的版本（全新安装为 null），用于完成页展示与升级台账。
  final String? previousFullVersion;

  /// fresh / upgrade / repair
  final String updateMode;

  int get totalBytes => files.fold(0, (a, f) => a + f.size);
  int get estimatedSizeKb => (totalBytes / 1024).ceil();

  Map<String, dynamic> toJson() => {
        'version': version,
        'fullVersion': fullVersion,
        'installDir': installDir,
        'allUsers': allUsers,
        'components': components,
        'files': files.map((f) => f.toJson()).toList(),
        'shortcuts': shortcuts,
        'installedAt': installedAtIso,
        if (previousFullVersion != null)
          'previousFullVersion': previousFullVersion,
        'updateMode': updateMode,
      };

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory InstallManifest.fromJson(Map<String, dynamic> j) => InstallManifest(
        version: j['version'] as String,
        fullVersion: j['fullVersion'] as String,
        installDir: j['installDir'] as String,
        allUsers: j['allUsers'] as bool? ?? false,
        components: (j['components'] as List).cast<String>(),
        files: (j['files'] as List)
            .map((e) => ManifestFile.fromJson(e as Map<String, dynamic>))
            .toList(),
        shortcuts: (j['shortcuts'] as List).cast<String>(),
        installedAtIso: j['installedAt'] as String? ?? '',
        previousFullVersion: j['previousFullVersion'] as String?,
        updateMode: j['updateMode'] as String? ?? 'fresh',
      );

  static InstallManifest decode(String text) =>
      InstallManifest.fromJson(jsonDecode(text) as Map<String, dynamic>);
}

/// 向导运行时自带清单（pack.py 写入 ZIP-W 根，向导启动时读）。
class WizardManifest {
  const WizardManifest({
    required this.version,
    required this.fullVersion,
    required this.payloadSha256,
    required this.payloadFiles,
  });
  final String version;
  final String fullVersion;
  final String payloadSha256;
  final List<ManifestFile> payloadFiles;

  factory WizardManifest.fromJson(Map<String, dynamic> j) {
    final payloadFiles = j['payloadFiles'];
    if (payloadFiles is! List) {
      throw const FormatException('missing trusted payloadFiles');
    }
    return WizardManifest(
      version: j['version'] as String? ?? '0.0.0',
      fullVersion: j['fullVersion'] as String? ?? '',
      payloadSha256: j['payloadSha256'] as String? ?? '',
      payloadFiles: payloadFiles
          .map((e) => ManifestFile.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

/// 安装/卸载进度事件（引擎 → Progress 页）。
class ProgressEvent {
  const ProgressEvent(this.step, this.detail, [this.fraction]);
  final String
      step; // guard/extract/asio/driver/shortcuts/registry/uninstaller/cleanup
  final String detail;
  final double? fraction; // 0..1（该步内或全局，由引擎保持单调）
}

typedef ProgressSink = void Function(ProgressEvent e);

/// 文件写入失败时的用户决策（仿 Windows Installer 的
/// 重试 / 跳过 / 取消）。由 UI 层经回调提供；静默模式不提供
/// 回调，文件失败直接终止整单（与 /quiet 下的 MSI 一致）。
enum FileErrorDecision { retry, skip, cancel }

/// 一次文件写入失败的现场（errorText 为异常原文、原样展示）。
class FileErrorPrompt {
  const FileErrorPrompt({
    required this.step,
    required this.relPath,
    required this.errorText,
    required this.critical,
  });

  /// 出错环节（如 extract）。
  final String step;

  /// 出错文件（相对安装目录）。
  final String relPath;

  /// 错误原文（含 errno 与路径），不做翻译/截断。
  final String errorText;

  /// 关键文件：不允许跳过，UI 禁用「跳过」按钮。
  final bool critical;
}

typedef FileErrorHandler = Future<FileErrorDecision> Function(
  FileErrorPrompt prompt,
);

/// 用户在失败弹窗选择「取消」：终止安装并走既有回滚。
class InstallCancelled implements Exception {
  const InstallCancelled();

  @override
  String toString() => 'InstallCancelled';
}

class EngineResult {
  const EngineResult({
    required this.ok,
    this.error,
    this.warnings = const [],
    this.keptPaths = const [],
    this.leftoverPaths = const [],
    this.degradedReasons = const [],
    this.rebootRequired = false,
  });
  final bool ok;
  final String? error;
  final List<String> warnings;

  /// 降级完成的结构化原因码（INS-10）：提权被拒/未提权导致
  /// 特权步骤被跳过或留有待手动清理项时非空。静默/自动流没有
  /// 对话框可看，完成页与调用方据此判定「装/卸了但不完整」，
  /// 不必解析 warnings 人话文本。码表见 InstallEngine 的
  /// installDegradedReasons / uninstallDegradedReasons。
  final List<String> degradedReasons;

  bool get degraded => degradedReasons.isNotEmpty;

  /// 卸载时明确保留的用户数据位置（完成页展示，避免「以为数据没了」）。
  final List<String> keptPaths;

  /// 被占用、需等向导进程退出后由隐藏清理脚本删除的文件（绝对路径）。
  final List<String> leftoverPaths;

  /// 安装/卸载已完成但需要重启（如 VAIO 驱动返回 kDriverRebootRequired）。
  final bool rebootRequired;
}

/// 静默/自动模式退出码（INS-51）。
const int kExitSuccess = 0;
const int kExitFailure = 1;
const int kExitDegraded = 2;
const int kExitRebootRequired = 3;
const int kExitElevationRequired = 4;

/// 由引擎结果推导静默退出码；优先级 1 > 4 > 3 > 2 > 0（4 由提权失败路径直接给出）。
int exitCodeForResult(EngineResult? r) {
  if (r == null || !r.ok) return kExitFailure;
  if (r.rebootRequired) return kExitRebootRequired;
  if (r.degraded) return kExitDegraded;
  return kExitSuccess;
}
