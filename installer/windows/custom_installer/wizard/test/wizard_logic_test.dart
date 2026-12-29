import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:auradsp_setup/src/args.dart';
import 'package:auradsp_setup/src/engine/cleanup_policy.dart';
import 'package:auradsp_setup/src/engine/install_engine.dart';
import 'package:auradsp_setup/src/engine/models.dart';
import 'package:auradsp_setup/src/engine/payload.dart';
import 'package:auradsp_setup/src/engine/update_policy.dart';
import 'package:auradsp_setup/src/engine/win32.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

List<ManifestFile> trustedPayload(Iterable<MapEntry<String, String>> entries) =>
    entries
        .map(
          (entry) => ManifestFile(
            path: entry.key.substring('payload/'.length),
            size: entry.value.codeUnits.length,
            sha256: sha256.convert(entry.value.codeUnits).toString(),
          ),
        )
        .toList();

class _FakeTargetInspector implements InstallTargetInspector {
  final List<String> operations = [];
  FileSystemException? listError;
  FileSystemException? readError;
  FileSystemException? writeError;
  FileSystemException? deleteError;

  @override
  Future<void> createDirectory(String path) async {
    operations.add('create:$path');
  }

  @override
  Future<File> createProbe(String path) async {
    operations.add('probe:$path');
    return File('$path\\.auradsp-write-probe-test');
  }

  @override
  Future<List<FileSystemEntity>> listDirectory(String path) async {
    operations.add('list:$path');
    if (listError != null) throw listError!;
    return const [];
  }

  @override
  Future<String?> readManifest(File file) async {
    operations.add('read:${file.path}');
    if (readError != null) throw readError!;
    return null;
  }

  @override
  Future<void> writeProbe(File file) async {
    operations.add('write:${file.path}');
    if (writeError != null) throw writeError!;
  }

  @override
  Future<void> deleteProbe(File file) async {
    operations.add('delete:${file.path}');
    if (deleteError != null) throw deleteError!;
  }

  @override
  Future<void> probeExistingWritable(File file) async {
    operations.add('writable:${file.path}');
  }
}

void main() {
  group('InstallOptions resume 序列化（INS-6）', () {
    test('fromJson 缺组件字段必须抛错，不得默认 opt-in 驱动组件', () {
      expect(
        () => InstallOptions.fromJson({'installDir': r'C:\AuraDSP'}),
        throwsFormatException,
      );
    });

    test('fromJson 缺版本字段必须抛错', () {
      final full = InstallOptions(installDir: r'C:\AuraDSP').toJson()
        ..remove('version');
      expect(() => InstallOptions.fromJson(full), throwsFormatException);
    });

    test('toJson/fromJson 往返保真', () {
      final src = InstallOptions(
        installDir: r'D:\Apps\AuraDSP',
        allUsers: true,
        asio: false,
        vaio: false,
        ddcPresets: false,
        desktopShortcut: false,
        startMenuShortcut: false,
        autostart: true,
        closeRunningApps: true,
      );
      final back = InstallOptions.fromJson(src.toJson());
      expect(back.installDir, src.installDir);
      expect(back.allUsers, src.allUsers);
      expect(back.asio, src.asio);
      expect(back.vaio, src.vaio);
      expect(back.ddcPresets, src.ddcPresets);
      expect(back.desktopShortcut, src.desktopShortcut);
      expect(back.startMenuShortcut, src.startMenuShortcut);
      expect(back.autostart, src.autostart);
      expect(back.closeRunningApps, src.closeRunningApps);
    });
  });

  group('回滚撤销计划（INS-2/INS-7）', () {
    test('全新安装失败：注册类副作用全撤销 + 清单/卸载器删除', () {
      final plan = InstallEngine.rollbackPlan(
        overwrite: false,
        asioRegistered: true,
        vaioInstalled: true,
        autostartWritten: true,
        registryWritten: true,
        manifestWritten: true,
        runSnapshotAvailable: false,
        uninstallSnapshotAvailable: false,
        manifestSnapshotAvailable: false,
      );
      expect(plan, [
        RollbackAction.unregisterAsio,
        RollbackAction.uninstallVaio,
        RollbackAction.deleteRunValue,
        RollbackAction.deleteUninstallKey,
        RollbackAction.deleteManifestAndUninstaller,
      ]);
    });

    test('覆盖安装失败：注册项写回快照、清单恢复旧文，ASIO/VAIO 不动', () {
      final plan = InstallEngine.rollbackPlan(
        overwrite: true,
        asioRegistered: true,
        vaioInstalled: true,
        autostartWritten: true,
        registryWritten: true,
        manifestWritten: true,
        runSnapshotAvailable: true,
        uninstallSnapshotAvailable: true,
        manifestSnapshotAvailable: true,
      );
      expect(plan, [
        RollbackAction.restoreRunValue,
        RollbackAction.restoreUninstallKey,
        RollbackAction.restoreManifest,
      ]);
    });

    test('覆盖安装无快照时不臆测恢复（保留新值，不删键）', () {
      final plan = InstallEngine.rollbackPlan(
        overwrite: true,
        asioRegistered: false,
        vaioInstalled: false,
        autostartWritten: true,
        registryWritten: true,
        manifestWritten: true,
        runSnapshotAvailable: false,
        uninstallSnapshotAvailable: false,
        manifestSnapshotAvailable: false,
      );
      expect(plan, isEmpty);
    });

    test('未发生的副作用不进计划', () {
      final plan = InstallEngine.rollbackPlan(
        overwrite: false,
        asioRegistered: false,
        vaioInstalled: false,
        autostartWritten: false,
        registryWritten: false,
        manifestWritten: false,
        runSnapshotAvailable: false,
        uninstallSnapshotAvailable: false,
        manifestSnapshotAvailable: false,
      );
      expect(plan, isEmpty);
    });
  });

  group('降级卸载保留驱动目录（INS-3）', () {
    test('VAIO 待手动清理时 driver/ 整目录保留', () {
      expect(
        InstallEngine.shouldPreserveOnUninstall(
          'driver/install_vaio.ps1',
          vaioManualRemedyPending: true,
        ),
        isTrue,
      );
      expect(
        InstallEngine.shouldPreserveOnUninstall(
          'driver/auravaio.sys',
          vaioManualRemedyPending: true,
        ),
        isTrue,
      );
      expect(
        InstallEngine.shouldPreserveOnUninstall(
          'auradsp_app.exe',
          vaioManualRemedyPending: true,
        ),
        isFalse,
      );
    });

    test('无待清理事项时不保留', () {
      expect(
        InstallEngine.shouldPreserveOnUninstall(
          'driver/install_vaio.ps1',
          vaioManualRemedyPending: false,
        ),
        isFalse,
      );
    });
  });

  group('降级结构化标记（INS-10）', () {
    test('install 降级原因码', () {
      expect(
        InstallEngine.installDegradedReasons(
          skipPrivilegedSteps: true,
          vaioSkippedNoElevation: false,
          systemRegistrationSkipped: false,
        ),
        ['privileged-steps-skipped'],
      );
      expect(
        InstallEngine.installDegradedReasons(
          skipPrivilegedSteps: false,
          vaioSkippedNoElevation: true,
          systemRegistrationSkipped: true,
        ),
        ['vaio-skipped-no-elevation', 'system-registration-skipped'],
      );
      expect(
        InstallEngine.installDegradedReasons(
          skipPrivilegedSteps: false,
          vaioSkippedNoElevation: false,
          systemRegistrationSkipped: false,
        ),
        isEmpty,
      );
    });

    test('uninstall 降级原因码', () {
      expect(
        InstallEngine.uninstallDegradedReasons(
          vaioManualRemedyPending: true,
          hklmLeftoversPossible: true,
        ),
        ['vaio-manual-remedy-pending', 'hklm-leftovers-possible'],
      );
      expect(
        InstallEngine.uninstallDegradedReasons(
          vaioManualRemedyPending: false,
          hklmLeftoversPossible: false,
        ),
        isEmpty,
      );
    });

    test('EngineResult.degraded 由原因码派生', () {
      expect(const EngineResult(ok: true).degraded, isFalse);
      expect(
        const EngineResult(
          ok: true,
          degradedReasons: ['vaio-manual-remedy-pending'],
        ).degraded,
        isTrue,
      );
    });

    test('exitCodeForResult 退出码契约（INS-51）', () {
      expect(exitCodeForResult(null), kExitFailure);
      expect(exitCodeForResult(const EngineResult(ok: false)), kExitFailure);
      expect(exitCodeForResult(const EngineResult(ok: true)), kExitSuccess);
      expect(
        exitCodeForResult(
          const EngineResult(ok: true, degradedReasons: ['x']),
        ),
        kExitDegraded,
      );
      expect(
        exitCodeForResult(const EngineResult(ok: true, rebootRequired: true)),
        kExitRebootRequired,
      );
      // 优先级：需重启 > 降级；失败 > 需重启。
      expect(
        exitCodeForResult(
          const EngineResult(
            ok: true,
            rebootRequired: true,
            degradedReasons: ['x'],
          ),
        ),
        kExitRebootRequired,
      );
      expect(
        exitCodeForResult(
          const EngineResult(ok: false, rebootRequired: true),
        ),
        kExitFailure,
      );
    });
  });

  group('SetupArgs.parse', () {
    test('引导壳标准参数', () {
      final a = SetupArgs.parse([
        '--setup-exe',
        r'C:\dl\AuraDSP-Setup-x64-v0.1.0.exe',
        '--payload-off',
        '123456',
        '--payload-len',
        '7890',
        '--session-dir',
        r'C:\Temp\AuraDSP-Setup\ab12-34',
      ]);
      expect(a.mode, SetupMode.install);
      expect(a.hasPayload, isTrue);
      expect(a.payloadOff, 123456);
      expect(a.payloadLen, 7890);
      expect(a.silent, isFalse);
    });

    test('卸载模式与静默', () {
      final a = SetupArgs.parse(['--mode', 'uninstall', '/silent']);
      expect(a.mode, SetupMode.uninstall);
      expect(a.silent, isTrue);
      final b = SetupArgs.parse(['--uninstall']);
      expect(b.mode, SetupMode.uninstall);

      final c = SetupArgs.parse([
        '--auto-uninstall',
        '--uninstall-dir',
        r'C:\Program Files\AuraDSP',
      ]);
      expect(c.mode, SetupMode.uninstall);
      expect(c.autoUninstall, isTrue);
      expect(c.uninstallDir, r'C:\Program Files\AuraDSP');

      final d = SetupArgs.parse([
        '--mode',
        'uninstall',
        '--uninstall-dir',
        r'D:\AuraDSP',
      ]);
      expect(d.mode, SetupMode.uninstall);
      expect(d.uninstallDir, r'D:\AuraDSP');
    });

    test('冲突组合：卸载结论单调，任一卸载信号出现即卸载（L-15）', () {
      // 引导壳按精确 token 判卸载后会无条件补一对 `--mode uninstall`
      // （已有则不重复）；向导侧对卸载必须是单调的，两侧才不会分脑。
      for (final argv in <List<String>>[
        ['--uninstall', '--mode', 'install'],
        ['--mode', 'install', '--uninstall'],
        ['--auto-uninstall', '--mode', 'install'],
        ['--mode', 'uninstall', '--mode', 'install'],
        ['--mode', 'install', '--mode', 'uninstall'],
        ['--uninstall', '--mode', 'uninstall'],
      ]) {
        expect(SetupArgs.parse(argv).mode, SetupMode.uninstall, reason: '$argv');
      }
    });

    test('--mode 后紧跟别的开关：不当成值吞掉（L-15）', () {
      // 旧解析无条件 i++：--uninstall 被当成 --mode 的值一并跳过，判成安装。
      expect(SetupArgs.parse(['--mode', '--uninstall']).mode, SetupMode.uninstall);
      expect(SetupArgs.parse(['--mode', '--silent']).silent, isTrue);
      expect(
        SetupArgs.parse(['--mode', '--uninstall', '--silent']).silent,
        isTrue,
      );
      // 没有值、也没有其它卸载信号：保持默认安装，不臆测。
      expect(SetupArgs.parse(['--mode', '--silent']).mode, SetupMode.install);
      expect(SetupArgs.parse(['--mode']).mode, SetupMode.install);
    });

    test('悬空值选项不吞开关（RV22-INS-01/04）', () {
      // --setup-exe 无值时不得把 --mode 当值吞掉（引导壳补对在前亦然）。
      expect(
        SetupArgs.parse(['--silent', '--setup-exe', '--mode', 'uninstall']).mode,
        SetupMode.uninstall,
      );
      expect(
        SetupArgs.parse(['--session-dir', '--silent']).silent,
        isTrue,
      );
      expect(
        SetupArgs.parse(['--payload-off', '--uninstall']).mode,
        SetupMode.uninstall,
      );
      // /silent 不得被当成 --mode 的值消费。
      final a = SetupArgs.parse(['--mode', '/silent']);
      expect(a.silent, isTrue);
      expect(a.mode, SetupMode.install);
    });

    test('全部值选项悬空都不吞开关（RV22-INS-06）', () {
      const valueOptions = [
        '--setup-exe',
        '--payload-off',
        '--payload-len',
        '--payload-sha256',
        '--session-dir',
        '--protected-session',
        '--resume-options',
        '--uninstall-dir',
      ];
      for (final opt in valueOptions) {
        expect(
          SetupArgs.parse([opt, '--silent']).silent,
          isTrue,
          reason: '$opt 不得吞 --silent',
        );
        expect(
          SetupArgs.parse([opt, '--mode', 'uninstall']).mode,
          SetupMode.uninstall,
          reason: '$opt 不得吞 --mode',
        );
        expect(
          SetupArgs.parse([opt, '/S']).silent,
          isTrue,
          reason: '$opt 不得把 /S 当值',
        );
      }
    });

    test('缺参数不崩', () {
      final a = SetupArgs.parse([]);
      expect(a.hasPayload, isFalse);
    });

    test('silentLike 只认显式静默，不把提权续跑当静默（INS-51 修订）', () {
      expect(SetupArgs.parse([]).silentLike, isFalse);
      expect(SetupArgs.parse(['--silent']).silentLike, isTrue);
      expect(SetupArgs.parse(['/silent']).silentLike, isTrue);
      expect(SetupArgs.parse(['/S']).silentLike, isTrue);
      expect(SetupArgs.parse(['--auto-start']).silentLike, isFalse);
      expect(SetupArgs.parse(['--auto-uninstall']).silentLike, isFalse);
      expect(
        SetupArgs.parse(['--auto-start', '--silent']).silentLike,
        isTrue,
      );
      expect(
        SetupArgs.parse(['--auto-uninstall', '--silent']).silentLike,
        isTrue,
      );
    });
  });

  group('normalizeInstallDir（末段自动补 AuraDSP）', () {
    test('普通目录自动补、已有尾段保持不变', () {
      expect(
        normalizeInstallDir(r'D:\Games', r'C:\AuraDSP'),
        r'D:\Games\AuraDSP',
      );
      expect(
        normalizeInstallDir(r'D:\Apps\AuraDSP', r'C:\AuraDSP'),
        r'D:\Apps\AuraDSP',
      );
      expect(
        normalizeInstallDir(r'D:\Apps\auradsp', r'C:\AuraDSP'),
        r'D:\Apps\auradsp',
      );
    });

    test('空串 / 盘符根 / 尾部斜杠 / 正斜杠 / UNC', () {
      expect(normalizeInstallDir('', r'C:\AuraDSP'), r'C:\AuraDSP');
      expect(normalizeInstallDir('   ', ''), r'C:\AuraDSP');
      expect(normalizeInstallDir('D:', r'C:\AuraDSP'), r'D:\AuraDSP');
      expect(normalizeInstallDir('D:\\', r'C:\AuraDSP'), r'D:\AuraDSP');
      expect(
        normalizeInstallDir(r'D:\Games\\\', r'C:\AuraDSP'),
        r'D:\Games\AuraDSP',
      );
      expect(
        normalizeInstallDir('D:/Games/AuraDSP/', r'C:\AuraDSP'),
        r'D:\Games\AuraDSP',
      );
      expect(
        normalizeInstallDir(r'\\server\share', r'C:\AuraDSP'),
        r'\\server\share\AuraDSP',
      );
    });
  });

  group('提权清单守卫 (INS-45/47)', () {
    test('manifest installDir 必须等于 uninstall.exe 所在目录', () {
      expect(
        manifestDirMatchesExeDir(
            r'C:\Program Files\AuraDSP', r'C:\Program Files\AuraDSP'),
        isTrue,
      );
      expect(
        manifestDirMatchesExeDir(
            r'c:/program files/auradsp/', r'C:\Program Files\AuraDSP'),
        isTrue,
      );
      expect(
        manifestDirMatchesExeDir(
            r'C:\Users\x\Documents', r'C:\Program Files\AuraDSP'),
        isFalse,
      );
      expect(manifestDirMatchesExeDir('', r'C:\AuraDSP'), isFalse);
    });

    test('清单相对路径穿越/绝对路径拒绝', () {
      expect(isSafeManifestRelPath('driver/apo_config.exe'), isTrue);
      expect(isSafeManifestRelPath(r'driver\apo_config.exe'), isTrue);
      expect(isSafeManifestRelPath('../evil.exe'), isFalse);
      expect(isSafeManifestRelPath(r'driver\..\..\evil'), isFalse);
      expect(isSafeManifestRelPath(r'C:\evil.exe'), isFalse);
      expect(isSafeManifestRelPath('/evil.exe'), isFalse);
      expect(isSafeManifestRelPath(''), isFalse);
    });
  });

  group('compareVersion / planUpdate（更新语义）', () {
    test('4 段数字比较，缺段补零', () {
      expect(compareVersion('0.1.0.2', '0.1.0.1'), 1);
      expect(compareVersion('0.1.0.1', '0.1.0.1'), 0);
      expect(compareVersion('0.1.0', '0.1.0.1'), -1);
      expect(compareVersion('0.2.0.1', '0.10.0.1'), -1);
      expect(compareVersion('0.1.0+1', '0.1.0.1'), 0);
    });

    test('全新安装用用户目录并补尾段', () {
      final p = planUpdate(
        newFullVersion: '0.2.0.1',
        requestedDir: r'D:\Games',
        defaultDir: r'C:\AuraDSP',
      );
      expect(p.mode, UpdateMode.fresh);
      expect(p.installDir, r'D:\Games\AuraDSP');
      expect(p.isOverwrite, isFalse);
    });

    test('升级沿用旧目录、拒绝借更新换位置', () {
      final p = planUpdate(
        newFullVersion: '0.2.0.1',
        requestedDir: r'Z:\Elsewhere',
        defaultDir: r'C:\AuraDSP',
        installed: InstalledInfo(
          fullVersion: '0.1.0.1',
          installDir: r'C:\Program Files\AuraDSP',
        ),
      );
      expect(p.mode, UpdateMode.upgrade);
      expect(p.installDir, r'C:\Program Files\AuraDSP');
      expect(p.isOverwrite, isTrue);
      expect(p.previous?.fullVersion, '0.1.0.1');
    });

    test('已发现旧应用但缺少版本时按修复安装', () {
      final repair = planUpdate(
        newFullVersion: '0.2.0.1',
        requestedDir: r'D:\Elsewhere',
        defaultDir: r'C:\AuraDSP',
        installed: const InstalledInfo(
          fullVersion: '',
          installDir: r'D:\Legacy\AuraDSP',
        ),
      );
      expect(repair.mode, UpdateMode.repair);
      expect(repair.installDir, r'D:\Legacy\AuraDSP');
      expect(repair.isOverwrite, isTrue);
    });

    test('同版本 = 修复，低版本 = 拦截', () {
      final repair = planUpdate(
        newFullVersion: '0.1.0.1',
        requestedDir: r'C:\AuraDSP',
        defaultDir: r'C:\AuraDSP',
        installed: const InstalledInfo(
          fullVersion: '0.1.0.1',
          installDir: r'C:\Apps\AuraDSP',
        ),
      );
      expect(repair.mode, UpdateMode.repair);
      expect(repair.isOverwrite, isTrue);
      final down = planUpdate(
        newFullVersion: '0.1.0.1',
        requestedDir: r'C:\AuraDSP',
        defaultDir: r'C:\AuraDSP',
        installed: const InstalledInfo(
          fullVersion: '0.9.0.1',
          installDir: r'C:\Apps\AuraDSP',
        ),
      );
      expect(down.mode, UpdateMode.downgradeBlocked);
      expect(down.isBlocked, isTrue);
    });
  });

  group('isUserPath（升级回滚保护）', () {
    test('用户数据不备份/不删除，程序文件可覆盖', () {
      expect(isUserPath('resources/user_data/my.vdc'), isTrue);
      expect(isUserPath('presets/jazz.aurapreset.json'), isTrue);
      expect(isUserPath('config.json'), isTrue);
      expect(isUserPath('install_manifest.json'), isTrue);
      expect(isUserPath('auradsp_app.exe'), isFalse);
      expect(isUserPath('driver/AuraVaioDriver.sys'), isFalse);
    });
  });

  group('parseRegQuery（已装实例探测）', () {
    test('解析含空格的路径与多种类型', () {
      const out =
          'HKEY_CURRENT_USER\\Software\\AuraDSP\r\n'
          '    InstallDir    REG_SZ    C:\\Program Files\\AuraDSP\r\n'
          '    Version    REG_SZ    0.1.0.1\r\n'
          '    Flag    REG_DWORD    0x1\r\n';
      final v = parseRegQuery(out);
      expect(v['InstallDir'], r'C:\Program Files\AuraDSP');
      expect(v['Version'], '0.1.0.1');
      expect(v['Flag'], '0x1');
    });

    test('键不存在时为空表', () {
      expect(
        parseRegQuery(
          'ERROR: The system was unable to find the specified registry key.',
        ),
        isEmpty,
      );
    });
  });

  group('InstallManifest', () {
    test('JSON 往返 + 体积估算', () {
      final m = InstallManifest(
        version: '0.1.0',
        fullVersion: '0.1.0.1',
        installDir: r'C:\Program Files\AuraDSP',
        allUsers: true,
        components: const ['app', 'asio'],
        files: const [
          ManifestFile(path: 'auradsp_app.exe', size: 2048, sha256: 'aa'),
          ManifestFile(path: 'data/x.bin', size: 1024, sha256: 'bb'),
        ],
        shortcuts: const [r'C:\Users\x\Desktop\AuraDSP.lnk'],
        installedAtIso: '2026-11-06T00:00:00',
      );
      final back = InstallManifest.decode(m.encode());
      expect(back.fullVersion, '0.1.0.1');
      expect(back.files.length, 2);
      expect(back.totalBytes, 3072);
      expect(back.estimatedSizeKb, 3);
      expect(back.components, ['app', 'asio']);
      expect(back.updateMode, 'fresh');
      expect(back.previousFullVersion, isNull);
    });

    test('升级字段写入与旧清单兼容', () {
      final upgraded = InstallManifest(
        version: '0.2.0',
        fullVersion: '0.2.0.1',
        installDir: r'C:\Program Files\AuraDSP',
        allUsers: true,
        components: const ['app'],
        files: const [],
        shortcuts: const [],
        installedAtIso: '2026-11-06T00:00:00',
        previousFullVersion: '0.1.0.1',
        updateMode: 'upgrade',
      );
      final back = InstallManifest.decode(upgraded.encode());
      expect(back.previousFullVersion, '0.1.0.1');
      expect(back.updateMode, 'upgrade');
      // 旧版清单没有新字段：按 fresh / null 兜底，不抛异常。
      final legacy = InstallManifest.decode(
        '{"version":"0.1.0","fullVersion":"0.1.0.1",'
        '"installDir":"C:\\\\Apps\\\\AuraDSP","allUsers":false,'
        '"components":["app"],"files":[],"shortcuts":[],"installedAt":"x"}',
      );
      expect(legacy.updateMode, 'fresh');
      expect(legacy.previousFullVersion, isNull);
    });
  });

  group('uninstallValues（设计 §5.5）', () {
    test('字段齐备且口径正确', () {
      final v = InstallEngine.uninstallValues(
        installDir: r'C:\Program Files\AuraDSP',
        displayVersion: '0.1.0',
        estimatedSizeKb: 145000,
      );
      expect(v['DisplayName'], 'AuraDSP');
      expect(v['DisplayVersion'], '0.1.0');
      expect(v['UninstallString'], r'"C:\Program Files\AuraDSP\uninstall.exe"');
      expect(
        v['QuietUninstallString'],
        r'"C:\Program Files\AuraDSP\uninstall.exe" /silent',
      );
      expect(v['URLInfoAbout'], 'https://github.com/li589/AuraDSP');
      expect(v['NoModify'], 1);
      expect(v['EstimatedSize'], 145000);
    });
  });

  group('componentFilter', () {
    test('driver/ 恒保留；DDC 仍按勾选门控', () {
      final f = componentFilter(ddcPresets: false);
      expect(f('auradsp_app.exe'), isTrue);
      expect(
        f('driver/AuraVaioDriver.sys'),
        isTrue,
        reason: '不勾选 VAIO 也必须保留驱动与手动安装脚本',
      );
      expect(f('driver/install_vaio.ps1'), isTrue);
      expect(f('resources/ddc/a.vdc'), isFalse);
      expect(f('resources/liveprog/a.eel'), isTrue);
      final g = componentFilter(ddcPresets: true);
      expect(g('driver/AuraVaioDriver.sys'), isTrue);
      expect(g('resources/ddc/a.vdc'), isTrue);
    });
  });

  group('InstallOptions', () {
    test('ASIO 勾选需要提权', () {
      final o = InstallOptions(
        installDir: defaultInstallDir(false),
        asio: true,
        vaio: false,
      );
      expect(installNeedsElevation(o), isTrue);
    });

    test('VAIO 勾选需要提权', () {
      final o = InstallOptions(
        installDir: defaultInstallDir(false),
        asio: false,
        vaio: true,
      );
      expect(installNeedsElevation(o), isTrue);
    });

    test('仅全用户安装需要提权', () {
      final o = InstallOptions(
        installDir: defaultInstallDir(true),
        allUsers: true,
        asio: false,
        vaio: false,
      );
      expect(installNeedsElevation(o), isTrue);
    });

    test('全部关闭管理员步骤时无需提权', () {
      final o = InstallOptions(
        installDir: defaultInstallDir(false),
        asio: false,
        vaio: false,
      );
      expect(installNeedsElevation(o), isFalse);
    });

    test('降级安装不把跳过的驱动写进已安装组件', () {
      final o = InstallOptions(installDir: defaultInstallDir(false));
      expect(installedComponents(o, skipPrivilegedSteps: true), ['app', 'ddc']);
      expect(installedComponents(o, skipPrivilegedSteps: false), [
        'app',
        'asio',
        'vaio',
        'ddc',
      ]);
    });

    test('驱动超时/异常只产生警告，不否定应用本体', () {
      final warning = vaioDriverFailureWarning(
        TimeoutException('driver install timed out'),
      );
      expect(warning, contains('超时'));
      expect(warning, contains('应用本体不受影响'));
    });

    test('JSON 往返（提权重启动协议）', () {
      final o = InstallOptions(
        installDir: r'D:\Apps\AuraDSP',
        allUsers: true,
        vaio: false,
      );
      final back = InstallOptions.fromJson(o.toJson());
      expect(back.installDir, r'D:\Apps\AuraDSP');
      expect(back.allUsers, isTrue);
      expect(back.vaio, isFalse);
      expect(back.asio, isTrue);
    });

    test('升级沿用旧目录与旧组件选择', () {
      final o = InstallOptions(installDir: r'D:\Temp');
      o.applyFrom(
        InstallManifest(
          version: '0.1.0',
          fullVersion: '0.1.0.1',
          installDir: r'C:\Program Files\AuraDSP',
          allUsers: true,
          components: const ['app', 'asio'],
          files: const [],
          shortcuts: const [],
          installedAtIso: 'x',
        ),
      );
      expect(o.installDir, r'C:\Program Files\AuraDSP');
      expect(o.allUsers, isTrue);
      expect(o.asio, isTrue);
      expect(o.vaio, isFalse);
      expect(o.ddcPresets, isFalse);
    });
  });

  group('卸载分类（保留用户数据 / 清理残留）', () {
    test('清单内程序文件删除，清单外用户文件按 keepData 决定', () {
      const program = <String>{
        'auradsp_app.exe',
        'resources/ddc/a.vdc',
        'driver/AuraVaioDriver.sys',
      };
      expect(
        classifyUninstallPath('auradsp_app.exe', program, true),
        UninstallAction.deleteProgram,
      );
      expect(
        classifyUninstallPath('resources/ddc/a.vdc', program, true),
        UninstallAction.deleteProgram,
      );
      expect(
        classifyUninstallPath('resources/ddc/my_own.vdc', program, true),
        UninstallAction.keepUserData,
      );
      expect(
        classifyUninstallPath('resources/ddc/my_own.vdc', program, false),
        UninstallAction.deleteAllUserData,
      );
      // 卸载器与清单自身必须总是删除，否则下次安装会误判「已安装」。
      expect(
        classifyUninstallPath('install_manifest.json', program, true),
        UninstallAction.deleteProgram,
      );
      expect(
        classifyUninstallPath('uninstall.exe', program, true),
        UninstallAction.deleteProgram,
      );
      expect(
        classifyUninstallPath(r'resources\ddc\my.vdc', program, true),
        UninstallAction.keepUserData,
      );
    });

    test('升级遗留 = 旧清单有、新清单没有，且非用户数据/生成物', () {
      final old = InstallManifest(
        version: '0.1.0',
        fullVersion: '0.1.0.1',
        installDir: r'C:\Apps\AuraDSP',
        allUsers: false,
        components: const ['app'],
        files: const [
          ManifestFile(path: 'auradsp_app.exe', size: 1, sha256: 'a'),
          ManifestFile(path: 'legacy_plugin.dll', size: 1, sha256: 'b'),
          ManifestFile(path: 'config.json', size: 1, sha256: 'c'),
          ManifestFile(path: 'uninstall.exe', size: 1, sha256: 'd'),
        ],
        shortcuts: const [],
        installedAtIso: 'x',
      );
      final current = <ManifestFile>[
        const ManifestFile(path: 'auradsp_app.exe', size: 1, sha256: 'a'),
      ];
      final stale = staleUpgradePaths(old, current);
      expect(stale, contains('legacy_plugin.dll'));
      expect(stale, isNot(contains('auradsp_app.exe')));
      expect(stale, isNot(contains('config.json')));
      expect(stale, isNot(contains('uninstall.exe')));
      expect(staleUpgradePaths(null, current), isEmpty);
    });
  });

  group('提权协议参数（UAC 后自动继续）', () {
    test('auto-start / auto-uninstall / keep-data 解析', () {
      final a = SetupArgs.parse([
        '--resume-options',
        'x',
        '--elevated',
        '--auto-start',
      ]);
      expect(a.autoStart, isTrue);
      expect(a.autoUninstall, isFalse);
      expect(a.keepData, isNull);

      final b = SetupArgs.parse([
        '--auto-uninstall',
        '--keep-data',
        '--setup-exe',
        r'C:\Program Files\AuraDSP\uninstall.exe',
      ]);
      expect(b.mode, SetupMode.uninstall);
      expect(b.autoUninstall, isTrue);
      expect(b.keepData, isTrue);
      expect(b.setupExe, r'C:\Program Files\AuraDSP\uninstall.exe');

      final c = SetupArgs.parse(['--auto-uninstall', '--no-keep-data']);
      expect(c.keepData, isFalse);
      expect(SetupArgs.parse([]).autoStart, isFalse);
    });
  });

  group('退出后清理脚本（隐藏窗口）', () {
    test('含会话目录与残留文件，单引号正确转义', () {
      final s = buildCleanupScript(
        session: r'C:\Users\x\AppData\Local\Temp\AuraDSP-Setup\abc-123',
        leftovers: <String>[
          r'C:\Program Files\AuraDSP\plugin_host_x64.exe',
          r"D:\O'Brien\a.dll",
        ],
      );
      expect(s, contains(r'Set-Location -LiteralPath $env:TEMP'));
      expect(s, contains(r'C:\Program Files\AuraDSP\plugin_host_x64.exe'));
      expect(s, contains("O''Brien"));
      expect(s, contains('Remove-Item -LiteralPath'));
      expect(s, contains(r'$PSCommandPath'));
      expect(
        s.contains('-WindowStyle Hidden'),
        isFalse,
        reason: '窗口隐藏由启动参数负责，脚本内不重复',
      );
      // PowerShell 数组字面量不允许尾随逗号，曾导致「',' 后缺少表达式」。
      final targetLine = s
          .split('\n')
          .firstWhere((l) => l.startsWith(r'$targets = @'));
      expect(targetLine.trim().endsWith(',)'), isFalse);
      expect(targetLine, contains("', '"));
    });

    test('空残留也生成有效脚本', () {
      final s = buildCleanupScript(session: r'C:\Temp\S', leftovers: const []);
      expect(s, contains(r'C:\Temp\S'));
      expect(s, contains(r'$targets = @('));
      expect(s, contains('Remove-Item -LiteralPath'));
    });

    test('等待向导退出、先删会话再重试残留并回收空安装目录', () {
      final s = buildCleanupScript(
        session: r'C:\Temp\S',
        leftovers: const [r'C:\Program Files\AuraDSP\uninstall.exe'],
        waitPid: 4242,
        removeDir: r'C:\Program Files\AuraDSP',
      );
      final lines = s.split('\n');
      final waitIdx = lines.indexWhere((l) => l.contains(r'$waitPid = 4242'));
      final sessionIdx = lines.indexWhere(
        (l) => l.contains(r"Remove-Item -LiteralPath 'C:\Temp\S'"),
      );
      final targetIdx = lines.indexWhere((l) => l.startsWith(r'$targets = @'));
      final removeDirIdx = lines.indexWhere(
        (l) => l.contains(
          r"Remove-Item -LiteralPath 'C:\Program Files\AuraDSP' -Force",
        ),
      );
      expect(waitIdx, greaterThanOrEqualTo(0));
      expect(sessionIdx, greaterThan(waitIdx));
      expect(targetIdx, greaterThan(sessionIdx));
      expect(removeDirIdx, greaterThan(targetIdx));
      expect(s, contains(r'$i -lt 40'));
    });
  });

  group('进程守卫路径核对（防误杀同名进程）', () {
    test('parseProcessPaths 解析 pid|path，跳过取不到路径的项', () {
      const out =
          '1234|C:\\Program Files\\AuraDSP\\auradsp_app.exe\r\n'
          '5678|C:\\Other\\auradsp_app.exe\r\n'
          '9999|\r\n'
          'bad|line\r\n';
      final m = parseProcessPaths(out);
      expect(m.length, 2);
      expect(m[1234], r'C:\Program Files\AuraDSP\auradsp_app.exe');
      expect(m[5678], r'C:\Other\auradsp_app.exe');
    });

    test('ownedProcessPids 只认安装目录下的可执行文件', () {
      final paths = <int, String>{
        100: r'C:\Program Files\AuraDSP\auradsp_app.exe',
        101: r'C:\Program Files\AuraDSP\plugin_host_x64.exe',
        102: r'C:\Program Files\AuraDSP\sub\plugin_host_x86.exe',
        200: r'C:\Other\auradsp_app.exe', // 网上同名软件
        201: r'D:\Games\plugin_host_x64.exe', // 别家同名宿主
        202: r'C:\Program Files\AuraDSPEx\auradsp_app.exe', // 前缀相似但不是子目录
        4: r'C:\Program Files\AuraDSP\sys.exe', // 系统 PID
        pid: r'C:\Program Files\AuraDSP\me.exe', // 向导自身
      };
      final owned = ownedProcessPids(paths, r'C:\Program Files\AuraDSP');
      expect(owned, <int>{100, 101, 102});
      expect(ownedProcessPids(paths, ''), isEmpty, reason: '没有安装目录时宁可不杀');
    });

    test('ownedProcessPids 只认 kGuardedImages 白名单镜像', () {
      // 2026-12-12 Codex review P2：改用原生枚举时漏掉了镜像白名单，
      // 导致安装目录下任何 exe 都会被 taskkill。用户自己放进安装目录的
      // 工具（自建脚本、第三方 exe）绝不能被关。
      final paths = <int, String>{
        100: r'C:\Program Files\AuraDSP\auradsp_app.exe', // 白名单
        101: r'C:\Program Files\AuraDSP\plugin_host_x64.exe', // 白名单
        102: r'C:\Program Files\AuraDSP\plugin_host_x86.exe', // 白名单
        // 以下路径合法在安装目录下，但镜像不在白名单 —— 一律不动
        300: r'C:\Program Files\AuraDSP\my_script.exe',
        301: r'C:\Program Files\AuraDSP\sub\ffmpeg.exe',
        302: r'C:\Program Files\AuraDSP\uninstall.exe',
      };
      final owned = ownedProcessPids(paths, r'C:\Program Files\AuraDSP');
      expect(owned, <int>{100, 101, 102},
          reason: '安装目录下非白名单镜像不得被关闭');
    });

    test('大小写与斜杠归一', () {
      final owned = ownedProcessPids(<int, String>{
        300: 'c:/program files/auradsp/PLUGIN_HOST_X64.EXE'.replaceAll(
          '/',
          r'\',
        ),
      }, r'C:\Program Files\AuraDSP\');
      expect(owned, <int>{300});
    });

    test('缺安装目录时直接返回空，不查询不杀', () async {
      expect(await guardedPids(installDir: null), isEmpty);
      expect(await guardedPids(installDir: '   '), isEmpty);
    });

    test('guardedPids 用注入的原生枚举结果，仍只认安装目录下的 PID', () async {
      final owned = await guardedPids(
        installDir: r'C:\Program Files\AuraDSP',
        enumerator: () => <int, String>{
          400: r'C:\Program Files\AuraDSP\auradsp_app.exe',
          401: r'C:\Other\auradsp_app.exe', // 同名外部进程，不能杀
          402: r'C:\Program Files\AuraDSPEx\plugin_host_x64.exe', // 前缀相似
        },
      );
      expect(owned, <int>[400]);
    });

    test('原生进程枚举可运行且不把同名外部进程算进安装目录', () {
      final paths = nativeProcessPaths();
      expect(paths, isA<Map<int, String>>());
      // INS-83：恒空表不得假绿——Windows 上枚举必须非空。
      // 本进程按设计被枚举排除（防自杀，ownedProcessPids 同口径），
      // 故断言不含自身 pid 而非含自身。
      if (Platform.isWindows) {
        expect(paths.length, greaterThan(10));
        expect(paths.keys, isNot(contains(pid)));
      }
      // 每个返回的 PID 都必须有非空路径；拿不到路径的进程不得进入结果。
      for (final entry in paths.entries) {
        expect(entry.key, greaterThan(4));
        expect(entry.value, isNotEmpty);
      }
      final owned = ownedProcessPids(paths, r'C:\Definitely\Not\Installed\AuraDSP');
      expect(owned, isEmpty);
    });
  });

  group('extractPayload 路径穿越防护（2026-11-08 审计 F1）', () {
    Future<File> writeZip(Directory dir, Map<String, String> entries) async {
      final archive = Archive();
      entries.forEach((name, content) {
        archive.addFile(ArchiveFile(name, content.length, content.codeUnits));
      });
      final zipFile = File('${dir.path}/payload.zip');
      await zipFile.writeAsBytes(ZipEncoder().encode(archive));
      return zipFile;
    }

    test('同前缀兄弟目录条目被拒（旧裸前缀检查会放行）', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP');
        final zip = await writeZip(tmp, {
          'payload/ok.txt': 'fine',
          'payload/../AuraDSP2/evil.txt': 'evil',
        });
        await expectLater(
          extractPayload(
            zip.path,
            dest.path,
            include: (_) => true,
            trustedFiles: trustedPayload(const [
              MapEntry('payload/ok.txt', 'fine'),
              MapEntry('payload/../AuraDSP2/evil.txt', 'evil'),
            ]),
          ),
          throwsStateError,
        );
        expect(
          File('${tmp.path}/AuraDSP2/evil.txt').existsSync(),
          isFalse,
          reason: '越界条目不得落到同前缀兄弟目录',
        );
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('isLockError 只认 32/33 占用码', () {
      expect(
        isLockError(
          const FileSystemException('m', 'p', OSError('sharing', 32)),
        ),
        isTrue,
      );
      expect(
        isLockError(const FileSystemException('m', 'p', OSError('lock', 33))),
        isTrue,
      );
      expect(
        isLockError(const FileSystemException('m', 'p', OSError('denied', 5))),
        isFalse,
      );
      expect(isLockError(StateError('x')), isFalse);
    });

    test('probeFileWritable：存在文件可写、缺失视为可写', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final f = File('${tmp.path}/a.dll')..writeAsStringSync('x');
        expect(await probeFileWritable(f.path), isTrue);
        expect(await probeFileWritable('${tmp.path}/none.dll'), isTrue);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('writeEntryResilient：持续占用时改名让位并回调', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final target = File('${tmp.path}/AuraApo.dll')
          ..writeAsStringSync('OLD');
        final entry = ArchiveFile('AuraApo.dll', 3, 'NEW'.codeUnits);
        String? aside;
        var attempts = 0;
        await writeEntryResilient(
          entry,
          target,
          sleep: (_) async {},
          onAside: (p) => aside = p,
          writeAttempt: () async {
            attempts++;
            if (attempts <= 3) {
              throw const FileSystemException('m', 'p', OSError('sharing', 32));
            }
            // 让位后的写：模拟真实落盘
            await target.writeAsString('NEW');
          },
        );
        expect(attempts, 4, reason: '3 次重试 + 让位后 1 次');
        expect(aside, isNotNull);
        expect(File(aside!).readAsStringSync(), 'OLD', reason: '旧文件被改名保留，未被覆盖');
        expect(target.readAsStringSync(), 'NEW');
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('writeEntryResilient：非占用错误立即抛出不让位', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final target = File('${tmp.path}/x.dll')..writeAsStringSync('OLD');
        final entry = ArchiveFile('x.dll', 3, 'NEW'.codeUnits);
        await expectLater(
          writeEntryResilient(
            entry,
            target,
            sleep: (_) async {},
            writeAttempt: () async =>
                throw const FileSystemException('m', 'p', OSError('denied', 5)),
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(target.readAsStringSync(), 'OLD');
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('正常条目解压 + payload/ 前缀剥离', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP');
        final zip = await writeZip(tmp, {
          'payload/app.exe': 'bin',
          'payload/resources/x.txt': 'res',
        });
        final written = await extractPayload(
          zip.path,
          dest.path,
          include: (_) => true,
          trustedFiles: trustedPayload(const [
            MapEntry('payload/app.exe', 'bin'),
            MapEntry('payload/resources/x.txt', 'res'),
          ]),
        );
        expect(
          written.map((f) => f.path),
          containsAll(<String>['app.exe', 'resources/x.txt']),
        );
        expect(File('${dest.path}/app.exe').existsSync(), isTrue);
        expect(File('${dest.path}/resources/x.txt').existsSync(), isTrue);
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('安装目标读写预检', () {
    test('覆盖安装先读目录与清单，再写删探针', () async {
      final inspector = _FakeTargetInspector();
      final result = await inspectInstallTarget(
        r'D:\Apps\AuraDSP',
        elevated: false,
        overwrite: true,
        inspector: inspector,
      );
      expect(result.ok, isTrue);
      expect(inspector.operations, [
        r'create:D:\Apps\AuraDSP',
        r'list:D:\Apps\AuraDSP',
        r'read:D:\Apps\AuraDSP\install_manifest.json',
        r'probe:D:\Apps\AuraDSP',
        r'write:D:\Apps\AuraDSP\.auradsp-write-probe-test',
        r'delete:D:\Apps\AuraDSP\.auradsp-write-probe-test',
      ]);
    });

    test('拒绝访问标记为可提权并给出目录错误', () async {
      final inspector = _FakeTargetInspector()
        ..writeError = const FileSystemException(
          'denied',
          r'D:\Apps\AuraDSP\.auradsp-write-probe',
          OSError('denied', 5),
        );
      final result = await inspectInstallTarget(
        r'D:\Apps\AuraDSP',
        elevated: false,
        overwrite: true,
        inspector: inspector,
      );
      expect(result.ok, isFalse);
      expect(result.accessDenied, isTrue);
      expect(result.errorCode, 5);
      expect(result.message, contains(r'D:\Apps\AuraDSP'));
      expect(result.message, contains('管理员'));
    });

    test('默认探针不覆盖已有同名文件且不遗留探针', () async {
      final temp = await Directory.systemTemp.createTemp('auradsp-probe-');
      try {
        final existing = File('${temp.path}/.auradsp-write-probe')
          ..writeAsStringSync('keep');
        final result = await inspectInstallTarget(
          temp.path,
          elevated: false,
          overwrite: false,
        );
        expect(result.ok, isTrue);
        expect(existing.readAsStringSync(), 'keep');
        expect(
          temp.listSync().where(
            (e) => e.path.contains('.auradsp-write-probe-'),
          ),
          isEmpty,
        );
      } finally {
        await temp.delete(recursive: true);
      }
    });

    test('INS-9：已有 exe 只读（被锁/不可写）时覆盖预检必须失败', () async {
      // INS-83：非 Windows 记 SKIP 而非 PASS（只读属性为 Windows 口径）
      final temp = await Directory.systemTemp.createTemp('auradsp-ins9-');
      try {
        final exe = File('${temp.path}/auradsp_app.exe')
          ..writeAsStringSync('old');
        final attrib = await Process.run('attrib', ['+R', exe.path]);
        expect(attrib.exitCode, 0);
        try {
          final result = await inspectInstallTarget(
            temp.path,
            elevated: false,
            overwrite: true,
          );
          // 目录本身可写（新文件探针能过），但已有 exe 写不动：
          // 覆盖必然中途撞墙，预检阶段就必须报失败。
          expect(result.ok, isFalse);
        } finally {
          await Process.run('attrib', ['-R', exe.path]);
        }
      } finally {
        await temp.delete(recursive: true);
      }
    }, skip: Platform.isWindows ? false : '只读属性语义为 Windows 口径');

    test('读取失败发生在写入探针之前', () async {
      final inspector = _FakeTargetInspector()
        ..listError = const FileSystemException(
          'denied',
          r'D:\Apps\AuraDSP',
          OSError('denied', 5),
        );
      final result = await inspectInstallTarget(
        r'D:\Apps\AuraDSP',
        elevated: false,
        overwrite: true,
        inspector: inspector,
      );
      expect(result.ok, isFalse);
      expect(result.accessDenied, isTrue);
      expect(
        inspector.operations.any((op) => op.startsWith('write:')),
        isFalse,
      );
    });
  });

  group('关键文件分类与不可写文案（S2/S3\'）', () {
    test('isCriticalPayloadPath：resources/ 可跳过、其余关键', () {
      expect(isCriticalPayloadPath('resources/ir/a.irs'), isFalse);
      expect(isCriticalPayloadPath(r'resources\ddc\b.vdc'), isFalse);
      expect(isCriticalPayloadPath('RESOURCES/x.bin'), isFalse);
      expect(isCriticalPayloadPath('auradsp_app.exe'), isTrue);
      expect(isCriticalPayloadPath('driver/install_vaio.ps1'), isTrue);
      expect(isCriticalPayloadPath('data/flutter_assets/app.so'), isTrue);
    });

    test('writabilityFailureMessage：未提权拒绝访问给提权/改目录指引', () {
      final m = writabilityFailureMessage(
        dir: r'C:\Program Files\AuraDSP',
        errorCode: 5,
        rawError: 'denied-raw',
        elevated: false,
      );
      expect(m, contains('管理员'));
      expect(m, contains('改选'));
      expect(m, contains('denied-raw'));
    });

    test('writabilityFailureMessage：已提权拒绝访问指引查权限', () {
      final m = writabilityFailureMessage(
        dir: r'D:\Apps\AuraDSP',
        errorCode: 5,
        rawError: 'denied-raw',
        elevated: true,
      );
      expect(m, contains('安全软件'));
    });

    test('writabilityFailureMessage：其它错误通用文案带原文', () {
      final m = writabilityFailureMessage(
        dir: r'D:\Apps\AuraDSP',
        errorCode: 112,
        rawError: 'disk-full-raw',
        elevated: false,
      );
      expect(m, contains(r'D:\Apps\AuraDSP'));
      expect(m, contains('disk-full-raw'));
    });

    test('staleUpgradePaths：被跳过保留的文件不算遗留', () {
      final prev = InstallManifest(
        version: '0.1.0',
        fullVersion: '0.1.0',
        installDir: r'C:\X',
        allUsers: false,
        components: const ['app'],
        files: const [
          ManifestFile(path: 'a.dll', size: 1, sha256: 'x'),
          ManifestFile(path: 'b.dll', size: 1, sha256: 'y'),
        ],
        shortcuts: const [],
        installedAtIso: '2026-01-01T00:00:00',
      );
      expect(staleUpgradePaths(prev, const [], alsoPresent: {'a.dll'}), {
        'b.dll',
      });
      expect(staleUpgradePaths(prev, const []), {'a.dll', 'b.dll'});
    });
  });

  group('extractPayload 失败决策（重试/跳过/取消，S3\'）', () {
    Future<File> writeZip(
      Directory dir,
      List<MapEntry<String, String>> entries,
    ) async {
      final archive = Archive();
      for (final e in entries) {
        archive.addFile(ArchiveFile(e.key, e.value.length, e.value.codeUnits));
      }
      final zipFile = File('${dir.path}/payload.zip');
      await zipFile.writeAsBytes(ZipEncoder().encode(archive));
      return zipFile;
    }

    // 失败构造：先落盘一个文件 blob.bin，再放它的「子条目」——
    // 父路径已是文件，建目录必然抛 FileSystemException，与平台
    // 无关、可重复。其余条目正常。
    List<MapEntry<String, String>> fixture(String base) => [
      MapEntry('payload/$base/blob.bin', 'file-not-dir'),
      MapEntry('payload/$base/blob.bin/inner.dat', 'boom'),
      const MapEntry('payload/ok.txt', 'fine'),
    ];

    test('跳过：失败条目不进清单、进跳过名单（resources 非关键）', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP');
        final zip = await writeZip(tmp, fixture('resources'));
        final prompts = <FileErrorPrompt>[];
        final skipped = <String>[];
        final written = await extractPayload(
          zip.path,
          dest.path,
          include: (_) => true,
          trustedFiles: trustedPayload(fixture('resources')),
          skippedSink: skipped,
          onFileError: (pr) async {
            prompts.add(pr);
            return FileErrorDecision.skip;
          },
        );
        expect(written.map((f) => f.path), ['resources/blob.bin', 'ok.txt']);
        expect(skipped, ['resources/blob.bin/inner.dat']);
        expect(prompts, hasLength(1));
        expect(prompts.single.critical, isFalse);
        expect(prompts.single.relPath, 'resources/blob.bin/inner.dat');
        expect(prompts.single.errorText, isNotEmpty);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('关键文件：根目录条目的 prompt 标记 critical', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP');
        final zip = await writeZip(tmp, fixture('driver'));
        final prompts = <FileErrorPrompt>[];
        await extractPayload(
          zip.path,
          dest.path,
          include: (_) => true,
          trustedFiles: trustedPayload(fixture('driver')),
          onFileError: (pr) async {
            prompts.add(pr);
            return FileErrorDecision.skip;
          },
        );
        expect(prompts.single.critical, isTrue);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('重试：先重试再跳过，handler 被调用两次', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP');
        final zip = await writeZip(tmp, fixture('resources'));
        var calls = 0;
        final skipped = <String>[];
        await extractPayload(
          zip.path,
          dest.path,
          include: (_) => true,
          trustedFiles: trustedPayload(fixture('resources')),
          skippedSink: skipped,
          onFileError: (pr) async {
            calls++;
            return calls == 1
                ? FileErrorDecision.retry
                : FileErrorDecision.skip;
          },
        );
        expect(calls, 2, reason: '结构性失败重试后仍失败，应再次询问');
        expect(skipped, ['resources/blob.bin/inner.dat']);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('取消：抛 InstallCancelled', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP');
        final zip = await writeZip(tmp, fixture('resources'));
        await expectLater(
          extractPayload(
            zip.path,
            dest.path,
            include: (_) => true,
            trustedFiles: trustedPayload(fixture('resources')),
            onFileError: (pr) async => FileErrorDecision.cancel,
          ),
          throwsA(isA<InstallCancelled>()),
        );
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('无回调（静默语义）：失败直接抛出，不吞', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP');
        final zip = await writeZip(tmp, fixture('resources'));
        await expectLater(
          extractPayload(
            zip.path,
            dest.path,
            include: (_) => true,
            trustedFiles: trustedPayload(fixture('resources')),
          ),
          throwsA(isA<FileSystemException>()),
        );
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('驱动进程超时', () {
    test('超时终止进程树并返回非零结果', () async {
      final process = _FakeProcess();
      int? killedPid;
      final result = await runProcessWithTimeout(
        'powershell.exe',
        const ['-File', 'install_vaio.ps1'],
        timeout: const Duration(milliseconds: 10),
        terminationGrace: const Duration(milliseconds: 10),
        start: (_, _, {workingDirectory}) async => process,
        killTree: (pid) async {
          killedPid = pid;
          process.finish(1);
        },
      );

      expect(killedPid, process.pid);
      expect(result.exitCode, -1);
      expect(result.stderr, contains('timeout'));
    });

    test('终止失败也不抛出，明确报告进程可能仍在运行', () async {
      final process = _FakeProcess();
      final result = await runProcessWithTimeout(
        'powershell.exe',
        const ['-File', 'install_vaio.ps1'],
        timeout: const Duration(milliseconds: 10),
        terminationGrace: const Duration(milliseconds: 10),
        start: (_, _, {workingDirectory}) async => process,
        killTree: (_) async => throw StateError('taskkill failed'),
      );

      expect(result.exitCode, -1);
      expect(result.stderr, contains('termination failed'));
      expect(result.stderr, contains('still running'));
    });

    test('父进程退出但子进程占住管道也会超时返回', () async {
      final process = _FakeProcess(immediateExit: 0, holdStreams: true);
      final future = runProcessWithTimeout(
        'powershell.exe',
        const ['-File', 'install_vaio.ps1'],
        timeout: const Duration(milliseconds: 10),
        terminationGrace: const Duration(milliseconds: 10),
        start: (_, _, {workingDirectory}) async => process,
        killTree: (_) async {},
      );

      final result = await future.timeout(const Duration(seconds: 1));
      expect(result.exitCode, -1);
      expect(result.stderr, contains('timeout'));
    });

    test('真实 PowerShell 子进程树被超时终止', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-tree-');
      final child = File('${tmp.path}/child.ps1');
      final parent = File('${tmp.path}/parent.ps1');
      final marker = File('${tmp.path}/child-survived.txt');
      final pidFile = File('${tmp.path}/child.pid');
      String quote(String value) => value.replaceAll("'", "''");
      await child.writeAsString(
        // 时间常数口径（2026-12-09 放宽）：断言的是「超时后进程树被
        // 杀、后代不得存活」，不是 runner 的 PowerShell 冷启动速度。
        // 原 3s 超时窗在 GitHub 共享 runner 上屡被冷启动 + Defender
        // 扫描临时 .ps1 吃光（父进程还没来得及 spawn 子进程就被超时
        // 杀掉，pidFile 缺失而红，三轮两红）。现超时 10s / 父睡眠
        // 60s / 子睡眠 20s（被杀前绝写不出标记），且后代存活改判
        // pid 进程表轮询，不靠时序推断。断言含义不变。
        "Start-Sleep -Seconds 20\n"
        "Set-Content -LiteralPath '${quote(marker.path)}' 'alive'\n",
      );
      await parent.writeAsString(
        "\$child = '${quote(child.path)}'\n"
        r"$p = Start-Process -FilePath powershell.exe -ArgumentList @('-NoProfile', '-File', $child) -PassThru"
        '\n'
        "Set-Content -LiteralPath '${quote(pidFile.path)}' \$p.Id\n"
        'Start-Sleep -Seconds 60\n',
      );
      try {
        final result = await runProcessWithTimeout(
          'powershell.exe',
          ['-NoProfile', '-File', parent.path],
          timeout: const Duration(seconds: 10),
          terminationGrace: const Duration(seconds: 5),
        );
        expect(result.exitCode, -1);
        expect(
          pidFile.existsSync(),
          isTrue,
          reason:
              'fixture must spawn a real descendant before timeout; '
              'result=${result.stderr}',
        );
        // 后代已被树杀的直接证据：按 pid 轮询进程消失（taskkill /T
        // 同步杀树，进程表项清除可有短暂滞后，给 10s 轮询窗）。
        // 不再单靠「等后代睡醒写标记」的时序推断判存活。
        //
        // 2026-12-12 修正「本地化文案」缺陷：原判定是
        //   stdout.contains('No tasks')
        // 但 tasklist 的提示语随**系统语言**变化——中文 Windows 输出
        //   「信息: 没有运行的任务匹配指定标准。」
        // 于是该断言在中文环境永远不成立，测试必红（本机实测复现；
        // CI 的 windows-latest 亦为多语言 runner，同样不可靠）。
        // 改为语言无关的判据：输出里是否**仍出现这个 PID**。
        // 进程在 → 列表里有该 pid 行；进程不在 → 只有提示语，无该 pid。
        final childPid = (await pidFile.readAsString()).trim();
        var childGone = false;
        for (var i = 0; i < 20 && !childGone; i++) {
          final probe = await Process.run(
              'tasklist.exe', ['/FI', 'PID eq $childPid', '/NH']);
          final text = probe.stdout.toString();
          childGone = !text.contains(childPid);
          if (!childGone) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
          }
        }        expect(
          childGone,
          isTrue,
          reason: 'descendant must be killed by taskkill /T /F',
        );
        expect(
          marker.existsSync(),
          isFalse,
          reason: 'descendant must not survive taskkill /T /F',
        );
      } finally {
        if (pidFile.existsSync()) {
          final pid = (await pidFile.readAsString()).trim();
          await Process.run('taskkill.exe', ['/PID', pid, '/T', '/F']);
        }
        await tmp.delete(recursive: true);
      }
    }, skip: !Platform.isWindows);
  });
  group('INS-50/52 系统工具绝对路径与命令行拼装', () {
    test('systemToolPath 锚定 SystemRoot，不裸名', () {
      expect(
        systemToolPath('powershell', systemRoot: r'D:\Windows'),
        r'D:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe',
      );
      expect(
        systemToolPath('sc.exe', systemRoot: r'D:\Windows\'),
        r'D:\Windows\System32\sc.exe',
      );
      expect(
        systemToolPath('notepad', systemRoot: r'C:\Windows'),
        r'C:\Windows\System32\notepad.exe',
      );
      expect(
        systemToolPath('explorer', systemRoot: r'C:\Windows'),
        r'C:\Windows\explorer.exe',
      );
    });

    test('windowsCommandLine 引号与反斜杠转义', () {
      expect(windowsCommandLine(r'C:\a.exe', const []), r'C:\a.exe');
      expect(
        windowsCommandLine(r'C:\Program Files\a.exe', const ['x y', 'z']),
        r'"C:\Program Files\a.exe" "x y" z',
      );
      expect(
        windowsCommandLine('a.exe', const [r'C:\dir\', 'say "hi"']),
        r'a.exe C:\dir\ "say \"hi\""',
      );
      expect(windowsCommandLine('a.exe', const ['']), 'a.exe ""');
    });
  });

  group('INS-53 进程枚举缓冲扩容', () {
    test('count < 容量不扩容，装满或超限扩容重试', () {
      expect(nextProcessBufferCapacity(4096, 100 * 4), isNull);
      expect(nextProcessBufferCapacity(4096, 4096 * 4), 8192);
      expect(nextProcessBufferCapacity(4096, 20000 * 4), 21024);
      expect(nextProcessBufferCapacity(1 << 20, (1 << 20) * 4), isNull);
    });
  });

  group('INS-57 注册表类型化快照', () {
    const out =
        'HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows\\CurrentVersion'
        '\\Uninstall\\AuraDSP\r\n'
        '    DisplayName    REG_SZ    AuraDSP\r\n'
        '    EstimatedSize    REG_DWORD    0x1a2b\r\n'
        '    NoModify    REG_DWORD    0x1\r\n'
        '    InstallPath    REG_EXPAND_SZ    %ProgramFiles%\\AuraDSP\r\n'
        '    Big    REG_QWORD    0x100000000\r\n';

    test('DWORD 按十六进制解析，EXPAND_SZ/QWORD 保持类型', () {
      final typed = parseRegQueryTyped(out);
      expect(typed['EstimatedSize']!.value, 0x1a2b);
      expect(typed['NoModify']!.value, 1);
      expect(
        typed['InstallPath']!.value,
        const RegExpandStringValue(r'%ProgramFiles%\AuraDSP'),
      );
      expect(typed['Big']!.value, const RegQwordValue(0x100000000));
      final restored = restoreTypedRegValues(typed);
      expect(restored['EstimatedSize'], isA<int>());
      expect(restored['InstallPath'], isA<RegExpandStringValue>());
      // 字符串视图保持原文（既有调用方口径）。
      expect(parseRegQuery(out)['EstimatedSize'], '0x1a2b');
    });

    test('restoreTypedValues 字符串快照同样按十六进制', () {
      final restored = InstallEngine.restoreTypedValues(const {
        'EstimatedSize': '0x1a2b',
        'NoRepair': '0x1',
        'DisplayName': 'AuraDSP',
      });
      expect(restored['EstimatedSize'], 0x1a2b);
      expect(restored['NoRepair'], 1);
      expect(restored['DisplayName'], 'AuraDSP');
    });
  });

  group('INS-58 回滚标记按写结果分开记账', () {
    test('写失败的项不进撤销计划，不删用户原有值', () {
      final plan = InstallEngine.rollbackPlan(
        overwrite: false,
        asioRegistered: false,
        vaioInstalled: false,
        autostartWritten: false,
        registryWritten: false,
        manifestWritten: false,
        runSnapshotAvailable: false,
        uninstallSnapshotAvailable: false,
        manifestSnapshotAvailable: false,
        appKeyWritten: true,
      );
      expect(plan, [RollbackAction.deleteAppKey]);
    });

    test('覆盖安装只恢复写成功的那把键', () {
      final plan = InstallEngine.rollbackPlan(
        overwrite: true,
        asioRegistered: false,
        vaioInstalled: false,
        autostartWritten: false,
        registryWritten: false,
        manifestWritten: false,
        runSnapshotAvailable: true,
        uninstallSnapshotAvailable: true,
        manifestSnapshotAvailable: false,
        appKeyWritten: true,
      );
      expect(plan, [RollbackAction.restoreAppKey]);
    });
  });

  group('INS-59 清理脚本不挂起、不落盘形态', () {
    test('leftover 删除带 -Recurse 与 -Confirm:\$false', () {
      final s = buildCleanupScript(
        session: r'C:\Temp\S',
        leftovers: const [r'C:\Users\x\AppData\Roaming\AuraDSP'],
      );
      expect(s, contains('-Recurse -Force -Confirm:\$false'));
    });

    test('selfDelete=false 省略自删行，EncodedCommand 可往返', () {
      final s = buildCleanupScript(
        session: '',
        leftovers: const [r'D:\残留\a.dll'],
        selfDelete: false,
      );
      expect(s.contains(r'$PSCommandPath'), isFalse);
      final encoded = cleanupEncodedCommand(s);
      final bytes = base64Decode(encoded);
      final units = <int>[
        for (var i = 0; i + 1 < bytes.length; i += 2)
          bytes[i] | (bytes[i + 1] << 8),
      ];
      expect(String.fromCharCodes(units), s);
      expect(cleanupFitsEncodedCommand(s), isTrue);
    });
  });

  group('INS-60 提权校验认令牌、setupExe 限定受保护 session', () {
    ProtectedDirectoryAttributes trusted(String path) =>
        ProtectedDirectoryAttributes(
          finalPath: path,
          securityDescriptor: 'O:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)',
        );

    test('令牌已提权但无 --elevated 标志也必须校验并失败关闭', () {
      const args = SetupArgs(mode: SetupMode.install);
      expect(
        () => args.validateProtectedSession(
          inspector: trusted,
          tokenElevatedChecker: () => true,
        ),
        throwsStateError,
      );
    });

    test('未提权且无标志直接放行', () {
      const args = SetupArgs(mode: SetupMode.install);
      args.validateProtectedSession(
        inspector: trusted,
        tokenElevatedChecker: () => false,
      );
    });

    test('setupExe 在受保护 session 外拒绝，内放行', () {
      const session = r'C:\Protected\session1';
      const outside = SetupArgs(
        mode: SetupMode.install,
        elevated: true,
        protectedSession: session,
        sessionDir: session,
        setupExe: r'C:\Users\x\Downloads\setup.exe',
      );
      expect(
        () => outside.validateProtectedSession(
          inspector: trusted,
          tokenElevatedChecker: () => true,
        ),
        throwsStateError,
      );
      const inside = SetupArgs(
        mode: SetupMode.install,
        elevated: true,
        protectedSession: session,
        sessionDir: session,
        setupExe: r'C:\Protected\session1\setup-image.exe',
      );
      inside.validateProtectedSession(
        inspector: trusted,
        tokenElevatedChecker: () => true,
      );
    });
  });

  group('INS-55/62 载荷预检流式摘要与链接逃逸', () {
    Future<File> writeZip(Directory dir, Map<String, String> entries) async {
      final archive = Archive();
      entries.forEach((name, content) {
        archive.addFile(ArchiveFile(name, content.length, content.codeUnits));
      });
      final zipFile = File('${dir.path}/payload.zip');
      await zipFile.writeAsBytes(ZipEncoder().encode(archive));
      return zipFile;
    }

    test('摘要不符在预检拒绝，目标文件不落盘', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP');
        final zip = await writeZip(tmp, {'payload/app.exe': 'bin!'});
        await expectLater(
          extractPayload(
            zip.path,
            dest.path,
            include: (_) => true,
            trustedFiles: [
              ManifestFile(path: 'app.exe', size: 4, sha256: '0' * 64),
            ],
          ),
          throwsStateError,
        );
        expect(File('${dest.path}/app.exe').existsSync(), isFalse);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('大条目流式预检后正常解压', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP');
        final big = 'a' * 200000;
        final zip = await writeZip(tmp, {'payload/big.bin': big});
        final written = await extractPayload(
          zip.path,
          dest.path,
          include: (_) => true,
          trustedFiles: trustedPayload([MapEntry('payload/big.bin', big)]),
        );
        expect(written.single.size, 200000);
        expect(File('${dest.path}/big.bin').lengthSync(), 200000);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('linkComponentInChain 检出父链链接组件', () {
      final link = linkComponentInChain(
        r'C:\Apps\AuraDSP',
        r'C:\Apps\AuraDSP\driver\evil.dll',
        typeOf: (path) => path == r'C:\Apps\AuraDSP\driver'
            ? FileSystemEntityType.link
            : FileSystemEntityType.directory,
      );
      expect(link, r'C:\Apps\AuraDSP\driver');
      expect(
        linkComponentInChain(
          r'C:\Apps\AuraDSP',
          r'C:\Apps\AuraDSP\driver\ok.dll',
          typeOf: (_) => FileSystemEntityType.directory,
        ),
        isNull,
      );
    });

    test('预置目录链接时解压拒绝且不写到链接目标', () async {
      final tmp = await Directory.systemTemp.createTemp('auradsp-wiz-');
      try {
        final dest = Directory('${tmp.path}/AuraDSP')..createSync();
        final outside = Directory('${tmp.path}/outside')..createSync();
        try {
          Link('${dest.path}/driver').createSync(outside.path);
        } on FileSystemException {
          markTestSkipped('cannot create directory link on this host');
          return;
        }
        final zip = await writeZip(tmp, {'payload/driver/evil.txt': 'evil'});
        await expectLater(
          extractPayload(
            zip.path,
            dest.path,
            include: (_) => true,
            trustedFiles: trustedPayload(const [
              MapEntry('payload/driver/evil.txt', 'evil'),
            ]),
          ),
          throwsStateError,
        );
        expect(File('${outside.path}/evil.txt').existsSync(), isFalse);
      } finally {
        // Windows 递归删除含目录链接的树会 errno 32（CI 实证，
        // 先摘链接仍偶发）：清理尽力而为+重试，断言已完成，
        // 临时目录残留不判用例失败（CI 机器即用即弃）。
        try {
          Link('${tmp.path}/AuraDSP/driver').deleteSync();
        } on FileSystemException {
          // 链接未建成（跳过路径）时无事可摘。
        }
        for (var attempt = 0; attempt < 5; attempt++) {
          try {
            await tmp.delete(recursive: true);
            break;
          } on FileSystemException {
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
        }
      }
    });
  });

  group('卸载枚举含链接实体（INS-61）', () {
    // 缺陷形态：符号链接与 junction 在 Directory.list(followLinks: false)
    // 里是 Link——既不是 File 也不是 Directory。卸载枚举原先只收 File、
    // pruneEmptyDirs 只收 Directory，链接实体永不删除，所在目录因非空
    // 删不掉，安装根目录静默残留。
    late Directory tmp;
    late Directory install;
    late Directory outside;
    late File victim;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('auradsp-wiz-ins61-');
      install = Directory('${tmp.path}/AuraDSP')..createSync();
      outside = Directory('${tmp.path}/outside')..createSync();
      victim = File('${outside.path}/victim.txt')..writeAsStringSync('keep me');
    });

    tearDown(() async {
      // 先摘链接再递归删：Windows 递归删除含目录链接的树会 errno 32
      // （CI 实证，见 INS-62 用例注释）。清理尽力而为，临时目录残留不判失败。
      for (final e in tmp.listSync(recursive: true, followLinks: false)) {
        if (e is Link) {
          try {
            e.deleteSync();
          } on FileSystemException {
            // 尽力而为。
          }
        }
      }
      for (var attempt = 0; attempt < 5; attempt++) {
        try {
          tmp.deleteSync(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }
    });

    FileSystemEntityType typeOf(String path) =>
        FileSystemEntity.typeSync(path, followLinks: false);

    String norm(String path) => path.replaceAll('\\', '/');

    // junction 不需要符号链接特权，任何 Windows 主机都能建。mklink 是 cmd
    // 内建命令，路径必须用本机分隔符：正斜杠会被当成开关而失败。
    void makeJunction(String link, String target) {
      final sep = Platform.pathSeparator;
      final r = Process.runSync('cmd', [
        '/c',
        'mklink',
        '/J',
        link.replaceAll('/', sep),
        target.replaceAll('/', sep),
      ]);
      if (r.exitCode != 0) {
        fail('mklink /J 建不出 junction（不需要特权，属环境问题）：${r.stderr}');
      }
    }

    Future<List<FileSystemEntity>> run({
      Set<String> programPaths = const {},
      bool keepData = false,
      bool vaioManualRemedyPending = false,
      List<String>? keptPaths,
    }) =>
        InstallEngine.deleteUninstallEntries(
          install.path,
          programPaths: programPaths,
          keepData: keepData,
          vaioManualRemedyPending: vaioManualRemedyPending,
          keptPaths: keptPaths ?? <String>[],
        );

    test('安装目录内的 junction 被删除：只删链接本身，目标不动，根目录可删',
        () async {
      Directory('${install.path}/resources').createSync(recursive: true);
      final junction = '${install.path}/resources/linked';
      makeJunction(junction, outside.path);
      expect(typeOf(junction), FileSystemEntityType.link);

      expect(await run(), isEmpty);

      expect(typeOf(junction), FileSystemEntityType.notFound,
          reason: '链接实体必须被删除，否则安装目录留下残链');
      expect(victim.readAsStringSync(), 'keep me', reason: '删除不得跟随链接动到目标');
      expect(outside.listSync().length, 1);
      await InstallEngine.pruneEmptyDirs(install.path);
      expect(install.existsSync(), isFalse,
          reason: '修前链接残留，安装根目录因非空而删不掉');
    });

    test('目录与文件符号链接与 junction 同样处理', () async {
      final dirLink = '${install.path}/dir_link';
      final fileLink = '${install.path}/file_link.txt';
      try {
        Link(dirLink).createSync(outside.path);
        Link(fileLink).createSync(victim.path);
      } on FileSystemException {
        markTestSkipped('cannot create symbolic links on this host');
        return;
      }

      expect(await run(), isEmpty);

      expect(typeOf(dirLink), FileSystemEntityType.notFound);
      expect(typeOf(fileLink), FileSystemEntityType.notFound);
      expect(victim.readAsStringSync(), 'keep me');
      expect(outside.listSync().length, 1);
      await InstallEngine.pruneEmptyDirs(install.path);
      expect(install.existsSync(), isFalse);
    });

    test('链接走与文件相同的分类：清单内的总是删，清单外的 keepData 时保留',
        () async {
      Directory('${install.path}/resources').createSync(recursive: true);
      Directory('${install.path}/user').createSync(recursive: true);
      final shipped = '${install.path}/resources/shipped_link';
      final own = '${install.path}/user/my_link';
      makeJunction(shipped, outside.path);
      makeJunction(own, outside.path);

      expect(
        await run(
          programPaths: {'resources/shipped_link'},
          keepData: true,
        ),
        isEmpty,
      );
      expect(typeOf(shipped), FileSystemEntityType.notFound,
          reason: '随包文件（含链接形态）不因 keepData 保留');
      expect(typeOf(own), FileSystemEntityType.link,
          reason: '用户自己建的链接是用户数据');

      expect(await run(keepData: false), isEmpty);
      expect(typeOf(own), FileSystemEntityType.notFound);
      expect(victim.readAsStringSync(), 'keep me');
    });

    test('VAIO 待手动清理时 driver/ 下的链接随整目录保留', () async {
      Directory('${install.path}/driver').createSync(recursive: true);
      final inDriver = '${install.path}/driver/linked';
      makeJunction(inDriver, outside.path);

      final kept = <String>[];
      expect(
        await run(vaioManualRemedyPending: true, keptPaths: kept),
        isEmpty,
      );
      expect(typeOf(inDriver), FileSystemEntityType.link,
          reason: 'INS-3：driver/ 整目录保留，链接实体也算在内');
      expect(kept.map(norm), contains(norm(inDriver)));
      await InstallEngine.pruneEmptyDirs(install.path);
      expect(typeOf(inDriver), FileSystemEntityType.link,
          reason: '被保留的链接让 driver/ 保持非空，整目录一并留下');
      expect(Directory('${install.path}/driver').existsSync(), isTrue);

      expect(await run(vaioManualRemedyPending: false), isEmpty);
      expect(typeOf(inDriver), FileSystemEntityType.notFound);
    });

    test('数据根递归删除不跟随 junction（「误删」半的证伪依据）', () async {
      // install_engine.dart 对 %APPDATA%\AuraDSP 用的是 delete(recursive:
      // true)，安全性依赖 Dart 契约「递归删除不跟随链接」。这里只钉安全
      // 性质：删成或抛错都行，目标内容不得少。
      makeJunction('${install.path}/data_link', outside.path);
      Object? failure;
      try {
        install.deleteSync(recursive: true);
      } on FileSystemException catch (e) {
        failure = e;
      }
      expect(victim.readAsStringSync(), 'keep me',
          reason: '递归删除不得跟随链接删到目标（failure=$failure）');
      expect(outside.listSync().length, 1);
    });
  }, skip: Platform.isWindows ? false : '链接实体语义为 Windows 口径');

}

final class _FakeProcess implements Process {
  _FakeProcess({this.immediateExit, this.holdStreams = false});

  final int? immediateExit;
  final bool holdStreams;
  final String stdoutText = 'driver-out';
  final String stderrText = 'driver-err';
  final Completer<int> _exit = Completer<int>();
  final StreamController<List<int>> _heldStdout = StreamController<List<int>>();
  final StreamController<List<int>> _heldStderr = StreamController<List<int>>();

  @override
  final int pid = 4321;

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout =>
      holdStreams ? _heldStdout.stream : Stream.value(utf8.encode(stdoutText));

  @override
  Stream<List<int>> get stderr =>
      holdStreams ? _heldStderr.stream : Stream.value(utf8.encode(stderrText));

  @override
  Future<int> get exitCode =>
      immediateExit != null ? Future<int>.value(immediateExit!) : _exit.future;

  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    finish(-9);
    return true;
  }
}
