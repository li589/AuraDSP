/// 安装/卸载引擎编排（设计 §5）：步骤、警告降级、回滚、清单。
/// 2026-11-06 优化：覆盖升级（备份/回滚 + 用户数据保护）、已装实例探测、
/// 驱动改调随包自包含脚本、测试签名风险告知。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../args.dart';
import 'driver_notice.dart';
import 'models.dart';
import 'payload.dart';
import 'update_policy.dart';
import 'win32.dart';

String env(String name) => Platform.environment[name] ?? '';

String defaultInstallDir(bool allUsers) => normalizeInstallDir(
  allUsers ? r'C:\Program Files' : p.join(env('LOCALAPPDATA'), 'Programs'),
  r'C:\AuraDSP',
);

bool installNeedsElevation(InstallOptions options) =>
    options.allUsers || options.asio || options.vaio;

List<String> installedComponents(
  InstallOptions options, {
  required bool skipPrivilegedSteps,
}) => [
  'app',
  if (options.asio && !skipPrivilegedSteps) 'asio',
  if (options.vaio && !skipPrivilegedSteps) 'vaio',
  if (options.ddcPresets) 'ddc',
];

bool hasExistingApp(String dir) {
  for (final name in const [
    'auradsp_app.exe',
    'AuraDSP.exe',
    'uninstall.exe',
  ]) {
    if (File(p.join(dir, name)).existsSync()) return true;
  }
  return false;
}

class InstallTargetAccess {
  const InstallTargetAccess({
    required this.ok,
    required this.accessDenied,
    required this.message,
    this.errorCode,
    this.rawError,
  });

  final bool ok;
  final bool accessDenied;
  final String message;
  final int? errorCode;
  final String? rawError;
}

abstract interface class InstallTargetInspector {
  Future<void> createDirectory(String path);
  Future<List<FileSystemEntity>> listDirectory(String path);
  Future<String?> readManifest(File file);
  Future<File> createProbe(String path);
  Future<void> writeProbe(File file);
  Future<void> deleteProbe(File file);

  /// 已有文件可写性探针（INS-9）：以追加写模式打开后立即
  /// 关闭，不写任何字节——只读/被占用锁定的已有文件在此
  /// 抛 FileSystemException，新建探针则发现不了这类问题。
  Future<void> probeExistingWritable(File file);
}

class _DefaultInstallTargetInspector implements InstallTargetInspector {
  const _DefaultInstallTargetInspector();

  @override
  Future<void> createDirectory(String path) =>
      Directory(path).create(recursive: true);

  @override
  Future<List<FileSystemEntity>> listDirectory(String path) =>
      Directory(path).list(followLinks: false).toList();

  @override
  Future<String?> readManifest(File file) async {
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<File> createProbe(String path) async {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final file = File(
      p.join(path, '.auradsp-write-probe-${identityHashCode(this)}-$stamp'),
    );
    await file.create(exclusive: true);
    return file;
  }

  @override
  Future<void> writeProbe(File file) =>
      file.writeAsBytes(const <int>[0], flush: true);

  @override
  Future<void> deleteProbe(File file) => file.delete();

  @override
  Future<void> probeExistingWritable(File file) async {
    final raf = await file.open(mode: FileMode.writeOnlyAppend);
    await raf.close();
  }
}

InstallTargetAccess _targetAccessFailure(
  String dir,
  FileSystemException error, {
  required bool elevated,
}) {
  final code = error.osError?.errorCode;
  final raw =
      '${error.osError?.message ?? error.message}'
      '${error.osError != null ? ' (errno ${error.osError!.errorCode})' : ''}';
  return InstallTargetAccess(
    ok: false,
    accessDenied: code == 5,
    message: writabilityFailureMessage(
      dir: dir,
      errorCode: code,
      rawError: raw,
      elevated: elevated,
    ),
    errorCode: code,
    rawError: raw,
  );
}

Future<InstallTargetAccess> inspectInstallTarget(
  String dir, {
  required bool elevated,
  required bool overwrite,
  InstallTargetInspector? inspector,
}) async {
  final target = inspector ?? const _DefaultInstallTargetInspector();
  File? probe;
  try {
    await target.createDirectory(dir);
    if (overwrite) {
      final listing = await target.listDirectory(dir);
      await target.readManifest(File(p.join(dir, 'install_manifest.json')));
      // INS-9：新建探针只能证明目录可写；覆盖安装真正撞墙的是
      // 已有文件被只读/占用锁定——对已存在的关键 exe 逐个做
      // 可写探针，失败在预检阶段就报，不等解压中途。
      const keyExes = {'auradsp_app.exe', 'auradsp.exe', 'uninstall.exe'};
      for (final entity in listing) {
        if (entity is! File) continue;
        if (!keyExes.contains(p.basename(entity.path).toLowerCase())) {
          continue;
        }
        await target.probeExistingWritable(entity);
      }
    }
    probe = await target.createProbe(dir);
    await target.writeProbe(probe);
    await target.deleteProbe(probe);
    probe = null;
    return const InstallTargetAccess(
      ok: true,
      accessDenied: false,
      message: '',
    );
  } on FileSystemException catch (e) {
    return _targetAccessFailure(dir, e, elevated: elevated);
  } finally {
    if (probe != null) {
      try {
        await target.deleteProbe(probe);
      } catch (_) {}
    }
  }
}

String vaioDriverFailureWarning(Object error) {
  final detail = error is TimeoutException ? '超时' : '异常：$error';
  return 'VAIO 驱动安装失败（$detail），应用本体不受影响；'
      r'可查看 %TEMP%\auradsp-vaio-install.log 后手动重试';
}

typedef ProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
});
typedef ProcessTreeKiller = Future<void> Function(int pid);

Future<void> _killProcessTree(int pid) async {
  final killer = await Process.start(systemToolPath('taskkill'), [
    '/PID',
    '$pid',
    '/T',
    '/F',
  ]);
  final stdout = killer.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final stderr = killer.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  try {
    final result = await Future.wait<Object>([killer.exitCode, stdout, stderr])
        .timeout(const Duration(seconds: 5));
    if (result[0] != 0) {
      throw StateError('taskkill exit ${result[0]}');
    }
  } on TimeoutException {
    killer.kill();
    throw StateError('taskkill timeout');
  }
}

Future<ProcessResult> runProcessWithTimeout(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Duration timeout = const Duration(minutes: 5),
  Duration terminationGrace = const Duration(seconds: 5),
  ProcessStarter? start,
  ProcessTreeKiller? killTree,
}) async {
  final process = await (start ?? Process.start)(
    executable,
    arguments,
    workingDirectory: workingDirectory,
  );
  final stdout = process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final stderr = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  try {
    final result = await Future.wait<Object>([process.exitCode, stdout, stderr])
        .timeout(timeout);
    return ProcessResult(
      process.pid,
      result[0] as int,
      result[1] as String,
      result[2] as String,
    );
  } on TimeoutException {
    var detail = 'timeout';
    try {
      await (killTree ?? _killProcessTree)(process.pid);
    } catch (e) {
      detail += '; termination failed: $e';
    }
    try {
      await process.exitCode.timeout(terminationGrace);
    } on TimeoutException {
      detail += '; process still running';
    }
    return ProcessResult(process.pid, -1, '', detail);
  }
}

/// ASIO 驱动 DLL 在安装目录中的路径。规范位置为 `driver/` 子目录
/// （2026-12-02 布局裁定：driver/ 只放驱动，pack 按此投放）；规范名
/// auraasio_driver.dll（ADR-008：CMake 目标名即文件名）。
/// 旧版安装把本体放在安装根目录，识别时兼容回退（存量安装的注册/
/// 卸载仍要找得到）；AuraAsioDriver.dll 为早期打包口径的别名。
String asioDllPath(String dir) {
  final canonical = p.join(dir, 'driver', 'auraasio_driver.dll');
  if (File(canonical).existsSync()) return canonical;
  final legacyRoot = p.join(dir, 'auraasio_driver.dll');
  if (File(legacyRoot).existsSync()) return legacyRoot;
  final alias = p.join(dir, 'AuraAsioDriver.dll');
  if (File(alias).existsSync()) return alias;
  return canonical;
}

/// 最近一次读取安装清单的错误（诊断用；清单损坏不阻断安装）。
String? lastManifestError;

/// 探测已安装实例：先读 HKCU / HKLM 的 Software\AuraDSP，再补清单。
/// 注册表是「是否已装 + 版本 + 目录」的真相源，清单提供文件/组件台账。
Future<InstalledInfo?> readInstalledInfo() async {
  for (final hive in const [kHkeyCurrentUser, kHkeyLocalMachine]) {
    final v = await registryReadValues(hive, r'Software\AuraDSP');
    final dir = v['InstallDir'];
    final ver = v['Version'];
    if (dir == null || dir.isEmpty || ver == null || ver.isEmpty) continue;
    InstallManifest? manifest;
    try {
      final f = File(p.join(dir, 'install_manifest.json'));
      if (await f.exists()) {
        manifest = InstallManifest.decode(await f.readAsString());
      }
    } catch (e) {
      // 清单损坏：按「无清单」处理，升级走保守路径（不主动删旧文件）。
      lastManifestError = '$e';
    }
    return InstalledInfo(
      fullVersion: ver,
      installDir: dir,
      allUsers: hive == kHkeyLocalMachine,
      manifest: manifest,
    );
  }
  return null;
}

/// 回滚时要撤销的注册类副作用（INS-2/INS-7）。顺序即执行顺序：
/// 先注销 ASIO/VAIO（依赖文件还在原地），再注册表，最后清单。
enum RollbackAction {
  unregisterAsio,
  uninstallVaio,
  deleteRunValue,
  restoreRunValue,
  deleteUninstallKey,
  restoreUninstallKey,
  deleteAppKey,
  restoreAppKey,
  deleteManifestAndUninstaller,
  restoreManifest,
}

class InstallEngine {
  InstallEngine({required this.args, required this.wizard});
  final SetupArgs args;
  final WizardManifest wizard;

  // ---- 回滚撤销计划（纯逻辑，可单测；INS-2/INS-7） ----
  /// 由「哪类副作用已发生 + 是否覆盖安装 + 快照是否可用」决定
  /// 回滚动作集。全新安装的注册指向的都是本次新建物，整表撤销；
  /// 覆盖安装的注册路径不变且旧文件会被恢复，注销 ASIO/VAIO
  /// 反而打断旧安装——只按快照写回被改写的注册值与清单，
  /// 无快照不臆测（宁可留新值，不删旧安装的注册）。
  static List<RollbackAction> rollbackPlan({
    required bool overwrite,
    required bool asioRegistered,
    required bool vaioInstalled,
    required bool autostartWritten,
    required bool registryWritten,
    required bool manifestWritten,
    required bool runSnapshotAvailable,
    required bool uninstallSnapshotAvailable,
    required bool manifestSnapshotAvailable,
    bool uninstallerWritten = false,
    // INS-58：Software\\AuraDSP 与卸载键分开记账——一处写成功、
    // 一处写失败时，只撤销写成功的那处，不删用户原有值。
    // null = 旧口径（随 registryWritten 一并撤销）。
    bool? appKeyWritten,
  }) {
    final plan = <RollbackAction>[];
    if (!overwrite) {
      if (asioRegistered) plan.add(RollbackAction.unregisterAsio);
      if (vaioInstalled) plan.add(RollbackAction.uninstallVaio);
      if (autostartWritten) plan.add(RollbackAction.deleteRunValue);
      if (registryWritten) plan.add(RollbackAction.deleteUninstallKey);
      if (appKeyWritten == true) plan.add(RollbackAction.deleteAppKey);
      if (manifestWritten || uninstallerWritten) {
        plan.add(RollbackAction.deleteManifestAndUninstaller);
      }
    } else {
      if (autostartWritten && runSnapshotAvailable) {
        plan.add(RollbackAction.restoreRunValue);
      }
      if (registryWritten && uninstallSnapshotAvailable) {
        plan.add(RollbackAction.restoreUninstallKey);
      }
      if (appKeyWritten == true && uninstallSnapshotAvailable) {
        plan.add(RollbackAction.restoreAppKey);
      }
      if (manifestWritten && manifestSnapshotAvailable) {
        plan.add(RollbackAction.restoreManifest);
      }
    }
    return plan;
  }

  /// 降级卸载保留判定（纯逻辑，可单测；INS-3）：VAIO 待用户手动
  /// 清理时 driver/ 整目录保留——否则卸载会把指引用户去跑的
  /// install_vaio.ps1 自己删掉，补救路径自相矛盾。
  static bool shouldPreserveOnUninstall(
    String relPath, {
    required bool vaioManualRemedyPending,
  }) =>
      vaioManualRemedyPending &&
      (relPath == kDriverManualDirRel ||
          relPath.startsWith('$kDriverManualDirRel/'));

  /// 安装降级原因码（纯逻辑，可单测；INS-10）：提权被拒后
  /// 降级完成时，哪些特权步骤被跳过以稳定码上报，不靠解析
  /// warnings 文本。顺序固定，便于调用方与测试精确断言。
  static List<String> installDegradedReasons({
    required bool skipPrivilegedSteps,
    required bool vaioSkippedNoElevation,
    required bool systemRegistrationSkipped,
  }) => [
    if (skipPrivilegedSteps) 'privileged-steps-skipped',
    if (vaioSkippedNoElevation) 'vaio-skipped-no-elevation',
    if (systemRegistrationSkipped) 'system-registration-skipped',
  ];

  /// 卸载降级原因码（纯逻辑，可单测；INS-10）：未提权卸载
  /// 留下 VAIO 待手动清理 / HKLM 可能残留时以稳定码上报。
  static List<String> uninstallDegradedReasons({
    required bool vaioManualRemedyPending,
    required bool hklmLeftoversPossible,
  }) => [
    if (vaioManualRemedyPending) 'vaio-manual-remedy-pending',
    if (hklmLeftoversPossible) 'hklm-leftovers-possible',
  ];

  /// 注册表快照写回时的类型还原：快照来自 reg query（全字符串），
  /// 已知 DWORD 字段还原为 int，避免以 REG_SZ 写回改变类型。
  static Map<String, Object> restoreTypedValues(
    Map<String, String> snapshot,
  ) {
    const dwordNames = {'EstimatedSize', 'NoModify', 'NoRepair'};
    // INS-57：reg query 的 REG_DWORD 输出为 0x 十六进制，十进制
    // tryParse 得 null 回退字符串会以 REG_SZ 写回改错类型。
    int? parseDword(String v) => v.toLowerCase().startsWith('0x')
        ? int.tryParse(v.substring(2), radix: 16)
        : int.tryParse(v);
    return {
      for (final e in snapshot.entries)
        e.key: dwordNames.contains(e.key)
            ? (parseDword(e.value.trim()) ?? e.value)
            : e.value,
    };
  }

  // ---- 卸载表字段组装（纯逻辑，可单测；设计 §5.5） ----
  static Map<String, Object> uninstallValues({
    required String installDir,
    // DisplayVersion 用发行版（0.1.0，与发行 tag 及各处显示一
    // 致）；四段全版本（0.1.0.1）只存安装清单供升级比较，不
    // 进系统设置显示（第五十六轮 S4）。
    required String displayVersion,
    required int estimatedSizeKb,
  }) => {
    'DisplayName': 'AuraDSP',
    'DisplayVersion': displayVersion,
    'Publisher': 'AuraDSP Project',
    'DisplayIcon': '$installDir\\auradsp_app.exe,0',
    'InstallLocation': installDir,
    'UninstallString': '"$installDir\\uninstall.exe"',
    'QuietUninstallString': '"$installDir\\uninstall.exe" /silent',
    'EstimatedSize': estimatedSizeKb,
    'NoModify': 1,
    'NoRepair': 1,
    'URLInfoAbout': 'https://github.com/li589/AuraDSP',
  };

  int get _hive => _allUsers ? kHkeyLocalMachine : kHkeyCurrentUser;
  bool _allUsers = false;

  Future<EngineResult> install(
    InstallOptions o,
    ProgressSink sink, {
    UpdatePlan? plan,
    FileErrorHandler? onFileError,
    bool skipPrivilegedSteps = false,
  }) async {
    args.validateProtectedSession();
    final trustedPayloadSha = args.payloadSha256;
    if (trustedPayloadSha == null ||
        trustedPayloadSha.toLowerCase() != wizard.payloadSha256.toLowerCase()) {
      throw StateError('wizard payload manifest is not bound to setup footer');
    }
    _allUsers = o.allUsers;
    final warnings = <String>[
      if (skipPrivilegedSteps) '用户未授予管理员权限：已跳过 ASIO/VAIO 自动安装及需要管理员的系统注册步骤。',
    ];
    final createdFiles = <ManifestFile>[];
    final createdShortcuts = <String>[];
    final backupFailed = <String>{};
    final installAsides = <String>[];
    final skippedFiles = <String>[];
    final elevated = isElevated();
    final overwrite = plan?.isOverwrite ?? false;
    final hasOldManifest = plan?.previous?.hasManifest ?? false;
    String? backupDir;
    // INS-2/INS-7：注册类副作用的完成标记与覆盖前快照，
    // 供 catch 回滚按 rollbackPlan 撤销/写回。
    var asioRegistered = false;
    var vaioInstalled = false;
    var rebootRequired = false;
    // INS-10：降级结构化标记的判定输入（成功/失败返回共用）。
    var vaioSkippedNoElevation = false;
    var systemRegistrationSkipped = false;
    var autostartWritten = false;
    var registryWritten = false;
    var manifestWritten = false;
    var uninstallerWritten = false;
    Map<String, TypedRegValue>? runSnapshot;
    Map<String, TypedRegValue>? uninstallSnapshot;
    Map<String, TypedRegValue>? appKeySnapshot;
    var appKeyWritten = false;
    String? oldManifestText;

    try {
      // 0) 安装目录可写性预检：在进程守卫 / APO 分离 / 备份等
      //    一切有副作用的步骤之前，先确认目标目录可建可写。
      //    否则选了 Program Files 等系统目录又未提权时，会一路
      //    走到解压中途才撞墙（且可能已写了一半）。
      sink(const ProgressEvent('guard', 'probe', 0.01));
      final access = await inspectInstallTarget(
        o.installDir,
        elevated: elevated,
        overwrite: overwrite,
      );
      if (!access.ok) throw StateError(access.message);

      // 1) 进程守卫
      sink(const ProgressEvent('guard', 'check', 0.02));
      if (o.closeRunningApps) {
        await closeGuardedProcesses(installDir: o.installDir);
      } else if ((await guardedPids(installDir: o.installDir)).isNotEmpty) {
        throw StateError('AuraDSP 正在运行，请先关闭后重试');
      }

      if (!args.hasPayload) throw StateError('缺少载荷定位参数（应经 Setup 引导壳启动）');
      final session = args.sessionDir ?? Directory.systemTemp.path;
      final zipPath = p.join(session, 'payload.zip');

      // 1.5) 覆盖升级先分离旧版可能附加的 System APO：audiodg
      //      锁着旧 AuraApo.dll 时备份读取与载荷覆盖都会撞锁
      //      （资源计划 Stage 0 / §8.1）。
      if (overwrite) {
        sink(const ProgressEvent('apo', 'detach', 0.03));
        await _cleanupApo(
          o.installDir,
          elevated: elevated,
          warnings: warnings,
          manifestFiles: plan!.previous?.manifest?.files,
        );
        // 1.6) 分离后等 audiodg 真正解除 DLL 映射再动文件：
        //      服务重启返回与映射释放之间存在排空窗口，裸跑到
        //      备份/覆盖步会撞 errno 32（2026-11-12 业主实测）。
        sink(const ProgressEvent('apo', 'unlock', 0.035));
        await _sweepAsideFiles(o.installDir);
        await _ensureApoUnlocked(
          o.installDir,
          elevated: elevated,
          warnings: warnings,
        );
      }

      // 2) 覆盖升级前备份将被替换的旧程序文件（用户数据不备份、不覆盖）
      if (overwrite) {
        sink(const ProgressEvent('backup', 'snapshot', 0.04));
        backupDir = p.join(
          session,
          'update-backup-${DateTime.now().millisecondsSinceEpoch}',
        );
        final backupFiles = plan!.previous?.manifest?.files ?? <ManifestFile>[];
        for (var bi = 0; bi < backupFiles.length; bi++) {
          final f = backupFiles[bi];
          if (isUserPath(f.path)) continue;
          // 逐文件报进度分数：备份可达数千文件，此前全程无分数、
          // 进度条长时间停在不确定态（2026-11-12 降载配套）。
          sink(
            ProgressEvent(
              'backup',
              f.path,
              0.04 + 0.009 * (bi + 1) / backupFiles.length,
            ),
          );
          // INS-47：旧清单路径未过守卫时，提权备份可穿越读写
          // 安装目录外文件；越界跳过并警告（与删除口径一致）。
          if (!isSafeManifestRelPath(f.path) ||
              !_withinDir(o.installDir, f.path) ||
              !_withinDir(backupDir, f.path)) {
            warnings.add('备份跳过越界清单路径 ${f.path}');
            continue;
          }
          final src = File(p.join(o.installDir, f.path));
          if (!await src.exists()) continue;
          final dst = File(p.join(backupDir, f.path));
          // INS-62：备份目标父链含 junction 时拒绝跟随写入。
          if (linkComponentInChain(backupDir, dst.path) != null) {
            backupFailed.add(f.path);
            warnings.add('备份跳过含链接组件的路径 ${f.path}');
            continue;
          }
          await dst.parent.create(recursive: true);
          try {
            await _copyWithRetry(src, dst);
          } on FileSystemException catch (e) {
            // 备份单个文件失败不再整单陪葬：登记 backupFailed，
            // 回滚时保留该文件的新版而非删成缺失（见 catch）。
            backupFailed.add(f.path);
            warnings.add(
              '备份跳过被占用文件 ${f.path}'
              '（${e.osError?.message ?? e.message}）；'
              '若安装失败，该文件将保留新版不回滚',
            );
          }
        }
      }

      // 3) 载荷解压（关键步，失败回滚）。同一拒绝写/删除共享的句柄
      // 完成原 Setup 摘要与切片；ZIP-P 全量条目再对照已签名 ZIP-W 中
      // 的构建期清单预检，组件过滤不会缩小预检范围。
      sink(const ProgressEvent('extract', 'slice', 0.05));
      await verifyAndSlicePayload(
        args.setupExe!,
        args.payloadOff!,
        args.payloadLen!,
        trustedPayloadSha,
        zipPath,
      );
      final files = await extractPayload(
        zipPath,
        o.installDir,
        include: componentFilter(ddcPresets: o.ddcPresets),
        trustedFiles: wizard.payloadFiles,
        onFile: (rel, done, total) => sink(
          ProgressEvent(
            'extract',
            rel,
            total == 0 ? null : 0.05 + 0.70 * done / total,
          ),
        ),
        onWarning: warnings.add,
        onFileError: onFileError,
        skippedSink: skippedFiles,
        asideSink: installAsides,
      );
      createdFiles.addAll(files);
      if (skippedFiles.isNotEmpty) {
        warnings.add(
          '已跳过 ${skippedFiles.length} 个写入失败的文件'
          '（可能缺失或仍为旧版）：${skippedFiles.take(5).join('、')}'
          '${skippedFiles.length > 5 ? ' …' : ''}',
        );
      }

      // 4) ASIO 注册（用户态 COM，不受内核驱动签名限制；降级警告）
      if (o.asio && !skipPrivilegedSteps) {
        sink(const ProgressEvent('asio', 'register', 0.80));
        final dll = asioDllPath(o.installDir);
        if (!File(dll).existsSync()) {
          warnings.add('未找到 auraasio_driver.dll，ASIO 注册跳过');
        } else {
          try {
            final rc = await registerAsioDll(dll, register: true);
            if (rc != 0) {
              warnings.add(
                'ASIO 注册失败（regsvr32 退出码 $rc）'
                '${elevated ? '' : '；未提权时 DAW 可见性受限'}',
              );
            } else {
              asioRegistered = true;
            }
          } catch (e) {
            warnings.add('ASIO 注册失败: $e');
          }
        }
      }

      // 5) VAIO 内核驱动：调随包自包含脚本并显式传 -Action install。
      //    旧口径直接执行 install_driver.ps1（默认 -Action status，等于不安装）
      //    且该脚本按源码树找包、依赖 WDK signtool，随包环境不可用。
      if (o.vaio && !skipPrivilegedSteps) {
        sink(const ProgressEvent('driver', 'install', 0.86));
        final script = p.join(
          o.installDir,
          kDriverManualDirRel,
          'install_vaio.ps1',
        );
        if (!elevated) {
          vaioSkippedNoElevation = true;
          warnings.add(
            'VAIO 驱动需要管理员权限，已跳过（可事后以管理员运行 '
            '$kDriverManualDirRel\\install_vaio.ps1 -Action install）',
          );
        } else if (!File(script).existsSync()) {
          warnings.add('载荷缺少 $kDriverManualDirRel\\install_vaio.ps1，驱动安装跳过');
          warnings.add(kDriverSigningNotice);
        } else {
          try {
            final r = await runProcessWithTimeout(systemToolPath('powershell'), [
              '-NoProfile',
              '-ExecutionPolicy',
              'Bypass',
              '-File',
              script,
              '-Action',
              'install',
            ], workingDirectory: p.dirname(script));
            if (r.exitCode == kDriverSigningRequired) {
              warnings.add(kDriverSigningNotice);
            } else {
              if (r.exitCode == 0 || r.exitCode == kDriverRebootRequired) {
                vaioInstalled = true;
              }
              if (r.exitCode == kDriverRebootRequired) {
                rebootRequired = true;
                warnings.add('VAIO 驱动已安装；旧驱动尚在内存中，重启电脑后新驱动完全生效');
              } else if (r.exitCode != 0) {
                final detail = r.exitCode == -1 && r.stderr.isNotEmpty
                    ? '；${r.stderr}'
                    : '';
                warnings.add(
                  'VAIO 驱动安装失败（退出码 ${r.exitCode}$detail），应用本体不受影响；'
                  '可查看 %TEMP%\\auradsp-vaio-install.log 后手动重试',
                );
              }
              warnings.add(kDriverSigningShort);
            }
          } catch (e) {
            warnings.add(vaioDriverFailureWarning(e));
          }
        }
      }

      // 6) 快捷方式 + 自启
      sink(const ProgressEvent('shortcuts', 'create', 0.90));
      final exe = p.join(o.installDir, 'auradsp_app.exe');
      if (o.desktopShortcut) {
        final lnk = p.join(env('USERPROFILE'), 'Desktop', 'AuraDSP.lnk');
        if (await _createShortcut(lnk, exe, o.installDir)) {
          createdShortcuts.add(lnk);
        } else {
          warnings.add('桌面快捷方式创建失败');
        }
      }
      if (o.startMenuShortcut && !(skipPrivilegedSteps && o.allUsers)) {
        final base = o.allUsers
            ? p.join(
                env('ProgramData'),
                r'Microsoft\Windows\Start Menu\Programs',
                'AuraDSP',
              )
            : p.join(
                env('APPDATA'),
                r'Microsoft\Windows\Start Menu\Programs',
                'AuraDSP',
              );
        await Directory(base).create(recursive: true);
        final lnk = p.join(base, 'AuraDSP.lnk');
        if (await _createShortcut(lnk, exe, o.installDir)) {
          createdShortcuts.add(lnk);
        }
        // 开始菜单同文件夹加「卸载 AuraDSP」（第四十九轮
        // S5，user 要求）：指向安装目录的 uninstall.exe
        // （第 7 步才落盘，lnk 先行指向无碍）；一并记入
        // createdShortcuts，卸载/回滚时随清单清除。
        final unLnk = p.join(base, '卸载 AuraDSP.lnk');
        if (await _createShortcut(
          unLnk,
          p.join(o.installDir, 'uninstall.exe'),
          o.installDir,
        )) {
          createdShortcuts.add(unLnk);
        } else {
          warnings.add('卸载快捷方式创建失败');
        }
      }
      if (o.autostart) {
        // INS-2：写前快照旧 Run 值，覆盖安装回滚时写回。
        if (overwrite) {
          try {
            runSnapshot = await registryReadTypedValues(
              kHkeyCurrentUser,
              r'Software\Microsoft\Windows\CurrentVersion\Run',
            );
          } catch (_) {}
        }
        // INS-58：标记按写返回值置位——写失败还置 true，回滚会
        // deleteRunValue 删掉用户此前手动设置的 Run\\AuraDSP。
        autostartWritten = registryWriteValues(
          kHkeyCurrentUser,
          r'Software\Microsoft\Windows\CurrentVersion\Run',
          {'AuraDSP': '"$exe"'},
        );
        if (!autostartWritten) {
          warnings.add('开机自启写入失败（可在应用设置中重新开启）');
        }
      }

      // 7) 卸载器 + 清单 + 注册表
      sink(const ProgressEvent('uninstaller', 'emit', 0.94));
      await copyProtectedSetupUninstaller(
        args.setupExe!,
        p.join(o.installDir, 'uninstall.exe'),
      );
      uninstallerWritten = true;
      // INS-7：覆盖安装先把旧清单原文与注册表旧值读进内存——
      // 清单被 update_policy 归为用户文件、不进备份快照，
      // 不先读下来，回滚时就只剩新清单配旧文件（幽灵安装）。
      if (overwrite && hasOldManifest) {
        try {
          oldManifestText = await File(
            p.join(o.installDir, 'install_manifest.json'),
          ).readAsString();
        } catch (_) {}
      }
      final manifest = InstallManifest(
        version: wizard.version,
        fullVersion: wizard.fullVersion,
        installDir: o.installDir,
        allUsers: o.allUsers,
        components: installedComponents(
          o,
          skipPrivilegedSteps: skipPrivilegedSteps,
        ),
        files: createdFiles,
        shortcuts: createdShortcuts,
        installedAtIso: DateTime.now().toIso8601String(),
        previousFullVersion: plan?.previous?.fullVersion,
        updateMode: plan?.mode.name ?? 'fresh',
      );
      await File(p.join(o.installDir, 'install_manifest.json'))
          .writeAsString(manifest.encode());
      manifestWritten = true;

      sink(const ProgressEvent('registry', 'write', 0.97));
      final skipSystemRegistration = skipPrivilegedSteps && o.allUsers;
      systemRegistrationSkipped = skipSystemRegistration;
      if (skipSystemRegistration) {
        warnings.add('未以管理员运行：已跳过全用户注册表与公共开始菜单更新。');
      } else {
        // INS-2：覆盖安装写注册表前快照旧值，回滚时写回。
        if (overwrite) {
          try {
            uninstallSnapshot = await registryReadTypedValues(
              _hive,
              r'Software\Microsoft\Windows\CurrentVersion\Uninstall\AuraDSP',
            );
            appKeySnapshot = await registryReadTypedValues(
              _hive,
              r'Software\AuraDSP',
            );
          } catch (_) {}
        }
        final regOk = registryWriteValues(
          _hive,
          r'Software\Microsoft\Windows\CurrentVersion\Uninstall\AuraDSP',
          uninstallValues(
            installDir: o.installDir,
            displayVersion: wizard.version,
            estimatedSizeKb: manifest.estimatedSizeKb,
          ),
        );
        final appKeyOk = registryWriteValues(_hive, r'Software\AuraDSP', {
          'InstallDir': o.installDir,
          'Version': wizard.fullVersion,
          if (plan?.previous != null)
            'PreviousVersion': plan!.previous!.fullVersion,
          'UpdateMode': manifest.updateMode,
        });
        if (!regOk) warnings.add('卸载注册表项写入失败（不影响使用与文件卸载）');
        // INS-58：按各自写返回值置位，写失败不撤销用户原有值。
        registryWritten = regOk;
        appKeyWritten = appKeyOk;
      }

      // 8) 升级成功：清理旧版遗留（旧清单有、新清单没有的随包文件），
      //    再删备份快照。这些旧文件都在备份里，若此步抛错仍可回滚恢复。
      if (overwrite && hasOldManifest) {
        final stale = staleUpgradePaths(
          plan!.previous!.manifest,
          createdFiles,
          alsoPresent: skippedFiles.toSet(),
        );
        for (final rel in stale) {
          // 删除守卫（2026-11-08 审计 F2）：上一版清单是磁盘数据，
          // 其相对路径拼安装目录后必须仍在目录内才可删。
          if (!_withinDir(o.installDir, rel)) {
            warnings.add('旧清单含越界路径已跳过: $rel');
            continue;
          }
          final f = File(p.join(o.installDir, rel));
          if (await f.exists()) await f.delete();
        }
      }
      if (backupDir != null) await _deleteBackup(backupDir);
      // 本次改名让位的文件即时收尾：占用多已解除的直接删掉，
      // 仍锁着的交给完成页的退出后清理脚本（leftoverPaths 通道），
      // 不再等下次安装/卸载才扫。
      final leftovers = await _retireAsides(installAsides);
      if (leftovers.isNotEmpty) {
        warnings.add(
          '有 ${leftovers.length} 个被占用的旧文件已改名让位，'
          '将在向导退出后自动清理',
        );
      }
      sink(const ProgressEvent('done', '', 1.0));
      return EngineResult(
        ok: true,
        warnings: warnings,
        leftoverPaths: leftovers,
        degradedReasons: installDegradedReasons(
          skipPrivilegedSteps: skipPrivilegedSteps,
          vaioSkippedNoElevation: vaioSkippedNoElevation,
          systemRegistrationSkipped: systemRegistrationSkipped,
        ),
        rebootRequired: rebootRequired,
      );
    } catch (e) {
      // INS-2/INS-7：先撤销注册类副作用再动文件——ASIO 注销要
      // 加载 DLL、VAIO 卸载要跑随包脚本，都依赖文件还在原地。
      // 撤销失败只记警告，绝不掩盖原始错误。
      final actions = rollbackPlan(
        overwrite: overwrite,
        asioRegistered: asioRegistered,
        vaioInstalled: vaioInstalled,
        autostartWritten: autostartWritten,
        registryWritten: registryWritten,
        manifestWritten: manifestWritten,
        uninstallerWritten: uninstallerWritten,
        runSnapshotAvailable: runSnapshot != null,
        uninstallSnapshotAvailable: uninstallSnapshot != null,
        manifestSnapshotAvailable: oldManifestText != null,
        appKeyWritten: appKeyWritten,
      );
      for (final action in actions) {
        try {
          switch (action) {
            case RollbackAction.unregisterAsio:
              await registerAsioDll(
                asioDllPath(o.installDir),
                register: false,
              );
            case RollbackAction.uninstallVaio:
              final script = p.join(
                o.installDir,
                kDriverManualDirRel,
                'install_vaio.ps1',
              );
              if (await File(script).exists()) {
                await runProcessWithTimeout(systemToolPath('powershell'), [
                  '-NoProfile',
                  '-ExecutionPolicy',
                  'Bypass',
                  '-File',
                  script,
                  '-Action',
                  'uninstall',
                  '-RemoveTestCert',
                ], workingDirectory: p.dirname(script));
              }
            case RollbackAction.deleteRunValue:
              registryDeleteValue(
                kHkeyCurrentUser,
                r'Software\Microsoft\Windows\CurrentVersion\Run',
                'AuraDSP',
              );
            case RollbackAction.restoreRunValue:
              final oldRun = runSnapshot?['AuraDSP'];
              if (oldRun != null) {
                registryWriteValues(
                  kHkeyCurrentUser,
                  r'Software\Microsoft\Windows\CurrentVersion\Run',
                  restoreTypedRegValues({'AuraDSP': oldRun}),
                );
              } else {
                registryDeleteValue(
                  kHkeyCurrentUser,
                  r'Software\Microsoft\Windows\CurrentVersion\Run',
                  'AuraDSP',
                );
              }
            case RollbackAction.deleteUninstallKey:
              registryDeleteTree(
                _hive,
                r'Software\Microsoft\Windows\CurrentVersion\Uninstall\AuraDSP',
              );
            case RollbackAction.deleteAppKey:
              registryDeleteTree(_hive, r'Software\AuraDSP');
            case RollbackAction.restoreUninstallKey:
              // INS-57：带类型快照写回，DWORD/EXPAND_SZ 保持原类型。
              registryWriteValues(
                _hive,
                r'Software\Microsoft\Windows\CurrentVersion\Uninstall\AuraDSP',
                restoreTypedRegValues(uninstallSnapshot!),
              );
            case RollbackAction.restoreAppKey:
              if (appKeySnapshot != null) {
                if (appKeySnapshot.isEmpty) {
                  // 升级自没有 Software\AuraDSP 的旧版本时，快照是**空 map**
                  // 而不是 null。此时「写回空值」什么也不做，会让本次升级
                  // 新建的注册项残留在回滚之后。空快照 = 原键不存在，
                  // 应整树删除。
                  registryDeleteTree(_hive, r'Software\AuraDSP');
                } else {
                  registryWriteValues(
                    _hive,
                    r'Software\AuraDSP',
                    restoreTypedRegValues(appKeySnapshot),
                  );
                }
              }
            case RollbackAction.deleteManifestAndUninstaller:
              await File(
                p.join(o.installDir, 'install_manifest.json'),
              ).delete();
              await File(p.join(o.installDir, 'uninstall.exe')).delete();
            case RollbackAction.restoreManifest:
              await File(
                p.join(o.installDir, 'install_manifest.json'),
              ).writeAsString(oldManifestText!);
          }
        } catch (_) {
          warnings.add('回滚撤销（$action）未完成，可能残留注册信息，请重新运行安装或卸载清理');
        }
      }
      if (overwrite && vaioInstalled) {
        warnings.add('VAIO 驱动可能已更新到新版本：回滚不降级驱动，应用文件恢复旧版后与新驱动仍兼容');
      }
      // 回滚：覆盖升级先恢复旧程序文件，再删本次新增文件；用户数据一律不动。
      if (overwrite && hasOldManifest && backupDir != null) {
        sink(const ProgressEvent('restore', 'rollback'));
        for (final f in createdFiles.reversed) {
          if (isUserPath(f.path)) continue;
          if (!_withinDir(o.installDir, f.path)) continue;
          // 备份失败的文件没有旧版可恢复：删掉只会留成缺失，
          // 保留新版（备份步已记警告）。
          if (backupFailed.contains(f.path)) continue;
          try {
            await File(p.join(o.installDir, f.path)).delete();
          } catch (_) {}
        }
        await _restoreBackup(backupDir, o.installDir);
        await _deleteBackup(backupDir);
      } else if (overwrite) {
        // 无旧清单：无法判断哪些是旧文件，保守保留现状，避免删掉用户安装。
        warnings.add('升级失败但缺少旧安装清单，已保留现有文件，请检查安装目录后重试');
      } else {
        for (final f in createdFiles.reversed) {
          if (!_withinDir(o.installDir, f.path)) continue;
          try {
            await File(p.join(o.installDir, f.path)).delete();
          } catch (_) {}
        }
      }
      for (final s in createdShortcuts) {
        try {
          await File(s).delete();
        } catch (_) {}
      }
      // 文件占用类错误给可行动的人话（2026-11-12 业主实测：错误
      // 页曾直接展示裸 PathAccessException，用户无从下手）。
      final errorText = e is InstallCancelled
          ? (overwrite ? '安装已被取消，已回滚到安装前的状态。' : '安装已被取消，已清除本次写入的文件。')
          : e is FileSystemException
          ? '文件被其他进程占用或无法访问：${e.path ?? ''}\n'
                '请关闭正在播放音频的程序、退出 AuraDSP 后重试。\n'
                '（技术详情：${e.osError?.message ?? e.message}'
                '${e.osError != null ? '，errno ${e.osError!.errorCode}' : ''}）'
          : '$e';
      return EngineResult(
        ok: false,
        error: errorText,
        warnings: warnings,
        leftoverPaths: installAsides,
        degradedReasons: installDegradedReasons(
          skipPrivilegedSteps: skipPrivilegedSteps,
          vaioSkippedNoElevation: vaioSkippedNoElevation,
          systemRegistrationSkipped: systemRegistrationSkipped,
        ),
        rebootRequired: rebootRequired,
      );
    }
  }

  /// 清单相对路径的删除守卫（2026-11-08 审计 F2）：拼根目录后必须
  /// 仍落在根内才允许作删除目标——清单是磁盘上的数据，篡改它不应
  /// 能把删除引到目录之外（与卸载主体的枚举式口径对齐）。
  bool _withinDir(String root, String rel) {
    final r = p.normalize(root);
    return p.isWithin(r, p.normalize(p.join(r, rel)));
  }

  /// APO 清理（资源计划 Stage 0 / §8.1）：卸载/覆盖升级动文件
  /// 之前，把 System APO 从所有端点分离——否则 audiodg 继续按
  /// FX 链加载并锁定安装目录的 AuraApo.dll（卸载后仍附加、更
  /// 新覆盖失败，业主实测）。apo_config uninstall 无 target 时
  /// 卸全部端点、清单清空后自动收 testenv；工具内部含音频服
  /// 务重启。注意：服务重启返回 ≠ audiodg 已解除映射（排空窗
  /// 口），调用方须在本步后接 _ensureApoUnlocked 等锁释放；
  /// 写路径另有短重试 + 改名让位兜底（payload.dart）。分离失
  /// 败按向导既有口径记警告并继续；未提权时 FX 键（HKLM）写
  /// 不动，给手动指引（与 VAIO 步同口径）。
  /// INS-46：提权执行/加载旧安装目录内文件前，按旧清单 sha256
  /// 验真。每用户安装目录同用户可写，未验真即执行等于把 UAC
  /// 同意变成任意代码执行。清单缺失/无条目/摘要不符一律不通过，
  /// 调用方按既有警告降级口径跳过。
  Future<bool> _verifyManifestFile(
    String installDir,
    String relPath,
    List<ManifestFile>? manifestFiles,
    List<String> warnings,
  ) async {
    if (!isSafeManifestRelPath(relPath)) {
      warnings.add('跳过越界路径 $relPath（清单路径不安全）');
      return false;
    }
    final rel = relPath.replaceAll(r'\', '/');
    ManifestFile? entry;
    for (final f in manifestFiles ?? const <ManifestFile>[]) {
      if (f.path.replaceAll(r'\', '/') == rel) entry = f;
    }
    if (entry == null) {
      warnings.add('跳过未验真文件 $rel（旧清单无此条目，拒绝提权执行）');
      return false;
    }
    try {
      final digest =
          await sha256.bind(File(p.join(installDir, rel)).openRead()).single;
      if (digest.toString().toLowerCase() != entry.sha256.toLowerCase()) {
        warnings.add('跳过摘要不符文件 $rel（与旧清单 sha256 不一致，拒绝提权执行）');
        return false;
      }
    } catch (e) {
      warnings.add('跳过无法验真文件 $rel: $e');
      return false;
    }
    return true;
  }

  Future<void> _cleanupApo(
    String installDir, {
    required bool elevated,
    required List<String> warnings,
    List<ManifestFile>? manifestFiles,
  }) async {
    final tool = p.join(installDir, kDriverManualDirRel, 'apo_config.exe');
    if (!await File(tool).exists()) return;
    if (elevated &&
        !await _verifyManifestFile(
          installDir,
          '$kDriverManualDirRel/apo_config.exe',
          manifestFiles,
          warnings,
        )) {
      warnings.add('System APO 未分离（apo_config.exe 未通过清单验真）');
      return;
    }
    if (!elevated) {
      warnings.add(
        '未以管理员运行：System APO 未分离。'
        '请先在 AuraDSP 设置中点「一键卸载」分离 APO，'
        '或以管理员重新运行本向导；已附加端点会继续占用 AuraApo.dll',
      );
      return;
    }
    try {
      // INS-56：Process.run().timeout 只放弃等待不杀子进程，超时
      // 孤儿与后续步骤竞态；对齐 runProcessWithTimeout 杀进程树，
      // 超时以 exitCode -1 + stderr detail 返回。
      final r = await runProcessWithTimeout(
        tool,
        const ['uninstall', '--yes', '--json'],
        timeout: const Duration(minutes: 2),
      );
      if (r.exitCode != 0) {
        final out = r.stdout.toString().trim();
        final tail = out.length > 200 ? out.substring(out.length - 200) : out;
        warnings.add(
          'System APO 分离返回 ${r.exitCode}'
          '${tail.isEmpty ? '' : '：$tail'}'
          '（可手动以管理员运行 driver\\apo_config.exe uninstall --yes）',
        );
      }
    } catch (e) {
      warnings.add('System APO 分离失败: $e');
    }
  }

  /// 等待 APO 相关 DLL 从 audiodg 镜像映射中释放（2026-11-12
  /// 业主实测补强）：_cleanupApo 的分离会重启音频服务，但服务
  /// 重启返回 ≠ audiodg 已解除映射——有音频流在播时排空更慢，
  /// 紧接着的备份/覆盖写入会撞 errno 32 整单失败。此处先轮询
  /// 等锁释放；仍不释放且已提权则显式重启一次音频服务再等；
  /// 最终仍锁也只记警告——写路径有改名让位兜底（payload.dart）。
  Future<void> _ensureApoUnlocked(
    String installDir, {
    required bool elevated,
    required List<String> warnings,
  }) async {
    final candidates = <String>[
      p.join(installDir, kDriverManualDirRel, 'AuraApo.dll'),
      p.join(installDir, kDriverManualDirRel, 'auradsp_engine_apo.dll'),
    ];
    Future<bool> anyLocked() async {
      for (final path in candidates) {
        if (!await probeFileWritable(path)) return true;
      }
      return false;
    }

    Future<bool> waitUnlocked(Duration budget) async {
      final deadline = DateTime.now().add(budget);
      while (DateTime.now().isBefore(deadline)) {
        if (!await anyLocked()) return true;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      return !await anyLocked();
    }

    if (!await anyLocked()) return;
    if (await waitUnlocked(const Duration(seconds: 8))) return;
    if (elevated && await _restartAudioService()) {
      if (await waitUnlocked(const Duration(seconds: 8))) return;
    }
    warnings.add(
      'AuraApo.dll 仍被音频服务占用：写入时将自动改名'
      '让位旧文件，新版可正常安装（让位文件下次安装/卸载时清理）',
    );
  }

  /// 重启 Windows 音频服务（audiodg 随之回收，镜像锁释放）。
  /// 全程尽力而为：任一步失败返回 false，不阻塞安装。
  Future<bool> _restartAudioService() async {
    try {
      // INS-56：同上，超时必须杀子进程——sc stop 孤儿迟到完成
      // 甚至能把已 start 的 Audiosrv 再停掉。
      await runProcessWithTimeout(
        systemToolPath('sc'),
        const ['stop', 'Audiosrv'],
        timeout: const Duration(seconds: 30),
      );
      for (var i = 0; i < 30; i++) {
        final q = await runProcessWithTimeout(
          systemToolPath('sc'),
          const ['query', 'Audiosrv'],
          timeout: const Duration(seconds: 10),
        );
        if (q.stdout.toString().contains('STOPPED')) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      final r = await runProcessWithTimeout(
        systemToolPath('sc'),
        const ['start', 'Audiosrv'],
        timeout: const Duration(seconds: 30),
      );
      return r.exitCode == 0 || r.exitCode == 1056; // 已在运行
    } catch (_) {
      return false;
    }
  }

  /// 扫除上次改名让位遗留的 `.aside-*` 文件（此时多已解锁）。
  Future<void> _sweepAsideFiles(
    String installDir, {
    List<String>? failed,
  }) async {
    final driverDir = Directory(p.join(installDir, kDriverManualDirRel));
    if (!await driverDir.exists()) return;
    await for (final e in driverDir.list()) {
      if (e is! File || !e.path.contains('.aside-')) continue;
      try {
        await e.delete();
      } catch (_) {
        failed?.add(p.relative(e.path, from: installDir));
      }
    }
  }

  /// 即时删除改名让位文件，返回仍删不掉（多半仍被占用）的清单。
  Future<List<String>> _retireAsides(List<String> asides) async {
    final survivors = <String>[];
    for (final path in asides) {
      try {
        await File(path).delete();
      } catch (_) {
        survivors.add(path);
      }
    }
    return survivors;
  }

  /// 拷贝单个文件，对占用错误短重试（备份步用：源 DLL 在
  /// audiodg 排空期可能短暂不可读）。最终失败抛回调用方。
  Future<void> _copyWithRetry(File src, File dst) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await src.copy(dst.path);
        return;
      } on FileSystemException {
        if (attempt == 2) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  Future<void> _restoreBackup(String backupDir, String installDir) async {
    final dir = Directory(backupDir);
    if (!await dir.exists()) return;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final rel = p.relative(e.path, from: backupDir);
      final dst = File(p.join(installDir, rel));
      // INS-62：恢复目标父链含 junction 时不跟随写入目录外。
      if (linkComponentInChain(installDir, dst.path) != null) continue;
      await dst.parent.create(recursive: true);
      if (linkComponentInChain(installDir, dst.path) != null) continue;
      await e.copy(dst.path);
    }
  }

  Future<void> _deleteBackup(String backupDir) async {
    try {
      final d = Directory(backupDir);
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
  }

  /// 完成页「创建桌面快捷方式」：安装结束后仍可补建或取消（幂等）。
  Future<bool> setDesktopShortcut(
    String installDir, {
    required bool create,
  }) async {
    final lnk = p.join(env('USERPROFILE'), 'Desktop', 'AuraDSP.lnk');
    if (create) {
      return _createShortcut(
        lnk,
        p.join(installDir, 'auradsp_app.exe'),
        installDir,
      );
    }
    try {
      final f = File(lnk);
      if (await f.exists()) await f.delete();
    } catch (_) {
      return false;
    }
    return true;
  }

  Future<bool> _createShortcut(
    String lnk,
    String target,
    String workDir,
  ) async {
    const script = r'''
$w = New-Object -ComObject WScript.Shell
$s = $w.CreateShortcut($env:AURA_LNK)
$s.TargetPath = $env:AURA_TARGET
$s.WorkingDirectory = $env:AURA_WORKDIR
$s.IconLocation = $env:AURA_TARGET + ',0'
$s.Description = 'AuraDSP'
$s.Save()
''';
    final r = await Process.run(
      systemToolPath('powershell'),
      ['-NoProfile', '-Command', script],
      environment: {
        'AURA_LNK': lnk,
        'AURA_TARGET': target,
        'AURA_WORKDIR': workDir,
      },
    );
    return r.exitCode == 0 && File(lnk).existsSync();
  }

  // ------------------------------------------------------------------
  // 卸载流
  // ------------------------------------------------------------------

  /// 卸载第 6 步的枚举与逐项删除（可单测；INS-61）。
  ///
  /// 只做不跟随的枚举：符号链接与 junction 在 `Directory.list` 里既不是
  /// [File] 也不是 [Directory]，而是 [Link]。此前枚举只收 File、
  /// [pruneEmptyDirs] 只收 Directory，链接实体永不删除，所在目录因非空
  /// 删不掉，安装根目录静默残留。链接只删链接本身（[Link.delete] 不触碰
  /// 目标），并走与文件相同的分类：清单内的总是删，清单外的在 keepData
  /// 时按用户数据保留；INS-3 的 driver/ 整目录保留同样覆盖链接。
  /// 返回删不掉的实体，由调用方换算相对路径并入 failed / leftovers。
  static Future<List<FileSystemEntity>> deleteUninstallEntries(
    String installDir, {
    required Set<String> programPaths,
    required bool keepData,
    required bool vaioManualRemedyPending,
    required List<String> keptPaths,
  }) async {
    final entries = <FileSystemEntity>[];
    try {
      await for (final e in Directory(installDir).list(
          recursive: true, followLinks: false)) {
        if (e is File || e is Link) entries.add(e);
      }
    } catch (_) {}
    final undeletable = <FileSystemEntity>[];
    for (final e in entries) {
      final rel = p
          .relative(e.path, from: installDir)
          .replaceAll(r'\', '/');
      // INS-3：VAIO 待手动清理时 driver/ 整目录保留。
      if (shouldPreserveOnUninstall(
        rel,
        vaioManualRemedyPending: vaioManualRemedyPending,
      )) {
        keptPaths.add(e.path);
        continue;
      }
      final action = classifyUninstallPath(rel, programPaths, keepData);
      if (action == UninstallAction.keepUserData) continue;
      var deleted = false;
      for (var attempt = 0; attempt < 4 && !deleted; attempt++) {
        try {
          await e.delete();
          deleted = true;
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
      }
      if (!deleted) undeletable.add(e);
    }
    return undeletable;
  }

  Future<EngineResult> uninstall(
    InstallManifest manifest, {
    required bool keepData,
    required ProgressSink sink,
  }) async {
    final warnings = <String>[];
    final keptPaths = <String>[];
    final failed = <String>[];
    final leftovers = <String>[];
    // INS-10：降级结构化标记的判定输入（声明在 try 外，
    // 失败返回也要带上已知的降级原因）。
    var vaioManualRemedyPending = false;
    var hklmLeftoversPossible = false;
    var rebootRequired = false;
    try {
      sink(const ProgressEvent('guard', 'check', 0.02));
      await closeGuardedProcesses(installDir: manifest.installDir);
      final elevated = isElevated();
      hklmLeftoversPossible = manifest.allUsers && !elevated;

      // 1) APO：先分离 System APO（全端点），否则 audiodg 按 FX
      //    链继续加载并锁定 AuraApo.dll，文件步必留残留且端点
      //    保持附加（资源计划 Stage 0 / §8.1 定罪：此前向导全
      //    程无 apo 处理，卸载后 APO 仍附加、更新覆盖写失败）。
      sink(const ProgressEvent('apo', 'detach', 0.10));
      await _cleanupApo(
        manifest.installDir,
        elevated: elevated,
        warnings: warnings,
        manifestFiles: manifest.files,
      );
      // 1.1) 等 audiodg 解除映射再删文件，并扫除历史让位文件
      //      （删不掉的进 failed，走退出后清理脚本既有通道）。
      await _ensureApoUnlocked(
        manifest.installDir,
        elevated: elevated,
        warnings: warnings,
      );
      await _sweepAsideFiles(manifest.installDir, failed: failed);

      // 2) ASIO：只要 DLL 在就反注册（含用户事后手动注册的情况），幂等。
      sink(const ProgressEvent('asio', 'unregister', 0.20));
      final dll = asioDllPath(manifest.installDir);
      final dllRel = p
          .relative(dll, from: manifest.installDir)
          .replaceAll(r'\', '/');
      if (await File(dll).exists() &&
          await _verifyManifestFile(
            manifest.installDir,
            dllRel,
            manifest.files,
            warnings,
          )) {
        try {
          final rc = await registerAsioDll(dll, register: false);
          if (rc != 0) {
            warnings.add(
              'ASIO 反注册返回 $rc（可手动运行 driver\\register_asio.ps1 -Unregister）',
            );
          }
        } catch (e) {
          warnings.add('ASIO 反注册失败: $e');
        }
      }

      // 3) VAIO：卸设备节点 + DriverStore 包 + 测试证书；先于删文件，
      //    否则已加载的 .sys 会占用导致删除失败。
      // INS-3：未提权跳过清理时，第 6 步必须保留整个 driver/——
      // 否则下面指引用户去跑的脚本会被本次卸载自己删掉。
      final driverDir = p.join(manifest.installDir, kDriverManualDirRel);
      final script = p.join(driverDir, 'install_vaio.ps1');
      if (await File(script).exists()) {
        sink(const ProgressEvent('driver', 'uninstall', 0.32));
        if (!elevated) {
          vaioManualRemedyPending = true;
          warnings.add(
            '未以管理员运行：VAIO 驱动、设备节点与测试证书未清理。'
            '请手动以管理员执行 $script -Action uninstall -RemoveTestCert'
            '（driver 目录已保留，执行后可自行删除）',
          );
        } else if (!await _verifyManifestFile(
          manifest.installDir,
          '$kDriverManualDirRel/install_vaio.ps1',
          manifest.files,
          warnings,
        )) {
          vaioManualRemedyPending = true;
          warnings.add(
            'VAIO 驱动卸载脚本未通过清单验真，已跳过提权执行（driver 目录已保留）',
          );
        } else {
          // INS-50/56：系统 PowerShell 绝对路径 + 超时杀进程树。
          final r = await runProcessWithTimeout(
            systemToolPath('powershell'),
            [
              '-NoProfile',
              '-ExecutionPolicy',
              'Bypass',
              '-File',
              script,
              '-Action',
              'uninstall',
              '-RemoveTestCert',
            ],
            workingDirectory: driverDir,
            timeout: const Duration(minutes: 3),
          );
          if (r.exitCode == kDriverRebootRequired) {
            rebootRequired = true;
            warnings.add('VAIO 驱动卸载需重启后完全生效');
          } else if (r.exitCode != 0) {
            warnings.add(
              'VAIO 驱动卸载返回 ${r.exitCode}，'
              '详见 %TEMP%\\auradsp-vaio-install.log',
            );
          }
        }
      }

      // 4) 快捷方式：清单 + 常见落点幂等补删，再回收空程序组目录。
      sink(const ProgressEvent('cleanup', 'shortcuts', 0.45));
      final linkDirs = <String>[];
      for (final key in const ['USERPROFILE', 'ProgramData', 'APPDATA']) {
        final v = env(key);
        if (v.isNotEmpty) linkDirs.add(v);
      }
      final links = <String>{...manifest.shortcuts};
      final groupBases = <String>[];
      for (final v in linkDirs) {
        links.add(p.join(v, 'Desktop', 'AuraDSP.lnk'));
        final g = p.join(
          v,
          r'Microsoft\Windows\Start Menu\Programs',
          'AuraDSP',
        );
        groupBases.add(g);
        links.add(p.join(g, 'AuraDSP.lnk'));
      }
      // 清单里的快捷方式是绝对路径（审计 F2）：只删落在已知根
      // （用户/公共配置目录、安装目录）之内的，清单外的路径永不
      // 成为删除目标；本函数自拼的常见落点天然在根内。
      final linkRoots = <String>[
        ...linkDirs,
        manifest.installDir,
      ].map(p.normalize).toList();
      for (final s in links) {
        if (!linkRoots.any((r) => p.isWithin(r, p.normalize(s)))) continue;
        try {
          final f = File(s);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
      for (final g in groupBases) {
        try {
          final d = Directory(g);
          if (await d.exists()) await d.delete();
        } catch (_) {}
      }

      // 5) 注册表：两个 hive 都清（避免 allUsers 判定漂移），Run 自启两处都删。
      // INS-14-2：删除返回值必须看——不存在已在 win32 层算成功，
      // 返回 false 即真失败（多为未提权写不动 HKLM）；此前静默
      // 吞掉，残留只能靠用户偶然发现。
      sink(const ProgressEvent('registry', 'clean', 0.55));
      var registryCleanFailed = false;
      for (final hive in const [kHkeyCurrentUser, kHkeyLocalMachine]) {
        if (!registryDeleteTree(
          hive,
          r'Software\Microsoft\Windows\CurrentVersion\Uninstall\AuraDSP',
        )) {
          registryCleanFailed = true;
        }
        if (!registryDeleteTree(hive, r'Software\AuraDSP')) {
          registryCleanFailed = true;
        }
        if (!registryDeleteValue(
          hive,
          r'Software\Microsoft\Windows\CurrentVersion\Run',
          'AuraDSP',
        )) {
          registryCleanFailed = true;
        }
      }
      if (registryCleanFailed) {
        warnings.add('部分注册表项删除失败（可能残留卸载/自启记录），'
            '建议以管理员重新运行卸载');
      }
      if (manifest.allUsers && !elevated) {
        warnings.add(
          '未提权：HKLM 下的卸载注册表项可能未清除，'
          '建议以管理员重新运行卸载',
        );
      }

      // 6) 文件：按清单分类逐文件删除，不再整目录 delete(recursive)。
      //    清单内 = 随包程序文件（删）；清单外 = 用户数据（keepData 时保留）。
      sink(const ProgressEvent('cleanup', 'files', 0.65));
      // 删文件前再清一次守卫进程：安装后扫描插件可能拉起 plugin_host_x64，
      // 且在首轮守卫之后仍可能被重新拉起；按镜像名强杀兜底。
      await closeGuardedProcesses(installDir: manifest.installDir);
      final programPaths = manifest.files.map((f) => f.path).toSet();
      final dir = Directory(manifest.installDir);
      if (await dir.exists()) {
        for (final e in await deleteUninstallEntries(
          manifest.installDir,
          programPaths: programPaths,
          keepData: keepData,
          vaioManualRemedyPending: vaioManualRemedyPending,
          keptPaths: keptPaths,
        )) {
          failed.add(
            p
                .relative(e.path, from: manifest.installDir)
                .replaceAll(r'\', '/'),
          );
          leftovers.add(e.path); // 退出后由隐藏清理脚本重试
        }
        await pruneEmptyDirs(manifest.installDir);
      }
      if (keepData && await dir.exists()) keptPaths.add(manifest.installDir);

      // 7) 用户数据根（%APPDATA%\AuraDSP / %LOCALAPPDATA%\AuraDSP）。
      final dataRoots = <String>{};
      for (final key in const ['APPDATA', 'LOCALAPPDATA']) {
        final v = env(key);
        if (v.isNotEmpty) dataRoots.add(p.join(v, 'AuraDSP'));
      }
      if (!keepData) {
        for (final d in dataRoots) {
          try {
            final target = Directory(d);
            if (await target.exists()) await target.delete(recursive: true);
          } catch (_) {
            failed.add(d);
            leftovers.add(d);
          }
        }
      } else {
        for (final d in dataRoots) {
          if (await Directory(d).exists()) keptPaths.add(d);
        }
      }

      // 8) 临时日志
      try {
        final t = env('TEMP');
        if (t.isNotEmpty) {
          final log = File(p.join(t, 'auradsp-vaio-install.log'));
          if (await log.exists()) await log.delete();
        }
      } catch (_) {}

      if (failed.isNotEmpty) {
        warnings.add(
          '有 ${failed.length} 个文件被其他进程占用，'
          '已安排在向导退出后自动清理：'
          '${failed.take(3).join('、')}${failed.length > 3 ? ' …' : ''}',
        );
      }
      sink(const ProgressEvent('done', '', 1.0));
      return EngineResult(
        ok: true,
        warnings: warnings,
        keptPaths: keptPaths,
        leftoverPaths: leftovers,
        degradedReasons: uninstallDegradedReasons(
          vaioManualRemedyPending: vaioManualRemedyPending,
          hklmLeftoversPossible: hklmLeftoversPossible,
        ),
        rebootRequired: rebootRequired,
      );
    } catch (e) {
      return EngineResult(
        ok: false,
        error: '$e',
        warnings: warnings,
        keptPaths: keptPaths,
        leftoverPaths: leftovers,
        degradedReasons: uninstallDegradedReasons(
          vaioManualRemedyPending: vaioManualRemedyPending,
          hklmLeftoversPossible: hklmLeftoversPossible,
        ),
        rebootRequired: rebootRequired,
      );
    }
  }

  /// 自底向上回收空目录；仍有用户数据的目录删除会失败并被忽略（保留）。
  /// 链接实体不在这里处理：该删的已由 [deleteUninstallEntries] 删掉，
  /// 被保留的链接（INS-3 / 用户数据）会让所在目录保持非空而一并留下。
  /// 静态公开只为单测能跑真实回收逻辑（INS-61），不依赖实例状态。
  static Future<void> pruneEmptyDirs(String root) async {
    final dirs = <Directory>[];
    try {
      await for (final e in Directory(
        root,
      ).list(recursive: true, followLinks: false)) {
        if (e is Directory) dirs.add(e);
      }
    } catch (_) {
      return;
    }
    dirs.sort((a, b) => b.path.length.compareTo(a.path.length));
    for (final d in dirs) {
      try {
        await d.delete();
      } catch (_) {}
    }
    try {
      await Directory(root).delete();
    } catch (_) {}
  }
}
